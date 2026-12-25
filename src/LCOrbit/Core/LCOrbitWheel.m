#import "LCOrbitWheel.h"

// Geometry, in points. Everything below is given at the reference radius and
// scales with the ring, so the wheel grows or shrinks as one piece.
static const CGFloat kWheelReferenceRadius = 118.0;
static const CGFloat kWheelDeadZone = 38.0;       // at the reference radius
// Distance from the ring to the desktop strip, at the reference radius. With
// 40-point icons this leaves 28 points of air between an icon's edge and the
// yellow arc: close enough to read as "just outside the ring", far enough
// that aiming at an outer icon never trips it.
static const CGFloat kWheelHomeGap = 48.0;
// Centre-to-centre spacing keeps this much clear air between two icons when
// the arc has room, so a short row of apps never looks glued together.
static const CGFloat kWheelIconGap = 26.0;
// Icons are never allowed closer than this, whatever the settings ask for:
// the requested size is cut until this much air fits.
// v1.3.6: 4 → 10——内圈图标间要有透气的空隙（此前 4pt 贴脸，看着挤）。
static const CGFloat kWheelMinIconAir = 10.0;
// A haptic fires only when the selection has been steady for this long.
static const CFTimeInterval kWheelHapticDebounce = 0.10;
// v1.3.4: the second ring. The outer arc is the shape scaled by this factor;
// below the minimum factor there is no room for a second ring at all and the
// wheel quietly stays single. The outer icons are the same size as the inner
// ones — the hierarchy is the radial air between the rings.
// v1.3.6: 1.55 → 1.72 / 1.35 → 1.50——外圈贴内圈太紧，径向留白拉开；
// 环形间隙系数 1.6 → 1.8（命中分带的安全空隙同步放大）。
static const CGFloat kWheelOuterScale = 1.72;
static const CGFloat kWheelOuterScaleMin = 1.50;
// Icons never leave this much air between the two rings (centre to centre),
// so hovering an inner icon can never look like hovering an outer one.
static const CGFloat kWheelRingGap = 1.8;
// v1.3.6: the outer arc uses a smaller half angle than the inner one — its
// own angle shrinks by this factor so the two rings do not read as stacked
// columns; the axial air between a pair of rings opens up.
static const CGFloat kWheelOuterAngleShrink = .88;
// v1.3.5: the running-app dot. An item with @"running":@YES gets a green
// dot with a thin white ring near the icon's top-right corner — the ring keeps
// the dot readable on green wallpapers/icons, the dot scales with the icon.
// No breathing animation: the wheel lives under a finger.
// v1.3.8: the dot is a subview of the icon's HOLDER (not the icon view), so
// the icon's own corner-radius clip (clipsToBounds) can never cut it.
// v1.3.9: moved inside the icon.
// v1.3.10: 位置改为完全对称——绿点（含白环的整体）与图标右上角两条边留
// 等宽间隙（kWheelRunDotPadding 比例），不再斜着压出角外（1.3.9 的公式
// 右缘超出约 3 点、顶缘缩进 1.5 点，观感"偏、不圆滑"就是这个）。
// 尺寸再小一档：比例 0.22 → 0.20，白环 1.5 → 1.2（跟着变精致）。
static const CGFloat kWheelRunDotRatio = .17;
static const CGFloat kWheelRunDotMin = 4.5;
static const CGFloat kWheelRunDotRing = 1.2;
// v1.3.10: 绿点（含白环整体）与图标右上角两条边的等宽间隙，按图标大小
// 比例取值：间隙 = 图标尺寸 × 4%。40 点图标即约 1.6 点，最小 1 点。
static const CGFloat kWheelRunDotPaddingRatio = .04;
static const CGFloat kWheelRunDotPaddingMin = 1.0;
// The dot's view tag, so relayoutLive can find it under its holder again.
static const NSInteger kWheelRunDotTag = 9405;

@interface LCOrbitWheel ()
@property(nonatomic, readwrite, getter=isActive) BOOL active;
@property(nonatomic, readwrite) NSInteger tier;
@property(nonatomic, readwrite) NSInteger hoverIndex;
@property(nonatomic, readwrite) CGFloat radius;
@property(nonatomic, readwrite) CGFloat deadZone;
@property(nonatomic, readwrite) CGFloat iconGap;
@property(nonatomic, strong) UIView *view;
// v1.3.13: 背景效果层（全屏，垫在弧/图标底下，跟轮盘一起淡入淡出）。
// 实例属性；开关与浓度声明在 LCOrbitWheel.h。
@property(nonatomic, strong) UIView *backgroundDimView;
@property(nonatomic, strong) UIView *backgroundGlassView;
@property(nonatomic, strong) NSArray<NSDictionary *> *items;
@property(nonatomic, copy) NSArray<UIImageView *> *iconViews;
// v1.3.8: 每个图标一个不裁剪的外层容器——圆角/圆盘裁剪只作用于里面的
// UIImageView，运行绿点挂容器上，外半圈不再被 clipsToBounds 切掉
// （1.3.7 及以前绿点是图标的子视图，只露出内四分之一的小月牙）。
// iOS 系统角标（SpringBoard 徽章）同款结构。
@property(nonatomic, copy) NSArray<UIView *> *iconHolders;
@property(nonatomic, strong) CAShapeLayer *ringLayer;
@property(nonatomic, strong) CAShapeLayer *homeArcLayer;
// v1.3.4: the outer ring's own dashed guide, fainter than the inner one.
@property(nonatomic, strong) CAShapeLayer *outerRingLayer;
@property(nonatomic, strong) UIImpactFeedbackGenerator *haptic;
@property(nonatomic) CGPoint center;
@property(nonatomic) CGFloat baseAngle;
@property(nonatomic) CGFloat halfAngle;
// v1.3: the clamped belly (the ellipse's bulge-axis semi-axis over the
// perpendicular one). The bulge axis is always horizontal — baseAngle is 0 or
// π — so the squash is a plain x scale.
@property(nonatomic) CGFloat belly;
// v1.3: the shape as the three decoupled dimensions (see the header).
// layoutInSize writes the clamped values back, so iconCenterAtIndex and the
// dock placement read exactly what was laid out.
@property(nonatomic) CGFloat shapeReach;
@property(nonatomic) CGFloat shapeSpan;
@property(nonatomic) CGFloat shapeBulge;
@property(nonatomic) BOOL facingLeft;
@property(nonatomic) CGFloat iconSize;
@property(nonatomic) NSInteger dockIndex;
@property(nonatomic) NSInteger arcCount;
// v1.3.4: the second ring. outerScale is what layoutInSize could afford
// (kWheelOuterScale when the screen allows; smaller when the outer arc had to
// flatten; 0 = no second ring at all — either no item asked for it or the
// shape is too tight). outerHalfAngle is the outer arc's own clamped half
// angle after the flattening. arcCount stays "inner-only".
@property(nonatomic) CGFloat outerScale;
@property(nonatomic) CGFloat outerHalfAngle;
@property(nonatomic) NSInteger outerArcCount;
// v1.3.18.34: index → ring ordinal, computed once per layout. updatePoint used
// to recount the items from zero for every icon on every touch move (O(n²)).
@property(nonatomic, copy) NSArray<NSNumber *> *arcOrdinals;
@property(nonatomic, copy) NSArray<NSNumber *> *outerOrdinals;
@property(nonatomic) NSInteger lastHapticIndex;
@property(nonatomic) CFTimeInterval lastHapticAt;
@property(nonatomic, readwrite) BOOL iconSizeCapped;
// v1.3.19: 角落 1/4 弧——cornerSide: -1 上角 / 1 下角 / 0 常规扇形。
// cornerCenters 非空时 iconCenterAtIndex 全部改读它（含绕角重排后的位置），
// cornerPoint 是入场动画的出发点（屏幕角）。
@property(nonatomic) NSInteger cornerSide;
@property(nonatomic, copy) NSArray<NSValue *> *cornerCenters;
@property(nonatomic) CGPoint cornerPoint;
@end

