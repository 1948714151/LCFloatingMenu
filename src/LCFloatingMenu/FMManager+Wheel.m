// FMManager+Wheel.m — 转盘：条目生成、任务激活、转盘预览与尺寸设置。
// 实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

// ordered 中从 start 起的 count 个条目，按「头一个居中、其后先下后上交替
// 向外」铺成一条弧。返回数组的下标是屏幕上的槽位。两侧放不下时折回另一
// 端；奇数条目的正中始终唯一。内外圈共用这一份排布，避免两段公式各自漂移。
static NSMutableArray *FMWheelCenteredArc(NSArray *ordered, NSInteger start, NSInteger count) {
    NSMutableArray *arc=[NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for(NSInteger i=0;i<count;i++) [arc addObject:[NSNull null]];
    NSInteger centre=count/2;
    for(NSInteger i=0;i<count;i++) {
        NSInteger steps=(i+1)/2;
        NSInteger offset=(i==0)?0:((i%2==1)?steps:-steps);
        NSInteger slot=centre+offset;
        while(slot<0) slot+=count;
        while(slot>=count) slot-=count;
        arc[(NSUInteger)slot]=ordered[(NSUInteger)(start+i)];
    }
    return arc;
}

// 轮盘条目只带任务/应用数据；图标按排位结果解码，未显示的条目不碰磁盘。
// 没有可用图标时保留占位，槽位不会因为图标失败而消失。
static void FMWheelAttachIcons(NSMutableArray *items) {
    for(NSUInteger i=0;i<items.count;i++) {
        NSDictionary *item=items[i];
        if(![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *payload=[item[@"payload"] isKindOfClass:NSDictionary.class]?item[@"payload"]:nil;
        UIImage *icon=payload?FMWheelIconForTask(payload):nil;
        if(!icon) icon=[UIImage systemImageNamed:@"app.fill"];
        NSMutableDictionary *shown=[item mutableCopy];
        shown[@"icon"]=icon;
        items[i]=shown;
    }
}

// v1.3.24: 轮盘专用置顶显示窗口——只负责画图标和黄弧，永不拦截任何触摸。
@interface FMWheelTopWindow : UIWindow @end
@implementation FMWheelTopWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
@end

// 在跑任务多带一个 running 标记（绿点）；普通库存条目不写这个键。
static NSDictionary *FMWheelPoolItem(id title, NSDictionary *payload, BOOL running) {
    NSMutableDictionary *item=[@{@"title":title?:@"",@"payload":payload} mutableCopy];
    if(running) item[@"running"]=@YES;
    return item;
}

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
        // v1.3.5: 在跑的任务带绿点标记（LCOrbitWheel 在图标右上角画状态圆点）。
        [live addObject:FMWheelPoolItem(task[@"title"],task,YES)];
    }
    // Apps that are not up yet, so the ring can launch something new.
    NSMutableArray *idle=[NSMutableArray array];
    // v1.3.18.34: the wheel used to run a fresh inventory scan even though every
    // other drawer page shares the 1.5s snapshot, and it loaded every installed
    // app's icon even though at most 23 slots are shown. Opening the wheel or
    // dragging a count slider therefore did hundreds of file reads on the main
    // thread. Use the invalidated snapshot and fill in icons only for the final
    // visible entries below.
    for(NSDictionary *app in InstalledAppsCached()) {
        if(![app[@"launchable"] boolValue]) continue;
        NSString *key=app[@"path"];
        if([key isKindOfClass:NSString.class]&&key.length) {
            if([seen containsObject:key]) continue;
            [seen addObject:key];
        }
        [idle addObject:FMWheelPoolItem(app[@"title"],app,NO)];
    }
    // v1.3.18.24 重写排位：整条顺序 = 收藏（固定位）→ 最近使用（MRU）→ 其余
    // （抽屉顺序）。内圈取前 want 个、外圈取接下来的 outerCount 个，都是
    // 「居中向两边」铺弧。收藏固定占内圈最靠里的槽位：列表序第 1 个收藏永远
    // 正中、第 2、3 个在两侧交替往外（v1.3.18.29 屏幕口径：先正中下方、后上方，两种把手方向一致），位置不随最近使用变动（肌肉记忆，闭眼
    // 可点）；v1.3.18.25 起收藏顺序 = 应用列表（管理应用拖拽）序。最近使用的
    // 填收藏块外侧，越近越靠里。没收藏就整圈按 MRU 排（和旧版「最近居中」
    // 一致）。
    // v1.3.18.26: 收藏全部固定——不再只认内圈槽位数，多出来的收藏按列表序
    // 继续往第二圈铺（外圈正中=第 want+1 个收藏，再交替往外），普通应用
    // （MRU+抽屉序）排在所有收藏后面。收藏比总槽位还多时只显示前总槽数个
    // （收藏永远优先于普通应用占位）。
    id stored=[HostDefaults() objectForKey:Pref(@"wheelRecentKeys")];
    NSArray *memory=[stored isKindOfClass:NSArray.class]?stored:@[];
    // 统一池（live 在前），条目指针唯一；used 记录已落位的，后面不再取。
    NSMutableArray *pool=[NSMutableArray arrayWithArray:live];
    [pool addObjectsFromArray:idle];
    NSMutableArray *ordered=[NSMutableArray array];
    NSMutableSet *used=[NSMutableSet set];
    // 1) 收藏固定位：按应用列表顺序（favoritesInListOrder）全部进 ordered，
    //    对不上（已卸载）就跳过。内圈装得下就全在内圈，装不下的按列表序接着
    //    铺进外圈固定位（v1.3.18.26：收藏全固定，不再只认内圈槽位数）。
    for(NSString *pin in [self favoritesInListOrder]) {
        if(![pin isKindOfClass:NSString.class]||!pin.length) continue;
        for(NSDictionary *item in pool) {
            NSDictionary *app=item[@"payload"];
            if(![app isKindOfClass:NSDictionary.class]||[used containsObject:item]) continue;
            NSString *key=FMAppKey(app);
            NSString *path=[app[@"path"] isKindOfClass:NSString.class]?app[@"path"]:nil;
            if([key isEqualToString:pin]||(path&&[path isEqualToString:pin])) {
                [used addObject:item];[ordered addObject:item];break;
            }
        }
    }
    // 2) MRU 链：按记忆顺序铺（记忆头 = 最近），在跑但不在记忆里的插到链头（最新）。
    NSMutableArray<NSDictionary *> *chain=[NSMutableArray array];
    for(NSString *key in memory) {
        if((NSInteger)chain.count>=24) break;
        if(![key isKindOfClass:NSString.class]||!key.length) continue;
        for(NSDictionary *item in pool) {
            NSDictionary *app=item[@"payload"];
            if(![app isKindOfClass:NSDictionary.class]||[used containsObject:item]) continue;
            NSString *rk=FMAppKey(app);
            if([rk isKindOfClass:NSString.class]&&[rk isEqualToString:key]) {
                [used addObject:item];[chain addObject:item];break;
            }
        }
    }
    for(NSInteger i=(NSInteger)live.count-1;i>=0;i--) {
        NSDictionary *running=live[(NSUInteger)i];
        if([used containsObject:running]) continue;
        [used addObject:running];
        [chain insertObject:running atIndex:0];
    }
    [ordered addObjectsFromArray:chain];
    // 3) 其余按抽屉列表顺序垫底（外圈也从这里按顺序取）。
    for(NSDictionary *item in idle) {
        if([used containsObject:item]) continue;
        [used addObject:item];
        [ordered addObject:item];
    }
    // 弧序展开：ordered[0]（收藏头/最近）放正中，后续先下、后上交替向外扩
    //（slot+1 侧渲染在正中下方；LCOrbitWheel v1.3.18.29 已统一左右把手的上下方向）。
    // v1.3.7 的折回保留：一侧放不下折回另一端，奇数永不绕。
    NSInteger chainUsed=MIN((NSInteger)ordered.count,want);
    NSMutableArray *items=FMWheelCenteredArc(ordered,0,chainUsed);
    // v1.3.4: 第二圈。开关关着就到此为止（单圈）。
    // v1.3.18.24: 外圈直接接在内圈后面从 ordered 取——内圈用掉的条目在外圈
    // 不可能再出现（旧版重新遍历 idle，内圈应用会原样再上外圈 → 重复 bug）。
    // 外圈同样是「居中向两边」：正中放剩下的里面最靠前的，越远越靠后。
    // v1.3.18.26: 收藏超出内圈的部分就是「剩下的里面最靠前的」——外圈正中 =
    // 第 want+1 个收藏，再按列表序交替往外铺完收藏，然后才轮到 MRU/抽屉序。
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
        NSInteger outerUsed=MIN((NSInteger)ordered.count-chainUsed,outerCount);
        NSArray *outer=FMWheelCenteredArc(ordered,chainUsed,outerUsed);
        // 标记并追加：外圈条目带 @"ring":@YES，LCOrbitWheel 按此上第二圈
        // （数组顺序 = 弧上端到下端，正中即数组中点；v1.3.18.29 起两种朝向都成立）。
        for(NSDictionary *item in outer) {
            NSMutableDictionary *tagged=[item mutableCopy];
            tagged[@"ring"]=@YES;
            [items addObject:tagged];
        }
    }
    // No desktop glyph in the ring: the pull past the outer line is the only
    // way to go home now.
    // v1.3.18.34: decode icons after the layout has decided which entries the
    // wheel actually shows. A short wheel no longer pays for the whole inventory
    // nor for the long list of MRU/favorites that could not fit.
    FMWheelAttachIcons(items);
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
// v1.3.18.39: 固定点数 16~48（跟随转盘段已砍）。
- (NSString *)wheelIconSizeText:(CGFloat)value {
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
        slider.value=value;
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
    // v1.3.18.39: 图标大小改为固定点数 16~48（旧"跟随转盘"值 0 归到默认 28）。
    CGFloat iconSize=FMHandleFloat(self.window,@"wheelIconSize",28);
    if(iconSize<=0) iconSize=28;
    wheel.iconSizeOverride=Clamp(iconSize,16,60);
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
    if(slider.tag==FMWheelSliderTagReach || slider.tag==FMWheelSliderTagSpan || slider.tag==FMWheelSliderTagBulge) {
        NSDictionary *shape=[self wheelShapeValues];
        CGFloat reach=[shape[@"reach"] doubleValue];
        CGFloat span=[shape[@"span"] doubleValue];
        CGFloat bulge=[shape[@"bulge"] doubleValue];
        if(slider.tag==FMWheelSliderTagReach) reach=value;
        else if(slider.tag==FMWheelSliderTagSpan) span=value;
        else bulge=value;
        [wheel setShapeLiveReach:reach span:span bulge:bulge];
        return;
    }
    if(slider.tag==FMWheelSliderTagArcGap) {
        [wheel setHomeGapLive:Clamp(value,30,200)];
        return;
    }
    if(slider.tag==FMWheelSliderTagIconSize) {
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
    if(slider.tag==FMWheelSliderTagItemCount || slider.tag==FMWheelSliderTagOuterCount) {
        NSInteger companionTag=(slider.tag==FMWheelSliderTagItemCount)?FMWheelSliderTagOuterCount:FMWheelSliderTagItemCount;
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

// ---- 应用排序页临时轮盘预览：平时不常驻；勾选收藏/调整排序时弹出并刷新，
// 停手满 2.5 秒自动收起。顶部「轮盘预览」开关（wheelSortPreviewEnabled）为总开关。
- (BOOL)canShowSortWheelPreview {
    if(!BoolPref(@"wheelSortPreviewEnabled",YES) || _wheelActive) return NO;
    UINavigationController *nav = self.settingsNavigation;
    // 只在应用排序页本页显示（防离开页面后才执行的延迟回调在其他页弹出）。
    if(![nav.topViewController isKindOfClass:FMSettingsSectionController.class]) return NO;
    NSString *key = ((FMSettingsSectionController *)nav.topViewController).sectionKey;
    return [key isEqualToString:@"apps"];
}
- (void)showSortWheelPreview {
    if(![self canShowSortWheelPreview]) return;
    UIWindow *host = self.settingsWindow ?: self.settingsScreen.window;
    if(!host || host.bounds.size.width <= 0) return;
    LCOrbitWheel *wheel = [LCOrbitWheel sharedWheel];
    if(wheel.isActive && !wheel.previewMode) return;
    NSArray *items = [self wheelItems];
    if(items.count == 0) return;
    // 递增令牌使上一次 2.5s 回调失效；旧预览由 beginInView 内部 teardown 直接移除（无淡出残影）。
    _sortWheelPreviewTimerToken++;
    wheel.previewMode = YES;
    [self applyWheelSettingsTo:wheel];
    [wheel beginInView:host
                center:[self wheelPreviewCenterInHost:host]
                 items:items];
    _sortWheelPreviewActive = YES;
    NSUInteger token = _sortWheelPreviewTimerToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if(token == self->_sortWheelPreviewTimerToken && self->_sortWheelPreviewActive)
            [self hideSortWheelPreview];
    });
}
- (void)hideSortWheelPreview {
    _sortWheelPreviewTimerToken++;   // 作废所有待执行的自动隐藏回调
    BOOL was = _sortWheelPreviewActive;
    _sortWheelPreviewActive = NO;
    if(!was) return;
    LCOrbitWheel *wheel = [LCOrbitWheel sharedWheel];
    if(wheel.isActive && wheel.previewMode) [wheel cancel];
}
- (void)sortPreviewSwitchChanged:(UISwitch *)sw {
    SetPref(@"wheelSortPreviewEnabled",@(sw.isOn));
    if(sw.isOn) [self showSortWheelPreview];
    else [self hideSortWheelPreview];
}


// ---------------------------------------------------------------------------
// v1.3: the wheel's life cycle, shared by whoever drives it. The bead no
// longer opens the wheel — the edge handle does (FMManager+EdgeHandle.m) —
// but the items, the settings application and the release handling are the
// same for any driver.

// Builds the wheel around an anchor (the edge handle's centre). NO when there
// is nothing to show (empty inventory); the caller then just does nothing.
// 把轮盘放进独立于热区的置顶窗口，层级压过前台 App 窗口（低于设置页 90 和系统 Alert）。
// anchor 参数与返回值均对应 overlayView 坐标系（overlayView 与置顶窗口同为全屏，转换保持一致）。
- (UIView *)topWheelHostView {
    UIWindowScene *scene=self.overlayView.window.windowScene?:self.window.windowScene;
    if(!scene) return self.overlayView;
    if(_fmTopWheelWindow && _fmTopWheelWindow.windowScene!=scene) {
        _fmTopWheelWindow.hidden=YES;
        _fmTopWheelWindow=nil;
        _fmTopWheelHost=nil;
    }
    if(!_fmTopWheelWindow) {
        FMWheelTopWindow *w=[[FMWheelTopWindow alloc] initWithWindowScene:scene];
        w.backgroundColor=UIColor.clearColor;
        w.opaque=NO;
        UIViewController *vc=[UIViewController new];
        vc.view.backgroundColor=UIColor.clearColor;
        vc.view.userInteractionEnabled=NO;
        w.rootViewController=vc;
        _fmTopWheelWindow=w;
        _fmTopWheelHost=vc.view;
    }
    CGRect f=scene.coordinateSpace.bounds;
    if(f.size.width>0 && f.size.height>0) {
        _fmTopWheelWindow.frame=f;
        _fmTopWheelHost.frame=_fmTopWheelWindow.bounds;
    }
    // 找当前前台普通窗口的最高层级（排除设置窗与系统 Alert 类窗口），把轮盘压到它上面。
    CGFloat maxOther=UIWindowLevelNormal;
    NSMutableArray<NSString *> *tops=[NSMutableArray array];
    for(UIWindow *other in scene.windows) {
        if(!other || other==_fmTopWheelWindow || other.hidden || other.alpha<.01) continue;
        if(other.windowLevel>UIWindowLevelNormal)
            [tops addObject:[NSString stringWithFormat:@"%@:%.0f",NSStringFromClass(other.class),other.windowLevel]];
        if(other.windowLevel<UIWindowLevelNormal+90)
            maxOther=MAX(maxOther,other.windowLevel);
    }
    CGFloat level=MAX(UIWindowLevelNormal+85,maxOther+1);
    if(self.settingsWindow && !self.settingsWindow.hidden)
        level=MIN(level,UIWindowLevelNormal+85);
    level=MIN(level,UIWindowLevelAlert-1);
    _fmTopWheelWindow.windowLevel=level;
    _fmTopWheelWindow.hidden=NO;
    FMLog(@"edge-wheel",[NSString stringWithFormat:@"wheel-top level=%.0f others=[%@]",
        level,[tops componentsJoinedByString:@","]]);
    return _fmTopWheelHost?:self.overlayView;
}
- (void)hideTopWheelWindow {
    if(_fmTopWheelWindow) _fmTopWheelWindow.hidden=YES;
}

- (BOOL)beginWheelAtAnchor:(CGPoint)anchor {
    if(_wheelActive) return YES;
    NSArray *items=[self wheelItems];
    if(items.count==0) return NO;
    UIView *host=[self topWheelHostView];
    CGPoint anchorInHost=[self.overlayView convertPoint:anchor toView:host];
    _wheelItems=items;
    _wheelActive=YES;
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    wheel.previewMode=NO;
    [self applyWheelSettingsTo:wheel];
    [wheel beginInView:host
                center:anchorInHost
                 items:items];
    FMLog(@"edge-wheel",[NSString stringWithFormat:@"wheel-shown inTopWindow=%d",host!=self.overlayView?1:0]);
    return YES;
}
- (void)updateWheelPoint:(CGPoint)point {
    LCOrbitWheel *wheel=[LCOrbitWheel sharedWheel];
    if(_fmTopWheelHost && _wheelActive) point=[self.overlayView convertPoint:point toView:_fmTopWheelHost];
    [wheel updatePoint:point];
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
    [self hideTopWheelWindow];
    NSArray *items=_wheelItems;
    _wheelItems=nil;
    if(tier>=1) {
        FMLog(@"edge-wheel",@"wheel-home");
        [self goHomeSwipe];
    } else if(index>=0 && index<(NSInteger)items.count) {
        FMLog(@"edge-wheel",[NSString stringWithFormat:@"wheel-open idx=%ld",index]);
        [self activateWheelTask:items[(NSUInteger)index][@"payload"]];
    } else {
        FMLog(@"edge-wheel",@"wheel-cancel-nosel");
    }
}
- (void)cancelWheel {
    if(_wheelActive) {
        [[LCOrbitWheel sharedWheel] cancel];
        _wheelActive=NO;
        _wheelItems=nil;
    }
    [self hideTopWheelWindow];
}

@end
