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
static const CGFloat KBOverlayWindowLevel = 1000000000.0;

static __weak UIResponder *KBLastTextResponder = nil;

static void KBInstallResponderTracking(void);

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
@property (nonatomic, strong) UIWindow *debugWindow;
@property (nonatomic, strong) UILabel *debugLabel;
@property (nonatomic, strong) NSMutableArray<NSString *> *debugLines;

+ (instancetype)sharedManager;
- (void)beginMonitoring;
- (void)scheduleRefreshAfterFocus;
- (void)scheduleHideCheckAfterResign;
- (void)debugLog:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);

@end

#pragma mark - Responder Helpers

static BOOL KBResponderIsTextInput(UIResponder *responder)
{
    if (!responder) {
        return NO;
    }
    if ([responder isKindOfClass:[UITextField class]] ||
        [responder isKindOfClass:[UITextView class]]) {
        return YES;
    }
    if ([responder conformsToProtocol:@protocol(UIKeyInput)]) {
        return YES;
    }
    if ([responder respondsToSelector:@selector(insertText:)]) {
        return YES;
    }
    return NO;
}

static UIView *KBFindFirstTextResponderInView(UIView *view)
{
    if (!view) {
        return nil;
    }
    if (view.isFirstResponder && KBResponderIsTextInput(view)) {
        return view;
    }
    for (UIView *subview in view.subviews) {
        UIView *found = KBFindFirstTextResponderInView(subview);
        if (found) {
            return found;
        }
    }
    return nil;
}

static NSArray<UIWindow *> *KBAllWindows(void)
{
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) {
        return windows;
    }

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

    return windows;
}

static UIView *KBFindKeyboardImplKeyboardView(void)
{
    Class implClass = NSClassFromString(@"UIKeyboardImpl");
    if (!implClass) {
        return nil;
    }
    SEL sharedSelector = sel_registerName("sharedInstance");
    if (![implClass respondsToSelector:sharedSelector]) {
        return nil;
    }
    id impl = ((id (*)(id, SEL))objc_msgSend)(implClass, sharedSelector);
    if (!impl) {
        return nil;
    }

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
            if (type && type[0] == '@' && strstr(type, "UIKeyboard")) {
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
    return keyboardView;
}

static UIResponder *KBFindCurrentInputResponder(void)
{
    // 1. Most reliable: the text responder most recently seen becoming first
    // responder (tracked by swizzled UIResponder methods).
    UIResponder *tracked = KBLastTextResponder;
    if (tracked && tracked.isFirstResponder && KBResponderIsTextInput(tracked)) {
        return tracked;
    }

    // 2. Walk every window in the app looking for the current first responder.
    for (UIWindow *window in KBAllWindows()) {
        UIView *found = KBFindFirstTextResponderInView(window);
        if (found) {
            return found;
        }
    }

    // 3. Ask UIKeyboardImpl for its delegate, but verify it really is the
    // first responder so we never send actions to the wrong object.
    Class implClass = NSClassFromString(@"UIKeyboardImpl");
    if (implClass) {
        SEL sharedSelector = sel_registerName("sharedInstance");
        if ([implClass respondsToSelector:sharedSelector]) {
            id impl = ((id (*)(id, SEL))objc_msgSend)(implClass, sharedSelector);
            if (impl) {
                @try {
                    id delegate = [impl valueForKey:@"delegate"];
                    if ([delegate isKindOfClass:[UIResponder class]] &&
                        [(UIResponder *)delegate isFirstResponder] &&
                        KBResponderIsTextInput(delegate)) {
                        return (UIResponder *)delegate;
                    }
                } @catch (__unused NSException *exception) {
                }
            }
        }
    }

    return nil;
}

static UIWindowScene *KBFindActiveWindowScene(void)
{
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) {
        return nil;
    }
    UIWindowScene *fallback = nil;

    // Prefer the scene of the app's key window.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *window in app.windows) {
        if (window.isKeyWindow && window.windowScene &&
            window.windowScene.activationState != UISceneActivationStateBackground) {
            return window.windowScene;
        }
    }
#pragma clang diagnostic pop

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
    Class keyboardClass = NSClassFromString(@"UIKeyboard");
    Class dockClass = NSClassFromString(@"UIKeyboardDockView");
    UIWindow *candidate = nil;

    for (UIWindow *window in KBAllWindows()) {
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

    UIView *implKeyboardView = KBFindKeyboardImplKeyboardView();
    UIWindow *implWindow = implKeyboardView.window;
    if (implWindow && (!candidate || implWindow.windowLevel > candidate.windowLevel)) {
        candidate = implWindow;
    }

    return candidate;
}