@implementation LCOrbitWheel

+ (instancetype)sharedWheel {
    static LCOrbitWheel *wheel = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ wheel = [LCOrbitWheel new]; });
    return wheel;
}

- (void)beginInView:(UIView *)view
              center:(CGPoint)center
               items:(NSArray<NSDictionary *> *)items {
    [self teardown];
    if(!view || items.count == 0) return;
    self.active = YES;
    self.tier = 0;
    self.hoverIndex = -1;
    self.lastHapticIndex = -1;
    self.lastHapticAt = 0;
    self.items = items;
    self.center = center;
    [self layoutInSize:view.bounds.size];
    self.haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [self.haptic prepare];

    UIView *overlay = [[UIView alloc] initWithFrame:view.bounds];
    overlay.backgroundColor = UIColor.clearColor;
    overlay.userInteractionEnabled = NO;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = overlay;
    [view addSubview:overlay];

    // v1.3.13: 背景效果层先垫底（之后的弧图层、图标容器都压在它上面）。
    [self buildBackgroundInView:overlay];
    if(self.previewMode) [self addBeadMarkerToView:overlay];
    [self buildRingInView:overlay];
    [self buildIconsInView:overlay];
    [self animateIn];
}

// v1.3.13: 背景效果层。玻璃在底、压暗在其上、图标最上。
// v1.3.14 按实测反馈重做玻璃：磨砂再薄也是糊的，内容看不了——改成
// 真·清透玻璃：完全不模糊的半透明白纱（纯 alpha），背景内容 100%
// 清晰，只是被一层白玻璃隔开——图标跳出来，字照样看得清。
// 浓度由 settings 传入（0-0.6，默认 0.25），拖滑杆实时变。
- (void)buildBackgroundInView:(UIView *)overlay {
    self.backgroundDimView = nil;
    self.backgroundGlassView = nil;
    if(self.glassBackground) {
        UIView *glass=[[UIView alloc] initWithFrame:overlay.bounds];
        glass.backgroundColor=[UIColor colorWithWhite:1 alpha:self.glassAlpha];
        glass.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        glass.userInteractionEnabled=NO;
        glass.alpha=0;
        [overlay addSubview:glass];
        self.backgroundGlassView=glass;
    }
    if(self.dimBackground) {
        UIView *dim=[[UIView alloc] initWithFrame:overlay.bounds];
        dim.backgroundColor=[UIColor colorWithWhite:0 alpha:self.dimAlpha];
        dim.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        dim.userInteractionEnabled=NO;
        dim.alpha=0;
        [overlay addSubview:dim];
        self.backgroundDimView=dim;
    }
}

