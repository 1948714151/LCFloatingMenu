// FMFloatingPiP.m — picture-in-picture via LC's own window scale channel.
#import "FMFloatingPiP.h"
#import "../LCOrbit/Core/LCOrbitMultitask.h"
#import "../LCOrbit/Core/LCOrbitLog.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>

NS_ASSUME_NONNULL_BEGIN

static CGFloat _savedScale = 0;
static BOOL _pipMode = NO;
static __weak UIViewController *_decorated;

@interface NSObject (FMFloatingPiPSelectors)
- (UIViewController *)appSceneVC;
- (UIView *)contentView;
- (BOOL)isAppRunning;
- (CGFloat)scaleRatio;
- (void)setScaleRatio:(CGFloat)scale;
- (BOOL)usesHostingControllerAPI;
@end

static BOOL FMSetPipError(NSError **error, NSString *message) {
    if(error) *error=[NSError errorWithDomain:@"FMFloatingPiP" code:0
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

BOOL FMFloatingPiPIsActive(void) {
    return _pipMode;
}

// The picture-in-picture scale: small enough to feel like a mini window, still
// comfortably tappable. The user can fine-tune it afterwards with the window's
// own scale slider (0.5…2.0 multiplies on top of nothing — this channel is the
// same one, so the slider value and the PiP state stay consistent).
static const CGFloat FMFloatingPiPScale = 0.4;

BOOL FMFloatingPiPMount(NSError **error) {
    if(_pipMode) return FMSetPipError(error,@"画中画已在进行中。");
    if(!NSThread.isMainThread) return FMSetPipError(error,@"请在主线程开启画中画。");
    @try {
        id decorated=[LCOrbitMultitask activeWindow];
        UIViewController *sceneVC=nil;
        // Every selector is guarded: the active window can be a decorated VC or
        // a native-window controller, and an unrecognized selector here is a
        // hard crash instead of a graceful rejection.
        if(decorated && [(id)decorated respondsToSelector:@selector(appSceneVC)])
            sceneVC=[(id)decorated appSceneVC];
        BOOL running=sceneVC && [(id)sceneVC respondsToSelector:@selector(isAppRunning)] &&
            [(id)sceneVC isAppRunning];
        if(!decorated || !sceneVC || !running)
            return FMSetPipError(error,@"没有正在运行的多任务窗口。");
        if(![decorated respondsToSelector:@selector(scaleRatio)] ||
           ![sceneVC respondsToSelector:@selector(setScaleRatio:)] ||
           ![sceneVC respondsToSelector:@selector(contentView)])
            return FMSetPipError(error,@"当前 LC 不支持窗口缩放通道。");

        // LC's own scale channel (DecoratedAppSceneViewController's scale slider
        // callback does exactly this): shrink the guest picture without ever
        // moving it out of the hosting hierarchy — no containment validation to
        // trip, touches stay live, and playback never gets backgrounded.
        _savedScale=[(id)decorated scaleRatio];
        CGFloat target=FMFloatingPiPScale;
        [(id)decorated setScaleRatio:target];
        if([sceneVC respondsToSelector:@selector(setScaleRatio:)])
            [(id)sceneVC setScaleRatio:target];
        BOOL hosting=[sceneVC respondsToSelector:@selector(usesHostingControllerAPI)] &&
            [(id)sceneVC usesHostingControllerAPI];
        UIView *content=[sceneVC contentView];
        if(hosting)
            content.transform=CGAffineTransformMakeScale(target,target);
        else
            content.layer.sublayerTransform=CATransform3DMakeScale(target,target,1.0);
        _pipMode=YES;
        _decorated=decorated;
        [LCOrbitLog appendEvent:@"floating-pip"
            details:@{@"result":@"scaled",@"from":@(_savedScale)} kind:@"runtime"];
        return YES;
    } @catch(NSException *e) {
        [LCOrbitLog appendEvent:@"floating-pip"
            details:@{@"result":@"exception",@"error":e.description} kind:@"runtime"];
        return FMSetPipError(error,e.description);
    }
}

BOOL FMFloatingPiPUnmount(NSError **error) {
    if(!_pipMode) return FMSetPipError(error,@"画中画未开启。");
    UIViewController *decorated=_decorated;
    @try {
        CGFloat restore=_savedScale>0?_savedScale:1.0;
        if(decorated && [(id)decorated respondsToSelector:@selector(setScaleRatio:)])
            [(id)decorated setScaleRatio:restore];
        if(decorated && [(id)decorated respondsToSelector:@selector(appSceneVC)]) {
            UIViewController *sceneVC=[(id)decorated appSceneVC];
            if([sceneVC respondsToSelector:@selector(setScaleRatio:)])
                [(id)sceneVC setScaleRatio:restore];
            if([sceneVC respondsToSelector:@selector(contentView)]) {
                UIView *content=[sceneVC contentView];
                BOOL hosting=[sceneVC respondsToSelector:@selector(usesHostingControllerAPI)] &&
                    [(id)sceneVC usesHostingControllerAPI];
                if(hosting)
                    content.transform=CGAffineTransformIdentity;
                else
                    content.layer.sublayerTransform=CATransform3DIdentity;
            }
        }
        _pipMode=NO;
        _decorated=nil;
        _savedScale=0;
        [LCOrbitLog appendEvent:@"floating-pip" details:@{@"result":@"restored"} kind:@"runtime"];
        return YES;
    } @catch(NSException *e) {
        _pipMode=NO;
        _decorated=nil;
        _savedScale=0;
        [LCOrbitLog appendEvent:@"floating-pip"
            details:@{@"result":@"restore-exception",@"error":e.description} kind:@"runtime"];
        return FMSetPipError(error,e.description);
    }
}

NS_ASSUME_NONNULL_END
