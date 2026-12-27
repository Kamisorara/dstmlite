#import "RoomViewController.h"

#import <Security/Security.h>

static NSString *const kStateDirectory = @"DoNotStarveTogether";
static NSString *const kRoomsFile = @"rooms.json";
static NSString *const kAutoJoinFile = @"dstm_auto_join.lua";

@interface RoomViewController () <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *rooms;
@property(nonatomic, copy) NSString *selectedRoomID;
@end

@implementation RoomViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"房间";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithImage:
        [UIImage systemImageNamed:@"plus"]
                                style:UIBarButtonItemStylePlain
                               target:self
                               action:@selector(addRoom)];
    self.navigationItem.rightBarButtonItem = add;

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _statusLabel.textColor = [UIColor secondaryLabelColor];
    _statusLabel.numberOfLines = 0;

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    [self.view addSubview:_tableView];
    [self.view addSubview:_statusLabel];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_statusLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12.0],
        [_statusLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [_statusLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],
        [_tableView.topAnchor constraintEqualToAnchor:_statusLabel.bottomAnchor constant:8.0],
        [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
    ]];

    [self loadRooms];
}

- (NSURL *)stateURL:(NSString *)filename {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *directory = [paths.firstObject
        stringByAppendingPathComponent:kStateDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:filename]];
}

- (void)loadRooms {
    NSData *data = [NSData dataWithContentsOfURL:[self stateURL:kRoomsFile]];
    NSDictionary *object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:[NSDictionary class]]) {
        object = @{};
    }
    NSArray *raw = object[@"rooms"];
    NSMutableArray *rooms = [NSMutableArray array];
    for (id entry in raw) {
        if ([entry isKindOfClass:[NSDictionary class]]) {
            [rooms addObject:entry];
        }
    }
    self.rooms = rooms;
    self.selectedRoomID = [object[@"selected"] isKindOfClass:[NSString class]]
        ? object[@"selected"]
        : @"";
    self.statusLabel.text = rooms.count > 0
        ? [NSString stringWithFormat:@"%lu 个房间", (unsigned long)rooms.count]
        : @"没有房间";
    [self.tableView reloadData];
}

- (void)saveRooms {
    NSMutableDictionary *object = [@{ @"rooms" : self.rooms } mutableCopy];
    if (self.selectedRoomID.length > 0) {
        object[@"selected"] = self.selectedRoomID;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:object
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];
    [data writeToURL:[self stateURL:kRoomsFile] atomically:YES];
}

- (NSString *)luaQuote:(NSString *)value {
    NSMutableString *out = [NSMutableString stringWithString:@"\""];
    [value enumerateSubstringsInRange:NSMakeRange(0, value.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *substring, NSRange range, NSRange enclosing, BOOL *stop) {
                              if ([substring isEqualToString:@"\""]) {
                                  [out appendString:@"\\\""];
                              } else if ([substring isEqualToString:@"\\"]) {
                                  [out appendString:@"\\\\"];
                              } else if ([substring isEqualToString:@"\n"]) {
                                  [out appendString:@"\\n"];
                              } else if ([substring isEqualToString:@"\r"]) {
                                  [out appendString:@"\\r"];
                              } else {
                                  [out appendString:substring];
                              }
                          }];
    [out appendString:@"\""];
    return out;
}

