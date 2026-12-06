#import "LCOrbitAudioGuard.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import "LCOrbitHost.h"
#import "LCOrbitLog.h"
#import "LCOrbitStorage.h"

static NSString *const AGModule=@"LCFloatingMenu";

static BOOL AGBool(NSString *key,BOOL fallback) {
    id value=[[LCOrbitStorage preferences] objectForKey:[LCOrbitStorage key:key forModule:AGModule]];
    return value?[value boolValue]:fallback;
}

// The caller's image plus offset is enough to tell LC's own keep-alive apart
// from the plugin's one and from system frameworks; symbols are stripped anyway.
static NSString *AGCaller(void *address) {
    Dl_info info;
    if(address && dladdr(address,&info) && info.dli_fname && info.dli_fbase)
        return [NSString stringWithFormat:@"%@+0x%llx",
                [NSString stringWithUTF8String:info.dli_fname].lastPathComponent,
                (unsigned long long)((uintptr_t)address-(uintptr_t)info.dli_fbase)];
    return @"unknown";
}

// "CZFKeepAlive.dylib" ships with the modified LC and is injected into every
// Guest as a global tweak. Inside a Guest its AVAudioSession *is the Guest's own
// session*, so its foreground cleanup silences the Guest's music while the
// player UI still shows "playing". Any image whose name says keep-alive gets
// the same treatment, renames included.
static BOOL AGIsKeepAliveImage(void *address) {
    Dl_info info;
    if(!address || !dladdr(address,&info) || !info.dli_fname) return NO;
    NSString *name=[NSString stringWithUTF8String:info.dli_fname].lastPathComponent;
    return [name localizedCaseInsensitiveContainsString:@"keepalive"];
}

static void AGLog(NSString *event,NSDictionary *details) {
    @try {
        AVAudioSession *session=AVAudioSession.sharedInstance;
        NSMutableDictionary *state=[NSMutableDictionary dictionaryWithDictionary:details?:@{}];
        state[@"category"]=session.category?:@"";
        state[@"categoryOptions"]=@(session.categoryOptions);
        state[@"otherAudioPlaying"]=@(session.isOtherAudioPlaying);
        // UIKit state is main-thread only; session calls may arrive anywhere.
        state[@"appState"]=@(NSThread.isMainThread?(NSInteger)UIApplication.sharedApplication.applicationState:(NSInteger)-1);
        [LCOrbitLog appendEvent:event details:state kind:@"runtime"];
    } @catch(NSException *exception) { /* Diagnostics must never break audio. */ }
}

static void AGReplace(Class cls,NSString *name,IMP replacement,IMP *original) {
    SEL selector=NSSelectorFromString(name);
    Method method=cls?class_getInstanceMethod(cls,selector):nil;
    if(!method) return;
    // Idempotent: a retry must never store the hook itself as the original.
    if(*original) return;
    *original=method_getImplementation(method);
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
}

#pragma mark - LC host process

// -[AVAudioSession setActive:withOptions:error:]
// LC's silent keep-alive deactivates the host session on every return to the
// foreground. While a Guest is playing audio, that deactivation is skipped
// entirely (the session stays active, mixable and silent, which harms nothing);
// otherwise the NotifyOthersOnDeactivation bit is stripped so other sessions
// are not told to yield.
static BOOL (*OriginalSetActiveOptions)(id,SEL,BOOL,AVAudioSessionSetActiveOptions,NSError **);
static BOOL GuardSetActiveOptions(id session,SEL selector,BOOL active,AVAudioSessionSetActiveOptions options,NSError **error) {
    void *caller=__builtin_return_address(0);
    BOOL stripped=NO,skipped=NO;
    BOOL guardOn=[LCOrbitAudioGuard deactivationGuardEnabled];
    if(!active && guardOn && AVAudioSession.sharedInstance.isOtherAudioPlaying) {
        skipped=YES;
    } else if(!active && (options & AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation) && guardOn) {
        options&=~(AVAudioSessionSetActiveOptions)AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation;
        stripped=YES;
    }
    BOOL result=YES;
    if(!skipped) result=OriginalSetActiveOptions?OriginalSetActiveOptions(session,selector,active,options,error):NO;
    if(error && skipped) *error=nil;
    AGLog(@"audio-set-active",@{@"active":@(active),@"options":@(options),@"stripped":@(stripped),@"skipped":@(skipped),
        @"caller":AGCaller(caller),@"ok":@(result),
        @"error":(error && *error)?(*error).localizedDescription:@""});
    return result;
}