// Everything that depends on the shape lives here, so a running wheel given a
// new shape ends up exactly where beginInView would have put it.
- (void)layoutInSize:(CGSize)size {
    CGFloat width = size.width;
    CGFloat height = size.height;
    // v1.3: the shape as three decoupled dimensions (see the header). The
    // defaults are the built-in arc of every version so far — reach 118,
    // span 229, bulge 90 draw exactly the old 76° circle of radius 118.
    CGFloat reach = fmax(60, fmin(260, self.shapeReach > 0 ? self.shapeReach : 118));
    CGFloat span = fmax(80, fmin(520, self.shapeSpan > 0 ? self.shapeSpan : 229));
    CGFloat bulge = fmax(6, fmin(220, self.shapeBulge > 0 ? self.shapeBulge : 90));
    // A bulge past the reach would curl the ends behind the bead and off the
    // screen; the fattest arc is the semicircle, bulge == reach.
    if(bulge > reach * .995) bulge = reach * .995;
    self.shapeReach = reach;
    self.shapeSpan = span;
    self.shapeBulge = bulge;
    // halfAngle from the bulge ratio; the perpendicular semi-axis from the
    // span. The bulge semi-axis is the reach itself, so the middle icon sits
    // exactly the set distance out and the ends exactly span apart.
    CGFloat half = (CGFloat)acos((double)(1.0 - bulge / reach));
    self.radius = (span * .5) / (CGFloat)sin((double)half);
    self.belly = fmax(.05, fmin(5.0, reach / MAX(self.radius, 1)));
    NSInteger count = self.items.count;
    // "Follow" icons scale with the shape's overall size — the geometric mean
    // of the reach and the derived radius, which is exactly 1:1 for the
    // built-in arc (118 = kWheelReferenceRadius).
    CGFloat scale = (CGFloat)sqrt((double)(reach * self.radius)) / kWheelReferenceRadius;
    CGFloat baseIcon = count >= 9 ? 30 : (count >= 8 ? 32 : (count >= 6 ? 40 : 44));
    self.iconSize = self.iconSizeOverride > 0 ? self.iconSizeOverride : MAX(24, baseIcon * scale);
    self.iconGap = kWheelIconGap;
    // The dead zone follows the reach (the arc's near extent), not the
    // derived radius — a flat wide arc has a huge radius but its middle icon
    // sits at the reach, and the zone must stay well inside that.
    self.deadZone = kWheelDeadZone * (reach / kWheelReferenceRadius);
    // The desktop strip keeps its own distance in points, whatever the shape
    // does, so the number in the settings is the number on the screen.
    // v1.3.4: the strip sits past the OUTERMOST ring — with a second ring
    // that is the outer arc's radius (see outermostRadius).
    self.homeGap = self.homeGap > 0 ? fmax(12, fmin(200, self.homeGap)) : kWheelHomeGap;
    self.facingLeft = self.center.x > width * .5;
    self.baseAngle = self.facingLeft ? M_PI : 0;
    // v1.3.19: 角落 1/4 弧（常驻）——半角先用用户设置的原值试探垂直空间：
    // 只有一侧溢出屏幕时走绕角重排（见本方法末尾），扇形不再压缩；
    // 两侧同时溢出（扇形比屏幕还高）时退回旧的压缩逻辑。半径始终不动。
    CGFloat headroom = MIN(self.center.y, height - self.center.y);
    CGFloat topSafeProbe = self.iconSize * .5 + 8;
    CGFloat upExtent = self.radius * (CGFloat)sin((double)half);
    BOOL topOverflow = self.center.y - upExtent < topSafeProbe;
    BOOL bottomOverflow = self.center.y + upExtent > height - topSafeProbe;
    self.cornerSide = (topOverflow != bottomOverflow) ? (topOverflow ? -1 : 1) : 0;
    if(!self.cornerSide) {
        CGFloat available = headroom > 1 ? (headroom - 46) / MAX(headroom, 1) : 1;
        if(headroom < 240) half = MAX(.55, half * MAX(.55, available));
        CGFloat reachLimit = headroom - self.iconSize * .5 - 6;
        if(reachLimit < self.radius) half = MIN(half, (CGFloat)asin((double)MAX(0, reachLimit) / MAX(self.radius, 1)));
    }
    self.halfAngle = MAX(.55, half);
    // One entry may be pinned to the bottom of the ring instead of taking a
    // place on the arc; it then does not count toward the arc spacing.
    self.dockIndex = -1;
    self.arcCount = 0;
    self.outerArcCount = 0;
    NSMutableArray<NSNumber *> *arcOrdinals=[NSMutableArray arrayWithCapacity:(NSUInteger)count];
    NSMutableArray<NSNumber *> *outerOrdinals=[NSMutableArray arrayWithCapacity:(NSUInteger)count];
    NSInteger innerSeen=0, outerSeen=0;
    for(NSInteger i = 0; i < count; i++) {
        BOOL dock=[self.items[(NSUInteger)i][@"dock"] boolValue];
        BOOL ring=[self.items[(NSUInteger)i][@"ring"] boolValue];
        [arcOrdinals addObject:@(innerSeen)];
        [outerOrdinals addObject:@(outerSeen)];
        if(dock) self.dockIndex = i;
        else if(ring) self.outerArcCount++;
        else self.arcCount++;
        if(ring) outerSeen++;
        if(!dock && !ring) innerSeen++;
    }
    self.arcOrdinals=arcOrdinals;
    self.outerOrdinals=outerOrdinals;
    // v1.3.4: the second ring. The outer arc is the same shape scaled up; the
    // scale is what the screen could afford. Horizontal room comes from the
    // bead's x distance to the far screen edge against the outer span; the
    // outer half angle shrinks until both ends fit. Vertical room re-uses the
    // same headroom rule the inner arc plays by, at the outer radius. If even
    // the minimum scale cannot hold with a sane angle, the second ring is
    // dropped for this layout (outerScale = 0) — never an icon off screen.
    self.outerScale = 0;
    self.outerHalfAngle = 0;
    if(self.outerArcCount > 0 && self.cornerSide == 0) {
        CGFloat outer = kWheelOuterScale;
        CGFloat farX = self.facingLeft ? self.center.x : width - self.center.x;
        // Keep at least one icon's width of margin from the screen edge.
        CGFloat xRoom = farX - self.iconSize * .5 - 8;
        // v1.3.6: the outer arc keeps a smaller half angle than the inner one
        // (kWheelOuterAngleShrink) — the two rings part axially instead of
        // stacking into columns.
        CGFloat outerHalf = self.halfAngle * kWheelOuterAngleShrink;
        for(NSInteger attempt = 0; attempt < 24; attempt++) {
            CGFloat a = self.belly * self.radius * outer;
            CGFloat outerSpanX = a * cos(outerHalf);
            if(outerSpanX <= xRoom) break;
            // Flatten first; shrink the scale only once the angle is at its floor.
            if(outerHalf > .55) outerHalf = MAX(.55, outerHalf - (CGFloat)M_PI / 48);
            else outer = MAX(kWheelOuterScaleMin, outer - .05);
            if(outer <= kWheelOuterScaleMin && outerHalf <= .55) {
                outerSpanX = a * cos(outerHalf);
                if(outerSpanX > xRoom) outer = 0;
                break;
            }
        }
        if(outer > 0) {
            CGFloat outerRadius = self.radius * outer;
            CGFloat outerReachLimit = headroom - self.iconSize * .5 - 6;
            if(outerReachLimit < outerRadius) {
                // Flatten until the outer ends fit under the same headroom.
                CGFloat fit = (CGFloat)asin((double)MAX(0, outerReachLimit) / MAX(outerRadius, 1));
                if(fit < .55) outer = 0;           // too tall a shape: drop the ring
                else if(fit < outerHalf) outerHalf = fit;
            }
        }
        if(outer > 0) {
            self.outerScale = outer;
            self.outerHalfAngle = outerHalf;
        }
    }
    // No two icons ever touch: the real distance between neighbouring icons
    // on the ellipse is sampled (the tightest pair decides), which replaces
    // the old circular-arc formula — that one is only right for the circle.
    self.iconSizeCapped = NO;
    if(self.arcCount >= 2) {
        CGFloat a = self.belly * self.radius;
        CGFloat minPitch = CGFLOAT_MAX;
        for(NSInteger i = 0; i + 1 < self.arcCount; i++) {
            CGFloat t0 = (CGFloat)i / (CGFloat)(self.arcCount - 1);
            CGFloat t1 = (CGFloat)(i + 1) / (CGFloat)(self.arcCount - 1);
            CGFloat p0 = -self.halfAngle + t0 * (self.halfAngle * 2);
            CGFloat p1 = -self.halfAngle + t1 * (self.halfAngle * 2);
            CGFloat pitch = (CGFloat)hypot((double)(a * cos(p1) - a * cos(p0)),
                                           (double)(self.radius * sin(p1) - self.radius * sin(p0)));
            if(pitch < minPitch) minPitch = pitch;
        }
        CGFloat fits = minPitch - kWheelMinIconAir;
        if(self.iconSize > fits + .5) {
            self.iconSizeCapped = YES;
            self.iconSize = MAX(20, fits);
        }
    }
    // v1.3.19: 角落 1/4 弧重排——溢出图标以屏幕角为圆心排上**正圆**：
    // 半径取锚点（界内离边界最近的图标）到角的距离，所有溢出图标等角距
    // 铺开（间距 = 图标+最小空隙），圆放不下就自动撑大半径；扇形到正圆
    // 在锚点处自然续接。屏幕中部的常规位置零改动。
    self.cornerCenters = nil;
    self.cornerPoint = CGPointZero;
    if(self.cornerSide != 0) {
        BOOL top = self.cornerSide < 0;
        CGPoint C = top ? CGPointMake(width, 0) : CGPointMake(width, height);
        CGFloat safe = self.iconSize * .5 + 8;
        CGFloat minChord = self.iconSize + kWheelMinIconAir;
        NSMutableArray<NSValue *> *centers = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
        NSMutableArray<NSNumber *> *wrapped = [NSMutableArray array];
        __block CGPoint anchorP = CGPointZero;
        __block CGFloat bestGap = CGFLOAT_MAX;
        for(NSInteger i = 0; i < count; i++) {
            CGPoint p;
            if(i == self.dockIndex) {
                CGFloat y = self.center.y + self.shapeReach;
                p = CGPointMake(self.center.x, MIN(y, height - self.iconSize * .5 - 6));
            } else if([self.items[(NSUInteger)i][@"ring"] boolValue]) {
                // 角落模式外圈不铺开（outerScale=0）：按名义外圈参数取基础
                // 位置，再和内圈一起参与绕角重排。
                CGFloat scale = self.outerScale > 0 ? self.outerScale : kWheelOuterScale;
                CGFloat outerHalf = self.outerHalfAngle > 0 ? self.outerHalfAngle
                                                            : self.halfAngle * kWheelOuterAngleShrink;
                CGFloat t = (self.outerArcCount > 1) ? ((CGFloat)[self outerOrdinalForIndex:i] / (CGFloat)(self.outerArcCount - 1)) : 0;
                if(self.facingLeft) t = 1.0f - t;
                CGFloat a = self.baseAngle - outerHalf + t * (outerHalf * 2);
                p = CGPointMake(self.center.x + (CGFloat)cos((double)a) * self.radius * scale * self.belly,
                                self.center.y + (CGFloat)sin((double)a) * self.radius * scale);
            } else {
                CGFloat a = [self angleForOrdinal:[self arcOrdinalForIndex:i] count:self.arcCount];
                p = CGPointMake(self.center.x + (CGFloat)cos((double)a) * self.radius * self.belly,
                                self.center.y + (CGFloat)sin((double)a) * self.radius);
            }
            BOOL out = top ? (p.y < safe) : (p.y > height - safe);
            if(out) {
                [wrapped addObject:@(i)];
            } else {
                CGFloat gap = top ? (p.y - safe) : (height - safe - p.y);
                if(gap < bestGap) { bestGap = gap; anchorP = p; }
            }
            [centers addObject:[NSValue valueWithCGPoint:p]];
        }
        if(wrapped.count) {
            self.cornerPoint = C;
            // 正圆半径：锚点到角的距离，夹进 [rMin, rMax]；角域放不下全部
            // 溢出图标时按最小间距撑大半径（迭代两次收敛）。
            CGFloat rArc = (bestGap < CGFLOAT_MAX)
                ? (CGFloat)hypot((double)(anchorP.x - C.x), (double)(anchorP.y - C.y))
                : 0;
            CGFloat rMin = MAX(self.iconSize + safe, self.iconSize * 1.2);
            CGFloat rMax = width - safe - 8;
            rArc = MIN(MAX(rArc, rMin), rMax);
            CGFloat thetaStart = (bestGap < CGFLOAT_MAX)
                ? (CGFloat)atan2((double)(anchorP.y - C.y), (double)(anchorP.x - C.x))
                : (top ? (CGFloat)M_PI_2 + .02 : -(CGFloat)M_PI_2 - .02);
            CGFloat phi = 0, thetaMax = 0, span = 0, dTheta = 0;
            for(NSInteger it = 0; it < 3; it++) {
                phi = (CGFloat)asin((double)fmin(.999, safe / rArc));
                thetaMax = top ? (CGFloat)M_PI - phi : -(CGFloat)M_PI + phi;
                span = (CGFloat)fabs((double)(thetaMax - thetaStart));
                dTheta = minChord / rArc;
                if(span > .01 && dTheta * (CGFloat)wrapped.count > span)
                    rArc = minChord * (CGFloat)wrapped.count / span;
                else break;
            }
            thetaStart = top ? MIN(thetaStart, thetaMax - dTheta * .5)
                             : MAX(thetaStart, thetaMax + dTheta * .5);
            // 溢出图标按「到锚点的距离」排（沿扇形自然续接），正圆等角距排布。
            NSArray<NSNumber *> *sorted = [wrapped sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
                CGPoint pa = centers[a.unsignedIntegerValue].CGPointValue;
                CGPoint pb = centers[b.unsignedIntegerValue].CGPointValue;
                CGFloat da = (CGFloat)hypot((double)(pa.x - anchorP.x), (double)(pa.y - anchorP.y));
                CGFloat db = (CGFloat)hypot((double)(pb.x - anchorP.x), (double)(pb.y - anchorP.y));
                return da < db ? NSOrderedAscending : (da > db ? NSOrderedDescending : NSOrderedSame);
            }];
            CGFloat theta = thetaStart;
            for(NSNumber *wi in sorted) {
                theta = top ? MIN(theta + dTheta, thetaMax) : MAX(theta - dTheta, thetaMax);
                CGPoint q = CGPointMake(C.x + (CGFloat)cos((double)theta) * rArc,
                                        C.y + (CGFloat)sin((double)theta) * rArc);
                q.x = MIN(q.x, width - safe);
                [centers replaceObjectAtIndex:wi.unsignedIntegerValue withObject:[NSValue valueWithCGPoint:q]];
            }
            self.cornerCenters = [centers copy];
        }
    }
}

