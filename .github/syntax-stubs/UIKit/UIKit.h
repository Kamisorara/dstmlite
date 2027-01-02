#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_UIKIT_H
#define DSTMLITE_SYNTAX_UIKIT_H

#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

typedef float CGFloat;
typedef struct CGPoint { CGFloat x, y; } CGPoint;
typedef struct CGSize { CGFloat width, height; } CGSize;
typedef struct CGRect { CGPoint origin; CGSize size; } CGRect;
CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat width, CGFloat height);
#define CGRectZero ((CGRect){{0, 0}, {0, 0}})
typedef struct UIEdgeInsets { CGFloat top, left, bottom, right; } UIEdgeInsets;
typedef struct NSDirectionalEdgeInsets { CGFloat top, leading, bottom, trailing; } NSDirectionalEdgeInsets;
#define NSDirectionalEdgeInsetsMake(top, leading, bottom, trailing) ((NSDirectionalEdgeInsets){top, leading, bottom, trailing})

#define NS_ASSUME_NONNULL_BEGIN
#define NS_ASSUME_NONNULL_END

#define UIFontTextStyleTitle2 @"UIFontTextStyleTitle2"
#define UIFontTextStyleFootnote @"UIFontTextStyleFootnote"
#define UIFontTextStyleCaption1 @"UIFontTextStyleCaption1"
#define UIFontWeightRegular 0
#define UIButtonConfigurationCornerStyleMedium 1
#define UIControlEventTouchUpInside (1UL << 6)
#define UIControlEventValueChanged (1UL << 12)
#define UIViewAutoresizingFlexibleWidth (1UL << 1)
#define UILayoutConstraintAxisVertical 1
#define UIBarButtonItemStylePlain 0
#define UIProgressViewStyleDefault 0
#define UITableViewStyleInsetGrouped 1
#define UITableViewCellStyleDefault 0
#define UITableViewCellStyleSubtitle 1
#define UITableViewCellAccessoryNone 0
#define UITableViewCellAccessoryCheckmark 3
#define UIDocumentPickerModeImport 0
#define UIKeyboardTypeURL 3
#define UIKeyboardTypeNumberPad 4
#define UIAlertActionStyleDefault 0
#define UIAlertActionStyleCancel 1
#define UIAlertControllerStyleAlert 1
#define UIWindowLevelAlert 2000.0
#define NSJSONWritingPrettyPrinted (1UL << 0)
#define NSStringEnumerationByComposedCharacterSequences (1UL << 1)
#define NSTextAlignmentCenter 1
typedef NSString *UIApplicationLaunchOptionsKey;
typedef NSString *UIApplicationOpenURLOptionsKey;

typedef NSInteger qos_class_t;
#define QOS_CLASS_USER_INITIATED ((qos_class_t)25)

typedef long dispatch_once_t;

@class UIScene;

@class UIApplication, UIImage, UILabel, UIView, UIViewController, UIWindow,
  UINavigationController, UIBarButtonItem, UIFont, UIColor, NSIndexPath,
  NSLayoutAnchor, NSLayoutConstraint, UIAction, UITableViewCell, UITableView,
  UITextField, UINavigationItem, UILayoutGuide,
  NSItemProvider, NSExtensionContext;

@class CALayer;

@protocol UIApplicationDelegate
@optional
@end

@protocol UITableViewDataSource
@optional
@end

@protocol UITableViewDelegate
@optional
@end

@protocol UIDocumentPickerDelegate
@optional
@end

@interface UIResponder : NSObject
- (BOOL)openURL:(NSURL *)url;
- (BOOL)respondsToSelector:(SEL)selector;
@property(readonly, strong) UIResponder *nextResponder;
@end

@interface UIViewController : UIResponder
@property(strong) UIView *view;
@property(copy) NSString *title;
@property(strong) UINavigationController *navigationController;
@property(strong) UINavigationItem *navigationItem;
- (void)viewDidLoad;
- (void)viewWillAppear:(BOOL)animated;
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)flag completion:(void (^)(void))completion;
- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^)(void))completion;
@property(readonly, strong) UIViewController *presentedViewController;
@property(readonly, strong) UIViewController *presentingViewController;
@property(readonly, strong) NSExtensionContext *extensionContext;
@end

@interface NSItemProvider : NSObject
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)identifier;
- (void)loadFileRepresentationForTypeIdentifier:(NSString *)identifier completionHandler:(void (^)(NSURL *, NSError *))completionHandler;
- (void)loadItemForTypeIdentifier:(NSString *)identifier options:(nullable NSDictionary *)options completionHandler:(void (^)(id, NSError *))completionHandler;
@end

@interface NSExtensionItem : NSObject
@property(readonly) NSArray<NSItemProvider *> *attachments;
@end

