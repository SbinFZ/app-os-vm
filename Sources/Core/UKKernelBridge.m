// SPDX-License-Identifier: MIT
// Pure C/Objective-C Host Runtime for unkernel.wasm (wasm2c static build)

#import "UKKernelBridge.h"
#import "UKNetStack.h"
#include <pthread.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <string.h>
#include "unkernel.h"

extern WASM_RT_THREAD_LOCAL uint32_t wasm_rt_call_stack_depth;

// ============================================================================
// 1. ARM64 Assembly Coroutine Switcher (Replaces WebAssembly JSPI)
// ============================================================================

typedef struct {
    uint64_t x19, x20, x21, x22, x23, x24, x25, x26, x27, x28, x29, x30;
    uint64_t sp;
    uint64_t d8, d9, d10, d11, d12, d13, d14, d15;
} co_ctx_t;

__attribute__((naked)) static void uk_co_switch(co_ctx_t *from, co_ctx_t *to) {
    __asm__ volatile(
        "stp x19, x20, [x0, #0]\n"
        "stp x21, x22, [x0, #16]\n"
        "stp x23, x24, [x0, #32]\n"
        "stp x25, x26, [x0, #48]\n"
        "stp x27, x28, [x0, #64]\n"
        "stp x29, x30, [x0, #80]\n"
        "mov x2, sp\n"
        "str x2, [x0, #96]\n"
        "stp d8, d9, [x0, #104]\n"
        "stp d10, d11, [x0, #120]\n"
        "stp d12, d13, [x0, #136]\n"
        "stp d14, d15, [x0, #152]\n"

        "ldp x19, x20, [x1, #0]\n"
        "ldp x21, x22, [x1, #16]\n"
        "ldp x23, x24, [x1, #32]\n"
        "ldp x25, x26, [x1, #48]\n"
        "ldp x27, x28, [x1, #64]\n"
        "ldp x29, x30, [x1, #80]\n"
        "ldr x2, [x1, #96]\n"
        "mov sp, x2\n"
        "ldp d8, d9, [x1, #104]\n"
        "ldp d10, d11, [x1, #120]\n"
        "ldp d12, d13, [x1, #136]\n"
        "ldp d14, d15, [x1, #152]\n"
        "ret\n"
    );
}

#define UK_CORO_STACK_SIZE (512 * 1024)
#define UK_MAX_COROS 1024

typedef struct {
    co_ctx_t ctx;
    uint64_t task_id;
    uint64_t incoming_prev;
    uint32_t call_stack_depth;
    int in_use;
    int dead;
    int is_main;
    uint8_t *stack;
} uk_coro_t;

// ============================================================================
// 2. Virtio-Vsock & kwtty Wire Protocol Definitions
// ============================================================================

#define IRQ_CONSOLE  1
#define IRQ_NET      2
#define IRQ_BLOCK    3
#define IRQ_SYNC     4
#define IRQ_INPUT    5
#define IRQ_VSOCK    6
#define IRQ_SHM      7
#define IRQ_SNAPSHOT 8

#define VSOCK_HOST_CID   2ULL
#define VSOCK_GUEST_CID  3ULL
#define VSOCK_HDR_SIZE   44
#define VSOCK_TYPE_STREAM 1
#define VSOCK_OP_REQUEST  1
#define VSOCK_OP_RESPONSE 2
#define VSOCK_OP_RST      3
#define VSOCK_OP_SHUTDOWN 4
#define VSOCK_OP_RW       5
#define VSOCK_OP_CREDIT_UPDATE  6
#define VSOCK_OP_CREDIT_REQUEST 7

#define KWTTY_PORT       1022
#define KWTTY_OPEN       1
#define KWTTY_DATA       2
#define KWTTY_RESIZE     3
#define KWTTY_EXIT       4
#define KWTTY_ERROR      5
#define KWTTY_SIGNAL     6
#define KWTTY_EOF        7
#define KWTTY_STDERR     8

typedef struct __attribute__((packed)) {
    uint64_t src_cid;
    uint64_t dst_cid;
    uint32_t src_port;
    uint32_t dst_port;
    uint32_t len;
    uint16_t type;
    uint16_t op;
    uint32_t flags;
    uint32_t buf_alloc;
    uint32_t fwd_cnt;
} virtio_vsock_hdr_t;

typedef struct vsock_pkt {
    uint8_t *data;
    uint32_t len;
    struct vsock_pkt *next;
} vsock_pkt_t;

typedef void (^UKExecCompletionBlock)(NSString *stdoutText, NSString *stderrText, int exitCode);

typedef struct {
    int active;
    int state; // 0=unused, 1=connecting, 2=established, 3=closed
    uint32_t session_id;
    uint32_t local_port;
    uint32_t remote_port;
    uint32_t rx_cnt;
    uint32_t fwd_cnt;
    uint32_t tx_cnt;
    uint32_t peer_buf_alloc;
    uint32_t peer_fwd_cnt;
    int is_pipes;
    int opened;
    uint16_t rows;
    uint16_t cols;
    char command[512];
    // Pending tx payload before/after OPENED
    uint8_t tx_pending[16384];
    size_t tx_pending_len;
    // Frame accumulation buffer from guest
    uint8_t rx_frame_buf[131072];
    size_t rx_frame_len;
    // Output buffers for PIPES exec
    NSMutableData * __strong pipe_stdout;
    NSMutableData * __strong pipe_stderr;
    UKExecCompletionBlock __strong completion;
} uk_vsock_conn_t;

#define UK_MAX_VSOCK_CONNS 32

// ============================================================================
// 3. Global Kernel State (Single Instance for wasm2c C callbacks)
// ============================================================================

static w2c_unkernel g_inst;
static wasm_rt_memory_t g_memory;
static uk_coro_t g_coros[UK_MAX_COROS];
static uk_coro_t *g_current_coro = NULL;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_cond = PTHREAD_COND_INITIALIZER;

static uint64_t g_boot_start_ns = 0;
static double g_boot_prompt_ms = 0;
static UKKernelMetrics g_metrics = {0};

static uint8_t *g_initrd_data = NULL;
static size_t g_initrd_size = 0;
static size_t g_initrd_pos = 0;
static int g_initrd_open = 0;

// Console hvc0 ring
static uint8_t g_stdin_buf[65536];
static size_t g_stdin_head = 0;
static size_t g_stdin_tail = 0;
static uint32_t g_console_size = (32U << 16) | 100U;

// Block devices: dev 0 = debian.erofs (RO), dev 1 = datadisk.kwsparse + COW (RW)
static int g_distro_fd = -1;
static uint64_t g_distro_size = 0;

#define COW_HASH_SIZE 16384
typedef struct cow_blk {
    uint64_t blk_idx;
    uint8_t data[4096];
    int dirty;
    struct cow_blk *next;
} cow_blk_t;

static cow_blk_t *g_cow_table[COW_HASH_SIZE];
static uint64_t g_datadisk_size = 0;
static char g_overlay_path[1024] = {0};
static int g_cow_dirty_since_save = 0;

// Framebuffer (/dev/fb0)
static uint32_t g_fb_wanted_w = 960;
static uint32_t g_fb_wanted_h = 640;
static uint32_t g_fb_addr = 0;
static uint32_t g_fb_w = 0;
static uint32_t g_fb_h = 0;
static uint32_t g_fb_stride = 0;
static uint32_t g_fb_format = 0;
static uint32_t *g_fb_rgba_shadow = NULL;
static size_t g_fb_rgba_cap = 0;

// Evdev Input (/dev/input/event0..2)
typedef struct {
    uint16_t dev;
    uint16_t type;
    uint16_t code;
    uint16_t reserved;
    int32_t value;
} __attribute__((packed)) uk_input_ev_t;

#define UK_MAX_INPUT_EVS 2048
static uk_input_ev_t g_input_q[UK_MAX_INPUT_EVS];
static size_t g_input_head = 0;
static size_t g_input_tail = 0;
static uint32_t g_input_mask = 0;

// Vsock packet queue & connections
static vsock_pkt_t *g_vsock_rx_head = NULL;
static vsock_pkt_t *g_vsock_rx_tail = NULL;
static uk_vsock_conn_t g_vsock_conns[UK_MAX_VSOCK_CONNS];
static uint32_t g_next_host_port = 49152;
static uint32_t g_next_session_id = 1;

static __weak UKKernelBridge *g_bridge = nil;

// ============================================================================
// 4. Helper Functions
// ============================================================================

static inline uint8_t *mem_ptr(uint64_t addr) {
    return g_memory.data + (uint32_t)addr;
}

static uint64_t monotonic_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    uint64_t v = (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
    return g_boot_start_ns ? (v - g_boot_start_ns) : v;
}

static uint64_t realtime_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static void raise_irq_locked(int bit) {
    if (g_memory.data && g_inst.w2c_wasm_host_irqs) {
        uint32_t *p = (uint32_t *)(g_memory.data + (uint32_t)g_inst.w2c_wasm_host_irqs);
        __atomic_fetch_or(p, (1U << bit), __ATOMIC_SEQ_CST);
    }
    pthread_cond_signal(&g_cond);
}

// ============================================================================
// 5. COW Sparse Disk Implementation (/dev/wdb, LABEL=kwdata)
// ============================================================================

static cow_blk_t *cow_lookup(uint64_t blk_idx) {
    uint32_t h = (uint32_t)((blk_idx * 2654435761ULL) & (COW_HASH_SIZE - 1));
    cow_blk_t *cur = g_cow_table[h];
    while (cur) {
        if (cur->blk_idx == blk_idx) return cur;
        cur = cur->next;
    }
    return NULL;
}

