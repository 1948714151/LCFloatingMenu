// FMManager+Panel.m — 抽屉：开合状态、形变动画（capsule→droplet→drawer）、自适应抽屉、面板骨架构建。
// 纯搬家文件：方法体与 1.0.94 完全一致，实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

@implementation FMManager (Panel)

- (void)captureAppsScroll {
    if(!self.appsScroll || self.appsScrollRestorePending) return;
    CGFloat y=self.appsScroll.contentOffset.y;
    if(isfinite(y)) self.appsScrollOffset=MAX(0,y);
}
- (void)persistAppsScroll {
    if(BoolPref(@"recentAppsFirst",NO)) return; // Opening resets to top; do not overwrite saved OFF-mode position.
    [self captureAppsScroll];
    CGFloat y=self.appsScrollOffset;
    if(!isfinite(y)) return;
    // The LCOrbit JSON settings live under LC_HOME_PATH and can be read by the
    // next Guest process. Persist only at gesture/transition boundaries.
    id old=[HostDefaults() objectForKey:Pref(@"appsScrollOffset")];
    if(![old isKindOfClass:NSNumber.class] || fabs([old doubleValue]-y)>.5) {
        SetPref(@"appsScrollOffset",@(y));
        FMLog(@"apps-scroll-saved",[NSString stringWithFormat:@"offset=%.1f",y]);
    }
}
- (void)loadAppsScroll {
    if(BoolPref(@"recentAppsFirst",NO)) {
        self.appsScrollOffset=0;
        FMLog(@"apps-scroll-reset",@"recent-apps-first");
        return;
    }
    id saved=[HostDefaults() objectForKey:Pref(@"appsScrollOffset")];
    if([saved isKindOfClass:NSNumber.class] && isfinite([saved doubleValue])) {
        self.appsScrollOffset=MAX(0,[saved doubleValue]);
        FMLog(@"apps-scroll-loaded",[NSString stringWithFormat:@"offset=%.1f",self.appsScrollOffset]);
    }
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if(scrollView!=self.appsScroll || self.appsScrollRestorePending) return;
    CGFloat y=scrollView.contentOffset.y;
    if(isfinite(y)) self.appsScrollOffset=MAX(0,y);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if(scrollView==self.appsScroll && !decelerate) [self persistAppsScroll];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if(scrollView==self.appsScroll) [self persistAppsScroll];
}
- (void)removePanel {
    [self stopDropletPull];
    _dropletPanelPrepared=NO;
    // Closing a running task refreshes this panel. Both the compact icon list
    // and the normal app rows must retain their shared scroll position.
    [self captureAppsScroll];
    // Whatever was animating this panel ends with it.
    [self endDrawerMorph];
    [self endScrubAnimated:NO];
    _drawDeferred=NO;
    self.morphGeneration++;
    self.appsHeaderGlass=nil;
    self.appsHeaderTiles=nil;
    self.appsScroll=nil;
    self.appsScrollRestorePending=NO;
    _hiddenAppsExpanded=NO;
    [self.panel removeFromSuperview]; self.panel=nil;
    [self.dismissLayer removeFromSuperview]; self.dismissLayer=nil;
}
- (void)announceDrawerState {
    FMLog(self.isOpen?@"menu-open":@"menu-close",nil);
    FMHaptic(UIImpactFeedbackStyleRigid,.45);
}
// A pull that was let go far enough: the state flips now, the spring finishes.
// The fading bead must not be grabbable again while the drawer comes out (the
// gesture that pulled it has already ended, so this cannot cancel it).
- (void)commitDrawerOpen {
    self.isOpen=YES;
    self.orb.userInteractionEnabled=NO;
    [self announceDrawerState];
}
- (void)commitDrawerClose {
    [self persistAppsScroll];
    self.isOpen=NO;
    [self announceDrawerState];
    self.orbFaded=NO;
    [self scheduleOrbFade];
}
- (void)toggle {
    // A tap. A hold that already buzzed opens the settings page on release; if the
    // buzz never came, the duration alone still decides.
    NSTimeInterval held=_orbTouchAt>0 ? CACurrentMediaTime()-_orbTouchAt : 0;
    BOOL buzz=_holdReady;
    // 1.1.4 diagnostics: app = from the app seeing the touch-down to this release;
    // phys = system touch-up minus touch-down (how long the finger was really down);
    // sinceBuzz = finger lift minus the moment the haptic was requested.
    CFTimeInterval upAt=((FMHitButton *)self.orb).fmTouchEndedAt;
    FMLog(@"gesture",[NSString stringWithFormat:@"hold-up app=%.2fs phys=%.3fs sinceBuzz=%.3fs",
        held,(upAt>0 && _holdDownAt>0)?upAt-_holdDownAt:-1,(upAt>0 && _holdBuzzAt>0)?upAt-_holdBuzzAt:-1]);
    // 1.1.3: read first, then clear in one place, so no press time is left behind.
    [self clearOrbPress];
    _pressGeneration++;
    if((buzz || held>=FMHoldOpenSeconds()) && !self.isOpen && !_morphActive && !self.settingsScreen && !_wheelActive) {
        _suppressToggleAt=CACurrentMediaTime()+3;
        FMLog(@"gesture",[NSString stringWithFormat:@"hold-open %.2fs buzz=%d",held,(int)buzz]);
        if(!buzz) FMHaptic(UIImpactFeedbackStyleHeavy,.9);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.10*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self openSettingsPresented];
        });
        return;
    }
    [self toggleMenu:NO];
}
// forceMenu skips the adaptive task switcher: a tap still prefers the switcher,
// while a one-second press released without moving always lands on the menu so
// settings stay reachable.
- (void)toggleMenu:(BOOL)forceMenu {
    FMBeginPreferenceSnapshot();
    @try {
    // A hold that armed or just finished dragging must not also open the menu.
    if(!forceMenu && CACurrentMediaTime()<_suppressToggleAt) return;
    if(_wheelActive) { [[LCOrbitWheel sharedWheel] cancel]; _wheelActive=NO; _wheelItems=nil; }
    // A drag or settle already owns the drawer; its release decides the state.
    if(_morphActive) return;
    [self stopDropletPull];
    [self endScrubAnimated:NO];
    BOOL opening=!self.isOpen;
    if(!forceMenu && opening && [self usesAdaptiveDrawer]) {
        [self cancelOrbFade];
        // The adaptive switcher bypasses announceDrawerState. Confirm only a
        // successful user opening, never a redraw or a failed presentation.
        if([self presentAdaptiveDrawer]) FMHaptic(UIImpactFeedbackStyleRigid,.45);
        return;
    }
    if(opening) {
        [self cancelOrbFade];
        [self loadAppsScroll];
    } else {
        [self persistAppsScroll];
    }
    self.isOpen=opening; self.page=@"apps";
    if(self.isOpen) {
        self.apps=InstalledAppsCached();
        [self rememberCurrentApp];
    }
    [self announceDrawerState];
    if(!opening) {
        self.orbFaded=NO;
        self.orb.alpha=self.orbNormalAlpha?:0.72;
        [self scheduleOrbFade];
    }
    if(opening) {
        [self draw];
        if(self.panel && self.orb) [self morphDrawerOpen:YES];
    } else if(self.panel && self.orb) {
        [self morphDrawerOpen:NO];
    } else [self draw];
    } @finally { FMEndPreferenceSnapshot(); }
}

