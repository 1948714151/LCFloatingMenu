#import "LCOrbitMultitask.h"
#import "LCOrbitHost.h"
#import "LCOrbitLog.h"
#import "LCOrbitStorage.h"
#import "LCOrbitTaskSwitcher.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>
#import <math.h>

BOOL OrbitMethodMatches(Class cls, NSString *name, const char *result, NSArray<NSString *> *arguments) {
    Method method=cls?class_getInstanceMethod(cls,NSSelectorFromString(name)):NULL;
    if(!method || method_getNumberOfArguments(method)!=arguments.count+2) return NO;
    char *type=method_copyReturnType(method);
    BOOL matches=type && strcmp(type,result)==0;
    free(type);
    if(!matches) return NO;
    for(NSUInteger index=0;index<arguments.count;index++) {
        type=method_copyArgumentType(method,(unsigned int)index+2);
        matches=type && strcmp(type,arguments[index].UTF8String)==0;
        free(type);
        if(!matches) return NO;
    }
    return YES;
}
// End of Foundation-only ABI guard.

// These declarations describe existing selectors only. No LC classes or Swift
// symbols are linked into the tweak; all entry points are checked at runtime.
@interface NSObject (OrbitWindowSelectors)
- (UIViewController *)appSceneVC;
- (id)delegate;
- (id)presenter;
- (id)scene;
- (NSString *)bundleId;
- (NSString *)dataUUID;
- (UINavigationBar *)navigationBar;
- (UIView *)resizeHandle;
- (UIView *)contentView;
- (NSArray<NSLayoutConstraint *> *)activatedVerticalConstraints;
- (void)setActivatedVerticalConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
- (BOOL)isMaximized;
- (void)setIsMaximized:(BOOL)maximized;
- (CGFloat)scaleRatio;
- (void)setScaleRatio:(CGFloat)scale;
- (void)updateOriginalFrame;
- (void)appSceneVCWillActivateScene:(id)scene;
- (BOOL)isAppRunning;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (void (^)(NSNumber *,NSError *))pidAvailableHandler;
- (UIInterfaceOrientation)interfaceOrientation;
- (NSInteger)deviceOrientation;
- (NSInteger)userInterfaceStyle;
- (void)setInterfaceOrientation:(UIInterfaceOrientation)orientation;
- (void)setDeviceOrientation:(NSInteger)orientation;
- (void)setUserInterfaceStyle:(NSInteger)style;
- (void)setForeground:(BOOL)foreground;
- (void)setFrame:(CGRect)frame;
- (void)setPeripheryInsets:(UIEdgeInsets)insets;
- (void)setSafeAreaInsetsPortrait:(UIEdgeInsets)insets;
- (void)setSafeAreaEdgeInsets:(UIEdgeInsets)insets;
- (CGRect)frame;
- (UIEdgeInsets)peripheryInsets;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (UIEdgeInsets)safeAreaEdgeInsets;
- (BOOL)statusBarDisabled;
- (void)setStatusBarDisabled:(BOOL)disabled;
- (double)statusBarHeight;
- (void)setStatusBarHeight:(double)height;
- (void)setStatusBarAvoidanceFrame:(CGRect)frame;
- (CGRect)statusBarAvoidanceFrame;
@end

static char SnapshotKey, ConstraintsKey, HostingPlacementKey, GeometryLogKey, ViewportReadyKey;
static char UIKitSyncSignatureKey, UIKitSyncPendingKey;
static Class WindowClass, DockClass;
static IMP OriginalInit, OriginalSetup, OriginalVertical, OriginalFrame;
static IMP OriginalSafeArea, OriginalSettings, OriginalExit, OriginalInitialized;
static IMP OriginalLayout, OriginalShowDock, OriginalShowHidden, OriginalToggleDock;
static IMP OriginalBringToFront;
static IMP OriginalMinimize;
static IMP OriginalPiPStopped;
static IMP OriginalPiPStarting;
// Per-class original IMPs of startPictureInPicture and the three AVPictureInPictureController
// inits, keyed by "ClassName/selector": AVKit ships private subclasses that override the
// public methods, and bypassing must call back the implementation each hooked class
// actually replaced.
static NSMutableDictionary<NSString *,NSValue *> *OrbitPipOriginalImps;
static char OrbitPipRestoreKey;
static UIViewController *SceneController(UIViewController *window);
static Class HostClass(NSString *name);

// Standard PiP (playerLayer / sampleBufferDisplayLayer content source) cannot
// render inside LC's multitask windows: the guest surface lives in LC's custom
// window hierarchy, so AVKit's layer hand-off to the system PiP window draws
// nothing — controls and audio keep working while the picture stays black (it
// renders fine for plain single-container launches, whose windows are standard).
// LC's own video-call PiP mirrors the live guest surface and does render, so a
// guest-initiated standard start is redirected there while a multitask guest is
// active. Single-container launches find no active multitask window and keep the
// original path.
extern BOOL BoolPref(NSString *key,BOOL def);

static BOOL OrbitStandardPiPSource(id controller) {
    // LC's own video-call controller is never hijacked (loop guard), even if the
    // source sniffing below ever mis-classifies it.
    id manager=HostClass(@"PiPManager");
    id own=manager?((id(*)(id,SEL))objc_msgSend)(manager,NSSelectorFromString(@"shared")):nil;
    id ownController=(own && [own respondsToSelector:NSSelectorFromString(@"pipController")])?
        ((id(*)(id,SEL))objc_msgSend)(own,NSSelectorFromString(@"pipController")):nil;
    if(ownController && controller==ownController) return NO;
    SEL sourceSel=NSSelectorFromString(@"contentSource");
    if(![controller respondsToSelector:sourceSel]) return NO;
    id source=((id(*)(id,SEL))objc_msgSend)(controller,sourceSel);
    if(!source) return NO;
    SEL viewSel=NSSelectorFromString(@"sourceView");
    if([source respondsToSelector:viewSel])
        return ((id(*)(id,SEL))objc_msgSend)(source,viewSel)==nil;
    return NO;
}