@interface NSExtensionContext : NSObject
@property(readonly) NSArray<NSExtensionItem *> *inputItems;
- (void)completeRequestReturningItems:(nullable NSArray *)items completionHandler:(void (^)(BOOL))completionHandler;
@end

@interface UIView : UIResponder
@property(strong) UIColor *backgroundColor;
@property(nonatomic) BOOL hidden;
@property(nonatomic) NSInteger tag;
@property(readonly) CALayer *layer;
@property(nonatomic) BOOL translatesAutoresizingMaskIntoConstraints;
@property(nonatomic) NSUInteger autoresizingMask;
@property(nonatomic) CGFloat alpha;
@property(nonatomic) CGRect frame;
@property(readonly) CGRect bounds;
- (nullable UIView *)superview;
- (instancetype)initWithFrame:(CGRect)frame;
- (void)addSubview:(UIView *)view;
- (void)removeFromSuperview;
@property(readonly) UILayoutGuide *safeAreaLayoutGuide;
@property(readonly) NSLayoutAnchor *topAnchor;
@property(readonly) NSLayoutAnchor *bottomAnchor;
@property(readonly) NSLayoutAnchor *leadingAnchor;
@property(readonly) NSLayoutAnchor *trailingAnchor;
@property(readonly) NSLayoutAnchor *leftAnchor;
@property(readonly) NSLayoutAnchor *rightAnchor;
@property(readonly) NSLayoutAnchor *heightAnchor;
@property(readonly) NSLayoutAnchor *centerXAnchor;
@property(readonly) NSLayoutAnchor *centerYAnchor;
+ (void)animateWithDuration:(NSTimeInterval)duration animations:(void (^)(void))animations;
+ (void)animateWithDuration:(NSTimeInterval)duration animations:(void (^)(void))animations completion:(void (^)(BOOL))completion;
@end

@interface UIWindow : UIView
@property(strong) UIViewController *rootViewController;
@property(nonatomic, getter=isKeyWindow) BOOL keyWindow;
@property(nonatomic) CGFloat windowLevel;
- (void)makeKeyAndVisible;
- (nullable instancetype)initWithWindowScene:(UIScene *)windowScene;
@end

@interface UIScene : NSObject
@end

@interface UIWindowScene : UIScene
@property(readonly) NSArray<UIWindow *> *windows;
@end

@interface UIApplication : UIResponder
+ (instancetype)sharedApplication;
@property(readonly) NSArray<UIScene *> *connectedScenes;
- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL))completion;
@end

NSString *NSStringFromClass(Class class);
int UIApplicationMain(int argc, char *argv[], NSString *principalClassName, NSString *delegateClassName);

@interface UINavigationItem : NSObject
@property(copy) NSArray<UIBarButtonItem *> *rightBarButtonItems;
@property(strong) UIBarButtonItem *rightBarButtonItem;
@end

@interface NSIndexPath : NSObject
@property(readonly) NSInteger row;
@end

@interface CALayer : NSObject
@property(nonatomic) CGFloat cornerRadius;
@end

@interface UINavigationController : UIViewController
- (instancetype)initWithRootViewController:(UIViewController *)controller;
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)flag;
@end

@interface UILabel : UIView
@property(copy) NSString *text;
@property(strong) UIFont *font;
@property(strong) UIColor *textColor;
@property(nonatomic) NSInteger numberOfLines;
@property(nonatomic) NSInteger textAlignment;
@end

@interface UITextView : UIView
@property(copy) NSString *text;
@property(strong) UIFont *font;
@property(strong) UIColor *backgroundColor;
@property(nonatomic) BOOL editable;
@property(nonatomic) BOOL selectable;
@property(nonatomic) UIEdgeInsets textContainerInset;
- (void)scrollRangeToVisible:(NSRange)range;
@end

@interface UIProgressView : UIView
- (instancetype)initWithProgressViewStyle:(NSUInteger)style;
@property(nonatomic) float progress;
@end

@interface UISwitch : UIView
@property(nonatomic, getter=isOn) BOOL on;
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(NSUInteger)events;
@end

@interface UIButtonConfiguration : NSObject
@property(copy) NSString *title;
@property(strong) UIImage *image;
@property(nonatomic) NSDirectionalEdgeInsets contentInsets;
@property(nonatomic) NSInteger cornerStyle;
+ (instancetype)filledButtonConfiguration;
+ (instancetype)tintedButtonConfiguration;
@end

@interface UIButton : UIView
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic, copy) UIButtonConfiguration *configuration;
+ (instancetype)buttonWithConfiguration:(UIButtonConfiguration *)configuration primaryAction:(id)action;
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(NSUInteger)events;
@end

