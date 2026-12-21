//
//  Tweak.x
//  KeyboardTools
//

#import <UIKit/UIKit.h>
#import "KBKeyboardToolbar.h"
#import "KBPreferences.h"

%ctor
{
    @autoreleasepool {
        [KBPreferences sharedInstance];
        [KBKeyboardToolbar startMonitoring];
    }
}