// The source view only drives the expand/collapse transition, so the guest's
// surface (or any on-screen root) suffices.
static UIView *OrbitGuestSourceView(void) {
    id window=[LCOrbitMultitask activeWindow];
    UIViewController *scene=window?SceneController(window):nil;
    SEL contentSel=NSSelectorFromString(@"contentView");
    if(scene && [scene respondsToSelector:contentSel]) {
        UIView *content=((id(*)(id,SEL))objc_msgSend)(scene,contentSel);
        if(content) return content;
    }
    for(UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if([scene isKindOfClass:UIWindowScene.class] && scene.activationState==UISceneActivationStateForegroundActive)
            for(UIWindow *window in ((UIWindowScene *)scene).windows)
                if(window.rootViewController.view) return window.rootViewController.view;
    return nil;
}

// Build a video-call controller whose mirror container hosts the guest's video
// layer itself, so the system PiP window renders the real picture. The layer is
// detached from the player page and returned there on PiP stop via notification.
// Every object is created before the layer is detached, so a failure anywhere
// leaves the player page untouched.
static id OrbitVideoCallReplacement(Class controllerClass,CALayer *videoLayer) {
    @try {
        if(!videoLayer || !controllerClass) return nil;
        CGSize size=videoLayer.bounds.size;
        if(size.width<8 || size.height<8)
            size=CGSizeMake(390,220);
        UIView *sourceView=OrbitGuestSourceView();
        Class callVCClass=NSClassFromString(@"AVPictureInPictureVideoCallViewController");
        Class sourceClass=NSClassFromString(@"AVPictureInPictureControllerContentSource");
        SEL sourceInit=NSSelectorFromString(@"initWithActiveVideoCallSourceView:contentViewController:");
        SEL ctrlInit=NSSelectorFromString(@"initWithContentSource:");
        if(!callVCClass || !sourceClass || !sourceView ||
           ![sourceClass instancesRespondToSelector:sourceInit] ||
           ![controllerClass instancesRespondToSelector:ctrlInit]) {
            [LCOrbitLog appendEvent:@"pip-hijack" details:@{@"result":@"api-unavailable"} kind:@"runtime"];
            return nil;
        }
        id callVC=((id(*)(id,SEL))objc_msgSend)(callVCClass,@selector(alloc));
        callVC=((id(*)(id,SEL))objc_msgSend)(callVC,@selector(init));
        if(!callVC) return nil;
        if([callVC respondsToSelector:NSSelectorFromString(@"setPreferredContentSize:")])
            ((void(*)(id,SEL,CGSize))objc_msgSend)(callVC,NSSelectorFromString(@"setPreferredContentSize:"),size);
        id source=((id(*)(id,SEL))objc_msgSend)(sourceClass,@selector(alloc));
        source=((id(*)(id,SEL,id,id))objc_msgSend)(source,sourceInit,sourceView,callVC);
        if(!source) return nil;
        id controller=((id(*)(id,SEL))objc_msgSend)(controllerClass,@selector(alloc));
        controller=((id(*)(id,SEL,id))objc_msgSend)(controller,ctrlInit,source);
        if(!controller) return nil;
        // All objects ready: only now detach the layer into the mirror container.
        CALayer *oldSuper=videoLayer.superlayer;
        NSUInteger oldIndex=oldSuper?[oldSuper.sublayers indexOfObjectIdenticalTo:videoLayer]:NSNotFound;
        [videoLayer removeFromSuperlayer];
        UIView *container=[UIView new];
        container.userInteractionEnabled=NO;
        container.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        container.layer.bounds=(CGRect){CGPointZero,size};
        container.frame=(CGRect){CGPointZero,size};
        videoLayer.frame=(CGRect){CGPointZero,size};
        [container.layer addSublayer:videoLayer];
        [((UIViewController *)callVC).view addSubview:container];
        objc_setAssociatedObject(controller,&OrbitPipRestoreKey,
            @{@"layer":videoLayer,@"superlayer":oldSuper?:[NSNull null],
              @"index":@(oldIndex),@"frame":[NSValue valueWithCGRect:videoLayer.frame]},
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return controller;
    } @catch(NSException *e) {
        [LCOrbitLog appendEvent:@"pip-hijack"
            details:@{@"result":@"replacement-failed",@"error":e.description} kind:@"runtime"];
        return nil;
    }
}

static IMP OrbitOriginalImp(id object,NSString *selector) {
    IMP original=NULL;
    for(Class cls=object_getClass(object); cls && !original; cls=class_getSuperclass(cls)) {
        NSString *key=[[NSStringFromClass(cls) stringByAppendingString:@"/"] stringByAppendingString:selector];
        original=[OrbitPipOriginalImps[key] pointerValue];
    }
    return original;
}

static void OrbitSetOriginalImp(Class cls,NSString *selector,IMP original) {
    if(!OrbitPipOriginalImps) OrbitPipOriginalImps=[NSMutableDictionary new];
    NSString *key=[[NSStringFromClass(cls) stringByAppendingString:@"/"] stringByAppendingString:selector];
    OrbitPipOriginalImps[key]=[NSValue valueWithPointer:original];
}

// Shared tail for the three init hooks: swap a standard-source controller for a
// video-call one mirroring the video layer. Any failure returns the original.
// Video-call sources never reach here: OrbitPipInitWithContentSource passes them
// through, so LC's own PiPManager controllers are untouched.
static id OrbitPipInitReplacement(id controller,CALayer *videoLayer) {
    if(!controller) return controller;
    if(!BoolPref(@"pipHijackFix",YES) || ![LCOrbitMultitask isEnabled]) return controller;
    id replacement=OrbitVideoCallReplacement(object_getClass(controller),videoLayer);
    if(replacement) {
        [LCOrbitLog appendEvent:@"pip-hijack"
            details:@{@"result":@"init-redirected",
                      @"class":NSStringFromClass(object_getClass(controller))} kind:@"runtime"];
        return replacement;
    }
    return controller;
}

static id OrbitPipInitWithContentSource(id self,SEL _cmd,id source) {
    IMP original=OrbitOriginalImp(self,@"initWithContentSource:");
    id controller=original?((id(*)(id,SEL,id))original)(self,_cmd,source):self;
    if(!controller || !source) return controller;
    // valueForKey throws on unknown keys, and the layer getters are C functions
    // on newer iOS builds: probe defensively instead of assuming properties.
    CALayer *videoLayer=nil;
    @try {
        for(NSString *key in @[@"playerLayer",@"sampleBufferDisplayLayer"])
            videoLayer=videoLayer?:[source valueForKey:key];
    } @catch(NSException *e) {
        videoLayer=nil;
    }
    SEL viewSel=NSSelectorFromString(@"sourceView");
    BOOL videoCall=videoLayer==nil &&
        ([source respondsToSelector:viewSel] &&
         ((id(*)(id,SEL))objc_msgSend)(source,viewSel)!=nil);
    if(videoCall || !videoLayer) return controller; // LC's own or already video-call
    return OrbitPipInitReplacement(controller,videoLayer);
}

static id OrbitPipInitWithPlayerLayer(id self,SEL _cmd,id layer) {
    IMP original=OrbitOriginalImp(self,@"initWithPlayerLayer:");
    id controller=original?((id(*)(id,SEL,id))original)(self,_cmd,layer):self;
    if(!controller || !layer) return controller;
    return OrbitPipInitReplacement(controller,layer);
}

static id OrbitPipInitWithSampleBufferLayer(id self,SEL _cmd,id layer,id delegate) {
    IMP original=OrbitOriginalImp(self,@"initWithSampleBufferDisplayLayer:playbackDelegate:");
    id controller=original?((id(*)(id,SEL,id,id))original)(self,_cmd,layer,delegate):self;
    if(!controller || !layer) return controller;
    return OrbitPipInitReplacement(controller,layer);
}

// PiP stop hands the mirror container away, so the video layer must go back to
// the player page or the in-app picture disappears after closing the window.
// ---- v1.3.19 fallback: guests that never touch the public PiP API (AVKit's
// ---- private Swift pipeline) defeat every creation/start hook, yet their
// ---- system PiP window still appears — a real UIWindow inside this process,
// ---- just rendering nothing. Mount the guest surface into that window instead:
// ---- the user gets a live picture and keeps the system PiP chrome (close,
// ---- expand). The surface returns to the player page when PiP stops.
static char OrbitPipMirrorKey;
static UIView *OrbitPipMountedSurface;
static NSMutableDictionary<NSString *,id> *OrbitPipMirrorState;
// Set while the background-auto PiP request is in flight so the hooked
// startPictureInPicture can still cancel it if the user re-enters LC first.
static BOOL OrbitAutoPipInFlight;

static BOOL OrbitWindowIsLC(id window) {
    if(!window) return YES;
    if([window isKindOfClass:NSClassFromString(@"LCOrbitOverlayWindow")]) return YES;
    for(id task in [LCOrbitMultitask windows])
        if(task==window) return YES;
    return NO;
}

// A PiP window is a non-LC window whose class carries a PiP marker. When the
// marker is missing on an OS build the visitor list in the log names the real
// class so the matcher can be extended.
static UIViewController *OrbitPipWindowRoot(void) {
    UIViewController *best=NULL;
    NSMutableArray *seen=[NSMutableArray array];
    for(UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if([scene isKindOfClass:UIWindowScene.class])
            for(UIWindow *window in ((UIWindowScene *)scene).windows) {
                if(OrbitWindowIsLC(window)) continue;
                NSString *name=NSStringFromClass(window.class);
                [seen addObject:name];
                if([name rangeOfString:@"PIP" options:NSCaseInsensitiveSearch].location!=NSNotFound ||
                   [name rangeOfString:@"PictureInPicture" options:NSCaseInsensitiveSearch].location!=NSNotFound)
                    return window.rootViewController;
                if(window.hidden==NO && !best) best=window.rootViewController;
            }
    [LCOrbitLog appendEvent:@"pip-windows" details:@{@"candidates":seen} kind:@"runtime"];
    return NULL;
}

static id OrbitPipOwnController(void) {
    id manager=HostClass(@"PiPManager");
    id own=manager?((id(*)(id,SEL))objc_msgSend)(manager,NSSelectorFromString(@"shared")):nil;
    SEL pipSel=NSSelectorFromString(@"pipController");
    return (own && [own respondsToSelector:pipSel])?((id(*)(id,SEL))objc_msgSend)(own,pipSel):nil;
}

static void OrbitPipMountSurface(id controller) {
    if(OrbitPipMountedSurface) return; // already mirroring
    if(controller && controller==OrbitPipOwnController()) return;
    if(controller && objc_getAssociatedObject(controller,&OrbitPipRestoreKey)) return; // layer-mirror path owns it
    UIViewController *pipRoot=OrbitPipWindowRoot();
    if(!pipRoot.view.window) {
        [LCOrbitLog appendEvent:@"pip-hijack" details:@{@"result":@"no-pip-window"} kind:@"runtime"];
        return;
    }
    id window=[LCOrbitMultitask activeWindow];
    UIViewController *scene=window?SceneController(window):nil;
    SEL contentSel=NSSelectorFromString(@"contentView");
    UIView *content=(scene && [scene respondsToSelector:contentSel])?((id(*)(id,SEL))objc_msgSend)(scene,contentSel):nil;
    if(!content || !content.superview) {
        [LCOrbitLog appendEvent:@"pip-hijack" details:@{@"result":@"no-guest-surface"} kind:@"runtime"];
        return;
    }
    @try {
        UIView *oldSuper=content.superview;
        NSUInteger oldIndex=[oldSuper.subviews indexOfObjectIdenticalTo:content];
        CGRect oldFrame=content.frame;
        UIView *pipView=pipRoot.view;
        OrbitPipMountedSurface=content;
        [content removeFromSuperview];
        content.frame=pipView.bounds;
        content.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        [pipView addSubview:content];
        OrbitPipMirrorState=(@{@"super":oldSuper?:[NSNull null],
            @"index":@(oldIndex),@"frame":[NSValue valueWithCGRect:oldFrame],
            @"pip":pipView}).mutableCopy;
        [LCOrbitLog appendEvent:@"pip-hijack"
            details:@{@"result":@"surface-mounted",
                      @"pipWindow":NSStringFromClass(pipRoot.view.window.class)} kind:@"runtime"];
    } @catch(NSException *e) {
        OrbitPipMountedSurface=nil;
        [LCOrbitLog appendEvent:@"pip-hijack"
            details:@{@"result":@"mount-failed",@"error":e.description} kind:@"runtime"];
    }
}

static void OrbitPipUnmountSurface(id controller) {
    if(controller && controller==OrbitPipOwnController()) return;
    UIView *content=OrbitPipMountedSurface;
    if(!content) return;
    OrbitPipMountedSurface=nil;
    NSDictionary *info=OrbitPipMirrorState;
    OrbitPipMirrorState=nil;
    @try {
        UIView *oldSuper=info[@"super"];
        if([oldSuper isKindOfClass:NSNull.class]) oldSuper=nil;
        [content removeFromSuperview];
        if(oldSuper) {
            NSUInteger index=[(NSNumber *)info[@"index"] unsignedIntegerValue];
            if(index>((NSArray *)oldSuper.subviews).count) index=((NSArray *)oldSuper.subviews).count;
            content.frame=[(NSValue *)info[@"frame"] CGRectValue];
            [oldSuper insertSubview:content atIndex:index];
        }
        [LCOrbitLog appendEvent:@"pip-hijack" details:@{@"result":@"surface-restored"} kind:@"runtime"];
    } @catch(NSException *e) {
        [LCOrbitLog appendEvent:@"pip-hijack"
            details:@{@"result":@"restore-failed",@"error":e.description} kind:@"runtime"];
    }
}

static void OrbitPipRegisterStopObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        // Layer-mirror path (guests that use the public init): put the video
        // layer back into the player page once PiP stops.
        [center addObserverForName:@"AVPictureInPictureControllerDidStopPictureInPictureNotification"
            object:nil queue:nil usingBlock:^(NSNotification *note) {
                NSDictionary *info=objc_getAssociatedObject(note.object,&OrbitPipRestoreKey);
                if(!info) return;
                CALayer *layer=info[@"layer"];
                CALayer *superlayer=info[@"superlayer"];
                if([superlayer isKindOfClass:NSNull.class]) superlayer=nil;
                if(layer && superlayer) {
                    NSUInteger index=[(NSNumber *)info[@"index"] unsignedIntegerValue];
                    if(index==NSNotFound || index>((NSArray *)superlayer.sublayers).count) index=((NSArray *)superlayer.sublayers).count;
                    [layer removeFromSuperlayer];
                    layer.frame=[(NSValue *)info[@"frame"] CGRectValue];
                    [superlayer insertSublayer:layer atIndex:index];
                }
                [LCOrbitLog appendEvent:@"pip-hijack"
                    details:@{@"result":@"layer-restored"} kind:@"runtime"];
            }];
        // Window-mount path (private-pipeline guests): live guest surface inside
        // the system PiP window while it is up, back to the player page on stop.
        [center addObserverForName:@"AVPictureInPictureControllerDidStartPictureInPictureNotification"
            object:nil queue:nil usingBlock:^(NSNotification *note) {
                if(BoolPref(@"pipHijackFix",YES)) OrbitPipMountSurface(note.object);
            }];
        [center addObserverForName:@"AVPictureInPictureControllerWillStopPictureInPictureNotification"
            object:nil queue:nil usingBlock:^(NSNotification *note) {
                OrbitPipUnmountSurface(note.object);
            }];
        // Window-visibility fallback: if this build publishes no AVKit
        // notification on the private pipeline, a PiP-marked window becoming
        // visible is still enough to mount the surface. Every new non-LC window
        // class is logged once, so the log names the real PiP window class even
        // when the marker does not match.
        static NSMutableSet *seenWindowClasses;
        if(!seenWindowClasses) seenWindowClasses=[NSMutableSet new];
        [center addObserverForName:UIWindowDidBecomeVisibleNotification
            object:nil queue:nil usingBlock:^(NSNotification *note) {
                UIWindow *window=note.object;
                if(!window) return;
                NSString *name=NSStringFromClass(window.class);
                if(!OrbitWindowIsLC(window) && ![seenWindowClasses containsObject:name]) {
                    [seenWindowClasses addObject:name];
                    [LCOrbitLog appendEvent:@"pip-windows"
                        details:@{@"window":name,
                                  @"hidden":@(window.hidden)} kind:@"runtime"];
                }
                if(!BoolPref(@"pipHijackFix",YES)) return;
                if(OrbitWindowIsLC(window) ||
                   ([name rangeOfString:@"PIP" options:NSCaseInsensitiveSearch].location==NSNotFound &&
                    [name rangeOfString:@"PictureInPicture" options:NSCaseInsensitiveSearch].location==NSNotFound)) return;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    OrbitPipMountSurface(nil);
                });
            }];
    });
}

// ---- Auto PiP on leaving the foreground (YouTube-style) ----
// When LC itself leaves the active state while the multitask guest is audible,
// the active window is handed to PiPManager's video-call mirror so the small
// window survives above the home screen; coming back to LC stops it and the
// window is restored. The mixable-host-session guard in LCOrbitAudioGuard is
// what keeps the mirror from pausing at start; without it the guest gets an
// audio interruption the moment PiPManager configures its session.
static BOOL OrbitPipOwnActive(void) {
    id own=OrbitPipOwnController();
    SEL active=NSSelectorFromString(@"isPiP");
    return own && [own respondsToSelector:active] &&
        ((BOOL(*)(id,SEL))objc_msgSend)(own,active);
}

