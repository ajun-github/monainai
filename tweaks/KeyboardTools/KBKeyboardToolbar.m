//
//  KBKeyboardToolbar.m
//  KeyboardTools
//

#import "KBKeyboardToolbar.h"
#import "KBPreferences.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

typedef NS_ENUM(NSInteger, KBToolbarAction) {
    KBToolbarActionSelectAll = 0,
    KBToolbarActionCopy,
    KBToolbarActionPaste,
    KBToolbarActionNewline,
};

static const CGFloat KBButtonSpacing = 5.0;

@interface KBKeyboardToolbar ()

@property (nonatomic, strong) UIStackView *stackView;
@property (nonatomic, copy) NSString *layoutSignature;
@property (nonatomic, assign) CGFloat toolbarHeight;
@property (nonatomic, assign) CGFloat bottomOffset;
@property (nonatomic, assign) CGFloat buttonWidth;

- (void)applyPreferences;
- (CGSize)preferredSize;

@end

@interface KBKeyboardOverlayManager : NSObject

@property (nonatomic, strong) UIWindow *overlayWindow;
@property (nonatomic, strong) KBKeyboardToolbar *toolbar;
@property (nonatomic, assign) CGRect keyboardFrame;
@property (nonatomic, assign) BOOL keyboardVisible;
@property (nonatomic, assign) BOOL started;

+ (instancetype)sharedManager;
- (void)beginMonitoring;

@end

#pragma mark - Input Responder Helpers

static UIView *KBFindFirstTextResponderInView(UIView *view)
{
    if (!view) {
        return nil;
    }
    if (view.isFirstResponder) {
        if ([view isKindOfClass:[UITextField class]] ||
            [view isKindOfClass:[UITextView class]] ||
            [view respondsToSelector:@selector(insertText:)] ||
            [view respondsToSelector:@selector(selectAll:)]) {
            return view;
        }
    }
    for (UIView *subview in view.subviews) {
        UIView *found = KBFindFirstTextResponderInView(subview);
        if (found) {
            return found;
        }
    }
    return nil;
}

static UIResponder *KBFindCurrentInputResponder(void)
{
    // UIKeyboardImpl keeps the current text input responder as its delegate.
    Class implClass = NSClassFromString(@"UIKeyboardImpl");
    if (implClass) {
        SEL sharedSelector = sel_registerName("sharedInstance");
        if ([implClass respondsToSelector:sharedSelector]) {
            id impl = ((id (*)(id, SEL))objc_msgSend)(implClass, sharedSelector);
            if (impl) {
                @try {
                    id delegate = [impl valueForKey:@"delegate"];
                    if ([delegate isKindOfClass:[UIResponder class]] &&
                        ([delegate isKindOfClass:[UITextField class]] ||
                         [delegate isKindOfClass:[UITextView class]] ||
                         [delegate respondsToSelector:@selector(insertText:)] ||
                         [delegate respondsToSelector:@selector(selectAll:)])) {
                        return delegate;
                    }
                } @catch (__unused NSException *exception) {
                }
            }
        }
    }

    // Fallback: search every window for the first responder.
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];

    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (![windows containsObject:window]) {
                [windows addObject:window];
            }
        }
    }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *window in app.windows) {
        if (![windows containsObject:window]) {
            [windows addObject:window];
        }
    }
#pragma clang diagnostic pop

    for (UIWindow *window in windows) {
        UIView *found = KBFindFirstTextResponderInView(window);
        if (found) {
            return found;
        }
    }

    return nil;
}

static UIWindowScene *KBFindActiveWindowScene(void)
{
    UIApplication *app = [UIApplication sharedApplication];
    UIWindowScene *fallback = nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        if (scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
        if (scene.activationState != UISceneActivationStateBackground && !fallback) {
            fallback = (UIWindowScene *)scene;
        }
    }
    if (!fallback) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        for (UIWindow *window in app.windows) {
            if (window.windowScene) {
                return window.windowScene;
            }
        }
#pragma clang diagnostic pop
    }
    return fallback;
}

static UIView *KBFindViewOfClass(UIView *view, Class targetClass)
{
    if (!view || !targetClass) {
        return nil;
    }
    if ([view isKindOfClass:targetClass]) {
        return view;
    }
    for (UIView *subview in view.subviews) {
        UIView *found = KBFindViewOfClass(subview, targetClass);
        if (found) {
            return found;
        }
    }
    return nil;
}