// -[AVAudioSession setCategory:withOptions:error:] — PiPManager's init flips the
// host session to a non-mixable playback category right when the video-call PiP
// starts, which interrupts the LiveProcess guest's active session and the guest
// pauses its player (the "开画中画就自动暂停" symptom). The host process itself
// never renders media — forcing its playback category mixable keeps the guest
// uninterrupted. Gated by the same 回前台不打断音乐 switch for an off-switch.
static BOOL (*OriginalSetCategoryOptions)(id,SEL,NSString *,AVAudioSessionCategoryOptions,NSError **);
static BOOL GuardSetCategoryOptions(id session,SEL selector,NSString *category,AVAudioSessionCategoryOptions options,NSError **error) {
    void *caller=__builtin_return_address(0);
    BOOL mixed=NO;
    if([category isEqualToString:AVAudioSessionCategoryPlayback] &&
       !(options & AVAudioSessionCategoryOptionMixWithOthers) &&
       [LCOrbitAudioGuard deactivationGuardEnabled]) {
        options|=(AVAudioSessionCategoryOptions)AVAudioSessionCategoryOptionMixWithOthers;
        mixed=YES;
    }
    BOOL result=OriginalSetCategoryOptions?OriginalSetCategoryOptions(session,selector,category,options,error):NO;
    AGLog(@"audio-set-category",@{@"requested":category?:@"",@"requestedOptions":@(options),
        @"mixed":@(mixed),@"caller":AGCaller(caller),@"ok":@(result)});
    return result;
}

// -[AVAudioSession setCategory:error:] — the legacy entry PiPManager actually
// calls (AVAudioSessionCategoryPlayback with no options). Route it through the
// options setter so the mix guard above applies to it uniformly.
static BOOL (*OriginalSetCategory)(id,SEL,NSString *,NSError **);
static BOOL GuardSetCategory(id session,SEL selector,NSString *category,NSError **error) {
    return ((BOOL(*)(id,SEL,NSString *,AVAudioSessionCategoryOptions,NSError **))objc_msgSend)
        (session,NSSelectorFromString(@"setCategory:withOptions:error:"),category,(AVAudioSessionCategoryOptions)0,error);
}

// -[AppSceneViewController czfSetSceneForeground:]
// The fork's "最小化省电" pushes minimized guest scenes to foreground=NO. With
// the scene guard on, a guest is left in the foreground while other audio is
// playing so the foreground/background churn cannot pause it.
static void (*OriginalSceneForeground)(id,SEL,BOOL);
static void GuardSceneForeground(id scene,SEL selector,BOOL foreground) {
    BOOL skip=!foreground && [LCOrbitAudioGuard sceneGuardEnabled] && AVAudioSession.sharedInstance.isOtherAudioPlaying;
    SEL bundleSelector=NSSelectorFromString(@"bundleId");
    NSString *bundle=[scene respondsToSelector:bundleSelector]?
        ((id(*)(id,SEL))objc_msgSend)(scene,bundleSelector):nil;
    AGLog(@"audio-scene-foreground",@{@"foreground":@(foreground),@"skipped":@(skip),
        @"bundle":bundle?:@"",@"caller":AGCaller(__builtin_return_address(0))});
    if(!skip && OriginalSceneForeground) OriginalSceneForeground(scene,selector,foreground);
}