// ---------------------------------------------------------------------------
// Bead <-> drawer morph. The drawer is one glass shell whose outline grows out
// of the docked bead. A finger sets the progress directly while dragging; a
// critically damped spring finishes it after release or a tap. With Reduce
// Motion the drawer simply appears and disappears.

// Reads the resting geometry of the freshly built drawer and the docked bead.
// The drawer is slid toward the screen edge by the gap between the two walls
// (landscape safe area) and along its height so the bead lies inside it.
- (BOOL)prepareDrawerMorph {
    UIView *panel=self.panel,*glass=[panel viewWithTag:9230],*orb=self.orb;
    CAShapeLayer *clip=(CAShapeLayer *)glass.layer.mask;
    if(!panel || !orb || !self.window || ![clip isKindOfClass:CAShapeLayer.class]) return NO;
    CGFloat scale=panel.transform.a;
    if(!isfinite(scale) || scale<=0) return NO;
    CGFloat unit=1/scale;
    CGRect rest=panel.frame,bead=orb.frame;
    CGFloat pw=CGRectGetWidth(glass.bounds),ph=CGRectGetHeight(glass.bounds);
    CGFloat dx=self.left?CGRectGetMinX(bead)-CGRectGetMinX(rest):CGRectGetMaxX(bead)-CGRectGetMaxX(rest);
    CGFloat shift=0;
    if(!FMPlaceHandles(FMOrbHandleMetrics(YES),FMOrbHandleMetrics(NO),FMOrbHandleIsCapsule(),unit,pw,ph,
                       (CGRectGetMidY(bead)-CGRectGetMinY(rest))*unit,&_morphBead,&_morphDroplet,&shift)) return NO;
    _morphScale=scale;
    _morphRestCenter=panel.center;
    _morphShift=CGPointMake(dx,shift*scale);
    _morphCompact=BoolPref(@"compactMode",NO);
    // Read the style once per transition; the preference store is a file.
    _morphDrawer=FMDrawerNotchParams(pw,ph,_morphCompact);
    _morphShadow=panel.layer.shadowOpacity;
    // The inner edge moves linearly between these two screen positions, so a
    // finger that travels this far has taken the drawer from bead to fully open.
    _morphTravel=MAX(1,self.left?CGRectGetMaxX(rest)-CGRectGetMaxX(bead):CGRectGetMinX(bead)-CGRectGetMinX(rest));
    // A large bead on a narrow drawer must still be able to reach the commit line.
    _morphCommit=MIN(FMDrawerCommitDistance(_morphTravel,FMOrbScale()),_morphTravel*.8);
    _morphBeadAlpha=self.orbNormalAlpha?:.72;
    _morphFrameAt=0;
    _morphShownT=-1;
    // One outline rebuild per display frame is all a drag can show; faster input than the
    // screen would only be thrown away.
    CGFloat maximum=UIScreen.mainScreen.maximumFramesPerSecond;
    _morphFrameTick=maximum>90?1./maximum+.0005:1./60.+.0005;
    return YES;
}
// One frame of the morph. Everything that changes with progress is set here,
// so a drag, a settle and the first and last frames cannot disagree.
- (void)applyMorphProgress:(CGFloat)progress {
    UIView *panel=self.panel,*glass=[panel viewWithTag:9230];
    CAShapeLayer *clip=(CAShapeLayer *)glass.layer.mask;
    if(!panel || ![clip isKindOfClass:CAShapeLayer.class]) return;
    // The outline stops at fully open; progress beyond 1 (a spring overshooting
    // or a finger pulling past the end) shows as a stretch toward the screen.
    CGFloat raw=MAX(progress,0),t=MIN(raw,1),stretch=Clamp(raw-1,0,.08);
    _morphProgress=raw;
    // The two expensive parts of a frame are the outline geometry and the pop-in bookkeeping,
    // and a drag delivers both far faster than the screen can show them. Both are therefore
    // rated at the display rate: an interior frame keeps the outline it already has and only
    // moves it, the first frame and the last one are always exact.
    BOOL ends=(t<=0||t>=1),fresh=NO;
    BOOL changed=t!=_morphShownT || !clip.path;
    if(changed && (ends || !clip.path || _morphShownT<=1e-4)) {
        fresh=YES;
    } else if(changed && CACurrentMediaTime()-_morphFrameAt>=_morphFrameTick) {
        fresh=YES;
    }
    if(fresh) {
        _morphFrameAt=CACurrentMediaTime();
        // Hold the Bezier wrapper for the whole frame: its CGPath is borrowed.
        __attribute__((objc_precise_lifetime)) UIBezierPath *outline=
            FMDrawerMorphPath(glass.bounds,_morphBead,_morphDroplet,_morphDrawer,self.left,_morphCompact,t);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        FMSetDrawerOutline(glass,panel.layer,outline);
        [CATransaction commit];
        // The outline matches this progress exactly, so the transform only carries overshoot.
        _morphShownT=t;
    }
    // A frame that was skipped is caught up by scaling the drawer the last exact frame was
    // measured for. Between those two the shapes differ by a few points, which reads as the
    // same shape moving rather than as a jump.
    CGFloat along=_morphShownT>1e-4?t/_morphShownT:1,owed=stretch;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // Stretch about the docking wall: scaling about the center moves the wall
    // too, so the center slides back by half the added width.
    panel.transform=CGAffineTransformMakeScale(_morphScale*(along+owed),_morphScale);
    CGFloat slide=(self.left?1:-1)*owed*CGRectGetWidth(glass.bounds)*_morphScale*.5;
    panel.center=CGPointMake(_morphRestCenter.x+_morphShift.x*(1-t)+slide,_morphRestCenter.y+_morphShift.y*(1-t));
    [CATransaction commit];
    // The bead fades out above the glass that replaces it; the panel itself
    // stays opaque, since alpha below one on an ancestor of a visual effect
    // view can flatten the material. The contents stay hidden until the shell
    // is half open, then pop in one after another; they go out together once
    // it falls back below the lower line.
    BOOL reveal=_popRevealed?t>=.42:t>=.5,flipped=reveal!=_popRevealed;
    _popRevealed=reveal;
    if(reveal) _popStarted=YES;
    if(flipped) {
        for(UIView *child in FMGlassContent(glass).subviews)
            if(child.tag!=9217 && child.tag!=9231) child.alpha=_popStarted?1:0;
        [self popContent:reveal];
    }
    [panel viewWithTag:9204].alpha=FMSmooth((t-.1)/.5);
    self.dismissLayer.alpha=FMSmooth(t);
    self.orb.alpha=_morphBeadAlpha*(1-FMSmooth(t/.3));
}
// The drawer contents come in one after another, like the wloc dock icons:
// the lowest first (within a row, the one nearest the wall first), then upward,
// the dividers last. Only rows in view take part. Going out is all at once. The pop-in
// setting can make them come all at once instead, or not animate at all.
- (void)popContent:(BOOL)reveal {
    UIView *glass=[self.panel viewWithTag:9230],*content=FMGlassContent(glass);
    if(!glass || content==glass) return;
    [glass layoutIfNeeded];
    CGFloat wall=self.left?0:CGRectGetWidth(glass.bounds);
    NSMutableArray<NSDictionary *> *items=[NSMutableArray array];
    NSMutableArray<UIView *> *dividers=[NSMutableArray array];
    void (^add)(UIView *)=^(UIView *view) {
        CGRect frame=[view convertRect:view.bounds toView:glass];
        [items addObject:@{@"view":view,@"row":@(lround(CGRectGetMidY(frame)/8)),
                           @"gap":@(fabs(CGRectGetMidX(frame)-wall))}];
    };
    for(UIView *view in self.appsHeaderTiles) {
        if([view isKindOfClass:UIControl.class]) add(view); else [dividers addObject:view];
    }
    for(UIView *view in [content viewWithTag:9232].subviews) {
        if([view isKindOfClass:UIControl.class]) add(view); else [dividers addObject:view];
    }
    UIScrollView *scroll=self.appsScroll;
    CGRect window=scroll?[scroll convertRect:scroll.bounds toView:glass]:CGRectZero;
    for(UIView *view in scroll.subviews) {
        if(![view isKindOfClass:UIStackView.class]) continue;
        for(UIView *row in ((UIStackView *)view).arrangedSubviews)
            if(CGRectIntersectsRect([row convertRect:row.bounds toView:glass],window)) add(row);
        break;
    }
    // With the pop-in off the contents leave with the shell instead of waiting for it to shrink around them.
    if(!reveal && FMPopMode()==2) _popStarted=NO;
    FMPopItems(items,dividers,self.left,reveal);
}
// v1.3.2: prepareDropletDrawer 与 beginDrawerDragFromBead 已删——唯一调用点
// 在 Gesture.m 死旗标分支（水滴跟手/微珠长抽屉），自 v1.3 起不可达。
// openDrawerFromDroplet 保留（Ended 兜底分支在 _dropletPanelPrepared 时调用；
// 现在无人再预先准备，恒走 toggle 兜底），_panUsesDroplet 死读取一并删除。
- (void)openDrawerFromDroplet {
    if(!_dropletPanelPrepared) {
        [self restoreDropletToOriginalAnimated:NO];
        if(!self.isOpen) [self toggle];
        return;
    }
    _dropletPanelPrepared=NO;
    self.orb.alpha=0;
    [self rememberCurrentApp];
    [self commitDrawerOpen];
    [self slideDropletDrawerOpen];
}
// Hides or restores the drawer contents without touching the material backing,
// so the shell can land first and the items pop in afterwards. The panel is
// passed explicitly: during a slide the manager may already hold a newer one.
- (void)setDrawerContentsHidden:(BOOL)hidden inPanel:(UIView *)panel {
    UIView *content=FMGlassContent([panel viewWithTag:9230]);
    for(UIView *child in content.subviews)
        if(child.tag!=9217 && child.tag!=9231) child.alpha=hidden?0:1;
}
// Water handles use the 1.0.13 entrance: the complete drawer slides in as one
// piece, with its final outline already in place, and the items come in on the
// same beat rather than after it. Hiding them until the shell landed left the
// user looking at an empty drawer that filled up afterwards, which reads as two
// separate events instead of one motion.
- (void)slideDropletDrawerOpen {
    UIView *drawer=self.panel;
    if(!drawer) return;
    int popMode=FMPopMode();
    BOOL instant=popMode==2 || UIAccessibilityIsReduceMotionEnabled();
    _morphActive=YES;_morphDragging=NO;_morphOpening=YES;_morphFromBead=NO;
    _morphTarget=1;
    _drawerSlideActive=YES;
    _drawerSlideRestCenter=drawer.center;
    _popRevealed=YES;_popStarted=YES;
    [self setDrawerContentsHidden:NO inPanel:drawer];
    drawer.hidden=NO;self.dismissLayer.hidden=NO;
    drawer.userInteractionEnabled=NO;self.dismissLayer.userInteractionEnabled=NO;
    self.orb.alpha=0;self.orb.userInteractionEnabled=NO;
    if(instant) {
        self.dismissLayer.alpha=1;
        [self finishDrawerMorph];
        return;
    }
    CGPoint destination=drawer.center;
    CGFloat travel=CGRectGetWidth(drawer.frame)+
        (self.left?self.window.safeAreaInsets.left:self.window.safeAreaInsets.right)+1;
    drawer.center=CGPointMake(destination.x+(self.left?-travel:travel),destination.y);
    self.dismissLayer.alpha=0;
    NSUInteger generation=++self.morphGeneration;
    // The items ride along with the shell: the stagger starts on this frame while
    // the drawer is still travelling, so the content arrives with it.
    [self popContent:YES];
    [UIView animateWithDuration:.36 delay:0 usingSpringWithDamping:.86
        initialSpringVelocity:.3 options:UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            drawer.center=destination;
            self.dismissLayer.alpha=1;
        } completion:^(BOOL finished) {
            if(self.panel==drawer && generation==self.morphGeneration && self->_drawerSlideActive)
                [self finishDrawerMorph];
        }];
}
// Plays the open or close transition of a drawer that is already built.
- (void)morphDrawerOpen:(BOOL)open {
    if(open && !FMOrbHandleIsCapsule()) {
        [self slideDropletDrawerOpen];
        return;
    }
    if(FMPopMode()==2 || UIAccessibilityIsReduceMotionEnabled()) {
        if(!open) [self draw];
        return;
    }
    // A shell that is already on screen but cannot morph would otherwise open
    // with no animation at all, making all three pop-in settings look alike.
    if(![self prepareDrawerMorph]) {
        if(!open) { [self draw]; return; }
        // Land the drawer in its final state, then let the items pop in from it.
        _morphOpening=YES;_morphTarget=1;_morphFromBead=NO;_morphActive=NO;
        _popRevealed=YES;_popStarted=YES;
        [self popContent:YES];
        [self finishDrawerMorph];
        return;
    }
    _morphFromBead=NO;
    // Opening starts with the contents hidden; closing starts with them out.
    _popRevealed=!open;_popStarted=!open;
    [self.overlayView bringSubviewToFront:self.orb];
    [self applyMorphProgress:open?0:1];
    [self settleDrawerMorphOpen:open velocity:0];
}
// Hands the progress to the spring. velocity is in progress per second.
- (void)settleDrawerMorphOpen:(BOOL)open velocity:(CGFloat)velocity {
    _morphActive=YES;
    _morphDragging=NO;
    _morphOpening=open;
    _morphTarget=open?1:0;
    _morphVelocity=Clamp(velocity,-24,24);
    if(FMPopMode()==2 || UIAccessibilityIsReduceMotionEnabled()) {
        _morphVelocity=0;
        [self applyMorphProgress:_morphTarget];
        [self finishDrawerMorph];
        return;
    }
    // Opening is the dock's springy one (response .46 s, damping .68); closing is
    // firmer (.40 s, .82) so it does not hang around after the bead is back.
    _morphOmega=2*M_PI/(open?.46:.40);
    _morphZeta=open?.68:.82;
    _morphTick=0;
    _morphElapsed=0;
    _panelDragLive=NO;
    self.panel.userInteractionEnabled=NO;
    self.dismissLayer.userInteractionEnabled=NO;
    if(!_morphLink) {
        _morphLink=[CADisplayLink displayLinkWithTarget:self selector:@selector(morphFrame:)];
        [_morphLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}
- (void)morphFrame:(CADisplayLink *)link {
    if(!self.panel) { [self endDrawerMorph]; return; }
    CFTimeInterval dt=_morphTick>0?MIN(link.timestamp-_morphTick,1/20.):1/60.;
    _morphTick=link.timestamp;
    _morphElapsed+=dt;
    CGFloat x=_morphProgress,v=_morphVelocity;
    FMSpringStep(&x,&v,_morphTarget,_morphOmega,_morphZeta,dt);
    _morphVelocity=v;
    // Opening is done when the bounce has died down to about a point; closing is
    // done the moment the shell reaches the bead (it cannot go further in).
    BOOL arrived=_morphTarget>.5?(fabs(x-1)<.004 && fabs(v)<.15):x<=.0015;
    arrived=arrived || _morphElapsed>1.2;
    [self applyMorphProgress:arrived?_morphTarget:x];
    if(arrived) [self finishDrawerMorph];
}
- (void)endDrawerMorph {
    [_morphLink invalidate];
    _morphLink=nil;
    _morphActive=NO;_morphDragging=NO;_panelDragLive=NO;
    _drawerSlideActive=NO;
}
// The spring has arrived. Open: hand the drawer back to the user. Closed: a
// pull that was let go early never moved the bead, so only the drawer goes;
// a close from the open drawer rebuilds the docked bead.
- (void)finishDrawerMorph {
    BOOL open=_morphOpening,fromBead=_morphFromBead;
    [self endDrawerMorph];
    if(open) {
        self.panel.userInteractionEnabled=YES;
        self.dismissLayer.userInteractionEnabled=YES;
        self.orb.userInteractionEnabled=NO;
        self.orb.accessibilityElementsHidden=YES;
        if(_drawDeferred) { _drawDeferred=NO; [self draw]; }
    } else if(fromBead && !self.isOpen) {
        BOOL redraw=_drawDeferred;
        [self removePanel];
        if(redraw) { [self draw]; return; }
        self.orbFaded=NO;
        self.orb.alpha=1;
        [self scheduleOrbFade];
    } else {
        _drawDeferred=NO;
        [self draw];
    }
}
// Skips the rest of a settle: used when a new gesture arrives mid-flight.
- (void)completeDrawerMorphNow {
    if(!_morphActive) return;
    if(_morphDragging) { [self abortDrawerMorph]; return; }
    // A redraw asked for meanwhile would replace the bead being grabbed.
    _drawDeferred=NO;
    if(_drawerSlideActive) {
        self.morphGeneration++;
        [self setDrawerContentsHidden:NO inPanel:self.panel];
        _popRevealed=YES;_popStarted=YES;
        [self.panel.layer removeAllAnimations];
        self.panel.center=_drawerSlideRestCenter;
        [self.dismissLayer.layer removeAllAnimations];
        self.dismissLayer.alpha=1;
        [self finishDrawerMorph];
        return;
    }
    [self applyMorphProgress:_morphTarget];
    [self finishDrawerMorph];
}
// Drops a drawer that was growing out of the bead without any ceremony.
- (void)abortDrawerMorph {
    if(!_morphActive) return;
    [self removePanel];
    self.orbFaded=NO;
    self.orb.alpha=1;
}
- (void)buildPanel {
    CGRect bounds=self.window.bounds;
    CGFloat safeTop=MAX(38,self.window.safeAreaInsets.top+6);
    CGFloat safeBottom=MAX(26,self.window.safeAreaInsets.bottom+10);
    BOOL hostUI=FMHostUI();
    // UIKit's home-indicator inset does not reserve LC's floating tab bar.
    // v1.3.18.15: 预留分横竖屏——竖屏标签栏+home 条约 100pt；横屏标签栏实际
    // 只占约 55pt，仍按 100 预留会把抽屉顶得偏上（顶部 38 vs 底部 100），
    // 横屏按 60pt 预留。
    if(hostUI) safeBottom=MAX(safeBottom,bounds.size.width>bounds.size.height?60:100);
    CGFloat available=bounds.size.height-safeTop-safeBottom;
    // Split-view transitions may temporarily leave no room for a valid panel.
    if(!isfinite(available) || available<96 || bounds.size.width<90) return;
    BOOL small=[self.page isEqualToString:@"apps"];
    // v1.3.18.17: 横屏抽屉上下预算对称——safeTop(38)≠safeBottom(60) 时，满高
    // 抽屉无论怎么摆都残留 22pt 不对称，.16 的整屏居中会被防压兜底打回
    // 38/60（用户实测"跟上个截图一样"）。横屏直接按上下各留 safeBottom 计算
    // 可用高度，配合整屏居中，任何抽屉高度都严格上下对称；capped 兜底在
    // 该预算下恒不触发（数学上 capped-center=(height-visualH)/2-safeBottom>=0）。
    if(small && bounds.size.width>bounds.size.height) {
        available=bounds.size.height-2*safeBottom;
        if(!isfinite(available) || available<96) return;
    }
    BOOL compact=BoolPref(@"compactMode",NO);
    CGFloat shoulder=FMMenuStyleValue(@"menuExtension")*(compact?22./28:1);
    // Compact drawer is 76pt before scaling; only the icon column scrolls.
    // Keep the 63pt logical row hit region even when users choose 50% visual scale.
    UIEdgeInsets safe=self.window.safeAreaInsets;
    CGFloat usableWidth=bounds.size.width-safe.left-safe.right;
    CGFloat pw=MIN(small?(compact?76:240):346,usableWidth-24);
    if(pw<=0) return;
    // A real side drawer: apps and actions share one continuous vertical
    // capsule. Heights depend on the number of visible guests and footer keys.
    NSUInteger appCount=[self visibleApps].count;
    // Nothing pinned (or everything pinned): no strip, and no band reserved for one.
    BOOL showsFavorites=small && !compact && [self pinnedApps].count>0;
    // Compact drawer has exactly one footer control: LC home.
    NSUInteger compactActions=1+([LCOrbitMultitask isPiPActive]?1:0);
    CGFloat actualScale=small?MIN(Clamp(FloatPref(@"panelScale",1.0),.50,1.20),
                                   (usableWidth-20)/pw):1;
    if(!isfinite(actualScale) || actualScale<.50) return;
    CGFloat footerHeight=0,top=0,bottom=0;
    BOOL fits=NO;
    // Fit complete controls before choosing panel height. A short scene trades
    // the favorites strip and padding for a usable list, never overlapping it.
    for(NSUInteger attempt=0;attempt<12;attempt++) {
        self.panelContentScale=actualScale;
        BOOL tight=available/actualScale<360;
        self.panelShowsHeader=showsFavorites && !tight;
        footerHeight=compact?(tight?MAX(50,44/actualScale)*compactActions+4:10+compactActions*63+3):
                              (small?44:(tight?MAX(60,44/actualScale)+8:74));
        CGFloat headroom=[self menuHeadroom:compact];
        top=headroom+(self.panelShowsHeader?[self menuHeaderDepth]:0);
        bottom=footerHeight+6+shoulder;
        CGFloat rowHeight=compact?63:[self appRowHeight];
        if(!small || (top+bottom+rowHeight)*actualScale<=available) { fits=YES;break; }
        if(actualScale<=.50) break;
        actualScale=MAX(.50,actualScale*.95);
    }
    if(!fits) return;
    self.panelFooterHeight=footerHeight;
    CGFloat target=small?(compact?MIN(566,top+bottom+MAX(1,MIN(appCount,5))*65+18):
        top+bottom+MAX(1,MIN(appCount,5))*([self appRowHeight]+4)):610;
    if(small) target=MAX(target,top+bottom+(compact?63:[self appRowHeight]));
    // v1.3.2: manage/diy 高度分支已删——page 全库只会是 apps（settingsPage:
    // 死页删除后唯一非 apps 赋值只剩 settings，而 settings 时面板必然关闭，
    // buildPanel 只在 page==apps 时可达）。
    CGFloat ph=MIN(available/actualScale,target);
    if(!isfinite(ph) || ph<=0 || !isfinite(pw) || pw<=0) return;
    if(hostUI && small) {
        FMLog(@"panel-layout",[NSString stringWithFormat:@"context=lc-host mode=%@ size=%.0fx%.0f safeBottom=%.0f actions=%lu apps=%lu",
            compact?@"compact":@"normal",pw,ph,safeBottom,
            (unsigned long)(compact?compactActions:2),(unsigned long)appCount]);
    }
    CGFloat visualW=pw*actualScale, visualH=ph*actualScale;
    // v1.3.18.14: 抽屉水平贴物理屏幕边——不再避让系统安全区（横屏右侧短边
    // 系统仍会预留约 50pt，但用户实测那里没有需要避让的东西，避让只会显得
    // 「偏左」）。贴边后横竖屏行为一致。normal 大面板保留 10pt 设计余量。
    CGFloat edgeInset=small?0:10;
    CGFloat centerX=self.left?(edgeInset+visualW*.5):(bounds.size.width-edgeInset-visualW*.5);
    // v1.3.18.14: 垂直定位——竖屏保持锚珠子展开；横屏（宽>高）空间紧，改为
    // 垂直居中，不再顶格。
    CGFloat topY;
    if(small && bounds.size.width>bounds.size.height) {
        // v1.3.18.16: 横屏按整屏视觉居中。自由区上下基准本身不等
        // （safeTop 38 vs 标签栏预留 60），按自由区居中永远残留
        // (60-38)/2=11pt 的偏上；横屏顶部无系统 UI，直接以屏幕中心
        // 对齐，上下留白才真正相等。抽屉底不越过 height-safeBottom，
        // 满高时回落防压 LC 标签栏。
        CGFloat centered=(bounds.size.height-visualH)*.5;
        CGFloat capped=bounds.size.height-safeBottom-visualH;
        topY=MAX(safeTop,MIN(centered,capped));
    } else if(small) {
        topY=Clamp(CGRectGetMidY(self.orb.frame)-visualH*.48,
                   safeTop,MAX(safeTop,bounds.size.height-safeBottom-visualH));
    } else {
        topY=safeTop+(available-visualH)*.5;
    }
    CGFloat centerY=topY+visualH*.5;
    UIControl *under=[[UIControl alloc] initWithFrame:bounds];
    under.backgroundColor=[UIColor.blackColor colorWithAlphaComponent:.06];
    [under addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [self.overlayView addSubview:under];
    self.dismissLayer=under;
    UIView *shadow=[[UIView alloc] initWithFrame:CGRectMake(0,0,pw,ph)];
    shadow.center=CGPointMake(centerX,centerY);
    if(small) {
        // Long-press anywhere on the drawer to enter menu settings, without
        // replacing normal taps on apps, task-close badges, or the footer.
        UILongPressGestureRecognizer *settingsHold=
            [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(holdPanel:)];
        settingsHold.minimumPressDuration=.65;
        settingsHold.delegate=self; // yields to the scrub lens over the app rows
        [shadow addGestureRecognizer:settingsHold];
        shadow.accessibilityHint=@"长按打开微珠菜单设置";
        // Dragging the drawer toward its docking edge closes it with the finger.
        UIPanGestureRecognizer *edgePan=[[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                                action:@selector(panelPan:)];
        edgePan.delegate=self;
        [shadow addGestureRecognizer:edgePan];
    }
    BOOL night=FMMenuDark();
    UIColor *shadowTint=UIColor.blackColor;
    shadow.layer.shadowColor=shadowTint.CGColor;
    shadow.layer.shadowOpacity=small?(night?.30:.18):.18;
    shadow.layer.shadowRadius=small?18:22;
    shadow.layer.shadowOffset=CGSizeMake(0,3);
    // Both layouts share the same inward-curved side-notch silhouette.
    CGFloat radius=small?(compact?MIN(25,pw*.33):29):32;
    UIView *glass=[self glass:shadow.bounds radius:radius strong:YES];
    glass.tag=9230; // The drawer morph reshapes this view's clip, rim and shadow.
    if(small) {
        FMAddOrbBackdrop(shadow,self.left);
        FMApplySideNotch(glass,shadow.layer,self.left,compact,NO);
        for(CALayer *layer in glass.layer.sublayers)
            if([layer isKindOfClass:CAShapeLayer.class]) layer.name=@"fm.panel.rim";
    }
    [shadow addSubview:glass];
    // The native material supplies depth; the shared notch adds only its rim.
    UIScrollView *scroll=[[UIScrollView alloc] initWithFrame:CGRectInset(glass.bounds,14,14)];
    scroll.showsVerticalScrollIndicator=NO;
    scroll.alwaysBounceVertical=NO;
    scroll.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    scroll.contentInset=UIEdgeInsetsMake(0,0,4,0);
    [FMGlassContent(glass) addSubview:scroll];
    if(small) {
        // Only the central application list scrolls; header and footer never move.
        if(self.panelShowsHeader) [self buildAppHeader:glass];
        scroll.frame=CGRectMake(compact?3:12,top,pw-(compact?6:24),
                                ph-top-bottom);
        scroll.clipsToBounds=YES;
        [self buildAppFooter:glass];
    }
    UIStackView *stack=small?[self stackOfClass:FMAppRowsStack.class]:[self stack];
    stack.spacing=small?(compact?3:4):10;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor]
    ]];
    if(small) {
        self.appsScroll=scroll;
        scroll.delegate=self;
        // Hold an app for a moment and a glass lens slides over the list (after
        // the wloc dock): slide to pick, let go to switch. Moving before the
        // delay is a scroll or a tap, as before.
        UILongPressGestureRecognizer *scrubPress=[[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(scrubPress:)];
        scrubPress.minimumPressDuration=.28;
        scrubPress.allowableMovement=10;
        scrubPress.delegate=self;
        [scroll addGestureRecognizer:scrubPress];
        self.appsScrollRestorePending=YES;
        [self appPage:stack];
        CGFloat offset=self.appsScrollOffset;
        dispatch_async(dispatch_get_main_queue(), ^{
            if(self.appsScroll!=scroll || !scroll.superview) return;
            [scroll.superview layoutIfNeeded];
            [scroll layoutIfNeeded];
            CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height+
                                  scroll.adjustedContentInset.bottom);
            [scroll setContentOffset:CGPointMake(0,MIN(MAX(0,offset),maxY)) animated:NO];
            self.appsScrollRestorePending=NO;
        });
    }
    [self.overlayView addSubview:shadow];
    self.panel=shadow;
    // Never reposition the bead when opening a compact drawer.
    // drawOrb uses the saved orbY/onLeft values on both open and close;
    // mutating its center here caused the handle to jump every time.
    shadow.alpha=1;
    shadow.transform=CGAffineTransformMakeScale(actualScale,actualScale);
}
// v1.3.2: header:title:sub: 已删——全库零调用。
- (BOOL)usesAdaptiveDrawer {
    return [LCOrbitMultitask isEnabled] && [LCOrbitMultitask usesAdaptiveSwitcher] && ![LCOrbitMultitask usesNativeTaskWindows];
}
- (BOOL)presentAdaptiveDrawer {
    if(![self usesAdaptiveDrawer] || self.settingsWindow || !self.window) return NO;
    UIWindowScene *scene=self.window.windowScene ?: [LCOrbitHost activeScene];
    [self persistAppsScroll];
    self.page=@"apps";self.isOpen=NO;
    [self removePanel];[self drawOrb];
    [self rememberCurrentApp];
    NSArray *apps=[self orderedAppsForMenu];
    BOOL compact=BoolPref(@"compactMode",NO);
    // Adaptive Dock is a different surface from the legacy drawer. Its icon
    // size follows the dedicated slider, regardless of compact/list mode.
    CGFloat iconSize=FMMenuStyleValue(@"adaptiveDockIconSize");
    UIColor *iconFrameColor=compact&&BoolPref(@"iconFrame",NO)?
        [FMThemeColor(FMColorRow) colorWithAlphaComponent:FMClearGlassEnabled()?.64:.74]:nil;
    __weak typeof(self) weakSelf=self;
    NSError *error=nil;
    BOOL presented=[LCOrbitTaskSwitcher presentInScene:scene apps:apps dockIconSize:iconSize iconProvider:^UIView *(NSDictionary *app,CGFloat size,BOOL current) {
        UIView *tile=[[UIView alloc] initWithFrame:CGRectMake(0,0,size,size)];
        UIView *icon=tile;
        if(iconFrameColor) {
            tile.backgroundColor=iconFrameColor;
            tile.layer.cornerRadius=size*.26;
            tile.layer.cornerCurve=kCACornerCurveContinuous;
            icon=[[UIView alloc] initWithFrame:CGRectInset(tile.bounds,3,3)];
            [tile addSubview:icon];
        }
        FMDrawAppIcon(icon,app,CGRectGetWidth(icon.bounds),current);
        if([app[@"shared"] boolValue]) {
            CGFloat side=MIN(14,floor(CGRectGetWidth(icon.bounds)*.42));
            UIImageSymbolConfiguration *configuration=[UIImageSymbolConfiguration configurationWithPointSize:side*.52 weight:UIImageSymbolWeightBold];
            UIImageView *badge=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrowshape.turn.up.left.fill" withConfiguration:configuration]];
            badge.frame=CGRectMake(0,0,side,side);
            badge.layer.cornerRadius=side/2;
            badge.backgroundColor=[UIColor colorNamed:@"BadgeColor"]?:UIColor.systemOrangeColor;
            badge.tintColor=UIColor.whiteColor;
            badge.contentMode=UIViewContentModeCenter;
            [icon addSubview:badge];
        }
        tile.accessibilityValue=FMAppStatus(app,current);
        return tile;
    } launchHandler:^(NSDictionary *app){
        [weakSelf switchToApp:app];
    } error:&error];
    if(!presented) {
        [self showMessage:@"无法打开任务切换" details:error.localizedDescription?:@"请稍后重试。"];
        return NO;
    }
    [self refreshInventoryInBackground];
    return YES;
}

@end

