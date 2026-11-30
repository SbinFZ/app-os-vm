// SPDX-License-Identifier: MIT
// User-Space Virtual Network Stack (SLIRP-lite: ARP, DHCP, ICMP, UDP/DNS, TCP NAT)

#import "UKNetStack.h"
#include <pthread.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>

// Virtual Subnet:
// Gateway: 10.0.2.2  (MAC 52:55:0a:00:02:02)
// DNS:     10.0.2.3  (Forwarded to 223.5.5.5:53 / 8.8.8.8:53)
// Guest:   10.0.2.15 (MAC 02:55:4b:00:00:01)

static const uint8_t kGuestMac[6] = {0x02, 0x55, 0x4b, 0x00, 0x00, 0x01};
static const uint8_t kGwMac[6]    = {0x52, 0x55, 0x0a, 0x00, 0x02, 0x02};
static const uint32_t kGwIp       = 0x0a000202U; // 10.0.2.2
static const uint32_t kDnsIp      = 0x0a000203U; // 10.0.2.3

#define MAX_RX_FRAMES 512
#define MAX_TCP_CONNS 32

typedef struct net_frame {
    uint8_t *data;
    size_t len;
    struct net_frame *next;
} net_frame_t;

typedef struct {
    int active;
    uint64_t conn_id;
    int fd;
    int state; // 1=SYN_SENT, 2=ESTABLISHED, 3=CLOSING
    uint32_t src_ip;
    uint32_t dst_ip;
    uint16_t src_port;
    uint16_t dst_port;
    uint32_t guest_seq;
    uint32_t host_seq;
} tcp_nat_conn_t;

@interface UKNetStack () {
    pthread_mutex_t _lock;
    net_frame_t *_rxHead;
    net_frame_t *_rxTail;
    size_t _rxCount;
    uint64_t _nextConnId;
    UKNetRxRaiseBlock _raiseBlock;
    tcp_nat_conn_t _tcpConns[MAX_TCP_CONNS];
    dispatch_queue_t _ioQueue;
}
@end

static BOOL is_allowed_external_ip(uint32_t ip) {
    if ((ip >> 24) == 127) return NO; // 127.0.0.0/8 loopback
    if ((ip >> 24) == 0) return NO;   // 0.0.0.0/8
    if ((ip >> 16) == 0xA9FEU) return NO; // 169.254.0.0/16 link-local
    if ((ip & 0xFFFFFF00U) == 0x0A000200U) return NO; // 10.0.2.0/24 virtual subnet
    if ((ip >> 28) >= 14) return NO;  // Multicast & broadcast
    return YES;
}

static uint16_t ip_checksum(const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    uint32_t sum = 0;
    for (size_t i = 0; i + 1 < len; i += 2) {
        sum += ((uint16_t)p[i] << 8) | p[i + 1];
    }
    if (len & 1) {
        sum += (uint16_t)p[len - 1] << 8;
    }
    while (sum >> 16) {
        sum = (sum & 0xFFFFU) + (sum >> 16);
    }
    return (uint16_t)(~sum);
}

static uint16_t tcp_udp_checksum(uint32_t src_ip, uint32_t dst_ip, uint8_t proto, const uint8_t *payload, size_t len) {
    uint32_t sum = 0;
    sum += (src_ip >> 16) & 0xFFFFU;
    sum += src_ip & 0xFFFFU;
    sum += (dst_ip >> 16) & 0xFFFFU;
    sum += dst_ip & 0xFFFFU;
    sum += proto;
    sum += (uint32_t)len;
    for (size_t i = 0; i + 1 < len; i += 2) {
        sum += ((uint16_t)payload[i] << 8) | payload[i + 1];
    }
    if (len & 1) {
        sum += (uint16_t)payload[len - 1] << 8;
    }
    while (sum >> 16) {
        sum = (sum & 0xFFFFU) + (sum >> 16);
    }
    uint16_t res = (uint16_t)(~sum);
    return res == 0 ? 0xFFFFU : res;
}

