#import "ModsViewController.h"

#import "LauncherPaths.h"
#import "DSTMZipReader.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface ModsViewController () <UIDocumentPickerDelegate,
                                  UITableViewDataSource,
                                  UITableViewDelegate>
@property(nonatomic, strong) UITableView *tableView;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIButton *importButton;
@property(nonatomic, copy) NSArray<NSURL *> *mods;
@property(nonatomic, assign) BOOL importing;
@end

@implementation ModsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"模组";
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    [self buildInterface];
    [self scanMods];
}

- (void)buildInterface {
    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _statusLabel.textColor = [UIColor secondaryLabelColor];
    _statusLabel.numberOfLines = 0;

    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = @"导入 PC 模组 ZIP";
    config.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
    config.contentInsets = NSDirectionalEdgeInsetsMake(14, 20, 14, 20);
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    _importButton = [UIButton buttonWithConfiguration:config primaryAction:nil];
    [_importButton addTarget:self
                      action:@selector(showImportPicker)
            forControlEvents:UIControlEventTouchUpInside];

    _tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 0, 0)
                                              style:UITableViewStyleInsetGrouped];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.dataSource = self;
    _tableView.delegate = self;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        _statusLabel, _importButton, _tableView
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    [_importButton.heightAnchor constraintEqualToConstant:48.0].active = YES;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16.0],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16.0],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0],
        [stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
    ]];
}

- (NSURL *)modsDirectory {
    NSURL *directory = [LauncherPaths.stateDirectory
        URLByAppendingPathComponent:@"mods" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory.path
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return directory;
}

- (void)setImporting:(BOOL)importing {
    _importing = importing;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.importButton.enabled = !importing;
    });
}

- (void)showImportPicker {
    if (self.importing) {
        return;
    }
    UTType *zip = [UTType typeWithMIMEType:@"application/zip"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ zip ]
                                                                    asCopy:NO];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self dismissViewControllerAnimated:YES completion:nil];
    if (urls.count == 0) {
        return;
    }
    [self importModAtURL:urls.firstObject];
}

- (void)importModAtURL:(NSURL *)url {
    if (self.importing) {
        return;
    }
    self.importing = YES;
    self.statusLabel.text = @"导入中…";

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *message = [self performImportAtURL:url];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.importing = NO;
            self.statusLabel.text = message;
            [self scanMods];
        });
    });
}

- (NSString *)performImportAtURL:(NSURL *)url {
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *error = nil;
    DSTMZipReader *reader = [[DSTMZipReader alloc] initWithURL:url error:&error];
    if (reader == nil) {
        if (scoped) {
            [url stopAccessingSecurityScopedResource];
        }
        return error.localizedDescription ?: @"无法打开模组 ZIP";
    }

    NSString *stagingName = [NSString stringWithFormat:
        @".incoming-%@", [[NSUUID UUID] UUIDString]];
    NSURL *staging = [[self modsDirectory]
        URLByAppendingPathComponent:stagingName isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtPath:staging.path
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    for (DSTMZipEntry *entry in reader.entries) {
        [reader extractEntry:entry toDirectory:staging bytesWritten:nil error:nil];
    }
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }

    NSURL *modInfo = [staging URLByAppendingPathComponent:@"modinfo.lua"];
    NSURL *modDirectory = staging;
    if (![modInfo checkResourceIsReachableAndReturnError:nil]) {
        for (NSURL *child in [[NSFileManager defaultManager]
                contentsOfDirectoryAtURL:staging
                includingPropertiesForKeys:nil
                options:0
                error:nil]) {
            if ([[child URLByAppendingPathComponent:@"modinfo.lua"]
                    checkResourceIsReachableAndReturnError:nil]) {
                modDirectory = child;
                modInfo = [child URLByAppendingPathComponent:@"modinfo.lua"];
                break;
            }
        }
    }

    if (![modInfo checkResourceIsReachableAndReturnError:nil]) {
        [self removeItemAtURL:staging];
        return @"ZIP 中没有 modinfo.lua";
    }

    NSString *folder = modDirectory == staging
        ? url.lastPathComponent.stringByDeletingPathExtension
        : modDirectory.lastPathComponent;
    NSURL *destination = [[self modsDirectory]
        URLByAppendingPathComponent:folder isDirectory:YES];
    if ([[NSFileManager defaultManager] fileExistsAtPath:destination.path]) {
        [self removeItemAtURL:staging];
        return [NSString stringWithFormat:@"模组已存在：%@", folder];
    }

    NSError *moveError = nil;
    if (![[NSFileManager defaultManager] moveItemAtURL:modDirectory
                                                  toURL:destination
                                                  error:&moveError]) {
        [self removeItemAtURL:staging];
        return moveError.localizedDescription ?: @"无法安装模组";
    }
    if (modDirectory != staging) {
        [self removeItemAtURL:staging];
    }
    [self writeSettings];
    return [NSString stringWithFormat:@"已导入 %@", folder];
}

- (void)removeItemAtURL:(NSURL *)url {
    [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
}

- (void)writeSettings {
    NSMutableString *settings = [NSMutableString stringWithString:
        @"-- Generated by dstmlite\n"];
    for (NSURL *mod in [self scanModURLs]) {
        [settings appendFormat:@"ForceEnableMod(\"%@\")\n",
            mod.lastPathComponent];
    }
    [settings writeToURL:[LauncherPaths.stateDirectory
                             URLByAppendingPathComponent:@"modsettings.lua"]
              atomically:YES
                encoding:NSUTF8StringEncoding
                   error:nil];
}

- (NSArray<NSURL *> *)scanModURLs {
    NSMutableArray<NSURL *> *mods = [NSMutableArray array];
    for (NSURL *child in [[NSFileManager defaultManager]
            contentsOfDirectoryAtURL:[self modsDirectory]
            includingPropertiesForKeys:nil
            options:0
            error:nil]) {
        if (![[child lastPathComponent] hasPrefix:@"."] &&
            [[child URLByAppendingPathComponent:@"modinfo.lua"]
                checkResourceIsReachableAndReturnError:nil]) {
            [mods addObject:child];
        }
    }
    return [mods sortedArrayUsingComparator:^NSComparisonResult(NSURL *left,
                                                               NSURL *right) {
        return [left.lastPathComponent compare:right.lastPathComponent];
    }];
}

- (void)scanMods {
    self.mods = [self scanModURLs];
    self.statusLabel.text = self.mods.count > 0
        ? [NSString stringWithFormat:@"%lu 个 PC 模组",
            (unsigned long)self.mods.count]
        : @"尚未导入 PC 模组";
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.mods.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ModCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
    }
    cell.textLabel.text = self.mods[indexPath.row].lastPathComponent;
    return cell;
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

@end
