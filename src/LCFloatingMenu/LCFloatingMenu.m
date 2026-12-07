// LCFloatingMenu 微珠 — FMManager 核心：安装、生命周期、绘制入口、刷新、提示。
// 这个文件只保留“骨架”方法；功能代码按职责拆在同目录的 FMManager+*.m 分类里，
// 文件地图见 FMInternal.h 顶部。共享 C 助手在 FMKit.m，系统钩子在 FMSystemHooks.m。
#import "FMInternal.h"

@implementation FMManager

+ (instancetype)shared {
    static FMManager *m;
    static dispatch_once_t once;
    dispatch_once(&once,^{m=[FMManager new];});
    return m;
}
- (UIWindowScene *)foregroundScene {
    if(@available(iOS 13.0,*)) {
        for(UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if([s isKindOfClass:UIWindowScene.class] &&
               s.activationState==UISceneActivationStateForegroundActive)
                return (UIWindowScene*)s;
        }
    }
    return nil;
}
- (void)installIfPossible {
    UIWindowScene *scene=[self foregroundScene];
    if(!scene || (!GuestInfo() && !FMHostUI())) return;
    // During scene transitions UIKit can briefly report invalid geometry.
    // Never feed NaN, infinite, or zero dimensions into a CALayer.
    CGRect sceneBounds=scene.coordinateSpace.bounds;
    if(!isfinite(sceneBounds.origin.x) || !isfinite(sceneBounds.origin.y) ||
       !isfinite(sceneBounds.size.width) || !isfinite(sceneBounds.size.height) ||
       sceneBounds.size.width<=0 || sceneBounds.size.height<=0) return;
    SEL sideSel=NSSelectorFromString(@"isSideStore");
    SEL procSel=NSSelectorFromString(@"isLiveProcess");
    if(![NSUserDefaults respondsToSelector:sideSel] || ![NSUserDefaults respondsToSelector:procSel]) return;
    if(((BOOL(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,sideSel) ||
       ((BOOL(*)(id,SEL))objc_msgSend)(NSUserDefaults.class,procSel)) return;
    if(self.window && self.window.windowScene != scene) [self detachFromScene];
    FMStyleScene=scene;
    [self observeAppearanceInScene:scene];
    if(self.window) {
        CGRect nextFrame=scene.coordinateSpace.bounds;
        if(!CGRectEqualToRect(self.window.frame,nextFrame)) {
            [self.orbitContext.overlays updateFrame];
            if(self.settingsWindow) {
                self.settingsWindow.frame=nextFrame;
                [self updateSettingsContent];
            } else [self draw];
        }
        [self refreshSystemAppearance];
        [self scheduleAppearanceCheck];
        return;
    }
    self.overlayView=[self.orbitContext.overlays mountModule:@"FloatingMenu" inScene:scene];
    if(!self.overlayView) return;
    self.window=self.orbitContext.overlays.window;
    self.lastSystemStyle=FMSystemAppearance();
    self.lastMenuStyle=FMMenuAppearance();
    // Never style Core's shared UIWindow: each module owns only its own layer.
    self.overlayView.overrideUserInterfaceStyle=FMMenuOverride();
    self.orbY=Clamp(FloatPref(@"orbY",.50),.10,.90);
    self.left=BoolPref(@"onLeft",NO);
    self.page=@"apps";
    self.apps=InstalledAppsCached();
    [self rememberCurrentApp];
    if(!self.screenTouchObserver) {
        __weak typeof(self) weakSelf=self;
        self.screenTouchObserver=[NSNotificationCenter.defaultCenter addObserverForName:@"LCOrbitScreenTouchedNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            [weakSelf screenTouched];
        }];
    }
    if(!FMOrientationObserver) {
        __weak typeof(self) weakSelf=self;
        FMOrientationObserver=[NSNotificationCenter.defaultCenter addObserverForName:UIDeviceOrientationDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            [weakSelf handleOrientationOrLayoutChange];
        }];
    }
    if(!FMLayoutChangeObserver) {
        __weak typeof(self) weakSelf=self;
        FMLayoutChangeObserver=[NSNotificationCenter.defaultCenter addObserverForName:@"LCOrbitOverlayLayoutDidChangeNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            [weakSelf handleOrientationOrLayoutChange];
        }];
    }
    if(!FMScreenAwakeActiveObserver) {
        __weak typeof(self) weakSelf=self;
        FMScreenAwakeActiveObserver=[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            [weakSelf syncScreenAwakeState];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                [weakSelf syncScreenAwakeState];
            });
        }];
    }
    if(!FMScreenAwakeBackgroundObserver) {
        FMScreenAwakeBackgroundObserver=[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            UIApplication.sharedApplication.idleTimerDisabled=NO;
        }];
    }
    if(!FMScreenAwakeResignObserver) {
        FMScreenAwakeResignObserver=[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            UIApplication.sharedApplication.idleTimerDisabled=NO;
        }];
    }
    [self syncScreenAwakeState];
    FMLog(@"overlay-ready",[NSString stringWithFormat:@"available=%lu context=%@",
        (unsigned long)self.apps.count,FMHostUI()?@"lc-host":@"guest"]);
    [self draw];
    [self scheduleAppearanceCheck];
    if(FMHostUI()) {
        [self checkAutoLaunchLastAppIfNeeded];
    }
}
- (void)syncScreenAwakeState {
    BOOL shouldDisable=FMShouldEnforceScreenAwake();
    dispatch_async(dispatch_get_main_queue(), ^{
        if(UIApplication.sharedApplication.isIdleTimerDisabled!=shouldDisable) {
            UIApplication.sharedApplication.idleTimerDisabled=shouldDisable;
        }
    });
}
- (void)handleOrientationOrLayoutChange {
    if(_isPanning) return;
    [self refreshLayoutForOrientation];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if(self->_isPanning) return;
        [self refreshLayoutForOrientation];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if(self->_isPanning) return;
        [self refreshLayoutForOrientation];
    });
}
- (void)refreshLayoutForOrientation {
    if(_isPanning || !self.window) return;
    UIWindowScene *scene=self.window.windowScene?:[self foregroundScene];
    if(!scene) return;
    CGRect sceneBounds=scene.coordinateSpace.bounds;
    if(!isfinite(sceneBounds.size.width) || !isfinite(sceneBounds.size.height) ||
       sceneBounds.size.width<=0 || sceneBounds.size.height<=0) return;
    [self.orbitContext.overlays updateFrame];
    // 1.3.18.4: 假旋转下 updateFrame 可能把层摆回（竖屏的）根视图尺寸——
    // 每次布局刷新都把层纠回窗口尺寸，横屏的把手/抽屉/热区才摆得下。
    [self syncOverlayLayerToWindow];
    if(self.settingsWindow) {
        self.settingsWindow.frame=sceneBounds;
        [self updateSettingsContent];
    } else {
        [self draw];
    }
}
- (void)draw {
    FMBeginPreferenceSnapshot();
    @try {
    if(!self.window) return;
    // A scene detached mid-flight leaves a morph with no drawer to animate.
    if(_morphActive && !self.panel) [self endDrawerMorph];
    // A drag or settle owns the bead and the drawer; redraw when it is done.
    if(_morphActive) { _drawDeferred=YES; return; }
    if(_isPanning) return;
    if(self.settingsWindow) { [self updateSettingsContent]; return; }
    BOOL visible=[LCOrbitMultitask shouldShowFloatingMenu];
    [self.orbitContext.overlays setModule:@"FloatingMenu" visible:visible];
    if(!visible) {
        self.isOpen=NO;
        [self removePanel];
        [self.orb removeFromSuperview];self.orb=nil;
        [self removeEdgeHotspot];
        [self teardownEdgeHandle];
        return;
    }
    // v1.3.1: 切换手势三选一——侧滑轮盘模式微珠退场，屏幕上只有边缘把手；
    // 横屏自动隐藏对它同样生效（走下面的 parked 分支，边缘热区/转回竖屏恢复）。
    BOOL handleMode=([self switchGestureIndex]==2);
    // Parked: the bead is off screen on purpose (landscape, or the manual
    // switch). A transparent strip on the edge brings it back on one tap.
    BOOL landscape=CGRectGetWidth(self.window.bounds)>CGRectGetHeight(self.window.bounds);
    // 1.3.18.8 诊断：窗口方向类翻转只在变化时记一条（静态节流），日志里能
    // 直接对出「翻转→重装热区」的时间线。
    static BOOL sLastLandscape=NO,sLastValid=NO;
    if(!sLastValid || sLastLandscape!=landscape) {
        sLastLandscape=landscape; sLastValid=YES;
        FMLog(@"orb-reveal",[NSString stringWithFormat:@"fm-window-flip %@ %.0fx%.0f",
            landscape?@"land":@"port",CGRectGetWidth(self.window.bounds),CGRectGetHeight(self.window.bounds)]);
    }
    if(!landscape) _orbPokedInLandscape=NO;
    BOOL parked=(!handleMode && BoolPref(@"orbHidden",NO)) ||
        (landscape && BoolPref(@"hideOrbLandscape",YES) && !_orbPokedInLandscape);
    if(parked) {
        self.isOpen=NO;
        [self removePanel];
        [self.orb removeFromSuperview];self.orb=nil;
        [self teardownEdgeHandle];
        // 1.3.18.1: rebuild the hotspot on every draw — the old one-shot install
        // kept the pre-rotation frame, so after rotating to landscape the strip
        // drifted off the edge and taps/swipes never landed on it.
        [self removeEdgeHotspot];
        [self installEdgeHotspot];
        return;
    }
    [self removeEdgeHotspot];
    if(handleMode) {
        [self drawEdgeHandle];
        return;
    }
    [self teardownEdgeHandle];
    if(self.isOpen && [self.page isEqualToString:@"apps"] && [self usesAdaptiveDrawer]) {
        [self presentAdaptiveDrawer];
        return;
    }
    [self removePanel];
    [self drawOrb];
    if(self.isOpen) {
        [self buildPanel];
        // A transient scene with no panel space must keep a usable edge tab.
        if(!self.panel) {
            self.isOpen=NO;
            [self drawOrb];
        }
        [self.overlayView bringSubviewToFront:self.orb];
    }
    } @finally { FMEndPreferenceSnapshot(); }
}
- (void)refreshUI {
    // 长按微珠打开的是内嵌设置页（只有 settingsNavigation，没有 settingsWindow），
    // 以前这里只认 settingsWindow，内嵌页从不重建，切换微珠/自适应后下面的
    // iPhone/iPad 一行要关掉重开才变。两种设置页都按导航栈重建。
    if(self.settingsNavigation) [self updateSettingsContent];
    else [self draw];
}
- (void)refreshInventoryInBackground {
    if(self.inventoryRefreshPending || !self.window) return;
    self.inventoryRefreshPending=YES;
    UIWindow *window=self.window;
    NSArray *previousApps=self.apps;
    __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSArray *apps=nil;
        [LCOrbitStorage beginReadSnapshot:nil];
        @try { apps=InstalledApps(); }
        @finally { [LCOrbitStorage endReadSnapshot]; }
        dispatch_async(dispatch_get_main_queue(),^{
            typeof(self) manager=weakSelf;
            if(!manager) return;
            manager.inventoryRefreshPending=NO;
            if(manager.window!=window || manager.apps!=previousApps) return;
            manager.apps=apps?:@[];
            if(manager.isOpen && manager.panel) [manager requestAppsRefresh];
        });
    });
}
// A task closing changes only the running badges/actions, not the drawer's
// glass, layout, handle, or scroll view. Update those rows in-place instead
// of tearing down the entire overlay (which caused a visible glass flash).
- (void)refreshAppsContent {
    FMBeginPreferenceSnapshot();
    @try {
    if(!self.isOpen || !self.panel || !self.appsScroll ||
       ![self.page isEqualToString:@"apps"]) return;
    UIScrollView *scroll=self.appsScroll;
    UIStackView *stack=nil;
    for(UIView *view in scroll.subviews)
        if([view isKindOfClass:UIStackView.class]) {stack=(UIStackView *)view;break;}
    if(!stack) { [self draw];return; }
    [self endScrubAnimated:NO]; // its rows are about to be replaced
    [self captureAppsScroll];
    CGFloat saved=self.appsScrollOffset;
    self.appsScrollRestorePending=YES;
    for(UIView *row in [stack.arrangedSubviews copy]) {
        [stack removeArrangedSubview:row];
        [row removeFromSuperview];
    }
    [self appPage:stack];
    if(self.appsHeaderGlass) [self buildAppHeader:self.appsHeaderGlass];
    [scroll layoutIfNeeded];
    CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height+
                          scroll.adjustedContentInset.bottom);
    [scroll setContentOffset:CGPointMake(0,MIN(MAX(0,saved),maxY)) animated:NO];
    self.appsScrollRestorePending=NO;
    } @finally { FMEndPreferenceSnapshot(); }
}
- (void)requestAppsRefresh {
    // didActivateWindow and forgetWindow may notify during one close. Merge
    // their updates into a single frame, preserving the native glass shell.
    if(self.appsRefreshScheduled) return;
    self.appsRefreshScheduled=YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.appsRefreshScheduled=NO;
        if(self.isOpen && self.panel && self.appsScroll &&
           [LCOrbitMultitask shouldShowFloatingMenu]) [self refreshAppsContent];
        else if(![LCOrbitMultitask shouldShowFloatingMenu]) [self draw];
    });
}
- (void)observeAppearanceInScene:(UIWindowScene *)scene {
    if(self.appearanceScene==scene) return;
    if(@available(iOS 17.0,*)) {
        if(self.appearanceScene && self.appearanceRegistration)
            [self.appearanceScene unregisterForTraitChanges:self.appearanceRegistration];
        __weak typeof(self) weakSelf=self;
        self.appearanceRegistration=[scene registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
            withHandler:^(id<UITraitEnvironment> environment, UITraitCollection *previous) {
                [weakSelf queueAppearanceRefresh];
            }];
    }
    self.appearanceScene=scene;
    // A new scene may have the same system style but a different inherited UI.
    self.lastSystemStyle=UIUserInterfaceStyleUnspecified;
    self.lastMenuStyle=UIUserInterfaceStyleUnspecified;
}
- (void)queueAppearanceRefresh {
    if(self.appearanceRefreshPending) return;
    self.appearanceRefreshPending=YES;
    __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) manager=weakSelf;
        if(!manager) return;
        manager.appearanceRefreshPending=NO;
        [manager refreshSystemAppearance];
    });
}
- (void)refreshSystemAppearance {
    if(!self.window) return;
    FMStyleScene=self.window.windowScene;
    UIUserInterfaceStyle style=FMSystemAppearance();
    UIUserInterfaceStyle renderedStyle=FMMenuAppearance();
    UIUserInterfaceStyle override=FMMenuOverride();
    BOOL changed=style!=self.lastSystemStyle || renderedStyle!=self.lastMenuStyle ||
        self.overlayView.overrideUserInterfaceStyle!=override;
    self.lastSystemStyle=style;
    self.lastMenuStyle=renderedStyle;
    // Never allow the Guest's inherited scene trait to recolor the module.
    // Follow System is also pinned explicitly and refreshed on appearance changes.
    self.overlayView.overrideUserInterfaceStyle=override;
    if(self.settingsWindow) {
        changed=changed || self.settingsWindow.overrideUserInterfaceStyle!=override;
        self.settingsWindow.overrideUserInterfaceStyle=override;
    }
    if(!changed) return;
    if(self.settingsWindow) [self updateSettingsContent];
    else [self draw];
    FMLog(@"system-appearance",[NSString stringWithFormat:@"screen=%ld scene=%ld menu=%ld mode=%ld",
        (long)UIScreen.mainScreen.traitCollection.userInterfaceStyle,
        (long)self.window.windowScene.traitCollection.userInterfaceStyle,
        (long)renderedStyle,(long)[HostDefaults() integerForKey:Pref(@"appearanceMode")]]);
}
- (void)cancelAppearanceCheck {
    self.appearancePollGeneration++;
    self.appearancePollScheduled=NO;
    [self rememberCurrentApp];
}
- (void)scheduleAppearanceCheck {
    if(self.appearancePollScheduled || !self.window || !self.orbitContext ||
       UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return;
    self.appearancePollScheduled=YES;
    NSUInteger generation=self.appearancePollGeneration;
    UIWindow *expectedWindow=self.window;
    __weak typeof(self) weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) manager=weakSelf;
        // Old jobs must never revive a new poll loop after disable or Scene replacement.
        if(!manager || manager.appearancePollGeneration!=generation ||
           manager.window!=expectedWindow || !manager.orbitContext) return;
        manager.appearancePollScheduled=NO;
        if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return;
        [manager refreshSystemAppearance];
        [manager scheduleAppearanceCheck];
    });
}
- (void)detachFromScene {
    [self hideWheelPreview];
    _isPanning=NO;
    [self stopDropletPull];
    _panOrb=nil;
    self.orbUpdateLine=nil;
    // v1.3.2: 与其他卸载路径（closeSettings/closePresentedSettings）对齐——
    // 断开前清掉按住状态、淡化计时和长按滚动，否则 _holdWatch 这条
    // CADisplayLink（retain self）会空转到超时，甚至场景切换后多震一次。
    [self clearOrbPress];
    [self endScrubAnimated:NO];
    [self cancelOrbFade];
    [self edgeHandleCancelFade];
    // 1.3.18.10: 呼出后自动再隐藏的计时随场景断开一并作废。
    [self orbRehideCancel];
    // 1.3.18.8: 热区独立小窗跟随场景，断开前一并收掉。
    [self removeEdgeHotspot];
    [self invalidatePendingLaunch];
    [self cancelAppearanceCheck];
    if(@available(iOS 17.0,*)) {
        if(self.appearanceScene && self.appearanceRegistration)
            [self.appearanceScene unregisterForTraitChanges:self.appearanceRegistration];
    }
    self.appearanceRegistration=nil;
    self.appearanceScene=nil;
    FMStyleScene=nil;
    UIWindow *settings=self.settingsWindow;
    UIWindow *prior=self.previousKeyWindow;
    BOOL restoreKey=settings.isKeyWindow && prior && !prior.hidden &&
        prior.windowScene==settings.windowScene &&
        settings.windowScene.activationState==UISceneActivationStateForegroundActive;
    [self.orbPreviewHost removeFromSuperview];self.orbPreviewHost=nil;self.dimensionsPreview=nil;
    self.settingsWindow=nil;
    self.settingsNavigation=nil;
    self.settingsScreen=nil;
    // The next scene/process may create a new manager instance.
    if(self.appsScroll) [self persistAppsScroll];
    self.appsScroll=nil;
    self.appsScrollRestorePending=NO;
    self.previousKeyWindow=nil;
    settings.hidden=YES;
    settings.rootViewController=nil;
    if(restoreKey) [prior makeKeyWindow];
    [self.orbitContext.overlays unmountModule:@"FloatingMenu"];
    self.overlayView=nil;
    self.window=nil;
    self.orb=nil;
    self.panel=nil;
    self.dismissLayer=nil;
    self.isOpen=NO;
}

