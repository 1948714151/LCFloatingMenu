#import "LCOrbitOverlayManager.h"
#import "LCOrbitLog.h"
#import <math.h>

// Transparent regions must not steal interaction from the active Guest.
@interface LCOrbitPassThroughView : UIView @end
@implementation LCOrbitPassThroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *target=[super hitTest:point withEvent:event];
    return target==self?nil:target;
}
@end
@interface LCOrbitPassThroughWindow : UIWindow @end
@implementation LCOrbitPassThroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    // 1.3.18.11: 通知与探针都只认真实触摸事件——程序化探针（热区心跳用
    // event:nil 问 hitTest）不得伪造"屏幕被摸"，否则待机逻辑全被搅乱。
    BOOL touches=event && event.type==UIEventTypeTouches;
    if(touches)
        [NSNotificationCenter.defaultCenter postNotificationName:@"LCOrbitScreenTouchedNotification" object:nil];
    UIView *target=[super hitTest:point withEvent:event];
    // 1.3.18.11 诊断（节流 1 秒）：overlay 窗被 UIKit 问询+认领记录。guest
    // 死区里点边缘若整段没有 ov-hit = 连 overlay 窗都不被问（投递层问题）；
    // 点热区时应看到 claim UIView（热区条）→ edge-hotspot。
    if(touches) {
        static CFAbsoluteTime sLastProbeAt=0;
        CFAbsoluteTime now=CFAbsoluteTimeGetCurrent();
        if(now-sLastProbeAt>=1.0) {
            sLastProbeAt=now;
            [LCOrbitLog appendEvent:@"orb-reveal"
                details:[NSString stringWithFormat:@"ov-hit %.0f,%.0f -> %@",
                    point.x,point.y,target?NSStringFromClass(target.class):@"nil"]
                kind:@"runtime"];
        }
    }
    return target==self || target==self.rootViewController.view?nil:target;
}
@end

@interface LCOrbitOverlayViewController : UIViewController
@property(nonatomic,weak) LCOrbitOverlayManager *manager;
@end
@implementation LCOrbitOverlayViewController
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf=self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> _Nonnull context) {
        [weakSelf.manager updateFrame];
        [NSNotificationCenter.defaultCenter postNotificationName:@"LCOrbitOverlayLayoutDidChangeNotification" object:nil];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> _Nonnull context) {
        [weakSelf.manager updateFrame];
        [NSNotificationCenter.defaultCenter postNotificationName:@"LCOrbitOverlayLayoutDidChangeNotification" object:nil];
    }];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self.manager updateFrame];
}
@end

@implementation LCOrbitOverlayManager {
    UIWindow *_window;
    NSMutableDictionary<NSString *,UIView *> *_modules;
}
- (instancetype)init {
    if((self=[super init])) _modules=[NSMutableDictionary dictionary];
    return self;
}
- (UIWindow *)window { return _window; }
- (void)clearScene {
    for(UIView *layer in _modules.allValues) [layer removeFromSuperview];
    [_modules removeAllObjects];
    _window.hidden=YES;
    _window.rootViewController=nil;
    _window=nil;
}
- (UIView *)mountModule:(NSString *)identifier inScene:(UIWindowScene *)scene {
    NSAssert(NSThread.isMainThread,@"Overlay UI must be used on the main thread");
    if(!identifier.length || !scene) return nil;
    if(_window && _window.windowScene!=scene) [self clearScene];
    BOOL created=NO;
    if(!_window) {
        CGRect frame=scene.coordinateSpace.bounds;
        if(!isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
           !isfinite(frame.size.width) || !isfinite(frame.size.height) ||
           frame.size.width<=0 || frame.size.height<=0) return nil;
        LCOrbitPassThroughWindow *window=[[LCOrbitPassThroughWindow alloc] initWithWindowScene:scene];
        window.frame=frame;
        window.backgroundColor=UIColor.clearColor;
        window.windowLevel=UIWindowLevelNormal+75;
        LCOrbitOverlayViewController *vc=[LCOrbitOverlayViewController new];
        vc.manager=self;
        vc.view.backgroundColor=UIColor.clearColor;
        window.rootViewController=vc;
        // Publish the reference before the visibility notification can fire.
        _window=window;
        created=YES;
    }
    [self updateFrame];
    UIView *layer=_modules[identifier];
    if(!layer) {
        layer=[[LCOrbitPassThroughView alloc] initWithFrame:_window.rootViewController.view.bounds];
        layer.backgroundColor=UIColor.clearColor;
        layer.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        [_window.rootViewController.view addSubview:layer];
        _modules[identifier]=layer;
    }
    // Mount the module before displaying. Never make the overlay the key window.
    if(created) _window.hidden=NO;
    return layer;
}
- (void)updateFrame {
    if(!_window) return;
    CGRect frame=_window.windowScene.coordinateSpace.bounds;
    if(!isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
       !isfinite(frame.size.width) || !isfinite(frame.size.height) ||
       frame.size.width<=0 || frame.size.height<=0) return;
    if(!CGRectEqualToRect(_window.frame,frame)) _window.frame=frame;
    // 1.3.18.7: 假旋转根治——窗口 frame 已是横屏尺寸，但根视图的 bounds 可能
    // 还是竖屏（UIKit 认为场景没旋转），层又跟随根视图，于是横屏里所有挂件
    // （热区/抽屉/把手）被竖屏层裁掉。FM 侧单次纠层会被后续系统布局打回
    // （层有自动伸缩、viewDidLayoutSubviews 会重设层 frame），只有把根视图
    // 本身同步成窗口尺寸才治本。竖屏时两者相等，无操作。
    // 1.3.18.8 诊断：根视图被系统布局压成非窗口尺寸时，先记一条再纠回。
    // 每次纠回后视图与窗口一致，所以这条只在真的被重新挤歪时才会触发。
    UIView *rootView=_window.rootViewController.view;
    if(rootView && !CGSizeEqualToSize(rootView.bounds.size,frame.size)) {
        [LCOrbitLog appendEvent:@"overlay-squeeze"
            details:[NSString stringWithFormat:@"window %.0fx%.0f root-was %.0fx%.0f",
                frame.size.width,frame.size.height,
                rootView.bounds.size.width,rootView.bounds.size.height]
            kind:@"runtime"];
        rootView.frame=CGRectMake(0,0,frame.size.width,frame.size.height);
    }
    CGRect bounds=_window.rootViewController.view.bounds;
    if(isfinite(bounds.size.width) && isfinite(bounds.size.height) && bounds.size.width>0 && bounds.size.height>0)
        for(UIView *layer in _modules.allValues) if(!CGRectEqualToRect(layer.frame,bounds)) layer.frame=bounds;
}
- (void)unmountModule:(NSString *)identifier {
    UIView *layer=_modules[identifier];
    [layer removeFromSuperview];
    [_modules removeObjectForKey:identifier];
    if(_modules.count==0) [self clearScene];
}
- (void)setModule:(NSString *)identifier visible:(BOOL)visible {
    _modules[identifier].hidden=!visible;
}
@end
