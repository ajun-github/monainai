//
//  KBKeyboardToolbar.m
//  KeyboardTools
//

#import "KBKeyboardToolbar.h"
#import "KBPreferences.h"
#import <objc/message.h>
#import <objc/runtime.h>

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

@end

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
        self.hidden = YES;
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

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(preferencesDidChange:)
                                                     name:KBPreferencesChangedNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidBecomeActive:)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
    }
    return self;
}

#pragma mark - Preferences / Layout

- (void)reloadPreferences
{
    [[KBPreferences sharedInstance] reload];
    [self applyPreferences];
}

- (void)preferencesDidChange:(NSNotification *)notification
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [self applyPreferences];
        if ([self.superview isKindOfClass:[UIWindow class]]) {
            [self.superview bringSubviewToFront:self];
        }
    });
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [self reloadPreferences];
    });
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

    if ([self.superview isKindOfClass:[UIWindow class]]) {
        [self updateFrameInWindow:(UIWindow *)self.superview];
    }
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
            return [UIColor colorWithWhite:0.30 alpha:0.92];
        }
        return [UIColor colorWithWhite:1.0 alpha:0.88];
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

- (void)updateFrameInWindow:(UIWindow *)window
{
    NSInteger count = (NSInteger)self.stackView.arrangedSubviews.count;
    if (count <= 0) {
        self.hidden = YES;
        return;
    }

    CGFloat width = count * self.buttonWidth + (count - 1) * KBButtonSpacing;
    CGFloat height = self.toolbarHeight;
    CGFloat x = (window.bounds.size.width - width) / 2.0;
    CGFloat y = window.bounds.size.height - self.bottomOffset - height;
    self.frame = CGRectIntegral(CGRectMake(x, y, width, height));
}

#pragma mark - Attach / Detach

- (void)attachToKeyboardWindow:(UIWindow *)window
{
    if (!window) {
        return;
    }

    if (self.superview != window) {
        [self removeFromSuperview];
        [window addSubview:self];
    } else {
        [window bringSubviewToFront:self];
    }

    self.hidden = NO;
    [self applyPreferences];
    [self updateFrameInWindow:window];
}

- (void)detachFromKeyboardWindow
{
    [self removeFromSuperview];
    self.hidden = YES;
}

#pragma mark - Keyboard Monitoring

+ (void)startMonitoring
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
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
    });
}

+ (void)runOnMainThread:(dispatch_block_t)block
{
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

+ (BOOL)keyboardFrameIsVisibleFromNotification:(NSNotification *)notification
{
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (!value) {
        return YES;
    }
    CGRect frame = [value CGRectValue];
    if (frame.size.height < 50.0 || frame.size.width < 50.0) {
        return NO;
    }
    CGRect screenBounds = UIScreen.mainScreen.bounds;
    return CGRectIntersectsRect(frame, screenBounds);
}

+ (void)scheduleAttachRetries
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self attachIfPossible];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self attachIfPossible];
    });
}

+ (void)handleKeyboardWillShow:(NSNotification *)notification
{
    BOOL visible = [self keyboardFrameIsVisibleFromNotification:notification];
    [self runOnMainThread:^{
        if (visible) {
            [self attachIfPossible];
        }
    }];
    if (visible) {
        [self scheduleAttachRetries];
    }
}

+ (void)handleKeyboardDidShow:(NSNotification *)notification
{
    BOOL visible = [self keyboardFrameIsVisibleFromNotification:notification];
    [self runOnMainThread:^{
        if (visible) {
            [self attachIfPossible];
        }
    }];
}

+ (void)handleKeyboardWillChangeFrame:(NSNotification *)notification
{
    BOOL visible = [self keyboardFrameIsVisibleFromNotification:notification];
    [self runOnMainThread:^{
        if (visible) {
            [self attachIfPossible];
        } else {
            [[self sharedToolbar] detachFromKeyboardWindow];
        }
    }];
    if (visible) {
        [self scheduleAttachRetries];
    }
}

+ (void)handleKeyboardDidChangeFrame:(NSNotification *)notification
{
    BOOL visible = [self keyboardFrameIsVisibleFromNotification:notification];
    [self runOnMainThread:^{
        if (visible) {
            [self attachIfPossible];
        }
    }];
}

+ (void)handleKeyboardWillHide:(NSNotification *)notification
{
    [self runOnMainThread:^{
        [[self sharedToolbar] detachFromKeyboardWindow];
    }];
}

+ (void)handleKeyboardDidHide:(NSNotification *)notification
{
    [self runOnMainThread:^{
        [[self sharedToolbar] detachFromKeyboardWindow];
    }];
}

+ (void)attachIfPossible
{
    KBPreferences *prefs = [KBPreferences sharedInstance];
    if (!prefs.enabled ||
        !(prefs.showSelectAll || prefs.showCopy || prefs.showPaste || prefs.showNewline)) {
        [[self sharedToolbar] detachFromKeyboardWindow];
        return;
    }

    UIWindow *window = KBFindKeyboardWindow();
    if (!window) {
        return;
    }
    [[self sharedToolbar] attachToKeyboardWindow:window];
}

#pragma mark - Finding Keyboard Window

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
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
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

    for (UIWindow *window in windows) {
        if (KBFindViewOfClass(window, keyboardClass) || KBFindViewOfClass(window, dockClass)) {
            return window;
        }

        NSString *className = NSStringFromClass(window.class);
        if ([className rangeOfString:@"Keyboard" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [className rangeOfString:@"TextEffects"].location != NSNotFound) {
            candidate = window;
        }
    }

    if (candidate) {
        return candidate;
    }

    // Fallback: ask UIKeyboardImpl for its keyboard view directly.
    Class implClass = NSClassFromString(@"UIKeyboardImpl");
    if (implClass) {
        id impl = nil;
        SEL sharedSelector = sel_registerName("sharedInstance");
        if ([implClass respondsToSelector:sharedSelector]) {
            impl = ((id (*)(id, SEL))objc_msgSend)(implClass, sharedSelector);
        }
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

    return nil;
}

#pragma mark - Actions

- (UIResponder *)currentResponder
{
    UIApplication *app = [UIApplication sharedApplication];
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
            UIView *found = [self firstTextResponderInView:window];
            if (found) {
                return found;
            }
        }
    }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *window in app.windows) {
        UIView *found = [self firstTextResponderInView:window];
        if (found) {
            return found;
        }
    }
#pragma clang diagnostic pop

    return nil;
}

- (UIView *)firstTextResponderInView:(UIView *)view
{
    if (view.isFirstResponder) {
        if ([view isKindOfClass:[UITextField class]] ||
            [view isKindOfClass:[UITextView class]] ||
            [view conformsToProtocol:@protocol(UIKeyInput)]) {
            return view;
        }
    }
    for (UIView *subview in view.subviews) {
        UIView *found = [self firstTextResponderInView:subview];
        if (found) {
            return found;
        }
    }
    return nil;
}

- (void)actionButtonTapped:(UIButton *)sender
{
    KBPreferences *prefs = [KBPreferences sharedInstance];
    if (prefs.hapticFeedback) {
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [generator prepare];
        [generator impactOccurred];
    }

    UIResponder *target = [self currentResponder];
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
                                                   to:responder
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

@end
