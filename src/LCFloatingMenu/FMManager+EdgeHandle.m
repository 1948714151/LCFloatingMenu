// FMManager+EdgeHandle.m — 侧滑轮盘的边缘把手：绘制、贴边定位、拖动状态机、长按设置。
//
// 「切换手势」三选一里选了侧滑轮盘（switchGesture==2）时，微珠、边缘热区、抽屉全部
// 退场，屏幕上只剩这个把手；按住往里拉出转盘（转盘本体在 LCOrbitWheel，形状三参数
// 在设置页调），沿弧滑选、松手打开、推过黄弧回桌面；沿边拖动换位置（高度和左右边
// 记住），长按进设置。
//
// v1.3.1: 1.2.x 的小弧太小不好抓——把手加到 26×76 的胶囊，热区 60×120（贴边向内
// 60 点、沿边 120 点都算按到），面积约为小弧的 2.3 倍；按下轻放大给反馈。
#import "FMInternal.h"

// 热区（含透明抓取边距），点。可视部分就是微珠本珠——同一套画法、同一个
// 尺寸（直接读微珠的样式设置，侧边栏里调成什么样把手就是什么样）。
// v1.3.18.9: 定义挪到本文件，声明在 FMInternal.h——呼出热区窗同形同位共用。
const CGFloat FMEdgeHandleHitWidth = 60.0;
const CGFloat FMEdgeHandleHitHeight = 120.0;

// v1.3.24: 记录手指真实按下点（touchesBegan），不用 pan 的 Began 回调里恒为 0 的位移。
@interface FMEdgeZoneTouchView : UIView
@property(nonatomic,assign) CGPoint touchDownPoint;
@end
@implementation FMEdgeZoneTouchView
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t=[touches anyObject];
    if(t) self.touchDownPoint=[t locationInView:self];
    [super touchesBegan:touches withEvent:event];
}
@end

@implementation FMManager (EdgeHandle)

// ---- 位置：左右边 + 沿边高度（0 顶、1 底），存共享偏好，跨启动记住。
// 键沿用 1.2.x 的 railLeft / railAnchor：装过 1.2.x 的老位置直接回来。

- (BOOL)edgeHandleLeft { return BoolPref(@"railLeft",NO); }
- (CGFloat)edgeHandleAnchor { return Clamp(FloatPref(@"railAnchor",.5),.12,.88); }

// 沿边可用高度（避开上下安全区，再留一点呼吸），与 anchorForY: 互为逆运算。
- (CGFloat)edgeHandleUsableHeight {
    UIView *host=self.overlayView;
    CGFloat top=host.safeAreaInsets.top, bottom=host.safeAreaInsets.bottom;
    CGFloat usable=host.bounds.size.height-top-bottom-34;
    if(usable<200) usable=MAX(200,host.bounds.size.height-top-bottom);
    return usable;
}
- (CGFloat)edgeHandleAnchorForY:(CGFloat)y {
    UIView *host=self.overlayView;
    return Clamp((y-host.safeAreaInsets.top-17)/[self edgeHandleUsableHeight],.12,.88);
}
- (CGPoint)edgeHandleCenter {
    UIView *host=self.overlayView;
    BOOL left=[self edgeHandleLeft];
    CGFloat y=host.safeAreaInsets.top+17+[self edgeHandleAnchor]*[self edgeHandleUsableHeight];
    CGFloat x=left?FMEdgeHandleHitWidth*.5:host.bounds.size.width-FMEdgeHandleHitWidth*.5;
    return CGPointMake(x,y);
}

