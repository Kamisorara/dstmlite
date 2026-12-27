#import "AccountViewController.h"

#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSString *const kAccountDirectory = @"DoNotStarveTogether";
static NSString *const kAccountFile = @"account.json";
static NSString *const kAccountLoginFile = @"account-login.json";
static NSString *const kAccountNotification = @"DSTMAccountDidUpdate";
static NSString *const kKleiLoginURL = @"https://accounts.klei.com/login/auto";

@interface AccountViewController ()
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UIButton *steamButton;
@property(nonatomic, strong) UIButton *kleiButton;
@end

@implementation AccountViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"账号";
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    [self buildInterface];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshState)
                                                 name:kAccountNotification
                                               object:nil];
    [self refreshState];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)buildInterface {
    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    _statusLabel.textColor = [UIColor labelColor];
    _statusLabel.numberOfLines = 0;
    _statusLabel.text = @"未登录 Steam";

    _detailLabel = [[UILabel alloc] init];
    _detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _detailLabel.textColor = [UIColor secondaryLabelColor];
    _detailLabel.numberOfLines = 0;

    UIButtonConfiguration *steamConfig = [UIButtonConfiguration filledButtonConfiguration];
    steamConfig.title = @"登录 Steam";
    steamConfig.image = [UIImage systemImageNamed:@"person.crop.circle"];
    steamConfig.contentInsets = NSDirectionalEdgeInsetsMake(14, 20, 14, 20);
    steamConfig.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    _steamButton = [UIButton buttonWithConfiguration:steamConfig primaryAction:nil];
    [_steamButton addTarget:self action:@selector(openSteamLogin)
           forControlEvents:UIControlEventTouchUpInside];

    UIButtonConfiguration *kleiConfig = [UIButtonConfiguration tintedButtonConfiguration];
    kleiConfig.title = @"打开 Klei 奖励页";
    kleiConfig.image = [UIImage systemImageNamed:@"gift"];
    kleiConfig.contentInsets = NSDirectionalEdgeInsetsMake(14, 20, 14, 20);
    kleiConfig.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    _kleiButton = [UIButton buttonWithConfiguration:kleiConfig primaryAction:nil];
    [_kleiButton addTarget:self action:@selector(openKleiLogin)
          forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        _statusLabel, _detailLabel, _steamButton, _kleiButton
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    for (UIButton *button in @[_steamButton, _kleiButton]) {
        [button.heightAnchor constraintEqualToConstant:48.0].active = YES;
    }

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20.0],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-20.0],
    ]];
}

- (NSURL *)accountURL {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *directory = [paths.firstObject
        stringByAppendingPathComponent:kAccountDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:kAccountFile]];
}

- (NSURL *)pendingLoginURL {
    return [[self accountURL] URLByDeletingLastPathComponent];
}

- (void)refreshState {
    NSData *data = [NSData dataWithContentsOfURL:[self accountURL]];
    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *steamID = [state isKindOfClass:[NSDictionary class]]
        ? [state[@"steam_id64"] description]
        : nil;

    if (steamID.length > 0) {
        self.statusLabel.text = [NSString stringWithFormat:@"SteamID64 %@", steamID];
        self.detailLabel.text = [state[@"updated_at"] description] ?: @"";
    } else {
        self.statusLabel.text = @"未登录 Steam";
        self.detailLabel.text = @"";
    }
}

- (NSString *)randomState {
    NSMutableData *data = [NSMutableData dataWithLength:12];
    SecRandomCopyBytes(kSecRandomDefault, data.length, data.mutableBytes);
    return [data base64EncodedStringWithOptions:0];
}

- (void)writePendingLoginState:(NSString *)state {
    NSURL *directory = [self pendingLoginURL];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory.path
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSDictionary *stateObject = @{
        @"state" : state,
        @"created_at" : [NSString stringWithFormat:@"%lld",
                         (long long)[[NSDate date] timeIntervalSince1970]],
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:stateObject
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];
    [data writeToURL:[directory URLByAppendingPathComponent:kAccountLoginFile]
          atomically:YES];
}

- (void)openSteamLogin {
    NSString *returnTo = [NSString stringWithFormat:
        @"dstmlite://steam/callback?state=%@", [self randomState]];
    NSURLComponents *returnComponents = [NSURLComponents componentsWithURL:
        [NSURL URLWithString:returnTo] resolvingAgainstBaseURL:NO];
    NSURLQueryItem *stateItem = returnComponents.queryItems.firstObject;
    [self writePendingLoginState:stateItem.value ?: @""];

    NSURLComponents *components = [NSURLComponents componentsWithURL:
        [NSURL URLWithString:@"https://steamcommunity.com/openid/login"]
                                    resolvingAgainstBaseURL:NO];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"openid.ns"
                                    value:@"http://specs.openid.net/auth/2.0"],
        [NSURLQueryItem queryItemWithName:@"openid.mode" value:@"checkid_setup"],
        [NSURLQueryItem queryItemWithName:@"openid.return_to" value:returnTo],
        [NSURLQueryItem queryItemWithName:@"openid.realm" value:@"dstmlite://"],
        [NSURLQueryItem queryItemWithName:@"openid.identity"
                                    value:@"http://specs.openid.net/auth/2.0/identifier_select"],
        [NSURLQueryItem queryItemWithName:@"openid.claimed_id"
                                    value:@"http://specs.openid.net/auth/2.0/identifier_select"],
    ];
    [self openExternalURL:components.URL];
}

- (void)openKleiLogin {
    NSURLComponents *components = [NSURLComponents componentsWithURL:
        [NSURL URLWithString:kKleiLoginURL] resolvingAgainstBaseURL:NO];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"Game" value:@"DontStarveTogether"],
        [NSURLQueryItem queryItemWithName:@"goto"
                                    value:@"https://accounts.klei.com/account/rewards"],
    ];
    [self openExternalURL:components.URL];
}

- (void)openExternalURL:(NSURL *)url {
    if (url == nil) {
        return;
    }
    [[UIApplication sharedApplication] openURL:url
                                       options:@{}
                             completionHandler:nil];
}

@end