static UIWindow *KBFindKeyboardWindow(void)
{
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];

    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (![windows containsObject:window]) {
                [windows addObject:window];
            }
        }
    }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *window in app.windows) {
        if (![windows containsObject:window]) {
            [windows addObject:window];
        }
    }
#pragma clang diagnostic pop

    Class keyboardClass = NSClassFromString(@"UIKeyboard");
    Class dockClass = NSClassFromString(@"UIKeyboardDockView");
    UIWindow *candidate = nil;

    // The keyboard lives in windows with a very high window level (above
    // UIWindowLevelAlert), so do not skip high-level windows here. Pick the
    // highest-level matching window so the overlay can be placed above it.
    for (UIWindow *window in windows) {
        BOOL matches = (KBFindViewOfClass(window, keyboardClass) || KBFindViewOfClass(window, dockClass));
        if (!matches) {
            NSString *className = NSStringFromClass(window.class);
            matches = ([className rangeOfString:@"Keyboard" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [className rangeOfString:@"TextEffects"].location != NSNotFound);
        }
        if (matches && (!candidate || window.windowLevel > candidate.windowLevel)) {
            candidate = window;
        }
    }

    if (candidate) {
        return candidate;
    }

    Class implClass = NSClassFromString(@"UIKeyboardImpl");
    if (implClass) {
        SEL sharedSelector = sel_registerName("sharedInstance");
        if ([implClass respondsToSelector:sharedSelector]) {
            id impl = ((id (*)(id, SEL))objc_msgSend)(implClass, sharedSelector);
            if (impl) {
                UIView *keyboardView = nil;
                @try {
                    id value = [impl valueForKey:@"keyboard"];
                    if ([value isKindOfClass:[UIView class]]) {
                        keyboardView = value;
                    }
                } @catch (__unused NSException *exception) {
                }
                if (!keyboardView) {
                    unsigned int ivarCount = 0;
                    Ivar *ivars = class_copyIvarList(implClass, &ivarCount);
                    for (unsigned int i = 0; i < ivarCount; i++) {
                        const char *type = ivar_getTypeEncoding(ivars[i]);
                        if (type && strstr(type, "UIKeyboard")) {
                            id value = object_getIvar(impl, ivars[i]);
                            if ([value isKindOfClass:[UIView class]]) {
                                keyboardView = value;
                                break;
                            }
                        }
                    }
                    if (ivars) {
                        free(ivars);
                    }
                }
                if (keyboardView.window) {
                    return keyboardView.window;
                }
            }
        }
    }

    return nil;
}

#pragma mark - Toolbar

@implementation KBKeyboardToolbar

+ (instancetype)sharedToolbar
{
    static KBKeyboardToolbar *toolbar = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        toolbar = [[KBKeyboardToolbar alloc] initWithFrame:CGRectZero];
    });
    return toolbar;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.hidden = NO;
        self.toolbarHeight = 32.0;
        self.bottomOffset = 28.0;
        self.buttonWidth = 46.0;

        _stackView = [[UIStackView alloc] init];
        _stackView.axis = UILayoutConstraintAxisHorizontal;
        _stackView.distribution = UIStackViewDistributionFillEqually;
        _stackView.alignment = UIStackViewAlignmentFill;
        _stackView.spacing = KBButtonSpacing;
        _stackView.translatesAutoresizingMaskIntoConstraints = NO;
        _stackView.insetsLayoutMarginsFromSafeArea = NO;
        [self addSubview:_stackView];

        [NSLayoutConstraint activateConstraints:@[
            [_stackView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_stackView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_stackView.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_stackView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        ]];
    }
    return self;
}

- (void)reloadPreferences
{
    [[KBPreferences sharedInstance] reload];
    [self applyPreferences];
}