static cow_blk_t *cow_get_or_create(uint64_t blk_idx, int mark_dirty) {
    cow_blk_t *b = cow_lookup(blk_idx);
    if (b) {
        if (mark_dirty) {
            if (!b->dirty) { b->dirty = 1; g_metrics.cowBlocksModified++; }
            g_cow_dirty_since_save = 1;
        }
        return b;
    }
    b = (cow_blk_t *)calloc(1, sizeof(cow_blk_t));
    b->blk_idx = blk_idx;
    b->dirty = mark_dirty;
    if (mark_dirty) { g_metrics.cowBlocksModified++; g_cow_dirty_since_save = 1; }
    uint32_t h = (uint32_t)((blk_idx * 2654435761ULL) & (COW_HASH_SIZE - 1));
    b->next = g_cow_table[h];
    g_cow_table[h] = b;
    return b;
}

static void cow_load_kwsparse(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return;
    struct stat st;
    if (fstat(fd, &st) == 0 && st.st_size >= 24) {
        uint8_t *buf = (uint8_t *)malloc((size_t)st.st_size);
        if (read(fd, buf, (size_t)st.st_size) == st.st_size && memcmp(buf, "KWSPARS1", 8) == 0) {
            uint64_t disk_size = *(uint64_t *)(buf + 8);
            uint32_t blk_size = *(uint32_t *)(buf + 16);
            uint32_t count = *(uint32_t *)(buf + 20);
            if (blk_size == 4096 && 24 + 8ULL * count + 4096ULL * count <= (uint64_t)st.st_size) {
                g_datadisk_size = disk_size;
                uint64_t *indices = (uint64_t *)(buf + 24);
                uint8_t *data_base = buf + 24 + 8 * count;
                for (uint32_t i = 0; i < count; i++) {
                    cow_blk_t *b = cow_get_or_create(indices[i], 0);
                    memcpy(b->data, data_base + (size_t)i * 4096, 4096);
                }
            }
        }
        free(buf);
    }
    close(fd);
}

static void cow_load_overlay(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return;
    char magic[8];
    if (read(fd, magic, 8) == 8 && memcmp(magic, "UKCOWOV1", 8) == 0) {
        uint32_t count = 0;
        if (read(fd, &count, 4) == 4) {
            for (uint32_t i = 0; i < count; i++) {
                uint64_t idx = 0;
                if (read(fd, &idx, 8) != 8) break;
                cow_blk_t *b = cow_get_or_create(idx, 1);
                if (read(fd, b->data, 4096) != 4096) break;
            }
        }
    }
    close(fd);
}

static void cow_save_overlay_locked(void) {
    if (!g_overlay_path[0] || !g_cow_dirty_since_save) return;
    g_cow_dirty_since_save = 0;
    char tmp_path[1060];
    snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", g_overlay_path);
    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;
    uint32_t count = 0;
    for (int i = 0; i < COW_HASH_SIZE; i++) {
        for (cow_blk_t *b = g_cow_table[i]; b; b = b->next) {
            if (b->dirty) count++;
        }
    }
    write(fd, "UKCOWOV1", 8);
    write(fd, &count, 4);
    for (int i = 0; i < COW_HASH_SIZE; i++) {
        for (cow_blk_t *b = g_cow_table[i]; b; b = b->next) {
            if (b->dirty) {
                write(fd, &b->blk_idx, 8);
                write(fd, b->data, 4096);
            }
        }
    }
    close(fd);
    rename(tmp_path, g_overlay_path);
}

// ============================================================================
// 6. Vsock + kwtty Implementation (Port 1022)
// ============================================================================

static void vsock_enqueue_rx_locked(const virtio_vsock_hdr_t *hdr, const uint8_t *payload, uint32_t len) {
    vsock_pkt_t *pkt = (vsock_pkt_t *)malloc(sizeof(vsock_pkt_t));
    pkt->len = VSOCK_HDR_SIZE + len;
    pkt->data = (uint8_t *)malloc(pkt->len);
    pkt->next = NULL;
    memcpy(pkt->data, hdr, VSOCK_HDR_SIZE);
    if (len > 0 && payload) {
        memcpy(pkt->data + VSOCK_HDR_SIZE, payload, len);
    }
    if (g_vsock_rx_tail) {
        g_vsock_rx_tail->next = pkt;
        g_vsock_rx_tail = pkt;
    } else {
        g_vsock_rx_head = g_vsock_rx_tail = pkt;
    }
    g_metrics.vsockRxPackets++;
    raise_irq_locked(IRQ_VSOCK);
}

static void vsock_send_pkt_locked(uk_vsock_conn_t *c, uint16_t op, uint32_t flags, const uint8_t *payload, uint32_t len) {
    virtio_vsock_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.src_cid = VSOCK_HOST_CID;
    hdr.dst_cid = VSOCK_GUEST_CID;
    hdr.src_port = c->local_port;
    hdr.dst_port = c->remote_port;
    hdr.len = len;
    hdr.type = VSOCK_TYPE_STREAM;
    hdr.op = op;
    hdr.flags = flags;
    hdr.buf_alloc = 262144;
    hdr.fwd_cnt = c->fwd_cnt;
    vsock_enqueue_rx_locked(&hdr, payload, len);
}

static void vsock_send_open_frame_locked(uk_vsock_conn_t *c) {
    uint8_t payload[1024];
    size_t p = 4; // reserve 4 bytes for kwtty header (type, flags, len16)
    // max_version = 1
    payload[p++] = 1; payload[p++] = 0;
    // rows, cols, xpixel=0, ypixel=0
    payload[p++] = c->rows & 0xff; payload[p++] = (c->rows >> 8) & 0xff;
    payload[p++] = c->cols & 0xff; payload[p++] = (c->cols >> 8) & 0xff;
    payload[p++] = 0; payload[p++] = 0;
    payload[p++] = 0; payload[p++] = 0;

    // TLV: USER (tag 7, len 0 -> default user "user")
    payload[p++] = 7;
    payload[p++] = 0; payload[p++] = 0;

    // TLV: TERM (tag 1, "xterm-256color")
    const char *term = "xterm-256color";
    uint16_t tlen = (uint16_t)strlen(term);
    payload[p++] = 1;
    payload[p++] = tlen & 0xff; payload[p++] = (tlen >> 8) & 0xff;
    memcpy(payload + p, term, tlen);
    p += tlen;

    if (c->is_pipes) {
        // TLV: PIPES (tag 5 | 0x80, len 0)
        payload[p++] = (5 | 0x80);
        payload[p++] = 0; payload[p++] = 0;
    }

    if (c->command[0]) {
        char wrapped_cmd[768];
        snprintf(wrapped_cmd, sizeof(wrapped_cmd),
                 "export PATH=\"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/lib/kw/bin:/run/kw-lower/bin\"; %s",
                 c->command);
        const char *args[3] = { "/bin/bash", "-c", wrapped_cmd };
        for (int i = 0; i < 3; i++) {
            uint16_t alen = (uint16_t)strlen(args[i]);
            payload[p++] = (3 | 0x80);
            payload[p++] = alen & 0xff; payload[p++] = (alen >> 8) & 0xff;
            memcpy(payload + p, args[i], alen);
            p += alen;
        }
    }

    uint16_t body_len = (uint16_t)(p - 4);
    payload[0] = KWTTY_OPEN;
    payload[1] = 1; // F_CRITICAL
    payload[2] = body_len & 0xff;
    payload[3] = (body_len >> 8) & 0xff;

    c->tx_cnt += (uint32_t)p;
    vsock_send_pkt_locked(c, VSOCK_OP_RW, 0, payload, (uint32_t)p);

    if (c->is_pipes) {
        // Send EOF frame so non-interactive commands reading stdin don't block
        uint8_t eof_frame[4] = { KWTTY_EOF, 0, 0, 0 };
        c->tx_cnt += 4;
        vsock_send_pkt_locked(c, VSOCK_OP_RW, 0, eof_frame, 4);
    } else if (c->tx_pending_len > 0) {
        c->tx_cnt += (uint32_t)c->tx_pending_len;
        vsock_send_pkt_locked(c, VSOCK_OP_RW, 0, c->tx_pending, (uint32_t)c->tx_pending_len);
        c->tx_pending_len = 0;
    }
}

