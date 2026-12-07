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
    // 1.3.18.10 诊断：guest 死区里的决定性证据——UIKit 到底有没有来问这个窗。
    // 节流 0.5 秒。有问有答却没呼出 = 触摸在递送层被截走；整段没日志 = 窗口
    // 压根不在命中列表里（未注册/被隐藏/别的 scene 的窗压住）。
    UIView *target=[super hitTest:point withEvent:event];
    static CFTimeInterval sLastProbeAt=0;
    CFTimeInterval now=CACurrentMediaTime();
    if(event && event.type==UIEventTypeTouches && now-sLastProbeAt>=0.5) {
        sLastProbeAt=now;
        FMLog(@"orb-reveal",[NSString stringWithFormat:@"hot-probe %.0f,%.0f -> %@",
            point.x,point.y,target?NSStringFromClass(target.class):@"nil"]);
    }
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
    // 1.3.18.10: 微珠上有交互收尾 = 有操作，自动再隐藏计时重新起跑。
    [self orbRehideSchedule];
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
// The parked bead/handle leaves an invisible reveal hotspot. 1.3.18.4 root
// causes (fake-rotation layer sync, full-edge strip, inward pan) and the
// 1.3.18.6 double toggle gate still apply. 1.3.18.8 moved the strip into its
// own UIWindow so guest layout churn cannot shrink or clip it. 1.3.18.9:
// ⑥ the hotspot follows the HANDLE's shape and parked position instead of
//    covering the whole edge — edge-mounted app sidebars are no longer shadowed;
// ⑦ dynamic level: guest apps bring their own UIWindows (brightness/menu
//    overlays) that shadowed the fixed level 76 — the window now sits one
//    level above the highest non-plugin window (floor: overlay+1, cap:
//    alert-1), and the whole scene window stack is logged on change.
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
    // 热区跟把手同形同位（v1.3.18.9）：侧滑轮盘=把手的命中区（60 宽 × 可视
    // 高+24，与 drawEdgeHandle 同一算法，改把手命中区时两边要同步改），摆在
    // 把手的停靠点上，呼出的把手正好出现在手指下面；微珠=珠子位置四周放宽
    // 14 点方便点中。
    CGRect frame;
    if(handleMode) {
        FMHandleMetrics hm=FMHandleMetricsFor(
            Clamp(FMHandleFloat(self.window,@"edgeHandleReach",22),14,34),
            Clamp(FMHandleFloat(self.window,@"edgeHandleLength",56),40,120),
            FMOrbStyleValue(@"orbSoftness"),FMOrbHandleIsCapsule(),
            FMOrbStyleValue(@"orbCapsuleCorner"));
        CGFloat hitH=MAX(FMEdgeHandleHitHeight,FMHandleFrameSize(hm).height+24);
        CGPoint center=[self edgeHandleCenter];
        frame=CGRectMake(center.x-FMEdgeHandleHitWidth*.5,center.y-hitH*.5,
            FMEdgeHandleHitWidth,hitH);
    } else {
        frame=CGRectInset([self orbFrame],-14,-14);
    }
    frame=CGRectIntersection(frame,windowBounds);
    // 参考宿主窗（仅诊断用）：与 overlay 窗尺寸发散时单独记一条（1.3.18.8 的
    // 挤层诊断保留）。1.3.18.10 起热区窗的几何改跟 scene.coordinateSpace.bounds
    // ——和 overlay 窗同一个来源（LCOrbitOverlayManager.updateFrame 就是拿它摆
    // 窗的，guest 假旋转里永远正确）；不再抄主窗 frame。1.3.18.9 日志实锤：
    // guest 里主窗会翻成竖屏 (0,-502,430x932)，抄它的窗整窗落屏幕外，条带
    // (872,155) 被裁掉。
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
    CGRect sceneBounds=scene?scene.coordinateSpace.bounds:windowBounds;
    if(!isfinite(sceneBounds.size.width) || !isfinite(sceneBounds.size.height) ||
       sceneBounds.size.width<=0 || sceneBounds.size.height<=0) sceneBounds=windowBounds;
    // 动态层高（v1.3.18.9）：guest 里宿主 app 会自带 UIWindow 浮窗（番茄的
    // 亮度/菜单类），固定 76 层被它们压住——LC 主界面没有这些窗，所以呼出
    // 只在主界面成功。扫场景可见窗取本插件之外的最高层 +1：下限 overlay+1，
    // 封顶系统警告级-1。窗口栈同时记进日志（签名变化才记），仍有漏网的窗
    // 时日志直接暴露它是谁。
    NSInteger guestTop=UIWindowLevelNormal;
    NSMutableString *stack=[NSMutableString stringWithString:@"["];
    if(scene) for(UIWindow *w in scene.windows) {
        if(w.hidden) continue;
        NSString *cls=NSStringFromClass(w.class);
        BOOL ours=[cls hasPrefix:@"LCOrbit"]||[cls hasPrefix:@"FM"];
        if(!ours && w.windowLevel>guestTop) guestTop=w.windowLevel;
        [stack appendFormat:@"%@%@(%.0f|%.0f,%.0f,%.0fx%.0f)%@%@ ",
            stack.length>1?@"":@"",cls,w.windowLevel,
            w.frame.origin.x,w.frame.origin.y,w.frame.size.width,w.frame.size.height,
            w.isKeyWindow?@"K":@"",ours?@"*":@""];
    }
    [stack appendString:@"]"];
    NSInteger want=MAX(guestTop+1,(NSInteger)(self.window.windowLevel+1));
    want=MIN(want,(NSInteger)UIWindowLevelAlert-1);
    static NSString *sLastWinStack=nil;
    if(![stack isEqualToString:sLastWinStack]) {
        sLastWinStack=[stack copy];
        FMLog(@"orb-reveal",[NSString stringWithFormat:@"hotspot-win-stack guest-top %ld want %ld %@",
            (long)guestTop,(long)want,stack]);
    }
    // 跨场景才整个重建；同一场景只同步几何与层级（1.3.18.10 起每次 install
    // 都把窗 frame 拉回 sceneBounds 并重断言可见，防止外界藏窗/翻帧后永久装死）。
    if(_edgeHotspotWin && _edgeHotspotWin.windowScene!=scene)
        [self removeEdgeHotspot];
    if(!_edgeHotspotWin) {
        FMEdgeHotspotWindow *win=scene?[[FMEdgeHotspotWindow alloc] initWithWindowScene:scene]:[FMEdgeHotspotWindow new];
        // 1.3.18.10: 补 rootViewController——overlay 窗（LCOrbitPassThroughWindow）
        // 有，全场景可收触摸；热区窗没有，是两者唯一的结构差异。补齐同构，
        // hitTest 里 rootViewController.view 的穿透分支顺带生效。
        win.rootViewController=[UIViewController new];
        win.frame=sceneBounds;
        win.windowLevel=want;
        win.backgroundColor=UIColor.clearColor;
        win.userInteractionEnabled=YES;
        win.hidden=NO;
        UIView *hot=[[UIView alloc] initWithFrame:frame];
        // Completely invisible: a parked bead leaves nothing on screen. The
        // handle-shaped region is still there to be tapped, so one touch brings
        // the bead back. No autoresizing: the frame is recomputed on every
        // install and the window rebuilds on size changes.
        hot.backgroundColor=UIColor.clearColor;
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
        if(_edgeHotspotWin.windowLevel!=want) _edgeHotspotWin.windowLevel=want;
        if(!CGRectEqualToRect(_edgeHotspotWin.frame,sceneBounds)) _edgeHotspotWin.frame=sceneBounds;
        // 1.3.18.10: 三重重断言——LC 挂 guest 或别的宿主代码若把窗藏了/关了
        // 交互，下一次 install 直接拉回来，不再靠重建。
        _edgeHotspotWin.userInteractionEnabled=YES;
        _edgeHotspotWin.hidden=NO;
        _edgeHotspot.frame=frame;
    }
    [self edgeHotspotBeatStart];
    FMLog(@"orb-reveal",[NSString stringWithFormat:@"hotspot %@ screen %.0fx%.0f ref %.0fx%.0f scene %.0f,%.0f %.0fx%.0f overlay-layer %.0fx%.0f strip %.0f,%.0f %.0fx%.0f win-level %.0f",
        left?@"left":@"right",
        CGRectGetWidth(windowBounds),CGRectGetHeight(windowBounds),
        CGRectGetWidth(refBounds),CGRectGetHeight(refBounds),
        sceneBounds.origin.x,sceneBounds.origin.y,CGRectGetWidth(sceneBounds),CGRectGetHeight(sceneBounds),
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
    [self edgeHotspotBeatStop];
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
    // 1.3.18.10: 「呼出后无操作自动再隐藏」子开关——无操作计时从这一刻起跑。
    [self orbRehideSchedule];
}
// ---------------------------------------------------------------------------
// 1.3.18.10: 呼出后无操作自动再隐藏（「点边缘或侧拉呼出」的子开关）。
// 呼出起跑计时；任何交互（微珠/把手的手势收尾、菜单开合）都重新起跑；到点
// 时若抽屉/设置/手势正在用则放弃本次（下次交互重新起跑），否则清掉
// _orbPokedInLandscape 走 draw 的 parked 分支——珠子收起、热区装回，和横屏
// 自动隐藏同一套路。
- (void)orbRehideSchedule {
    [_orbRehideTimer invalidate];_orbRehideTimer=nil;
    if(!BoolPref(@"edgeRevealAutoRehide",NO)) return;
    if(!BoolPref(@"hideOrbLandscape",YES) || !BoolPref(@"edgeRevealOnHide",YES)) return;
    CGFloat delay=Clamp(FloatPref(@"edgeRevealAutoRehideDelay",5),3,15);
    __weak typeof(self) weakSelf=self;
    _orbRehideTimer=[NSTimer scheduledTimerWithTimeInterval:delay repeats:NO
        block:^(NSTimer *t){ [weakSelf orbRehideFire]; }];
}
- (void)orbRehideCancel {
    [_orbRehideTimer invalidate];_orbRehideTimer=nil;
}
- (void)orbRehideFire {
    [_orbRehideTimer invalidate];_orbRehideTimer=nil;
    if(!BoolPref(@"edgeRevealAutoRehide",NO)) return;
    if(!BoolPref(@"hideOrbLandscape",YES) || !BoolPref(@"edgeRevealOnHide",YES)) return;
    // 正在被使用就不藏：抽屉/设置开着、拖拽或轮盘进行中。下次交互结束会
    // 重新起跑，不会出现「用着用着突然被收走」。
    if(self.isOpen || _morphActive || self.settingsScreen || self.settingsWindow ||
       _isPanning || _wheelActive) return;
    FMLog(@"orb-reveal",@"auto-rehide");
    _orbPokedInLandscape=NO;
    [self draw];
}
// ---------------------------------------------------------------------------
// 1.3.18.10: 热区心跳诊断（装窗期间每 2 秒一拍）。guest 死区的最后一块盲区：
// 日志 dump 永远在建窗前跑，看不到热区窗自己。心跳直接报——窗口是否注册进
// scene.windows、hidden/层级/frame/条带位置、以及跨 scene 的全量窗口概览
// （别的 scene 里若有更高的窗，top-foreign 直接暴露它是谁）。状态没变时
// 每 6 拍（约 12 秒）也记一条全量，保证死区里始终有可对的日志。
- (void)edgeHotspotBeatStart {
    [_edgeHotspotBeatTimer invalidate];_edgeHotspotBeatTimer=nil;
    __weak typeof(self) weakSelf=self;
    _edgeHotspotBeatTimer=[NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES
        block:^(NSTimer *t){ [weakSelf edgeHotspotBeat]; }];
}
- (void)edgeHotspotBeatStop {
    [_edgeHotspotBeatTimer invalidate];_edgeHotspotBeatTimer=nil;
}
- (void)edgeHotspotBeat {
    if(!_edgeHotspotWin || !_edgeHotspot) { [self edgeHotspotBeatStop]; return; }
    UIWindowScene *scene=self.window.windowScene;
    BOOL reg=scene && [scene.windows containsObject:_edgeHotspotWin];
    CGPoint stripMid=CGPointMake(CGRectGetMidX(_edgeHotspot.frame),CGRectGetMidY(_edgeHotspot.frame));
    // 无事件探针：窗口自己的命中树在条带中心认不认领。
    UIView *claimed=[_edgeHotspotWin hitTest:stripMid withEvent:nil];
    static NSUInteger sBeat=0;
    sBeat++;
    static NSString *sLastBeat=nil;
    // 跨 scene 扫描：全部场景的可见窗，找本热区窗之外的最高层。
    NSInteger topForeign=NSIntegerMin; NSString *topCls=nil;
    NSUInteger totalWins=0,sceneCount=0;
    NSMutableString *foreignDump=[NSMutableString string];
    for(UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if(![sc isKindOfClass:UIWindowScene.class]) continue;
        sceneCount++;
        for(UIWindow *w in ((UIWindowScene *)sc).windows) {
            totalWins++;
            if(w.hidden || w==_edgeHotspotWin) continue;
            if(w.windowLevel>topForeign) { topForeign=w.windowLevel; topCls=NSStringFromClass(w.class); }
            if(sBeat%6==1)
                [foreignDump appendFormat:@"%@(%.0f|%.0f,%.0f %.0fx%.0f) ",
                    NSStringFromClass(w.class),w.windowLevel,
                    w.frame.origin.x,w.frame.origin.y,w.frame.size.width,w.frame.size.height];
        }
    }
    NSString *sig=[NSString stringWithFormat:@"reg %d hid %d lvl %.0f win %.0f,%.0f %.0fx%.0f strip-mid %.0f,%.0f claim %@ top-foreign %ld %@ scenes %lu wins %lu",
        reg,_edgeHotspotWin.hidden,_edgeHotspotWin.windowLevel,
        _edgeHotspotWin.frame.origin.x,_edgeHotspotWin.frame.origin.y,
        _edgeHotspotWin.frame.size.width,_edgeHotspotWin.frame.size.height,
        stripMid.x,stripMid.y,claimed?NSStringFromClass(claimed.class):@"nil",
        (long)topForeign,topCls?topCls:@"-",(unsigned long)sceneCount,(unsigned long)totalWins];
    if(![sig isEqualToString:sLastBeat] || sBeat%6==1) {
        sLastBeat=sig;
        NSString *line;
        if(foreignDump.length)
            line=[NSString stringWithFormat:@"hotspot-beat %@ foreign %@",sig,foreignDump];
        else
            line=[NSString stringWithFormat:@"hotspot-beat %@",sig];
        FMLog(@"orb-reveal",line);
    }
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