- (void)showMessage:(NSString *)title details:(NSString *)detail {
    FMLog(@"ui-warning",title);
    UIViewController *presenter=self.settingsNavigation.topViewController ?: self.window.rootViewController;
    if(!presenter.presentedViewController) {
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [presenter presentViewController:alert animated:YES completion:nil];
    }
}
- (void)confirmTitle:(NSString*)title action:(void(^)(void))action {
    [self confirmTitle:title action:action cancellation:nil];
}
- (void)confirmTitle:(NSString *)title action:(void (^)(void))action cancellation:(void (^)(void))cancel {
    BOOL independent=BoolPref([@"override." stringByAppendingString:GuestID()],NO);
    BOOL confirm=independent?BoolPref(AppPref(),BoolPref(@"confirm",YES)):BoolPref(@"confirm",YES);
    if(!confirm) {action();return;}
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title
        message:([LCOrbitMultitask isEnabled] && ![title containsString:@"SideStore"])?
            @"将打开或切回目标任务，其他任务继续保留。":@"经典单任务切换会结束当前 App 的内存状态；请先保存进度。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a){if(cancel)cancel();}]];
    [alert addAction:[UIAlertAction actionWithTitle:@"继续" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){action();}]];
    UIViewController *presenter=self.window.rootViewController;
    if(presenter&&!presenter.presentedViewController)
        [presenter presentViewController:alert animated:YES completion:nil];
    else if(cancel)cancel();
}
- (void)restart {
    if(FMHostUI()) return;
    for(NSDictionary *app in self.apps) {
        if([LCOrbitGuestService isCurrentGuest:app]) {
            NSDictionary *target=app;
            [self confirmTitle:@"重新启动当前 App？" action:^{
                [self launchApp:target];
            }];
            return;
        }
    }
}

@end