static void vsock_process_kwtty_frames_locked(uk_vsock_conn_t *c) {
    while (c->rx_frame_len >= 4) {
        uint8_t ftype = c->rx_frame_buf[0];
        uint16_t flen = (uint16_t)c->rx_frame_buf[2] | ((uint16_t)c->rx_frame_buf[3] << 8);
        if (c->rx_frame_len < 4 + (size_t)flen) break;

        const uint8_t *fbody = c->rx_frame_buf + 4;
        uint32_t sid = c->session_id;
        int is_pipes = c->is_pipes;

        if (ftype == KWTTY_OPEN) { // T_OPENED = 1
            c->opened = 1;
        } else if (ftype == KWTTY_DATA && flen > 0) {
            NSData *chunk = [NSData dataWithBytes:fbody length:flen];
            if (is_pipes) {
                [c->pipe_stdout appendData:chunk];
            } else {
                UKKernelBridge *b = g_bridge;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [b.delegate kernelDidOutputPtySession:sid data:chunk];
                });
            }
        } else if (ftype == KWTTY_STDERR && flen > 0) {
            if (is_pipes) {
                NSData *chunk = [NSData dataWithBytes:fbody length:flen];
                [c->pipe_stderr appendData:chunk];
            }
        } else if (ftype == KWTTY_EXIT || ftype == KWTTY_ERROR) {
            int exit_code = (ftype == KWTTY_EXIT && flen >= 2) ? fbody[1] : -1;
            if (ftype == KWTTY_ERROR && flen > 0 && is_pipes) {
                [c->pipe_stderr appendBytes:fbody length:flen];
            }
            if (is_pipes && c->completion) {
                UKExecCompletionBlock comp = c->completion;
                NSString *outStr = [[NSString alloc] initWithData:c->pipe_stdout encoding:NSUTF8StringEncoding] ?: @"";
                NSString *errStr = [[NSString alloc] initWithData:c->pipe_stderr encoding:NSUTF8StringEncoding] ?: @"";
                c->completion = nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    comp(outStr, errStr, exit_code);
                });
            } else if (!is_pipes) {
                UKKernelBridge *b = g_bridge;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [b.delegate kernelDidClosePtySession:sid exitCode:exit_code];
                });
            }
            c->active = 0;
            c->state = 3;
        }

        size_t consumed = 4 + (size_t)flen;
        memmove(c->rx_frame_buf, c->rx_frame_buf + consumed, c->rx_frame_len - consumed);
        c->rx_frame_len -= consumed;
    }
}

static void vsock_handle_guest_pkt_locked(const virtio_vsock_hdr_t *hdr, const uint8_t *payload, uint32_t len) {
    if (hdr->dst_cid != VSOCK_HOST_CID || hdr->type != VSOCK_TYPE_STREAM) return;
    uk_vsock_conn_t *c = NULL;
    for (int i = 0; i < UK_MAX_VSOCK_CONNS; i++) {
        if (g_vsock_conns[i].active &&
            g_vsock_conns[i].local_port == hdr->dst_port &&
            g_vsock_conns[i].remote_port == hdr->src_port) {
            c = &g_vsock_conns[i];
            break;
        }
    }
    if (!c) {
        if (hdr->op != VSOCK_OP_RST) {
            virtio_vsock_hdr_t rst = {0};
            rst.src_cid = VSOCK_HOST_CID;
            rst.dst_cid = hdr->src_cid;
            rst.src_port = hdr->dst_port;
            rst.dst_port = hdr->src_port;
            rst.type = hdr->type;
            rst.op = VSOCK_OP_RST;
            vsock_enqueue_rx_locked(&rst, NULL, 0);
        }
        return;
    }

    c->peer_buf_alloc = hdr->buf_alloc;
    c->peer_fwd_cnt = hdr->fwd_cnt;

    switch (hdr->op) {
        case VSOCK_OP_RESPONSE:
            if (c->state == 1) {
                c->state = 2;
                vsock_send_open_frame_locked(c);
            }
            break;
        case VSOCK_OP_RW:
            if (len > 0) {
                c->rx_cnt += len;
                c->fwd_cnt += len;
                if (c->rx_frame_len + len <= sizeof(c->rx_frame_buf)) {
                    memcpy(c->rx_frame_buf + c->rx_frame_len, payload, len);
                    c->rx_frame_len += len;
                    vsock_process_kwtty_frames_locked(c);
                }
                vsock_send_pkt_locked(c, VSOCK_OP_CREDIT_UPDATE, 0, NULL, 0);
            }
            break;
        case VSOCK_OP_CREDIT_REQUEST:
            vsock_send_pkt_locked(c, VSOCK_OP_CREDIT_UPDATE, 0, NULL, 0);
            break;
        case VSOCK_OP_SHUTDOWN:
            vsock_send_pkt_locked(c, VSOCK_OP_RST, 0, NULL, 0);
            if (c->is_pipes && c->completion) {
                UKExecCompletionBlock comp = c->completion;
                NSString *outStr = [[NSString alloc] initWithData:c->pipe_stdout encoding:NSUTF8StringEncoding] ?: @"";
                NSString *errStr = [[NSString alloc] initWithData:c->pipe_stderr encoding:NSUTF8StringEncoding] ?: @"";
                c->completion = nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    comp(outStr, errStr, 0);
                });
            }
            c->active = 0;
            c->state = 3;
            break;
        case VSOCK_OP_RST:
            if (c->is_pipes && c->completion) {
                UKExecCompletionBlock comp = c->completion;
                NSString *outStr = [[NSString alloc] initWithData:c->pipe_stdout encoding:NSUTF8StringEncoding] ?: @"";
                NSString *errStr = [[NSString alloc] initWithData:c->pipe_stderr encoding:NSUTF8StringEncoding] ?: @"";
                c->completion = nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    comp(outStr, errStr, -1);
                });
            }
            c->active = 0;
            c->state = 3;
            break;
        default:
            break;
    }
}

// ============================================================================
// 7. Coroutine Allocation & Task Switching
// ============================================================================

static void uk_coro_entry_trampoline(void) {
    wasm_rt_call_stack_depth = 0;
    uint64_t prev = g_current_coro->incoming_prev;
    uint64_t next = g_current_coro->task_id;
    w2c_unkernel_ret_from_fork(&g_inst, prev, next);
    abort();
}

static uk_coro_t *uk_alloc_coro(uint64_t task_id) {
    uint32_t active = 0;
    for (int i = 0; i < UK_MAX_COROS; i++) {
        if (g_coros[i].in_use && g_coros[i].dead && &g_coros[i] != g_current_coro) {
            g_coros[i].in_use = 0;
            g_coros[i].dead = 0;
            g_coros[i].task_id = 0;
        }
        if (g_coros[i].in_use) active++;
    }
    g_metrics.activeCoroutines = active + 1;
    for (int i = 0; i < UK_MAX_COROS; i++) {
        if (!g_coros[i].in_use && !g_coros[i].is_main) {
            if (!g_coros[i].stack) {
                g_coros[i].stack = (uint8_t *)malloc(UK_CORO_STACK_SIZE);
            }
            memset(&g_coros[i].ctx, 0, sizeof(co_ctx_t));
            uintptr_t sp = ((uintptr_t)(g_coros[i].stack + UK_CORO_STACK_SIZE)) & ~15ULL;
            g_coros[i].ctx.sp = sp;
            g_coros[i].ctx.x30 = (uint64_t)(uintptr_t)uk_coro_entry_trampoline;
            g_coros[i].task_id = task_id;
            g_coros[i].incoming_prev = 0;
            g_coros[i].call_stack_depth = 0;
            g_coros[i].in_use = 1;
            g_coros[i].dead = 0;
            return &g_coros[i];
        }
    }
    abort();
}

static uk_coro_t *uk_find_coro(uint64_t task_id) {
    for (int i = 0; i < UK_MAX_COROS; i++) {
        if (g_coros[i].in_use && !g_coros[i].dead && g_coros[i].task_id == task_id) {
            return &g_coros[i];
        }
    }
    return NULL;
}

// ============================================================================
// 8. wasm2c Imported Functions (wasi_snapshot_preview1 + unkernel + env)
// ============================================================================

wasm_rt_memory_t* w2c_env_memory(struct w2c_env* env) {
    return &g_memory;
}

static const char *g_kernel_args[] = { "vmlinux", "console=hvc0 rdinit=/init" };
#define G_KERNEL_ARGC 2

u32 w2c_wasi__snapshot__preview1_args_sizes_get(struct w2c_wasi__snapshot__preview1* w, u32 argc_ptr, u32 size_ptr) {
    *(uint32_t *)mem_ptr(argc_ptr) = G_KERNEL_ARGC;
    uint32_t total = 0;
    for (int i = 0; i < G_KERNEL_ARGC; i++) total += (uint32_t)strlen(g_kernel_args[i]) + 1;
    *(uint32_t *)mem_ptr(size_ptr) = total;
    return 0;
}

u32 w2c_wasi__snapshot__preview1_args_get(struct w2c_wasi__snapshot__preview1* w, u32 argv_ptr, u32 buf_ptr) {
    for (int i = 0; i < G_KERNEL_ARGC; i++) {
        *(uint32_t *)mem_ptr(argv_ptr + 4 * i) = buf_ptr;
        size_t len = strlen(g_kernel_args[i]) + 1;
        memcpy(mem_ptr(buf_ptr), g_kernel_args[i], len);
        buf_ptr += (uint32_t)len;
    }
    return 0;
}

u32 w2c_wasi__snapshot__preview1_clock_time_get(struct w2c_wasi__snapshot__preview1* w, u32 id, u64 precision, u32 time_ptr) {
    uint64_t t = (id == 0) ? realtime_ns() : monotonic_ns();
    memcpy(mem_ptr(time_ptr), &t, 8);
    return 0;
}

u32 w2c_wasi__snapshot__preview1_random_get(struct w2c_wasi__snapshot__preview1* w, u32 buf, u32 len) {
    arc4random_buf(mem_ptr(buf), len);
    return 0;
}

