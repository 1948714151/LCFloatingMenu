// FMManager+Gesture.m — 手势：面板拖动、水滴拉出、把手长按、长按滚动选择（scrub）、应用长按、排序拖拽。
// 1.1.1 起 pan: 里的向内滑判定改过：18 点再判、竖直 ≥ 横向×2.75 才算挪微珠、
// “向内滑直接回桌面”开关（wheelDirectHome）开着时不建转盘直接回桌面；其余方法体与 1.0.94 一致。
// 实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

@implementation FMManager (Gesture)

- (void)holdPanel:(UILongPressGestureRecognizer *)gesture {
    if(gesture.state!=UIGestureRecognizerStateBegan) return;
    FMHaptic(UIImpactFeedbackStyleMedium,.55);
    FMLog(@"settings-gesture",@"panel-long-press");
    [self openSettings];
}
// v1.3.2: 水滴跟手整链已删——_dropletPullLink 这套 CADisplayLink 只会由
// updateDropletPull:（死旗标分支）创建，自 v1.3 起从未运行。stopDropletPull
// 保留空壳（detachFromScene 等外部清理点还在调用，恒为空操作）；
// updateDropletPull:/dropletPullFrame:/applyDropletPull: 一并删除。
// cancelDropletInteraction 的守卫恒真（两者恒 NO），函数体已清空为直接 return。
- (void)stopDropletPull {
}
- (void)cancelDropletInteraction {
    return;
    // 死链清理（_dropletPullLink/_dropletReleasePending 恒 NO/nil）：
    // _isPanning=NO; [self restoreDropletToOriginalAnimated:NO]; _panOrb=nil;
}
// The 1.0.13 pull stretches just the handle; the drawer waits for release.
- (void)applyDropletPull:(CGFloat)pull offsetY:(CGFloat)offsetY {
    CGRect frame=_panOriginalOrbFrame;
    frame.size.width+=pull*.4;
    frame.origin.x=_panOriginalLeft?0:CGRectGetWidth(self.window.bounds)-frame.size.width;
    frame.origin.y+=offsetY;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.orb.frame=frame;
    UIView *glass=[self.orb viewWithTag:9202];
    glass.frame=self.orb.bounds;
    UIBezierPath *path=FMDropletPath(self.orb.bounds,_panOriginalLeft,pull,52*FMOrbScale());
    FMApplyOrbOutline(self.orb,path);
    FMLayoutOrbCapsule(glass,self.left);
    // The rounded head, rather than the original docked capsule, supplies the fill while pulled.
    for(CALayer *layer in glass.layer.sublayers)
        if([layer.name isEqualToString:@"fm.orb.capsule"]) layer.opacity=1-Clamp(pull/(14*FMOrbScale()),0,1);
    self.orbUpdateLine.hidden=pull>.01;
    FMLayoutOrbBackdrop(self.orb,self.left);
    [self.orb viewWithTag:9204].alpha=1-Clamp(pull/(52*FMOrbScale())*1.6,0,1);
    [CATransaction commit];
}
- (void)restoreDropletToOriginalAnimated:(BOOL)animated {
    [self stopDropletPull];
    if(_dropletPanelPrepared) [self removePanel];
    if(!self.orb) return;
    UIButton *dragged=self.orb;
    UIView *glass=[dragged viewWithTag:9202];
    CGRect target=_panOriginalOrbFrame;
    UIBezierPath *path=FMDropletPath((CGRect){CGPointZero,target.size},_panOriginalLeft,0,52*FMOrbScale());
    BOOL animate=animated && FMPopMode()!=2 && !UIAccessibilityIsReduceMotionEnabled();
    // Read the presentation paths before installing the final model geometry.
    NSMutableArray<NSArray *> *paths=[NSMutableArray array];
    CAShapeLayer *mask=(CAShapeLayer *)glass.layer.mask;
    if([mask isKindOfClass:CAShapeLayer.class]) [paths addObject:@[mask,@"path"]];
    for(CALayer *layer in glass.layer.sublayers)
        if([layer.name isEqualToString:@"fm.orb.rim"] && [layer isKindOfClass:CAShapeLayer.class])
            [paths addObject:@[layer,@"path"]];
    [paths addObject:@[dragged.layer,@"shadowPath"]];
    for(NSArray *entry in paths) {
        CALayer *layer=entry[0];NSString *key=entry[1];
        id from=[layer.presentationLayer?:layer valueForKey:key];
        [layer removeAnimationForKey:@"fm.droplet.return"];
        if(animate && from) {
            CABasicAnimation *animation=[CABasicAnimation animationWithKeyPath:key];
            animation.fromValue=from;animation.toValue=(__bridge id)path.CGPath;
            animation.duration=.26;
            animation.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [layer addAnimation:animation forKey:@"fm.droplet.return"];
        }
    }
    void (^restore)(void)=^{
        dragged.frame=target;
        [self applyDropletPull:0 offsetY:0];
    };
    if(animate) [UIView animateWithDuration:.32 delay:0 usingSpringWithDamping:.75 initialSpringVelocity:.4
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
        animations:restore completion:^(BOOL finished) {
            if(finished && self.orb==dragged) [self scheduleOrbFade];
        }];
    else {restore();[self scheduleOrbFade];}
}

