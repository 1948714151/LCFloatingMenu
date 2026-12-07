// FMManager+Orb.m — 水滴把手（微珠）：绘制、玻璃层、边缘热区、待机淡出与唤醒、把手预览。
// 纯搬家文件：方法体与 1.0.94 完全一致，实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

// ---------------------------------------------------------------------------
// 1.3.18.8: 边缘热区独立小窗。LC 单进程多任务（per-app-viewport-v6）下 guest
// 的布局风暴反复改写 overlay 窗的根视图与模块层，1.3.18.7 以前热区是 overlay
// 层的子视图，跟着层挨挤：重装间隙里层可能仍是竖屏旧尺寸，热区被层边界裁
// 掉，触摸永远到不了（日志里几十次边缘点/拉无事件就是这么来的）。独立小窗
// 不参与 overlay 层布局，frame 直接取场景宿主窗——只要它在屏幕上热区就一定
// 可点。窗口只认自己身上的手势视图，其余区域全部穿透回下层窗口；触摸通知
// 仍由下层的 overlay 窗（LCOrbitScreenTouchedNotification）照常发出。
@interface FMEdgeHotspotWindow : UIWindow @end
@implementation FMEdgeHotspotWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *target=[super hitTest:point withEvent:event];
    return target==self||target==self.rootViewController.view?nil:target;
}
@end

@implementation FMManager (Orb)