u32 w2c_wasi__snapshot__preview1_fd_write(struct w2c_wasi__snapshot__preview1* w, u32 fd, u32 iovs, u32 iovs_len, u32 nwritten_ptr) {
    if (fd != 1 && fd != 2) return 8;
    uint32_t total = 0;
    NSMutableData *outData = [NSMutableData data];
    for (uint32_t i = 0; i < iovs_len; i++) {
        uint32_t p = *(uint32_t *)mem_ptr(iovs + 8 * i);
        uint32_t len = *(uint32_t *)mem_ptr(iovs + 8 * i + 4);
        if (len > 0) {
            const uint8_t *bytes = mem_ptr(p);
            [outData appendBytes:bytes length:len];
            if (g_boot_prompt_ms == 0 && len >= 4) {
                for (uint32_t j = 0; j + 3 < len; j++) {
                    if ((bytes[j] == '~' && bytes[j+1] == ' ') ||
                        (bytes[j] == 'D' && bytes[j+1] == 'e' && bytes[j+2] == 'b' && bytes[j+3] == 'i')) {
                        g_boot_prompt_ms = monotonic_ns() / 1e6;
                        UKKernelBridge *b = g_bridge;
                        double ms = g_boot_prompt_ms;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSString *msg = [NSString stringWithFormat:@"Debian 13 (trixie) · Booted in %.0f ms", ms];
                            [b.delegate kernelDidUpdateState:UKKernelStateRunning statusMessage:msg];
                            NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
                            NSString *statusPath = [docDir stringByAppendingPathComponent:@"boot_status.txt"];
                            [[NSString stringWithFormat:@"RUNNING: %@\nBanner: %@\n", msg, b.kernelBanner] writeToFile:statusPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                        });
                        break;
                    }
                }
            }
            total += len;
        }
    }
    if (outData.length > 0) {
        UKKernelBridge *b = g_bridge;
        NSData *copy = [outData copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            [b.delegate kernelDidOutputConsoleData:copy];
        });
    }
    *(uint32_t *)mem_ptr(nwritten_ptr) = total;
    return 0;
}

u32 w2c_wasi__snapshot__preview1_fd_read(struct w2c_wasi__snapshot__preview1* w, u32 fd, u32 iovs, u32 iovs_len, u32 nread_ptr) {
    uint32_t total = 0;
    if (fd == 0) {
        pthread_mutex_lock(&g_lock);
        for (uint32_t i = 0; i < iovs_len; i++) {
            uint32_t p = *(uint32_t *)mem_ptr(iovs + 8 * i);
            uint32_t len = *(uint32_t *)mem_ptr(iovs + 8 * i + 4);
            size_t avail = g_stdin_tail - g_stdin_head;
            size_t take = (len < avail) ? len : avail;
            if (take > 0) {
                memcpy(mem_ptr(p), g_stdin_buf + g_stdin_head, take);
                g_stdin_head += take;
                if (g_stdin_head == g_stdin_tail) {
                    g_stdin_head = g_stdin_tail = 0;
                }
                total += (uint32_t)take;
            }
            if (take < len) break;
        }
        pthread_mutex_unlock(&g_lock);
        if (total == 0 && iovs_len > 0) return 6; // EAGAIN
    } else if (fd == 4 && g_initrd_open) {
        for (uint32_t i = 0; i < iovs_len; i++) {
            uint32_t p = *(uint32_t *)mem_ptr(iovs + 8 * i);
            uint32_t len = *(uint32_t *)mem_ptr(iovs + 8 * i + 4);
            size_t avail = g_initrd_size - g_initrd_pos;
            size_t take = (len < avail) ? len : avail;
            if (take > 0) {
                memcpy(mem_ptr(p), g_initrd_data + g_initrd_pos, take);
                g_initrd_pos += take;
                total += (uint32_t)take;
            }
            if (take < len) break;
        }
    } else {
        return 8;
    }
    *(uint32_t *)mem_ptr(nread_ptr) = total;
    return 0;
}

u32 w2c_wasi__snapshot__preview1_fd_close(struct w2c_wasi__snapshot__preview1* w, u32 fd) {
    if (fd == 4 && g_initrd_open) {
        g_initrd_open = 0;
        return 0;
    }
    return 8;
}

u32 w2c_wasi__snapshot__preview1_fd_filestat_get(struct w2c_wasi__snapshot__preview1* w, u32 fd, u32 buf) {
    memset(mem_ptr(buf), 0, 64);
    if (fd <= 2) {
        *mem_ptr(buf + 16) = 2;
        *(uint64_t *)mem_ptr(buf + 24) = 1;
        return 0;
    } else if (fd == 3) {
        *mem_ptr(buf + 16) = 3;
        *(uint64_t *)mem_ptr(buf + 24) = 1;
        return 0;
    } else if (fd == 4 && g_initrd_open) {
        *mem_ptr(buf + 16) = 4;
        *(uint64_t *)mem_ptr(buf + 24) = 1;
        *(uint64_t *)mem_ptr(buf + 32) = g_initrd_size;
        return 0;
    }
    return 8;
}

u32 w2c_wasi__snapshot__preview1_fd_prestat_get(struct w2c_wasi__snapshot__preview1* w, u32 fd, u32 buf) {
    if (fd == 3) {
        *(uint32_t *)mem_ptr(buf) = 0;
        *(uint32_t *)mem_ptr(buf + 4) = 1;
        return 0;
    }
    return 8;
}

u32 w2c_wasi__snapshot__preview1_path_open(struct w2c_wasi__snapshot__preview1* w, u32 dirfd, u32 dirflags, u32 path, u32 path_len, u32 oflags, u64 rights_base, u64 rights_inh, u32 fdflags, u32 opened_ptr) {
    if (dirfd != 3) return 8;
    char name[256];
    size_t n = path_len < 255 ? path_len : 255;
    memcpy(name, mem_ptr(path), n);
    name[n] = 0;
    const char *p = name;
    while (*p == '.' || *p == '/') p++;
    if (strcmp(p, "initrd") == 0 && g_initrd_data) {
        g_initrd_open = 1;
        g_initrd_pos = 0;
        *(uint32_t *)mem_ptr(opened_ptr) = 4;
        return 0;
    }
    return 44;
}

static void refresh_fb_shadow_locked(void) {
    if (g_fb_addr != 0 && g_fb_w > 0 && g_fb_h > 0 && g_fb_stride >= g_fb_w * 4) {
        uint64_t end = (uint64_t)g_fb_addr + (uint64_t)g_fb_stride * g_fb_h;
        if (end <= g_memory.size) {
            size_t pixels = (size_t)g_fb_w * g_fb_h;
            if (pixels > g_fb_rgba_cap) {
                g_fb_rgba_shadow = (uint32_t *)realloc(g_fb_rgba_shadow, pixels * 4);
                g_fb_rgba_cap = pixels;
            }
            const uint8_t *src_base = g_memory.data + g_fb_addr;
            for (uint32_t y = 0; y < g_fb_h; y++) {
                const uint32_t *src_row = (const uint32_t *)(src_base + y * g_fb_stride);
                uint32_t *dst_row = g_fb_rgba_shadow + y * g_fb_w;
                for (uint32_t x = 0; x < g_fb_w; x++) {
                    uint32_t px = src_row[x];
                    // XRGB8888 (0xXXRRGGBB) -> RGBA8888 little-endian (0xAABBGGRR)
                    dst_row[x] = 0xFF000000U | ((px & 0xFFU) << 16) | (px & 0xFF00U) | ((px >> 16) & 0xFFU);
                }
            }
        }
    }
}

u32 w2c_wasi__snapshot__preview1_poll_oneoff(struct w2c_wasi__snapshot__preview1* w, u32 inp, u32 out, u32 nsubs, u32 nevents_ptr) {
    if (nsubs == 0) return 28;
    pthread_mutex_lock(&g_lock);
    refresh_fb_shadow_locked();

    uint32_t nev = 0;
    uint64_t min_wait_ns = UINT64_MAX;
    for (uint32_t i = 0; i < nsubs; i++) {
        uint8_t *sub = mem_ptr(inp + 48 * i);
        uint64_t userdata = *(uint64_t *)sub;
        uint8_t tag = sub[8];
        if (tag == 0) {
            uint32_t clock_id = *(uint32_t *)(sub + 16);
            uint64_t timeout = *(uint64_t *)(sub + 24);
            uint16_t flags = *(uint16_t *)(sub + 40);
            uint64_t now = (clock_id == 0) ? realtime_ns() : monotonic_ns();
            uint64_t deadline = (flags & 1) ? timeout : (now + timeout);
            if (now >= deadline) {
                uint8_t *ev = mem_ptr(out + 32 * nev++);
                memset(ev, 0, 32);
                *(uint64_t *)ev = userdata;
                ev[10] = tag;
            } else {
                uint64_t rem = deadline - now;
                if (rem < min_wait_ns) min_wait_ns = rem;
            }
        } else if (tag == 1) {
            uint32_t fd = *(uint32_t *)(sub + 16);
            if (fd == 0 && g_stdin_tail > g_stdin_head) {
                uint8_t *ev = mem_ptr(out + 32 * nev++);
                memset(ev, 0, 32);
                *(uint64_t *)ev = userdata;
                ev[10] = tag;
                *(uint64_t *)(ev + 16) = g_stdin_tail - g_stdin_head;
            }
        }
    }

    uint32_t irq_word = *(uint32_t *)(g_memory.data + (uint32_t)g_inst.w2c_wasm_host_irqs);
    if (nev == 0 && irq_word == 0 && min_wait_ns > 0 && min_wait_ns != UINT64_MAX) {
        g_metrics.idles++;
        if (min_wait_ns > 16000000ULL) min_wait_ns = 16000000ULL;
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_nsec += (long)min_wait_ns;
        if (ts.tv_nsec >= 1000000000L) {
            ts.tv_sec += ts.tv_nsec / 1000000000L;
            ts.tv_nsec %= 1000000000L;
        }
        pthread_cond_timedwait(&g_cond, &g_lock, &ts);

        for (uint32_t i = 0; i < nsubs; i++) {
            uint8_t *sub = mem_ptr(inp + 48 * i);
            uint64_t userdata = *(uint64_t *)sub;
            uint8_t tag = sub[8];
            if (tag == 0) {
                uint32_t clock_id = *(uint32_t *)(sub + 16);
                uint64_t timeout = *(uint64_t *)(sub + 24);
                uint16_t flags = *(uint16_t *)(sub + 40);
                uint64_t now = (clock_id == 0) ? realtime_ns() : monotonic_ns();
                uint64_t deadline = (flags & 1) ? timeout : (now + timeout);
                if (now >= deadline) {
                    uint8_t *ev = mem_ptr(out + 32 * nev++);
                    memset(ev, 0, 32);
                    *(uint64_t *)ev = userdata;
                    ev[10] = tag;
                }
            } else if (tag == 1) {
                uint32_t fd = *(uint32_t *)(sub + 16);
                if (fd == 0 && g_stdin_tail > g_stdin_head) {
                    uint8_t *ev = mem_ptr(out + 32 * nev++);
                    memset(ev, 0, 32);
                    *(uint64_t *)ev = userdata;
                    ev[10] = tag;
                    *(uint64_t *)(ev + 16) = g_stdin_tail - g_stdin_head;
                }
            }
        }
    }
    *(uint32_t *)mem_ptr(nevents_ptr) = nev;
    pthread_mutex_unlock(&g_lock);
    return 0;
}