- (void)setShapeReach:(CGFloat)reach span:(CGFloat)span bulge:(CGFloat)bulge {
    self.shapeReach = reach;
    self.shapeSpan = span;
    self.shapeBulge = bulge;
}

- (void)setIconSizeLive:(CGFloat)size {
    self.iconSizeOverride = size;
    [self relayoutLive];
}

// v1.3.4: the radius the desktop strip measures from — the outermost ring
// there is. Callers run after layoutInSize, so outerScale is settled.
- (CGFloat)outermostRadius {
    return self.radius * (self.outerScale > 0 ? self.outerScale : 1);
}

- (void)relayoutLive {
    if(!self.active || !self.view) return;
    [self layoutInSize:self.view.bounds.size];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.ringLayer.path = [self ringPath].CGPath;
    if(self.outerRingLayer) self.outerRingLayer.path = [self outerRingPath].CGPath;
    self.homeArcLayer.path = [self tierArcPathAtRadius:[self outermostRadius] + self.homeGap].CGPath;
    [CATransaction commit];
    CGFloat iconSize = self.iconSize;
    // v1.3.8: 容器跟着重摆（尺寸 + 中心），图标铺满容器，绿点在容器上重定位。
    for(NSInteger i = 0; i < (NSInteger)self.iconHolders.count; i++) {
        UIView *holder = self.iconHolders[(NSUInteger)i];
        UIImageView *image = (i < (NSInteger)self.iconViews.count) ? self.iconViews[(NSUInteger)i] : nil;
        BOOL disc = [self.items[(NSUInteger)i][@"background"] isKindOfClass:UIColor.class];
        holder.transform = CGAffineTransformIdentity;
        holder.frame = CGRectMake(0, 0, iconSize, iconSize);
        holder.center = [self iconCenterAtIndex:i];
        image.frame = holder.bounds;
        image.layer.cornerRadius = disc ? iconSize * .5 : iconSize * .24;
        // v1.3.5: the running dot follows its icon's new size/position.
        // v1.3.10: 对称贴合——与图标右上角两条边留等宽间隙，圆心在角平分线上。
        UIView *dot = [holder viewWithTag:kWheelRunDotTag];
        if(dot) {
            CGFloat side = MAX(kWheelRunDotMin, iconSize * kWheelRunDotRatio);
            CGFloat total = side + kWheelRunDotRing * 2;
            CGFloat padding = MAX(kWheelRunDotPaddingMin, iconSize * kWheelRunDotPaddingRatio);
            dot.frame = CGRectMake(iconSize - total - padding, padding, total, total);
            dot.layer.cornerRadius = total * .5;
        }
    }
}

