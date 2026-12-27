/*
 * ShareViewController.m - receive PC mod archives from the system share sheet.
 *
 * A Share Extension runs in its own process and cannot touch the host app's
 * sandbox. The only safe handoff is: copy the attachment into the shared app
 * group container, then open a custom URL so the host app picks it up.
 *
 * Required Info.plist keys:
 *   NSExtensionPointIdentifier = com.apple.share-services
 *   NSExtensionAttributes.NSExtensionActivationSupportsFileWithMaxCount = 25
 *
 * Required entitlements on both host app and extension:
 *   com.apple.security.application-groups = [ "group.com.dstmlite.shared" ]
 */

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const kDSTMAppGroup = @"group.com.dstmlite.shared";
static NSString *const kDSTMImportScheme = @"dstmlite";
static NSString *const kDSTMImportHost = @"import";
static NSString *const kDSTMInboxDirectory = @"Inbox";

// UIApplication responds to openURL:, but NSExtensionContext does not expose
// it to share extensions. Declaring it here keeps the responder-chain walk
// type-checked instead of relying on an undeclared selector.
@interface UIResponder (DSTMOpenURL)
- (BOOL)openURL:(NSURL *)url;
@end

@interface ShareViewController : UIViewController
@property(nonatomic, strong) UILabel *statusLabel;
@end

@implementation ShareViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackground];

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.text = @"正在导入…";
    _statusLabel.textColor = [UIColor labelColor];
    _statusLabel.font = [UIFont systemFontOfSize:16.0];
    _statusLabel.numberOfLines = 0;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_statusLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_statusLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_statusLabel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor
                                                                constant:24.0],
        [_statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor
                                                               constant:-24.0],
    ]];

    [self consumeAttachments];
}

- (void)consumeAttachments {
    NSItemProvider *provider = [self firstAttachmentProvider];
    if (provider == nil) {
        [self finishWithMessage:@"没有收到可导入的文件" success:NO];
        return;
    }

    // Zip is the common case; fall back to a generic file representation.
    UTType *zipType = [UTType typeWithIdentifier:UTTypeZipArchiveIdentifier];
    if (zipType != nil && [provider hasItemConformingToTypeIdentifier:zipType.identifier]) {
        [provider loadFileRepresentationForTypeIdentifier:zipType.identifier
                                        completionHandler:^(NSURL *url, NSError *error) {
                                            [self handleFile:url error:error];
                                        }];
        return;
    }

    [provider loadItemForTypeIdentifier:[UTType typeWithIdentifier:@"public.data"].identifier
                              options:nil
                        completionHandler:^(id item, NSError *error) {
                            if ([item isKindOfClass:[NSURL class]]) {
                                [self handleFile:item error:nil];
                            } else {
                                [self finishWithMessage:@"不支持的文件类型" success:NO];
                            }
                        }];
}

- (NSItemProvider *)firstAttachmentProvider {
    NSExtensionItem *item = self.extensionContext.inputItems.firstObject;
    return item.attachments.firstObject;
}

- (void)handleFile:(NSURL *)url error:(NSError *)error {
    if (error != nil || url == nil) {
        [self finishWithMessage:@"读取文件失败" success:NO];
        return;
    }

    // loadFileRepresentation hands us a URL that becomes invalid after the
    // completion handler returns, so copy it into the app group first.
    NSURL *container = [[NSFileManager defaultManager]
        containerURLForSecurityApplicationGroupIdentifier:kDSTMAppGroup];
    if (container == nil) {
        [self finishWithMessage:@"无法访问共享容器" success:NO];
        return;
    }

    NSURL *inbox = [container URLByAppendingPathComponent:kDSTMInboxDirectory
                                                isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtPath:inbox.path
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    NSString *name = url.lastPathComponent ?: @"import.zip";
    NSURL *destination = [inbox URLByAppendingPathComponent:name];

    // Remove a stale copy so a repeated import of the same archive succeeds.
    [[NSFileManager defaultManager] removeItemAtURL:destination error:nil];

    NSError *copyError = nil;
    BOOL ok = [[NSFileManager defaultManager] copyItemAtURL:url
                                                     toURL:destination
                                                      error:&copyError];
    if (!ok) {
        [self finishWithMessage:
            [NSString stringWithFormat:@"拷贝失败: %@", copyError.localizedDescription]
                      success:NO];
        return;
    }

    NSURLComponents *components = [NSURLComponents componentsWithURL:
        [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@",
                              kDSTMImportScheme, kDSTMImportHost]]
                                    resolvingAgainstBaseURL:NO];
    components.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"path" value:destination.path]
    ];

    // Walking the responder chain must happen on the main thread.
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL opened = [self openHostApp:components.URL];
        [self finishWithMessage:opened ? @"已发送到启动器" : @"请手动打开启动器"
                        success:opened];
    });
}

/*
 * NSExtensionContext -openURL:completionHandler: is not available to share
 * extensions. The standard workaround is to walk the responder chain up to the
 * host process' UIApplication, which does respond to openURL:.
 */
- (BOOL)openHostApp:(NSURL *)url {
    UIResponder *responder = self;
    while (responder != nil) {
        if ([responder respondsToSelector:@selector(openURL:)]) {
            return [responder openURL:url];
        }
        responder = responder.nextResponder;
    }
    return NO;
}

- (void)finishWithMessage:(NSString *)message success:(BOOL)success {
    // Attachment loading calls back on a background queue, so hop to main here
    // rather than at every call site.
    dispatch_async(dispatch_get_main_queue(), ^{
        self.statusLabel.text = message;

        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW,
                           (int64_t)(success ? 0.8 : 2.0) * NSEC_PER_SEC),
            dispatch_get_main_queue(), ^{
                [self.extensionContext completeRequestReturningItems:@[]
                                                    completionHandler:nil];
            });
    });
}

@end