- (CGFloat)orbWidth { return FMHandleFrameSize(FMOrbHandleMetrics(FMOrbHandleIsCapsule())).width; }
- (CGFloat)orbHeight { return FMHandleFrameSize(FMOrbHandleMetrics(FMOrbHandleIsCapsule())).height; }
- (CGRect)orbFrame {
    CGRect b=self.window.bounds;
    CGFloat w=self.orbWidth,h=self.orbHeight;
    CGFloat x=self.left?0:b.size.width-w;
    CGFloat top=MAX(25,self.window.safeAreaInsets.top+6);
    CGFloat bottom=MAX(24,self.window.safeAreaInsets.bottom+8);
    CGFloat latest=b.size.height-h-bottom;
    CGFloat y=latest<top?MAX(0,(b.size.height-h)*.5):Clamp(b.size.height*self.orbY-h*.5,top,latest);
    return CGRectMake(x,y,w,h);
}
// One native glass shell owns the foreground via contentView. Rows and tools
// use ordinary fills, avoiding nested refraction behind small text and symbols.
- (UIView *)glass:(CGRect)frame radius:(CGFloat)radius strong:(BOOL)strong {
    UIView *surface=[[UIView alloc] initWithFrame:frame];
    // A Guest can force Light globally. Pin the glass subtree's UIKit traits
    // to our selected theme instead of trusting the parent window or scene.
    surface.overrideUserInterfaceStyle=FMMenuOverride();
    surface.backgroundColor=UIColor.clearColor;
    surface.layer.cornerRadius=radius;
    surface.clipsToBounds=YES;
    UIVisualEffect *effect=nil;
    BOOL nativeGlass=NO;
    BOOL clear=FMClearGlassEnabled();
    if(@available(iOS 26.0,*)) {
        // Resolve native UIKit glass at runtime: macOS 15 GitHub runners ship
        // an older iOS SDK without UIGlassEffect declarations. This retains
        // native glass on iOS 26+ without requiring its compile-time headers.
        Class glassClass=NSClassFromString(@"UIGlassEffect");
        SEL factory=NSSelectorFromString(@"effectWithStyle:");
        if(glassClass && [glassClass respondsToSelector:factory]) {
            // UIGlassEffectStyleRegular=0, UIGlassEffectStyleClear=1.
            NSInteger style=clear?1:0;
            id glassEffect=((id(*)(id,SEL,NSInteger))objc_msgSend)(glassClass,factory,style);
            if([glassEffect isKindOfClass:UIVisualEffect.class]) {
                SEL setInteractive=NSSelectorFromString(@"setInteractive:");
                if([glassEffect respondsToSelector:setInteractive])
                    ((void(*)(id,SEL,BOOL))objc_msgSend)(glassEffect,setInteractive,!strong);
                SEL setTint=NSSelectorFromString(@"setTintColor:");
                if([glassEffect respondsToSelector:setTint]) {
                    UIColor *tintBase=clear?FMAccent():FMThemeColor(FMColorGlass);
                    CGFloat strength=clear?FMClearGlassTintStrength():FMGlassTintStrength();
                    UIColor *tint=[tintBase colorWithAlphaComponent:strength];
                    ((void(*)(id,SEL,id))objc_msgSend)(glassEffect,setTint,tint);
                }
                effect=(UIVisualEffect *)glassEffect;
                nativeGlass=YES;
            }
        }
    }
    if(!effect) {
        BOOL dark=FMMenuDark();
        UIBlurEffectStyle style=strong?
            (dark?UIBlurEffectStyleSystemMaterialDark:UIBlurEffectStyleSystemMaterialLight):
            (dark?UIBlurEffectStyleSystemThinMaterialDark:UIBlurEffectStyleSystemThinMaterialLight);
        effect=[UIBlurEffect effectWithStyle:style];
    }
    if(nativeGlass && clear && UIAccessibilityIsReduceTransparencyEnabled()) {
        // Accessibility is the only case for a whole-surface backing.
        // The normal Clear path must not sample a mostly opaque flat panel.
        UIView *backing=[[UIView alloc] initWithFrame:surface.bounds];
        backing.backgroundColor=[FMThemeColor(FMColorSurface) colorWithAlphaComponent:.94];
        backing.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        backing.userInteractionEnabled=NO;
        [surface addSubview:backing];
    }
    UIVisualEffectView *material=[[UIVisualEffectView alloc] initWithEffect:effect];
    material.overrideUserInterfaceStyle=FMMenuOverride();
    material.frame=surface.bounds;
    material.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    material.userInteractionEnabled=YES;
    [surface addSubview:material];
    if(nativeGlass && !strong && FMMenuDark()) {
        // iOS 26+ glass adapts optically to the background even when the
        // effect view has a Dark trait. In a forced-Light Guest its thin bead
        // consequently becomes nearly white while the expanded menu is dark.
        // Tint only the collapsed bead's glass content, keeping real system
        // refraction underneath and preserving both expanded and Light modes.
        UIView *nightBacking=[[UIView alloc] initWithFrame:material.contentView.bounds];
        nightBacking.tag=9217; // Runtime contrast regression identifier.
        nightBacking.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        nightBacking.backgroundColor=[FMThemeColor(FMColorBackground) colorWithAlphaComponent:.68];
        nightBacking.userInteractionEnabled=NO;
        [material.contentView addSubview:nightBacking];
    }
    // Regular glass adapts to the sampled background on iOS 26+.
    // A dark drawer over a light host/guest used the same weak backing as
    // daytime, so the light application could visibly wash through it.
    // Keep daytime and the explicit Clear setting's lighter treatment intact.
    //
    // 精简模式保持原样：窄抽屉里那层不透明的夜间底把磨砂压成了实心色块，
    // 拖拽时尤其明显。这一档只做宿主界面原有的轻微底衬。
    BOOL compactDrawer=BoolPref(@"compactMode",NO);
    BOOL wantsBacking=strong && (FMHostUI() || (nativeGlass && FMMenuDark() && !compactDrawer));
    if(wantsBacking) {
        UIView *backing=[[UIView alloc] initWithFrame:material.contentView.bounds];
        backing.tag=9231; // Material backing, not content: the drawer morph leaves it alone.
        backing.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        BOOL night=FMMenuDark() && !compactDrawer;
        UIColor *base=night?FMThemeColor(FMColorBackground):FMThemeColor(FMColorSurface);
        CGFloat opacity=night?(clear?.56:.74):(clear?.42:.26);
        backing.backgroundColor=[base colorWithAlphaComponent:opacity];
        backing.userInteractionEnabled=NO;
        [material.contentView addSubview:backing];
    }
    if(!nativeGlass) {
        // Only older iOS receives the limited compatibility approximation.
        UIView *scrim=[[UIView alloc] initWithFrame:surface.bounds];
        scrim.tag=9231;
        scrim.backgroundColor=[FMThemeColor(FMColorGlass) colorWithAlphaComponent:
            strong?(FMMenuDark()?.25:.34):.10];
        scrim.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        scrim.userInteractionEnabled=NO;
        [material.contentView addSubview:scrim];
        surface.layer.borderWidth=.6;
        surface.layer.borderColor=[FMThemeColor(FMColorBorder) colorWithAlphaComponent:.32].CGColor;
    }
    return surface;
}
- (void)applyOrbUpdateIndicator {
    UIView *line=self.orbUpdateLine;
    if(!line) return;
    BOOL bluePulse=BoolPref(@"blueBreathingLight",NO);

    [line.layer removeAnimationForKey:@"fm.update.red-breath"];
    if(bluePulse) {
        if(self.orbFaded) {
            FMApplyOrbLineRest(line);
            line.alpha=1;
        } else {
            FMApplyOrbLineAnimation(line, NO, YES);
            if(!self.isOpen && BoolPref(@"idleFade",YES)) [self scheduleOrbFade];
        }
    } else {
        FMApplyOrbLineRest(line);
        line.alpha=1;
        if(!self.isOpen && BoolPref(@"idleFade",YES)) [self scheduleOrbFade];
    }
}