- (void)connectRoom:(NSDictionary<NSString *, id> *)room {
    NSString *host = [room[@"tunnel_host"] isKindOfClass:[NSString class]]
        && [(NSString *)room[@"tunnel_host"] length] > 0
        ? room[@"tunnel_host"]
        : ([room[@"ip"] isKindOfClass:[NSString class]] ? room[@"ip"] : @"");
    unsigned short port = [room[@"tunnel_port"] unsignedShortValue] ?: [room[@"port"] unsignedShortValue];
    NSString *password = [room[@"password"] isKindOfClass:[NSString class]] ? room[@"password"] : @"";

    unsigned char nonceBytes[16];
    SecRandomCopyBytes(kSecRandomDefault, sizeof(nonceBytes), nonceBytes);
    NSMutableString *nonce = [NSMutableString stringWithCapacity:32];
    for (NSUInteger i = 0; i < sizeof(nonceBytes); i++) {
        [nonce appendFormat:@"%02x", nonceBytes[i]];
    }

    NSString *lua = [NSString stringWithFormat:
        @"return { ip=%@, port=%d, password=%@, ts=%lld, nonce=%@ }\n",
        [self luaQuote:host],
        port,
        [self luaQuote:password],
        (long long)[[NSDate date] timeIntervalSince1970],
        [self luaQuote:nonce]];

    NSString *autoJoinPath = [[self stateURL:kAutoJoinFile] path];
    [lua writeToFile:autoJoinPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

    self.selectedRoomID = [room[@"id"] isKindOfClass:[NSString class]]
        ? room[@"id"]
        : @"";
    [self saveRooms];
    [self.tableView reloadData];
    self.statusLabel.text = [NSString stringWithFormat:@"已写入自动进房 %@:%d", host, port];
}

- (void)addRoom {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"新增房间"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];

    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"名称";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"PC 房间 IP";
        field.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"端口";
        field.text = @"10999";
        field.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"密码";
        field.secureTextEntry = YES;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"隧道地址";
        field.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"隧道端口";
        field.keyboardType = UIKeyboardTypeNumberPad;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = alert.textFields[0].text ?: @"";
        NSString *ip = alert.textFields[1].text ?: @"";
        NSString *portText = alert.textFields[2].text ?: @"";
        NSString *password = alert.textFields[3].text ?: @"";
        NSString *tunnelHost = alert.textFields[4].text ?: @"";
        int tunnelPort = alert.textFields[5].text.intValue;
        int port = portText.intValue;
        if (ip.length == 0 || port <= 0 || port > 65535) {
            self.statusLabel.text = @"IP 或端口无效";
            return;
        }
        if (tunnelHost.length > 0 &&
            (tunnelPort <= 0 || tunnelPort > 65535)) {
            self.statusLabel.text = @"隧道端口无效";
            return;
        }

        unsigned char bytes[8];
        SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes);
        NSMutableString *identifier = [NSMutableString stringWithCapacity:16];
        for (NSUInteger i = 0; i < sizeof(bytes); i++) {
            [identifier appendFormat:@"%02x", bytes[i]];
        }

        NSMutableDictionary *room = [@{
            @"id" : identifier,
            @"name" : name ?: ip,
            @"ip" : ip,
            @"port" : @(port),
            @"password" : password ?: @"",
            @"tunnel_host" : tunnelHost ?: @"",
            @"tunnel_port" : @(tunnelPort),
        } mutableCopy];
        self.rooms = [self.rooms arrayByAddingObject:room];
        [self saveRooms];
        [self loadRooms];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table view

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rooms.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"RoomCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:identifier];
    }

    NSDictionary *room = self.rooms[indexPath.row];
    NSString *name = [room[@"name"] isKindOfClass:[NSString class]] && [(NSString *)room[@"name"] length] > 0
        ? room[@"name"]
        : ([room[@"ip"] isKindOfClass:[NSString class]] ? room[@"ip"] : @"房间");
    unsigned short port = [room[@"tunnel_port"] unsignedShortValue] ?: [room[@"port"] unsignedShortValue];
    NSString *host = [room[@"tunnel_host"] isKindOfClass:[NSString class]]
        && [(NSString *)room[@"tunnel_host"] length] > 0
        ? room[@"tunnel_host"]
        : ([room[@"ip"] isKindOfClass:[NSString class]] ? room[@"ip"] : @"");
    cell.textLabel.text = name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@:%d", host, port];
    cell.accessoryType = [room[@"id"] isEqual:self.selectedRoomID]
        ? UITableViewCellAccessoryCheckmark
        : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < self.rooms.count) {
        [self connectRoom:self.rooms[indexPath.row]];
    }
}

@end
