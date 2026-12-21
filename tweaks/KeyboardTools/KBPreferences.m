//
//  KBPreferences.m
//  KeyboardTools
//

#import "KBPreferences.h"
#import <CoreFoundation/CoreFoundation.h>

static void KBPreferencesDarwinCallback(CFNotificationCenterRef center,
                                        void *observer,
                                        CFStringRef name,
                                        const void *object,
                                        CFDictionaryRef userInfo)
{
    KBPreferences *prefs = (__bridge KBPreferences *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [prefs reload];
        [[NSNotificationCenter defaultCenter] postNotificationName:KBPreferencesChangedNotification
                                                            object:nil];
    });
}

@implementation KBPreferences

+ (instancetype)sharedInstance
{
    static KBPreferences *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[KBPreferences alloc] init];
    });
    return instance;
}

- (instancetype)init
{
    if ((self = [super init])) {
        [self applyDefaults];
        [self reload];

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        KBPreferencesDarwinCallback,
                                        CFSTR("com.ajun.keyboardtools/preferences.changed"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)applyDefaults
{
    self.enabled = YES;
    self.showSelectAll = YES;
    self.showCopy = YES;
    self.showPaste = YES;
    self.showNewline = YES;
    self.hapticFeedback = YES;
    self.toolbarHeight = 32.0;
    self.fontSize = 15.0;
    self.bottomOffset = 28.0;
    self.debugOverlay = NO;
}

- (id)objectForKey:(NSString *)key
{
    CFStringRef cfKey = (__bridge CFStringRef)key;
    CFStringRef cfDomain = (__bridge CFStringRef)KBPreferencesDomain;

    CFPropertyListRef value = CFPreferencesCopyValue(cfKey,
                                                     cfDomain,
                                                     kCFPreferencesCurrentUser,
                                                     kCFPreferencesAnyHost);
    if (value == NULL) {
        value = CFPreferencesCopyValue(cfKey,
                                       cfDomain,
                                       kCFPreferencesAnyUser,
                                       kCFPreferencesAnyHost);
    }
    if (value != NULL) {
        return CFBridgingRelease(value);
    }

    // Last-resort fallback in case cfprefsd cannot resolve the domain in a
    // heavily sandboxed host process.
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
        @"/var/mobile/Library/Preferences/com.ajun.keyboardtools.plist"];
    return plist[key];
}

- (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue
{
    id value = [self objectForKey:key];
    return value ? [value boolValue] : defaultValue;
}

- (NSInteger)integerForKey:(NSString *)key defaultValue:(NSInteger)defaultValue
{
    id value = [self objectForKey:key];
    return value ? [value integerValue] : defaultValue;
}

- (void)reload
{
    self.enabled = [self boolForKey:@"enabled" defaultValue:YES];
    self.showSelectAll = [self boolForKey:@"showSelectAll" defaultValue:YES];
    self.showCopy = [self boolForKey:@"showCopy" defaultValue:YES];
    self.showPaste = [self boolForKey:@"showPaste" defaultValue:YES];
    self.showNewline = [self boolForKey:@"showNewline" defaultValue:YES];
    self.hapticFeedback = [self boolForKey:@"hapticFeedback" defaultValue:YES];

    NSInteger height = [self integerForKey:@"toolbarHeight" defaultValue:32];
    if (height < 24 || height > 48) {
        height = 32;
    }
    self.toolbarHeight = (CGFloat)height;

    NSInteger font = [self integerForKey:@"fontSize" defaultValue:15];
    if (font < 12 || font > 20) {
        font = 15;
    }
    self.fontSize = (CGFloat)font;

    NSInteger offset = [self integerForKey:@"bottomOffset" defaultValue:28];
    if (offset < 16 || offset > 48) {
        offset = 28;
    }
    self.bottomOffset = (CGFloat)offset;

    self.debugOverlay = [self boolForKey:@"debugOverlay" defaultValue:NO];
}

@end
