// SPDX-License-Identifier: MIT
// User-Space Virtual Network Stack (SLIRP-lite: ARP, DHCP, ICMP, UDP/DNS, TCP NAT)

#import <Foundation/Foundation.h>
#include <stdint.h>
#include <stddef.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^UKNetRxRaiseBlock)(void);

@interface UKNetStack : NSObject

+ (instancetype)sharedStack;

- (void)configureWithRaiseIrqBlock:(UKNetRxRaiseBlock)raiseBlock;
- (void)getMacAddress:(uint8_t *)macOut;
- (void)handleTxFrame:(const uint8_t *)frame length:(size_t)length;
- (size_t)peekRxFrameLength;
- (size_t)dequeueRxFrameIntoBuffer:(uint8_t * _Nullable)buffer maxLength:(size_t)maxLength;

@end

NS_ASSUME_NONNULL_END