@implementation UKNetStack

+ (instancetype)sharedStack {
    static UKNetStack *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[UKNetStack alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        pthread_mutex_init(&_lock, NULL);
        _nextConnId = 1;
        for (int i = 0; i < MAX_TCP_CONNS; i++) {
            _tcpConns[i].fd = -1;
        }
        _ioQueue = dispatch_queue_create("dev.unkernel.net.nat", DISPATCH_QUEUE_CONCURRENT);
    }
    return self;
}

- (void)configureWithRaiseIrqBlock:(UKNetRxRaiseBlock)raiseBlock {
    pthread_mutex_lock(&_lock);
    _raiseBlock = [raiseBlock copy];
    pthread_mutex_unlock(&_lock);
}

- (void)getMacAddress:(uint8_t *)macOut {
    if (macOut) {
        memcpy(macOut, kGuestMac, 6);
    }
}

- (void)enqueueRxFrame:(const uint8_t *)data length:(size_t)len {
    if (!data || len < 14 || len > 65536) return;
    pthread_mutex_lock(&_lock);
    if (_rxCount >= MAX_RX_FRAMES) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    net_frame_t *f = (net_frame_t *)malloc(sizeof(net_frame_t));
    if (!f) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    f->data = (uint8_t *)malloc(len);
    if (!f->data) {
        free(f);
        pthread_mutex_unlock(&_lock);
        return;
    }
    memcpy(f->data, data, len);
    f->len = len;
    f->next = NULL;

    if (_rxTail) {
        _rxTail->next = f;
        _rxTail = f;
    } else {
        _rxHead = _rxTail = f;
    }
    _rxCount++;
    UKNetRxRaiseBlock raise = _raiseBlock;
    pthread_mutex_unlock(&_lock);

    if (raise) raise();
}

- (size_t)peekRxFrameLength {
    pthread_mutex_lock(&_lock);
    size_t len = _rxHead ? _rxHead->len : 0;
    pthread_mutex_unlock(&_lock);
    return len;
}

- (size_t)dequeueRxFrameIntoBuffer:(uint8_t *)buffer maxLength:(size_t)maxLength {
    pthread_mutex_lock(&_lock);
    net_frame_t *f = _rxHead;
    if (!f) {
        pthread_mutex_unlock(&_lock);
        return 0;
    }
    _rxHead = f->next;
    if (!_rxHead) _rxTail = NULL;
    if (_rxCount > 0) _rxCount--;
    pthread_mutex_unlock(&_lock);

    size_t total = f->len;
    size_t copyLen = (total < maxLength) ? total : maxLength;
    if (buffer && copyLen > 0) {
        memcpy(buffer, f->data, copyLen);
    }
    free(f->data);
    free(f);
    return total;
}

- (void)sendIpv4PacketFrom:(uint32_t)srcIp
                        to:(uint32_t)dstIp
                     proto:(uint8_t)proto
                   payload:(const uint8_t *)payload
                    length:(size_t)payloadLen {
    if (payloadLen > 65500) return;
    size_t totalLen = 14 + 20 + payloadLen;
    uint8_t *pkt = (uint8_t *)calloc(1, totalLen);
    if (!pkt) return;
    memcpy(pkt + 0, kGuestMac, 6);
    memcpy(pkt + 6, kGwMac, 6);
    pkt[12] = 0x08; pkt[13] = 0x00;

    uint8_t *ip = pkt + 14;
    ip[0] = 0x45;
    uint16_t ipLen = (uint16_t)(20 + payloadLen);
    ip[2] = (ipLen >> 8) & 0xFF; ip[3] = ipLen & 0xFF;
    ip[6] = 0x40; ip[7] = 0x00;
    ip[8] = 64;
    ip[9] = proto;
    ip[12] = (srcIp >> 24) & 0xFF; ip[13] = (srcIp >> 16) & 0xFF;
    ip[14] = (srcIp >> 8) & 0xFF;  ip[15] = srcIp & 0xFF;
    ip[16] = (dstIp >> 24) & 0xFF; ip[17] = (dstIp >> 16) & 0xFF;
    ip[18] = (dstIp >> 8) & 0xFF;  ip[19] = dstIp & 0xFF;
    uint16_t csum = ip_checksum(ip, 20);
    ip[10] = (csum >> 8) & 0xFF; ip[11] = csum & 0xFF;

    if (payloadLen > 0 && payload) {
        memcpy(pkt + 34, payload, payloadLen);
    }
    [self enqueueRxFrame:pkt length:totalLen];
    free(pkt);
}