- (void)applyPreferences
{
    KBPreferences *prefs = [KBPreferences sharedInstance];

    CGFloat height = prefs.toolbarHeight;
    if (height < 24.0) height = 24.0;
    if (height > 48.0) height = 48.0;
    self.toolbarHeight = height;

    CGFloat offset = prefs.bottomOffset;
    if (offset < 16.0) offset = 16.0;
    if (offset > 48.0) offset = 48.0;
    self.bottomOffset = offset;

    CGFloat font = prefs.fontSize;
    if (font < 12.0) font = 12.0;
    if (font > 20.0) font = 20.0;

    CGFloat buttonWidth = ceil(font * 2.0 + 16.0);
    if (buttonWidth < 46.0) buttonWidth = 46.0;
    if (buttonWidth > 60.0) buttonWidth = 60.0;
    self.buttonWidth = buttonWidth;

    NSString *signature = [NSString stringWithFormat:@"%d%d%d%d-%.1f",
                           prefs.showSelectAll ? 1 : 0,
                           prefs.showCopy ? 1 : 0,
                           prefs.showPaste ? 1 : 0,
                           prefs.showNewline ? 1 : 0,
                           font];
    if (!self.layoutSignature || ![self.layoutSignature isEqualToString:signature]) {
        self.layoutSignature = signature;
        [self rebuildButtonsWithPreferences:prefs fontSize:font];
    }
}

- (CGSize)preferredSize
{
    NSInteger count = (NSInteger)self.stackView.arrangedSubviews.count;
    if (count <= 0) {
        return CGSizeZero;
    }
    CGFloat width = count * self.buttonWidth + (count - 1) * KBButtonSpacing;
    return CGSizeMake(width, self.toolbarHeight);
}

- (void)rebuildButtonsWithPreferences:(KBPreferences *)prefs fontSize:(CGFloat)fontSize
{
    for (UIView *view in [self.stackView.arrangedSubviews copy]) {
        [self.stackView removeArrangedSubview:view];
        [view removeFromSuperview];
    }

    if (prefs.showSelectAll) {
        [self addButtonForAction:KBToolbarActionSelectAll title:@"全选" fontSize:fontSize];
    }
    if (prefs.showCopy) {
        [self addButtonForAction:KBToolbarActionCopy title:@"复制" fontSize:fontSize];
    }
    if (prefs.showPaste) {
        [self addButtonForAction:KBToolbarActionPaste title:@"粘贴" fontSize:fontSize];
    }
    if (prefs.showNewline) {
        [self addButtonForAction:KBToolbarActionNewline title:@"换行" fontSize:fontSize];
    }
}

- (void)addButtonForAction:(KBToolbarAction)action title:(NSString *)title fontSize:(CGFloat)fontSize
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = action;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traitCollection) {
        if (traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithWhite:0.30 alpha:0.95];
        }
        return [UIColor colorWithWhite:1.0 alpha:0.92];
    }];
    button.layer.cornerRadius = 7.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.clipsToBounds = YES;
    button.titleLabel.font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightMedium];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.75;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    button.accessibilityLabel = title;
    [button addTarget:self
               action:@selector(actionButtonTapped:)
     forControlEvents:UIControlEventTouchUpInside];
    [self.stackView addArrangedSubview:button];
}

#pragma mark - Actions

- (void)actionButtonTapped:(UIButton *)sender
{
    KBPreferences *prefs = [KBPreferences sharedInstance];
    if (prefs.hapticFeedback) {
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator prepare];
        [generator impactOccurred];
    }

    UIResponder *target = KBFindCurrentInputResponder();
    if (!target) {
        return;
    }

    switch ((KBToolbarAction)sender.tag) {
        case KBToolbarActionSelectAll:
            [self performEditAction:@selector(selectAll:) onResponder:target];
            break;
        case KBToolbarActionCopy:
            [self performEditAction:@selector(copy:) onResponder:target];
            break;
        case KBToolbarActionPaste:
            [self performEditAction:@selector(paste:) onResponder:target];
            break;
        case KBToolbarActionNewline:
            [self performNewlineOnResponder:target];
            break;
    }
}