- (void)scheduleOrbFade {
    [self.orbFadeTimer invalidate];
    if(!BoolPref(@"idleFade",YES)) return;
    if(self.isOpen || !self.orb) return;
    __weak typeof(self) weakSelf=self;
    self.orbFadeTimer=[NSTimer scheduledTimerWithTimeInterval:FMOrbStyleValue(@"fadeDelay") repeats:NO block:^(NSTimer * _Nonnull timer) {
        [weakSelf fadeOrb];
    }];
}
- (void)cancelOrbFade {
    [self.orbFadeTimer invalidate];
    self.orbFadeTimer=nil;
}
- (void)fadeOrb {
    if(_morphActive || self.isOpen || !self.orb || self.orbFaded) return;
    self.orbFaded=YES;
    if(self.orbUpdateLine) {
        [self.orbUpdateLine.layer removeAnimationForKey:@"fm.update.red-breath"];
        FMApplyOrbLineRest(self.orbUpdateLine);
        self.orbUpdateLine.alpha=1;
    }
    [UIView animateWithDuration:0.45 delay:0 options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionAllowUserInteraction animations:^{
        self.orb.alpha=FMOrbStyleValue(@"fadedOpacity");
    } completion:nil];
}
- (void)screenTouched {
    // A touch anywhere on the screen only brings a faded bead back into view. It
    // must never start the press clock: the settings page, the panel and every
    // tap elsewhere on screen raise this notification too, and treating those as
    // a hold made the bead buzz over and over while the settings page was open.
    // v1.3.1: 侧滑轮盘模式下 orb 不存在——任何触摸唤醒淡化中的把手并重排计时。
    if(!self.orb) {
        if(self.settingsScreen || self.settingsWindow || self.isOpen) return;
        [self edgeHandleCancelFade];
        [self edgeHandleWake];
        [self edgeHandleScheduleFade];
        return;
    }
    if(self.settingsScreen || self.settingsWindow || self.isOpen || _morphActive) return;
    [self cancelOrbFade];
    BOOL wasFaded = self.orbFaded || self.orb.alpha < (self.orbNormalAlpha?:0.72) - 0.05;
    if(wasFaded) {
        self.orbFaded=NO;
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionAllowUserInteraction animations:^{
            self.orb.alpha=self.orbNormalAlpha?:0.72;
        } completion:nil];
        [self applyOrbUpdateIndicator];
        if(BoolPref(@"idleFade",YES)) [self scheduleOrbFade];
    }
}
- (void)wakeOrb {
    // While the settings page is up the bead sits behind it: a stray touch must not
    // arm a hold that would buzz on top of the settings.
    if(self.settingsScreen || self.settingsWindow) return;
    // Touch-down on the bead. The press clock starts here because the long press
    // recognizers never fired on device.
    // A touch-down that arrives while a press is still being held is the same
    // press — the button gets rebuilt under the finger, and starting the clock
    // again would buzz a second time and make the release look like a quick tap.
    // 1.1.3: the guard is the _orbTouching flag, which every release path clears.
    // The old bare five-second window also caught a *new* tap that followed a
    // swipe: that tap got no clock and no buzz, and the press time left over from
    // the swipe read as a hold on release, so a quick tap opened the settings.
    // The window stays only as a fallback for a release that was never reported.
    NSTimeInterval sincePress=_orbTouchAt>0 ? CACurrentMediaTime()-_orbTouchAt : -1;
    if(_orbTouching && sincePress>=0 && sincePress<5.0) {
        FMLog(@"gesture",[NSString stringWithFormat:@"hold-dup-touch %.2fs",sincePress]);
        return;
    }
    _orbTouchAt=CACurrentMediaTime();
    _pressGeneration++;
    _holdReady=NO;
    _orbTouching=YES;
    // 1.1.4 diagnostics: how long the system took to hand this touch to the app.
    CFTimeInterval physical=((FMHitButton *)self.orb).fmTouchBeganAt;
    _holdDownAt=physical>0 ? physical : _orbTouchAt;
    FMLog(@"gesture",[NSString stringWithFormat:@"hold-down lag=%.3fs",_orbTouchAt-_holdDownAt]);
    // Reset the swipe bookkeeping with every new touch. These fields are normally
    // cleared when a pan begins, but a plain tap never begins one — so the
    // distances left behind by the previous swipe (often a long sideways pull into
    // the wheel) stayed on record and immediately cancelled this hold.
    _panMaxInwardDist=0;
    _panMaxVerticalDist=0;
    _panIsRepositioning=NO;
    _panIsEdgeSwipe=NO;
    _panPending=NO;
    // A bead that is on screen is always pressable; a panel or drawer that had
    // opened first would have taken the bead away.
    if(!self.orb) return;
    [self cancelOrbFade];
    BOOL wasFaded = self.orbFaded || self.orb.alpha < (self.orbNormalAlpha?:0.72) - 0.05;
    if(wasFaded) {
        self.orbFaded=NO;
        [UIView animateWithDuration:0.20 delay:0 options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionAllowUserInteraction animations:^{
            self.orb.alpha=self.orbNormalAlpha?:0.72;
        } completion:nil];
        [self applyOrbUpdateIndicator];
    }
    if(BoolPref(@"idleFade",YES)) {
        [self scheduleOrbFade];
    }
    // A one-shot timer proved unreliable here: it could be cancelled, or never run,
    // while the finger rested on the bead. A display link ticks every frame instead,
    // so the hold is measured against the clock rather than against a queued block.
    [self startHoldWatch];
}
- (void)startHoldWatch {
    [_holdWatch invalidate];
    _holdWatch=[CADisplayLink displayLinkWithTarget:self selector:@selector(tickHoldWatch)];
    // Common modes keeps it ticking while the finger is down (tracking mode).
    [_holdWatch addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)stopHoldWatch {
    [_holdWatch invalidate];
    _holdWatch=nil;
}
// 1.1.3: one place that ends a press on the bead. Called from every release
// path: the button's own touch-up (toggle), the pan's release or cancel, and
// the settings page opening. Before, a swipe (wheel, move, drawer pull) left
// the press time on record, and the next tap within five seconds was taken as
// the same press: no clock, no buzz, and the stale time then read as a hold on
// release and opened the settings.
- (void)clearOrbPress {
    _orbTouchAt=0;
    _holdReady=NO;
    _orbTouching=NO;
    _holdDownAt=0;
    _holdBuzzAt=0;
    [self stopHoldWatch];
}
- (void)tickHoldWatch {
    if(_orbTouchAt<=0) { [self stopHoldWatch]; return; }
    if(_wheelActive) { FMLog(@"gesture",@"hold-cancel-wheel"); [self stopHoldWatch]; return; }
    if(_panIsEdgeSwipe) { FMLog(@"gesture",@"hold-cancel-swipe"); [self stopHoldWatch]; return; }
    if(_panIsRepositioning && _panMaxVerticalDist>=40) {
        FMLog(@"gesture",@"hold-cancel-drag"); [self stopHoldWatch]; return;
    }
    if(fabs((double)_panMaxInwardDist)>=40) { FMLog(@"gesture",@"hold-cancel-pull"); [self stopHoldWatch]; return; }
    if(_holdReady) { [self stopHoldWatch]; return; }
    NSTimeInterval held=CACurrentMediaTime()-_orbTouchAt;
    if(held<FMHoldOpenSeconds()) return;
    // Long enough under the finger: buzz now, open the page on release.
    _holdReady=YES;
    _holdBuzzAt=CACurrentMediaTime();
    FMLog(@"gesture",[NSString stringWithFormat:@"hold-buzz %.2fs",held]);
    FMHaptic(UIImpactFeedbackStyleHeavy,.9);
    [self stopHoldWatch];
}

- (void)drawOrb {
    // v1.3.1: 切换手势选了侧滑轮盘时微珠不存在——把手顶班，直连的调用点
    // （挪位收尾、面板关闭等）也就不必各自判模式。
    if([self switchGestureIndex]==2) {
        [self drawEdgeHandle];
        return;
    }
    if(_isPanning || _morphActive) return;
    [self cancelOrbFade];
    for(UIView *sub in [self.overlayView.subviews copy]) {
        if([sub isKindOfClass:[FMHitButton class]] || sub.tag==9200 || sub==self.orb) {
            [sub removeFromSuperview];
        }
    }
    self.orb=nil;
    CGRect f=[self orbFrame];
    FMHitButton *button=[FMHitButton buttonWithType:UIButtonTypeCustom];
    button.tag=9200;
    button.docksLeft=self.left;
    button.frame=f;
    button.layer.shadowColor=FMAccent().CGColor;
    button.layer.shadowOpacity=.24;button.layer.shadowRadius=6;
    button.layer.shadowOffset=CGSizeMake(0,1);
    FMAddOrbBackdrop(button,self.left);
    UIView *bead=[self glass:button.bounds radius:f.size.width*.5 strong:NO];
    FMApplySideNotch(bead,button.layer,self.left,YES,YES);
    FMAddOrbCapsule(bead,self.left);
    for(CALayer *layer in bead.layer.sublayers)
        if([layer isKindOfClass:CAShapeLayer.class]) layer.name=@"fm.orb.rim";
    bead.userInteractionEnabled=NO;
    bead.tag=9202;
    [button addSubview:bead];
    UIView *line=FMOrbLine(button.bounds, self.left);
    [bead addSubview:line];
    self.orbUpdateLine=line;
    if(BoolPref(@"blueBreathingLight",NO)) FMApplyOrbLineAnimation(line, NO, YES);
    CGFloat alpha=BoolPref([@"override." stringByAppendingString:GuestID()],NO)?
        FloatPref([@"appAlpha." stringByAppendingString:GuestID()],FloatPref(@"idleAlpha",.72)):
        FloatPref(@"idleAlpha",.72);
    self.orbNormalAlpha=Clamp(alpha,.25,1);
    self.orbFaded=NO;
    button.alpha=self.isOpen?0:self.orbNormalAlpha;
    button.userInteractionEnabled=!self.isOpen;
    button.accessibilityElementsHidden=self.isOpen;
    button.accessibilityLabel=@"LC 悬浮菜单";
    button.accessibilityHint=@"轻触展开，拖动移动，长按进入菜单设置";
    button.accessibilityTraits=UIAccessibilityTraitButton;
    [button addTarget:self action:@selector(wakeOrb) forControlEvents:UIControlEventTouchDown];
    if(BoolPref([@"override." stringByAppendingString:GuestID()],NO) &&
       BoolPref([@"doubleTap." stringByAppendingString:GuestID()],NO)) {
        UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggle)];
        tap.numberOfTapsRequired=2;[button addGestureRecognizer:tap];
    } else [button addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    // No long-press recognizers here: on device they never fired reliably. The
    // hold that opens settings is timed from the button's own touch-down
    // instead, which always arrives.
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    // A press that never moves must still reach the button as a tap; once the
    // pan really begins it cancels the touch, so a swipe can never double as a
    // tap that opens the switcher.
    pan.cancelsTouchesInView = YES;
    [button addGestureRecognizer:pan];
    [self.overlayView addSubview:button];
    self.orb=button;
    [self applyOrbUpdateIndicator];
}
// A parked bead leaves a 36-point transparent strip covering the FULL edge it
// was docked to. 1.3.18.4 three root-cause fixes for the dead landscape reveal:
// ① LC's forced landscape is a fake rotation (windows are frame-hacked, the
//    overlay layer may still hold portrait bounds) — a hotspot laid out in
//    window coordinates landed OUTSIDE the layer and could never be touched
//    (the real reason every fix since 1.3.18.1 failed on device). The layer is
//    now synced to the window size before the strip is placed.
// ② The strip covers the whole edge height, so wherever the bead/handle was
//    parked, any tap or pull on that edge hits it.
// ③ The inward reveal uses a pan recognizer (horizontal-dominant, >=14pt
//    inward) instead of a swipe — diagonal pulls count too.
// ④ Gated by BOTH toggles since 1.3.18.6: hideOrbLandscape (landscape hiding
//    itself) AND its sub-toggle edgeRevealOnHide (reveal strip). Sub-toggle off
//    = fully hidden in landscape, only rotating back to portrait restores.
// ⑤ 1.3.18.8: the strip moved from the overlay layer into its own UIWindow
//    (FMEdgeHotspotWindow) so guest layout churn can no longer shrink or clip
//    it; the window frame follows the scene's Normal-level host window.
- (void)installEdgeHotspot {
    if(!self.window || !self.overlayView) return;
    if(!BoolPref(@"hideOrbLandscape",YES) || !BoolPref(@"edgeRevealOnHide",YES)) return;
    // 设置页在上时绝不装：热区窗比 overlay 高一级，会压住内嵌设置页的边缘。
    // 关页路径（closePresentedSettings/closeSettings→draw）会重新装上。
    if(self.settingsScreen || self.settingsWindow) { [self removeEdgeHotspot]; return; }
    [self syncOverlayLayerToWindow];
    CGRect windowBounds=self.window.bounds;
    BOOL handleMode=[self switchGestureIndex]==2;
    BOOL left=handleMode?[self edgeHandleLeft]:BoolPref(@"onLeft",NO);
    CGFloat width=36;
    CGFloat x=left?0:CGRectGetWidth(windowBounds)-width;
    CGRect frame=CGRectMake(x,0,width,CGRectGetHeight(windowBounds));
    // 参考宿主窗：与 LCOrbitTaskSwitcher.installBackdrop 同一判定（Normal 级、
    // 可见、有根视图）。guest 内=装饰宿主窗，LC 主界面=LC 主窗；拿不到回落
    // overlay 窗自身。参考窗与 overlay 窗尺寸发散时单独记一条（诊断挤层）。
    UIWindowScene *scene=self.window.windowScene;
    UIWindow *refWindow=nil;
    if(scene) for(UIWindow *candidate in scene.windows)
        if(candidate.windowLevel==UIWindowLevelNormal && !candidate.hidden &&
           candidate.rootViewController.view) { refWindow=candidate; break; }
    CGRect refBounds=refWindow?refWindow.bounds:windowBounds;
    if(!CGRectEqualToRect(refBounds,windowBounds))
        FMLog(@"orb-reveal",[NSString stringWithFormat:@"hotspot-ref-diverge ref %.0fx%.0f overlay %.0fx%.0f",
            CGRectGetWidth(refBounds),CGRectGetHeight(refBounds),
            CGRectGetWidth(windowBounds),CGRectGetHeight(windowBounds)]);
    // 跨场景或参考尺寸变了就整个重建；同一场景只更新热区条 frame（反复 draw
    // 不再反复建窗）。
    if(_edgeHotspotWin && (_edgeHotspotWin.windowScene!=scene ||
       !CGSizeEqualToSize(_edgeHotspotWin.bounds.size,refBounds.size)))
        [self removeEdgeHotspot];
    if(!_edgeHotspotWin) {
        FMEdgeHotspotWindow *win=scene?[[FMEdgeHotspotWindow alloc] initWithWindowScene:scene]:[FMEdgeHotspotWindow new];
        UIWindow *frameSource=refWindow?:self.window;
        win.frame=CGRectMake(CGRectGetMinX(frameSource.frame),CGRectGetMinY(frameSource.frame),
            CGRectGetWidth(refBounds),CGRectGetHeight(refBounds));
        win.windowLevel=self.window.windowLevel+1;
        win.backgroundColor=UIColor.clearColor;
        win.userInteractionEnabled=YES;
        win.hidden=NO;
        UIView *hot=[[UIView alloc] initWithFrame:frame];
        // Completely invisible: a parked bead leaves nothing on screen. The strip
        // is still there to be tapped, so one touch on that edge brings the bead back.
        hot.backgroundColor=UIColor.clearColor;
        hot.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        hot.accessibilityLabel=@"呼出微珠";
        UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self
            action:@selector(revealOrbFromHotspot)];
        tap.numberOfTapsRequired=1;
        [hot addGestureRecognizer:tap];
        UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self
            action:@selector(edgeHotspotPan:)];
        [hot addGestureRecognizer:pan];
        [win addSubview:hot];
        _edgeHotspotWin=win;
        _edgeHotspot=hot;
    } else {
        _edgeHotspot.frame=frame;
    }
    FMLog(@"orb-reveal",[NSString stringWithFormat:@"hotspot %@ screen %.0fx%.0f ref %.0fx%.0f overlay-layer %.0fx%.0f strip %.0f,%.0f %.0fx%.0f win-level %.0f",
        left?@"left":@"right",
        CGRectGetWidth(windowBounds),CGRectGetHeight(windowBounds),
        CGRectGetWidth(refBounds),CGRectGetHeight(refBounds),
        CGRectGetWidth(self.overlayView.bounds),CGRectGetHeight(self.overlayView.bounds),
        frame.origin.x,frame.origin.y,CGRectGetWidth(frame),CGRectGetHeight(frame),
        _edgeHotspotWin.windowLevel]);
}
// 侧拉呼出：拖动方向水平占优且朝屏幕内超过 14 点即触发（斜着拉也认）。
- (void)edgeHotspotPan:(UIPanGestureRecognizer *)g {
    if(g.state!=UIGestureRecognizerStateChanged) return;
    CGPoint t=[g translationInView:g.view];
    BOOL left=CGRectGetMinX(g.view.frame)<1;
    CGFloat inward=left?t.x:-t.x;
    if(fabs(t.x)>fabs(t.y) && inward>=14) [self revealOrbFromHotspot];
}
- (void)removeEdgeHotspot {
    [_edgeHotspot removeFromSuperview];
    _edgeHotspot=nil;
    // 独立小窗整个收掉：hidden 窗不参与 hitTest，置 nil 让它彻底离开场景。
    _edgeHotspotWin.hidden=YES;
    _edgeHotspotWin=nil;
}
// 1.3.18.4: LC 的强制横屏是「假旋转」——窗口 frame 被直接改成横屏尺寸，但
// 悬浮层的根视图可能还保持竖屏 bounds（updateFrame 会把层摆回根视图尺寸）。
// 层比窗口小，按窗口坐标摆的子视图（热区/抽屉/把手）就落到层外：不可见、
// hitTest 也被层边界裁掉——这正是横屏呼出热区一直收不到触摸的真正原因。
// 每次布局都把层纠回窗口尺寸（竖屏时两者相等，无操作）。
- (void)syncOverlayLayerToWindow {
    if(!self.window || !self.overlayView) return;
    CGSize windowSize=self.window.bounds.size;
    if(!isfinite(windowSize.width) || !isfinite(windowSize.height) ||
       windowSize.width<=0 || windowSize.height<=0) return;
    if(!CGSizeEqualToSize(self.overlayView.bounds.size,windowSize))
        self.overlayView.frame=self.window.bounds;
}
- (void)revealOrbFromHotspot {
    if(BoolPref(@"orbHidden",NO)) SetPref(@"orbHidden",@NO);
    _orbPokedInLandscape=YES;
    [self removeEdgeHotspot];
    // 呼出的微珠仍住在 overlay 层里；层若刚被挤歪，先纠回窗口尺寸再画，
    // 否则珠子会出现在错误位置。
    [self syncOverlayLayerToWindow];
    [self draw];
    FMHaptic(UIImpactFeedbackStyleLight,.4);
    FMLog(@"orb-reveal",@"edge-hotspot");
}
- (UIView *)orbPreviewWithFrame:(CGRect)frame left:(BOOL)left {
    CGFloat w=frame.size.width,h=frame.size.height;
    UIView *body=[[UIView alloc] initWithFrame:frame];
    body.tag=9211;body.userInteractionEnabled=NO;
    FMAddOrbBackdrop(body,left);
    UIView *glass=[self glass:body.bounds radius:w*.5 strong:NO];
    // The same accent shadow the real bead casts (the outline sets the shadow path).
    body.layer.shadowColor=FMAccent().CGColor;
    body.layer.shadowOpacity=.24;body.layer.shadowRadius=6;
    body.layer.shadowOffset=CGSizeMake(0,1);
    FMApplySideNotch(glass,body.layer,left,YES,YES);
    FMAddOrbCapsule(glass,left);
    [body addSubview:glass];
    UIView *line=FMOrbLine(body.bounds, left);
    [glass addSubview:line];
    if(BoolPref(@"blueBreathingLight",NO)) FMApplyOrbLineAnimation(line, NO, YES);
    CGFloat alpha=BoolPref([@"override." stringByAppendingString:GuestID()],NO)?
        FloatPref([@"appAlpha." stringByAppendingString:GuestID()],FloatPref(@"idleAlpha",.72)):
        FloatPref(@"idleAlpha",.72);
    body.alpha=Clamp(alpha,.25,1);
    return body;
}
- (void)refreshOrbPreview {
    UIView *host=self.orbPreviewHost;if(!host) return;
    host.hidden=self.dimensionsPreview!=nil;
    if(host.hidden) return;
    if(self.settingsWindow) host.frame=self.settingsWindow.bounds;
    for(UIView *view in [host.subviews copy]) [view removeFromSuperview];
    CGFloat w=self.orbWidth,h=self.orbHeight;
    CGFloat position=Clamp(FloatPref(@"orbY",self.orbY>0?self.orbY:.5),.1,.9);
    CGFloat y=Clamp(host.bounds.size.height*position-h*.5,0,MAX(0,host.bounds.size.height-h));
    BOOL left=BoolPref(@"onLeft",self.left);
    [host addSubview:[self orbPreviewWithFrame:CGRectMake(left?0:host.bounds.size.width-w,y,w,h) left:left]];
}

@end