static void OrbitPipAutoStop(void) {
    if(!OrbitPipOwnActive()) return;
    id manager=HostClass(@"PiPManager");
    id pip=manager?((id(*)(id,SEL))objc_msgSend)(manager,NSSelectorFromString(@"shared")):nil;
    SEL stop=NSSelectorFromString(@"stopPiP");
    if(pip && [pip respondsToSelector:stop]) {
        [LCOrbitLog appendEvent:@"pip-auto" details:@{@"result":@"stop-on-foreground"} kind:@"runtime"];
        ((void(*)(id,SEL))objc_msgSend)(pip,stop);
    }
}

static void OrbitPipAutoStart(void) {
    if(OrbitPipOwnActive() || OrbitPipMountedSurface) return;
    // Only when the guest is audible: isOtherAudioPlaying sees the LiveProcess
    // session from the host, so a silent window never shrinks into a PiP overlay.
    if(!AVAudioSession.sharedInstance.isOtherAudioPlaying) {
        [LCOrbitLog appendEvent:@"pip-auto" details:@{@"result":@"skip-silent-guest"} kind:@"runtime"];
        return;
    }
    id window=[LCOrbitMultitask activeWindow];
    UIViewController *scene=window?SceneController(window):nil;
    SEL running=NSSelectorFromString(@"isAppRunning");
    if(!scene || ![scene respondsToSelector:running] ||
       !((BOOL(*)(id,SEL))objc_msgSend)(scene,running)) {
        [LCOrbitLog appendEvent:@"pip-auto" details:@{@"result":@"no-active-window"} kind:@"runtime"];
        return;
    }
    id manager=HostClass(@"PiPManager");
    id pip=manager?((id(*)(id,SEL))objc_msgSend)(manager,NSSelectorFromString(@"shared")):nil;
    SEL begin=NSSelectorFromString(@"startPiPWithVC:");
    if(pip && [pip respondsToSelector:begin]) {
        OrbitAutoPipInFlight=YES;
        [LCOrbitLog appendEvent:@"pip-auto" details:@{@"result":@"start-on-background"} kind:@"runtime"];
        ((void(*)(id,SEL,id))objc_msgSend)(pip,begin,scene);
    }
}

static void OrbitPipAutoRegisterObservers(void) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIApplicationWillResignActiveNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            // A short delay lets a pulled-down control center that is dismissed
            // quickly fall back to Active, while a real exit stays inactive for
            // the whole window; the state is re-checked when the block fires.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                if(!BoolPref(@"pipAutoBackground",YES)) return;
                if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive) return;
                OrbitPipAutoStart();
            });
        }];
        [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if(!BoolPref(@"pipAutoBackground",YES)) return;
            OrbitAutoPipInFlight=NO;
            OrbitPipAutoStop();
        }];
    });
}

static void OrbitHijackedStartPictureInPicture(id controller,SEL selector) {
    // Kept as a safety net for apps that do start through the public method:
    // the init hooks above already redirect standard sources at creation time,
    // so video-call controllers reaching here pass through untouched.
    if(OrbitAutoPipInFlight) {
        OrbitAutoPipInFlight=NO;
        // The auto request was armed while LC was leaving; if the user already
        // came back before the start actually landed, cancel instead of
        // popping a PiP window on top of a foreground app.
        if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive) {
            [LCOrbitLog appendEvent:@"pip-auto" details:@{@"result":@"cancelled-user-returned"} kind:@"runtime"];
            return;
        }
    }
    IMP original=OrbitOriginalImp(controller,@"startPictureInPicture");
    if(BoolPref(@"pipHijackFix",YES) && [LCOrbitMultitask isEnabled] &&
       OrbitStandardPiPSource(controller)) {
        id window=[LCOrbitMultitask activeWindow];
        UIViewController *scene=window?SceneController(window):nil;
        if(scene && [scene isAppRunning]) {
            id manager=HostClass(@"PiPManager");
            id pip=manager?((id(*)(id,SEL))objc_msgSend)(manager,NSSelectorFromString(@"shared")):nil;
            SEL begin=NSSelectorFromString(@"startPiPWithVC:");
            if(pip && [pip respondsToSelector:begin]) {
                [LCOrbitLog appendEvent:@"pip-hijack"
                    details:@{@"result":@"start-redirected",
                              @"class":NSStringFromClass(object_getClass(controller))} kind:@"runtime"];
                ((void(*)(id,SEL,id))objc_msgSend)(pip,begin,scene);
                return;
            }
        }
    }
    if(original) ((void(*)(id,SEL))original)(controller,selector);
}
static IMP OriginalWindowDidAddSubview;
static IMP OriginalCapAlertPresent;
static __weak UIView *NativeDockSurface;
static char DockVisibilityKey;
static IMP OriginalSceneSettings, OriginalPresenter;
static IMP OriginalFinalSettings;
static IMP OriginalInitialSettings;
static UIViewController *InitialSceneWindow;
static void InstallFinalSceneHook(void);
typedef id (*OrbitInitializer)(id __attribute__((ns_consumed)),SEL,id,id,id,id) __attribute__((ns_returns_retained));