static CGRect KBKeyboardFrameFromViews(void)
{
    UIWindow *keyboardWindow = KBFindKeyboardWindow();
    if (!keyboardWindow) {
        return CGRectZero;
    }

    UIView *host = nil;
    Class hostClass = NSClassFromString(@"UIInputSetHostView");
    if (hostClass) {
        host = KBFindViewOfClass(keyboardWindow, hostClass);
    }
    if (!host) {
        Class keyboardClass = NSClassFromString(@"UIKeyboard");
        if (keyboardClass) {
            host = KBFindViewOfClass(keyboardWindow, keyboardClass);
        }
    }
    if (!host) {
        host = KBFindKeyboardImplKeyboardView();
    }
    if (!host || !host.window) {
        return CGRectZero;
    }

    UIWindowScene *scene = host.window.windowScene;
    if (scene) {
        return [host convertRect:host.bounds toCoordinateSpace:scene.coordinateSpace];
    }
    return [host convertRect:host.bounds toView:nil];
}

static BOOL KBFrameIsVisible(CGRect frame)
{
    if (frame.size.width < 60.0 || frame.size.height < 60.0) {
        return NO;
    }
    CGRect screen = UIScreen.mainScreen.bounds;
    CGRect intersection = CGRectIntersection(frame, screen);
    if (CGRectIsNull(intersection) || CGRectIsEmpty(intersection)) {
        return NO;
    }
    return intersection.size.width >= 60.0 && intersection.size.height >= 60.0;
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

    KBToolbarAction action = (KBToolbarAction)sender.tag;
    UIResponder *target = KBFindCurrentInputResponder();
    NSString *targetName = target ? NSStringFromClass(target.class) : @"nil";
    [[KBKeyboardOverlayManager sharedManager] debugLog:@"tap tag=%ld target=%@",
     (long)action, targetName];

    if (action == KBToolbarActionNewline) {
        if (target) {
            [self performNewlineOnResponder:target];
            [[KBKeyboardOverlayManager sharedManager] debugLog:@"newline -> %@", targetName];
        }
        return;
    }

    SEL selector = NULL;
    switch (action) {
        case KBToolbarActionSelectAll:
            selector = @selector(selectAll:);
            break;
        case KBToolbarActionCopy:
            selector = @selector(copy:);
            break;
        case KBToolbarActionPaste:
            selector = @selector(paste:);
            break;
        default:
            break;
    }
    if (!selector) {
        return;
    }

    // Dispatch through UIKit's responder chain first (same path as the
    // system edit menu). This works with any first responder, including
    // custom text inputs where calling the selector directly is ignored.
    BOOL handled = [[UIApplication sharedApplication] sendAction:selector
                                                              to:nil
                                                            from:sender
                                                        forEvent:nil];
    if (!handled && target && [target respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(target, selector, nil);
        handled = YES;
    }
    [[KBKeyboardOverlayManager sharedManager] debugLog:@"action=%@ handled=%d",
     NSStringFromSelector(selector), handled ? 1 : 0];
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
        _debugLines = [NSMutableArray array];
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

    KBInstallResponderTracking();

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self
               selector:@selector(handleKeyboardWillShow:)
                   name:UIKeyboardWillShowNotification
                 object:nil];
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

    [self debugLog:@"started app=%@", bundleIdentifier ?: @"?"];
}

- (void)runOnMainThread:(dispatch_block_t)block
{
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

#pragma mark - Debug Overlay

- (void)debugLog:(NSString *)format, ...
{
    if (![KBPreferences sharedInstance].debugOverlay) {
        return;
    }
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    if (!self.debugLines) {
        self.debugLines = [NSMutableArray array];
    }
    [self.debugLines addObject:message];
    while (self.debugLines.count > 14) {
        [self.debugLines removeObjectAtIndex:0];
    }
    if (self.debugWindow && [NSThread isMainThread]) {
        self.debugLabel.text = [self.debugLines componentsJoinedByString:@"\n"];
    }
}

- (void)updateDebugOverlay
{
    if (![NSThread isMainThread]) {
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf updateDebugOverlay];
        });
        return;
    }

    if (![KBPreferences sharedInstance].debugOverlay) {
        if (self.debugWindow) {
            self.debugWindow.hidden = YES;
        }
        return;
    }
    if (!self.started) {
        return;
    }

    UIWindowScene *scene = KBFindActiveWindowScene();
    if (!self.debugWindow) {
        KBOverlayWindow *window = nil;
        if (scene) {
            window = [[KBOverlayWindow alloc] initWithWindowScene:scene];
        } else {
            window = [[KBOverlayWindow alloc] initWithFrame:CGRectZero];
        }
        window.backgroundColor = [UIColor clearColor];
        window.opaque = NO;
        window.windowLevel = KBOverlayWindowLevel + 2.0;
        window.userInteractionEnabled = NO;

        UIViewController *controller = [[UIViewController alloc] init];
        controller.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
        controller.view.userInteractionEnabled = NO;

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.numberOfLines = 0;
        label.font = [UIFont monospacedSystemFontOfSize:10.0 weight:UIFontWeightRegular];
        label.textColor = [UIColor whiteColor];
        label.userInteractionEnabled = NO;
        [controller.view addSubview:label];

        window.rootViewController = controller;
        self.debugWindow = window;
        self.debugLabel = label;
    }

    CGFloat width = MIN(360.0, UIScreen.mainScreen.bounds.size.width - 16.0);
    CGFloat height = 160.0;
    self.debugWindow.frame = CGRectMake(8.0, 54.0, width, height);
    self.debugWindow.rootViewController.view.frame = CGRectMake(0.0, 0.0, width, height);
    self.debugLabel.frame = CGRectMake(6.0, 6.0, width - 12.0, height - 12.0);
    self.debugLabel.text = [self.debugLines componentsJoinedByString:@"\n"];
    self.debugWindow.hidden = NO;
}