// 把手的可视层：就是微珠的样子——同一套画法（边缘光、玻璃、缺口轮廓、胶囊渐变、
// 主题色投影、描边）。尺寸和透明度是把手自己的设置（凸出宽度/长度/透明度三根
// 滑杆，默认长度 56 比微珠短）；圆角曲线等家族细节仍跟微珠的样式设置走。
// 注意不能直接用 FMApplySideNotch——它内部按微珠自己的设置取形，跟把手自己
// 的尺寸对不上时蒙版会整个失效，玻璃渲染成一条白色矩形（首版的 bug）。这里
// 照它的 collapsed 分支，用把手自己的规格生成轮廓，蒙版自带 frame。
- (void)edgeHandleBuildVisualInView:(UIView *)hit left:(BOOL)left {
    // 把手自己的规格：凸出宽度/长度可调（v1.3.18.2 起横竖屏各一套）；
    // 软硬/圆角跟微珠设置。
    FMHandleMetrics m=FMHandleMetricsFor(Clamp(FMHandleFloat(self.window,@"edgeHandleReach",22),12,34),
                                         Clamp(FMHandleFloat(self.window,@"edgeHandleLength",56),40,120),
                                         FMOrbStyleValue(@"orbSoftness"),
                                         FMOrbHandleIsCapsule(),
                                         FMOrbStyleValue(@"orbCapsuleCorner"));
    CGSize size=FMHandleFrameSize(m);
    // v1.3.18.12: 「把手透明度」= 胶囊主题色浓度（默认 50%），100% ≈ 纯主题色。
    CGFloat alpha=Clamp(FMHandleFloat(self.window,@"edgeHandleAlpha",.5),.2,1);
    // 贴墙摆：左边贴热区左缘，右边贴热区右缘，垂直居中。
    CGRect f=CGRectMake(left?0:hit.bounds.size.width-size.width,
                        (hit.bounds.size.height-size.height)*.5,
                        size.width,size.height);
    UIView *body=[[UIView alloc] initWithFrame:f];
    body.tag=9401;
    body.userInteractionEnabled=NO;
    // 投影挂在 body 层上（和微珠一样带主题色），shadowPath 由缺口轮廓设置。
    body.layer.shadowColor=FMAccent().CGColor;
    body.layer.shadowOpacity=.24;
    body.layer.shadowRadius=6;
    body.layer.shadowOffset=CGSizeMake(0,1);
    [hit addSubview:body];
    // v1.3.18.13: 白色边缘光垫底退役——把手视觉收敛为「液态玻璃底子 + 主题色」，
    // 白色装饰（表面高光/黑白描边/白色边缘光）全部清掉；微珠不受影响。
    // 缺口轮廓：基础路径贴右墙（参数 left=0/top=0，框架=自身尺寸），贴左墙时水平镜像。
    UIBezierPath *outline=FMNotchFamilyPath(FMHandleNotchParams(m,1,0,0));
    if(left) [outline applyTransform:CGAffineTransformMake(-1,0,0,1,size.width,0)];
    // 玻璃 + 轮廓蒙版 + 描边（FMApplySideNotch 的 collapsed 分支，按把手规格重走）。
    UIView *glass=[self glass:body.bounds radius:body.bounds.size.width*.5 strong:NO];
    glass.tag=9402;
    glass.userInteractionEnabled=NO;
    CAShapeLayer *clip=[CAShapeLayer layer];
    clip.frame=body.bounds;
    clip.path=outline.CGPath;
    glass.layer.cornerRadius=0;
    glass.layer.borderWidth=0;
    glass.layer.mask=clip;
    body.layer.shadowPath=outline.CGPath;
    CAShapeLayer *rim=[CAShapeLayer layer];
    rim.frame=body.bounds;
    rim.path=outline.CGPath;
    rim.fillColor=UIColor.clearColor.CGColor;
    // v1.3.18.13: 描边改主题色（原深色模式白/浅色模式黑），玻璃质感保留。
    rim.strokeColor=[FMAccent() colorWithAlphaComponent:(FMMenuDark()?.42:.32)].CGColor;
    rim.lineWidth=.7;
    [glass.layer addSublayer:rim];
    CAGradientLayer *capsule=[CAGradientLayer layer];
    capsule.frame=CGRectMake(0,(body.bounds.size.height-size.height)*.5,
                             m.reach,size.height);
    // v1.3.18.13: 视觉=液态玻璃 + 主题色胶囊；白高光已删。「把手透明度」=
    // 胶囊主题色浓度，100%（alpha=1）≈ 纯主题色（0.90），越低越透出玻璃。
    UIColor *accent=FMAccent();
    capsule.colors=FMMenuDark()?@[(id)[accent colorWithAlphaComponent:.95*alpha].CGColor,
                                  (id)[accent colorWithAlphaComponent:.55*alpha].CGColor,
                                  (id)[accent colorWithAlphaComponent:.75*alpha].CGColor]:
                                 @[(id)[accent colorWithAlphaComponent:.90*alpha].CGColor,
                                   (id)[accent colorWithAlphaComponent:.50*alpha].CGColor,
                                   (id)[accent colorWithAlphaComponent:.70*alpha].CGColor];
    capsule.locations=@[@0,@.52,@1];
    capsule.startPoint=CGPointMake(left?1:0,0);capsule.endPoint=CGPointMake(left?0:1,1);
    capsule.cornerCurve=kCACornerCurveCircular;
    CGFloat radius=m.reach*.5*FMOrbStyleValue(@"orbCapsuleCorner");
    CAShapeLayer *pillMask=[CAShapeLayer layer];
    pillMask.frame=capsule.bounds;
    pillMask.path=[UIBezierPath bezierPathWithRoundedRect:capsule.bounds cornerRadius:radius].CGPath;
    capsule.mask=pillMask;
    [glass.layer addSublayer:capsule];
    [body addSubview:glass];
}

// 胶囊贴哪条边就把可视部分换到热区的哪一侧（拖动跨中线时跟着翻）。
- (void)edgeHandleApplySide:(BOOL)left {
    UIView *hit=_edgeHandleHandle;
    if(!hit) return;
    // 半圆的平边永远贴边：换边就是拆掉视觉层按新边重建。
    // 热区贴边侧跟着翻（FMEdgeHandleHitView 按 docksLeft 决定余量加在哪侧）。
    if([hit isKindOfClass:FMEdgeHandleHitView.class]) ((FMEdgeHandleHitView *)hit).docksLeft=left;
    for(UIView *sub in [hit.subviews copy]) [sub removeFromSuperview];
    [self edgeHandleBuildVisualInView:hit left:left];
}

