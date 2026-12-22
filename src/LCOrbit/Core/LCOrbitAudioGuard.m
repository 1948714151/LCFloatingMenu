#import "LCOrbitAudioGuard.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import "LCOrbitHost.h"
#import "LCOrbitLog.h"
#import "LCOrbitStorage.h"

static NSString *const AGModule=@"LCFloatingMenu";

static BOOL AGBool(NSString *key,BOOL fallback) {
    id value=[[LCOrbitStorage preferences] objectForKey:[LCOrbitStorage key:key forModule:AGModule]];
    return value?[value boolValue]:fallback;
}

// The caller's image plus offset goes into the runtime log so an unexpected
// audio transition can be traced back to its source; symbols are stripped anyway.
// A handful of call sites log repeatedly; resolving one return address to its
// image+offset once keeps dladdr out of the per-event path. The same address
// always maps to the same label, so recorded contents are unchanged.
static NSString *AGCaller(void *address) {
    if(!address) return @"unknown";
    static NSCache *cache;static dispatch_once_t once;
    dispatch_once(&once, ^{ cache=[NSCache new]; });
    NSNumber *key=@((uintptr_t)address);
    NSString *cached=[cache objectForKey:key];
    if(cached) return cached;
    Dl_info info;
    NSString *result=@"unknown";
    if(dladdr(address,&info) && info.dli_fname && info.dli_fbase)
        result=[NSString stringWithFormat:@"%@+0x%llx",
                [NSString stringWithUTF8String:info.dli_fname].lastPathComponent,
                (unsigned long long)((uintptr_t)address-(uintptr_t)info.dli_fbase)];
    [cache setObject:result forKey:key];
    return result;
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
// The plugin's own background keep-alive (LCOrbitKeepAlive) deactivates the host
// session on every return to the foreground. While other audio is playing, that
// deactivation is skipped entirely (the session stays active, mixable and silent,
// which harms nothing); otherwise the NotifyOthersOnDeactivation bit is stripped
// so other sessions are not told to yield.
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

// -[AVAudioSession setCategory:withOptions:error:] — observed only. A non-mixable
// category applied while the host session is active would interrupt the guest.
static BOOL (*OriginalSetCategoryOptions)(id,SEL,NSString *,AVAudioSessionCategoryOptions,NSError **);
static BOOL GuardSetCategoryOptions(id session,SEL selector,NSString *category,AVAudioSessionCategoryOptions options,NSError **error) {
    BOOL result=OriginalSetCategoryOptions?OriginalSetCategoryOptions(session,selector,category,options,error):NO;
    AGLog(@"audio-set-category",@{@"requested":category?:@"",@"requestedOptions":@(options),
        @"caller":AGCaller(__builtin_return_address(0)),@"ok":@(result)});
    return result;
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

@implementation LCOrbitAudioGuard
+ (BOOL)deactivationGuardEnabled { return AGBool(@"audioGuardEnabled",YES); }
+ (void)install {
    // v1.3.18.31: the guest keep-alive interception and the 最小化省电
    // (czfSetSceneForeground:) guard are gone — both only ever mattered for the
    // modified LC's CZFKeepAlive tweaks, which official LC does not ship. A
    // Guest installs nothing at all.
    static BOOL done=NO;
    @synchronized(self) {
        if(done) return;
        if(![LCOrbitHost isHostUI]) { done=YES; return; }
        AGReplace(AVAudioSession.class,@"setActive:withOptions:error:",(IMP)GuardSetActiveOptions,(IMP *)&OriginalSetActiveOptions);
        AGReplace(AVAudioSession.class,@"setCategory:withOptions:error:",(IMP)GuardSetCategoryOptions,(IMP *)&OriginalSetCategoryOptions);
        Class sceneClass=NSClassFromString(@"AppSceneViewController");
        if(AGLifecycleSignatureMatches(sceneClass))
            AGReplace(sceneClass,@"_performActionsForUIScene:withUpdatedFBSScene:settingsDiff:fromSettings:transitionContext:lifecycleActionType:",
                      (IMP)GuardLifecycleAction,(IMP *)&OriginalLifecycleAction);
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        for(NSString *name in @[UIApplicationWillEnterForegroundNotification,UIApplicationDidBecomeActiveNotification,
                                UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification,
                                AVAudioSessionInterruptionNotification,AVAudioSessionRouteChangeNotification,
                                AVAudioSessionMediaServicesWereResetNotification])
            [center addObserver:self selector:@selector(notification:) name:name object:nil];
        AGLog(@"audio-guard-installed",@{@"role":@"host",@"deactivationGuard":@([self deactivationGuardEnabled]),
            @"lifecycleForwardHook":@(!!OriginalLifecycleAction)});
        done=YES;
    }
}
+ (void)notification:(NSNotification *)note { AGNotification(note); }
@end