#pragma mark - Window Level

- (CGFloat)desiredWindowLevel
{
    // The system keyboard window sits far above UIWindowLevelAlert on iOS 16.
    // Use a very high level even if the keyboard window cannot be found so the
    // overlay is never hidden behind the keyboard.
    CGFloat level = KBOverlayWindowLevel;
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
    window.userInteractionEnabled = YES;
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
    if (self.overlayWindow && !self.overlayWindow.hidden) {
        self.overlayWindow.hidden = YES;
        [self debugLog:@"hide overlay"];
    }
}

- (BOOL)frameIsUsable:(CGRect)frame
{
    return KBFrameIsVisible(frame);
}

- (void)showOrUpdateWithKeyboardFrame:(CGRect)keyboardFrame
{
    if (![NSThread isMainThread]) {
        return;
    }
    if (![UIApplication sharedApplication]) {
        return;
    }
    if (!self.started) {
        return;
    }

    KBPreferences *prefs = [KBPreferences sharedInstance];
    if (!prefs.enabled ||
        !(prefs.showSelectAll || prefs.showCopy || prefs.showPaste || prefs.showNewline)) {
        [self debugLog:@"prefs disabled"];
        [self hideOverlay];
        return;
    }

    if (![self frameIsUsable:keyboardFrame]) {
        [self debugLog:@"bad frame %@", NSStringFromCGRect(keyboardFrame)];
        [self hideOverlay];
        return;
    }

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
        [self debugLog:@"no scene"];
        return;
    }

    self.overlayWindow.windowLevel = [self desiredWindowLevel];

    CGFloat screenWidth = UIScreen.mainScreen.bounds.size.width;
    CGFloat x = CGRectGetMidX(keyboardFrame) - size.width / 2.0;
    x = MAX(8.0, MIN(x, screenWidth - size.width - 8.0));
    CGFloat y = CGRectGetMaxY(keyboardFrame) - self.toolbar.bottomOffset - size.height;
    CGRect frame = CGRectIntegral(CGRectMake(x, y, size.width, size.height));

    self.overlayWindow.frame = frame;
    self.overlayWindow.rootViewController.view.frame = CGRectMake(0, 0, size.width, size.height);
    self.toolbar.frame = self.overlayWindow.rootViewController.view.bounds;
    self.overlayWindow.hidden = NO;

    [self debugLog:@"show %@ lvl=%.0f scene=%d",
     NSStringFromCGRect(frame), self.overlayWindow.windowLevel, scene ? 1 : 0];
    [self updateDebugOverlay];
}

#pragma mark - Keyboard Events

- (void)handleKeyboardShowNotification:(NSNotification *)notification
{
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!value) {
        [self scheduleRefreshAfterFocus];
        return;
    }
    CGRect frame = [value CGRectValue];
    [self runOnMainThread:^{
        if (![self frameIsUsable:frame]) {
            return;
        }
        self.keyboardVisible = YES;
        self.keyboardFrame = frame;
        [self debugLog:@"kb show %@", NSStringFromCGRect(frame)];
        [self showOrUpdateWithKeyboardFrame:frame];
        [self updateDebugOverlay];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self.keyboardVisible) {
                [self showOrUpdateWithKeyboardFrame:self.keyboardFrame];
            }
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self.keyboardVisible) {
                CGRect current = self.keyboardFrame;
                if (![self frameIsUsable:current]) {
                    current = KBKeyboardFrameFromViews();
                }
                if ([self frameIsUsable:current]) {
                    self.keyboardFrame = current;
                    [self showOrUpdateWithKeyboardFrame:current];
                }
            }
        });
    }];
}