// v1.3.7: 把手样式实时预览——和 edgeHandleBuildVisualInView:left: 同一套画法
// （边缘光、缺口轮廓蒙版、玻璃、胶囊渐变、主题色投影、描边），但三个规格
// 用传入值：轮盘设置页「把手样式」的滑杆拖动时按当前值重建，拖到哪画到哪。
// 贴边方向跟真实把手一致（读 railLeft 预设），墙在预览卡片的对应侧。
- (void)buildEdgeHandlePreviewInView:(UIView *)host reach:(CGFloat)reach length:(CGFloat)length alpha:(CGFloat)alpha {
    if(!host) return;
    for(UIView *sub in [host.subviews copy]) [sub removeFromSuperview];
    FMHandleMetrics m=FMHandleMetricsFor(Clamp(reach,12,34),
                                         Clamp(length,40,120),
                                         FMOrbStyleValue(@"orbSoftness"),
                                         FMOrbHandleIsCapsule(),
                                         FMOrbStyleValue(@"orbCapsuleCorner"));
    CGSize size=FMHandleFrameSize(m);
    if(size.width<=0 || size.height<=0 || host.bounds.size.height<=0) return;
    CGFloat a=Clamp(alpha,.2,1);
    BOOL left=[self edgeHandleLeft];
    // 居中摆、两侧留边距（预览卡片当「屏幕」，宽度不够时整体等比缩小）。
    CGFloat margin=MAX(6,size.width*.35);
    CGFloat maxW=host.bounds.size.width-margin*2;
    CGFloat scale=MIN(1,maxW/MAX(size.width,1));
    CGFloat w=size.width*scale,h=size.height*scale;
    CGRect f=CGRectMake(host.bounds.size.width*.5-w*.5,
                        host.bounds.size.height*.5-h*.5,w,h);
    UIView *body=[[UIView alloc] initWithFrame:f];
    body.userInteractionEnabled=NO;
    body.tag=9401;
    // 投影（微珠同款主题色）。
    body.layer.shadowColor=FMAccent().CGColor;
    body.layer.shadowOpacity=.24;
    body.layer.shadowRadius=6;
    body.layer.shadowOffset=CGSizeMake(0,1);
    [host addSubview:body];
    // v1.3.18.13: 预览与真把手同画法——白色边缘光垫底退役。
    // 缺口轮廓：基础路径贴右墙（参数 left=0/top=0，框架=自身尺寸），贴左墙时水平镜像。
    UIBezierPath *outline=FMNotchFamilyPath(FMHandleNotchParams(m,scale,0,0));
    if(left) [outline applyTransform:CGAffineTransformMake(-1,0,0,1,w,0)];
    // 玻璃 + 轮廓蒙版 + 描边（真实把手同款结构）。
    UIView *glass=[self glass:body.bounds radius:body.bounds.size.width*.5 strong:NO];
    glass.tag=9402;
    glass.userInteractionEnabled=NO;
    CAShapeLayer *clip=[CAShapeLayer layer];
    clip.frame=body.bounds;
    clip.path=outline.CGPath;
    glass.layer.cornerRadius=0;
    glass.layer.borderWidth=0;
    glass.layer.mask=clip;
    body.layer.shadowPath=outline.CGPath;
    CAShapeLayer *rim=[CAShapeLayer layer];
    rim.frame=body.bounds;
    rim.path=outline.CGPath;
    rim.fillColor=UIColor.clearColor.CGColor;
    // v1.3.18.13: 描边改主题色（与真把手同步）。
    rim.strokeColor=[FMAccent() colorWithAlphaComponent:(FMMenuDark()?.42:.32)].CGColor;
    rim.lineWidth=.7;
    [glass.layer addSublayer:rim];
    CAGradientLayer *capsule=[CAGradientLayer layer];
    capsule.frame=CGRectMake(0,0,m.reach*scale,body.bounds.size.height);
    // 与真把手同画法（edgeHandleBuildVisualInView）：主题色胶囊，100% ≈ 纯主题色。
    UIColor *accent=FMAccent();
    capsule.colors=FMMenuDark()?@[(id)[accent colorWithAlphaComponent:.95*a].CGColor,
                                  (id)[accent colorWithAlphaComponent:.55*a].CGColor,
                                  (id)[accent colorWithAlphaComponent:.75*a].CGColor]:
                                 @[(id)[accent colorWithAlphaComponent:.90*a].CGColor,
                                   (id)[accent colorWithAlphaComponent:.50*a].CGColor,
                                   (id)[accent colorWithAlphaComponent:.70*a].CGColor];
    capsule.locations=@[@0,@.52,@1];
    capsule.startPoint=CGPointMake(left?1:0,0);capsule.endPoint=CGPointMake(left?0:1,1);
    capsule.cornerCurve=kCACornerCurveCircular;
    CGFloat radius=m.reach*.5*FMOrbStyleValue(@"orbCapsuleCorner")*scale;
    CAShapeLayer *pillMask=[CAShapeLayer layer];
    pillMask.frame=capsule.bounds;
    pillMask.path=[UIBezierPath bezierPathWithRoundedRect:capsule.bounds cornerRadius:radius].CGPath;
    capsule.mask=pillMask;
    [glass.layer addSublayer:capsule];
    [body addSubview:glass];
}

// ---- 绘制。幂等：尺寸没变就什么都不动（draw 在转屏、关设置、多任务变动时都来一遍）。

