#import "LCOrbitHost.h"
#import <objc/message.h>

@implementation LCOrbitHost
+ (id)callHostSelector:(NSString *)name {
    SEL sel=NSSelectorFromString(name);
    if(![NSUserDefaults respondsToSelector:sel]) return nil;
    return ((id(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,sel);
}
+ (NSUserDefaults *)hostDefaults {
    id defaults=[self callHostSelector:@"lcUserDefaults"];
    return [defaults isKindOfClass:NSUserDefaults.class]?defaults:NSUserDefaults.standardUserDefaults;
}
+ (NSString *)appGroupPath { return [self callHostSelector:@"lcAppGroupPath"]; }
+ (NSDictionary *)guestInfo { return [self callHostSelector:@"guestAppInfo"]; }
+ (NSString *)guestIdentifier {
    return [self callHostSelector:@"lcGuestAppId"] ?: NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
}
+ (UIWindowScene *)activeScene {
    if(@available(iOS 13.0,*)) {
        for(UIScene *scene in UIApplication.sharedApplication.connectedScenes)
            if([scene isKindOfClass:UIWindowScene.class] &&
               scene.activationState==UISceneActivationStateForegroundActive)
                return (UIWindowScene *)scene;
    }
    return nil;
}
+ (BOOL)isHostUI {
    // A Guest has guestAppInfo even when its bundle lives in the shared App
    // Group, so its absence is the only reliable "we are the LC host" signal.
    if([self guestInfo]) return NO;
    // A host that does not expose lcMainBundle still belongs to LC; only a bundle
    // that is known and different means we are running inside a guest app.
    NSBundle *hostBundle=[self callHostSelector:@"lcMainBundle"];
    if([hostBundle isKindOfClass:NSBundle.class] &&
       ![hostBundle.bundlePath isEqualToString:NSBundle.mainBundle.bundlePath]) return NO;
    // isLiveProcess is the SideStore/LiveProcess guest container; still a guest.
    // Some LC builds do not expose this class method at all; a missing method is
    // not evidence of a guest, otherwise the host itself is mistaken for one and
    // every host-only feature (multitask, settings controls) silently switches off.
    SEL process=NSSelectorFromString(@"isLiveProcess");
    if([NSUserDefaults respondsToSelector:process] &&
       ((BOOL(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,process)) return NO;
    // Legacy opt-in flag. Kept for diagnostics only: a host that already has
    // the dylib injected (SideStore global tweaks, manual install) must still
    // get the host-only settings, otherwise new users never see 开启多任务.
    (void)[[self hostDefaults] boolForKey:@"LCLoadTweaksToSelf"];
    return YES;
}
@end