- (void)pan:(UIPanGestureRecognizer *)g {
    // A gesture uses one configuration copy; raw touch events must not parse
    // the configuration file. Other UI events still take their own snapshots.
    if(g.state==UIGestureRecognizerStateBegan) _panPreferences=nil;
    FMBeginPreferenceSnapshotUsingValues(_panPreferences);
    @try {
    // A cancelled gesture (system interruption, a competing scroll) must not
    // leave the pan flags set, or the next hold can never arm a drag.
    if(g.state==UIGestureRecognizerStateCancelled || g.state==UIGestureRecognizerStateFailed) {
        _isPanning=NO;
        _panIsEdgeSwipe=NO;
        _panPending=NO;
        // 1.1.3: a cancelled pan means the release will never reach the button
        // either (another gesture took the touch), so the press ends here. A
        // failed pan is a plain tap: the button still reports the release and
        // toggle settles the press, so it is left alone.
        if(g.state==UIGestureRecognizerStateCancelled) [self clearOrbPress];
        // A drag cancelled mid-move never saved its position: put the bead back on
        // its docked edge now, instead of leaving it floating until the next redraw.
        if(_panIsRepositioning) { _panIsRepositioning=NO; [self drawOrb]; }
        [self cancelWheel];
        [self scheduleOrbFade];
        return;
    }
    CGPoint p=[g locationInView:self.overlayView];
    if(g.state!=UIGestureRecognizerStateBegan && self.orb!=_panOrb) {
        _isPanning=NO;
        [self stopDropletPull];
        return;
    }
    if(g.state==UIGestureRecognizerStateBegan) {
        [self stopDropletPull];
        // Grabbing the bead again while a let-go pull is still springing back
        // lets that finish at once, so this drag starts from the docked bead.
        if(_morphActive) [self completeDrawerMorphNow];
        _isPanning=YES;
        _panOrb=self.orb;
        _panPreferences=FMSnapshot.values;
        // With Reduce Motion nothing follows the finger: a long enough pull
        // opens the drawer once it is let go.
        // v1.3.2: _panUsesDroplet/_panUsesMorph 死旗标链已删——Began 里先算后清，
        // 自 v1.3 起永远为 NO，水滴跟手/微珠长抽屉两分支不可达（自适应抽屉接棒）。
        [self.orb.layer removeAllAnimations];
        UIView *glass=[self.orb viewWithTag:9202];
        [glass.layer.mask removeAnimationForKey:@"fm.droplet.return"];
        for(CALayer *layer in glass.layer.sublayers) [layer removeAnimationForKey:@"fm.droplet.return"];
        CGPoint translation=[g translationInView:self.overlayView];
        _panStartPoint=CGPointMake(p.x-translation.x,p.y-translation.y);
        _panOriginalCenter=self.orb.center;
        _panOriginalOrbFrame=self.orb.frame;
        _panOriginalLeft=self.left;
        _panMaxInwardDist=0;
        _panMaxVerticalDist=0;
        _panIsRepositioning=NO;
        _panIsInwardPull=NO;
        _panIsEdgeSwipe=NO;
        _panPending=NO;
        [self cancelWheel];
        // The direction is decided by the first real movement: up/down moves the
        // bead, sideways opens the wheel. The press timer stays valid until that
        // decision, so trembling on the bead is still a hold.
        _panPending=YES;
        [self cancelOrbFade];
        self.orbFaded=NO;
        self.orb.alpha=1;
    }
    if(g.state==UIGestureRecognizerStateBegan || g.state==UIGestureRecognizerStateChanged) {
        _isPanning=YES;
        [self cancelOrbFade];
        self.orbFaded=NO;
        self.orb.alpha=1;
        
        CGFloat inwardDist = _panOriginalLeft ? (p.x - _panStartPoint.x) : (_panStartPoint.x - p.x);
        CGFloat verticalDist = fabs(p.y - _panStartPoint.y);
        if(inwardDist > _panMaxInwardDist) _panMaxInwardDist = inwardDist;
        if(verticalDist > _panMaxVerticalDist) _panMaxVerticalDist = verticalDist;
        // First real movement decides: mostly up/down moves the bead, mostly
        // sideways opens the wheel. Sideways means either way, so sliding toward
        // the edge counts exactly like sliding toward the centre.
        CGFloat horizontalDist=fabs(p.x - _panStartPoint.x);
        if(_panPending) {
            // One decision, taken once at the first real movement. Only a clearly
            // vertical drag moves the bead; everything else, including a diagonal
            // pull toward the centre, opens the wheel. Before, a pull whose vertical
            // part happened to cross the threshold first was taken as a move, which
            // is why an inward swipe sometimes dragged the bead instead.
            // 1.1.1: the decision waits for 18 points (one or two more samples, so a
            // finger that rolls vertically at the start no longer decides it) and only
            // a drag steeper than about 70 degrees (vertical >= horizontal*2.75) moves
            // the bead. The old 14 points / 1.4 took a 55 degree diagonal as a move.
            if(MAX(horizontalDist,verticalDist) < 18) return;
            _panPending=NO;
            if(verticalDist > horizontalDist*2.75) {
                _panIsRepositioning=YES;
                _suppressToggleAt=CACurrentMediaTime()+.35;
            } else {
                _panIsEdgeSwipe=YES;
            }
        }
        if(_panIsEdgeSwipe) {
            // v1.3: the bead no longer opens the wheel — the wheel belongs to
            // the edge handle (切换手势 = 侧滑轮盘). A sideways swipe on the
            // bead is simply nothing: it must not fall through to the
            // reposition or home thresholds below.
            return;
        }
        
        // 模式判定（将向内拉出与沿边缘上下滑动明确分离）：
        if(!_panIsRepositioning && !_panIsInwardPull) {
            int intent=FMBeadPanIntent(inwardDist,verticalDist);
            // The reposition branch below owns the compact moving capsule.
            if(intent==FMBeadPanMove) _panIsRepositioning = YES;
            else if(intent==FMBeadPanPull) _panIsInwardPull = YES;
        }
        
        // 在向内拉出过程中，若用户大幅垂直滑动，平滑切换为换位
        if(_panIsInwardPull && !_panIsRepositioning) {
            if(verticalDist > 38.0 && verticalDist > inwardDist * 1.4) {
                _panIsRepositioning = YES;
                _panIsInwardPull = NO;
            }
        }
        
        if(_panIsRepositioning) {
            [self stopDropletPull];
            if(_dropletPanelPrepared) [self removePanel];
            // A pull that turned into a slide drops the drawer it had started.
            if(_morphActive) [self abortDrawerMorph];
            [self.orb viewWithTag:9204].alpha=0;
            // === 换位模式：自由平移，毫秒级跟手 ===
            CGFloat w=self.window.bounds.size.width,h=self.window.bounds.size.height;
            // Off the wall the handle is a free pill: the capsule outline, in either style.
            FMHandleMetrics pill=FMOrbHandleMetrics(YES);
            CGFloat orbW=FMHandleFrameSize(pill).width,orbH=FMHandleFrameSize(pill).height;
            UIEdgeInsets safe=self.window.safeAreaInsets;
            CGFloat minX=orbW*.5,maxX=MAX(minX,w-orbW*.5);
            CGFloat minY=MAX(60,safe.top+6)+orbH/2;
            CGFloat maxY=MAX(minY,h-MAX(36,safe.bottom+8)-orbH/2);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.orb.bounds=CGRectMake(0,0,orbW,orbH);
            UIView *bead=[self.orb viewWithTag:9202];
            bead.frame=self.orb.bounds;
            FMApplyOrbOutline(self.orb,FMNotchFamilyPath(FMHandleNotchParams(pill,1,0,0)));
            // Keep the raised fill aligned with the pill.
            FMLayoutOrbCapsule(bead, self.left);
            for(CALayer *layer in bead.layer.sublayers)
                if([layer.name isEqualToString:@"fm.orb.capsule"]) layer.opacity=1;
            self.orbUpdateLine.hidden=NO;
            CGFloat scale=FMOrbScale();
            CGFloat beadReach=FMOrbStyleValue(@"orbHandleReach")*scale;
            CGFloat baseGap=!FMOrbHandleIsCapsule() ? FMOrbStyleValue(@"orbDropletBase")*scale : 0;
            CGFloat centerX=self.left ? (baseGap + beadReach*.5) : (beadReach*.5);
            self.orbUpdateLine.center=CGPointMake(centerX,orbH*.5);
            [self.orb viewWithTag:9204].alpha=0;
            [CATransaction commit];
            self.orb.center=CGPointMake(Clamp(p.x,minX,maxX),Clamp(p.y,minY,maxY));

        }
        // v1.3.2: _panUsesDroplet（水滴跟手）与 _panUsesMorph（微珠长抽屉）两个
        // Changed 死分支已删——旗标永远为 NO（见 Began 块注释）。
    } else if(g.state==UIGestureRecognizerStateEnded) {
        _isPanning=NO;
        _panPending=NO;
        // Releasing before the hold matured cancels the press timer, so a short
        // press can't open settings a moment after the finger has gone.
        // 1.1.3: the press is read first and then cleared in one place, so a swipe
        // (wheel, move, drawer pull) can no longer leave a press time behind that
        // the next tap would read as a hold.
        NSTimeInterval held=_orbTouchAt>0 ? CACurrentMediaTime()-_orbTouchAt : 0;
        BOOL holdBuzz=_holdReady;
        _pressGeneration++;
        [self clearOrbPress];
        // A press that never really travelled is a tap or a hold, never a swipe.
        // The pan cancelled the button's touch-up, so both are settled here.
        CGFloat tapDX=fabs(p.x-_panStartPoint.x);
        CGFloat tapDY=fabs(p.y-_panStartPoint.y);
        if(tapDX<6 && tapDY<6 && !_wheelActive) {
            BOOL buzz=holdBuzz;
            _pressGeneration++;      // cancel the press timer in either case
            if((buzz || held>=FMHoldOpenSeconds()) && !self.isOpen && !_morphActive && !self.settingsScreen) {
                // Held still long enough: the bead keeps its place, settings open.
                _suppressToggleAt=CACurrentMediaTime()+3;
                FMLog(@"gesture",[NSString stringWithFormat:@"hold-open %.2fs buzz=%d",held,(int)buzz]);
                if(!buzz) FMHaptic(UIImpactFeedbackStyleHeavy,.9);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.10*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                    [self openSettingsPresented];
                });
            } else if(!self.isOpen && !_morphActive) {
                // Short press: a tap, which opens the task switcher.
                [self toggleMenu:NO];
                _suppressToggleAt=CACurrentMediaTime()+0.9;
            }
            return;
        }
        CGPoint v = CGPointZero;
        @try {
            v = [g velocityInView:self.overlayView];
        } @catch(id e) {}
        CGFloat inwardV = _panOriginalLeft ? v.x : -v.x;
        CGFloat finalVerticalDist = fabs(p.y - _panStartPoint.y);
        CGFloat finalTotalDist = hypot(p.x - _panStartPoint.x, p.y - _panStartPoint.y);
        
        if(_panIsEdgeSwipe) {
            // v1.3: the wheel is not the bead's any more — a sideways swipe
            // ends as quietly as it lived.
            // v1.3.13: 向内快速轻扫 = 打开抽屉（和轻点同结果）。
            // v1.3.14 按实测反馈放宽触发：速度 600→350 点/秒、位移 28→18 点、
            // 允许轨迹更斜（垂直 < 水平×1.35，原来 0.8 太挑剔）——现在一甩
            // 就中。慢速大幅拉、往屏幕外扫、纯上下挪仍不触发。
            // 方向自适应贴边：珠子在右边缘往左扫、在左边缘往右扫都算「向内」。
            _panIsEdgeSwipe=NO;
            if(BoolPref(@"orbSwipeOpensDrawer",YES)
               && inwardV>=350 && _panMaxInwardDist>=18
               && finalVerticalDist < _panMaxInwardDist*1.35) {
                FMLog(@"gesture",@"swipe-open-drawer");
                FMHaptic(UIImpactFeedbackStyleLight,.35);
                [self toggleMenu:NO];
                _suppressToggleAt=CACurrentMediaTime()+0.9;
                return;
            }
            [self scheduleOrbFade];
            return;
        }
        
        if(_panIsRepositioning) {
            // === 移动位置模式：吸附最近边缘并持久化 ===
            self.left=self.orb.center.x<self.window.bounds.size.width*.5;
            ((FMHitButton *)self.orb).docksLeft=self.left;
            self.orbY=Clamp(self.orb.center.y/self.window.bounds.size.height,.1,.9);
            SetPref(@"onLeft",@(self.left));SetPref(@"orbY",@(self.orbY));
            if(UIAccessibilityIsReduceMotionEnabled()) {
                [self drawOrb];
            } else {
                UIButton *dragged=self.orb;
                CGPoint destination=CGPointMake(CGRectGetMidX([self orbFrame]),
                                                CGRectGetMidY([self orbFrame]));
                [UIView animateWithDuration:FMOrbStyleValue(@"orbSnapDuration") delay:0 usingSpringWithDamping:FMOrbStyleValue(@"orbSnapDamping")
                    initialSpringVelocity:.25 options:UIViewAnimationOptionBeginFromCurrentState
                    animations:^{dragged.center=destination;}
                    completion:^(BOOL finished){
                        if(!finished || self.orb!=dragged) return;
                        UIView *capsule=[dragged snapshotViewAfterScreenUpdates:NO];
                        capsule.frame=dragged.frame;capsule.userInteractionEnabled=NO;
                        [self.overlayView addSubview:capsule];
                        [self drawOrb];
                        UIButton *docked=self.orb;
                        CGFloat alpha=docked.alpha;docked.alpha=0;
                        [UIView animateWithDuration:FMOrbStyleValue(@"orbSnapDuration")*.8
                            delay:0 options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionAllowUserInteraction
                            animations:^{capsule.alpha=0;docked.alpha=alpha;}
                            completion:^(BOOL done){[capsule removeFromSuperview];}];
                    }];
            }
        } else {
            // v1.3.2: 原此处的 _panUsesDroplet 与 _morphActive&&_morphDragging 两个
            // 死分支已删（旗标永远为 NO / 抽屉打开时微珠不接收触摸）。兜底判定
            // 是唯一路径：按松手时的拉动距离判断。
            CGFloat pulled=_panOriginalLeft?(p.x-_panStartPoint.x):(_panStartPoint.x-p.x);
            if(FMDrawerShouldOpenAfterPull(pulled,FMQuietPullDistance(FMOrbScale()),inwardV,finalVerticalDist,finalTotalDist)) {
                if(!self.isOpen) {
                    if(_dropletPanelPrepared) [self openDrawerFromDroplet];
                    else [self toggle];
                }
            } else {
                if(_dropletPanelPrepared) [self removePanel];
                // 微珠没有动过，只恢复自动淡化
                [self scheduleOrbFade];
            }
        }
    }
    // v1.3.2: 函数尾部原有的 Cancelled/Failed 处理块已删——语法上不可达（函数
    // 开头已对同样状态提前 return），其 droplet/morph 清理逻辑属于死旗标链。
    } @finally {
        _panPreferences=_isPanning?FMSnapshot.values:nil;
        FMEndPreferenceSnapshot();
        // _panPending is NOT cleared here: this block runs after every single pan
        // callback, including the one that bailed out before the finger had moved
        // the 8 points needed to decide a direction. Clearing it here would drop
        // the decision and leave every later frame with no mode at all, which is
        // exactly why the bead could not be moved and the wheel never opened.
    }
}
// Dragging the open drawer toward its docking edge shrinks it back into the
// bead under the finger, and a flick or a long enough drag closes it.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if([gestureRecognizer isKindOfClass:UILongPressGestureRecognizer.class]) {
        // A long press over an app row belongs to the scrub lens (but not on a
        // close badge); anywhere else it still opens settings.
        CGPoint point=[gestureRecognizer locationInView:self.appsScroll];
        BOOL overRow=[self scrubRowIndexAtPoint:point]!=NSNotFound;
        if(gestureRecognizer.view!=self.appsScroll) return !overRow;
        UIView *hit=[self.appsScroll hitTest:point withEvent:nil];
        BOOL isInteractiveButton=[hit isKindOfClass:UIButton.class] || [hit isKindOfClass:UIControl.class] || hit.tag==9233;
        return self.isOpen && !_morphActive && overRow && !isInteractiveButton;
    }
    if(![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    if(!self.isOpen || _morphActive || FMPopMode()==2 || UIAccessibilityIsReduceMotionEnabled()) return NO;
    CGPoint move=[(UIPanGestureRecognizer *)gestureRecognizer translationInView:self.overlayView];
    // Only a deliberate horizontal drag toward the edge belongs to the drawer;
    // everything else stays with the list and its buttons.
    return fabs(move.x)>fabs(move.y)*1.2 && (self.left?move.x<0:move.x>0);
}
- (void)panelPan:(UIPanGestureRecognizer *)g {
    CGPoint p=[g locationInView:self.overlayView];
    if(g.state==UIGestureRecognizerStateBegan) {
        _panelDragStart=p.x;
        _panelDragLive=!_morphActive && self.isOpen && [self prepareDrawerMorph];
        if(!_panelDragLive) return;
        [self cancelOrbFade];
        _morphActive=YES;_morphDragging=YES;_morphOpening=NO;_morphFromBead=NO;
        _morphProgress=1;
        _popRevealed=YES;_popStarted=YES;
        [self.orb.layer removeAnimationForKey:@"opacity"];
        self.dismissLayer.userInteractionEnabled=NO;
        [self.overlayView bringSubviewToFront:self.orb];
        [self applyMorphProgress:1];
        return;
    }
    if(!_panelDragLive) return;
    CGFloat outward=self.left?_panelDragStart-p.x:p.x-_panelDragStart;
    if(g.state==UIGestureRecognizerStateChanged) {
        [self applyMorphProgress:FMRubberProgress(1-outward/_morphTravel)];
    } else if(g.state==UIGestureRecognizerStateEnded) {
        CGPoint v=[g velocityInView:self.overlayView];
        CGFloat outwardV=self.left?-v.x:v.x;
        BOOL close=FMDrawerShouldCloseAfterDrag(_morphProgress,outwardV,_morphTravel);
        if(close) [self commitDrawerClose];
        [self settleDrawerMorphOpen:!close velocity:-outwardV/_morphTravel];
    } else if(g.state==UIGestureRecognizerStateCancelled || g.state==UIGestureRecognizerStateFailed) {
        [self settleDrawerMorphOpen:YES velocity:0];
    }
}
// ---------------------------------------------------------------------------
// Long-press scrub, after the wloc dock: hold an app for 0.28 s and a glass lens
// appears under it; slide up and down and the lens follows, the app under it
// grows and ticks, and letting go switches to it. Dragging far past either side
// of the drawer turns letting go into a cancel.

- (UIControl *)switchControlIn:(UIView *)view {
    if([view isKindOfClass:UIControl.class] &&
       [[(UIControl *)view actionsForTarget:self forControlEvent:UIControlEventTouchUpInside]
            containsObject:NSStringFromSelector(@selector(switchFromRow:))]) return (UIControl *)view;
    for(UIView *child in view.subviews) {
        UIControl *found=[self switchControlIn:child];
        if(found) return found;
    }
    return nil;
}
// The app rows of the open list, top to bottom, and the control that switches to each.
- (NSArray<UIView *> *)scrubRowsWithControls:(NSArray<UIControl *> **)controls {
    NSMutableArray<UIView *> *rows=[NSMutableArray array];
    NSMutableArray<UIControl *> *found=[NSMutableArray array];
    for(UIView *view in self.appsScroll.subviews) {
        if(![view isKindOfClass:UIStackView.class]) continue;
        for(UIView *row in ((UIStackView *)view).arrangedSubviews) {
            UIControl *control=[self switchControlIn:row];
            if(!control) continue;
            [rows addObject:row];
            [found addObject:control];
        }
        break;
    }
    if(controls) *controls=found;
    return rows;
}
// point is in the scroll view's own coordinates.
- (NSUInteger)scrubRowIndexAtPoint:(CGPoint)point {
    return [self scrubRowIndexAtPoint:point rows:[self scrubRowsWithControls:nil]];
}
- (NSUInteger)scrubRowIndexAtPoint:(CGPoint)point rows:(NSArray<UIView *> *)rows {
    for(NSUInteger index=0;index<rows.count;index++)
        if(CGRectContainsPoint([rows[index] convertRect:rows[index].bounds toView:self.appsScroll],point)) return index;
    return NSNotFound;
}
// The lens: a soft light pill with a bright edge fading downward, like the dock's.
- (UIView *)scrubLensWithFrame:(CGRect)frame {
    CGFloat radius=frame.size.height*.34;
    UIView *lens=[[UIView alloc] initWithFrame:frame];
    lens.userInteractionEnabled=NO;
    lens.backgroundColor=[UIColor.whiteColor colorWithAlphaComponent:FMMenuDark()?.16:.26];
    lens.layer.cornerRadius=radius;
    lens.layer.cornerCurve=kCACornerCurveContinuous;
    lens.layer.shadowColor=UIColor.blackColor.CGColor;
    lens.layer.shadowOpacity=.18;
    lens.layer.shadowRadius=8;
    lens.layer.shadowOffset=CGSizeMake(0,2);
    CAGradientLayer *edge=[CAGradientLayer layer];
    edge.frame=lens.bounds;
    edge.colors=@[(id)[UIColor.whiteColor colorWithAlphaComponent:.9].CGColor,
                  (id)[UIColor.whiteColor colorWithAlphaComponent:.2].CGColor];
    CAShapeLayer *ring=[CAShapeLayer layer];
    ring.frame=lens.bounds;
    ring.path=[UIBezierPath bezierPathWithRoundedRect:CGRectInset(lens.bounds,.45,.45) cornerRadius:radius].CGPath;
    ring.fillColor=UIColor.clearColor.CGColor;
    ring.strokeColor=UIColor.blackColor.CGColor;
    ring.lineWidth=.9;
    edge.mask=ring;
    [lens.layer addSublayer:edge];
    return lens;
}
// The app's name floats beside the lens, on the side away from the wall. The
// standard list already shows names, so only the icon-only list needs it.
- (void)updateScrubLabel {
    [_scrubLabel removeFromSuperview];
    _scrubLabel=nil;
    if(!BoolPref(@"compactMode",NO) || !_scrubLens || _scrubCancelling ||
       _scrubIndex<0 || _scrubIndex>=(NSInteger)_scrubControls.count) return;
    NSDictionary *app=objc_getAssociatedObject(_scrubControls[_scrubIndex],@selector(switchFromRow:));
    UILabel *text=[self label:FMAppRowTitle(app) size:13 weight:UIFontWeightSemibold];
    text.numberOfLines=1;
    CGFloat width=MIN(190,[text sizeThatFits:CGSizeMake(190,30)].width)+24;
    UIView *holder=[[UIView alloc] initWithFrame:CGRectMake(0,0,width,30)];
    holder.userInteractionEnabled=NO;
    holder.layer.shadowColor=UIColor.blackColor.CGColor;
    holder.layer.shadowOpacity=.15;
    holder.layer.shadowRadius=6;
    holder.layer.shadowOffset=CGSizeMake(0,2);
    UIView *capsule=[self glass:holder.bounds radius:15 strong:NO];
    [holder addSubview:capsule];
    text.frame=CGRectMake(12,0,width-24,30);
    [FMGlassContent(capsule) addSubview:text];
    CGRect panel=self.panel.frame;
    CGFloat x=self.left?CGRectGetMaxX(panel)+8:CGRectGetMinX(panel)-8-width;
    CGPoint center=[_scrubLens.superview convertPoint:_scrubLens.center toView:self.overlayView];
    holder.frame=CGRectMake(x,center.y-15,width,30);
    [self.overlayView addSubview:holder];
    _scrubLabel=holder;
}
// The app under the lens grows; the one it left settles back.
- (void)scrubFocus:(NSInteger)index previous:(NSInteger)previous {
    BOOL calm=UIAccessibilityIsReduceMotionEnabled();
    NSInteger affected[]={previous,index};
    for(NSUInteger i=0;i<2;i++) {
        NSInteger row=affected[i];
        if(row<0 || row>=(NSInteger)_scrubRows.count) continue;
        UIView *icon=[_scrubRows[row] viewWithTag:9233];
        CGAffineTransform want=(NSInteger)row==index?CGAffineTransformMakeScale(1.16,1.16):CGAffineTransformIdentity;
        if(!icon || CGAffineTransformEqualToTransform(icon.transform,want)) continue;
        if(calm) icon.transform=want;
        else [UIView animateWithDuration:.4 delay:0 usingSpringWithDamping:.7 initialSpringVelocity:0
                options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
                animations:^{ icon.transform=want; } completion:nil];
    }
    [self updateScrubLabel];
}
- (void)beginScrub:(UILongPressGestureRecognizer *)g {
    UIView *glass=[self.panel viewWithTag:9230],*content=FMGlassContent(glass);
    NSArray<UIControl *> *controls=nil;
    NSArray<UIView *> *rows=[self scrubRowsWithControls:&controls];
    NSUInteger found=[self scrubRowIndexAtPoint:[g locationInView:self.appsScroll] rows:rows];
    if(!glass || content==glass || found==NSNotFound || !self.isOpen || _morphActive) return;
    [glass layoutIfNeeded];
    _scrubRows=rows;_scrubControls=controls;
    _scrubStack=(FMAppRowsStack *)rows[found].superview;
    _scrubEdges=nil;
    _scrubViewport=[self.appsScroll convertRect:self.appsScroll.bounds toView:glass];
    _scrubIndex=(NSInteger)found;
    _scrubCancelling=NO;_scrubActive=YES;
    _scrubPoint=[g locationInView:glass];
    _scrubStartY=_scrubPoint.y;
    CGRect box=CGRectInset([rows[found] convertRect:rows[found].bounds toView:glass],-3,-3);
    _scrubHalf=box.size.height*.5;
    [self scrubMeasure];
    UIView *lens=[self scrubLensWithFrame:box];
    lens.center=CGPointMake(CGRectGetMidX(box),FMScrubLensCenter(_scrubPoint.y,_scrubFirstMid,_scrubLastMid));
    // Icon-only rows are clear, so the lens goes under them like the dock's;
    // the standard rows are cards, so there it goes over them.
    if(BoolPref(@"compactMode",NO)) [content insertSubview:lens belowSubview:self.appsScroll];
    else [content insertSubview:lens aboveSubview:self.appsScroll];
    _scrubLens=lens;
    lens.alpha=0;
    if(UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:.15 animations:^{ lens.alpha=1; }];
    } else {
        lens.transform=CGAffineTransformMakeScale(.7,.7);
        [UIView animateWithDuration:.5 delay:0 usingSpringWithDamping:.72 initialSpringVelocity:0
            options:UIViewAnimationOptionAllowUserInteraction
            animations:^{ lens.alpha=1;lens.transform=CGAffineTransformIdentity; } completion:nil];
    }
    [self scrubFocus:_scrubIndex previous:-1];
    FMHaptic(UIImpactFeedbackStyleSoft,.45);
}
// Scroll offsets change the viewport, while row edges stay in stack coordinates.
- (void)scrubMeasure {
    FMAppRowsStack *stack=_scrubStack;
    UIView *glass=[self.panel viewWithTag:9230];
    NSUInteger count=_scrubRows.count;
    if(!stack || !glass || !count) return;
    if(!_scrubEdges || stack.layoutGeneration!=_scrubLayoutGeneration) {
        NSMutableData *edges=[NSMutableData dataWithLength:2*count*sizeof(CGFloat)];
        CGFloat *values=edges.mutableBytes;
        for(NSUInteger i=0;i<count;i++) {
            CGRect frame=_scrubRows[i].frame;
            values[i]=CGRectGetMinY(frame);
            values[count+i]=CGRectGetMaxY(frame);
        }
        _scrubEdges=edges;
        _scrubLayoutGeneration=stack.layoutGeneration;
    }
    UIScrollView *scroll=self.appsScroll;
    _scrubViewport=[scroll convertRect:scroll.bounds toView:glass];
    CGRect visible=[scroll convertRect:scroll.bounds toView:stack];
    const CGFloat *tops=_scrubEdges.bytes,*bottoms=tops+count;
    NSUInteger low=0,high=count;
    while(low<high) {
        NSUInteger mid=low+(high-low)/2;
        if(bottoms[mid]<=CGRectGetMinY(visible)) low=mid+1; else high=mid;
    }
    NSUInteger first=low;
    high=count;
    while(low<high) {
        NSUInteger mid=low+(high-low)/2;
        if(tops[mid]<CGRectGetMaxY(visible)) low=mid+1; else high=mid;
    }
    _scrubFirstMid=CGRectGetMinY(_scrubViewport)+_scrubHalf;
    _scrubLastMid=CGRectGetMaxY(_scrubViewport)-_scrubHalf;
    if(first<low) {
        NSUInteger last=low-1;
        CGPoint a=[stack convertPoint:CGPointMake(0,(tops[first]+bottoms[first])*.5) toView:glass];
        CGPoint b=[stack convertPoint:CGPointMake(0,(tops[last]+bottoms[last])*.5) toView:glass];
        _scrubFirstMid=MAX(_scrubFirstMid,a.y);
        _scrubLastMid=MIN(_scrubLastMid,b.y);
    }
}
- (NSInteger)scrubIndexAtLensY:(CGFloat)y {
    if(!_scrubEdges || !_scrubStack || y<CGRectGetMinY(_scrubViewport) || y>=CGRectGetMaxY(_scrubViewport)) return _scrubIndex;
    UIView *glass=[self.panel viewWithTag:9230];
    CGFloat local=[_scrubStack convertPoint:CGPointMake(0,y) fromView:glass].y;
    const CGFloat *tops=_scrubEdges.bytes;
    return FMScrubIndexAtY(local,tops,tops+_scrubRows.count,_scrubRows.count,_scrubIndex);
}
// Puts the focus and the lens where the finger is, and on whichever row is now under the
// lens when the list has moved beneath a finger that stayed put.
- (void)refreshScrub {
    UIView *glass=[self.panel viewWithTag:9230];
    if(!glass || !_scrubLens) return;
    [self scrubMeasure];
    CGPoint point=_scrubPoint;
    CGFloat lensY=FMScrubLensCenter(point.y,_scrubFirstMid,_scrubLastMid);
    NSInteger index=[self scrubIndexAtLensY:lensY];
    BOOL outside=FMScrubIsOutside(point.x,CGRectGetWidth(glass.bounds));
    NSInteger previous=_scrubIndex;
    BOOL moved=index!=previous,flipped=outside!=_scrubCancelling;
    _scrubIndex=index;
    _scrubCancelling=outside;
    if(moved) {
        // A lighter tick than the open/close confirmation so a scrub reads as texture.
        FMHaptic(UIImpactFeedbackStyleLight,.22);
        [self scrubFocus:index previous:previous];
    } else if(flipped) [self updateScrubLabel];
    // The lens follows the finger on a short spring; leaving the drawer shrinks and dims it.
    UIView *lens=_scrubLens;
    if(fabs(lens.center.y-lensY)<.01 && !flipped) return;
    CGPoint center=CGPointMake(lens.center.x,lensY);
    CGAffineTransform shape=outside?CGAffineTransformMakeScale(.85,.85):CGAffineTransformIdentity;
    CGFloat alpha=outside?.45:1;
    void (^follow)(void)=^{
        lens.center=center;lens.transform=shape;lens.alpha=alpha;
        if(self->_scrubLabel) {
            CGPoint inOverlay=[lens.superview convertPoint:center toView:self.overlayView];
            self->_scrubLabel.center=CGPointMake(self->_scrubLabel.center.x,inOverlay.y);
        }
    };
    if(UIAccessibilityIsReduceMotionEnabled()) follow();
    else [UIView animateWithDuration:.25 delay:0 usingSpringWithDamping:.8 initialSpringVelocity:0
            options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
            animations:follow completion:nil];
}
- (void)moveScrub:(UILongPressGestureRecognizer *)g {
    UIView *glass=[self.panel viewWithTag:9230];
    if(!glass || !_scrubLens) return;
    _scrubPoint=[g locationInView:glass];
    [self refreshScrub];
    [self updateScrubAutoScroll];
}
// The list's scrollable range, as content offsets.
- (void)scrubScrollRangeLow:(CGFloat *)low high:(CGFloat *)high {
    UIScrollView *scroll=self.appsScroll;
    *low=-scroll.adjustedContentInset.top;
    *high=MAX(*low,scroll.contentSize.height-scroll.bounds.size.height+scroll.adjustedContentInset.bottom);
}
// How fast the finger is asking the list to scroll right now: zero unless it is pushing
// toward an end that can still move.
- (CGFloat)scrubAutoScrollSpeed {
    UIScrollView *scroll=self.appsScroll;
    if(!_scrubActive || !scroll) return 0;
    CGFloat speed=FMScrubScrollSpeed(_scrubPoint.y,CGRectGetMinY(_scrubViewport),CGRectGetMaxY(_scrubViewport),_scrubStartY);
    CGFloat low,high,offset=scroll.contentOffset.y;
    [self scrubScrollRangeLow:&low high:&high];
    return (speed<0 && offset>low+.01) || (speed>0 && offset<high-.01)?speed:0;
}
// A finger pushing toward the top or bottom of the list keeps scrolling it, one frame at
// a time, for as long as it stays there (or until the end of the list).
- (void)updateScrubAutoScroll {
    if([self scrubAutoScrollSpeed]==0) {
        [_scrubLink invalidate];
        _scrubLink=nil;
        return;
    }
    if(_scrubLink) return;
    _scrubScrollTick=0;
    _scrubLink=[CADisplayLink displayLinkWithTarget:self selector:@selector(scrubScrollFrame:)];
    [_scrubLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)scrubScrollFrame:(CADisplayLink *)link {
    UIScrollView *scroll=self.appsScroll;
    // The list went away under the finger (the scene detached): nothing left to scroll.
    if(!scroll || !_scrubLens) { [self endScrubAnimated:NO]; return; }
    CGFloat speed=[self scrubAutoScrollSpeed];
    CFTimeInterval dt=_scrubScrollTick>0?MIN(link.timestamp-_scrubScrollTick,1/20.):1/60.;
    _scrubScrollTick=link.timestamp;
    if(speed==0) { [self updateScrubAutoScroll]; return; }
    CGFloat low,high;
    [self scrubScrollRangeLow:&low high:&high];
    scroll.contentOffset=CGPointMake(scroll.contentOffset.x,Clamp(scroll.contentOffset.y+speed*dt,low,high));
    [self refreshScrub];
}

- (void)endScrubAnimated:(BOOL)animated {
    if(!_scrubActive && !_scrubLens && !_scrubLabel) return;
    UIView *lens=_scrubLens,*label=_scrubLabel;
    NSArray<UIView *> *rows=_scrubRows;
    _scrubActive=NO;_scrubCancelling=NO;
    _scrubLens=nil;_scrubLabel=nil;_scrubRows=nil;_scrubControls=nil;_scrubEdges=nil;_scrubStack=nil;
    [_scrubLink invalidate];
    _scrubLink=nil;
    void (^settle)(void)=^{
        for(UIView *row in rows) [row viewWithTag:9233].transform=CGAffineTransformIdentity;
    };
    if(animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:.4 delay:0 usingSpringWithDamping:.7 initialSpringVelocity:0
            options:UIViewAnimationOptionBeginFromCurrentState animations:settle completion:nil];
        [UIView animateWithDuration:.16 delay:0
            options:UIViewAnimationOptionCurveEaseOut|UIViewAnimationOptionBeginFromCurrentState
            animations:^{ lens.alpha=0;label.alpha=0; }
            completion:^(BOOL finished) { [lens removeFromSuperview];[label removeFromSuperview]; }];
    } else {
        settle();
        [lens removeFromSuperview];
        [label removeFromSuperview];
    }
}
// Letting go on an app switches to it, exactly as tapping it would; letting go
// after dragging off the side, or on the app already running, does nothing.
- (void)finishScrub:(BOOL)commit {
    if(!_scrubActive) return;
    UIControl *target=nil;
    if(commit && !_scrubCancelling && _scrubIndex>=0 && _scrubIndex<(NSInteger)_scrubControls.count)
        target=_scrubControls[_scrubIndex];
    [self endScrubAnimated:YES];
    if(target.enabled) [target sendActionsForControlEvents:UIControlEventTouchUpInside];
}
- (void)scrubPress:(UILongPressGestureRecognizer *)g {
    if(g.state==UIGestureRecognizerStateBegan) [self beginScrub:g];
    else if(!_scrubActive) return;
    else if(g.state==UIGestureRecognizerStateChanged) [self moveScrub:g];
    else if(g.state==UIGestureRecognizerStateEnded) [self finishScrub:YES];
    else if(g.state==UIGestureRecognizerStateCancelled || g.state==UIGestureRecognizerStateFailed) [self finishScrub:NO];
}
- (void)appIconHold:(UILongPressGestureRecognizer *)g {
    if(g.state==UIGestureRecognizerStateBegan) {
        NSDictionary *app=objc_getAssociatedObject(g, @selector(appIconHold:));
        [self toggleAppHide:app];
    }
}
- (void)holdHomeButton:(UILongPressGestureRecognizer *)gesture {
    if(gesture.state!=UIGestureRecognizerStateBegan) return;
    FMHaptic(UIImpactFeedbackStyleLight,.40);
    FMLog(@"settings-gesture",@"home-button-long-press");
    [self openSettings];
}
- (void)sortDrag:(UILongPressGestureRecognizer *)gesture {
    if(!self.manageRows.count) return;
    UIView *sourceRow=gesture.view;
    NSDictionary *app=objc_getAssociatedObject(sourceRow,@selector(sortDrag:));
    if(!app || ![sourceRow.superview isKindOfClass:UIStackView.class]) return;
    UIStackView *group=(UIStackView *)sourceRow.superview;
    NSMutableDictionary *state=objc_getAssociatedObject(gesture,@selector(sortDrag:));
    CGPoint finger=[gesture locationInView:group];
    if(gesture.state==UIGestureRecognizerStateBegan) {
        [group layoutIfNeeded];
        NSUInteger original=[group.arrangedSubviews indexOfObjectIdenticalTo:sourceRow];
        if(original==NSNotFound) return;
        UIView *lifted=[sourceRow snapshotViewAfterScreenUpdates:NO];
        if(!lifted) {
            // Detached/transitioning UIKit views can return nil here. Draw
            // the row into an image so the drag still has a lifted surface.
            UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc]
                initWithSize:sourceRow.bounds.size];
            UIImage *snapshot=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context){
                [sourceRow.layer renderInContext:context.CGContext];
            }];
            lifted=[[UIImageView alloc] initWithImage:snapshot];
        }
        lifted.frame=sourceRow.frame;
        lifted.userInteractionEnabled=NO;
        lifted.layer.cornerRadius=13;
        lifted.layer.masksToBounds=NO;
        lifted.layer.shadowColor=UIColor.blackColor.CGColor;
        lifted.layer.shadowOpacity=.20;
        lifted.layer.shadowRadius=11;
        lifted.layer.shadowOffset=CGSizeMake(0,5);
        // Keep the original arranged row in the stack as a real 68pt slot.
        // Only its contents are hidden: moving that slot makes neighbors
        // animate away and leaves a clearly visible destination vacancy.
        for(UIView *child in sourceRow.subviews) child.alpha=0;
        sourceRow.backgroundColor=[FMAccent() colorWithAlphaComponent:.095];
        sourceRow.layer.cornerRadius=12;
        sourceRow.layer.borderWidth=.9;
        sourceRow.layer.borderColor=[FMAccent() colorWithAlphaComponent:.36].CGColor;
        [group addSubview:lifted];
        [group bringSubviewToFront:lifted];
        state=[@{@"group":group,@"lifted":lifted,
                 @"startY":@(finger.y),@"centerY":@(CGRectGetMidY(sourceRow.frame)),
                 @"original":@(original),@"index":@(original)} mutableCopy];
        objc_setAssociatedObject(gesture,@selector(sortDrag:),state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        FMHaptic(UIImpactFeedbackStyleLight,.40);
        FMLog(@"menu-reorder-start",FMAppKey(app));
    } else if(gesture.state==UIGestureRecognizerStateChanged && state) {
        UIView *lifted=state[@"lifted"];
        CGFloat y=[state[@"centerY"] doubleValue]+finger.y-[state[@"startY"] doubleValue];
        lifted.center=CGPointMake(CGRectGetMidX(sourceRow.frame),y);
        // Compute insertion against real, untransformed row frames, rather
        // than against the floating snapshot. The vacancy travels live.
        NSUInteger destination=0;
        for(UIView *row in group.arrangedSubviews) {
            if(row==sourceRow) continue;
            if(y>CGRectGetMidY(row.frame)) destination++;
        }
        if(destination!=[state[@"index"] unsignedIntegerValue]) {
            [group layoutIfNeeded];
            [group insertArrangedSubview:sourceRow atIndex:destination];
            state[@"index"]=@(destination);
            [UIView animateWithDuration:.23 delay:0
                options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionCurveEaseInOut
                animations:^{ [group layoutIfNeeded]; }
                completion:nil];
            // A subtle tick signals the slot has moved, not every frame.
            FMHaptic(UIImpactFeedbackStyleLight,.22);
        }
    } else if(gesture.state==UIGestureRecognizerStateEnded ||
              gesture.state==UIGestureRecognizerStateCancelled ||
              gesture.state==UIGestureRecognizerStateFailed) {
        BOOL cancelled=gesture.state!=UIGestureRecognizerStateEnded;
        NSArray *items=[self visibleApps];
        NSUInteger from=[items indexOfObject:app];
        NSUInteger destination=from;
        if(state) {
            NSUInteger index=[state[@"index"] unsignedIntegerValue];
            destination=cancelled?[state[@"original"] unsignedIntegerValue]:index;
            if(cancelled && destination!=index) {
                [group layoutIfNeeded];
                [group insertArrangedSubview:sourceRow atIndex:destination];
                [UIView animateWithDuration:.20 delay:0
                    options:UIViewAnimationOptionBeginFromCurrentState
                    animations:^{ [group layoutIfNeeded]; } completion:nil];
            }
        } else if(!cancelled) {
            // Also support interruption/recovery if a recognizer has no
            // matching Began callback; never leave the app unmovable.
            UIView *surface=self.settingsNavigation.topViewController.view ?: self.panel;
            if(!surface) return;
            CGPoint location=[gesture locationInView:surface];
            NSUInteger insertion=0;
            for(NSUInteger i=0;i<self.manageRows.count;i++) {
                if(i==from) continue;
                UIView *row=self.manageRows[i];
                CGRect rect=[row convertRect:row.bounds toView:surface];
                if(location.y>CGRectGetMidY(rect)) insertion=i+1;
            }
            destination=insertion>from?insertion-1:insertion;
        }
        if(!cancelled && from!=NSNotFound && destination!=NSNotFound &&
           destination<items.count && from!=destination) {
            NSMutableArray *order=[NSMutableArray arrayWithCapacity:items.count];
            for(NSDictionary *item in items) [order addObject:FMAppKey(item)];
            NSString *moving=order[from];
            [order removeObjectAtIndex:from];
            [order insertObject:moving atIndex:destination];
            SetPref(@"menuOrder",order);
            FMLog(@"menu-reordered",@"animated-slot");
        }
        if(state) {
            UIView *lifted=state[@"lifted"];
            objc_setAssociatedObject(gesture,@selector(sortDrag:),nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [group layoutIfNeeded];
            [UIView animateWithDuration:.22 delay:0
                options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionCurveEaseOut
                animations:^{
                    lifted.frame=sourceRow.frame;
                    lifted.alpha=.93;
                } completion:^(BOOL finished) {
                    [lifted removeFromSuperview];
                    for(UIView *child in sourceRow.subviews) child.alpha=1;
                    sourceRow.backgroundColor=UIColor.clearColor;
                    sourceRow.layer.borderWidth=0;
                    sourceRow.layer.borderColor=nil;
                    sourceRow.layer.cornerRadius=0;
                    [self refreshUI];
                }];
        } else if(!cancelled) [self refreshUI];
    }
}

@end