- (void)drawEdgeHandle {
    UIView *host=self.overlayView;
    if(!host || !self.window) return;
    // 两个入口不能同时在：微珠、抽屉全部退场。
    [self.orb removeFromSuperview];
    self.orb=nil;
    if(self.isOpen) {
        self.isOpen=NO;
        [self removePanel];
    }
    // v1.3.18.38: 全屏侧边呼出开着 → 把手整个隐身，右缘隐形热区接管呼出
    //（宽=凸出宽度滑杆值，高避开上下安全区，固定右缘）。拉盘进行中不拆。
    if([self edgeZoneEnabled]) {
        if(_wheelActive || _edgeHandleIntent!=0) return;
        [self teardownEdgeHandle];
        [self buildEdgeZone];
        return;
    }
    [self teardownEdgeZone];
    // v1.3.18.27: 幂等守卫从「只看尺寸」改成「尺寸 + 主题签名」。把手的描边、
    // 胶囊渐变、投影、玻璃都是建造时按当时的日/夜和主题色画死的，切换日间/夜间
    // 模式（含跟随系统自动切换）只触发 draw 不拆旧，撞在旧守卫上就永远是老颜色。
    // 签名 = 日/夜 + 主题色 hex，覆盖切模式、跟随系统切换、换主题色三个入口。
    NSString *theme=[NSString stringWithFormat:@"%@|%@",FMMenuDark()?@"D":@"L",FMHex(FMAccent())?:@""];
    if(_edgeHandleHandle && CGSizeEqualToSize(_edgeHandleBuiltSize,host.bounds.size) &&
       [_edgeHandleBuiltTheme isEqualToString:theme]) return;
    // 手指还按着（拉动或挪位）或转盘正开着：把手必须留在原地，等手势结束 draw 再来。
    if(_edgeHandleIntent!=0 || _wheelActive) return;
    [self teardownEdgeHandle];
    _edgeHandleBuiltSize=host.bounds.size;
    _edgeHandleBuiltTheme=[theme copy];

    BOOL left=[self edgeHandleLeft];
    // 热区视图：命中范围由 FMEdgeHandleHitView.pointInside: 按胶囊实际形状
    // （凸出宽度/长度滑杆的值）实时判定，不再整块 60×120 全响应。
    // 高度保护：水滴形态极限参数下可视高度可能超过 120，热区框架跟着撑大，
    // 保证可视部分永远在命中范围内（宽度 60 恒够：reach 上限 34 + 余量）。
    FMHandleMetrics hm=FMHandleMetricsFor(Clamp(FMHandleFloat(self.window,@"edgeHandleReach",22),12,34),
                                          Clamp(FMHandleFloat(self.window,@"edgeHandleLength",56),40,120),
                                          FMOrbStyleValue(@"orbSoftness"),
                                          FMOrbHandleIsCapsule(),
                                          FMOrbStyleValue(@"orbCapsuleCorner"));
    CGFloat hitH=MAX(FMEdgeHandleHitHeight,FMHandleFrameSize(hm).height+24);
    FMEdgeHandleHitView *hit=[[FMEdgeHandleHitView alloc] initWithFrame:CGRectMake(0,0,FMEdgeHandleHitWidth,hitH)];
    hit.center=[self edgeHandleCenter];
    hit.docksLeft=left;
    hit.backgroundColor=UIColor.clearColor;
    hit.accessibilityLabel=@"侧滑轮盘";
    hit.accessibilityHint=@"轻点进后台；按住往里拉出转盘，沿弧滑选，松手打开；推过黄弧回桌面；沿边拖动挪位置，长按进设置";
    hit.accessibilityTraits=UIAccessibilityTraitButton;

    // v1.3.1: 主题色玻璃半圆（见 edgeHandleBuildVisualInView:left:）。
    [self edgeHandleBuildVisualInView:hit left:left];

    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeHandlePan:)];
    pan.delaysTouchesBegan=NO;
    pan.delaysTouchesEnded=NO;
    pan.cancelsTouchesInView=YES;
    [hit addGestureRecognizer:pan];
    // v1.3.1: 轻点进后台——原版微珠「轻点 → 进后台」在把手上的对应物。
    // 多任务开着时 toggleMenu 走自适应切换器（任务卡片/网格，iPhone/iPad
    // 显示形式管它）；关着时打开应用抽屉。
    UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(edgeHandleTapped:)];
    // v1.3.22: 轻点必须等拉动手势失败才触发——杜绝拉轮盘松手后又弹后台菜单。
    [tap requireGestureRecognizerToFail:pan];
    [hit addGestureRecognizer:tap];
    UILongPressGestureRecognizer *hold=[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                    action:@selector(edgeHandleHold:)];
    hold.minimumPressDuration=FMHoldOpenSeconds();
    hold.allowableMovement=12;
    hold.cancelsTouchesInView=NO;
    [hit addGestureRecognizer:hold];
    [host addSubview:hit];
    _edgeHandleHandle=hit;
    // 建好了就按设定的秒数排淡化。
    [self edgeHandleScheduleFade];
    FMLog(@"edge-wheel",@"handle-ready");
}