@interface UIBarButtonItem : NSObject
- (instancetype)initWithImage:(nullable UIImage *)image style:(NSUInteger)style target:(nullable id)target action:(nullable SEL)action;
@end

@interface UIColor : NSObject
+ (instancetype)systemBackgroundColor;
+ (instancetype)systemBackground;
+ (instancetype)secondarySystemBackgroundColor;
+ (instancetype)secondaryLabelColor;
+ (instancetype)labelColor;
+ (instancetype)whiteColor;
+ (instancetype)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
@end

@interface UIFont : NSObject
+ (UIFont *)preferredFontForTextStyle:(NSString *)style;
+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)size weight:(NSUInteger)weight;
+ (UIFont *)systemFontOfSize:(CGFloat)size;
+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(NSUInteger)weight;
@end

@interface UIImage : NSObject
+ (nullable UIImage *)systemImageNamed:(NSString *)name;
@end

@interface UIStackView : UIView
- (instancetype)initWithArrangedSubviews:(NSArray<UIView *> *)views;
@property(nonatomic) NSInteger axis;
@property(nonatomic) CGFloat spacing;
@end

@interface UILayoutGuide : NSObject
@property(readonly) NSLayoutAnchor *topAnchor;
@property(readonly) NSLayoutAnchor *bottomAnchor;
@property(readonly) NSLayoutAnchor *leadingAnchor;
@property(readonly) NSLayoutAnchor *trailingAnchor;
@property(readonly) NSLayoutAnchor *leftAnchor;
@property(readonly) NSLayoutAnchor *rightAnchor;
@end

@interface NSLayoutAnchor : NSObject
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)constant;
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)constant;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor;
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)anchor constant:(CGFloat)constant;
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)constant;
@end

@interface NSLayoutConstraint : NSObject
+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
@property(nonatomic, getter=isActive) BOOL active;
@end

@interface UITableView : UIView
- (instancetype)initWithFrame:(CGRect)frame style:(NSUInteger)style;
@property(nonatomic, weak) id<UITableViewDataSource> dataSource;
@property(nonatomic, weak) id<UITableViewDelegate> delegate;
- (UITableViewCell *)dequeueReusableCellWithIdentifier:(NSString *)identifier;
- (void)reloadData;
- (void)deselectRowAtIndexPath:(NSIndexPath *)indexPath animated:(BOOL)flag;
@end

@interface UITableViewCell : UIView
- (instancetype)initWithStyle:(NSUInteger)style reuseIdentifier:(NSString *)identifier;
@property(strong) UILabel *textLabel;
@property(strong) UILabel *detailTextLabel;
@property(nonatomic) NSInteger accessoryType;
@property(nonatomic, strong) UIView *accessoryView;
@end

@interface UITableViewHeaderFooterView : UIView
@end

@interface UIAction : NSObject
+ (instancetype)actionWithTitle:(NSString *)title style:(NSUInteger)style handler:(void (^)(UIAction *))handler;
@end

@interface UIAlertAction : NSObject
+ (instancetype)actionWithTitle:(nullable NSString *)title style:(NSUInteger)style handler:(void (^)(UIAlertAction *))handler;
@end

@interface UIAlertController : UIViewController
+ (instancetype)alertControllerWithTitle:(nullable NSString *)title message:(nullable NSString *)message preferredStyle:(NSUInteger)style;
- (void)addAction:(UIAlertAction *)action;
- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *))handler;
@property(readonly) NSArray<UITextField *> *textFields;
@end

@interface UITextField : UIView
@property(copy) NSString *text;
@property(copy) NSString *placeholder;
@property(nonatomic) NSInteger keyboardType;
@property(nonatomic) BOOL secureTextEntry;
@end

@interface UIDocumentPickerViewController : UIViewController
- (instancetype)initForOpeningContentTypes:(NSArray<UTType *> *)types asCopy:(BOOL)copy;
- (instancetype)initWithDocumentTypes:(NSArray<NSString *> *)types inMode:(NSUInteger)mode;
@property(nonatomic, weak) id<UIDocumentPickerDelegate> delegate;
@property(nonatomic) BOOL allowsMultipleSelection;
@end

@interface UIScreen : NSObject
+ (instancetype)mainScreen;
@property(readonly) CGRect bounds;
@end

@interface UIBarButtonItemGroup : NSObject
@end

@interface UIViewController (NavigationItems)
@property(copy) NSArray<UIBarButtonItem *> *rightBarButtonItems;
@property(strong) UIBarButtonItem *navigationItem;
@end

typedef CGFloat CGFloatAlias;
#define UIEdgeInsetsMake(top, left, bottom, right) ((UIEdgeInsets){top, left, bottom, right})

#endif