u32 w2c_wasi__snapshot__preview1_sched_yield(struct w2c_wasi__snapshot__preview1* w) {
    pthread_mutex_lock(&g_lock);
    g_metrics.yields++;
    refresh_fb_shadow_locked();
    pthread_mutex_unlock(&g_lock);
    return 0;
}

void w2c_wasi__snapshot__preview1_proc_exit(struct w2c_wasi__snapshot__preview1* w, u32 code) {
    pthread_mutex_lock(&g_lock);
    cow_save_overlay_locked();
    pthread_mutex_unlock(&g_lock);
    UKKernelBridge *b = g_bridge;
    dispatch_async(dispatch_get_main_queue(), ^{
        [b.delegate kernelDidUpdateState:(code == 253 ? UKKernelStatePanic : UKKernelStateHalted)
                           statusMessage:[NSString stringWithFormat:@"Halted (code %u)", code]];
    });
    pthread_exit(NULL);
}

u64 w2c_unkernel_wasm_switch_to(struct w2c_unkernel* u, u64 prev, u64 next, u32 is_new, u32 prev_dead) {
    g_metrics.switches++;
    uk_coro_t *from = g_current_coro;
    from->task_id = prev;
    from->call_stack_depth = wasm_rt_call_stack_depth;
    if (prev_dead) from->dead = 1;

    uk_coro_t *to = NULL;
    if (is_new) {
        uk_coro_t *old = uk_find_coro(next);
        if (old && old != from) old->dead = 1;
        to = uk_alloc_coro(next);
        to->incoming_prev = prev;
    } else {
        to = uk_find_coro(next);
        if (!to) abort();
        to->incoming_prev = prev;
    }

    g_current_coro = to;
    uk_co_switch(&from->ctx, &to->ctx);
    wasm_rt_call_stack_depth = g_current_coro->call_stack_depth;
    return g_current_coro->incoming_prev;
}

u32 w2c_unkernel_wasm_snapshot_point(struct w2c_unkernel* u, u32 res, u64 blocker, u64 map, u64 bits) {
    return (u32)(-16);
}

void w2c_unkernel_wasm_dump_stacktrace(struct w2c_unkernel* u, u64 buf, u64 max) {
    if (max > 0) *mem_ptr(buf) = 0;
}

u32 w2c_unkernel_wasm_driver_console_size(struct w2c_unkernel* u) {
    return g_console_size;
}

// --- kwblk: dev 0 = debian.erofs (RO), dev 1 = datadisk.kwsparse + COW (RW) ---
u32 w2c_unkernel_wasm_driver_block_info(struct w2c_unkernel* u, u32 dev, u64 info_ptr) {
    uint8_t *p = mem_ptr(info_ptr);
    if (dev == 0 && g_distro_fd >= 0) {
        *(uint64_t *)p = g_distro_size;
        *(uint32_t *)(p + 8) = 1; // F_RO
        *(uint32_t *)(p + 12) = 512;
        return 0;
    } else if (dev == 1 && g_datadisk_size > 0) {
        *(uint64_t *)p = g_datadisk_size;
        *(uint32_t *)(p + 8) = 2 | 4 | 8; // F_FLUSH | F_DISCARD | F_WRITE_ZEROES
        *(uint32_t *)(p + 12) = 512;
        return 0;
    }
    return (u32)(-19);
}

u64 w2c_unkernel_wasm_driver_block_reap(struct w2c_unkernel* u) {
    return 0;
}

u32 w2c_unkernel_wasm_driver_block_submit(struct w2c_unkernel* u, u64 req_ptr) {
    uint8_t *req = mem_ptr(req_ptr);
    uint32_t dev = *(uint32_t *)(req + 0);
    uint32_t op = *(uint32_t *)(req + 4);
    uint64_t sector = *(uint64_t *)(req + 8);
    uint64_t bytes = *(uint64_t *)(req + 16);
    uint32_t nseg = *(uint32_t *)(req + 24);
    uint64_t off = sector * 512ULL;

    if (dev == 0) {
        if (g_distro_fd < 0) return (u32)(-19);
        if (op == 2) return 0;
        if (op != 0) return (u32)(-30);
        if (off + bytes > g_distro_size) return (u32)(-5);
        uint64_t cur = off;
        for (uint32_t i = 0; i < nseg; i++) {
            uint64_t addr = *(uint64_t *)(req + 32 + 16 * i);
            uint64_t len = *(uint64_t *)(req + 32 + 16 * i + 8);
            ssize_t n = pread(g_distro_fd, mem_ptr(addr), (size_t)len, (off_t)cur);
            if (n != (ssize_t)len) return (u32)(-5);
            cur += len;
        }
        g_metrics.blockReads++;
        g_metrics.bytesRead += bytes;
        return 0;
    } else if (dev == 1) {
        if (g_datadisk_size == 0) return (u32)(-19);
        if (op == 2) { // OP_FLUSH
            return 0;
        }
        if (off + bytes > g_datadisk_size) return (u32)(-5);
        if (op == 3 || op == 4) { // OP_DISCARD / OP_WRITE_ZEROES
            uint64_t b0 = off / 4096ULL;
            uint64_t b1 = (off + bytes - 1) / 4096ULL;
            for (uint64_t b = b0; b <= b1; b++) {
                cow_blk_t *cb = cow_lookup(b);
                uint64_t s = (off > b * 4096ULL) ? (off - b * 4096ULL) : 0;
                uint64_t e = ((off + bytes) < (b + 1) * 4096ULL) ? (off + bytes - b * 4096ULL) : 4096ULL;
                if (cb) {
                    memset(cb->data + s, 0, (size_t)(e - s));
                    cb->dirty = 1;
                }
            }
            return 0;
        }
        uint64_t cur = off;
        for (uint32_t i = 0; i < nseg; i++) {
            uint64_t addr = *(uint64_t *)(req + 32 + 16 * i);
            uint64_t len = *(uint64_t *)(req + 32 + 16 * i + 8);
            uint8_t *seg = mem_ptr(addr);
            uint64_t rem = len;
            uint64_t seg_off = 0;
            while (rem > 0) {
                uint64_t blk_idx = cur / 4096ULL;
                uint64_t in_blk = cur % 4096ULL;
                uint64_t take = (4096ULL - in_blk < rem) ? (4096ULL - in_blk) : rem;
                if (op == 0) { // OP_READ
                    cow_blk_t *cb = cow_lookup(blk_idx);
                    if (cb) memcpy(seg + seg_off, cb->data + in_blk, (size_t)take);
                    else memset(seg + seg_off, 0, (size_t)take);
                } else if (op == 1) { // OP_WRITE
                    cow_blk_t *cb = cow_get_or_create(blk_idx, 1);
                    memcpy(cb->data + in_blk, seg + seg_off, (size_t)take);
                } else {
                    return (u32)(-95);
                }
                cur += take;
                seg_off += take;
                rem -= take;
            }
        }
        if (op == 0) {
            g_metrics.blockReads++;
            g_metrics.bytesRead += bytes;
        } else if (op == 1) {
            g_metrics.blockWrites++;
            g_metrics.bytesWritten += bytes;
        }
        return 0;
    }
    return (u32)(-19);
}

// --- kwfb (/dev/fb0) ---
u64 w2c_unkernel_wasm_driver_fb_init(struct w2c_unkernel* u) {
    return 0;
}

u32 w2c_unkernel_wasm_driver_fb_mode(struct w2c_unkernel* u) {
    return ((g_fb_wanted_w & 0xFFFFU) << 16) | (g_fb_wanted_h & 0xFFFFU);
}

u32 w2c_unkernel_wasm_driver_fb_attach(struct w2c_unkernel* u, u64 px, u32 w, u32 h, u32 stride, u32 fmt) {
    pthread_mutex_lock(&g_lock);
    if (px != 0 && w > 0 && h > 0) {
        g_fb_addr = (uint32_t)px;
        g_fb_w = w;
        g_fb_h = h;
        g_fb_stride = stride;
        g_fb_format = fmt;
        refresh_fb_shadow_locked();
    } else {
        g_fb_addr = 0;
        g_fb_w = 0;
        g_fb_h = 0;
        g_fb_stride = 0;
    }
    BOOL attached = (g_fb_addr != 0);
    CGSize modeSize = CGSizeMake(g_fb_w, g_fb_h);
    pthread_mutex_unlock(&g_lock);

    UKKernelBridge *b = g_bridge;
    dispatch_async(dispatch_get_main_queue(), ^{
        [b.delegate kernelDidChangeFramebufferMode:modeSize attached:attached];
    });
    return 0;
}