- (void)setHomeGapLive:(CGFloat)gap {
    if(!self.active || !self.view) return;
    self.homeGap = fmax(12, fmin(200, gap));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.homeArcLayer.path = [self tierArcPathAtRadius:[self outermostRadius] + self.homeGap].CGPath;
    [CATransaction commit];
}

// v1.3: the shape sliders drive the same live relayout — the geometry is
// recomputed and every path and icon lands where beginInView would have put
// it, so the thumb sees the arc stretch, open and fill in place.
- (void)setShapeLiveReach:(CGFloat)reach span:(CGFloat)span bulge:(CGFloat)bulge {
    [self setShapeReach:reach span:span bulge:bulge];
    [self relayoutLive];
}

// A preview has no bead of its own, so a stand-in shows where the wheel grows
// from.
- (void)addBeadMarkerToView:(UIView *)overlay {
    CGFloat side = 26;
    UIView *marker = [[UIView alloc] initWithFrame:CGRectMake(self.center.x - side * .5, self.center.y - side * .5, side, side)];
    marker.backgroundColor = [UIColor colorWithWhite:1 alpha:.92];
    marker.layer.cornerRadius = side * .5;
    marker.layer.shadowColor = UIColor.blackColor.CGColor;
    marker.layer.shadowOpacity = .25;
    marker.layer.shadowRadius = 6;
    marker.layer.shadowOffset = CGSizeMake(0, 3);
    marker.userInteractionEnabled = NO;
    [overlay addSubview:marker];
}

// v1.3: with a belly scale other than 1 the ring is an ellipse arc — the
// circular arc squashed along the (always horizontal) bulge axis around the
// bead, which is exactly where the squashed icons sit.
- (UIBezierPath *)ringPath {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:self.center
                                                         radius:self.radius
                                                     startAngle:self.baseAngle - self.halfAngle
                                                       endAngle:self.baseAngle + self.halfAngle
                                                      clockwise:YES];
    if(self.belly != 1) {
        CGAffineTransform squash = CGAffineTransformMake(self.belly, 0, 0, 1,
                                                          self.center.x * (1 - self.belly), 0);
        [path applyTransform:squash];
    }
    return path;
}

// v1.3.18.20: 黄弧跟手。真机上弧段圆心角固定 45°（半角 22.5°），圆心对准手指
// 角度，沿自己的轨道（最外圈＋homeGap，即设置里的「黄弧距离」）滑动；没过线不
// 显示的规则不变。设置页预览（previewMode）画整条弧（铺满图标扇形），拖
// 「黄弧距离」滑杆时一眼看清轨道远近。
static const CGFloat kHomeArcHalfSpan = (CGFloat)(M_PI_4 * .5);   // 45° 弧段的半角
- (UIBezierPath *)homeArcPathAtRadius:(CGFloat)r centerAngle:(CGFloat)angle halfSpan:(CGFloat)halfSpan {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:self.center
                                                         radius:r
                                                     startAngle:angle - halfSpan
                                                       endAngle:angle + halfSpan
                                                      clockwise:YES];
    // v1.3: the desktop strip follows the same belly squash as the ring, so
    // the yellow arc keeps its distance from the icons on both axes.
    if(self.belly != 1) {
        CGAffineTransform squash = CGAffineTransformMake(self.belly, 0, 0, 1,
                                                          self.center.x * (1 - self.belly), 0);
        [path applyTransform:squash];
    }
    return path;
}
- (UIBezierPath *)tierArcPathAtRadius:(CGFloat)r {
    // 静态路径给整条弧（初建/预览用）；真机过线后由 updatePoint 换成跟手弧段。
    return [self homeArcPathAtRadius:r centerAngle:self.baseAngle halfSpan:self.halfAngle];
}

- (void)teardown {
    [self.view removeFromSuperview];
    self.view = nil;
    self.iconViews = nil;
    self.iconHolders = nil;
    self.backgroundDimView = nil;
    self.backgroundGlassView = nil;
    self.ringLayer = nil;
    self.outerRingLayer = nil;
    self.homeArcLayer = nil;
    self.active = NO;
    self.hoverIndex = -1;
    self.tier = 0;
}

- (void)buildRingInView:(UIView *)overlay {
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.path = [self ringPath].CGPath;
    ring.fillColor = UIColor.clearColor.CGColor;
    ring.strokeColor = [UIColor colorWithWhite:1 alpha:.22].CGColor;
    ring.lineWidth = 1;
    ring.lineDashPattern = @[@4, @7];
    ring.opacity = 0;
    [overlay.layer addSublayer:ring];
    self.ringLayer = ring;

    // v1.3.4: the second ring's guide — same dashed arc, fainter (alpha .14),
    // so the two rings read as one wheel with two layers, not two wheels.
    if(self.outerScale > 0 && self.outerArcCount > 0) {
        CAShapeLayer *outer = [CAShapeLayer layer];
        outer.path = [self outerRingPath].CGPath;
        outer.fillColor = UIColor.clearColor.CGColor;
        outer.strokeColor = [UIColor colorWithWhite:1 alpha:.14].CGColor;
        outer.lineWidth = 1;
        outer.lineDashPattern = @[@4, @7];
        outer.opacity = 0;
        [overlay.layer addSublayer:outer];
        self.outerRingLayer = outer;
    }

    CAShapeLayer *home = [self tierArcLayerAtRadius:[self outermostRadius] + self.homeGap
                                              color:[UIColor colorWithRed:.98 green:.78 blue:.20 alpha:1]];
    [overlay.layer addSublayer:home];
    self.homeArcLayer = home;
}

// v1.3.4: the outer guide arc — the inner arc's geometry scaled by
// outerScale, with the outer's own clamped half angle, same belly squash.
- (UIBezierPath *)outerRingPath {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:self.center
                                                         radius:self.radius * self.outerScale
                                                     startAngle:self.baseAngle - self.outerHalfAngle
                                                       endAngle:self.baseAngle + self.outerHalfAngle
                                                      clockwise:YES];
    if(self.belly != 1) {
        CGAffineTransform squash = CGAffineTransformMake(self.belly, 0, 0, 1,
                                                          self.center.x * (1 - self.belly), 0);
        [path applyTransform:squash];
    }
    return path;
}

- (CAShapeLayer *)tierArcLayerAtRadius:(CGFloat)r color:(UIColor *)color {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.path = [self tierArcPathAtRadius:r].CGPath;
    layer.fillColor = UIColor.clearColor.CGColor;
    layer.strokeColor = color.CGColor;
    layer.lineWidth = 3;
    layer.lineCap = kCALineCapRound;
    layer.opacity = 0;
    return layer;
}