// -[AppSceneViewController _performActionsForUIScene:...lifecycleActionType:]
// LC forwards host lifecycle to the guest here. Observed only; a non-zero
// action type right after the host returns would name the remaining culprit.
static void (*OriginalLifecycleAction)(id,SEL,id,id,id,id,id,uint32_t);
static void GuardLifecycleAction(id scene,SEL selector,id uiScene,id fbsScene,id diff,id fromSettings,id context,uint32_t actionType) {
    if(actionType) AGLog(@"audio-lifecycle-forward",@{@"actionType":@(actionType),@"caller":AGCaller(__builtin_return_address(0))});
    if(OriginalLifecycleAction) OriginalLifecycleAction(scene,selector,uiScene,fbsScene,diff,fromSettings,context,actionType);
}

static void AGNotification(NSNotification *note) {
    NSMutableDictionary *details=[NSMutableDictionary dictionaryWithObject:note.name?:@"" forKey:@"name"];
    id interruption=note.userInfo[AVAudioSessionInterruptionTypeKey];
    if(interruption) details[@"interruptionType"]=interruption;
    id options=note.userInfo[AVAudioSessionInterruptionOptionKey];
    if(options) details[@"interruptionOptions"]=options;
    id reason=note.userInfo[AVAudioSessionRouteChangeReasonKey];
    if(reason) details[@"routeReason"]=reason;
    // The silence-hint key constant is not exported by every SDK; the raw value
    // is the key string itself, so probe it directly.
    id hint=note.userInfo[@"AVAudioSessionSilenceSecondaryAudioHintType"];
    if(hint) details[@"silenceHintType"]=hint;
    AGLog(@"audio-lifecycle",details);
}

