//
//  KBKeyboardToolbar.h
//  KeyboardTools
//

#import <UIKit/UIKit.h>

@interface KBKeyboardToolbar : UIView

+ (instancetype)sharedToolbar;
+ (void)startMonitoring;
- (void)reloadPreferences;

@end