- (void)buildIconsInView:(UIView *)overlay {
    NSInteger count = self.items.count;
    // Icon size was decided in beginInView from the ring radius.
    CGFloat iconSize = self.iconSize;
    NSMutableArray<UIImageView *> *views = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<UIView *> *holders = [NSMutableArray arrayWithCapacity:count];
    for(NSInteger i = 0; i < count; i++) {
        NSDictionary *item = self.items[i];
        // v1.3.8: 容器先落位（不裁剪，绿点挂它上面）。
        UIView *holder = [[UIView alloc] initWithFrame:CGRectMake(0, 0, iconSize, iconSize)];
        holder.center = [self iconCenterAtIndex:i];
        holder.userInteractionEnabled = NO;
        [overlay addSubview:holder];
        UIImage *icon = [item[@"icon"] isKindOfClass:UIImage.class] ? item[@"icon"] : nil;
        UIImageView *image = [[UIImageView alloc] initWithImage:icon ?: [UIImage systemImageNamed:@"app.fill"]];
        image.contentMode = UIViewContentModeScaleAspectFit;
        image.frame = holder.bounds;
        image.layer.cornerRadius = iconSize * .24;
        image.layer.cornerCurve = kCACornerCurveContinuous;
        image.clipsToBounds = YES;
        image.tintColor = UIColor.whiteColor;
        // A disc behind the icon keeps a pale glyph readable on any wallpaper.
        id background = item[@"background"];
        if([background isKindOfClass:UIColor.class]) {
            image.backgroundColor = background;
            image.layer.cornerRadius = iconSize * .5;
        }
        image.alpha = 0;
        image.userInteractionEnabled = NO;
        image.isAccessibilityElement = NO;
        [holder addSubview:image];
        // 入场缩放放容器上：绿点跟着角一起从小长大（同系统角标）。
        holder.transform = CGAffineTransformMakeScale(.6, .6);
        [holders addObject:holder];
        [views addObject:image];
        // v1.3.5: the running-app dot at the icon's top-right corner.
        // v1.3.8: 绿点挂容器（不是图标）——图标自己的圆角裁剪永远切不到它，
        // 整颗圆完整压在右上角点上：一半在图标上、一半在外面，像桌面图标
        // 的运行角标（参考 LCGridLayout 的 runningLight 同款做法）。
        if([item[@"running"] boolValue]) {
            [self addRunningDotToHolder:holder];
        }
    }
    self.iconViews = views;
    self.iconHolders = holders;
}

// v1.3.5: the dot is a subview of the icon's holder; the relayout path
// (relayoutLive) re-places it through the same tag lookup, so a live shape
// drag moves dot and icon as one.
// v1.3.8: 挂容器不挂图标——图标的圆角/圆盘裁剪（clipsToBounds）切不到它，
// 整颗绿点完整压在图标右上角点上，一半在图标上、一半在外面。
- (void)addRunningDotToHolder:(UIView *)holder {
    // v1.3.7: 用布局定下的 self.iconSize 取尺寸（不用 icon.frame——它可能
    // 带着入场动画的缩放 transform，读出来偏小）。
    CGFloat side = MAX(kWheelRunDotMin, self.iconSize * kWheelRunDotRatio);
    CGFloat total = side + kWheelRunDotRing * 2;
    // v1.3.10: 对称贴合——绿点整体（含白环）与图标右上角两条边留等宽间隙，
    // 圆心在角平分线上，圆滑不歪。
    CGFloat padding = MAX(kWheelRunDotPaddingMin, self.iconSize * kWheelRunDotPaddingRatio);
    CGFloat x = self.iconSize - total - padding;
    CGFloat y = padding;
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(x, y, total, total)];
    dot.tag = kWheelRunDotTag;
    dot.backgroundColor = [UIColor colorWithRed:.20 green:.78 blue:.28 alpha:1];
    dot.layer.cornerRadius = total * .5;
    // The white ring: the dot's own border, inset so the green reads at a
    // constant size on any wallpaper.
    dot.layer.borderColor = [UIColor colorWithWhite:1 alpha:.92].CGColor;
    dot.layer.borderWidth = kWheelRunDotRing;
    dot.userInteractionEnabled = NO;
    [holder addSubview:dot];
}

- (NSInteger)arcOrdinalForIndex:(NSInteger)index {
    if(index >= 0 && index < (NSInteger)self.arcOrdinals.count)
        return self.arcOrdinals[(NSUInteger)index].integerValue;
    NSInteger ordinal = 0;
    for(NSInteger i = 0; i < index && i < (NSInteger)self.items.count; i++)
        if(![self.items[(NSUInteger)i][@"dock"] boolValue] && ![self.items[(NSUInteger)i][@"ring"] boolValue]) ordinal++;
    return ordinal;
}

- (NSInteger)arcIndexForOrdinal:(NSInteger)ordinal {
    NSInteger seen = 0;
    for(NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        if([self.items[(NSUInteger)i][@"dock"] boolValue]) continue;
        if([self.items[(NSUInteger)i][@"ring"] boolValue]) continue;
        if(seen == ordinal) return i;
        seen++;
    }
    return -1;
}

// v1.3.4: the outer ring's own ordinals, over the @"ring"-marked items.
- (NSInteger)outerOrdinalForIndex:(NSInteger)index {
    if(index >= 0 && index < (NSInteger)self.outerOrdinals.count)
        return self.outerOrdinals[(NSUInteger)index].integerValue;
    NSInteger ordinal = 0;
    for(NSInteger i = 0; i < index && i < (NSInteger)self.items.count; i++)
        if([self.items[(NSUInteger)i][@"ring"] boolValue]) ordinal++;
    return ordinal;
}

- (NSInteger)outerIndexForOrdinal:(NSInteger)ordinal {
    NSInteger seen = 0;
    for(NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        if(![self.items[(NSUInteger)i][@"ring"] boolValue]) continue;
        if(seen == ordinal) return i;
        seen++;
    }
    return -1;
}

// v1.3: the icons themselves stretch across the full spread setting — the
// slider owns the icon arc directly, not just the guide lines. The old
// "few apps cluster in the middle" rule is gone; a small spread with many
// icons instead cuts the icon size through the pitch check in layoutInSize.
- (CGFloat)angleForOrdinal:(NSInteger)ordinal count:(NSInteger)count {
    if(count <= 1) return self.baseAngle;
    CGFloat half = self.halfAngle;
    CGFloat t = (CGFloat)ordinal / (CGFloat)(count - 1);
    // v1.3.18.29: 朝向归一。baseAngle=π（转盘在右半屏、朝左展开）时同一个 t
    // 会把弧的上下两端对调（cos 以 π 对称、sin 反号）：x 不变、y 镜像，
    // 序号 0 反而落到屏幕下端，"数组顺序 = 弧上端到下端"的约定在右把手设备上
    // 整个被镜像。这里在右朝向把 t 反转，序号 0 永远落在屏幕上端，左右把手
    // 看到的排布方向一致；x 坐标不受影响（cos(π±δ) 相等）。
    if(self.facingLeft) t = 1.0f - t;
    return self.baseAngle - half + t * (half * 2);
}