- (void)performEditAction:(SEL)action onResponder:(UIResponder *)responder
{
    if ([responder respondsToSelector:action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(responder, action, nil);
    } else {
        [[UIApplication sharedApplication] sendAction:action
                                                   to:nil
                                                 from:self
                                             forEvent:nil];
    }
}

- (void)performNewlineOnResponder:(UIResponder *)responder
{
    if ([responder isKindOfClass:[UITextField class]]) {
        UITextField *field = (UITextField *)responder;
        id<UITextFieldDelegate> delegate = field.delegate;
        BOOL shouldResign = YES;
        if ([delegate respondsToSelector:@selector(textFieldShouldReturn:)]) {
            shouldResign = [delegate textFieldShouldReturn:field];
        }
        if (shouldResign) {
            [field resignFirstResponder];
        }
        return;
    }

    if ([responder respondsToSelector:@selector(insertText:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(responder, @selector(insertText:), @"\n");
    }
}

+ (void)startMonitoring
{
    [[KBKeyboardOverlayManager sharedManager] beginMonitoring];
}

@end

#pragma mark - Overlay Window

@interface KBOverlayWindow : UIWindow
@end

@implementation KBOverlayWindow

- (BOOL)canBecomeKeyWindow
{
    return NO;
}

@end

@implementation KBKeyboardOverlayManager

+ (instancetype)sharedManager
{
    static KBKeyboardOverlayManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[KBKeyboardOverlayManager alloc] init];
    });
    return manager;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _keyboardFrame = CGRectZero;
    }
    return self;
}

- (void)beginMonitoring
{
    // This tweak is injected into SpringBoard as well (it contains UIApplication).
    // Never touch SpringBoard's UI hierarchy from here, otherwise a crash at
    // launch sends the device into safe mode. The toolbar is only needed in apps.
    NSString *bundleIdentifier = [NSBundle mainBundle].bundleIdentifier;
    if ([bundleIdentifier isEqualToString:@"com.apple.springboard"] ||
        [[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) {
        return;
    }
    if (self.started) {
        return;
    }
    self.started = YES;

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self
               selector:@selector(handleKeyboardDidShow:)
                   name:UIKeyboardDidShowNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(handleKeyboardWillChangeFrame:)
                   name:UIKeyboardWillChangeFrameNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(handleKeyboardDidChangeFrame:)
                   name:UIKeyboardDidChangeFrameNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(handleKeyboardWillHide:)
                   name:UIKeyboardWillHideNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(handleKeyboardDidHide:)
                   name:UIKeyboardDidHideNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(preferencesDidChange:)
                   name:KBPreferencesChangedNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(applicationDidEnterBackground:)
                   name:UIApplicationDidEnterBackgroundNotification
                 object:nil];
    [center addObserver:self
               selector:@selector(applicationDidBecomeActive:)
                   name:UIApplicationDidBecomeActiveNotification
                 object:nil];
}

- (void)runOnMainThread:(dispatch_block_t)block
{
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

- (CGFloat)desiredWindowLevel
{
    // The system keyboard window sits far above UIWindowLevelAlert (around
    // 10000000 on iOS 16). If we only used Alert + 1 the overlay would be
    // rendered behind the keyboard and look like nothing appeared.
    CGFloat level = MAX(UIWindowLevelAlert + 1.0, 10000001.0);
    UIWindow *keyboardWindow = KBFindKeyboardWindow();
    if (keyboardWindow) {
        level = MAX(level, keyboardWindow.windowLevel + 1.0);
    }
    return level;
}

- (void)createOverlayWindowWithScene:(UIWindowScene *)scene
{
    if (self.overlayWindow) {
        self.overlayWindow.hidden = YES;
        self.overlayWindow = nil;
    }

    KBOverlayWindow *window = nil;
    if (scene) {
        window = [[KBOverlayWindow alloc] initWithWindowScene:scene];
    } else {
        window = [[KBOverlayWindow alloc] initWithFrame:CGRectZero];
    }

    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;
    window.hidden = YES;
    window.windowLevel = [self desiredWindowLevel];

    UIViewController *controller = [[UIViewController alloc] init];
    controller.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = controller;

    [self.toolbar removeFromSuperview];
    [controller.view addSubview:self.toolbar];
    self.overlayWindow = window;
}

- (void)hideOverlay
{
    if (self.overlayWindow) {
        self.overlayWindow.hidden = YES;
    }
}

- (void)showOrUpdateWithKeyboardFrame:(CGRect)keyboardFrame
{
    if (![NSThread isMainThread]) {
        return;
    }
    if (![UIApplication sharedApplication]) {
        return;
    }

    KBPreferences *prefs = [KBPreferences sharedInstance];
    if (!prefs.enabled ||
        !(prefs.showSelectAll || prefs.showCopy || prefs.showPaste || prefs.showNewline)) {
        [self hideOverlay];
        return;
    }

    // Do not require finding the text responder just to show the toolbar;
    // some apps host the responder in a way that is hard to discover, and the
    // responder is resolved again when a button is tapped.

    // Create the toolbar lazily, only on the main thread after the keyboard is
    // actually on screen (never from the dylib constructor).
    if (!self.toolbar) {
        self.toolbar = [KBKeyboardToolbar sharedToolbar];
    }

    [self.toolbar applyPreferences];
    CGSize size = [self.toolbar preferredSize];
    if (size.width <= 0.0 || size.height <= 0.0) {
        [self hideOverlay];
        return;
    }

    UIWindowScene *scene = KBFindActiveWindowScene();
    if (!self.overlayWindow || (scene && self.overlayWindow.windowScene != scene)) {
        [self createOverlayWindowWithScene:scene];
    }
    if (!self.overlayWindow) {
        return;
    }

    self.overlayWindow.windowLevel = [self desiredWindowLevel];

    CGFloat x = CGRectGetMidX(keyboardFrame) - size.width / 2.0;
    CGFloat y = CGRectGetMaxY(keyboardFrame) - self.toolbar.bottomOffset - size.height;
    CGRect frame = CGRectIntegral(CGRectMake(x, y, size.width, size.height));

    self.overlayWindow.frame = frame;
    self.overlayWindow.rootViewController.view.frame = CGRectMake(0, 0, size.width, size.height);
    self.toolbar.frame = self.overlayWindow.rootViewController.view.bounds;
    self.overlayWindow.hidden = NO;
}

- (BOOL)frameIsUsable:(CGRect)frame
{
    return frame.size.width >= 60.0 && frame.size.height >= 60.0;
}

- (void)handleKeyboardDidShow:(NSNotification *)notification
{
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!value) {
        return;
    }
    CGRect frame = [value CGRectValue];
    [self runOnMainThread:^{
        if (![self frameIsUsable:frame]) {
            return;
        }
        self.keyboardVisible = YES;
        self.keyboardFrame = frame;
        [self showOrUpdateWithKeyboardFrame:frame];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self.keyboardVisible) {
                [self showOrUpdateWithKeyboardFrame:self.keyboardFrame];
            }
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self.keyboardVisible) {
                [self showOrUpdateWithKeyboardFrame:self.keyboardFrame];
            }
        });
    }];
}