- (void)handleArp:(const uint8_t *)frame length:(size_t)len {
    if (len < 42) return;
    const uint8_t *arp = frame + 14;
    uint16_t op = ((uint16_t)arp[6] << 8) | arp[7];
    if (op != 1) return;

    uint8_t reply[42];
    memcpy(reply + 0, frame + 6, 6);
    memcpy(reply + 6, kGwMac, 6);
    reply[12] = 0x08; reply[13] = 0x06;

    uint8_t *r = reply + 14;
    r[0] = 0x00; r[1] = 0x01;
    r[2] = 0x08; r[3] = 0x00;
    r[4] = 6; r[5] = 4;
    r[6] = 0x00; r[7] = 0x02;
    memcpy(r + 8, kGwMac, 6);
    memcpy(r + 14, arp + 24, 4);
    memcpy(r + 18, arp + 8, 10);
    [self enqueueRxFrame:reply length:sizeof(reply)];
}

- (void)handleDhcp:(const uint8_t *)udpPayload length:(size_t)len {
    if (len < 240 || udpPayload[0] != 1) return;
    uint32_t xid = ((uint32_t)udpPayload[4] << 24) | ((uint32_t)udpPayload[5] << 16) |
                   ((uint32_t)udpPayload[6] << 8) | udpPayload[7];

    uint8_t msgType = 1;
    size_t idx = 240;
    while (idx < len) {
        uint8_t opt = udpPayload[idx++];
        if (opt == 255) break;
        if (opt == 0) continue;
        if (idx >= len) break;
        uint8_t olen = udpPayload[idx++];
        if (opt == 53 && olen >= 1 && idx < len) {
            msgType = udpPayload[idx];
        }
        idx += olen;
    }

    uint8_t replyType = (msgType == 1) ? 2 : 5;
    uint8_t bootp[300];
    memset(bootp, 0, sizeof(bootp));
    bootp[0] = 2;
    bootp[1] = 1; bootp[2] = 6;
    bootp[4] = (xid >> 24) & 0xFF; bootp[5] = (xid >> 16) & 0xFF;
    bootp[6] = (xid >> 8) & 0xFF;  bootp[7] = xid & 0xFF;
    bootp[16] = 10; bootp[17] = 0; bootp[18] = 2; bootp[19] = 15;
    bootp[20] = 10; bootp[21] = 0; bootp[22] = 2; bootp[23] = 2;
    memcpy(bootp + 28, udpPayload + 28, 16);
    bootp[236] = 99; bootp[237] = 130; bootp[238] = 83; bootp[239] = 99;

    size_t p = 240;
    bootp[p++] = 53; bootp[p++] = 1; bootp[p++] = replyType;
    bootp[p++] = 54; bootp[p++] = 4; bootp[p++] = 10; bootp[p++] = 0; bootp[p++] = 2; bootp[p++] = 2;
    bootp[p++] = 51; bootp[p++] = 4; bootp[p++] = 0; bootp[p++] = 1; bootp[p++] = 0x51; bootp[p++] = 0x80;
    bootp[p++] = 1;  bootp[p++] = 4; bootp[p++] = 255; bootp[p++] = 255; bootp[p++] = 255; bootp[p++] = 0;
    bootp[p++] = 3;  bootp[p++] = 4; bootp[p++] = 10; bootp[p++] = 0; bootp[p++] = 2; bootp[p++] = 2;
    bootp[p++] = 6;  bootp[p++] = 4; bootp[p++] = 10; bootp[p++] = 0; bootp[p++] = 2; bootp[p++] = 3;
    bootp[p++] = 255;

    size_t udpLen = 8 + p;
    uint8_t udp[320];
    udp[0] = 0; udp[1] = 67;
    udp[2] = 0; udp[3] = 68;
    udp[4] = (udpLen >> 8) & 0xFF; udp[5] = udpLen & 0xFF;
    udp[6] = 0; udp[7] = 0;
    memcpy(udp + 8, bootp, p);
    uint16_t ucsum = tcp_udp_checksum(kGwIp, 0xFFFFFFFFU, 17, udp, udpLen);
    udp[6] = (ucsum >> 8) & 0xFF; udp[7] = ucsum & 0xFF;

    [self sendIpv4PacketFrom:kGwIp to:0xFFFFFFFFU proto:17 payload:udp length:udpLen];
}