- (void)teardownEdgeHandle {
    // v1.3.18.38: 热区和把手二选一，撤把手时连热区一起撤（横屏 parked、
    // 切换呼出方式、关模块时两个入口都必须清干净）。
    [self teardownEdgeZone];
    [_edgeHandleHandle removeFromSuperview];
    _edgeHandleHandle=nil;
    _edgeHandleBuiltSize=CGSizeZero;
    _edgeHandleBuiltTheme=nil;
    _edgeHandleIntent=0;
    _edgeHandleFaded=NO;
    [self edgeHandleCancelFade];
    [self cancelWheel];
}

// ---- 手势。

- (void)edgeHandlePan:(UIPanGestureRecognizer *)g {
    UIView *host=self.overlayView;
    UIView *handle=_edgeHandleHandle;
    if(!host || !handle) return;
    CGPoint t=[g translationInView:host];
    CGPoint location=[g locationInView:host];
    // 往里拉 = 离开屏幕边，朝屏幕里走。
    BOOL left=handle.center.x<host.bounds.size.width*.5;
    CGFloat inward=left?t.x:-t.x;
    switch(g.state) {
        case UIGestureRecognizerStateBegan:
            _edgeHandleStartCenter=handle.center;
            _edgeHandleIntent=0;
            _edgeHandlePulledInward=0;
            // 碰到把手就取消淡化并唤醒。
            [self edgeHandleCancelFade];
            [self edgeHandleWake];
            // 按下轻放大：告诉手指抓到了（热区大，看得见的胶囊不一定在指下）。
            handle.transform=CGAffineTransformMakeScale(1.08,1.08);
            break;
        case UIGestureRecognizerStateChanged: {
            if(_edgeHandleIntent==0) {
                if(inward>9) _edgeHandleIntent=1;
                else if(fabs(t.y)>11 && fabs(t.y)>fabs(t.x)*1.15) _edgeHandleIntent=2;
            }
            if(_edgeHandleIntent==1) {
                if(inward>_edgeHandlePulledInward) _edgeHandlePulledInward=inward;
                if(!_wheelActive) {
                    if(!FMHandleBool(self.window,@"wheelDirectHome",NO)) {
                        // 转盘从把手位置长出来；开张那一下轻震一下。
                        if([self beginWheelAtAnchor:handle.center])
                            FMHaptic(UIImpactFeedbackStyleLight,.35);
                    }
                } else {
                    [self updateWheelPoint:location];
                }
            } else if(_edgeHandleIntent==2) {
                // 把手跟手走：上下挪位置，左右跨过中线就换边（胶囊翻到另一侧）。
                CGFloat half=handle.bounds.size.height*.5;
                CGFloat y=Clamp(_edgeHandleStartCenter.y+t.y,
                                half+host.safeAreaInsets.top,
                                host.bounds.size.height-half-host.safeAreaInsets.bottom);
                CGFloat x=Clamp(_edgeHandleStartCenter.x+t.x,FMEdgeHandleHitWidth*.5,host.bounds.size.width-FMEdgeHandleHitWidth*.5);
                handle.center=CGPointMake(x,y);
                BOOL nowLeft=x<host.bounds.size.width*.5;
                if(nowLeft!=left) [self edgeHandleApplySide:nowLeft];
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            handle.transform=CGAffineTransformIdentity;
            if(_edgeHandleIntent==1) {
                if(_wheelActive) {
                    [self endWheelAndActivate];
                } else if(FMHandleBool(self.window,@"wheelDirectHome",NO) && _edgeHandlePulledInward>=14) {
                    // 「向内拉直接回桌面」开着：不出转盘，拉够 14 点松手回桌面。
                    FMLog(@"edge-wheel",@"direct-home");
                    [self goHomeSwipe];
                }
            } else if(_edgeHandleIntent==2 && g.state==UIGestureRecognizerStateEnded) {
                // 吸到离得近的那条边，高度和边记住。
                BOOL nowLeft=handle.center.x<host.bounds.size.width*.5;
                CGFloat anchor=[self edgeHandleAnchorForY:handle.center.y];
                SetPref(@"railLeft",@(nowLeft));
                SetPref(@"railAnchor",@(anchor));
                CGFloat y=host.safeAreaInsets.top+17+anchor*[self edgeHandleUsableHeight];
                CGFloat x=nowLeft?FMEdgeHandleHitWidth*.5:host.bounds.size.width-FMEdgeHandleHitWidth*.5;
                UIView *dragged=handle;
                [UIView animateWithDuration:.26 delay:0 usingSpringWithDamping:.72 initialSpringVelocity:.3
                    options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
                    animations:^{dragged.center=CGPointMake(x,y);}
                    completion:nil];
            }
            _edgeHandleIntent=0;
            // 停手了：按设定的秒数重新排淡化。
            [self edgeHandleScheduleFade];
            break;
        }
        default:
            break;
    }
}

- (void)edgeHandleHold:(UILongPressGestureRecognizer *)g {
    if(g.state!=UIGestureRecognizerStateBegan) return;
    // 正在拉转盘或挪把手的按住不算——那是手势，不是设置入口。
    if(_edgeHandleIntent!=0 || _wheelActive) return;
    [self edgeHandleCancelFade];
    [self edgeHandleWake];
    FMHaptic(UIImpactFeedbackStyleHeavy,.9);
    FMLog(@"edge-wheel",@"hold-open");
    [self openSettingsPresented];
}

// v1.3.1: 轻点把手 = 原版微珠的「轻点 → 进后台」。多任务开着时打开自适应
// 切换器（任务卡片/网格，按设置里的 iPhone/iPad 显示形式）；关着时打开应用
// 抽屉。正在拉转盘时的零星轻点忽略。
- (void)edgeHandleTapped:(UITapGestureRecognizer *)g {
    if(_edgeHandleIntent!=0 || _wheelActive) return;
    // v1.3.18.9: 淡化中的把手第一次轻点只唤醒显示，不进后台——和微珠的
    // 「触摸只唤醒」一致；看得见之后再点才执行「轻点进后台」。
    BOOL wasFaded=_edgeHandleFaded;
    [self edgeHandleCancelFade];
    [self edgeHandleWake];
    if(wasFaded) {
        FMLog(@"edge-wheel",@"tap-wake");
        [self edgeHandleScheduleFade];
        return;
    }
    FMLog(@"edge-wheel",@"tap-menu");
    [self toggleMenu:NO];
    [self edgeHandleScheduleFade];
}

// ---------------------------------------------------------------------------
// v1.3.1: 停手自动淡化——「隐藏微珠」开关的替代品。停手（没有手势、转盘
// 收起）超过设定秒数后淡到设定透明度；任何屏幕触摸或碰到把手就唤醒重来。
// 淡到的透明度下限 3%：低于 1% 系统会把视图从命中测试里剔除，把手就点不到了。

- (void)edgeHandleScheduleFade {
    [self edgeHandleCancelFade];
    if(!FMHandleBool(self.window,@"edgeHandleAutoFade",YES)) return;
    if(!_edgeHandleHandle || _edgeHandleIntent!=0 || _wheelActive) return;
    __weak typeof(self) weakSelf=self;
    // v1.3.6: 滑杆范围改 1-10 秒（原 3-30 太长，实际没人等 30 秒）。
    _edgeHandleFadeTimer=[NSTimer scheduledTimerWithTimeInterval:Clamp(FMHandleFloat(self.window,@"edgeHandleFadeDelay",3),1,10)
                                                        repeats:NO
                                                          block:^(NSTimer *t){ [weakSelf edgeHandleFade]; }];
}
- (void)edgeHandleCancelFade {
    [_edgeHandleFadeTimer invalidate];
    _edgeHandleFadeTimer=nil;
}
- (void)edgeHandleFade {
    if(!_edgeHandleHandle || _edgeHandleFaded || _edgeHandleIntent!=0 || _wheelActive) return;
    _edgeHandleFaded=YES;
    // v1.3.6: 淡化透明度上限放全（0-100%，原 0-60）；下限仍保 3%——低于 1%
    // 系统会把视图从命中测试里剔除，把手就点不到了。
    // v1.3.18.13: 默认 20%（原 30%）——玻璃材质中间透明度残留感强，20% 起就
    // 能看出淡化；下限仍保 3%，低于 1% 系统会把视图从命中测试里剔除。
    CGFloat faded=MAX(.03,Clamp(FMHandleFloat(self.window,@"edgeHandleFadedAlpha",.2),0,1));
    UIView *handle=_edgeHandleHandle;
    [UIView animateWithDuration:.45 delay:0
                        options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionAllowUserInteraction
                     animations:^{ handle.alpha=faded; }
                     completion:nil];
    FMLog(@"edge-wheel",@"fade");
}
- (void)edgeHandleWake {
    if(!_edgeHandleHandle || !_edgeHandleFaded) return;
    _edgeHandleFaded=NO;
    UIView *handle=_edgeHandleHandle;
    [UIView animateWithDuration:.20 delay:0
                        options:UIViewAnimationOptionCurveEaseInOut|UIViewAnimationOptionAllowUserInteraction
                     animations:^{ handle.alpha=1; }
                     completion:nil];
}

// ---------------------------------------------------------------------------
// v1.3.18.38: 全屏侧边呼出——「全屏侧边呼出」开关开着（且呼出方式=侧滑轮盘）
// 时，把手整个隐身，右缘出现一条隐形热区：宽 = 凸出宽度滑杆值（同一根设置，
// 不新增设置项），高 = 避开顶部状态栏和底部 home 条（安全区自动适配），
// 固定右缘不做左右跟随。手势与把手同款：按住往里拉出转盘（沿弧滑选、松手
// 打开、推过黄弧回桌面，「向内拉直接回桌面」开关同样生效）、长按进设置；
// 轻点不做（防误触）。热区是普通透明视图（不用 FMEdgeHandleHitView——它的
// pointInside 按胶囊形状收窄，会破坏整条热区）。横屏 parked 时随把手一起撤。
// ---------------------------------------------------------------------------

- (BOOL)edgeZoneEnabled {
    return BoolPref(@"edgeZoneEnabled",NO) && [self switchGestureIndex]==2;
}

- (void)buildEdgeZone {
    UIView *host=self.overlayView;
    if(!host || !self.window) return;
    // v1.3.23: 热区最小命中宽度保底 30pt（不改变任何外观，只让右缘好按到）。
    CGFloat reach=MAX(30,Clamp(FMHandleFloat(self.window,@"edgeHandleReach",22),12,34));
    CGFloat top=host.safeAreaInsets.top, bottom=host.safeAreaInsets.bottom;
    CGFloat height=host.bounds.size.height-top-bottom;
    if(height<120) return;
    // v1.3.25: 热区从 overlay 窗口（固定 Normal+75）挪进自己的独立窄条窗口——
    // 进 App 后前台 App 窗口层级压过 overlay，触摸根本到不了热区（「App 内热区
    // 失效」），和 v1.3.24 轮盘被挡是同一个根因。窄条窗口只盖右缘条带，条带外
    // 触摸照常落到下层；层级动态压过前台窗口（refreshEdgeZoneWindowLevel）。
    // 窗口和手势视图建一次常驻复用（drawEdgeHandle 高频进出只是改 frame/层级，
    // 不反复建窗）；scene 换掉时才销毁重建。
    CGRect frame=CGRectMake(host.bounds.size.width-reach, top, reach, height);
    UIWindowScene *scene=host.window.windowScene?:self.window.windowScene;
    if(!scene) return;
    if(_fmEdgeZoneWindow && _fmEdgeZoneWindow.windowScene!=scene) {
        _fmEdgeZoneWindow.hidden=YES;
        _fmEdgeZoneWindow=nil;
        _edgeZoneView=nil;
    }
    if(!_fmEdgeZoneWindow) {
        UIWindow *w=[[UIWindow alloc] initWithWindowScene:scene];
        w.backgroundColor=UIColor.clearColor;
        w.opaque=NO;
        UIViewController *vc=[UIViewController new];
        vc.view.backgroundColor=UIColor.clearColor;
        w.rootViewController=vc;
        FMEdgeZoneTouchView *zone=[[FMEdgeZoneTouchView alloc] initWithFrame:CGRectMake(0,0,frame.size.width,frame.size.height)];
        zone.backgroundColor=UIColor.clearColor;
        zone.accessibilityLabel=@"侧滑轮盘热区";
        zone.accessibilityHint=@"轻点进后台；按住往里拉出转盘，沿弧滑选，松手打开；推过黄弧回桌面；长按进设置";
        UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(edgeZonePan:)];
        pan.delaysTouchesBegan=NO;
        pan.delaysTouchesEnded=NO;
        pan.cancelsTouchesInView=YES;
        [zone addGestureRecognizer:pan];
        // v1.3.19: 轻点热区 = 弹后台切换菜单（与原把手「轻点进后台」一致）。
        // v1.3.22: 轻点必须等 pan 失败才触发，根除短拉/斜拉松手弹菜单顶掉轮盘。
        UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(edgeHandleTapped:)];
        tap.cancelsTouchesInView=NO;
        [tap requireGestureRecognizerToFail:pan];
        [zone addGestureRecognizer:tap];
        UILongPressGestureRecognizer *hold=[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                          action:@selector(edgeZoneHold:)];
        hold.minimumPressDuration=FMHoldOpenSeconds();
        hold.allowableMovement=12;
        hold.cancelsTouchesInView=NO;
        [zone addGestureRecognizer:hold];
        [vc.view addSubview:zone];
        _edgeZoneView=zone;
        _fmEdgeZoneWindow=w;
        // App/系统窗口新建或重现（UIWindowDidBecomeVisible）就重算层级——用户
        // 打开 App 后前台窗口压过热区是本 bug 的根源，等下一次 draw 不一定赶得上。
        // selector 版观察者（iOS 9+ 随实例释放自动注销，不泄漏）；注册一次后
        // 窗口销毁重建也不用反复挂。
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(edgeZoneWindowVisibilityChanged:)
                                                   name:UIWindowDidBecomeVisibleNotification
                                                 object:nil];
    }
    _fmEdgeZoneWindow.frame=frame;
    _edgeZoneView.frame=_fmEdgeZoneWindow.bounds;
    _fmEdgeZoneWindow.hidden=NO;   // 不 makeKeyAndVisible：不抢 key，可见即可收触摸
    [self refreshEdgeZoneWindowLevel];
    FMLog(@"edge-wheel",[NSString stringWithFormat:@"zone-ready frame=%.0f,%.0f,%.0fx%.0f",
        frame.origin.x,frame.origin.y,frame.size.width,frame.size.height]);
}