// --- kwinput (/dev/input/event0..2) ---
u64 w2c_unkernel_wasm_driver_input_init(struct w2c_unkernel* u) {
    return 0;
}

u64 w2c_unkernel_wasm_driver_input_read(struct w2c_unkernel* u, u64 buf, u64 max) {
    pthread_mutex_lock(&g_lock);
    size_t avail = g_input_tail - g_input_head;
    size_t take = ((size_t)max < avail) ? (size_t)max : avail;
    if (take > 0) {
        memcpy(mem_ptr(buf), &g_input_q[g_input_head], take * sizeof(uk_input_ev_t));
        g_input_head += take;
        if (g_input_head == g_input_tail) {
            g_input_head = g_input_tail = 0;
        } else if (g_input_head >= 256) {
            size_t rem = g_input_tail - g_input_head;
            memmove(&g_input_q[0], &g_input_q[g_input_head], rem * sizeof(uk_input_ev_t));
            g_input_head = 0;
            g_input_tail = rem;
        }
    }
    pthread_mutex_unlock(&g_lock);
    return (u64)take;
}

void w2c_unkernel_wasm_driver_input_state(struct w2c_unkernel* u, u32 mask) {
    pthread_mutex_lock(&g_lock);
    g_input_mask = mask;
    pthread_mutex_unlock(&g_lock);
    BOOL kb = (mask & 1) != 0;
    BOOL ms = (mask & 2) != 0;
    BOOL tb = (mask & 4) != 0;
    UKKernelBridge *b = g_bridge;
    dispatch_async(dispatch_get_main_queue(), ^{
        [b.delegate kernelDidUpdateInputStateKeyboard:kb mouse:ms tablet:tb];
    });
}

// --- kwvsock (AF_VSOCK, Guest CID 3 <-> Host CID 2) ---
u32 w2c_unkernel_wasm_driver_vsock_init(struct w2c_unkernel* u, u32 cid, u32 max) {
    return 0;
}

u32 w2c_unkernel_wasm_driver_vsock_keep(struct w2c_unkernel* u, u32 gp, u32 hp) {
    return 0;
}

u32 w2c_unkernel_wasm_driver_vsock_rx_len(struct w2c_unkernel* u) {
    pthread_mutex_lock(&g_lock);
    uint32_t len = g_vsock_rx_head ? g_vsock_rx_head->len : 0;
    pthread_mutex_unlock(&g_lock);
    return len;
}

u32 w2c_unkernel_wasm_driver_vsock_recv(struct w2c_unkernel* u, u64 buf, u32 max) {
    pthread_mutex_lock(&g_lock);
    vsock_pkt_t *pkt = g_vsock_rx_head;
    if (!pkt) {
        pthread_mutex_unlock(&g_lock);
        return 0;
    }
    g_vsock_rx_head = pkt->next;
    if (!g_vsock_rx_head) g_vsock_rx_tail = NULL;
    uint32_t copy_len = (pkt->len < max) ? pkt->len : max;
    if (buf) memcpy(mem_ptr(buf), pkt->data, copy_len);
    uint32_t total = pkt->len;
    free(pkt->data);
    free(pkt);
    pthread_mutex_unlock(&g_lock);
    return total;
}

u32 w2c_unkernel_wasm_driver_vsock_send(struct w2c_unkernel* u, u64 hdr_ptr, u64 data_ptr, u32 len) {
    pthread_mutex_lock(&g_lock);
    g_metrics.vsockTxPackets++;
    virtio_vsock_hdr_t hdr;
    memcpy(&hdr, mem_ptr(hdr_ptr), VSOCK_HDR_SIZE);
    const uint8_t *payload = len ? mem_ptr(data_ptr) : NULL;
    vsock_handle_guest_pkt_locked(&hdr, payload, len);
    pthread_mutex_unlock(&g_lock);
    return 0;
}

// --- Remaining Stubs (JIT off, Net/Sound/Shm/Virtio/Serial/USB/BT/Camera off, ABI v4) ---
u32 w2c_unkernel_kw_host_jit_caps(struct w2c_unkernel* u) { return 0; }
u32 w2c_unkernel_kw_host_jit_compile(struct w2c_unkernel* u, u64 a, u64 b, u32 c, u32 d) { return (u32)(-1); }
void w2c_unkernel_kw_host_jit_free(struct w2c_unkernel* u, u32 slot) {}

u64 w2c_unkernel_wasm_driver_net_init(struct w2c_unkernel* u, u64 mac) {
    if (mac + 6 > g_memory.size) return (u64)(-14LL);
    [[UKNetStack sharedStack] configureWithRaiseIrqBlock:^{
        pthread_mutex_lock(&g_lock);
        raise_irq_locked(IRQ_NET);
        pthread_mutex_unlock(&g_lock);
    }];
    [[UKNetStack sharedStack] getMacAddress:mem_ptr(mac)];
    return 0;
}
u64 w2c_unkernel_wasm_driver_net_rx_len(struct w2c_unkernel* u) {
    return (u64)[[UKNetStack sharedStack] peekRxFrameLength];
}
u64 w2c_unkernel_wasm_driver_net_recv(struct w2c_unkernel* u, u64 buf, u64 max) {
    size_t clamped = (max > 65536ULL) ? 65536U : (size_t)max;
    if (buf && (buf + clamped > g_memory.size)) return 0;
    return (u64)[[UKNetStack sharedStack] dequeueRxFrameIntoBuffer:(buf ? mem_ptr(buf) : NULL) maxLength:clamped];
}
u64 w2c_unkernel_wasm_driver_net_send(struct w2c_unkernel* u, u64 buf, u64 len) {
    if (buf && len > 0 && len <= 65536ULL && (buf + len <= g_memory.size)) {
        [[UKNetStack sharedStack] handleTxFrame:mem_ptr(buf) length:(size_t)len];
    }
    return len;
}

u32 w2c_unkernel_wasm_driver_shm_init(struct w2c_unkernel* u, u32 s) { return (u32)(-19); }
void w2c_unkernel_wasm_driver_shm_attach(struct w2c_unkernel* u, u32 a, u32 b, u32 c, u64 d, u64 e, u32 f) {}
void w2c_unkernel_wasm_driver_shm_detach(struct w2c_unkernel* u, u32 id) {}
void w2c_unkernel_wasm_driver_shm_reply(struct w2c_unkernel* u, u32 tag, u32 res) {}
u32 w2c_unkernel_wasm_driver_shm_request(struct w2c_unkernel* u, u64 buf, u32 max) { return 0; }

u64 w2c_unkernel_wasm_driver_sound_init(struct w2c_unkernel* u) { return (u64)(-19LL); }
void w2c_unkernel_wasm_driver_sound_event(struct w2c_unkernel* u, u32 e, u32 r, u32 c, u32 f) {}
void w2c_unkernel_wasm_driver_sound_capture_event(struct w2c_unkernel* u, u32 e, u32 r, u32 c, u32 f) {}
u64 w2c_unkernel_wasm_driver_sound_read(struct w2c_unkernel* u, u64 buf, u64 bytes) { return 0; }
u64 w2c_unkernel_wasm_driver_sound_write(struct w2c_unkernel* u, u64 buf, u64 bytes) { return 0; }

u32 w2c_unkernel_wasm_driver_serial_init(struct w2c_unkernel* u) { return (u32)(-19); }
u32 w2c_unkernel_wasm_driver_serial_open(struct w2c_unkernel* u, u32 port) { return (u32)(-19); }
void w2c_unkernel_wasm_driver_serial_close(struct w2c_unkernel* u, u32 port) {}
void w2c_unkernel_wasm_driver_serial_config(struct w2c_unkernel* u, u32 port, u32 baud, u32 cfg) {}
u32 w2c_unkernel_wasm_driver_serial_read(struct w2c_unkernel* u, u32 port, u64 buf, u32 max) { return 0; }
u32 w2c_unkernel_wasm_driver_serial_write(struct w2c_unkernel* u, u32 port, u64 buf, u32 len) { return 0; }
void w2c_unkernel_wasm_driver_serial_set_signals(struct w2c_unkernel* u, u32 port, u32 signals) {}
u32 w2c_unkernel_wasm_driver_serial_status(struct w2c_unkernel* u, u32 port) { return 0; }

u32 w2c_unkernel_wasm_driver_usb_init(struct w2c_unkernel* u) { return (u32)(-19); }
u32 w2c_unkernel_wasm_driver_usb_changed(struct w2c_unkernel* u) { return 0; }
u32 w2c_unkernel_wasm_driver_usb_port(struct w2c_unkernel* u, u32 slot) { return 0; }
u32 w2c_unkernel_wasm_driver_usb_port_op(struct w2c_unkernel* u, u32 slot, u32 op) { return (u32)(-19); }
u32 w2c_unkernel_wasm_driver_usb_submit(struct w2c_unkernel* u, u64 ptr) { return (u32)(-19); }
void w2c_unkernel_wasm_driver_usb_cancel(struct w2c_unkernel* u, u32 id) {}
u32 w2c_unkernel_wasm_driver_usb_reap(struct w2c_unkernel* u, u64 ptr, u32 max) { return 0; }

