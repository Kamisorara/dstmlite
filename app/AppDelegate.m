#import "AppDelegate.h"

#import "PackViewController.h"

#import "AccountViewController.h"

static NSString *const kAccountDirectory = @"DoNotStarveTogether";
static NSString *const kAccountFile = @"account.json";
static NSString *const kAccountLoginFile = @"account-login.json";
static NSString *const kAccountNotification = @"DSTMAccountDidUpdate";
static NSString *const kSteamClaimedIDPrefix = @"https://steamcommunity.com/openid/id/";

static NSURL *AccountStateURL(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *directory = [paths.firstObject
        stringByAppendingPathComponent:kAccountDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return [NSURL fileURLWithPath:
        [directory stringByAppendingPathComponent:kAccountFile]];
}

static NSURL *PendingLoginURL(void) {
    NSURL *stateURL = AccountStateURL();
    return [[stateURL URLByDeletingLastPathComponent]
        URLByAppendingPathComponent:kAccountLoginFile];
}

static NSString *QueryValue(NSURL *url, NSString *name) {
    NSURLComponents *components = [NSURLComponents componentsWithURL:url
                                             resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:name]) {
            return item.value;
        }
    }
    return nil;
}

static NSString *ExpectedLoginState(void) {
    NSData *data = [NSData dataWithContentsOfURL:PendingLoginURL()];
    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![state isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    return [state[@"state"] isKindOfClass:[NSString class]] ? state[@"state"] : nil;
}

static void SaveSteamAccount(NSURL *callbackURL) {
    NSString *claimedID = QueryValue(callbackURL, @"openid.claimed_id");
    NSString *callbackState = QueryValue(callbackURL, @"state");
    NSString *expectedState = ExpectedLoginState();
    if (claimedID.length == 0 ||
        ![claimedID hasPrefix:kSteamClaimedIDPrefix] ||
        callbackState.length == 0 ||
        ![callbackState isEqualToString:expectedState]) {
        return;
    }

    NSString *steamID = [claimedID substringFromIndex:kSteamClaimedIDPrefix.length];
    NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
    if (steamID.length != 17 ||
        [[steamID stringByTrimmingCharactersInSet:digits] length] != 0) {
        return;
    }
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];

    NSDictionary *state = @{
        @"provider" : @"steam",
        @"steam_id64" : steamID,
        @"klei_login_url" : @"https://accounts.klei.com/login/auto?Game=DontStarveTogether",
        @"klei_rewards_url" : @"https://accounts.klei.com/account/rewards",
        @"updated_at" : [formatter stringFromDate:[NSDate date]] ?: @"",
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:state
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];
    [data writeToURL:AccountStateURL() atomically:YES];
    [[NSFileManager defaultManager] removeItemAtURL:PendingLoginURL() error:nil];
    [[NSNotificationCenter defaultCenter]
        postNotificationName:kAccountNotification object:nil];
}

static void VerifySteamCallback(NSURL *callbackURL) {
    NSURLComponents *endpoint = [NSURLComponents componentsWithURL:
        [NSURL URLWithString:@"https://steamcommunity.com/openid/login"]
                                    resolvingAgainstBaseURL:NO];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    NSURLComponents *callback = [NSURLComponents componentsWithURL:callbackURL
                                           resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in callback.queryItems) {
        if (![item.name isEqualToString:@"openid.mode"]) {
            [items addObject:item];
        }
    }
    [items addObject:[NSURLQueryItem queryItemWithName:@"openid.mode"
                                                 value:@"check_authentication"]];
    endpoint.queryItems = items;

    NSData *body = [endpoint.query dataUsingEncoding:NSISOLatin1StringEncoding];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint.URL];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/x-www-form-urlencoded"
   forHTTPHeaderField:@"Content-Type"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession]
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
              NSString *bodyText = [[NSString alloc] initWithData:data
                                                         encoding:NSUTF8StringEncoding] ?: @"";
              NSInteger status = [((NSHTTPURLResponse *)response) statusCode];
              BOOL valid = NO;
              for (NSString *line in [bodyText componentsSeparatedByString:@"\n"]) {
                  NSString *compact = [line stringByReplacingOccurrencesOfString:@" "
                                                                       withString:@""];
                  if ([compact.lowercaseString isEqualToString:@"is_valid:true"]) {
                      valid = YES;
                      break;
                  }
              }
              if (error == nil && status == 200 && valid) {
                  dispatch_async(dispatch_get_main_queue(), ^{
                      SaveSteamAccount(callbackURL);
                  });
              }
          }];
    [task resume];
}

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

- (BOOL)application:(UIApplication *)application
            openURL:(NSURL *)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    (void)application;
    (void)options;
    if ([url.host isEqualToString:@"steam"] &&
        [url.path isEqualToString:@"/callback"]) {
        VerifySteamCallback(url);
        return YES;
    }
    return NO;
}

@end