- (void)handleUdp:(const uint8_t *)ipHdr ipHdrLen:(size_t)ihl totalLen:(size_t)totLen {
    if (totLen < ihl + 8) return;
    const uint8_t *udp = ipHdr + ihl;
    uint16_t srcPort = ((uint16_t)udp[0] << 8) | udp[1];
    uint16_t dstPort = ((uint16_t)udp[2] << 8) | udp[3];
    uint16_t udpLen  = ((uint16_t)udp[4] << 8) | udp[5];
    if (udpLen < 8 || ihl + udpLen > totLen) return;

    const uint8_t *payload = udp + 8;
    size_t payloadLen = udpLen - 8;

    if (srcPort == 68 && dstPort == 67) {
        [self handleDhcp:payload length:payloadLen];
        return;
    }

    uint32_t dstIp = ((uint32_t)ipHdr[16] << 24) | ((uint32_t)ipHdr[17] << 16) |
                     ((uint32_t)ipHdr[18] << 8) | ipHdr[19];
    uint32_t srcIp = ((uint32_t)ipHdr[12] << 24) | ((uint32_t)ipHdr[13] << 16) |
                     ((uint32_t)ipHdr[14] << 8) | ipHdr[15];

    uint32_t targetIp = dstIp;
    if (dstIp == kDnsIp && dstPort == 53) {
        targetIp = 0xDF050505U; // 223.5.5.5 public DNS
    } else if (!is_allowed_external_ip(dstIp)) {
        return;
    }

    NSData *reqData = [NSData dataWithBytes:payload length:payloadLen];
    dispatch_async(_ioQueue, ^{
        int s = socket(AF_INET, SOCK_DGRAM, 0);
        if (s < 0) return;
        struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons(dstPort);
        addr.sin_addr.s_addr = htonl(targetIp);

        if (sendto(s, reqData.bytes, reqData.length, 0, (struct sockaddr *)&addr, sizeof(addr)) > 0) {
            uint8_t rxBuf[1472];
            ssize_t n = recvfrom(s, rxBuf, sizeof(rxBuf), 0, NULL, NULL);
            if (n > 0) {
                size_t rUdpLen = 8 + (size_t)n;
                uint8_t *rUdp = (uint8_t *)malloc(rUdpLen);
                if (rUdp) {
                    rUdp[0] = (dstPort >> 8) & 0xFF; rUdp[1] = dstPort & 0xFF;
                    rUdp[2] = (srcPort >> 8) & 0xFF; rUdp[3] = srcPort & 0xFF;
                    rUdp[4] = (rUdpLen >> 8) & 0xFF; rUdp[5] = rUdpLen & 0xFF;
                    rUdp[6] = 0; rUdp[7] = 0;
                    memcpy(rUdp + 8, rxBuf, (size_t)n);
                    uint16_t csum = tcp_udp_checksum(dstIp, srcIp, 17, rUdp, rUdpLen);
                    rUdp[6] = (csum >> 8) & 0xFF; rUdp[7] = csum & 0xFF;
                    [self sendIpv4PacketFrom:dstIp to:srcIp proto:17 payload:rUdp length:rUdpLen];
                    free(rUdp);
                }
            }
        }
        close(s);
    });
}