- (CGPoint)iconCenterAtIndex:(NSInteger)index {
    // v1.3.19: 角落模式下位置全部来自 layoutInSize 预计算的数组（含绕角重排）。
    if(self.cornerCenters && index >= 0 && index < (NSInteger)self.cornerCenters.count)
        return [self.cornerCenters[(NSUInteger)index] CGPointValue];
    if(index == self.dockIndex) {
        // Pinned straight below the bead at the shape's near extent: always
        // reachable, never off screen.
        CGFloat h = self.view ? self.view.bounds.size.height : 0;
        CGFloat y = self.center.y + self.shapeReach;
        if(h > 0) y = MIN(y, h - self.iconSize * .5 - 6);
        return CGPointMake(self.center.x, y);
    }
    // v1.3.4: outer-ring items sit on the scaled arc, spread by their own
    // clamped half angle; the belly squash applies to the bulge axis only,
    // exactly like the inner arc.
    if([self.items[(NSUInteger)index][@"ring"] boolValue] && self.outerScale > 0) {
        if(self.outerArcCount <= 1) {
            return CGPointMake(self.center.x + cos(self.baseAngle) * self.radius * self.outerScale * self.belly,
                               self.center.y + sin(self.baseAngle) * self.radius * self.outerScale);
        }
        CGFloat t = (CGFloat)[self outerOrdinalForIndex:index] / (CGFloat)(self.outerArcCount - 1);
        if(self.facingLeft) t = 1.0f - t;   // v1.3.18.29: 与内圈同一套朝向归一
        CGFloat angle = self.baseAngle - self.outerHalfAngle + t * (self.outerHalfAngle * 2);
        return CGPointMake(self.center.x + cos(angle) * self.radius * self.outerScale * self.belly,
                           self.center.y + sin(angle) * self.radius * self.outerScale);
    }
    CGFloat angle = [self angleForOrdinal:[self arcOrdinalForIndex:index] count:self.arcCount];
    // v1.3: the belly squash hits the bulge axis only, so the icons keep
    // their angles (the spread setting owns those) and only the belly moves.
    return CGPointMake(self.center.x + cos(angle) * self.radius * self.belly,
                       self.center.y + sin(angle) * self.radius);
}

- (void)animateIn {
    if(self.previewMode) {
        // A preview simply has to be there: no pop, no spring, nothing to wait
        // for while a thumb is moving.
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        // v1.3.19: 角落模式环带/黄弧不画（形状对不上绕角图标）。
        if(!self.cornerCenters) {
            self.ringLayer.opacity = 1;
            // The desktop strip normally lights up only once the finger has
            // crossed into it; a preview has no finger, so it shows from the start
            // or the "yellow arc distance" slider would move something invisible.
            self.homeArcLayer.opacity = 1;
            if(self.outerRingLayer) self.outerRingLayer.opacity = 1;
        }
        [CATransaction commit];
        for(UIImageView *image in self.iconViews) {
            image.alpha = 1;
        }
        // v1.3.8: 预览没有弹入动画，容器直接落位（无缩放）。
        for(UIView *holder in self.iconHolders) {
            holder.transform = CGAffineTransformIdentity;
        }
        // v1.3.13: 预览的背景层也直接到位（不闪）。
        if(self.backgroundGlassView) self.backgroundGlassView.alpha = 1;
        if(self.backgroundDimView) self.backgroundDimView.alpha = 1;
        return;
    }
    [CATransaction begin];
    [CATransaction setAnimationDuration:.12];
    if(!self.cornerCenters) {
        self.ringLayer.opacity = 1;
        if(self.outerRingLayer) self.outerRingLayer.opacity = 1;
    }
    [CATransaction commit];
    // v1.3.13: 背景层跟弧线同步淡入（0.16 秒，缓出——微微沉下去的感觉）。
    [UIView animateWithDuration:.16 delay:0 options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        if(self.backgroundGlassView) self.backgroundGlassView.alpha = 1;
        if(self.backgroundDimView) self.backgroundDimView.alpha = 1;
    } completion:nil];
    // v1.3.8: 入场动画/显隐打容器（图标和绿点作为整体缩放淡入）。
    // v1.3.19: 角落模式——按「离角距离」从近到远逐个弹出，起点在屏幕角。
    // v1.3.20: 常规展开同样逐个弹出（起点=把手/呼出点）；弹性调低
    // （damping .85、初速 0），落位干脆不晃，整体节奏舒缓一点。
    CGPoint C = (self.cornerCenters.count > 0) ? self.cornerPoint : self.center;
    NSMutableArray<NSNumber *> *idx = [NSMutableArray arrayWithCapacity:self.iconHolders.count];
    for(NSInteger i = 0; i < (NSInteger)self.iconHolders.count; i++) [idx addObject:@(i)];
    NSArray<NSNumber *> *popOrder = [idx sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        CGPoint pa = [self iconCenterAtIndex:a.integerValue];
        CGPoint pb = [self iconCenterAtIndex:b.integerValue];
        CGFloat da = (CGFloat)hypot((double)(pa.x - C.x), (double)(pa.y - C.y));
        CGFloat db = (CGFloat)hypot((double)(pb.x - C.x), (double)(pb.y - C.y));
        return da < db ? NSOrderedAscending : (da > db ? NSOrderedDescending : NSOrderedSame);
    }];
    [self.iconHolders enumerateObjectsUsingBlock:^(UIView *holder, NSUInteger index, BOOL *stop) {
        CGFloat delay = (CGFloat)[popOrder indexOfObject:@((NSInteger)index)] * .018;
        CGPoint final = [self iconCenterAtIndex:(NSInteger)index];
        CGFloat dx = final.x - C.x, dy = final.y - C.y;
        CGFloat len = (CGFloat)hypot((double)dx, (double)dy);
        if(len < 1) { dx = -1; dy = 0; len = 1; }
        CGPoint start = CGPointMake(C.x + dx / len * 24, C.y + dy / len * 24);
        CGFloat halfIcon = holder.bounds.size.width * .5 + 2;
        start.x = MIN(MAX(start.x, halfIcon), self.view.bounds.size.width - halfIcon);
        start.y = MIN(MAX(start.y, halfIcon + 6), self.view.bounds.size.height - halfIcon - 6);
        holder.center = start;
        [UIView animateWithDuration:.30 delay:delay
             usingSpringWithDamping:.85 initialSpringVelocity:.0
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            holder.transform = CGAffineTransformIdentity;
            holder.center = final;
            UIImageView *image = (index < self.iconViews.count) ? self.iconViews[index] : nil;
            if(image) image.alpha = 1;
        } completion:nil];
    }];
}

