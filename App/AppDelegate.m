//
//  AppDelegate.m
//  NPQ VirtualCam App
//
#import "AppDelegate.h"
#import "VCMainViewController.h"
#import "VCUtils.h"
#import "VCLogger.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    VCLogInfo(@"NPQ VirtualCam App launched");

    // Ensure shared directories exist
    [VCUtils ensureSharedDirectories];

    // Create window
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor systemBackgroundColor];

    // Root view controller
    VCMainViewController *mainVC = [[VCMainViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:mainVC];
    nav.navigationBar.prefersLargeTitles = YES;

    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];

    return YES;
}

- (void)applicationWillResignActive:(UIApplication *)application {
    VCLogDebug(@"App will resign active");
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    VCLogDebug(@"App did enter background");
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    VCLogDebug(@"App will enter foreground");
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    VCLogDebug(@"App did become active");
}

- (void)applicationWillTerminate:(UIApplication *)application {
    VCLogInfo(@"App will terminate");
}

@end