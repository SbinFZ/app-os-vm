// SPDX-License-Identifier: MIT

#import "SceneDelegate.h"
#import "../Desktop/UKDesktopViewController.h"
#import "../Core/UKKernelBridge.h"

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    self.window.rootViewController = [[UKDesktopViewController alloc] init];
    [self.window makeKeyAndVisible];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    [[UKKernelBridge sharedBridge] syncDisks];
}

@end