static Class HostClass(NSString *name) {
    return NSClassFromString(name) ?: NSClassFromString([@"LiveContainerSwiftUI." stringByAppendingString:name]);
}
static BOOL Fullscreen(void) { return [LCOrbitMultitask isManagingWindows]; }
static UIViewController *SceneController(UIViewController *window) { return [(id)window appSceneVC]; }
// PiP and the task overview temporarily own the live Guest surface. Do not
// change its decorated window or scene geometry until the owner restores it.
static BOOL OrbitPiPProtectedWindow(UIViewController *window) {
    if([LCOrbitTaskSwitcher isPresentingWindow:window]) return YES;
    id scene=window?SceneController(window):nil;
    SEL state=NSSelectorFromString(@"shouldIgnoreSceneUpdates");
    return [scene respondsToSelector:state] &&
        ((BOOL(*)(id,SEL))objc_msgSend)(scene,state);
}
static id Dock(void) {
    SEL selector=NSSelectorFromString(@"shared");
    return [DockClass respondsToSelector:selector]?((id(*)(id,SEL))objc_msgSend)(DockClass,selector):nil;
}
static UIViewController *HostingParentController(UIViewController *requested) {
    id dock=Dock();SEL hosting=NSSelectorFromString(@"windowHostingView");
    if(![dock respondsToSelector:hosting]) return requested;
    UIResponder *responder=((id(*)(id,SEL))objc_msgSend)(dock,hosting);
    while(responder) {
        if([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
        responder=responder.nextResponder;
    }
    return requested;
}

@interface LCOrbitHostingPlacement : NSObject
@property(nonatomic,weak) UIView *parent;
@property(nonatomic) NSUInteger index;
@property(nonatomic) CGRect frame;
@property(nonatomic) UIViewAutoresizing autoresizing;
@end
@implementation LCOrbitHostingPlacement @end

// The Guest scene uses complete window dimensions. Its physical viewport must
// cover that same window even when SwiftUI gives the parent a safe-area-sized
// or offset view. A parent's bounds are not window coordinates.
static CGRect FullscreenHostingFrame(UIView *root,UIWindow *host) {
    if(!host || root.window!=host) return CGRectNull;
    return [root convertRect:host.bounds fromView:host];
}

// LC normally attaches this container inside the first SwiftUI subview.
// Mount it above the root content so fullscreen Guests also cover LC's tab bar.
static void PositionHostingView(UIViewController *window,BOOL fullscreen) {
    UIView *hosting=window.view.superview;
    if(![hosting isKindOfClass:HostClass(@"VirtualWindowsHostView")]) return;
    LCOrbitHostingPlacement *placement=objc_getAssociatedObject(hosting,&HostingPlacementKey);
    if(fullscreen) {
        UIView *root=window.parentViewController.view;
        if(!root || root==hosting || [root isDescendantOfView:hosting]) return;
        CGRect bounds=FullscreenHostingFrame(root,root.window);
        if(!isfinite(bounds.size.width) || !isfinite(bounds.size.height) || bounds.size.width<=0 || bounds.size.height<=0) return;
        if(!placement) {
            placement=[LCOrbitHostingPlacement new];placement.parent=hosting.superview;
            placement.index=[hosting.superview.subviews indexOfObjectIdenticalTo:hosting];
            placement.frame=hosting.frame;placement.autoresizing=hosting.autoresizingMask;
            objc_setAssociatedObject(hosting,&HostingPlacementKey,placement,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if(hosting.superview!=root) [root addSubview:hosting];
        [root bringSubviewToFront:hosting];
        hosting.frame=bounds;
        hosting.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    } else if(placement) {
        UIView *parent=placement.parent;
        if(parent) {
            [parent insertSubview:hosting atIndex:MIN(placement.index,parent.subviews.count)];
            hosting.frame=placement.frame;hosting.autoresizingMask=placement.autoresizing;
        }
        objc_setAssociatedObject(hosting,&HostingPlacementKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void RememberAppearance(UIViewController *window) {
    if(objc_getAssociatedObject(window,&SnapshotKey)) return;
    UIView *view=window.view;
    UINavigationBar *bar=[(id)window navigationBar];
    UIView *handle=[(id)window resizeHandle];
    UIView *content=[(id)SceneController(window) contentView];
    NSDictionary *snapshot=@{@"frame":[NSValue valueWithCGRect:view.frame],
        @"maximized":@([(id)window isMaximized]),@"scale":@([(id)window scaleRatio]),
        @"radius":@(view.layer.cornerRadius),@"border":@(view.layer.borderWidth),
        @"autoresizing":@(view.autoresizingMask),@"hidden":@(view.hidden),
        @"barHidden":@(bar.hidden),@"barAlpha":@(bar.alpha),
        @"handleHidden":@(handle.hidden),@"handleAlpha":@(handle.alpha),
        @"contentTransform":[NSValue valueWithCGAffineTransform:content?content.transform:CGAffineTransformIdentity],
        @"contentSublayer":[NSValue valueWithCATransform3D:content?content.layer.sublayerTransform:CATransform3DIdentity]};
    objc_setAssociatedObject(window,&SnapshotKey,snapshot,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL OrbitValidFrame(CGRect frame) {
    return isfinite(frame.origin.x) && isfinite(frame.origin.y) &&
        isfinite(frame.size.width) && isfinite(frame.size.height) && frame.size.width>0 && frame.size.height>0;
}
// Legacy storage key and UI API retain the raw switch value. Product policy:
// ON = default physical avoidance (v5); OFF = Guest-owned top safe area (v6).
static BOOL PhysicalTopAvoidanceEnabled(NSString *bundle) {
    if(!bundle.length) return NO;
    id value=[LCOrbitStorage objectForKey:[@"guestOwnTopInset." stringByAppendingString:bundle]
                                 module:@"LCFloatingMenu"];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}
static BOOL GuestOwnsTopInset(NSString *bundle) {
    return !PhysicalTopAvoidanceEnabled(bundle);
}
// An opt-in alternative to physical viewport shrinkage. The preference is
// scoped to LC's relative Guest installation path, not CFBundleIdentifier.
static BOOL UIKitTopInsetEnhanced(NSString *bundle) {
    if(!bundle.length || PhysicalTopAvoidanceEnabled(bundle)) return NO;
    id value=[LCOrbitStorage objectForKey:[@"uikitTopInset." stringByAppendingString:bundle]
                                 module:@"LCFloatingMenu"];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}
// Keep launch dimensions intact; physical avoidance begins after mounting.
static CGRect GuestViewport(CGRect bounds,UIEdgeInsets safe,BOOL ready) {
    if(!OrbitValidFrame(bounds) || !isfinite(safe.top) || !isfinite(safe.left) ||
       !isfinite(safe.bottom) || !isfinite(safe.right) || safe.top<0 || safe.left<0 ||
       safe.bottom<0 || safe.right<0 || safe.top+safe.bottom>=bounds.size.height ||
       safe.left+safe.right>=bounds.size.width) return CGRectNull;
    if(!ready) return bounds;
    CGRect viewport=CGRectMake(bounds.origin.x+safe.left,bounds.origin.y+safe.top,
        bounds.size.width-safe.left-safe.right,bounds.size.height-safe.top);
    return OrbitValidFrame(viewport)?viewport:CGRectNull;
}
static UIEdgeInsets PortraitInsets(UIEdgeInsets insets, UIInterfaceOrientation orientation) {
    switch(orientation) {
        case UIInterfaceOrientationLandscapeLeft:
            return UIEdgeInsetsMake(insets.left, 0, insets.right > 0 ? insets.right : insets.bottom, 0);
        case UIInterfaceOrientationLandscapeRight:
            return UIEdgeInsetsMake(insets.right, 0, insets.left > 0 ? insets.left : insets.bottom, 0);
        default: return insets;
    }
}
static BOOL OrbitInsetsInViewport(CGRect safeRect,CGRect viewport,UIEdgeInsets *insets) {
    if(!insets || !OrbitValidFrame(viewport) || !OrbitValidFrame(safeRect)) return NO;
    if(!isfinite(CGRectGetMaxX(viewport)) || !isfinite(CGRectGetMaxY(viewport)) ||
       !isfinite(CGRectGetMaxX(safeRect)) || !isfinite(CGRectGetMaxY(safeRect))) return NO;
    CGRect visible=CGRectIntersection(viewport,safeRect);
    if(CGRectIsNull(visible) || CGRectIsEmpty(visible)) return NO;
    *insets=UIEdgeInsetsMake(CGRectGetMinY(visible)-CGRectGetMinY(viewport),
        CGRectGetMinX(visible)-CGRectGetMinX(viewport),
        CGRectGetMaxY(viewport)-CGRectGetMaxY(visible),
        CGRectGetMaxX(viewport)-CGRectGetMaxX(visible));
    return YES;
}
// UIKit can report a transient zero safeAreaInsets while its UIWindow layout
// guide / status bar have already resolved. Only the opt-in UIKit policy uses
// this fallback; the default and old physical mode stay byte-for-byte alike.
static UIEdgeInsets HostUIKitSafeInsets(UIWindow *host) {
    if(!host) return UIEdgeInsetsMake(0,0,0,0);
    UIEdgeInsets safe=host.safeAreaInsets;
    CGRect bounds=host.bounds;
    if(!OrbitValidFrame(bounds)) return safe;
    CGRect guide=host.safeAreaLayoutGuide.layoutFrame;
    if(OrbitValidFrame(guide) && CGRectContainsRect(bounds,guide)) {
        safe.top=MAX(safe.top,CGRectGetMinY(guide)-CGRectGetMinY(bounds));
        safe.left=MAX(safe.left,CGRectGetMinX(guide)-CGRectGetMinX(bounds));
        safe.bottom=MAX(safe.bottom,CGRectGetMaxY(bounds)-CGRectGetMaxY(guide));
        safe.right=MAX(safe.right,CGRectGetMaxX(bounds)-CGRectGetMaxX(guide));
    }
    UIWindowScene *scene=host.windowScene;
    UIStatusBarManager *manager=scene.statusBarManager;
    UIInterfaceOrientation direction=scene.interfaceOrientation;
    // The portrait status bar is a fallback, not an extra additive inset.
    // Do not create a spurious 54pt strip in landscape or immersive UI.
    if(manager && !manager.statusBarHidden &&
       (direction==UIInterfaceOrientationPortrait ||
        direction==UIInterfaceOrientationPortraitUpsideDown)) {
        CGRect bar=[host convertRect:manager.statusBarFrame fromCoordinateSpace:scene.coordinateSpace];
        if(OrbitValidFrame(bar) && CGRectGetMinY(bar)<=CGRectGetMinY(bounds)+1) {
            bar=CGRectIntersection(bar,bounds);
            if(OrbitValidFrame(bar)) safe.top=MAX(safe.top,CGRectGetMaxY(bar)-CGRectGetMinY(bounds));
        }
    }
    return safe;
}
static BOOL HostedSafeArea(UIViewController *window,CGRect frame,
                          UIInterfaceOrientation orientation,UIEdgeInsets *insets) {
    if(!NSThread.isMainThread) return NO;
    UIView *hosting=[(id)SceneController(window) contentView];
    if(![hosting isKindOfClass:UIView.class]) return NO;
    UIView *parent=hosting.superview;
    UIWindow *host=window.view.window ?: window.parentViewController.view.window;
    if(!host || !parent || host.hidden || hosting.hidden || parent.hidden || window.view.hidden ||
       hosting.window!=host || parent.window!=host ||
       host.windowScene.interfaceOrientation!=orientation ||
       !CGAffineTransformIsIdentity(hosting.transform)) return NO;
    CGRect windowSafe=host.safeAreaLayoutGuide.layoutFrame;
    if(!OrbitValidFrame(parent.bounds) || !OrbitValidFrame(windowSafe)) return NO;
    CGRect viewport=hosting.bounds;
    if(!OrbitValidFrame(viewport)) return NO;
    CGSize logical=UIInterfaceOrientationIsLandscape(orientation)?
        CGSizeMake(viewport.size.height,viewport.size.width):viewport.size;
    // Early/native resize passes may still have LC's small viewport. Keep the
    // full-size startup guard until the actual hosting bounds agree with it.
    if(fabs(logical.width-frame.size.width)>.5 ||
       fabs(logical.height-frame.size.height)>.5) return NO;
    // Parent safe areas include host UI/keyboard transitions. Those are not
    // physical screen occlusion for a full-window Guest; use only the window's
    // safe rectangle, converted to the actual hosting viewport coordinates.
    CGRect physicalSafe=[hosting convertRect:windowSafe fromView:host];
    return OrbitInsetsInViewport(physicalSafe,viewport,insets);
}
static BOOL FullscreenGeometry(UIViewController *window,CGRect *frame,UIInterfaceOrientation *orientation,UIEdgeInsets *insets) {
    if(!NSThread.isMainThread) return NO;
    UIWindow *host=window.view.window ?: window.parentViewController.view.window;
    UIWindowScene *scene=host.windowScene;
    CGRect bounds=host.bounds;
    UIInterfaceOrientation direction=scene.interfaceOrientation;
    if(!host || !scene || !OrbitValidFrame(bounds) || direction<UIInterfaceOrientationPortrait ||
       direction>UIInterfaceOrientationLandscapeRight) return NO;
    NSString *bundle=[(id)SceneController(window) bundleId];
    BOOL enhanced=UIKitTopInsetEnhanced(bundle);
    UIEdgeInsets safe=enhanced?HostUIKitSafeInsets(host):host.safeAreaInsets;
    if(!isfinite(safe.top) || !isfinite(safe.left) || !isfinite(safe.bottom) || !isfinite(safe.right) ||
       safe.top<0 || safe.left<0 || safe.bottom<0 || safe.right<0 ||
       safe.top+safe.bottom>bounds.size.height || safe.left+safe.right>bounds.size.width) return NO;
    BOOL ready=InitialSceneWindow!=window && [objc_getAssociatedObject(window,&ViewportReadyKey) boolValue];
    CGRect viewport=GuestViewport(bounds,safe,ready && !GuestOwnsTopInset(bundle));
    if(!OrbitValidFrame(viewport)) return NO;
    *frame=(CGRect){CGPointZero,viewport.size};
    if(UIInterfaceOrientationIsLandscape(direction)) frame->size=CGSizeMake(viewport.size.height,viewport.size.width);
    if(ready) {
        CGRect physicalSafe=CGRectMake(bounds.origin.x+safe.left,bounds.origin.y+safe.top,
            bounds.size.width-safe.left-safe.right,bounds.size.height-safe.top-safe.bottom);
        if(!OrbitInsetsInViewport(physicalSafe,viewport,&safe)) return NO;
    } else if(!enhanced) {
        // UIKit mode prefers the physical UIWindow inset at startup. A stale
        // hosted parent must not erase its top inset before the Guest lays out.
        HostedSafeArea(window,*frame,direction,&safe);
    }
    *orientation=direction;*insets=safe;
    return YES;
}
static void RecordGeometry(NSString *stage,UIViewController *window,id settings) {
    if(!NSThread.isMainThread || !window) return;
    NSMutableDictionary *counts=objc_getAssociatedObject(window,&GeometryLogKey);
    if(!counts) {
        counts=[NSMutableDictionary dictionary];
        objc_setAssociatedObject(window,&GeometryLogKey,counts,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSUInteger count=[counts[stage] unsignedIntegerValue];
    if(count>=4) return;
    counts[stage]=@(count+1);
    UIViewController *scene=SceneController(window);
    UIView *hosting=[(id)scene contentView];
    UIView *parent=hosting.superview;
    UIWindow *host=window.view.window ?: window.parentViewController.view.window;
    NSMutableDictionary *details=[@{@"stage":stage,@"sample":@(count+1),
        @"geometryPolicy":@"per-app-viewport-v6",
        @"uikitSafeAreaExperiment":@(UIKitTopInsetEnhanced([(id)scene bundleId])),
        @"effectiveHostInsets":NSStringFromUIEdgeInsets(
            UIKitTopInsetEnhanced([(id)scene bundleId]) && host?
            HostUIKitSafeInsets(host):host?host.safeAreaInsets:UIEdgeInsetsZero),
        @"viewportReady":@([objc_getAssociatedObject(window,&ViewportReadyKey) boolValue]),
        @"appOwnsTopInset":@(GuestOwnsTopInset([(id)scene bundleId])),
        @"decoratedFrame":NSStringFromCGRect(window.view.frame),
        @"sceneViewFrame":NSStringFromCGRect(scene.view.frame),
        @"guestBundle":[(id)scene bundleId]?:@"unknown",
        @"guestContainer":[(id)scene dataUUID]?:@"unknown",
        @"window":[NSString stringWithFormat:@"%p",window],
        @"hostBounds":NSStringFromCGRect(host?host.bounds:CGRectZero),
        @"hostInsets":NSStringFromUIEdgeInsets(host?host.safeAreaInsets:UIEdgeInsetsZero),
        @"hostingBounds":NSStringFromCGRect(hosting?hosting.bounds:CGRectZero),
        @"hostingFrame":NSStringFromCGRect(hosting?hosting.frame:CGRectZero),
        @"parentSafeRect":NSStringFromCGRect(parent?parent.safeAreaLayoutGuide.layoutFrame:CGRectZero),
        @"attached":@(host && hosting.window==host),
        @"hostStatusBarFrame":NSStringFromCGRect(host.windowScene.statusBarManager.statusBarFrame),
        @"orientation":@(host.windowScene.interfaceOrientation)} mutableCopy];
    CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
    if(FullscreenGeometry(window,&frame,&orientation,&insets)) {
        details[@"insetSource"]=UIKitTopInsetEnhanced([(id)scene bundleId])?@"uikit-window":
            (HostedSafeArea(window,frame,orientation,&insets)?@"hosting-viewport":@"host-fallback");
        details[@"resolvedInsets"]=NSStringFromUIEdgeInsets(insets);
    }
    if(hosting && parent && host && hosting.window==host && parent.window==host)
        details[@"safeRectInHosting"]=NSStringFromCGRect(
            [hosting convertRect:parent.safeAreaLayoutGuide.layoutFrame fromView:parent]);
    if(hosting) details[@"nativeGeometryAPI"]=@(OrbitMethodMatches(object_getClass(hosting),
        @"applyViewGeometryToSettings:",@encode(void),@[@"@"]));
    if(hosting) details[@"hostingTransform"]=NSStringFromCGAffineTransform(hosting.transform);
    Class cls=object_getClass(settings);
    if(OrbitMethodMatches(cls,@"frame",@encode(CGRect),@[]))
        details[@"settingsFrame"]=NSStringFromCGRect([(id)settings frame]);
    for(NSString *name in @[@"peripheryInsets",@"safeAreaInsetsPortrait",@"safeAreaEdgeInsets"])
        if(OrbitMethodMatches(cls,name,@encode(UIEdgeInsets),@[]))
            details[name]=NSStringFromUIEdgeInsets(((UIEdgeInsets(*)(id,SEL))objc_msgSend)(settings,NSSelectorFromString(name)));
    for(NSString *name in @[@"interfaceOrientation",@"deviceOrientation"])
        if(OrbitMethodMatches(cls,name,@encode(NSInteger),@[]))
            details[name]=@(((NSInteger(*)(id,SEL))objc_msgSend)(settings,NSSelectorFromString(name)));
    if(OrbitMethodMatches(cls,@"statusBarDisabled",@encode(BOOL),@[]))
        details[@"statusBarDisabled"]=@([(id)settings statusBarDisabled]);
    if(OrbitMethodMatches(cls,@"statusBarHeight",@encode(double),@[]))
        details[@"statusBarHeight"]=@([(id)settings statusBarHeight]);
    if(OrbitMethodMatches(cls,@"statusBarAvoidanceFrame",@encode(CGRect),@[]))
        details[@"statusBarAvoidanceFrame"]=NSStringFromCGRect([(id)settings statusBarAvoidanceFrame]);
    // Compare the desired mutable transaction with the FBScene's last exposed
    // settings. On the iOS 18+ hosting path these are not necessarily the same.
    id presenter=[(id)scene presenter];
    id remote=[presenter respondsToSelector:@selector(scene)]?[presenter scene]:nil;
    id committed=[remote respondsToSelector:NSSelectorFromString(@"settings")]?
        ((id(*)(id,SEL))objc_msgSend)(remote,NSSelectorFromString(@"settings")):nil;
    Class committedClass=object_getClass(committed);
    if(committed) {
        details[@"remoteSettingsClass"]=NSStringFromClass(committedClass);
        if(OrbitMethodMatches(committedClass,@"frame",@encode(CGRect),@[]))
            details[@"remoteFrame"]=NSStringFromCGRect([(id)committed frame]);
        for(NSString *name in @[@"peripheryInsets",@"safeAreaInsetsPortrait",@"safeAreaEdgeInsets"])
            if(OrbitMethodMatches(committedClass,name,@encode(UIEdgeInsets),@[]))
                details[ [@"remote." stringByAppendingString:name] ]=
                    NSStringFromUIEdgeInsets(((UIEdgeInsets(*)(id,SEL))objc_msgSend)(committed,NSSelectorFromString(name)));
    }
    [LCOrbitLog appendEvent:@"multitask-geometry-v2" details:details kind:@"runtime"];
}
static void ApplyGeometry(UIViewController *window,id settings,CGRect frame,UIInterfaceOrientation orientation,UIEdgeInsets insets) {
    [settings setInterfaceOrientation:orientation];
    if([settings respondsToSelector:@selector(setDeviceOrientation:)]) {
        NSInteger dev = UIDevice.currentDevice.orientation;
        if(dev == 0) {
            if(orientation == UIInterfaceOrientationLandscapeLeft) dev = 4;
            else if(orientation == UIInterfaceOrientationLandscapeRight) dev = 3;
            else if(orientation == UIInterfaceOrientationPortraitUpsideDown) dev = 2;
            else dev = 1;
        }
        [settings setDeviceOrientation:dev];
    }
    // Decorated LC windows disable the Guest status bar. Fullscreen Guests
    // need normal status-bar layout as well as safe-area insets and host metrics.
    // Landscape is the exception: iOS draws no status bar there, so a portrait-
    // shaped bar copied from the host would land on the right edge as stray
    // battery/signal/time glyphs inside the Guest window.
    BOOL landscape=UIInterfaceOrientationIsLandscape(orientation);
    if([settings respondsToSelector:@selector(setStatusBarDisabled:)]) [settings setStatusBarDisabled:landscape];
    if(landscape) {
        if([settings respondsToSelector:@selector(setStatusBarHeight:)]) [settings setStatusBarHeight:0];
        if([settings respondsToSelector:@selector(setStatusBarAvoidanceFrame:)]) [settings setStatusBarAvoidanceFrame:CGRectZero];
    }
    UIWindow *host=window.view.window ?: window.parentViewController.view.window;
    UIStatusBarManager *manager=host.windowScene.statusBarManager;
    if(manager) {
        CGRect avoidance=CGRectZero;
        CGRect bar=manager.statusBarFrame;
        if(!manager.statusBarHidden && !landscape && OrbitValidFrame(bar)) {
            avoidance=[host convertRect:bar fromCoordinateSpace:host.windowScene.coordinateSpace];
            UIView *hosting=[(id)SceneController(window) contentView];
            if(hosting.window==host && OrbitValidFrame(hosting.bounds) && CGAffineTransformIsIdentity(hosting.transform))
                avoidance=[hosting convertRect:avoidance fromView:host];
            CGRect viewport=UIInterfaceOrientationIsLandscape(orientation)?
                CGRectMake(0,0,frame.size.height,frame.size.width):frame;
            avoidance=CGRectIntersection(avoidance,viewport);
            if(!OrbitValidFrame(avoidance)) avoidance=CGRectZero;
        }
        // Enabling the flag alone leaves LC's zero statusbar geometry intact.
        // Copy real host metrics at the same final boundary as safe-area data.
        if([settings respondsToSelector:@selector(setStatusBarHeight:)]) [settings setStatusBarHeight:CGRectGetHeight(avoidance)];
        if([settings respondsToSelector:@selector(setStatusBarAvoidanceFrame:)]) [settings setStatusBarAvoidanceFrame:avoidance];
    }
    [settings setFrame:frame];
    [settings setPeripheryInsets:insets];
    [settings setSafeAreaInsetsPortrait:PortraitInsets(insets,orientation)];
    if([settings respondsToSelector:@selector(setSafeAreaEdgeInsets:)]) [settings setSafeAreaEdgeInsets:insets];
}
static void ConfigureSafeArea(UIViewController *window,id settings) {
    CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
    if(FullscreenGeometry(window,&frame,&orientation,&insets)) ApplyGeometry(window,settings,frame,orientation,insets);
}

static void LayoutFullscreen(UIViewController *window) {
    if(!NSThread.isMainThread || OrbitPiPProtectedWindow(window)) return;
    UIViewController *scene=SceneController(window);
    if(!window.isViewLoaded || !scene || ![(id)window navigationBar]) return;
    CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
    if(!FullscreenGeometry(window,&frame,&orientation,&insets)) return;
    RememberAppearance(window);
    PositionHostingView(window,YES);
    UIView *view=window.view;
    UIWindow *host=view.window ?: window.parentViewController.view.window;
    UIView *mounted=[(id)scene contentView];
    if(mounted.window==host && host && InitialSceneWindow!=window)
        objc_setAssociatedObject(window,&ViewportReadyKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGRect viewport=GuestViewport(host.bounds,host.safeAreaInsets,
        [objc_getAssociatedObject(window,&ViewportReadyKey) boolValue] && !GuestOwnsTopInset([(id)scene bundleId]));
    if(!OrbitValidFrame(viewport)) return;
    if(view.superview) {
        CGRect physical=[view.superview convertRect:viewport fromView:host];
        if(!OrbitValidFrame(physical)) return;
        if(!CGRectEqualToRect(view.frame,physical)) view.frame=physical;
    }
    view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    view.layer.cornerRadius=0;
    view.layer.borderWidth=0;
    [(id)window setIsMaximized:YES];
    [(id)window setScaleRatio:1];
    [(id)scene setScaleRatio:1];
    UIView *content=[(id)scene contentView];
    content.transform=CGAffineTransformIdentity;
    content.layer.sublayerTransform=CATransform3DIdentity;
    UINavigationBar *bar=[(id)window navigationBar];
    bar.hidden=YES;bar.alpha=0;
    UIView *handle=[(id)window resizeHandle];
    handle.hidden=YES;handle.alpha=0;
    if(!objc_getAssociatedObject(window,&ConstraintsKey)) {
        [NSLayoutConstraint deactivateConstraints:[(id)window activatedVerticalConstraints]?:@[]];
        NSArray *constraints=@[
            [scene.view.topAnchor constraintEqualToAnchor:view.topAnchor],
            [scene.view.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
            [bar.heightAnchor constraintEqualToConstant:0]];
        [(id)window setActivatedVerticalConstraints:constraints];
        [NSLayoutConstraint activateConstraints:constraints];
        objc_setAssociatedObject(window,&ConstraintsKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static NSString *UIKitGeometrySignature(UIViewController *window) {
    if(!NSThread.isMainThread || !Fullscreen() || OrbitPiPProtectedWindow(window)) return nil;
    UIViewController *scene=SceneController(window);
    if(!UIKitTopInsetEnhanced([(id)scene bundleId]) ||
       ![objc_getAssociatedObject(window,&ViewportReadyKey) boolValue]) return nil;
    UIWindow *host=window.view.window ?: window.parentViewController.view.window;
    if(!host || window.view.hidden || !window.view.window) return nil;
    CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
    if(!FullscreenGeometry(window,&frame,&orientation,&insets)) return nil;
    UIStatusBarManager *bar=host.windowScene.statusBarManager;
    // Include status-bar geometry because UIKit may resolve it independently
    // from the ordinary safeAreaInsets callback.
    return [NSString stringWithFormat:@"host=%p frame=%@ orientation=%ld insets=%@ status=%@ hidden=%d",
        host,NSStringFromCGRect(frame),(long)orientation,NSStringFromUIEdgeInsets(insets),
        NSStringFromCGRect(bar?bar.statusBarFrame:CGRectZero),bar?bar.statusBarHidden:YES];
}
static void UpdateScene(UIViewController *window,id baseSettings) {
    if(!NSThread.isMainThread || OrbitPiPProtectedWindow(window)) return;
    LayoutFullscreen(window);
    [window.view layoutIfNeeded];
    CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
    if(!FullscreenGeometry(window,&frame,&orientation,&insets)) return;
    RecordGeometry(@"layout",window,nil);
    UIViewController *scene=SceneController(window);
    if(!scene) return;
    // Remember only the resolved UIKit experiment geometry. A later host safe
    // area change can then be resent once without spinning on layout callbacks.
    if(UIKitTopInsetEnhanced([(id)scene bundleId]) &&
       [objc_getAssociatedObject(window,&ViewportReadyKey) boolValue])
        objc_setAssociatedObject(window,&UIKitSyncSignatureKey,
            UIKitGeometrySignature(window),OBJC_ASSOCIATION_COPY_NONATOMIC);
    __weak UIViewController *weakWindow=window;
    [(id)scene updateSettingsWithBlock:^(id settings) {
        UIViewController *strongWindow=weakWindow;
        if(!strongWindow) return;
        if(baseSettings) {
            [settings setUserInterfaceStyle:[baseSettings userInterfaceStyle]];
            [settings setDeviceOrientation:[baseSettings deviceOrientation]];
            // Follow the host scene even when a guest requests another size.
        } else {
            [settings setDeviceOrientation:UIDevice.currentDevice.orientation];
        }
        [settings setForeground:YES];
        ApplyGeometry(strongWindow,settings,frame,orientation,insets);
    }];
}
// A one-way, per-App experiment: only resend after the resolved host geometry
// actually changes. Never move the physical Guest window or synthesize insets.
static void UIKitResyncIfChanged(UIViewController *window,NSString *trigger) {
    NSString *signature=UIKitGeometrySignature(window);
    if(!signature) return;
    NSString *previous=objc_getAssociatedObject(window,&UIKitSyncSignatureKey);
    if([previous isEqualToString:signature]) return;
    UIViewController *scene=SceneController(window);
    [LCOrbitLog appendEvent:@"uikit-host-safe-area-change"
        details:@{@"guestBundle":[(id)scene bundleId]?:@"unknown",
                  @"trigger":trigger?:@"unknown",@"previous":previous?:@"none",
                  @"resolved":signature} kind:@"runtime"];
    RecordGeometry(@"uikit-before-resync",window,nil);
    // UpdateScene caches the new signature before touching the FBScene. If the
    // remote update itself causes another UIKit layout pass it cannot loop.
    UpdateScene(window,nil);
    RecordGeometry(@"uikit-after-resync",window,nil);
}
static void UIKitScheduleGeometryProbe(UIViewController *window,NSTimeInterval delay,NSString *trigger) {
    if(!NSThread.isMainThread || !Fullscreen() || OrbitPiPProtectedWindow(window) ||
       !UIKitTopInsetEnhanced([(id)SceneController(window) bundleId])) return;
    if(delay<=0 && objc_getAssociatedObject(window,&UIKitSyncPendingKey)) return;
    if(delay<=0) objc_setAssociatedObject(window,&UIKitSyncPendingKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakWindow=window;
    void (^probe)(void)=^{
        UIViewController *strongWindow=weakWindow;
        if(!strongWindow) return;
        if(delay<=0) objc_setAssociatedObject(strongWindow,&UIKitSyncPendingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIKitResyncIfChanged(strongWindow,trigger);
    };
    if(delay<=0) dispatch_async(dispatch_get_main_queue(),probe);
    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),
                        dispatch_get_main_queue(),probe);
}
static void SceneSettings(id scene,SEL selector,void (^block)(id)) {
    UIViewController *window=[scene delegate];
    if(!NSThread.isMainThread || !Fullscreen() || ![window isKindOfClass:WindowClass] || OrbitPiPProtectedWindow(window)) {
        ((void(*)(id,SEL,id))OriginalSceneSettings)(scene,selector,block);return;
    }
    // LC's queued resize blocks bypass the decorated-controller delegate.
    // Preserve the caller even while UIKit is changing/attaching the window.
    ((void(*)(id,SEL,id))OriginalSceneSettings)(scene,selector,^(id settings) {
        if(block) block(settings);
        CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
        if(FullscreenGeometry(window,&frame,&orientation,&insets))
            ApplyGeometry(window,settings,frame,orientation,insets);
    });
}
static void FinalSceneSettings(id remote,SEL selector,void (^block)(id,id)) {
    if(!NSThread.isMainThread) {
        ((void(*)(id,SEL,id))OriginalFinalSettings)(remote,selector,block);return;
    }
    UIViewController *window=nil;
    if(Fullscreen()) for(UIViewController *candidate in [LCOrbitMultitask windows]) {
        id presenter=[(id)SceneController(candidate) presenter];
        if([presenter scene]==remote) {window=candidate;break;}
    }
    if(!window || OrbitPiPProtectedWindow(window)) {
        ((void(*)(id,SEL,id))OriginalFinalSettings)(remote,selector,block);return;
    }
    // The native block can update the actual hosted view. Measure after it,
    // without forcing a recursive UIKit layout inside the remote transaction.
    ((void(*)(id,SEL,id))OriginalFinalSettings)(remote,selector,^(id settings,id context) {
        if(block) block(settings,context);
        RecordGeometry(@"native-final",window,settings);
        CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
        if(FullscreenGeometry(window,&frame,&orientation,&insets))
            ApplyGeometry(window,settings,frame,orientation,insets);
        RecordGeometry(@"plugin-final",window,settings);
    });
}
static void InitialSceneSettings(id parameters,SEL selector,void (^block)(id)) {
    UIViewController *window=NSThread.isMainThread && Fullscreen()?InitialSceneWindow:nil;
    if(!window || OrbitPiPProtectedWindow(window)) {
        ((void(*)(id,SEL,id))OriginalInitialSettings)(parameters,selector,block);return;
    }
    // Correct configuration before this settings block returns. The modern
    // hosting constructor may already have created a remote scene at this point.
    ((void(*)(id,SEL,id))OriginalInitialSettings)(parameters,selector,^(id settings) {
        if(block) block(settings);
        RecordGeometry(@"initial-native",window,settings);
        CGRect frame;UIInterfaceOrientation orientation;UIEdgeInsets insets;
        if(FullscreenGeometry(window,&frame,&orientation,&insets))
            ApplyGeometry(window,settings,frame,orientation,insets);
        RecordGeometry(@"initial-plugin",window,settings);
    });
}
static void PresenterReady(id scene,SEL selector) {
    if(!NSThread.isMainThread) {
        ((void(*)(id,SEL))OriginalPresenter)(scene,selector);return;
    }
    InstallFinalSceneHook();
    UIViewController *window=[scene delegate];
    BOOL managed=Fullscreen() && [window isKindOfClass:WindowClass] &&
        !OrbitPiPProtectedWindow(window);
    UIViewController *previous=InitialSceneWindow;
    if(managed) {
        objc_setAssociatedObject(window,&ViewportReadyKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LayoutFullscreen(window);
        [window.view layoutIfNeeded];
        RecordGeometry(@"presenter-before",window,nil);
    }
    InitialSceneWindow=managed?window:nil;
    @try {
        ((void(*)(id,SEL))OriginalPresenter)(scene,selector);
    } @finally {
        InitialSceneWindow=previous;
    }
    if(managed) {
        objc_setAssociatedObject(window,&ViewportReadyKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        RecordGeometry(@"presenter-mounted",window,nil);
        [window.view layoutIfNeeded];
        UpdateScene(window,nil);
        // On iOS 27 the host UIWindow may resolve its Dynamic Island safe
        // area after FBScene's first configure/activation transaction. Only
        // the explicit per-App UIKit experiment runs these bounded checks.
        UIKitScheduleGeometryProbe(window,.2,@"presenter+0.2s");
        UIKitScheduleGeometryProbe(window,.8,@"presenter+0.8s");
        UIKitScheduleGeometryProbe(window,2.0,@"presenter+2.0s");
    }
}

static void RestoreAppearance(UIViewController *window) {
    if(OrbitPiPProtectedWindow(window)) return;
    NSDictionary *snapshot=objc_getAssociatedObject(window,&SnapshotKey);
    if(!snapshot) return;
    objc_setAssociatedObject(window,&ViewportReadyKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(window,&UIKitSyncSignatureKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(window,&UIKitSyncPendingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    PositionHostingView(window,NO);
    [NSLayoutConstraint deactivateConstraints:[(id)window activatedVerticalConstraints]?:@[]];
    [(id)window setActivatedVerticalConstraints:@[]];
    objc_setAssociatedObject(window,&ConstraintsKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    window.view.frame=[snapshot[@"frame"] CGRectValue];
    window.view.autoresizingMask=[snapshot[@"autoresizing"] unsignedIntegerValue];
    window.view.layer.cornerRadius=[snapshot[@"radius"] doubleValue];
    window.view.layer.borderWidth=[snapshot[@"border"] doubleValue];
    window.view.hidden=[snapshot[@"hidden"] boolValue];window.view.alpha=1;
    [(id)window setIsMaximized:[snapshot[@"maximized"] boolValue]];
    CGFloat scale=[snapshot[@"scale"] doubleValue];
    [(id)window setScaleRatio:scale];
    [(id)SceneController(window) setScaleRatio:scale];
    UIView *content=[(id)SceneController(window) contentView];
    content.transform=[snapshot[@"contentTransform"] CGAffineTransformValue];
    content.layer.sublayerTransform=[snapshot[@"contentSublayer"] CATransform3DValue];
    UINavigationBar *bar=[(id)window navigationBar];
    bar.hidden=[snapshot[@"barHidden"] boolValue];bar.alpha=[snapshot[@"barAlpha"] doubleValue];
    UIView *handle=[(id)window resizeHandle];
    handle.hidden=[snapshot[@"handleHidden"] boolValue];handle.alpha=[snapshot[@"handleAlpha"] doubleValue];
    objc_setAssociatedObject(window,&SnapshotKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Fullscreen setup made LC skip its non-maximized geometry snapshot.
    // Rebuild it before native resizing/rotation can use the saved frame.
    [(id)window updateOriginalFrame];
    ((void(*)(id,SEL))OriginalVertical)(window,NSSelectorFromString(@"updateVerticalConstraints"));
    [window.view layoutIfNeeded];
    // This controller returns to LC's decorated (non-native-window) path,
    // whose original AppScene initialization disables the Guest status bar.
    [(id)SceneController(window) updateSettingsWithBlock:^(id settings) {
        if([settings respondsToSelector:@selector(setStatusBarDisabled:)]) [settings setStatusBarDisabled:YES];
        if([settings respondsToSelector:@selector(setStatusBarHeight:)]) [settings setStatusBarHeight:0];
        if([settings respondsToSelector:@selector(setStatusBarAvoidanceFrame:)]) [settings setStatusBarAvoidanceFrame:CGRectZero];
    }];
    [(id)window appSceneVCWillActivateScene:SceneController(window)];
}

static void SetVisible(UIViewController *window,SEL selector,BOOL visible) {
    if(OrbitPiPProtectedWindow(window)) return;
    [window.view.layer removeAllAnimations];
    window.view.transform=CGAffineTransformIdentity;
    window.view.alpha=visible?1:0;
    window.view.hidden=!visible;
}
static void Activate(UIViewController *window,SEL selector) {
    if(![LCOrbitMultitask isEnabled] || OrbitPiPProtectedWindow(window)) return;
    if(Fullscreen()) for(UIViewController *other in [LCOrbitMultitask windows])
        SetVisible(other,selector,other==window);
    SetVisible(window,selector,YES);
    [window.view.superview bringSubviewToFront:window.view];
    [LCOrbitMultitask didActivateWindow:window];
    if(Fullscreen()) UpdateScene(window,nil);
}
static id InitWindow(id __attribute__((ns_consumed)) self,SEL selector,NSString *name,NSString *bundle,NSString *container,UIViewController *root) __attribute__((ns_returns_retained));
static id InitWindow(id __attribute__((ns_consumed)) self,SEL selector,NSString *name,NSString *bundle,NSString *container,UIViewController *root) {
    // LCUtils reads keyWindow, which can temporarily be the floating menu's
    // alert/settings window. LC adds the child view to its existing hosting
    // container first, so containment must use that container's actual owner.
    root=HostingParentController(root);
    UIViewController *window=((OrbitInitializer)OriginalInit)(self,selector,name,bundle,container,root);
    if(window) {
        InstallFinalSceneHook();
        [LCOrbitMultitask recordWindow:window bundle:bundle container:container];
        if(Fullscreen()) Activate(window,NSSelectorFromString(@"orbit_activate"));
        else if([LCOrbitMultitask isEnabled]) [LCOrbitMultitask didActivateWindow:window];
    }
    return window;
}
static void Setup(UIViewController *window,SEL selector) {
    ((void(*)(id,SEL))OriginalSetup)(window,selector);
    if(Fullscreen()) LayoutFullscreen(window);
}
static void Vertical(UIViewController *window,SEL selector) {
    if(!NSThread.isMainThread || !Fullscreen()) { ((void(*)(id,SEL))OriginalVertical)(window,selector);return; }
    LayoutFullscreen(window);
    UpdateScene(window,nil);
}
static void Frame(UIViewController *window,SEL selector,id settings) {
    if(!NSThread.isMainThread || !Fullscreen() || OrbitPiPProtectedWindow(window)) { ((void(*)(id,SEL,id))OriginalFrame)(window,selector,settings);return; }
    LayoutFullscreen(window);ConfigureSafeArea(window,settings);
}
static UIEdgeInsets SafeArea(UIViewController *window,SEL selector,id settings) {
    if(!NSThread.isMainThread || !Fullscreen() || OrbitPiPProtectedWindow(window)) return ((UIEdgeInsets(*)(id,SEL,id))OriginalSafeArea)(window,selector,settings);
    ConfigureSafeArea(window,settings);
    return UIEdgeInsetsZero;
}
static void Settings(UIViewController *window,SEL selector,id scene,id settings,id context,uint32_t actionType) {
    if(!NSThread.isMainThread || !Fullscreen()) {
        ((void(*)(id,SEL,id,id,id,uint32_t))OriginalSettings)(window,selector,scene,settings,context,actionType);
        return;
    }
    UpdateScene(window,settings);
}
static void Layout(UIViewController *window,SEL selector) {
    ((void(*)(id,SEL))OriginalLayout)(window,selector);
    if(Fullscreen()) {
        LayoutFullscreen(window);
        // Never push FBScene settings synchronously from UIKit's layout pass.
        UIKitScheduleGeometryProbe(window,0,@"host-layout");
    }
}
static void Exited(UIViewController *window,SEL selector,id scene) {
    if([LCOrbitTaskSwitcher isPresentingWindow:window]) [LCOrbitTaskSwitcher dismiss];
    BOOL managed=Fullscreen();
    ((void(*)(id,SEL,id))OriginalExit)(window,selector,scene);
    if(![(id)scene isAppRunning]) {
        [LCOrbitMultitask forgetWindow:window];
        if(managed) {
            SetVisible(window,selector,NO);
            NSString *container=[(id)scene dataUUID];
            SEL remove=NSSelectorFromString(@"removeRunningApp:");
            id dock=Dock();
            if(container.length && [dock respondsToSelector:remove])
                ((void(*)(id,SEL,id))objc_msgSend)(dock,remove,container);
            [window.view removeFromSuperview];
            [window willMoveToParentViewController:nil];
            [window removeFromParentViewController];
        }
    }
}
static void Initialized(UIViewController *window,SEL selector,id scene,NSError *error) {
    ((void(*)(id,SEL,id,id))OriginalInitialized)(window,selector,scene,error);
    if(error && Fullscreen()) {
        // LC forwards successful PIDs but not failures. Defer until LCUtils has
        // assigned its completion block after the decorated initializer returns.
        dispatch_async(dispatch_get_main_queue(),^{
            void (^completion)(NSNumber *,NSError *)=[(id)window pidAvailableHandler];
            if(completion) completion(nil,error);
        });
    }
}
// Native LC Swift calls showDock() directly from its own task registration.
// Those calls can bypass ObjC IMP replacement, and dispatch later. We only
// suppress the actual SwiftUI dock view, never the task manager or scene host.
static BOOL BeadMenu(void) {
    return Fullscreen() && ![LCOrbitMultitask usesSystemMenu];
}
static BOOL OrbitDockShouldSuppress(BOOL bead,NSString *name,BOOL rootView) {
    if(!bead || rootView || ![name isKindOfClass:NSString.class]) return NO;
    return [name rangeOfString:@"HostingView"].location!=NSNotFound &&
           [name rangeOfString:@"AnyView"].location!=NSNotFound;
}
static BOOL IsNativeDockSurface(UIView *view,UIWindow *window) {
    return view && window && view.superview==window &&
       OrbitDockShouldSuppress(YES,NSStringFromClass(view.class),view==window.rootViewController.view);
}
static void ApplyDockSurfaceVisibility(UIView *view,BOOL suppress) {
    if(!view) return;
    NSArray *saved=objc_getAssociatedObject(view,&DockVisibilityKey);
    if(suppress) {
        if(!saved) objc_setAssociatedObject(view,&DockVisibilityKey,
            @[@(view.hidden),@(view.userInteractionEnabled)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden=YES;view.userInteractionEnabled=NO;
    } else if(saved) {
        view.hidden=[saved[0] boolValue];view.userInteractionEnabled=[saved[1] boolValue];
        objc_setAssociatedObject(view,&DockVisibilityKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void SyncNativeDockSurface(void) {
    if(![LCOrbitHost isHostUI] || !DockClass) return;
    if(!NativeDockSurface || !NativeDockSurface.superview) {
        NativeDockSurface=nil;
        for(UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if(![scene isKindOfClass:UIWindowScene.class]) continue;
            for(UIWindow *window in ((UIWindowScene *)scene).windows) {
                if(window.windowLevel!=UIWindowLevelNormal) continue;
                for(UIView *view in window.subviews) if(IsNativeDockSurface(view,window)) {
                    NativeDockSurface=view;
                    break;
                }
                if(NativeDockSurface) break;
            }
            if(NativeDockSurface) break;
        }
    }
    ApplyDockSurfaceVisibility(NativeDockSurface,BeadMenu());
}
static void WindowDidAddSubview(UIWindow *window,SEL selector,UIView *subview) {
    ((void(*)(id,SEL,id))OriginalWindowDidAddSubview)(window,selector,subview);
    if([LCOrbitHost isHostUI] && IsNativeDockSurface(subview,window)) {
        NativeDockSurface=subview;
        SyncNativeDockSurface();
        [LCOrbitLog appendEvent:@"native-dock-attached" details:@{@"microbead":@(BeadMenu())} kind:@"runtime"];
    }
}
static void ShowDock(id dock,SEL selector) {
    if(BeadMenu()) {
        // Task registration should not open another menu or show LC's Dock.
        SyncNativeDockSurface();
    } else ((void(*)(id,SEL))OriginalShowDock)(dock,selector);
}
static void ShowHidden(id dock,SEL selector) {
    if(BeadMenu()) [LCOrbitMultitask requestMenu];
    else ((void(*)(id,SEL))OriginalShowHidden)(dock,selector);
}
static void ToggleDock(id dock,SEL selector) {
    if(BeadMenu()) [LCOrbitMultitask requestMenu];
    else ((void(*)(id,SEL))OriginalToggleDock)(dock,selector);
}
static void HostingBringToFront(UIView *hosting,SEL selector,UIView *view) {
    ((void(*)(id,SEL,id))OriginalBringToFront)(hosting,selector,view);
    if(![LCOrbitMultitask isEnabled]) return;
    // LC's Swift Dock reorders the task view directly, bypassing orbit_activate.
    for(UIViewController *window in [LCOrbitMultitask windows]) {
        if(window.view!=view) continue;
        if(OrbitPiPProtectedWindow(window)) break;
        if(Fullscreen()) for(UIViewController *other in [LCOrbitMultitask windows])
            SetVisible(other,selector,other==window);
        [LCOrbitMultitask didActivateWindow:window];
        if(Fullscreen()) UpdateScene(window,nil);
        break;
    }
}
static void Minimize(UIViewController *window,SEL selector) {
    ((void(*)(id,SEL))OriginalMinimize)(window,selector);
    if([LCOrbitMultitask isEnabled]) [LCOrbitMultitask didHideWindow:window];
}

// LiveContainer's fork hard-codes a 3-app ceiling in its dock: once a 4th
// window exists while another one is hidden, it presents a UIAlertController
// titled "同时运行已满 3 个" that offers to kill the oldest hidden window.
// Fullscreen mode hides every inactive window, so that check fires on every
// launch past the third. The alert itself closes nothing; only its two
// buttons do, so dropping the presentation keeps every window alive.
static void CapAlertPresent(UIViewController *self,SEL selector,UIViewController *controller,BOOL animated,void (^completion)(void)) {
    NSString *title=[controller isKindOfClass:UIAlertController.class]?[(UIAlertController *)controller title]:nil;
    if([title hasPrefix:@"同时运行已满"]) {
        [LCOrbitLog appendEvent:@"cap-alert-suppressed" details:@{@"title":title} kind:@"runtime"];
        if(completion) dispatch_async(dispatch_get_main_queue(),completion);
        return;
    }
    ((void(*)(id,SEL,id,BOOL,id))OriginalCapAlertPresent)(self,selector,controller,animated,completion);
}

static void Replace(Class cls,NSString *name,IMP replacement,IMP *original) {
    SEL selector=NSSelectorFromString(name);
    Method method=class_getInstanceMethod(cls,selector);
    *original=method_getImplementation(method);
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
}
static void InstallFinalSceneHook(void) {
    if(OriginalFinalSettings) return;
    Class cls=HostClass(@"FBScene");
    // UIKitFixesInit swaps these methods when the first AppScene is created.
    // Installing on LC's original-method alias afterwards keeps our geometry
    // last in the chain, irrespective of when fullscreen mode was enabled.
    NSString *name=class_getInstanceMethod(cls,NSSelectorFromString(@"hook__performUpdateWithoutActivation:"))?
        @"hook__performUpdateWithoutActivation:":@"_performUpdateWithoutActivation:";
    if(OrbitMethodMatches(cls,name,@encode(void),@[@"@?"]) || OrbitMethodMatches(cls,name,@encode(void),@[@"@"]))
        Replace(cls,name,(IMP)FinalSceneSettings,&OriginalFinalSettings);
}
static void FindWindows(UIViewController *controller,NSMutableSet *found) {
    if(!controller || [found containsObject:controller]) return;
    if([controller isKindOfClass:WindowClass]) {
        [found addObject:controller];
        id scene=SceneController(controller);
        NSString *bundle=[scene bundleId],*container=[scene dataUUID];
        if(bundle.length && container.length)
            [LCOrbitMultitask recordWindow:controller bundle:bundle container:container];
    }
    for(UIViewController *child in controller.childViewControllers) FindWindows(child,found);
    FindWindows(controller.presentedViewController,found);
}

static void PiPStopped(id manager,SEL selector,id controller) {
    ((void(*)(id,SEL,id))OriginalPiPStopped)(manager,selector,controller);
    // LC first puts content back and clears shouldIgnoreSceneUpdates. This
    // also finishes a snapshot restoration deferred for LC's manual PiP.
    dispatch_async(dispatch_get_main_queue(),^{[LCOrbitMultitask refreshPresentation];});
}

static void PiPStarting(id manager,SEL selector,id controller) {
    [LCOrbitTaskSwitcher dismiss];
    ((void(*)(id,SEL,id))OriginalPiPStarting)(manager,selector,controller);
}

@implementation LCOrbitMultitask (Presentation)
// Historical UI API reports the switch, not whether the Guest owns the inset.
+ (NSInteger)topInsetModeForBundle:(NSString *)bundle {
    if(PhysicalTopAvoidanceEnabled(bundle)) return 2;
    return UIKitTopInsetEnhanced(bundle)?1:0;
}
+ (void)setTopInsetMode:(NSInteger)mode forBundle:(NSString *)bundle {
    if(!bundle.length || mode<0 || mode>2) return;
    // Mutually exclusive modes: default, full-window UIKit recovery, legacy
    // physical avoidance. Never change settings for unrelated installations.
    [LCOrbitStorage setObject:@(mode==2)
                      forKey:[@"guestOwnTopInset." stringByAppendingString:bundle]
                      module:@"LCFloatingMenu"];
    [LCOrbitStorage setObject:@(mode==1)
                      forKey:[@"uikitTopInset." stringByAppendingString:bundle]
                      module:@"LCFloatingMenu"];
    for(UIViewController *window in [self windows])
        if([[(id)SceneController(window) bundleId] isEqual:bundle]) {
            objc_setAssociatedObject(window,&GeometryLogKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(window,&UIKitSyncSignatureKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    [LCOrbitLog appendEvent:@"guest-top-inset-mode"
                   details:@{@"guestBundle":bundle,@"mode":@(mode),
                       @"physicalTopAvoidanceEnabled":@(mode==2),
                       @"uikitSafeAreaExperiment":@(mode==1),
                       @"appOwnsTopInset":@(mode!=2)} kind:@"runtime"];
    [self refreshPresentation];
}
+ (BOOL)installHooksWithError:(NSError **)error {
    static BOOL installed=NO;
    if(installed) return YES;
    WindowClass=HostClass(@"DecoratedAppSceneViewController");
    DockClass=HostClass(@"MultitaskDockManager");
    Class sceneClass=HostClass(@"AppSceneViewController");
    NSArray *methods=@[
        @[@"initWindowName:bundleId:dataUUID:rootVC:",@"@",@[@"@",@"@",@"@",@"@"]],
        @[@"setupDecoratedView",@"v",@[]],@[@"updateVerticalConstraints",@"v",@[]],
        @[@"minimizeWindow",@"v",@[]],
        @[@"updateOriginalFrame",@"v",@[]],@[@"appSceneVCWillActivateScene:",@"v",@[@"@"]],
        @[@"updateMaximizedFrameWithSettings:",@"v",@[@"@"]],
        @[@"updateMaximizedSafeAreaWithSettings:",@(@encode(UIEdgeInsets)),@[@"@"]],
        @[@"appSceneVC:didUpdateFromSettings:transitionContext:lifecycleActionType:",@"v",@[@"@",@"@",@"@",@(@encode(uint32_t))]],
        @[@"appSceneVCAppDidExit:",@"v",@[@"@"]],
        @[@"appSceneVC:didInitializeWithError:",@"v",@[@"@",@"@"]],
        @[@"viewDidLayoutSubviews",@"v",@[]],
        @[@"appSceneVC",@"@",@[]],@[@"navigationBar",@"@",@[]],
        @[@"resizeHandle",@"@",@[]],@[@"activatedVerticalConstraints",@"@",@[]],
        @[@"setActivatedVerticalConstraints:",@"v",@[@"@"]],
        @[@"isMaximized",@(@encode(BOOL)),@[]],
        @[@"setIsMaximized:",@"v",@[@(@encode(BOOL))]],
        @[@"scaleRatio",@(@encode(CGFloat)),@[]],
        @[@"setScaleRatio:",@"v",@[@(@encode(CGFloat))]],
        @[@"pidAvailableHandler",@"@?",@[]]];
    Class hostingClass=HostClass(@"VirtualWindowsHostView");
    BOOL compatible=[WindowClass isSubclassOfClass:UIViewController.class] && sceneClass && DockClass &&
        [hostingClass isSubclassOfClass:UIView.class] && OrbitMethodMatches(hostingClass,@"bringSubviewToFront:",@encode(void),@[@"@"]);
    for(NSArray *method in methods)
        compatible=compatible && OrbitMethodMatches(WindowClass,method[0],[method[1] UTF8String],method[2]);
    for(NSString *method in @[@"showDock",@"showDockFromHidden",@"toggleDockVisibility",@"hideDock"])
        compatible=compatible && OrbitMethodMatches(DockClass,method,@encode(void),@[]);
    compatible=compatible && OrbitMethodMatches(sceneClass,@"updateSettingsWithBlock:",@encode(void),@[@"@?"])
        && OrbitMethodMatches(sceneClass,@"setUpAppPresenter",@encode(void),@[])
        && OrbitMethodMatches(sceneClass,@"delegate",@encode(id),@[])
        && OrbitMethodMatches(sceneClass,@"setScaleRatio:",@encode(void),@[@(@encode(CGFloat))])
        && OrbitMethodMatches(sceneClass,@"contentView",@encode(id),@[])
        && OrbitMethodMatches(sceneClass,@"presenter",@encode(id),@[])
        && OrbitMethodMatches(sceneClass,@"isAppRunning",@encode(BOOL),@[]);
    Class remoteClass=HostClass(@"FBScene");
    // A real UIWindow callback catches Swift's deferred addSubview even if
    // its internal showDock() call bypasses the Objective-C selector hook.
    compatible=compatible && OrbitMethodMatches(UIWindow.class,@"didAddSubview:",@encode(void),@[@"@"]);
    compatible=compatible && (OrbitMethodMatches(remoteClass,@"_performUpdateWithoutActivation:",@encode(void),@[@"@?"]) ||
        OrbitMethodMatches(remoteClass,@"_performUpdateWithoutActivation:",@encode(void),@[@"@"]));
    Class parametersClass=HostClass(@"FBSMutableSceneParameters");
    compatible=compatible && (OrbitMethodMatches(parametersClass,@"updateSettingsWithBlock:",@encode(void),@[@"@?"]) ||
        OrbitMethodMatches(parametersClass,@"updateSettingsWithBlock:",@encode(void),@[@"@"]));
    if(!compatible || class_getInstanceMethod(WindowClass,NSSelectorFromString(@"orbit_activate")) ||
       class_getInstanceMethod(WindowClass,NSSelectorFromString(@"orbit_setVisible:"))) {
        if(error) *error=[NSError errorWithDomain:@"LCOrbitMultitask" code:1 userInfo:
            @{NSLocalizedDescriptionKey:@"当前 LC 的多任务窗口接口不兼容，未启用全屏接管。"}];
        return NO;
    }
    class_addMethod(WindowClass,NSSelectorFromString(@"orbit_setVisible:"),(IMP)SetVisible,"v@:B");
    class_addMethod(WindowClass,NSSelectorFromString(@"orbit_activate"),(IMP)Activate,"v@:");
    Replace(WindowClass,@"initWindowName:bundleId:dataUUID:rootVC:",(IMP)InitWindow,&OriginalInit);
    Replace(WindowClass,@"setupDecoratedView",(IMP)Setup,&OriginalSetup);
    Replace(WindowClass,@"updateVerticalConstraints",(IMP)Vertical,&OriginalVertical);
    Replace(WindowClass,@"updateMaximizedFrameWithSettings:",(IMP)Frame,&OriginalFrame);
    Replace(WindowClass,@"updateMaximizedSafeAreaWithSettings:",(IMP)SafeArea,&OriginalSafeArea);
    Replace(WindowClass,@"appSceneVC:didUpdateFromSettings:transitionContext:lifecycleActionType:",(IMP)Settings,&OriginalSettings);
    Replace(WindowClass,@"appSceneVCAppDidExit:",(IMP)Exited,&OriginalExit);
    Replace(WindowClass,@"appSceneVC:didInitializeWithError:",(IMP)Initialized,&OriginalInitialized);
    Replace(WindowClass,@"viewDidLayoutSubviews",(IMP)Layout,&OriginalLayout);
    Replace(WindowClass,@"minimizeWindow",(IMP)Minimize,&OriginalMinimize);
    Replace(DockClass,@"showDock",(IMP)ShowDock,&OriginalShowDock);
    Replace(DockClass,@"showDockFromHidden",(IMP)ShowHidden,&OriginalShowHidden);
    Replace(DockClass,@"toggleDockVisibility",(IMP)ToggleDock,&OriginalToggleDock);
    Replace(UIWindow.class,@"didAddSubview:",(IMP)WindowDidAddSubview,&OriginalWindowDidAddSubview);
    Replace(hostingClass,@"bringSubviewToFront:",(IMP)HostingBringToFront,&OriginalBringToFront);
    Replace(sceneClass,@"updateSettingsWithBlock:",(IMP)SceneSettings,&OriginalSceneSettings);
    Replace(parametersClass,@"updateSettingsWithBlock:",(IMP)InitialSceneSettings,&OriginalInitialSettings);
    Replace(sceneClass,@"setUpAppPresenter",(IMP)PresenterReady,&OriginalPresenter);
    Class pipClass=HostClass(@"PiPManager");
    if(OrbitMethodMatches(pipClass,@"pictureInPictureControllerWillStartPictureInPicture:",@encode(void),@[@"@"]))
        Replace(pipClass,@"pictureInPictureControllerWillStartPictureInPicture:",(IMP)PiPStarting,&OriginalPiPStarting);
    if(OrbitMethodMatches(pipClass,@"pictureInPictureControllerDidStopPictureInPicture:",@encode(void),@[@"@"]))
        Replace(pipClass,@"pictureInPictureControllerDidStopPictureInPicture:",(IMP)PiPStopped,&OriginalPiPStopped);
    // Black-picture fix: guest-initiated standard PiP renders black because the
    // system cannot move a player layer out of LC's custom window hierarchy. The
    // three AVPictureInPictureController inits are hooked (public class plus every
    // registered subclass) so a standard-source controller is swapped at creation
    // time for a video-call controller mirroring the video layer itself; the
    // layer goes back to the player page when PiP stops. startPictureInPicture is
    // still replaced as a safety net for apps that start through the public path.
    Class avPipClass=NSClassFromString(@"AVPictureInPictureController");
    if(avPipClass && OrbitMethodMatches(avPipClass,@"startPictureInPicture",@encode(void),@[])) {
        unsigned int classCount=0;
        Class *allClasses=objc_copyClassList(&classCount);
        NSUInteger hooked=0;
        for(unsigned int index=0; allClasses && index<classCount; index++) {
            Class cls=allClasses[index];
            BOOL related=NO;
            for(Class sup=cls; sup && !related; sup=class_getSuperclass(sup))
                if(sup==avPipClass) related=YES;
            if(!related) continue;
            NSString *className=NSStringFromClass(cls);
            if(OrbitMethodMatches(cls,@"startPictureInPicture",@encode(void),@[]) &&
               !OrbitPipOriginalImps[[className stringByAppendingString:@"/startPictureInPicture"]]) {
                IMP original=NULL;
                Replace(cls,@"startPictureInPicture",(IMP)OrbitHijackedStartPictureInPicture,&original);
                OrbitSetOriginalImp(cls,@"startPictureInPicture",original);
                hooked++;
            }
            struct { NSString *name; const char *type; NSArray<NSString *> *arguments; IMP hook; } inits[]={
                {@"initWithContentSource:",@encode(id),@[@"@"],(IMP)OrbitPipInitWithContentSource},
                {@"initWithPlayerLayer:",@encode(id),@[@"@"],(IMP)OrbitPipInitWithPlayerLayer},
                {@"initWithSampleBufferDisplayLayer:playbackDelegate:",@encode(id),@[@"@",@"@"],(IMP)OrbitPipInitWithSampleBufferLayer}
            };
            for(unsigned int init=0; init<3; init++) {
                NSString *key=[[className stringByAppendingString:@"/"] stringByAppendingString:inits[init].name];
                if(OrbitPipOriginalImps[key] ||
                   !OrbitMethodMatches(cls,inits[init].name,inits[init].type,inits[init].arguments)) continue;
                IMP original=NULL;
                Replace(cls,inits[init].name,inits[init].hook,&original);
                OrbitSetOriginalImp(cls,inits[init].name,original);
                hooked++;
            }
        }
        free(allClasses);
        OrbitPipRegisterStopObserver();
        [LCOrbitLog appendEvent:@"pip-hijack-install"
            details:@{@"hooked":@(hooked)} kind:@"runtime"];
    } else {
        [LCOrbitLog appendEvent:@"pip-hijack-install"
            details:@{@"result":@"unavailable"} kind:@"runtime"];
    }
    // YouTube-style background PiP: registered after the window/PiP hooks are
    // confirmed so the mirror path it drives is actually available.
    OrbitPipAutoRegisterObservers();
    Replace(UIViewController.class,@"presentViewController:animated:completion:",(IMP)CapAlertPresent,&OriginalCapAlertPresent);
    installed=YES;
    return YES;
}
+ (void)refreshPresentation {
    if(!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{[self refreshPresentation];});return; }
    if(!WindowClass || ![LCOrbitHost isHostUI]) return;
    NSMutableSet *found=[NSMutableSet set];
    for(UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if(![scene isKindOfClass:UIWindowScene.class]) continue;
        for(UIWindow *window in ((UIWindowScene *)scene).windows)
            FindWindows(window.rootViewController,found);
    }
    // Persist visibility across deferred native Dock animations and mode changes.
    SyncNativeDockSurface();
    if(Fullscreen() && found.count) {
        InstallFinalSceneHook();
        UIViewController *active=[self activeWindow];
        if(active.view.hidden || active.view.alpha<.1) active=nil;
        if(!active) for(UIViewController *window in found)
            if(!window.view.hidden) active=window;
        for(UIViewController *window in found) LayoutFullscreen(window);
        if(active && !OrbitPiPProtectedWindow(active))
            Activate(active,NSSelectorFromString(@"orbit_activate"));
    } else {
        BOOL restored=NO;
        for(UIViewController *window in found) {
            restored|=objc_getAssociatedObject(window,&SnapshotKey)!=nil;
            RestoreAppearance(window);
        }
        if(restored && OriginalShowDock) {
            ((void(*)(id,SEL))OriginalShowDock)(Dock(),NSSelectorFromString(@"showDock"));
            // LC's hide animation clears isVisible only in its completion.
            // A quick off/on/off must not leave the restored Dock invisible.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                if(!Fullscreen() && [LCOrbitMultitask windows].count)
                    ((void(*)(id,SEL))OriginalShowDock)(Dock(),NSSelectorFromString(@"showDock"));
            });
        }
    }
}
@end
