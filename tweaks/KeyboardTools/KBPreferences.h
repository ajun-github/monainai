//
//  KBPreferences.h
//  KeyboardTools
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#define KBPreferencesDomain @"com.ajun.keyboardtools"
#define KBPreferencesChangedNotification @"com.ajun.keyboardtools/preferences.changed"

@interface KBPreferences : NSObject

+ (instancetype)sharedInstance;
- (void)reload;

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL showSelectAll;
@property (nonatomic, assign) BOOL showCopy;
@property (nonatomic, assign) BOOL showPaste;
@property (nonatomic, assign) BOOL showNewline;
@property (nonatomic, assign) BOOL hapticFeedback;
@property (nonatomic, assign) CGFloat toolbarHeight;
@property (nonatomic, assign) CGFloat fontSize;
@property (nonatomic, assign) CGFloat bottomOffset;
@property (nonatomic, assign) BOOL debugOverlay;

@end