- (void)sendTcpSegmentFromIp:(uint32_t)srcIp
                     srcPort:(uint16_t)srcPort
                        toIp:(uint32_t)dstIp
                     dstPort:(uint16_t)dstPort
                         seq:(uint32_t)seq
                         ack:(uint32_t)ack
                       flags:(uint8_t)flags
                     payload:(const uint8_t *)payload
                      length:(size_t)len {
    size_t tcpLen = 20 + len;
    uint8_t *tcp = (uint8_t *)calloc(1, tcpLen);
    if (!tcp) return;
    tcp[0] = (srcPort >> 8) & 0xFF; tcp[1] = srcPort & 0xFF;
    tcp[2] = (dstPort >> 8) & 0xFF; tcp[3] = dstPort & 0xFF;
    tcp[4] = (seq >> 24) & 0xFF; tcp[5] = (seq >> 16) & 0xFF;
    tcp[6] = (seq >> 8) & 0xFF;  tcp[7] = seq & 0xFF;
    tcp[8] = (ack >> 24) & 0xFF; tcp[9] = (ack >> 16) & 0xFF;
    tcp[10] = (ack >> 8) & 0xFF; tcp[11] = ack & 0xFF;
    tcp[12] = 0x50;
    tcp[13] = flags;
    tcp[14] = 0xFF; tcp[15] = 0xFF;
    if (len > 0 && payload) {
        memcpy(tcp + 20, payload, len);
    }
    uint16_t csum = tcp_udp_checksum(srcIp, dstIp, 6, tcp, tcpLen);
    tcp[16] = (csum >> 8) & 0xFF; tcp[17] = csum & 0xFF;
    [self sendIpv4PacketFrom:srcIp to:dstIp proto:6 payload:tcp length:tcpLen];
    free(tcp);
}