- (void)teardownEdgeZone {
    // v1.3.25: 热区在独立窗口里，撤=隐藏（窗口、内容视图和手势都保留复用，
    // draw 高频进出不重建窗口，_edgeZoneView 指针也不清——下次 build 直接复用）；
    // scene 换掉时由 buildEdgeZone 连指针一起销毁重建。
    if(_fmEdgeZoneWindow) _fmEdgeZoneWindow.hidden=YES;
}

// v1.3.25: 热区窗口的动态层级，算法与轮盘置顶窗口一致：压过当前最高的前台
// 普通窗口（baseline Normal+85），低于系统 Alert；设置窗开着时压到设置窗之下，
// 轮盘窗口可见时压到轮盘之下（轮盘画面要盖住热区条带）。层级只在变化时写
// 和记日志，避免 App 窗口反复闪现时刷屏。
- (void)refreshEdgeZoneWindowLevel {
    UIWindow *zoneWindow=_fmEdgeZoneWindow;
    if(!zoneWindow || zoneWindow.hidden) return;
    UIWindowScene *scene=zoneWindow.windowScene;
    if(!scene) return;
    CGFloat maxOther=UIWindowLevelNormal;
    NSMutableArray<NSString *> *tops=[NSMutableArray array];
    for(UIWindow *other in scene.windows) {
        if(!other || other==zoneWindow || other==_fmTopWheelWindow || other.hidden || other.alpha<.01) continue;
        if(other.windowLevel>UIWindowLevelNormal)
            [tops addObject:[NSString stringWithFormat:@"%@:%.0f",NSStringFromClass(other.class),other.windowLevel]];
        if(other.windowLevel<UIWindowLevelNormal+90)
            maxOther=MAX(maxOther,other.windowLevel);
    }
    CGFloat level=MAX(UIWindowLevelNormal+85,maxOther+1);
    level=MIN(level,UIWindowLevelAlert-1);
    if(self.settingsWindow && !self.settingsWindow.hidden)
        level=MIN(level,UIWindowLevelNormal+84);
    if(_fmTopWheelWindow && !_fmTopWheelWindow.hidden)
        level=MIN(level,MAX(UIWindowLevelNormal,_fmTopWheelWindow.windowLevel-1));
    if(zoneWindow.windowLevel==level) return;
    zoneWindow.windowLevel=level;
    FMLog(@"edge-wheel",[NSString stringWithFormat:@"zone-top level=%.0f others=[%@]",
        level,[tops componentsJoinedByString:@","]]);
}