static BOOL AGLifecycleSignatureMatches(Class cls) {
    Method method=class_getInstanceMethod(cls,NSSelectorFromString(
        @"_performActionsForUIScene:withUpdatedFBSScene:settingsDiff:fromSettings:transitionContext:lifecycleActionType:"));
    if(!method) return NO;
    NSMethodSignature *signature=[NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if(!signature || signature.numberOfArguments!=8) return NO;
    const char *type=[signature getArgumentTypeAtIndex:7];
    return type && strchr("IiQqLl",type[0]);
}

#pragma mark - Guest process

// Both deactivation entry points are covered: AudioToolbox may route the
// two-argument variant through its own copy instead of messaging self, which
// would hide the keep-alive behind a framework return address.
static BOOL (*GuestOriginalSetActiveOptions)(id,SEL,BOOL,AVAudioSessionSetActiveOptions,NSError **);
static BOOL GuestSetActiveOptions(id session,SEL selector,BOOL active,AVAudioSessionSetActiveOptions options,NSError **error) {
    void *caller=__builtin_return_address(0);
    if(!active && AGIsKeepAliveImage(caller)) {
        if(error) *error=nil;
        AGLog(@"guest-audio-guard",@{@"api":@"setActive:withOptions:error:",@"caller":AGCaller(caller),
            @"options":@(options)});
        return YES;
    }
    return GuestOriginalSetActiveOptions?GuestOriginalSetActiveOptions(session,selector,active,options,error):NO;
}

static BOOL (*GuestOriginalSetActive)(id,SEL,BOOL,NSError **);
static BOOL GuestSetActive(id session,SEL selector,BOOL active,NSError **error) {
    void *caller=__builtin_return_address(0);
    if(!active && AGIsKeepAliveImage(caller)) {
        if(error) *error=nil;
        AGLog(@"guest-audio-guard",@{@"api":@"setActive:error:",@"caller":AGCaller(caller)});
        return YES;
    }
    return GuestOriginalSetActive?GuestOriginalSetActive(session,selector,active,error):NO;
}

@implementation LCOrbitAudioGuard
+ (BOOL)deactivationGuardEnabled { return AGBool(@"audioGuardEnabled",YES); }
+ (BOOL)sceneGuardEnabled { return AGBool(@"audioSceneGuardEnabled",NO); }
+ (void)install {
    // Not dispatch_once: a Guest whose AVFoundation classes are not realised
    // yet would burn the token without hooking anything, so a failed Guest
    // install stays retryable (the constructor and the core both retry).
    static BOOL done=NO;
    @synchronized(self) {
        if(done) return;
        if(![LCOrbitHost isHostUI]) { done=[self installGuestGuard]; return; }
        AGReplace(AVAudioSession.class,@"setActive:withOptions:error:",(IMP)GuardSetActiveOptions,(IMP *)&OriginalSetActiveOptions);
        AGReplace(AVAudioSession.class,@"setCategory:withOptions:error:",(IMP)GuardSetCategoryOptions,(IMP *)&OriginalSetCategoryOptions);
        AGReplace(AVAudioSession.class,@"setCategory:error:",(IMP)GuardSetCategory,(IMP *)&OriginalSetCategory);
        Class sceneClass=NSClassFromString(@"AppSceneViewController");
        AGReplace(sceneClass,@"czfSetSceneForeground:",(IMP)GuardSceneForeground,(IMP *)&OriginalSceneForeground);
        if(AGLifecycleSignatureMatches(sceneClass))
            AGReplace(sceneClass,@"_performActionsForUIScene:withUpdatedFBSScene:settingsDiff:fromSettings:transitionContext:lifecycleActionType:",
                      (IMP)GuardLifecycleAction,(IMP *)&OriginalLifecycleAction);
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        for(NSString *name in @[UIApplicationWillEnterForegroundNotification,UIApplicationDidBecomeActiveNotification,
                                UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification,
                                AVAudioSessionInterruptionNotification,AVAudioSessionRouteChangeNotification,
                                AVAudioSessionSilenceSecondaryAudioHintNotification,
                                AVAudioSessionMediaServicesWereResetNotification])
            [center addObserver:self selector:@selector(notification:) name:name object:nil];
        AGLog(@"audio-guard-installed",@{@"role":@"host",@"deactivationGuard":@([self deactivationGuardEnabled]),
            @"sceneGuard":@([self sceneGuardEnabled]),
            @"lifecycleForwardHook":@(!!OriginalLifecycleAction)});
        done=YES;
    }
}
// Inside a Guest the keep-alive tweak's deactivation is dropped so the Guest's
// own session stays alive. Always on: there is no configuration for a Guest to
// read, and a keep-alive image never has a legitimate reason to deactivate
// the Guest's session. Returns YES once the entry point the keep-alive uses
// is hooked; a later call may complete the plain variant.
+ (BOOL)installGuestGuard {
    AGReplace(AVAudioSession.class,@"setActive:withOptions:error:",(IMP)GuestSetActiveOptions,(IMP *)&GuestOriginalSetActiveOptions);
    AGReplace(AVAudioSession.class,@"setActive:error:",(IMP)GuestSetActive,(IMP *)&GuestOriginalSetActive);
    // Diagnostics for the PiP pause: the guest's own reaction (interruption,
    // silence hint, route change) is logged so a remaining pause trigger can be
    // identified from LCOrbitLog on a real device.
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    for(NSString *name in @[AVAudioSessionInterruptionNotification,
                            AVAudioSessionSilenceSecondaryAudioHintNotification,
                            AVAudioSessionRouteChangeNotification])
        [center addObserver:self selector:@selector(notification:) name:name object:nil];
    AGLog(@"audio-guard-installed",@{@"role":@"guest",@"keepAliveDeactivationBlocked":@(!!GuestOriginalSetActiveOptions),
        @"hookedWithOptions":@(!!GuestOriginalSetActiveOptions),@"hookedPlain":@(!!GuestOriginalSetActive)});
    return !!GuestOriginalSetActiveOptions;
}
+ (void)notification:(NSNotification *)note { AGNotification(note); }
@end