- (void)spawnTcpWorkerForSlot:(int)slotIndex
                       connId:(uint64_t)myConnId
                        srcIp:(uint32_t)srcIp
                      srcPort:(uint16_t)srcPort
                        dstIp:(uint32_t)dstIp
                      dstPort:(uint16_t)dstPort
                         hseq:(uint32_t)hseq
                         gseq:(uint32_t)gseq {
    dispatch_async(_ioQueue, ^{
        int s = socket(AF_INET, SOCK_STREAM, 0);
        if (s < 0) return;
        struct timeval tv = { .tv_sec = 15, .tv_usec = 0 };
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons(dstPort);
        addr.sin_addr.s_addr = htonl(dstIp);

        if (connect(s, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
            pthread_mutex_lock(&self->_lock);
            tcp_nat_conn_t *c = &self->_tcpConns[slotIndex];
            if (!c->active || c->conn_id != myConnId) {
                pthread_mutex_unlock(&self->_lock);
                close(s);
                return;
            }
            c->fd = s;
            c->state = 2;
            c->host_seq = hseq + 1;
            pthread_mutex_unlock(&self->_lock);

            [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:hseq ack:gseq flags:0x12 payload:NULL length:0];

            uint8_t buf[1400];
            while (1) {
                ssize_t n = recv(s, buf, sizeof(buf), 0);
                if (n <= 0) break;
                pthread_mutex_lock(&self->_lock);
                if (!c->active || c->conn_id != myConnId) {
                    pthread_mutex_unlock(&self->_lock);
                    break;
                }
                uint32_t curSeq = c->host_seq;
                uint32_t curAck = c->guest_seq;
                c->host_seq += (uint32_t)n;
                pthread_mutex_unlock(&self->_lock);
                [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:curSeq ack:curAck flags:0x18 payload:buf length:(size_t)n];
            }

            pthread_mutex_lock(&self->_lock);
            if (c->active && c->conn_id == myConnId) {
                uint32_t finSeq = c->host_seq++;
                uint32_t finAck = c->guest_seq;
                c->active = 0;
                c->fd = -1;
                pthread_mutex_unlock(&self->_lock);
                [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:finSeq ack:finAck flags:0x11 payload:NULL length:0];
            } else {
                pthread_mutex_unlock(&self->_lock);
            }
        } else {
            pthread_mutex_lock(&self->_lock);
            tcp_nat_conn_t *c = &self->_tcpConns[slotIndex];
            if (c->active && c->conn_id == myConnId) {
                c->active = 0;
                c->fd = -1;
            }
            pthread_mutex_unlock(&self->_lock);
            [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:hseq ack:gseq flags:0x14 payload:NULL length:0];
        }
        close(s);
    });
}

- (void)handleTcp:(const uint8_t *)ipHdr ipHdrLen:(size_t)ihl totalLen:(size_t)totLen {
    if (totLen < ihl + 20) return;
    const uint8_t *tcp = ipHdr + ihl;
    uint16_t srcPort = ((uint16_t)tcp[0] << 8) | tcp[1];
    uint16_t dstPort = ((uint16_t)tcp[2] << 8) | tcp[3];
    uint32_t seq = ((uint32_t)tcp[4] << 24) | ((uint32_t)tcp[5] << 16) | ((uint32_t)tcp[6] << 8) | tcp[7];
    uint8_t dataOff = (tcp[12] >> 4) * 4;
    uint8_t flags = tcp[13];
    if (dataOff < 20 || ihl + dataOff > totLen) return;

    const uint8_t *payload = tcp + dataOff;
    size_t payloadLen = totLen - ihl - dataOff;
    uint32_t srcIp = ((uint32_t)ipHdr[12] << 24) | ((uint32_t)ipHdr[13] << 16) | ((uint32_t)ipHdr[14] << 8) | ipHdr[15];
    uint32_t dstIp = ((uint32_t)ipHdr[16] << 24) | ((uint32_t)ipHdr[17] << 16) | ((uint32_t)ipHdr[18] << 8) | ipHdr[19];

    if (!is_allowed_external_ip(dstIp)) {
        if (flags & 0x02) {
            [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:0 ack:seq + 1 flags:0x14 payload:NULL length:0];
        }
        return;
    }

    pthread_mutex_lock(&_lock);
    int slot = -1;
    for (int i = 0; i < MAX_TCP_CONNS; i++) {
        if (_tcpConns[i].active && _tcpConns[i].src_port == srcPort && _tcpConns[i].dst_ip == dstIp && _tcpConns[i].dst_port == dstPort) {
            slot = i;
            break;
        }
    }

    if ((flags & 0x02) && !(flags & 0x10)) { // SYN
        if (slot < 0) {
            for (int i = 0; i < MAX_TCP_CONNS; i++) {
                if (!_tcpConns[i].active) { slot = i; break; }
            }
        }
        if (slot < 0) { pthread_mutex_unlock(&_lock); return; }
        tcp_nat_conn_t *conn = &_tcpConns[slot];
        if (conn->active && conn->fd >= 0) {
            shutdown(conn->fd, SHUT_RDWR);
        }
        uint64_t cid = _nextConnId++;
        memset(conn, 0, sizeof(*conn));
        conn->active = 1;
        conn->conn_id = cid;
        conn->fd = -1;
        conn->state = 1;
        conn->src_ip = srcIp;
        conn->dst_ip = dstIp;
        conn->src_port = srcPort;
        conn->dst_port = dstPort;
        conn->guest_seq = seq + 1;
        conn->host_seq = 100000 + (arc4random() & 0xFFFFF);
        uint32_t hseq = conn->host_seq;
        uint32_t gseq = conn->guest_seq;
        pthread_mutex_unlock(&_lock);

        [self spawnTcpWorkerForSlot:slot connId:cid srcIp:srcIp srcPort:srcPort dstIp:dstIp dstPort:dstPort hseq:hseq gseq:gseq];
        return;
    }

    if (slot < 0) {
        pthread_mutex_unlock(&_lock);
        return;
    }
    tcp_nat_conn_t *conn = &_tcpConns[slot];

    if (flags & 0x04) { // RST
        if (conn->fd >= 0) shutdown(conn->fd, SHUT_RDWR);
        conn->active = 0;
        conn->fd = -1;
        pthread_mutex_unlock(&_lock);
        return;
    }

    if (payloadLen > 0 && seq == conn->guest_seq) {
        conn->guest_seq += (uint32_t)payloadLen;
        int fd = conn->fd;
        uint32_t hseq = conn->host_seq;
        uint32_t gseq = conn->guest_seq;
        pthread_mutex_unlock(&_lock);
        if (fd >= 0) {
            send(fd, payload, payloadLen, 0);
        }
        [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:hseq ack:gseq flags:0x10 payload:NULL length:0];
        return;
    }

    if (flags & 0x01) { // FIN
        conn->guest_seq += 1;
        uint32_t hseq = conn->host_seq++;
        uint32_t gseq = conn->guest_seq;
        if (conn->fd >= 0) shutdown(conn->fd, SHUT_RDWR);
        conn->fd = -1;
        conn->active = 0;
        pthread_mutex_unlock(&_lock);
        [self sendTcpSegmentFromIp:dstIp srcPort:dstPort toIp:srcIp dstPort:srcPort seq:hseq ack:gseq flags:0x11 payload:NULL length:0];
        return;
    }

    pthread_mutex_unlock(&_lock);
}

- (void)handleTxFrame:(const uint8_t *)frame length:(size_t)len {
    if (!frame || len < 14) return;
    uint16_t ethType = ((uint16_t)frame[12] << 8) | frame[13];
    if (ethType == 0x0806) {
        [self handleArp:frame length:len];
        return;
    }
    if (ethType != 0x0800 || len < 34) return;

    const uint8_t *ip = frame + 14;
    size_t ihl = (ip[0] & 0x0F) * 4;
    uint16_t totLen = ((uint16_t)ip[2] << 8) | ip[3];
    if (ihl < 20 || totLen < ihl || 14 + totLen > len) return;

    uint8_t proto = ip[9];
    uint32_t srcIp = ((uint32_t)ip[12] << 24) | ((uint32_t)ip[13] << 16) | ((uint32_t)ip[14] << 8) | ip[15];
    uint32_t dstIp = ((uint32_t)ip[16] << 24) | ((uint32_t)ip[17] << 16) | ((uint32_t)ip[18] << 8) | ip[19];

    if (proto == 1 && totLen >= ihl + 8) {
        const uint8_t *icmp = ip + ihl;
        size_t icmpLen = totLen - ihl;
        if (icmp[0] == 8) {
            uint8_t *reply = (uint8_t *)malloc(icmpLen);
            if (reply) {
                memcpy(reply, icmp, icmpLen);
                reply[0] = 0;
                reply[2] = 0; reply[3] = 0;
                uint16_t csum = ip_checksum(reply, icmpLen);
                reply[2] = (csum >> 8) & 0xFF; reply[3] = csum & 0xFF;
                [self sendIpv4PacketFrom:dstIp to:srcIp proto:1 payload:reply length:icmpLen];
                free(reply);
            }
        }
    } else if (proto == 17) {
        [self handleUdp:ip ipHdrLen:ihl totalLen:totLen];
    } else if (proto == 6) {
        [self handleTcp:ip ipHdrLen:ihl totalLen:totLen];
    }
}

@end
