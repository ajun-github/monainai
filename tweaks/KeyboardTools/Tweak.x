//
//  Tweak.x
//  KeyboardTools
//

#import <UIKit/UIKit.h>
#import "KBKeyboardToolbar.h"
#import "KBPreferences.h"

static BOOL KBIsSpringBoardProcess(void)
{
    NSString *bundleIdentifier = [NSBundle mainBundle].bundleIdentifier;
    if ([bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        return YES;
    }
    NSString *processName = [NSProcessInfo processInfo].processName;
    if ([processName isEqualToString:@"SpringBoard"]) {
        return YES;
    }
    return NO;
}

%ctor
{
    @autoreleasepool {
        // The filter matches every process containing UIApplication, which
        // includes SpringBoard. Never initialize any UI or observers there:
        // crashing SpringBoard at launch sends the device into safe mode.
        if (KBIsSpringBoardProcess()) {
            return;
        }
        [KBPreferences sharedInstance];
        [KBKeyboardToolbar startMonitoring];
    }
}
