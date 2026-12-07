// FMManager+Wheel.m — 转盘：条目生成、任务激活、转盘预览与尺寸设置。
// 纯搬家文件：方法体与 1.0.94 完全一致，实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

@implementation FMManager (Wheel)

// Running tasks first: those are one tap away. With nothing in the background
// the wheel falls back to the launcher inventory so it is never empty.
- (NSArray *)wheelItems {
    return [self wheelItemsWithCount:(NSInteger)Clamp(FMHandleFloat(self.window,@"wheelItemCount",5),3,9)];
}
// The count is a parameter so the settings preview can show a value the slider
// is still deciding on, before it has been written anywhere.
- (NSArray *)wheelItemsWithCount:(NSInteger)want {
    return [self wheelItemsWithInner:want outerCount:-1];
}
// v1.3.12: outerCount < 0 = 按偏好读（自动/固定都由已存值决定）；
// 0 = 自动；> 0 = 固定数量。预览拖动时传实时值，落定前不写偏好。
- (NSArray *)wheelItemsWithInner:(NSInteger)want outerCount:(NSInteger)outerWant {
    want=(NSInteger)Clamp((CGFloat)want,3,9);
    NSMutableSet<NSString*> *seen=[NSMutableSet set];
    // Apps already in a multitask window.
    NSMutableArray *live=[NSMutableArray array];
    for(NSDictionary *task in [LCOrbitMultitask runningTasks]) {
        NSString *key=task[@"path"];
        if(![key isKindOfClass:NSString.class]||!key.length) key=task[@"bundle"];
        if([key isKindOfClass:NSString.class]&&key.length) {
            if([seen containsObject:key]) continue;
            [seen addObject:key];
        }
        UIImage *icon=FMWheelIconForTask(task);
        if(!icon) icon=[UIImage systemImageNamed:@"app.fill"];
        // v1.3.5: 在跑的任务带绿点标记（LCOrbitWheel 在图标右上角画状态圆点）。
        [live addObject:@{@"icon":icon,@"title":task[@"title"]?:@"",@"payload":task,@"running":@YES}];
    }
    // Apps that are not up yet, so the ring can launch something new.
    NSMutableArray *idle=[NSMutableArray array];
    for(NSDictionary *app in [LCOrbitGuestService installedApps]) {
        if(![app[@"launchable"] boolValue]) continue;
        NSString *key=app[@"path"];
        if([key isKindOfClass:NSString.class]&&key.length) {
            if([seen containsObject:key]) continue;
            [seen addObject:key];
        }
        UIImage *icon=FMWheelIconForTask(app);
        if(!icon) icon=[UIImage systemImageNamed:@"app.fill"];
        [idle addObject:@{@"icon":icon,@"title":app[@"title"]?:@"",@"payload":app}];
    }
    // v1.3.6 重写排序：内圈整圈按轮盘 MRU 排——最近打开的居中，依次往两边
    // 排开。展开方向：弧数组从上端排到下端（LCOrbitWheel 按序铺弧），所以
    // 「居中向两边」= 从数组中点开始，先下侧再上侧交替放：中点放最近的，
    // 然后第 1 新的放右边（中点+1）、第 2 新的放左边（中点-1），交替进行。
    id stored=[HostDefaults() objectForKey:Pref(@"wheelRecentKeys")];
    NSArray *memory=[stored isKindOfClass:NSArray.class]?stored:@[];
    // key → 条目（idle 里的记忆表，供 MRU 链取条目）。
    NSMutableDictionary<NSString *,NSDictionary *> *idleByKey=[NSMutableDictionary dictionary];
    for(NSDictionary *item in idle) {
        NSDictionary *app=item[@"payload"];
        if(![app isKindOfClass:NSDictionary.class]) continue;
        NSString *k=FMAppKey(app);
        if([k isKindOfClass:NSString.class]&&k.length) idleByKey[k]=item;
    }
    // MRU 链：按记忆顺序铺（记忆头 = 最近），在跑但不在记忆里的插到链头（最新）。
    NSMutableArray<NSDictionary *> *chain=[NSMutableArray array];
    NSMutableSet<NSString *> *taken=[NSMutableSet set];
    for(NSString *key in memory) {
        if((NSInteger)chain.count>=want+8) break;
        if(![key isKindOfClass:NSString.class]||!key.length) continue;
        NSDictionary *item=idleByKey[key];
        if(item && ![taken containsObject:key]) { [taken addObject:key]; [chain addObject:item]; continue; }
        for(NSDictionary *running in live) {
            NSDictionary *app=running[@"payload"];
            if(![app isKindOfClass:NSDictionary.class]) continue;
            NSString *rk=FMAppKey(app);
            if([rk isKindOfClass:NSString.class]&&[rk isEqualToString:key]&&![taken containsObject:rk]) {
                [taken addObject:rk];
                [chain addObject:running];
                break;
            }
        }
    }
    for(NSInteger i=(NSInteger)live.count-1;i>=0;i--) {
        NSDictionary *running=live[(NSUInteger)i];
        NSDictionary *app=running[@"payload"];
        NSString *rk=[app isKindOfClass:NSDictionary.class]?FMAppKey(app):nil;
        if(rk.length && ![taken containsObject:rk]) { [taken addObject:rk]; [chain insertObject:running atIndex:0]; }
    }
    NSInteger chainUsed=MIN((NSInteger)chain.count,want);
    // 弧序展开：最新（链头）放正中，链上后续交替右、左向外扩。
    // ordered 就是弧数组（index 0 = 弧上端）：一次遍历直接归位，无洞。
    NSMutableArray *items=[NSMutableArray arrayWithCapacity:chainUsed];
    for(NSInteger i=0;i<chainUsed;i++) [items addObject:[NSNull null]];
    {
        NSInteger centre=chainUsed/2;
        for(NSInteger i=0;i<chainUsed;i++) {
            // v1.3.7 修复：偶数链长（4/6/8 个图标）时右侧最后一项按老公式会算出
            // 越界槽位，1.3.6 把它硬 clamp 回链尾——撞掉次新那一项（应用丢失、
            // 顺序错乱）。改为折回：偏移用「距离中点的步数」表示，右侧放不下就
            // 绕到左侧最外端（数学上恰是该时刻唯一空位）；奇数链长永远不会绕。
            NSInteger steps=(i+1)/2;                        // 离中心的距离
            NSInteger offset=(i==0)?0:((i%2==1)?steps:-steps); // 次新向右、再次向左
            NSInteger slot=centre+offset;
            while(slot<0) slot+=chainUsed;                  // 右溢出折回左端
            while(slot>=chainUsed) slot-=chainUsed;
            items[(NSUInteger)slot]=chain[(NSUInteger)i];
        }
    }
    // 剩余名额：MRU 链不够 want 时，按抽屉列表顺序从两端补。
    {
        NSMutableArray<NSDictionary *> *rest=[NSMutableArray array];
        for(NSDictionary *item in idle) {
            BOOL inChain=NO;
            for(NSDictionary *used in chain) if(used==item) { inChain=YES; break; }
            if(!inChain) [rest addObject:item];
        }
        while((NSInteger)items.count<want && rest.count) [items insertObject:rest.firstObject atIndex:0],[rest removeObjectAtIndex:0];
        while((NSInteger)items.count<want && rest.count) [items addObject:rest.lastObject],[rest removeLastObject];
    }
    // v1.3.4: 第二圈。开关关着就到此为止（单圈）。开着时内圈消费剩下的 idle
    // 整体标 @"ring" 上外圈：收藏优先、其余按抽屉列表顺序（idle 本来就是
    // installedApps 顺序，把收藏提到前面），跳过内圈已有的（seen 已保证）。
    // 外圈数量恒 ≥ 内圈+2：用户调小内圈时外圈跟着收，但永远比内圈多。
    // v1.3.12: 数量三态——自动（0，默认）：铺到和内圈一样的疏密度
    // （外圈弧长约 1.5 倍、图标同大小 → 外圈 ≈ 内圈×1.6：5→8、6→10、
    // 9→14，扇形展开节奏均衡）；固定（>0）：用户指定，仍夹 ≥ 内圈+2。
    if(FMHandleBool(self.window,@"wheelOuterEnabled",YES)) {
        NSInteger outerPref = outerWant<0 ? (NSInteger)round(FMHandleFloat(self.window,@"wheelOuterCount",0)) : outerWant;
        NSInteger outerCount;
        if(outerPref<=0)
            outerCount=(NSInteger)Clamp((CGFloat)llround((double)(want*1.6)),want+2,14);
        else
            outerCount=(NSInteger)Clamp((CGFloat)outerPref,6,14);
        outerCount=MAX(outerCount,want+2);
        NSMutableArray *outer=[NSMutableArray array];
        // 收藏优先：抽屉里手动收藏的应用提到外圈最前（最显眼位置）。
        NSArray<NSString *> *pins=[self favorites];
        if(pins.count) {
            for(NSDictionary *item in idle) {
                if((NSInteger)outer.count>=outerCount) break;
                NSDictionary *app=item[@"payload"];
                if(![app isKindOfClass:NSDictionary.class]) continue;
                NSString *key=FMAppKey(app);
                if(key.length && ([pins containsObject:key] || [pins containsObject:app[@"path"]]))
                    [outer addObject:item];
            }
        }
        // 其余按抽屉列表顺序补足。
        for(NSDictionary *item in idle) {
            if((NSInteger)outer.count>=outerCount) break;
            if([outer containsObject:item]) continue;
            [outer addObject:item];
        }
        // 标记并追加：外圈条目带 @"ring":@YES，LCOrbitWheel 按此上第二圈。
        for(NSDictionary *item in outer) {
            NSMutableDictionary *tagged=[item mutableCopy];
            tagged[@"ring"]=@YES;
            [items addObject:tagged];
        }
    }
    // No desktop glyph in the ring: the pull past the outer line is the only
    // way to go home now.
    return items;
}
- (void)activateWheelTask:(NSDictionary *)task {
    if(![task isKindOfClass:NSDictionary.class]) return;
    if([task[@"payload"] isKindOfClass:NSString.class] &&
       [task[@"payload"] isEqualToString:FMWheelHomePayload]) {
        FMHaptic(UIImpactFeedbackStyleRigid,.5);
        FMLog(@"edge-swipe",@"wheel-home-icon");
        [self goHomeSwipe];
        return;
    }
    FMHaptic(UIImpactFeedbackStyleRigid,.5);
    // v1.3.2: 轮盘自己的 MRU——后台全划掉后轮盘还能按打开顺序排位。
    FMRememberWheelApp(task);
    // Inside the host a running task is switched to; a Guest can only ask LC
    // to launch the app again, and a plain inventory entry is launched the same
    // way.
    if(task[@"token"] && FMHostUI()) {
        NSError *error=nil;
        if(![LCOrbitMultitask activateTask:task error:&error]) {
            FMLog(@"wheel",[NSString stringWithFormat:@"activate-failed %@",error.localizedDescription?:@""]);
            NSString *path=task[@"path"];
            if([path isKindOfClass:NSString.class]&&path.length) [self launchPath:path uuid:task[@"uuid"]];
        }
        return;
    }
    NSString *path=task[@"path"];
    if([path isKindOfClass:NSString.class]&&path.length)
        [self launchPath:path uuid:task[@"uuid"]];
}
- (void)goHomeSwipe {
    // A gesture must land at once: no confirmation sheet, unlike the explicit
    // "back to LiveContainer" row.
    SetPref(@"lastActiveAppKey",@"ui");
    sHasAttemptedAutoLaunch=YES;
    if([LCOrbitMultitask isEnabled]) {
        [LCOrbitMultitask showHome];self.isOpen=NO;[self draw];return;
    }
    if(FMHostUI()) { self.isOpen=NO;[self draw];return; }
    [self launchPath:@"ui" uuid:nil];
}
// The wheel sliders are continuous and drive the real wheel on the page (see
// showWheelPreview), so a row itself only needs a number and a hint.
- (void)settingWheelLiveSlider:(UIStackView *)s title:(NSString *)title key:(NSString *)key
                           min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag
                        format:(NSString *(^)(CGFloat))format hint:(NSString *)hintText {
    UIView *row=[UIView new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    [row.heightAnchor constraintEqualToConstant:98].active=YES;
    UILabel *caption=[self label:title size:14 weight:UIFontWeightMedium];
    caption.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:caption];
    UILabel *value=[self label:@"" size:12 weight:UIFontWeightMedium];
    value.tag=1200+tag;
    value.text=format(Clamp(FloatPref(key,def),min,max));
    value.textAlignment=NSTextAlignmentRight;
    value.textColor=FMThemeColor(FMColorSecondary);
    value.translatesAutoresizingMaskIntoConstraints=NO;
    [value setContentHuggingPriority:1000 forAxis:UILayoutConstraintAxisHorizontal];
    [row addSubview:value];
    UISlider *slider=[UISlider new];
    slider.minimumValue=min;
    slider.maximumValue=max;
    slider.value=Clamp(FloatPref(key,def),min,max);
    slider.tag=tag;
    slider.accessibilityLabel=title;
    // Every step is shown live; the write still waits for release.
    slider.continuous=YES;
    slider.tintColor=FMAccent();
    [slider addTarget:self action:@selector(valueSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self attachWheelPreviewToSlider:slider];
    slider.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:slider];
    UILabel *hint=[self label:hintText size:11 weight:UIFontWeightRegular];
    hint.textColor=FMThemeColor(FMColorSecondary);
    hint.numberOfLines=0;
    hint.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:hint];
    [NSLayoutConstraint activateConstraints:@[
        [caption.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [caption.topAnchor constraintEqualToAnchor:row.topAnchor constant:10],
        [value.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [value.firstBaselineAnchor constraintEqualToAnchor:caption.firstBaselineAnchor],
        [value.leadingAnchor constraintGreaterThanOrEqualToAnchor:caption.trailingAnchor constant:8],
        [slider.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [slider.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [slider.topAnchor constraintEqualToAnchor:caption.bottomAnchor constant:6],
        [hint.topAnchor constraintEqualToAnchor:slider.bottomAnchor constant:2],
        [hint.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [hint.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16]
    ]];
    UIView *card=FMCreateGroupedCard(@[row],16);
    if(card) [s addArrangedSubview:card];
}
// v1.3.4: settingReachRow/settingSpanRow/settingBulgeRow/settingArcGapRow/
// settingIconSizeRow 五个包装方法已删——外观页瘦身后唯一调用方是
// FMWheelSettingsController，它直接用 settingWheelLiveSlider 构建（见
// FMWheelSettings.m 的 wheelRow）。
// The bulge label: the sagitta in points, and the ceiling — a bulge past the
// reach would curl the ends behind the bead, so the arc stops at the
// semicircle and the label says so.
- (NSString *)wheelBulgeText:(CGFloat)value {
    NSDictionary *shape=[self wheelShapeValues];
    CGFloat reach=[shape[@"reach"] doubleValue];
    if(value >= reach) return [NSString stringWithFormat:@"%.0f 点（半圆最胖）",reach];
    return [NSString stringWithFormat:@"%.0f 点",value];
}
// v1.3: the shape prefs, with the 1.1.7 handover — an old config only has
// wheelRadius, so the three values that draw the identical built-in arc
// (the 76° circle at that radius) stand in until the sliders are touched.
// Nothing is written back; the first slider release saves the new keys.
- (NSDictionary *)wheelShapeValues {
    // v1.3.18.2: 横竖屏分套——横屏先读 land. 键，没调过沿用竖屏的旧交接逻辑。
    BOOL land=FMWindowIsLandscape(self.window);
    id saved=[HostDefaults() objectForKey:FMHandleKey(self.window,@"wheelReach")];
    if(land && ![saved isKindOfClass:NSNumber.class])
        saved=[HostDefaults() objectForKey:Pref(@"wheelReach")];
    if([saved isKindOfClass:NSNumber.class])
        return @{@"reach":@(Clamp(FMHandleFloat(self.window,@"wheelReach",118),60,260)),
                 @"span":@(Clamp(FMHandleFloat(self.window,@"wheelSpan",229),80,520)),
                 @"bulge":@(Clamp(FMHandleFloat(self.window,@"wheelBulge",90),6,220))};
    CGFloat radius=Clamp(FloatPref(@"wheelRadius",118),90,170);
    // The built-in arc: half angle 1.33 rad (≈76°), a plain circle — span and
    // bulge follow from the old radius.
    return @{@"reach":@(radius),
             @"span":@(2*radius*sin(1.33)),
             @"bulge":@(radius*(1-cos(1.33)))};
}
// Left stop = follow the ring; anything else is a fixed size in points. The
// wheel cuts a size the arc cannot hold, so the label says when that happened.
// (The row itself now lives in FMWheelSettings.m — see the note above.)
- (NSString *)wheelIconSizeText:(CGFloat)value {
    if(value<=0) return @"跟随转盘";
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    if(wheel.isActive && wheel.previewMode && wheel.iconSizeCapped)
        return [NSString stringWithFormat:@"%.0f 点（已到上限）",value];
    return [NSString stringWithFormat:@"%.0f 点",value];
}
// The real wheel drawn over the settings page, around the spot the bead is
// parked on, with the user's own app icons: the slider then shows the gesture
// itself rather than a diagram of it. The overlay ignores touches, so the
// slider underneath keeps working. It goes away by itself shortly after the
// thumb lifts.
- (void)attachWheelPreviewToSlider:(UISlider *)slider {
    [slider addTarget:self action:@selector(wheelPreviewBegan:) forControlEvents:UIControlEventTouchDown];
    [slider addTarget:self action:@selector(wheelPreviewEnded:)
     forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
}
- (void)wheelPreviewBegan:(UISlider *)slider {
    _wheelPreviewGeneration++;
    _wheelPreviewTouches++;
    [self showWheelPreview];
}
- (void)wheelPreviewEnded:(UISlider *)slider {
    if(_wheelPreviewTouches>0) _wheelPreviewTouches--;
    // The value only counts once it has landed. A cancelled touch keeps what
    // the slider shows, because the thumb has already moved there.
    NSString *key=[self valueSliderKeyForTag:slider.tag];
    if(key) {
        CGFloat value=round(slider.value);
        SetPref(key,@(value));
        FMLog(@"gesture-setting",[NSString stringWithFormat:@"%@=%.1f",key,value]);
    }
    if(_wheelPreviewTouches>0) return;
    NSUInteger generation=_wheelPreviewGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if(generation!=_wheelPreviewGeneration || _wheelPreviewTouches>0) return;
        [self hideWheelPreview];
    });
}
- (void)showWheelPreview {
    if(_wheelActive) return;
    UIWindow *host=self.settingsWindow?:self.settingsScreen.window;
    if(!host || host.bounds.size.width<=0) return;
    NSArray *items=[self wheelItems];
    if(items.count==0) return;
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    wheel.previewMode=YES;
    [self applyWheelSettingsTo:wheel];
    [wheel beginInView:host
                center:[self wheelPreviewCenterInHost:host]
                 items:items];
}
// The wheel settings beginInView does not take as parameters.
- (void)applyWheelSettingsTo:(LCOrbitWheel *)wheel {
    wheel.homeGap=Clamp(FMHandleFloat(self.window,@"wheelArcGap",48),30,200);
    wheel.iconSizeOverride=Clamp(FMHandleFloat(self.window,@"wheelIconSize",0),0,64);
    // v1.3.13: 背景效果——压暗/清透玻璃（两个独立开关，可叠加，都默认关）。
    // v1.3.14: 玻璃改真·清透（纯 alpha 白纱，不模糊），浓度各一根滑杆。
    wheel.dimBackground=FMHandleBool(self.window,@"wheelDimBackground",NO);
    wheel.glassBackground=FMHandleBool(self.window,@"wheelGlassBackground",NO);
    wheel.dimAlpha=Clamp(FMHandleFloat(self.window,@"wheelDimAlpha",.18),0,.6);
    wheel.glassAlpha=Clamp(FMHandleFloat(self.window,@"wheelGlassAlpha",.25),0,.6);
    // v1.3: the shape in three decoupled dimensions; wheelShapeValues carries
    // the 1.1.7 wheelRadius handover.
    NSDictionary *shape=[self wheelShapeValues];
    [wheel setShapeReach:[shape[@"reach"] doubleValue]
                    span:[shape[@"span"] doubleValue]
                   bulge:[shape[@"bulge"] doubleValue]];
}
- (void)updateWheelPreviewForSlider:(UISlider *)slider value:(CGFloat)value {
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    if(!wheel.isActive || !wheel.previewMode) [self showWheelPreview];
    if(!wheel.isActive || !wheel.previewMode) return;
    // v1.3: the three shape sliders re-lay the running wheel out in place —
    // the dragged one changes, the other two hold their stored values.
    if(slider.tag==40 || slider.tag==41 || slider.tag==42) {
        NSDictionary *shape=[self wheelShapeValues];
        CGFloat reach=[shape[@"reach"] doubleValue];
        CGFloat span=[shape[@"span"] doubleValue];
        CGFloat bulge=[shape[@"bulge"] doubleValue];
        if(slider.tag==40) reach=value;
        else if(slider.tag==41) span=value;
        else bulge=value;
        [wheel setShapeLiveReach:reach span:span bulge:bulge];
        return;
    }
    if(slider.tag==43) {
        [wheel setHomeGapLive:Clamp(value,20,110)];
        return;
    }
    if(slider.tag==44) {
        [wheel setIconSizeLive:Clamp(value,0,64)];
        return;
    }
    // A different app count changes which icons sit on the ring, so the wheel
    // is built again; preview mode has no pop-in, so nothing flickers.
    // v1.3.12: 内圈数（39）拖动时带上外圈滑杆的实时值（外圈跟着内圈变，
    // 双圈预览同步）；外圈数（62）拖动时带上内圈滑杆的实时值。另一根滑杆
    // 不在拖动时读它的已存值。
    UIWindow *host=self.settingsWindow?:self.settingsScreen.window;
    if(!host) return;
    NSInteger inner=(NSInteger)value;
    NSInteger outer=-1;
    UISlider *companion=nil;
    if(slider.tag==39 || slider.tag==62) {
        NSInteger companionTag=(slider.tag==39)?62:39;
        companion=(UISlider *)[self.settingsScreen viewWithTag:companionTag];
        if([companion isKindOfClass:UISlider.class] && companion.tracking)
            outer=(NSInteger)round(companion.value);
    }
    NSArray *items=[self wheelItemsWithInner:inner outerCount:outer];
    if(items.count==0) return;
    [self applyWheelSettingsTo:wheel];
    [wheel beginInView:host
                center:[self wheelPreviewCenterInHost:host]
                 items:items];
}
- (CGPoint)wheelPreviewCenterInHost:(UIView *)host {
    CGSize size=host.bounds.size;
    CGPoint fallback=CGPointMake(size.width-28,size.height*.45);
    UIView *orb=self.orb;
    if(!orb || !orb.superview) return fallback;
    CGPoint center=[orb.superview convertPoint:orb.center toView:host];
    // The bead may sit on another display or mid-screen after a drag; the
    // preview still has to land on this screen.
    if(center.x<40 || center.x>size.width-40 || center.y<40 || center.y>size.height-40) return fallback;
    return center;
}
- (void)hideWheelPreview {
    _wheelPreviewGeneration++;
    _wheelPreviewTouches=0;
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    if(wheel.isActive && wheel.previewMode) [wheel cancel];
}

// ---------------------------------------------------------------------------
// v1.3: the wheel's life cycle, shared by whoever drives it. The bead no
// longer opens the wheel — the edge handle does (FMManager+EdgeHandle.m) —
// but the items, the settings application and the release handling are the
// same for any driver.

// Builds the wheel around an anchor (the edge handle's centre). NO when there
// is nothing to show (empty inventory); the caller then just does nothing.
- (BOOL)beginWheelAtAnchor:(CGPoint)anchor {
    if(_wheelActive) return YES;
    NSArray *items=[self wheelItems];
    if(items.count==0) return NO;
    _wheelItems=items;
    _wheelActive=YES;
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    wheel.previewMode=NO;
    [self applyWheelSettingsTo:wheel];
    [wheel beginInView:self.overlayView
                center:anchor
                 items:items];
    return YES;
}
- (void)updateWheelPoint:(CGPoint)point {
    [[LCOrbitWheel sharedWheel] updatePoint:point];
}
// Reads what the finger landed on, tears the wheel down, then acts: past the
// yellow strip = desktop, on an icon = that task, inside the dead zone = nothing.
- (void)endWheelAndActivate {
    if(!_wheelActive) return;
    _wheelActive=NO;
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    NSInteger tier=wheel.tier;
    NSInteger index=wheel.hoverIndex;
    [wheel cancel];
    NSArray *items=_wheelItems;
    _wheelItems=nil;
    if(tier>=1) {
        FMLog(@"edge-wheel",@"wheel-home");
        [self goHomeSwipe];
    } else if(index>=0 && index<(NSInteger)items.count) {
        [self activateWheelTask:items[(NSUInteger)index][@"payload"]];
    }
}
- (void)cancelWheel {
    if(_wheelActive) {
        [[LCOrbitWheel sharedWheel] cancel];
        _wheelActive=NO;
        _wheelItems=nil;
    }
}

@end

