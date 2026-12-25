#import "AppDelegate.h"

#import "PackViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary<UIApplicationLaunchOptionsKey, id> *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    PackViewController *root = [[PackViewController alloc] init];
    self.window.rootViewController =
        [[UINavigationController alloc] initWithRootViewController:root];

    [self.window makeKeyAndVisible];
    return YES;
}

@end