- (void)handleKeyboardWillShow:(NSNotification *)notification
{
    [self handleKeyboardShowNotification:notification];
}

- (void)handleKeyboardDidShow:(NSNotification *)notification
{
    [self handleKeyboardShowNotification:notification];
}

- (void)handleKeyboardWillChangeFrame:(NSNotification *)notification
{
    [self handleKeyboardChangeFrame:notification];
}

- (void)handleKeyboardDidChangeFrame:(NSNotification *)notification
{
    [self handleKeyboardChangeFrame:notification];
}

- (void)handleKeyboardChangeFrame:(NSNotification *)notification
{
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!value) {
        return;
    }
    CGRect frame = [value CGRectValue];
    [self runOnMainThread:^{
        if (![self frameIsUsable:frame]) {
            if (self.keyboardVisible) {
                self.keyboardVisible = NO;
                [self hideOverlay];
            }
            return;
        }
        self.keyboardVisible = YES;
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

#pragma mark - Focus-driven refresh

- (void)scheduleRefreshAfterFocus
{
    if (!self.started) {
        return;
    }
    [self runOnMainThread:^{
        const double delays[3] = {0.10, 0.25, 0.45};
        for (int i = 0; i < 3; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self refreshFromKeyboardIfPossible];
            });
        }
    }];
}

- (void)refreshFromKeyboardIfPossible
{
    if (!self.started) {
        return;
    }
    if (![NSThread isMainThread]) {
        return;
    }
    if (![KBPreferences sharedInstance].enabled) {
        return;
    }
    UIWindow *keyboardWindow = KBFindKeyboardWindow();
    if (!keyboardWindow || keyboardWindow.hidden) {
        return;
    }

    CGRect frame = self.keyboardFrame;
    if (![self frameIsUsable:frame]) {
        frame = KBKeyboardFrameFromViews();
    }
    if (![self frameIsUsable:frame]) {
        return;
    }
    self.keyboardVisible = YES;
    self.keyboardFrame = frame;
    [self showOrUpdateWithKeyboardFrame:frame];
}

- (void)scheduleHideCheckAfterResign
{
    if (!self.started) {
        return;
    }
    [self runOnMainThread:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!KBFindCurrentInputResponder()) {
                self.keyboardVisible = NO;
                [self hideOverlay];
            }
        });
    }];
}

#pragma mark - App / Prefs

- (void)preferencesDidChange:(NSNotification *)notification
{
    [self runOnMainThread:^{
        if (self.toolbar) {
            [self.toolbar reloadPreferences];
        }
        [self updateDebugOverlay];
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
        if (self.debugWindow) {
            self.debugWindow.hidden = YES;
        }
    }];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    [self runOnMainThread:^{
        if (self.toolbar) {
            [self.toolbar reloadPreferences];
        }
        [self updateDebugOverlay];
        if (self.keyboardVisible) {
            [self showOrUpdateWithKeyboardFrame:self.keyboardFrame];
        }
    }];
}

@end

#pragma mark - First Responder Tracking

@interface UIResponder (KBKeyboardToolsTracking)
- (BOOL)kbt_becomeFirstResponder;
- (BOOL)kbt_resignFirstResponder;
@end

@implementation UIResponder (KBKeyboardToolsTracking)

- (BOOL)kbt_becomeFirstResponder
{
    BOOL result = [self kbt_becomeFirstResponder];
    if (result && KBResponderIsTextInput(self)) {
        KBLastTextResponder = self;
        [[KBKeyboardOverlayManager sharedManager] scheduleRefreshAfterFocus];
    }
    return result;
}

- (BOOL)kbt_resignFirstResponder
{
    UIResponder *selfResponder = self;
    BOOL result = [self kbt_resignFirstResponder];
    if (result && KBLastTextResponder == selfResponder) {
        KBLastTextResponder = nil;
        [[KBKeyboardOverlayManager sharedManager] scheduleHideCheckAfterResign];
    }
    return result;
}

@end

static void KBInstallResponderTracking(void)
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = [UIResponder class];

        Method originalBecome = class_getInstanceMethod(cls, @selector(becomeFirstResponder));
        Method swizzledBecome = class_getInstanceMethod(cls, @selector(kbt_becomeFirstResponder));
        if (originalBecome && swizzledBecome) {
            method_exchangeImplementations(originalBecome, swizzledBecome);
        }

        Method originalResign = class_getInstanceMethod(cls, @selector(resignFirstResponder));
        Method swizzledResign = class_getInstanceMethod(cls, @selector(kbt_resignFirstResponder));
        if (originalResign && swizzledResign) {
            method_exchangeImplementations(originalResign, swizzledResign);
        }
    });
}
