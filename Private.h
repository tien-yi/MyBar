// Apple's undocumented Touch Bar calls: the only way to show a bar while other apps are in front.
#import <AppKit/AppKit.h>
@interface NSTouchBarItem (MyBarPrivate)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
@end
@interface NSTouchBar (MyBarPrivate)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)bar placement:(long long)placement systemTrayItemIdentifier:(NSTouchBarItemIdentifier)identifier;
+ (void)minimizeSystemModalTouchBar:(NSTouchBar *)bar;
@end