// v1.3.25: UIWindowDidBecomeVisibleNotification 回调——任何窗口可见（App 打开、
// 设置页弹出等）都重算热区层级。窗口隐藏或已销毁时 refresh 内部直接返回。
- (void)edgeZoneWindowVisibilityChanged:(NSNotification *)note {
    [self refreshEdgeZoneWindowLevel];
}

- (void)edgeZonePan:(UIPanGestureRecognizer *)g {
    UIView *host=self.overlayView;
    if(!host || !_edgeZoneView) return;
    CGPoint t=[g translationInView:host];
    CGPoint location=[g locationInView:host];
    switch(g.state) {
        case UIGestureRecognizerStateBegan: {
            _edgeHandleIntent=0;
            _edgeHandlePulledInward=0;
            // v1.3.24: touchesBegan 记下的真实按点（转 overlayView 坐标系）。
            // 上次用 location−translation 因 Began 时 t 恒为 0 完全没生效（圆心内移 60pt）。
            CGPoint down=((FMEdgeZoneTouchView *)_edgeZoneView).touchDownPoint;
            CGPoint origin=down.x>0 ? [_edgeZoneView convertPoint:down toView:host]
                                    : CGPointMake(location.x-t.x,location.y-t.y);
            _edgeZoneStartPoint=origin;
            FMLog(@"edge-wheel",[NSString stringWithFormat:@"zone-pan-began touch=%.0f,%.0f origin=%.0f,%.0f",
                location.x,location.y,origin.x,origin.y]);
            break;
        }
        case UIGestureRecognizerStateChanged: {
            // 右缘往里 = 手指向左滑。v1.3.22: 意图阈值 9→6（短拉不再落进死区）。
            CGFloat inward=-t.x;
            if(_edgeHandleIntent==0 && inward>6) {
                _edgeHandleIntent=1;
                FMLog(@"edge-wheel",[NSString stringWithFormat:@"zone-intent-pull inward=%.1f",inward]);
            }
            if(_edgeHandleIntent==1) {
                if(inward>_edgeHandlePulledInward) _edgeHandlePulledInward=inward;
                if(!_wheelActive) {
                    if(!FMHandleBool(self.window,@"wheelDirectHome",NO)) {
                        // 转盘从手指起始位置长出来；开张那一下轻震一下。
                        if([self beginWheelAtAnchor:_edgeZoneStartPoint])
                            FMHaptic(UIImpactFeedbackStyleLight,.35);
                        else
                            FMLog(@"edge-wheel",@"zone-wheel-begin-failed");
                    }
                } else {
                    [self updateWheelPoint:location];
                }
            }
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            if(_edgeHandleIntent==1) {
                if(_wheelActive) {
                    [self endWheelAndActivate];
                } else if(FMHandleBool(self.window,@"wheelDirectHome",NO) && _edgeHandlePulledInward>=14) {
                    // 「向内拉直接回桌面」开着：不出转盘，拉够 14 点松手回桌面。
                    FMLog(@"edge-wheel",@"zone-direct-home");
                    [self goHomeSwipe];
                }
            }
            FMLog(@"edge-wheel",[NSString stringWithFormat:@"zone-pan-end intent=%d wheel=%d pulled=%.1f state=%ld",
                _edgeHandleIntent,(int)_wheelActive,_edgeHandlePulledInward,(long)g.state]);
            _edgeHandleIntent=0;
            break;
        }
        default:
            break;
    }
}

- (void)edgeZoneHold:(UILongPressGestureRecognizer *)g {
    if(g.state!=UIGestureRecognizerStateBegan) return;
    // 正在拉转盘的按住不算——那是手势，不是设置入口。
    if(_edgeHandleIntent!=0 || _wheelActive) return;
    FMHaptic(UIImpactFeedbackStyleHeavy,.9);
    FMLog(@"edge-wheel",@"zone-hold-open");
    [self openSettingsPresented];
}

@end