u64 w2c_unkernel_wasm_driver_camera_init(struct w2c_unkernel* u) { return (u64)(-19LL); }
void w2c_unkernel_wasm_driver_camera_stream(struct w2c_unkernel* u, u32 fourcc, u32 w, u32 h, u32 num, u32 den, u32 bitrate, u32 gop) {}
u64 w2c_unkernel_wasm_driver_camera_frame(struct w2c_unkernel* u, u64 buf, u64 bytes, u64 idp, u64 chunkp) { return 0; }

u32 w2c_unkernel_wasm_driver_bt_init(struct w2c_unkernel* u) { return (u32)(-19); }
u32 w2c_unkernel_wasm_driver_bt_status(struct w2c_unkernel* u) { return 0; }
u32 w2c_unkernel_wasm_driver_bt_info(struct w2c_unkernel* u, u32 id) { return (u32)(-19); }
u32 w2c_unkernel_wasm_driver_bt_open(struct w2c_unkernel* u, u32 id) { return (u32)(-19); }
void w2c_unkernel_wasm_driver_bt_close(struct w2c_unkernel* u, u32 id) {}
u32 w2c_unkernel_wasm_driver_bt_send(struct w2c_unkernel* u, u32 id, u64 buf, u32 len) { return (u32)(-19); }
u32 w2c_unkernel_wasm_driver_bt_rx_len(struct w2c_unkernel* u, u32 id) { return 0; }
u32 w2c_unkernel_wasm_driver_bt_recv(struct w2c_unkernel* u, u32 id, u64 buf, u32 max) { return 0; }

u32 w2c_unkernel_wasm_driver_virtio_init(struct w2c_unkernel* u, u32 idx) { return 0; }
void w2c_unkernel_wasm_driver_virtio_config(struct w2c_unkernel* u, u32 d, u32 o, u64 b, u32 l, u32 w) {}
u64 w2c_unkernel_wasm_driver_virtio_features(struct w2c_unkernel* u, u32 d) { return 0; }
u32 w2c_unkernel_wasm_driver_virtio_interrupt(struct w2c_unkernel* u, u32 d) { return 0; }
void w2c_unkernel_wasm_driver_virtio_notify(struct w2c_unkernel* u, u32 d, u32 q) {}
u32 w2c_unkernel_wasm_driver_virtio_queue_max(struct w2c_unkernel* u, u32 d, u32 q) { return 0; }
u32 w2c_unkernel_wasm_driver_virtio_queue_set(struct w2c_unkernel* u, u32 d, u32 q, u32 n, u64 desc, u64 avail, u64 used) { return 0; }
u32 w2c_unkernel_wasm_driver_virtio_set_features(struct w2c_unkernel* u, u32 d, u64 f) { return 0; }
void w2c_unkernel_wasm_driver_virtio_status(struct w2c_unkernel* u, u32 d, u32 s) {}

// ============================================================================
// 9. Objective-C Bridge Implementation
// ============================================================================

@interface UKKernelBridge ()
@property (nonatomic, readwrite) UKKernelState state;
@property (nonatomic, readwrite, copy) NSString *kernelBanner;
@end

@implementation UKKernelBridge

+ (instancetype)sharedBridge {
    static UKKernelBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[UKKernelBridge alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = UKKernelStateStopped;
        _kernelBanner = @"Linux 7.3.4+ (unkernel@unkernel) aarch64";
        g_bridge = self;
    }
    return self;
}

- (BOOL)isFramebufferAttached {
    return g_fb_addr != 0 && g_fb_w > 0 && g_fb_h > 0;
}

- (CGSize)framebufferSize {
    return CGSizeMake(g_fb_w, g_fb_h);
}

- (BOOL)isEvdevKeyboardOpen {
    return (g_input_mask & 1) != 0;
}

- (BOOL)isEvdevMouseOpen {
    return (g_input_mask & 2) != 0;
}

- (BOOL)isEvdevTabletOpen {
    return (g_input_mask & 4) != 0;
}

- (void)startKernelWithMemoryMiB:(uint32_t)memoryMiB {
    if (self.state == UKKernelStateBooting || self.state == UKKernelStateRunning) {
        return;
    }
    self.state = UKKernelStateBooting;
    [self.delegate kernelDidUpdateState:UKKernelStateBooting statusMessage:@"Starting Linux 7.3.4+ (Debian 13)..."];

    NSString *initrdPath = [[NSBundle mainBundle] pathForResource:@"unkernel" ofType:@"initrd"];
    NSString *distroPath = [[NSBundle mainBundle] pathForResource:@"debian" ofType:@"erofs"];
    NSString *sparsePath = [[NSBundle mainBundle] pathForResource:@"datadisk" ofType:@"kwsparse"];

    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *overlayFile = [docs.firstObject stringByAppendingPathComponent:@"debian_cow.overlay"];
    strncpy(g_overlay_path, overlayFile.UTF8String, sizeof(g_overlay_path) - 1);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 8 * 1024 * 1024);
    pthread_t tid;

    NSDictionary *params = @{
        @"mem": @(memoryMiB),
        @"initrd": initrdPath ?: @"",
        @"distro": distroPath ?: @"",
        @"sparse": sparsePath ?: @""
    };
    void *retainedParams = (__bridge_retained void *)params;

    pthread_create(&tid, &attr, uk_kernel_thread_main, retainedParams);
    pthread_detach(tid);
    pthread_attr_destroy(&attr);
}

static void *uk_kernel_thread_main(void *arg) {
    NSDictionary *params = (__bridge_transfer NSDictionary *)arg;
    uint32_t memMiB = [params[@"mem"] unsignedIntValue];
    NSString *initrdPath = params[@"initrd"];
    NSString *distroPath = params[@"distro"];
    NSString *sparsePath = params[@"sparse"];

    g_boot_start_ns = 0;
    g_boot_start_ns = monotonic_ns();

    NSData *initrd = [NSData dataWithContentsOfFile:initrdPath];
    if (initrd.length > 0) {
        g_initrd_size = initrd.length;
        g_initrd_data = (uint8_t *)malloc(g_initrd_size);
        memcpy(g_initrd_data, initrd.bytes, g_initrd_size);
    }

    if (distroPath.length > 0) {
        g_distro_fd = open(distroPath.UTF8String, O_RDONLY);
        if (g_distro_fd >= 0) {
            struct stat st;
            if (fstat(g_distro_fd, &st) == 0) {
                g_distro_size = (uint64_t)st.st_size;
            }
        }
    }

    if (sparsePath.length > 0) {
        cow_load_kwsparse(sparsePath.UTF8String);
        cow_load_overlay(g_overlay_path);
    }

    wasm_rt_init();
    uint64_t pages = ((uint64_t)memMiB * 1024ULL * 1024ULL) / 65536ULL;
    wasm_rt_allocate_memory(&g_memory, pages, pages, false, 65536);

    memset(g_coros, 0, sizeof(g_coros));
    g_coros[0].in_use = 1;
    g_coros[0].is_main = 1;
    g_current_coro = &g_coros[0];

    wasm2c_unkernel_instantiate(&g_inst, NULL, NULL, NULL);

    const char *bannerC = (const char *)(g_memory.data + (uint32_t)g_inst.w2c_linux_banner);
    NSString *bannerStr = [[NSString stringWithUTF8String:bannerC ?: ""] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    UKKernelBridge *b = g_bridge;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (bannerStr.length > 0) b.kernelBanner = bannerStr;
    });

    w2c_unkernel_0x5Fstart(&g_inst);
    return NULL;
}

