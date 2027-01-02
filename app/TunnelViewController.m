#import "TunnelViewController.h"

#import "LauncherPaths.h"
#import "RoomViewController.h"

@interface TunnelViewController ()
@property(nonatomic, strong) UITextView *configTextView;
@end

@implementation TunnelViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"隧道";
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    [self buildInterface];
    [self refreshConfig];
}

- (void)buildInterface {
    UITextView *configView = [[UITextView alloc] init];
    configView.editable = NO;
    configView.selectable = YES;
    configView.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    configView.backgroundColor = [UIColor secondarySystemBackgroundColor];
    configView.layer.cornerRadius = 8.0;
    configView.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
    configView.translatesAutoresizingMaskIntoConstraints = NO;
    self.configTextView = configView;
    [self.view addSubview:configView];

    UILabel *hint = [[UILabel alloc] init];
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.numberOfLines = 0;
    hint.text = @"配置由房间列表生成，选中房间后更新。"
                @"独立启动器不启动隧道进程，仅供注入 dylib 消费。";
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:hint];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [hint.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16.0],
        [hint.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20.0],
        [configView.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:12.0],
        [configView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20.0],
        [configView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20.0],
        [configView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16.0],
    ]];
}

- (void)refreshConfig {
    NSMutableString *toml = [NSMutableString string];
    [toml appendString:@"network_name = \"dst-room\"\n"];
    [toml appendString:@"network_secret = \"\"\n"];
    [toml appendString:@"listeners = [\"udp://0.0.0.0:0\", \"tcp://0.0.0.0:0\"]\n"];
    [toml appendString:@"udp_whitelist = [\"10998-11005\"]\n"];

    NSData *data = [NSData dataWithContentsOfURL:LauncherPaths.roomsFile];
    NSDictionary *object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *selected = [object isKindOfClass:[NSDictionary class]]
        && [object[@"selected"] isKindOfClass:[NSString class]]
        ? object[@"selected"]
        : nil;

    NSDictionary *selectedRoom = nil;
    if (selected.length > 0 && [object[@"rooms"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *room in object[@"rooms"]) {
            if ([room isKindOfClass:[NSDictionary class]] &&
                [room[@"id"] isEqualToString:selected]) {
                selectedRoom = room;
                break;
            }
        }
    }

    if (selectedRoom != nil) {
        NSString *host = [selectedRoom[@"tunnel_host"] isKindOfClass:[NSString class]]
            && [(NSString *)selectedRoom[@"tunnel_host"] length] > 0
            ? selectedRoom[@"tunnel_host"]
            : ([selectedRoom[@"ip"] isKindOfClass:[NSString class]]
                ? selectedRoom[@"ip"]
                : @"");
        unsigned short port = [selectedRoom[@"tunnel_port"] unsignedShortValue]
            ?: [selectedRoom[@"port"] unsignedShortValue];
        if (host.length > 0 && port > 0) {
            [toml appendFormat:
                @"\n[[port_forwards]]\nbind_addr = \"127.0.0.1:%d\"\ndst_addr = \"%@:%d\"\n",
                port, host, port];
        }
    }

    self.configTextView.text = toml;
}

@end
