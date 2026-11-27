// SPDX-License-Identifier: MIT
// Pure C/Objective-C Host Runtime for unkernel.wasm (wasm2c static build)

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, UKKernelState) {
    UKKernelStateStopped = 0,
    UKKernelStateBooting,
    UKKernelStateRunning,
    UKKernelStateHalted,
    UKKernelStatePanic
};

typedef struct {
    uint64_t switches;
    uint64_t idles;
    uint64_t yields;
    uint64_t blockReads;
    uint64_t blockWrites;
    uint64_t bytesRead;
    uint64_t bytesWritten;
    uint64_t vsockTxPackets;
    uint64_t vsockRxPackets;
    uint32_t activeCoroutines;
    uint32_t cowBlocksModified;
    double uptimeMs;
    double bootPromptMs;
} UKKernelMetrics;

@protocol UKKernelBridgeDelegate <NSObject>
- (void)kernelDidUpdateState:(UKKernelState)state statusMessage:(NSString *)message;
- (void)kernelDidOutputConsoleData:(NSData *)data;
- (void)kernelDidOutputPtySession:(uint32_t)sessionId data:(NSData *)data;
- (void)kernelDidClosePtySession:(uint32_t)sessionId exitCode:(int)code;
- (void)kernelDidChangeFramebufferMode:(CGSize)size attached:(BOOL)attached;
- (void)kernelDidUpdateInputStateKeyboard:(BOOL)kbOpen mouse:(BOOL)mouseOpen tablet:(BOOL)tabletOpen;
@end

@interface UKKernelBridge : NSObject

@property (nonatomic, weak, nullable) id<UKKernelBridgeDelegate> delegate;
@property (nonatomic, readonly) UKKernelState state;
@property (nonatomic, readonly, copy) NSString *kernelBanner;
@property (nonatomic, readonly) BOOL isFramebufferAttached;
@property (nonatomic, readonly) CGSize framebufferSize;
@property (nonatomic, readonly) BOOL isEvdevKeyboardOpen;
@property (nonatomic, readonly) BOOL isEvdevMouseOpen;
@property (nonatomic, readonly) BOOL isEvdevTabletOpen;

+ (instancetype)sharedBridge;

/// Starts booting Linux 7.3.4 + Debian 13 (trixie) on a dedicated kernel thread.
- (void)startKernelWithMemoryMiB:(uint32_t)memoryMiB;

/// Console (hvc0) I/O
- (void)sendConsoleInput:(NSData *)data;
- (void)sendConsoleText:(NSString *)text;
- (void)setConsoleColumns:(uint16_t)cols rows:(uint16_t)rows;

/// kwtty over AF_VSOCK (port 1022): spawn extra interactive PTYs or run background commands
- (uint32_t)spawnPtySessionWithRows:(uint16_t)rows
                               cols:(uint16_t)cols
                            command:(nullable NSString *)command;
- (void)sendPtyInput:(NSData *)data session:(uint32_t)sessionId;
- (void)resizePtySession:(uint32_t)sessionId rows:(uint16_t)rows cols:(uint16_t)cols;
- (void)closePtySession:(uint32_t)sessionId;

/// Execute a non-interactive command over kwtty PIPES (does not touch hvc0 console)
- (void)execCommand:(NSString *)shellCommand
         completion:(void (^)(NSString *stdoutText, NSString *stderrText, int exitCode))completion;

/// Framebuffer (/dev/fb0) zero-copy / fast CGImage snapshot
- (nullable CGImageRef)copyCurrentFramebufferImage CF_RETURNS_RETAINED;
- (void)setPreferredDisplaySize:(CGSize)size;

/// Evdev Input (/dev/input/event0..2)
- (void)sendKeyCode:(uint16_t)linuxKeyCode pressed:(BOOL)pressed;
- (void)sendTabletMoveNormalizedX:(CGFloat)nx normalizedY:(CGFloat)ny;
- (void)sendTabletButton:(uint16_t)buttonCode pressed:(BOOL)pressed;
- (void)sendRelativeMouseDeltaX:(int)dx deltaY:(int)dy;
- (void)sendMouseButton:(uint16_t)buttonCode pressed:(BOOL)pressed;

/// Disk persistence & metrics
- (UKKernelMetrics)currentMetrics;
- (void)syncDisks;
- (void)resetPersistentOverlay;

@end

NS_ASSUME_NONNULL_END