- (void)updatePoint:(CGPoint)point {
    if(!self.active) return;
    CGFloat dx = point.x - self.center.x;
    CGFloat dy = point.y - self.center.y;
    // v1.3: the ring is squashed along the bulge axis, so the finger is
    // un-squashed into circle space first; every distance and angle below then
    // lands exactly on the parametric angles the icons were laid out at. The
    // dock check keeps the raw point — the dock sits on the y axis, where the
    // squash moves nothing.
    if(self.belly != 1) dx = dx / self.belly;
    CGFloat distance = hypot(dx, dy);

    // Tier by distance from the bead: past the outermost ring plus the gap is
    // the desktop strip.
    NSInteger tier = distance >= [self outermostRadius] + self.homeGap ? 1 : 0;
    if(tier != self.tier) {
        self.tier = tier;
        [self reflectTier];
        [self fireTierHaptic:tier];
    }
    // v1.3.18.20: 过线后黄弧跟手——45° 弧段圆心对准手指角度，沿轨道滑动。
    // 角度用压扁前的 dx/dy（与选图标同一空间），路径照旧套鼓度压扁变换。
    if(!self.previewMode && tier >= 1) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.homeArcLayer.path = [self homeArcPathAtRadius:[self outermostRadius] + self.homeGap
                                              centerAngle:atan2(dy, dx)
                                                 halfSpan:kHomeArcHalfSpan].CGPath;
        [CATransaction commit];
    }

    // v1.3.18.23: 选中改严格命中测试——只有手指真压在图标上才选中
    // （手指到图标中心距离 ≤ 图标边长 0.75 倍），滑出图标立刻取消高亮；
    // 不再按角度认槽位，所以图标外不会误选、松手没压着就不会打开 App。
    NSInteger index = -1;
    if(tier == 0 && distance >= self.deadZone) {
        // The pinned entry sits off the arc, so it is matched by distance
        // instead of by angle. It is the one that is always under the finger.
        if(self.dockIndex >= 0) {
            CGPoint dock = [self iconCenterAtIndex:self.dockIndex];
            if(hypot(point.x - dock.x, point.y - dock.y) <= self.iconSize) index = self.dockIndex;
        }
        // v1.3.18.23: 几何命中测试。命中范围内取离手指最近的图标，
        // 一个都没压着就保持 -1（不选中）。
        if(index < 0 && self.items.count > 0) {
            CGFloat hit = self.iconSize * .75;
            CGFloat best = hit;
            for(NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
                if(i == self.dockIndex) continue;
                CGPoint c = [self iconCenterAtIndex:i];
                CGFloat d = hypot(point.x - c.x, point.y - c.y);
                if(d <= best) { best = d; index = i; }
            }
        }
    }
    if(index != self.hoverIndex) [self reflectHover:index];
    // v1.3.19: 角落模式补命中——绕角图标离轮盘中心远，按层判会被当成
    // 「桌面层」；角落模式允许跨层严格命中，压住图标时层强制回 0
    // （松手开 App 而不是回桌面）。
    if(self.cornerCenters && index < 0 && distance >= self.deadZone) {
        CGFloat hit = self.iconSize * .75;
        CGFloat best = hit;
        for(NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
            if(i == self.dockIndex) continue;
            CGPoint c = [self iconCenterAtIndex:i];
            CGFloat d = (CGFloat)hypot((double)(point.x - c.x), (double)(point.y - c.y));
            if(d <= best) { best = d; index = i; }
        }
        if(index >= 0 && self.tier != 0) {
            self.tier = 0;
            [self reflectTier];
        }
    }
}

- (void)reflectTier {
    // v1.3.19: 角落模式下环带/黄弧形状跟绕角图标对不上，保持隐藏；
    // 「推过图标区回桌面」仍按层判定照常工作。
    if(self.cornerCenters) return;
    BOOL home = self.tier >= 1;
    [CATransaction begin];
    [CATransaction setAnimationDuration:.16];
    self.ringLayer.opacity = home ? .35 : 1;
    self.homeArcLayer.opacity = home ? 1 : 0;
    [CATransaction commit];
}

- (void)applyHoverAtIndex:(NSInteger)index selected:(BOOL)selected {
    if(index < 0 || index >= (NSInteger)self.iconViews.count) return;
    UIImageView *image = self.iconViews[(NSUInteger)index];
    // v1.3.8: 缩放打容器——绿点跟着图标角一起长（同系统角标的按压行为）；
    // 阴影留在图标自己的层上（轮廓跟着圆角走）。
    UIView *holder = (index < (NSInteger)self.iconHolders.count) ? self.iconHolders[(NSUInteger)index] : nil;
    CGFloat scale = selected ? 1.5 : 1;
    [UIView animateWithDuration:.16 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        if(holder) holder.transform = CGAffineTransformMakeScale(scale, scale);
        image.alpha = 1;
    } completion:nil];
    image.layer.shadowColor = UIColor.blackColor.CGColor;
    image.layer.shadowOpacity = selected ? .32 : 0;
    image.layer.shadowRadius = selected ? 10 : 0;
    image.layer.shadowOffset = CGSizeMake(0, selected ? 5 : 0);
}
- (void)reflectHover:(NSInteger)index {
    NSInteger previous = self.hoverIndex;
    _hoverIndex = index;
    // v1.3.18.34: only the icon leaving the hover and the one entering it
    // change. Rebuilding n simultaneous UIView animations + shadow updates on
    // every hover made a finger sweep over the ring do n times the needed work.
    if(previous >= 0 && previous != index) [self applyHoverAtIndex:previous selected:NO];
    if(index >= 0 && index != previous) [self applyHoverAtIndex:index selected:YES];
    if(index >= 0) [self fireHoverHaptic];
}

- (void)fireHoverHaptic {
    CFTimeInterval now = CACurrentMediaTime();
    if(self.lastHapticIndex == self.hoverIndex && now - self.lastHapticAt < kWheelHapticDebounce) return;
    self.lastHapticIndex = self.hoverIndex;
    self.lastHapticAt = now;
    [self.haptic impactOccurredWithIntensity:.42];
    [self.haptic prepare];
}

- (void)fireTierHaptic:(NSInteger)tier {
    if(tier == 0) return;
    [self.haptic impactOccurredWithIntensity:.6];
    [self.haptic prepare];
}

- (void)cancel {
    self.previewMode = NO;
    if(!self.active) { [self teardown]; return; }
    UIView *view = self.view;
    NSArray<UIView *> *holders = self.iconHolders;
    CAShapeLayer *ring = self.ringLayer, *outer = self.outerRingLayer, *home = self.homeArcLayer;
    self.active = NO;
    [CATransaction begin];
    [CATransaction setAnimationDuration:.14];
    ring.opacity = 0;
    if(outer) outer.opacity = 0;
    home.opacity = 0;
    [CATransaction commit];
    // v1.3.8: 退场缩放打容器（图标+绿点一起收）。
    // v1.3.13: 背景层同步淡出（跟弧线一个节奏，收轮盘时屏幕亮回来不突兀）。
    [UIView animateWithDuration:.16 animations:^{
        for(UIView *holder in holders) {
            holder.transform = CGAffineTransformMakeScale(.7, .7);
            holder.alpha = 0;
        }
        if(self.backgroundGlassView) self.backgroundGlassView.alpha = 0;
        if(self.backgroundDimView) self.backgroundDimView.alpha = 0;
    } completion:^(BOOL finished) {
        [view removeFromSuperview];
    }];
    self.view = nil;
    self.iconViews = nil;
    self.iconHolders = nil;
    self.backgroundDimView = nil;
    self.backgroundGlassView = nil;
    self.ringLayer = nil;
    self.outerRingLayer = nil;
    self.homeArcLayer = nil;
    self.hoverIndex = -1;
    self.tier = 0;
}

@end