- (void)sendConsoleInput:(NSData *)data {
    if (data.length == 0) return;
    pthread_mutex_lock(&g_lock);
    if (g_stdin_head == g_stdin_tail) {
        g_stdin_head = g_stdin_tail = 0;
    }
    size_t space = sizeof(g_stdin_buf) - g_stdin_tail;
    size_t take = (data.length < space) ? data.length : space;
    if (take > 0) {
        memcpy(g_stdin_buf + g_stdin_tail, data.bytes, take);
        g_stdin_tail += take;
        raise_irq_locked(IRQ_CONSOLE);
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)sendConsoleText:(NSString *)text {
    NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (d) [self sendConsoleInput:d];
}

- (void)setConsoleColumns:(uint16_t)cols rows:(uint16_t)rows {
    if (cols == 0 || rows == 0) return;
    pthread_mutex_lock(&g_lock);
    uint32_t sz = ((uint32_t)rows << 16) | (uint32_t)cols;
    if (sz != g_console_size) {
        g_console_size = sz;
        raise_irq_locked(IRQ_CONSOLE);
    }
    pthread_mutex_unlock(&g_lock);
}

// --- kwtty Multi-PTY & Background Command Execution ---

- (uint32_t)spawnPtySessionWithRows:(uint16_t)rows
                               cols:(uint16_t)cols
                            command:(nullable NSString *)command {
    pthread_mutex_lock(&g_lock);
    uk_vsock_conn_t *c = NULL;
    for (int i = 0; i < UK_MAX_VSOCK_CONNS; i++) {
        if (!g_vsock_conns[i].active) {
            c = &g_vsock_conns[i];
            break;
        }
    }
    if (!c) {
        pthread_mutex_unlock(&g_lock);
        return 0;
    }
    uint32_t sid = g_next_session_id++;
    uint32_t lport = g_next_host_port++;
    memset(c, 0, sizeof(*c));
    c->active = 1;
    c->state = 1;
    c->session_id = sid;
    c->local_port = lport;
    c->remote_port = KWTTY_PORT;
    c->rows = rows > 0 ? rows : 24;
    c->cols = cols > 0 ? cols : 80;
    c->is_pipes = 0;
    if (command.length > 0) {
        strncpy(c->command, command.UTF8String, sizeof(c->command) - 1);
    }
    vsock_send_pkt_locked(c, VSOCK_OP_REQUEST, 0, NULL, 0);
    pthread_mutex_unlock(&g_lock);
    return sid;
}

- (void)sendPtyInput:(NSData *)data session:(uint32_t)sessionId {
    if (data.length == 0 || data.length > 4096) return;
    pthread_mutex_lock(&g_lock);
    for (int i = 0; i < UK_MAX_VSOCK_CONNS; i++) {
        uk_vsock_conn_t *c = &g_vsock_conns[i];
        if (c->active && c->session_id == sessionId) {
            uint8_t frame[4100];
            uint16_t len = (uint16_t)data.length;
            frame[0] = KWTTY_DATA;
            frame[1] = 0;
            frame[2] = len & 0xff;
            frame[3] = (len >> 8) & 0xff;
            memcpy(frame + 4, data.bytes, len);
            if (c->state == 2) {
                c->tx_cnt += 4 + len;
                vsock_send_pkt_locked(c, VSOCK_OP_RW, 0, frame, 4 + len);
            } else if (c->tx_pending_len + 4 + len <= sizeof(c->tx_pending)) {
                memcpy(c->tx_pending + c->tx_pending_len, frame, 4 + len);
                c->tx_pending_len += 4 + len;
            }
            break;
        }
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)resizePtySession:(uint32_t)sessionId rows:(uint16_t)rows cols:(uint16_t)cols {
    pthread_mutex_lock(&g_lock);
    for (int i = 0; i < UK_MAX_VSOCK_CONNS; i++) {
        uk_vsock_conn_t *c = &g_vsock_conns[i];
        if (c->active && c->session_id == sessionId && c->state == 2) {
            c->rows = rows;
            c->cols = cols;
            uint8_t frame[12] = {
                KWTTY_RESIZE, 0, 8, 0,
                (uint8_t)(rows & 0xff), (uint8_t)(rows >> 8),
                (uint8_t)(cols & 0xff), (uint8_t)(cols >> 8),
                0, 0, 0, 0
            };
            c->tx_cnt += 12;
            vsock_send_pkt_locked(c, VSOCK_OP_RW, 0, frame, 12);
            break;
        }
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)closePtySession:(uint32_t)sessionId {
    pthread_mutex_lock(&g_lock);
    for (int i = 0; i < UK_MAX_VSOCK_CONNS; i++) {
        uk_vsock_conn_t *c = &g_vsock_conns[i];
        if (c->active && c->session_id == sessionId) {
            vsock_send_pkt_locked(c, VSOCK_OP_RST, 0, NULL, 0);
            c->active = 0;
            c->state = 3;
            break;
        }
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)execCommand:(NSString *)shellCommand
         completion:(void (^)(NSString *stdoutText, NSString *stderrText, int exitCode))completion {
    pthread_mutex_lock(&g_lock);
    uk_vsock_conn_t *c = NULL;
    for (int i = 0; i < UK_MAX_VSOCK_CONNS; i++) {
        if (!g_vsock_conns[i].active) {
            c = &g_vsock_conns[i];
            break;
        }
    }
    if (!c) {
        pthread_mutex_unlock(&g_lock);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(@"", @"No free vsock slots", -1);
        });
        return;
    }
    uint32_t sid = g_next_session_id++;
    uint32_t lport = g_next_host_port++;
    memset(c, 0, sizeof(*c));
    c->active = 1;
    c->state = 1;
    c->session_id = sid;
    c->local_port = lport;
    c->remote_port = KWTTY_PORT;
    c->rows = 24;
    c->cols = 80;
    c->is_pipes = 1;
    c->pipe_stdout = [NSMutableData data];
    c->pipe_stderr = [NSMutableData data];
    c->completion = [completion copy];
    strncpy(c->command, shellCommand.UTF8String, sizeof(c->command) - 1);
    vsock_send_pkt_locked(c, VSOCK_OP_REQUEST, 0, NULL, 0);
    pthread_mutex_unlock(&g_lock);
}

// --- Framebuffer (/dev/fb0) Snapshot & Mode ---

- (nullable CGImageRef)copyCurrentFramebufferImage {
    pthread_mutex_lock(&g_lock);
    if (g_fb_addr == 0 || g_fb_w == 0 || g_fb_h == 0 || !g_fb_rgba_shadow) {
        pthread_mutex_unlock(&g_lock);
        return NULL;
    }
    uint32_t w = g_fb_w;
    uint32_t h = g_fb_h;
    size_t bytes = (size_t)w * h * 4;
    void *copyBuf = malloc(bytes);
    memcpy(copyBuf, g_fb_rgba_shadow, bytes);
    pthread_mutex_unlock(&g_lock);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(copyBuf, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGImageRef img = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(copyBuf);
    return img;
}

- (void)setPreferredDisplaySize:(CGSize)size {
    pthread_mutex_lock(&g_lock);
    uint32_t w = (uint32_t)MAX(320, MIN(1920, (int)size.width));
    uint32_t h = (uint32_t)MAX(240, MIN(1200, (int)size.height));
    g_fb_wanted_w = w;
    g_fb_wanted_h = h;
    pthread_mutex_unlock(&g_lock);
}

// --- Evdev Input Injection ---

static void queue_input_event_locked(uint16_t dev, uint16_t type, uint16_t code, int32_t val) {
    if (g_input_tail < UK_MAX_INPUT_EVS - 2) {
        g_input_q[g_input_tail++] = (uk_input_ev_t){ dev, type, code, 0, val };
        g_input_q[g_input_tail++] = (uk_input_ev_t){ dev, 0, 0, 0, 0 }; // EV_SYN, SYN_REPORT
        raise_irq_locked(IRQ_INPUT);
    }
}

- (void)sendKeyCode:(uint16_t)linuxKeyCode pressed:(BOOL)pressed {
    pthread_mutex_lock(&g_lock);
    if (g_input_mask & 1) {
        queue_input_event_locked(0, 1, linuxKeyCode, pressed ? 1 : 0);
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)sendTabletMoveNormalizedX:(CGFloat)nx normalizedY:(CGFloat)ny {
    pthread_mutex_lock(&g_lock);
    if (g_input_mask & 4) {
        CGFloat cx = MAX(0.0, MIN(1.0, nx));
        CGFloat cy = MAX(0.0, MIN(1.0, ny));
        int32_t ax = (int32_t)MAX(0, MIN(32767, (int)floor(cx * 32768.0)));
        int32_t ay = (int32_t)MAX(0, MIN(32767, (int)floor(cy * 32768.0)));
        if (g_input_tail < UK_MAX_INPUT_EVS - 3) {
            g_input_q[g_input_tail++] = (uk_input_ev_t){ 2, 3, 0, 0, ax }; // EV_ABS, ABS_X
            g_input_q[g_input_tail++] = (uk_input_ev_t){ 2, 3, 1, 0, ay }; // EV_ABS, ABS_Y
            g_input_q[g_input_tail++] = (uk_input_ev_t){ 2, 0, 0, 0, 0 };  // EV_SYN
            raise_irq_locked(IRQ_INPUT);
        }
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)sendTabletButton:(uint16_t)buttonCode pressed:(BOOL)pressed {
    pthread_mutex_lock(&g_lock);
    if (g_input_mask & 4) {
        queue_input_event_locked(2, 1, buttonCode, pressed ? 1 : 0);
    } else if (g_input_mask & 2) {
        queue_input_event_locked(1, 1, buttonCode, pressed ? 1 : 0);
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)sendRelativeMouseDeltaX:(int)dx deltaY:(int)dy {
    pthread_mutex_lock(&g_lock);
    if (g_input_mask & 2) {
        if (g_input_tail < UK_MAX_INPUT_EVS - 3) {
            if (dx != 0) g_input_q[g_input_tail++] = (uk_input_ev_t){ 1, 2, 0, 0, dx };
            if (dy != 0) g_input_q[g_input_tail++] = (uk_input_ev_t){ 1, 2, 1, 0, dy };
            g_input_q[g_input_tail++] = (uk_input_ev_t){ 1, 0, 0, 0, 0 };
            raise_irq_locked(IRQ_INPUT);
        }
    }
    pthread_mutex_unlock(&g_lock);
}

- (void)sendMouseButton:(uint16_t)buttonCode pressed:(BOOL)pressed {
    pthread_mutex_lock(&g_lock);
    if (g_input_mask & 2) {
        queue_input_event_locked(1, 1, buttonCode, pressed ? 1 : 0);
    }
    pthread_mutex_unlock(&g_lock);
}

// --- Metrics & Disk Persistence ---

- (UKKernelMetrics)currentMetrics {
    pthread_mutex_lock(&g_lock);
    UKKernelMetrics m = g_metrics;
    m.uptimeMs = monotonic_ns() / 1e6;
    m.bootPromptMs = g_boot_prompt_ms;
    pthread_mutex_unlock(&g_lock);
    return m;
}

- (void)syncDisks {
    pthread_mutex_lock(&g_lock);
    raise_irq_locked(IRQ_SYNC);
    cow_save_overlay_locked();
    pthread_mutex_unlock(&g_lock);
}

- (void)resetPersistentOverlay {
    pthread_mutex_lock(&g_lock);
    if (g_overlay_path[0]) {
        unlink(g_overlay_path);
    }
    pthread_mutex_unlock(&g_lock);
}

@end