- (void)handleKeyboardWillChangeFrame:(NSNotification *)notification
{
    if (!self.keyboardVisible) {
        return;
    }
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!value) {
        return;
    }
    CGRect frame = [value CGRectValue];
    [self runOnMainThread:^{
        if (!self.keyboardVisible) {
            return;
        }
        if (![self frameIsUsable:frame]) {
            [self hideOverlay];
            return;
        }
        self.keyboardFrame = frame;
        [self showOrUpdateWithKeyboardFrame:frame];
    }];
}

- (void)handleKeyboardDidChangeFrame:(NSNotification *)notification
{
    if (!self.keyboardVisible) {
        return;
    }
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!value) {
        return;
    }
    CGRect frame = [value CGRectValue];
    [self runOnMainThread:^{
        if (!self.keyboardVisible) {
            return;
        }
        if (![self frameIsUsable:frame]) {
            [self hideOverlay];
            return;
        }
        self.keyboardFrame = frame;
        [self showOrUpdateWithKeyboardFrame:frame];
    }];
}

- (void)handleKeyboardWillHide:(NSNotification *)notification
{
    [self runOnMainThread:^{
        self.keyboardVisible = NO;
        [self hideOverlay];
    }];
}

- (void)handleKeyboardDidHide:(NSNotification *)notification
{
    [self runOnMainThread:^{
        self.keyboardVisible = NO;
        [self hideOverlay];
    }];
}

- (void)preferencesDidChange:(NSNotification *)notification
{
    [self runOnMainThread:^{
        if (self.toolbar) {
            [self.toolbar reloadPreferences];
        }
        if (self.keyboardVisible) {
            [self showOrUpdateWithKeyboardFrame:self.keyboardFrame];
        }
    }];
}

- (void)applicationDidEnterBackground:(NSNotification *)notification
{
    [self runOnMainThread:^{
        self.keyboardVisible = NO;
        [self hideOverlay];
    }];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    [self runOnMainThread:^{
        if (self.toolbar) {
            [self.toolbar reloadPreferences];
        }
        if (self.keyboardVisible) {
            [self showOrUpdateWithKeyboardFrame:self.keyboardFrame];
        }
    }];
}

@end
