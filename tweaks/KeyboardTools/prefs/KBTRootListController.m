//
//  KBTRootListController.m
//  KeyboardTools
//

#import "KBTRootListController.h"
#import <CoreFoundation/CoreFoundation.h>

@interface PSListController (KBPrivate)
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
@end

@implementation KBTRootListController

- (NSArray *)specifiers
{
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier
{
    [super setPreferenceValue:value specifier:specifier];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.ajun.keyboardtools/preferences.changed"),
                                         NULL,
                                         NULL,
                                         true);
}

@end
