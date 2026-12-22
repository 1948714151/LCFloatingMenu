// FMKit.m — 微珠共享 C 助手的实现：偏好快照/读写、主题配色、把手与水滴几何、
// 弹出动画、图标重采样、设置行工厂、小型控件类（FMHitButton/FMGroupedRowControl 等）。
// 这些函数原本是 LCFloatingMenu.m 的文件级 static；拆分类后由 FMKit.h 统一声明。
#import "FMKit.h"

// How long the bead must stay under a still finger before releasing opens the
// settings page (a shorter press is a tap and opens the task switcher). The
// haptic fires at the same instant, so "release on the buzz" still works.
// 1.1.5: this is a slider (holdOpenSeconds, 0.10–2.00 s in 0.05 s steps) and is
// read on every use, so a moved thumb applies to the very next press. Anything
// outside the range — key missing, hand-edited config, NaN — is the old fixed
// 0.35 s, so a bad value can never leave the bead unable to open settings.
NSTimeInterval FMHoldOpenSeconds(void) {
    double v=FloatPref(@"holdOpenSeconds",0.35);
    if(!(v>=0.10 && v<=2.00)) v=0.35;
    return v;
}
// v1.3.18.2: 轮盘把手横竖屏分套的方向判定与键名。方向优先看给的窗口
// （宽>高），nil 时找活跃场景的坐标空间，再不行按竖屏处理。
BOOL FMWindowIsLandscape(UIWindow *window) {
    if(window) return CGRectGetWidth(window.bounds)>CGRectGetHeight(window.bounds);
    UIWindowScene *scene=FMStyleScene;
    if(!scene) {
        for(UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if([s isKindOfClass:UIWindowScene.class] &&
               s.activationState==UISceneActivationStateForegroundActive) { scene=(UIWindowScene *)s; break; }
        }
    }
    if(scene) return CGRectGetWidth(scene.coordinateSpace.bounds)>CGRectGetHeight(scene.coordinateSpace.bounds);
    return NO;
}
// 横屏套的键名（竖屏就是原名，老配置不动）。
NSString *FMHandleKey(UIWindow *window, NSString *base) {
    return FMWindowIsLandscape(window)?[@"land." stringByAppendingString:base]:base;
}
// 读分套值：竖屏读原名；横屏读 "land." 键，没存过回落竖屏现值（沿用现值），
// 再回落出厂默认。写则总是写当前方向自己的键，调过之后两套才彻底分开。
CGFloat FMHandleFloat(UIWindow *window, NSString *base, CGFloat def) {
    if(!FMWindowIsLandscape(window)) return FloatPref(base,def);
    return FloatPref([@"land." stringByAppendingString:base],FloatPref(base,def));
}
// 开关同理（停手自动淡化/第二圈/回桌面/背景效果等轮盘行为开关）。
BOOL FMHandleBool(UIWindow *window, NSString *base, BOOL def) {
    if(!FMWindowIsLandscape(window)) return BoolPref(base,def);
    return BoolPref([@"land." stringByAppendingString:base],BoolPref(base,def));
}
// Sentinel payload for the wheel entry that leaves the current app and goes
// back to the desktop.
NSString *const FMWheelHomePayload=@"__fm.wheel.home__";
NSString *FMCommitSummary(void) {
    NSString *hash=FM_BUILD_COMMIT;
    if(hash.length!=40) return @"未标记构建";
    return [hash substringToIndex:7];
}
UIColor *RGBA(CGFloat r,CGFloat g,CGFloat b,CGFloat a) {
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}
@implementation FMPreferenceSnapshot
- (void)setObject:(id)value forKey:(NSString *)key {
    [super setObject:value forKey:key];
    if([LCOrbitStorage lastError]) return;
    NSMutableDictionary *next=[self.values mutableCopy];
    if(value) next[key]=value;else [next removeObjectForKey:key];
    self.values=next;
}
- (id)objectForKey:(NSString *)key {
    if(![key hasPrefix:@"LCFloatingMenu."] || [key isEqualToString:@"LCFloatingMenu.previousMultitaskMode"])
        return [super objectForKey:key];
    return self.values[key];
}
@end
FMPreferenceSnapshot *FMSnapshot;
NSUInteger FMSnapshotDepth;
LCOrbitPreferences *HostDefaults(void) {
    if(FMSnapshot) return FMSnapshot;
    return [LCOrbitStorage preferences];
}
void FMBeginPreferenceSnapshotUsingValues(NSDictionary *values) {
    if(FMSnapshotDepth++) return;
    FMSnapshot=[FMPreferenceSnapshot new];
    FMSnapshot.values=values?:[[LCOrbitStorage preferences] dictionaryRepresentation];
    [LCOrbitStorage beginReadSnapshot:FMSnapshot.values];
}
void FMBeginPreferenceSnapshot(void) {
    FMBeginPreferenceSnapshotUsingValues(nil);
}
void FMEndPreferenceSnapshot(void) {
    if(FMSnapshotDepth && !--FMSnapshotDepth) {
        [LCOrbitStorage endReadSnapshot];
        FMSnapshot=nil;
    }
}
NSDictionary *GuestInfo(void) { return [LCOrbitHost guestInfo]; }
BOOL FMHostUI(void) { return [LCOrbitHost isHostUI]; }
NSString *GuestID(void) { return [LCOrbitHost guestIdentifier]; }
NSString *FMAppKey(NSDictionary *app) { return app[@"identity"] ?: app[@"path"] ?: @""; }
NSString *FMAppStatus(NSDictionary *app,BOOL current) {
    NSString *state=current?@"当前":app[@"status"];
    if(!state.length && [app[@"shared"] boolValue]) state=@"共享";
    return state;
}
NSString *FMAppCaption(NSDictionary *app) {
    NSString *title=app[@"title"] ?: @"";
    NSString *state=FMAppStatus(app,[LCOrbitGuestService isCurrentGuest:app]);
    return state.length?[NSString stringWithFormat:@"%@ · %@",title,state]:title;
}
// What a row shows. The current app already wears a green light, so its title does not
// have to say so as well; anything else (shared, unavailable) still belongs on the row.
NSString *FMAppRowTitle(NSDictionary *app) {
    if([LCOrbitGuestService isCurrentGuest:app]) return app[@"title"] ?: @"";
    return FMAppCaption(app);
}
NSString *Pref(NSString *key) {
    // v1.3.18.32: hot geometry reads ask for the same handful of keys every
    // frame; the prefixed key is built once per key and reused instead of
    // re-formatting per lookup. Callers use value semantics only.
    static NSMutableDictionary *cache;static dispatch_once_t once;
    dispatch_once(&once, ^{ cache=[NSMutableDictionary dictionary]; });
    @synchronized(cache) {
        NSString *composed=cache[key];
        if(composed) return composed;
    }
    NSString *composed=[LCOrbitStorage key:key forModule:@"LCFloatingMenu"];
    if(composed) @synchronized(cache) { cache[key]=composed; }
    return composed;
}
// A drag produces dozens of values a second, and every write is a locked read-modify-write
// of the whole configuration document. Values therefore wait in this overlay while the finger
// moves (reads see them at once, so the preview follows), and land on disk once it lifts.
NSMutableDictionary *FMStaged=nil;
NSUInteger FMStagedRev=0;
// One lookup: the staged overlay first (a drag in progress), then the store. The
// prefixed key is computed once here, not twice per read as before.
static id PrefValue(NSString *key) {
    NSString *full=Pref(key);
    return FMStaged[full] ?: [HostDefaults() objectForKey:full];
}
BOOL BoolPref(NSString *key,BOOL def) {
    id v=PrefValue(key);
    return v?[v boolValue]:def;
}
// 0 关闭，0.5 是此前版本固定的手感，1 为两倍。旧版本只存开/关布尔，缺少
// hapticStrength 时回退读 haptic：关 → 0，开 → 0.5，于是升级后的默认手感不变。
CGFloat HapticStrength(void) {
    id v=PrefValue(@"hapticStrength");
    if([v isKindOfClass:NSNumber.class]) return Clamp([v doubleValue],0,1);
    return BoolPref(@"haptic",YES)?.5:0;
}
// The row shows the raw percentage only; the midpoint is where the old fixed
// feel sat, so 50% always means "same as before" without extra words.
NSString *FMHapticPercent(CGFloat value) {
    return [NSString stringWithFormat:@"%d%%",(int)lround(Clamp(value,0,1)*100)];
}
// Every tap-confirmation goes through here so one setting decides whether it
// happens and how strong it feels. iOS 13 gained an intensity argument; older
// systems keep their fixed weight, so callers pass a value that matches the
// style they picked. The slider's midpoint leaves that value untouched.
void FMHaptic(UIImpactFeedbackStyle style,CGFloat intensity) {
    CGFloat strength=HapticStrength();
    if(strength<=0) return;
    CGFloat scaled=Clamp(intensity*strength/.5,0,1);
    UIImpactFeedbackGenerator *generator=[[UIImpactFeedbackGenerator alloc] initWithStyle:style];
    [generator prepare];
    if(@available(iOS 13.0,*)) [generator impactOccurredWithIntensity:scaled];
    else [generator impactOccurred];
}
CGFloat FloatPref(NSString *key,CGFloat def) {
    id v=PrefValue(key);
    return v?[v doubleValue]:def;
}
NSString *StringPref(NSString *key,NSString *def) {
    id v=PrefValue(key);
    return [v isKindOfClass:NSString.class]?v:def;
}
void SetPref(NSString *key,id value) {
    [HostDefaults() setObject:value forKey:Pref(key)];
    NSError *error=[LCOrbitStorage lastError];
    if(error) [NSNotificationCenter.defaultCenter postNotificationName:@"LCOrbitConfigurationWriteFailed"
        object:nil userInfo:@{@"error":error}];
}
void FMStagePreference(NSString *key,id value) {
    if(!key.length) return;
    if(!FMStaged) FMStaged=[NSMutableDictionary dictionary];
    FMStaged[Pref(key)]=value;
    FMStagedRev++;
}
BOOL FMHasStagedPreferences(void) { return FMStaged.count>0; }
void FMCommitStagedPreferences(void) {
    if(!FMStaged.count) return;
    NSDictionary *pending=[FMStaged copy];
    [FMStaged removeAllObjects];
    for(NSString *key in pending) [HostDefaults() setObject:pending[key] forKey:key];
    FMStagedRev++;
    NSError *error=[LCOrbitStorage lastError];
    if(error) [NSNotificationCenter.defaultCenter postNotificationName:@"LCOrbitConfigurationWriteFailed"
        object:nil userInfo:@{@"error":error}];
}
NSString *AppPref(void) {return [NSString stringWithFormat:@"appEnabled.%@", GuestID()];}
// Recency is independent of manual menu order and favorites. Store scoped
// identities so private/shared apps with identical filenames stay distinct.
void FMRememberOpenedApp(NSDictionary *app) {
    if(![app isKindOfClass:NSDictionary.class] || [app[@"builtin"] boolValue]) return;
    NSString *key=FMAppKey(app);
    if(!key.length || [key isEqualToString:@"ui"] || [key isEqualToString:@"builtin/SideStore"]) return;
    // 始终记录最后活跃的应用标识，供“启动自动打开上次应用”功能使用
    SetPref(@"lastActiveAppKey",key);
    // v1.3.7: 轮盘 MRU 同步——从抽屉/任务卡片等任何入口打开的应用也进
    // wheelRecentKeys（此前只有轮盘自己激活才记，别处打开的永远进不了链，
    // 「最新居中」对不上用户实际的打开顺序）。同样跳过 UI 与内置项。
    FMRememberWheelApp(app);
    if(!BoolPref(@"recentAppsFirst",NO)) return;
    id stored=[HostDefaults() objectForKey:Pref(@"recentOpenedAppKeys")];
    NSArray *previous=[stored isKindOfClass:NSArray.class]?stored:@[];
    if([previous.firstObject isEqualToString:key]) return;
    NSMutableArray<NSString *> *recent=[NSMutableArray arrayWithObject:key];
    for(id item in previous) {
        if([item isKindOfClass:NSString.class] && ![item isEqualToString:key] && recent.count<40)
            [recent addObject:item];
    }
    SetPref(@"recentOpenedAppKeys",recent);
}

// v1.3.2: 轮盘自己的 MRU 记忆——与抽屉的 recentOpenedAppKeys（受
// recentAppsFirst 开关门控、只记 launchApp/switchToApp 路径）完全独立：
// 轮盘激活走 activateWheelTask → launchPath，从来进不了那条链。
// 后台全部划掉后 runningTasks 为空，轮盘靠这份记忆按「最近打开居中、
// 依次向两边排开」恢复划掉前的顺序（MRU 顺序就是当初的打开顺序）。
// v1.3.18.24: 上限 12 → 24——双圈最多 9+14=23 个槽位都要按 MRU 排，
// 记忆得盖得住整张轮盘，留些余量即可。
void FMRememberWheelApp(NSDictionary *task) {
    if(![task isKindOfClass:NSDictionary.class] || [task[@"builtin"] boolValue]) return;
    NSString *key=FMAppKey(task);
    if(!key.length || [key isEqualToString:@"ui"] || [key isEqualToString:@"builtin/SideStore"]) return;
    id stored=[HostDefaults() objectForKey:Pref(@"wheelRecentKeys")];
    NSArray *previous=[stored isKindOfClass:NSArray.class]?stored:@[];
    if([previous.firstObject isEqualToString:key]) return;
    NSMutableArray<NSString *> *recent=[NSMutableArray arrayWithObject:key];
    for(id item in previous) {
        if([item isKindOfClass:NSString.class] && ![item isEqualToString:key] && recent.count<24)
            [recent addObject:item];
    }
    SetPref(@"wheelRecentKeys",recent);
}

// Local diagnostics: bounded rotation, no app content, certificates or secrets.
void FMLog(NSString *event, NSString *detail) {
    [LCOrbitLog appendEvent:event details:detail kind:@"runtime"];
}


// Public Guest APIs are implemented in LCOrbitGuestService for all future modules.
NSArray<NSDictionary*> *InstalledApps(void) { return [LCOrbitGuestService installedApps]; }

// One drawer opening used to walk the inventory four to five times: the toggle,
// the active-app bookkeeping and every visibleApps caller each rescanned both
// roots, parsed LCAppInfo.plist plus Info.plist per app and canonicalised every
// folder. A snapshot holds a single opening to one scan. Writes invalidate it
// explicitly, so hidden/locked state never comes back stale.
NSArray<NSDictionary*> *FMInstalledAppsSnapshot;
CFTimeInterval FMInstalledAppsSnapshotAt;
BOOL FMInstalledAppsSnapshotValid;
void FMInvalidateInstalledApps(void) {
    FMInstalledAppsSnapshotValid=NO;
    FMInstalledAppsSnapshot=nil;
}
NSArray<NSDictionary*> *InstalledAppsCached(void) {
    CFTimeInterval now=CACurrentMediaTime();
    if(FMInstalledAppsSnapshotValid && FMInstalledAppsSnapshot && now-FMInstalledAppsSnapshotAt<1.5)
        return FMInstalledAppsSnapshot;
    NSArray<NSDictionary*> *fresh=InstalledApps();
    FMInstalledAppsSnapshot=fresh?:@[];
    FMInstalledAppsSnapshotAt=now;
    FMInstalledAppsSnapshotValid=YES;
    return FMInstalledAppsSnapshot;
}

BOOL FMSetAppHidden(NSDictionary *app, BOOL hidden) {
    NSString *folder=app[@"folder"];
    if(![folder isKindOfClass:NSString.class] || !folder.length) return NO;
    NSString *file=[folder stringByAppendingPathComponent:@"LCAppInfo.plist"];
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithContentsOfFile:file] ?: [NSMutableDictionary dictionary];
    info[@"isHidden"]=@(hidden);
    if(!hidden) {
        // 取消隐藏时连带解除锁定，恢复干净正常状态
        info[@"isLocked"]=@NO;
    } else {
        info[@"isLocked"]=@YES;
    }
    NSError *error=nil;
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:info
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    BOOL ok=data && [data writeToFile:file options:NSDataWritingAtomic error:&error];
    if(ok) {
        FMInvalidateInstalledApps();
        FMLog(@"app-hide-toggle",[NSString stringWithFormat:@"app=%@ hidden=%d",FMAppKey(app),hidden]);
    }
    return ok;
}

// UIScreen describes the display's base appearance; a Guest's UIWindowScene
// can report its own forced Light/Dark appearance instead of the device choice.
// Read screen traits first so "Follow System" does not inherit Guest styling.
__weak UIWindowScene *FMStyleScene;
UIUserInterfaceStyle FMLastResolvedSystemStyle=UIUserInterfaceStyleLight;
BOOL FMValidStyle(UIUserInterfaceStyle style) {
    return style==UIUserInterfaceStyleLight || style==UIUserInterfaceStyleDark;
}
UIUserInterfaceStyle FMSystemAppearance(void) {
    UIUserInterfaceStyle style=UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    if(!FMValidStyle(style)) {
        style=FMStyleScene.traitCollection.userInterfaceStyle;
        if(!FMValidStyle(style)) {
            for(UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if(![scene isKindOfClass:UIWindowScene.class] ||
                   scene.activationState!=UISceneActivationStateForegroundActive) continue;
                style=((UIWindowScene *)scene).traitCollection.userInterfaceStyle;
                if(FMValidStyle(style)) break;
            }
        }
    }
    // Retain the last resolved style during transient Unspecified traits.
    if(FMValidStyle(style)) FMLastResolvedSystemStyle=style;
    return FMLastResolvedSystemStyle;
}
UIUserInterfaceStyle FMMenuAppearance(void) {
    NSInteger mode=[HostDefaults() integerForKey:Pref(@"appearanceMode")];
    return mode==1?UIUserInterfaceStyleLight:mode==2?UIUserInterfaceStyleDark:FMSystemAppearance();
}
UIUserInterfaceStyle FMMenuOverride(void) {
    // Even Follow System needs an explicit style: Unspecified inherits the
    // Guest's UIUserInterfaceStyle=Light / parent-window trait in some apps.
    // Override only our module view, never LCOrbit's shared UIWindow.
    return FMMenuAppearance();
}
BOOL FMMenuDark(void) { return FMMenuAppearance()==UIUserInterfaceStyleDark; }
UIColor *FMFromHex(NSString *hex, unsigned fallback) {
    unsigned rgb=fallback;
    if([hex isKindOfClass:NSString.class] && hex.length==7 && [hex hasPrefix:@"#"]) {
        unsigned value=0;
        NSScanner *scanner=[NSScanner scannerWithString:[hex substringFromIndex:1]];
        if([scanner scanHexInt:&value] && scanner.isAtEnd) rgb=value;
    }
    return RGBA(((rgb>>16)&255)/255.,((rgb>>8)&255)/255.,(rgb&255)/255.,1);
}
NSString *FMHex(UIColor *color) {
    CGFloat r=0,g=0,b=0,a=0;
    if(![color getRed:&r green:&g blue:&b alpha:&a]) return nil;
    return [NSString stringWithFormat:@"#%02X%02X%02X",
        (unsigned)round(Clamp(r,0,1)*255),(unsigned)round(Clamp(g,0,1)*255),
        (unsigned)round(Clamp(b,0,1)*255)];
}
UIColor *FMMix(UIColor *a,UIColor *b,CGFloat ratio) {
    CGFloat ar=0,ag=0,ab=0,alpha=0,br=0,bg=0,bb=0;
    [a getRed:&ar green:&ag blue:&ab alpha:&alpha];
    [b getRed:&br green:&bg blue:&bb alpha:&alpha];
    ratio=Clamp(ratio,0,1);
    return RGBA(ar+(br-ar)*ratio,ag+(bg-ag)*ratio,ab+(bb-ab)*ratio,1);
}
UIColor *FMAccentFor(BOOL dark) {
    return FMFromHex([HostDefaults() stringForKey:Pref(dark?@"accentDark":@"accentLight")],
                     dark?0x8AC9FF:0x245DAB);
}
UIColor *FMThemeColor(FMColorRole role) {
    BOOL dark=FMMenuDark();
    UIColor *accent=FMAccentFor(dark);
    UIColor *surface=FMFromHex(nil,dark?0x1A2537:0xFFFFFF);
    switch(role) {
        case FMColorAccent: return accent;
        case FMColorText: return FMFromHex(nil,dark?0xF3F7FF:0x182638);
        case FMColorSecondary: return FMFromHex(nil,dark?0xC3CEDE:0x4B5B6C);
        case FMColorBackground: return FMMix(FMFromHex(nil,dark?0x0B1220:0xF7F9FD),accent,dark?.12:.085);
        case FMColorSurface: return FMMix(surface,accent,dark?.21:.075);
        case FMColorGlass: return FMMix(FMFromHex(nil,dark?0x22334A:0xF2F8FF),accent,.38);
        case FMColorRow: return FMMix(surface,accent,dark?.36:.18);
        case FMColorTool: return FMMix(surface,accent,dark?.43:.24);
        case FMColorBorder: return FMMix(FMFromHex(nil,dark?0x6B829A:0x97A8B8),accent,.36);
    }
    return surface;
}
UIColor *FMAccent(void) { return FMThemeColor(FMColorAccent); }
UIColor *FMSwitchGreen(void) {
    return [UIColor colorWithRed:52/255.0 green:199/255.0 blue:89/255.0 alpha:1.0];
}
// Recolor existing settings controls without replacing an active UIColorWell.
NSArray<UIColor *> *FMSettingsPalette(void) {
    NSMutableArray *colors=[NSMutableArray array];
    for(NSUInteger role=FMColorAccent;role<=FMColorBorder;role++) [colors addObject:FMThemeColor(role)];
    for(NSNumber *alpha in @[@.20,@.25,@.35,@.50]) [colors addObject:[FMAccent() colorWithAlphaComponent:alpha.doubleValue]];
    return colors;
}
// ---- v1.3.18.18 主题色即时同步 ----
// 设置页大量用色是「主题色＋某档透明度」的衍生色（分隔线 .38、行底 .50、玻璃底
// .94……），还有渐变/描边/阴影层里的颜色；旧的全等匹配一个都对不上，换色只能退出
// 重建。改成按 RGB 认亲（透明度不算），命中后换新色、把原来的透明度原样保留。
static BOOL FMColorRGBA(UIColor *color,CGFloat *r,CGFloat *g,CGFloat *b,CGFloat *a) {
    if([color getRed:r green:g blue:b alpha:a]) return YES;
    CGFloat white=0;   // 灰度色兜底（getRed 对灰度色会失败）
    if([color getWhite:&white alpha:a]) { *r=*g=*b=white; return YES; }
    return NO;
}
static BOOL FMSameRGB(UIColor *a,UIColor *b) {
    CGFloat ar,ag,ab,aa,br,bg,bb,ba;
    if(!FMColorRGBA(a,&ar,&ag,&ab,&aa)||!FMColorRGBA(b,&br,&bg,&bb,&ba)) return NO;
    return fabs(ar-br)<.004 && fabs(ag-bg)<.004 && fabs(ab-bb)<.004;   // ≈1/255
}
// 命中调色板返回换好的颜色（保留原透明度）；没命中返回 nil，由调用方原样保留。
static UIColor *FMMatchedPaletteColor(UIColor *color,NSArray<UIColor *> *before,NSArray<UIColor *> *after) {
    if(!color||before.count!=after.count||!before.count) return nil;
    for(NSUInteger i=0;i<before.count;i++) {
        if(!FMSameRGB(color,before[i])) continue;
        CGFloat r,g,b,alpha,oldR,oldG,oldB,oldA;
        if(!FMColorRGBA(after[i],&r,&g,&b,&alpha)) return nil;
        if(!FMColorRGBA(color,&oldR,&oldG,&oldB,&oldA)) return nil;
        return [UIColor colorWithRed:r green:g blue:b alpha:oldA];
    }
    return nil;
}
UIColor *FMUpdatedSettingsColor(UIColor *color,NSArray *before,NSArray *after) {
    if(!color) return nil;
    UIColor *updated=FMMatchedPaletteColor(color,before,after);
    return updated?updated:color;
}
static CGColorRef FMUpdatedCG(CGColorRef cg,NSArray<UIColor *> *before,NSArray<UIColor *> *after) {
    if(!cg) return cg;
    UIColor *updated=FMMatchedPaletteColor([UIColor colorWithCGColor:cg],before,after);
    return updated?updated.CGColor:cg;
}
// 单层换色：边框/阴影/描边/渐变。视图自己的层和孤儿层共用这一个入口，但各走
// 各的遍历——同一层只处理一遍（同一颜色不能被两遍匹配换两次色，新色可能恰好
// 撞上调色板里另一个旧角色的 RGB）。
static void FMRefreshLayerColor(CALayer *layer,NSArray<UIColor *> *before,NSArray<UIColor *> *after) {
    if(layer.borderColor) layer.borderColor=FMUpdatedCG(layer.borderColor,before,after);
    if(layer.shadowColor) layer.shadowColor=FMUpdatedCG(layer.shadowColor,before,after);
    if([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape=(CAShapeLayer *)layer;
        if(shape.strokeColor) shape.strokeColor=FMUpdatedCG(shape.strokeColor,before,after);
        if(shape.fillColor) shape.fillColor=FMUpdatedCG(shape.fillColor,before,after);
    }
    if([layer isKindOfClass:CAGradientLayer.class]) {
        CAGradientLayer *gradient=(CAGradientLayer *)layer;
        NSMutableArray *colors=[NSMutableArray arrayWithCapacity:gradient.colors.count];
        for(id cg in gradient.colors)
            [colors addObject:(__bridge id)FMUpdatedCG((__bridge CGColorRef)cg,before,after)];
        gradient.colors=colors;
    }
}
// 刷「没有 UIView 背书」的图层（渐变/描边/阴影/自绘形状）。UIView 自己的 layer
// 归视图遍历处理，两边互不越界。
static void FMRefreshOrphanLayers(CALayer *layer,NSArray<UIColor *> *before,NSArray<UIColor *> *after) {
    FMRefreshLayerColor(layer,before,after);
    for(CALayer *sub in layer.sublayers) {
        if([sub.delegate isKindOfClass:UIView.class]) continue;   // 归视图遍历管
        FMRefreshOrphanLayers(sub,before,after);
    }
}
void FMRefreshSettingsColors(UIView *view,NSArray *before,NSArray *after) {
    if([view isKindOfClass:UIColorWell.class]) return;
    view.backgroundColor=FMUpdatedSettingsColor(view.backgroundColor,before,after);
    view.tintColor=FMUpdatedSettingsColor(view.tintColor,before,after);
    // v1.3.18.19: 视图自己的层也可能是渐变/形状（如 FMDockPreviewView 的
    // layerClass 就是 CAGradientLayer），不能只刷孤儿层。
    FMRefreshLayerColor(view.layer,before,after);
    if([view isKindOfClass:UILabel.class]) {
        UILabel *label=(UILabel *)view;
        label.textColor=FMUpdatedSettingsColor(label.textColor,before,after);
    }
    if([view isKindOfClass:UIButton.class]) {
        UIButton *button=(UIButton *)view;
        for(NSNumber *state in @[@(UIControlStateNormal),@(UIControlStateSelected)]) {
            UIColor *color=[button titleColorForState:state.unsignedIntegerValue];
            if(color) [button setTitleColor:FMUpdatedSettingsColor(color,before,after) forState:state.unsignedIntegerValue];
        }
    }
    if([view isKindOfClass:UISlider.class]) {view.tintColor=FMAccent();return;}
    if([view isKindOfClass:UISwitch.class]) {((UISwitch *)view).onTintColor=FMSwitchGreen();return;}
    for(UIView *child in view.subviews) FMRefreshSettingsColors(child,before,after);
    for(CALayer *sub in view.layer.sublayers) {
        if([sub.delegate isKindOfClass:UIView.class]) continue;
        FMRefreshOrphanLayers(sub,before,after);
    }
}
CGFloat FMOrbScale(void) {
    // The scale setting decides first; the legacy width fallback reads only
    // when the scale itself is unset, so its lookup is not wasted.
    id v=PrefValue(@"orbScale");
    return Clamp(v?[v doubleValue]:Clamp(FloatPref(@"orbWidth",12)/12.,.70,1.90),.70,1.90);
}
// The shape a drawer morph is built with, caught up with the staged values. Each key is
// asked for again only after one of them changes: the geometry reads several, and the store
// behind them is a file.
NSArray<NSDictionary *> *FMOrbStyleOptions(void) {
    static NSArray *options;static dispatch_once_t once;
    dispatch_once(&once, ^{ options=@[
        // The first four shape the handle, with the wloc dock's ranges and steps.
        @{@"key":@"orbHandleReach",@"title":@"凸出宽度",@"min":@(14),@"max":@(34),@"default":@(22),@"unit":@"点",@"step":@(1)},
        @{@"key":@"orbDropletCurve",@"title":@"凹角弧度",@"min":@(0.4),@"max":@(2.0),@"default":@(1.0),@"unit":@"%",@"step":@(0.05)},
        @{@"key":@"orbDropletExtend",@"title":@"上下延长度",@"min":@(0.4),@"max":@(2.5),@"default":@(1.0),@"unit":@"%",@"step":@(0.05)},
        @{@"key":@"orbDropletBase",@"title":@"底座厚度",@"min":@(0),@"max":@(16),@"default":@(0),@"unit":@"点",@"step":@(1)},
        @{@"key":@"orbHandleLength",@"title":@"长度",@"min":@(56),@"max":@(140),@"default":@(80),@"unit":@"点",@"step":@(2)},
        @{@"key":@"orbCapsuleCorner",@"title":@"圆角",@"min":@(0.55),@"max":@(1),@"default":@(0.83),@"unit":@"%",@"step":@(0.01)},
        @{@"key":@"orbSoftness",@"title":@"柔和度",@"min":@(0.4),@"max":@(1.6),@"default":@(1),@"unit":@"%",@"step":@(0.05)},
        @{@"key":@"orbGlowLength",@"title":@"背景散光长度",@"min":@(0),@"max":@(100),@"default":@(56),@"unit":@"点",@"step":@(1)},
        @{@"key":@"orbGlowBrightness",@"title":@"背景散光亮度",@"min":@(0),@"max":@(0.35),@"default":@(0.16),@"unit":@"%",@"step":@(0.01)},
        @{@"key":@"orbSnapDuration",@"title":@"吸边动画时长",@"min":@(0.2),@"max":@(0.65),@"default":@(0.34),@"unit":@"秒",@"step":@(0.01)},
        @{@"key":@"orbSnapDamping",@"title":@"吸边回弹阻尼",@"min":@(0.65),@"max":@(1),@"default":@(0.78),@"unit":@"%",@"step":@(0.01)},
        // How long the bead rests before it fades, and how faint it gets (the dock's ranges).
        @{@"key":@"fadeDelay",@"title":@"停手多久后淡化",@"min":@(2),@"max":@(15),@"default":@(5),@"unit":@"秒",@"step":@(1)},
        @{@"key":@"fadedOpacity",@"title":@"淡化后的透明度",@"min":@(0.05),@"max":@(0.6),@"default":@(0.2),@"unit":@"%",@"step":@(0.05)},
    ]; });
    return options;
}
NSArray<NSDictionary *> *FMMenuStyleOptions(void) {
    // v1.3.18.32: built once like the handle table — callers only ever read it,
    // and the per-frame geometry lookups used to rebuild the whole thing.
    static NSArray *options;static dispatch_once_t once;
    dispatch_once(&once, ^{ options=@[
        @{@"key":@"menuExtension",@"title":@"上下延展长度",@"min":@12,@"max":@44,@"default":@28,@"unit":@"点",@"step":@1},
        @{@"key":@"menuCornerRadius",@"title":@"外框圆角半径",@"min":@8,@"max":@36,@"default":@26,@"unit":@"点",@"step":@1},
        @{@"key":@"menuCurveSoftness",@"title":@"凹角弧度",@"min":@.2,@"max":@.9,@"default":@.64,@"unit":@"%",@"step":@.01},
        @{@"key":@"menuCompactIconSize",@"title":@"图标模式图标大小",@"min":@28,@"max":@50,@"default":@46,@"unit":@"点",@"step":@1},
        @{@"key":@"menuListIconSize",@"title":@"列表模式图标大小",@"min":@24,@"max":@44,@"default":@36,@"unit":@"点",@"step":@1},
        @{@"key":@"adaptiveDockIconSize",@"title":@"自适应 Dock 图标大小",@"min":@24,@"max":@50,@"default":@36,@"unit":@"点",@"step":@1},
        // On top of whatever the head needs cleared, none of it by default; below zero it
        // lifts the whole block instead, as far as the top edge.
        @{@"key":@"menuTopPadding",@"title":@"上方留白",@"min":@(-16),@"max":@40,@"default":@0,@"unit":@"点",@"step":@1}
    ]; });
    return options;
}
// O(1) lookup by key for the per-frame geometry reads; the tables above are
// static, so their key maps are built once alongside them.
static NSDictionary<NSString *,NSDictionary *> *MenuStyleLookup(void) {
    static NSDictionary *map;static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *built=[NSMutableDictionary dictionary];
        for(NSDictionary *option in FMMenuStyleOptions()) built[option[@"key"]]=option;
        map=built;
    });
    return map;
}
static NSDictionary<NSString *,NSDictionary *> *OrbStyleLookup(void) {
    static NSDictionary *map;static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *built=[NSMutableDictionary dictionary];
        for(NSDictionary *option in FMOrbStyleOptions()) built[option[@"key"]]=option;
        map=built;
    });
    return map;
}
// The same lookup for the drawer's shape while a morph is being prepared: staged values win,
// and a box is rebuilt only when one of them changes.
CGFloat FMMenuStyleValue(NSString *key) {
    NSDictionary *option=MenuStyleLookup()[key];
    if(!option) return 0;
    CGFloat fallback=[option[@"default"] doubleValue],value=FloatPref(key,fallback);
    return Clamp(isfinite(value)?value:fallback,[option[@"min"] doubleValue],[option[@"max"] doubleValue]);
}
CGFloat FMOrbStyleValue(NSString *key) {
    NSDictionary *option=OrbStyleLookup()[key];
    if(!option) return 0;
    CGFloat fallback=[option[@"default"] doubleValue];
    CGFloat value=FloatPref(key,fallback);
    return Clamp(isfinite(value)?value:fallback,[option[@"min"] doubleValue],[option[@"max"] doubleValue]);
}
// 0 is the capsule, 1 the droplet.
BOOL FMOrbHandleIsCapsule(void) {
    return !(FloatPref(@"orbHandleStyle",0)>=.5);
}
UIBezierPath *FMNotchFamilyPath(FMNotchParams p) {
    CGFloat x1=p.wall-p.rx,x2=p.left+p.rdx;
    CGFloat t0=p.top+p.ryt,b0=p.bottom-p.ryb;
    UIBezierPath *path=[UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(p.wall,p.top)];
    [path addCurveToPoint:CGPointMake(x1,t0)
            controlPoint1:CGPointMake(p.wall,p.top+p.ryt*p.a)
            controlPoint2:CGPointMake(x1+p.rx*p.b,t0)];
    [path addLineToPoint:CGPointMake(x2,t0)];
    [path addCurveToPoint:CGPointMake(p.left,t0+p.rdy)
            controlPoint1:CGPointMake(x2-p.kx,t0)
            controlPoint2:CGPointMake(p.left,t0+p.rdy-p.ky)];
    [path addLineToPoint:CGPointMake(p.left,b0-p.rdy)];
    [path addCurveToPoint:CGPointMake(x2,b0)
            controlPoint1:CGPointMake(p.left,b0-p.rdy+p.ky)
            controlPoint2:CGPointMake(x2-p.kx,b0)];
    [path addLineToPoint:CGPointMake(x1,b0)];
    [path addCurveToPoint:CGPointMake(p.wall,p.bottom)
            controlPoint1:CGPointMake(x1+p.rx*p.b,b0)
            controlPoint2:CGPointMake(p.wall,p.bottom-p.ryb*p.a)];
    [path closePath];
    return path;
}
// The drawer's head: an ordinary rounded corner against the wall, with only its foot
// flowing into the screen edge, or the sweep at both ends it used to have. Read as a
// number, because the geometry tests reach the settings through FloatPref alone.
BOOL FMDrawerRoundedTop(void) { return FloatPref(@"roundedTop",1)>=.5; }
// The open drawer, exactly as FMSideNotchPath draws it.
FMNotchParams FMDrawerNotchParams(CGFloat w,CGFloat h,BOOL compact) {
    CGFloat r=MIN(FMMenuStyleValue(@"menuExtension")*(compact?26./28:30./28),MIN(w*.48,h*.17));
    CGFloat radius=MIN(FMMenuStyleValue(@"menuCornerRadius")*(compact?1:30./26),MIN(w-r,h*.25));
    CGFloat softness=FMMenuStyleValue(@"menuCurveSoftness");
    // A root flare with a negative vertical size is a convex corner of the body instead of a
    // flare onto the wall, so the head becomes an ordinary corner by moving the wall's start
    // down by the corner's own height and taking the flare back up by the same amount.
    BOOL rounded=FMDrawerRoundedTop();
    FMNotchParams p={0,rounded?radius:0,w,h,r,rounded?-radius:r,r,softness,1,
                     radius,radius,radius,radius*(1-(1-softness)*1.25)};
    return p;
}
FMHandleMetrics FMHandleMetricsFor(CGFloat reach,CGFloat length,CGFloat softness,BOOL capsule,CGFloat cornerScale) {
    CGFloat depth=MIN(.586*reach*softness,.8*reach),tail=.675*reach*softness;
    FMHandleMetrics m={reach,length/2,depth*(.675/.586),depth,tail,depth,.413*reach,.525*reach,.575};
    if(capsule) {
        // The outer corners are rounded blunt ellipses (wider than they are tall)
        // and the wall corners turn into the same shape.
        CGFloat cx=cornerScale*reach/2,cy=MIN(cx*.525/.413,length/2);
        m.topLength=m.bottomLength=-cy;
        m.topDepth=m.bottomDepth=cx;
        m.cornerX=cx;m.cornerY=cy;
    }
    m.reach=MAX(m.reach,4);
    m.half=MAX(m.half,8);
    m.cornerX=Clamp(m.cornerX,0,m.reach*.5);
    m.cornerY=Clamp(m.cornerY,0,m.half);
    // A wall corner's depth plus the outer corner's radius must fit in the reach.
    CGFloat room=MAX(m.reach-m.cornerX,0);
    if(m.topLength<0) m.topLength=-MIN(-m.topLength,m.half);
    if(m.bottomLength<0) m.bottomLength=-MIN(-m.bottomLength,m.half);
    m.topDepth=Clamp(m.topDepth,0,room);
    m.bottomDepth=Clamp(m.bottomDepth,0,room);
    return m;
}
// The handle's own frame: reach wide, and as tall as the body plus the longer
// wall flare on each side.
CGSize FMHandleFrameSize(FMHandleMetrics m) {
    return CGSizeMake(m.reach,2*m.half+2*MAX(0,MAX(m.topLength,m.bottomLength)));
}
// The handle as family parameters. unit converts screen points into the
// coordinates of the path; left and top place the handle's frame. At rest the
// top and bottom wall corners are equally deep and of one kind (see
// FMHandleMetricsFor), so they share a depth and a handle ratio; only their
// lengths along the wall can differ.
FMNotchParams FMHandleNotchParams(FMHandleMetrics m,CGFloat unit,CGFloat left,CGFloat top) {
    CGFloat mid=FMHandleFrameSize(m).height*.5,bodyTop=mid-m.half,bodyBottom=mid+m.half;
    CGFloat flare=m.topLength>=0?.725:m.cornerK;
    FMNotchParams p={left,top+(bodyTop-m.topLength)*unit,left+m.reach*unit,top+(bodyBottom+m.bottomLength)*unit,
        m.topDepth*unit,m.topLength*unit,m.bottomLength*unit,flare,flare,
        m.cornerX*unit,m.cornerY*unit,m.cornerK*m.cornerX*unit,m.cornerK*m.cornerY*unit};
    return p;
}
// The handle the settings describe, in screen points. The bead-size setting
// scales reach and length; the rest follows from them.
FMHandleMetrics FMOrbHandleMetrics(BOOL capsule) {
    CGFloat scale=FMOrbScale();
    CGFloat reach=FMOrbStyleValue(@"orbHandleReach")*scale;
    CGFloat length=FMOrbStyleValue(@"orbHandleLength")*scale;
    CGFloat softness=FMOrbStyleValue(@"orbSoftness");
    CGFloat baseGap=!capsule ? FMOrbStyleValue(@"orbDropletBase")*scale : 0;
    CGFloat curveFactor=!capsule ? FMOrbStyleValue(@"orbDropletCurve") : 1.0;
    CGFloat extendFactor=!capsule ? FMOrbStyleValue(@"orbDropletExtend") : 1.0;
    if(curveFactor<=0.01) curveFactor=1.0;
    if(extendFactor<=0.01) extendFactor=1.0;
    if(baseGap <= 0.001 && fabs(curveFactor-1.0)<1e-6 && fabs(extendFactor-1.0)<1e-6) {
        return FMHandleMetricsFor(reach,length,softness,capsule,FMOrbStyleValue(@"orbCapsuleCorner"));
    }
    CGFloat totalReach=reach + baseGap;
    CGFloat depth=(baseGap + MIN(.586*reach*softness,.8*reach))*curveFactor;
    CGFloat tail=depth*(.675/.586)*extendFactor;
    // cornerX 与 cornerY 严格由微珠本体 reach 决定，保持外侧圆头尺寸固定
    CGFloat cornerX=.413*reach, cornerY=.525*reach;
    FMHandleMetrics m={totalReach,length/2,tail,depth,tail,depth,cornerX,cornerY,.575};
    if(capsule) {
        CGFloat cx=FMOrbStyleValue(@"orbCapsuleCorner")*reach/2, cy=MIN(cx*.525/.413,length/2);
        m.topLength=m.bottomLength=-cy;
        m.topDepth=m.bottomDepth=cx;
        m.cornerX=cx;m.cornerY=cy;
    }
    m.reach=MAX(m.reach,4);
    m.half=MAX(m.half,8);
    m.cornerX=Clamp(m.cornerX,0,m.reach*.5);
    m.cornerY=Clamp(m.cornerY,0,m.half);
    CGFloat room=MAX(m.reach-m.cornerX,0);
    if(m.topLength<0) m.topLength=-MIN(-m.topLength,m.half);
    if(m.bottomLength<0) m.bottomLength=-MIN(-m.bottomLength,m.half);
    m.topDepth=Clamp(m.topDepth,0,room);
    m.bottomDepth=Clamp(m.bottomDepth,0,room);
    return m;
}
// A mirrored, gently concave inner shoulder joins the side edge to the drawer.
// The glass and its shadow use exactly the same path.
UIBezierPath *FMSideNotchPath(CGRect bounds, BOOL dockLeft, BOOL compact, BOOL collapsed) {
    CGFloat w=CGRectGetWidth(bounds),h=CGRectGetHeight(bounds);
    UIBezierPath *path;
    if(collapsed) {
        // The docked handle, in the style the settings choose: against the wall,
        // centered along the bounds.
        FMHandleMetrics handle=FMOrbHandleMetrics(FMOrbHandleIsCapsule());
        CGSize size=FMHandleFrameSize(handle);
        path=FMNotchFamilyPath(FMHandleNotchParams(handle,1,w-size.width,(h-size.height)*.5));
    } else {
        CGFloat r=MIN(FMMenuStyleValue(@"menuExtension")*(compact?26./28:30./28),MIN(w*.48,h*.17));
        path=[UIBezierPath bezierPath];
        CGFloat radius=MIN(FMMenuStyleValue(@"menuCornerRadius")*(compact?1:30./26),MIN(w-r,h*.25));
        CGFloat softness=FMMenuStyleValue(@"menuCurveSoftness");
        // Keep extension and the inward-facing corner radius independent. top is where the
        // wall begins and t0 the body's own top edge: a rounded head drops the one and lifts
        // the other, a swept head is the mirror of the foot. Same curve either way, and the
        // same one FMDrawerNotchParams describes.
        BOOL rounded=FMDrawerRoundedTop();
        CGFloat top=rounded?radius:0,t0=rounded?0:r;
        [path moveToPoint:CGPointMake(w,top)];
        [path addCurveToPoint:CGPointMake(w-r,t0)
                controlPoint1:CGPointMake(w,top+(t0-top)*softness)
                controlPoint2:CGPointMake(w,t0)];
        CGFloat inner=radius;
        [path addLineToPoint:CGPointMake(inner,t0)];
        [path addCurveToPoint:CGPointMake(0,t0+radius)
                controlPoint1:CGPointMake(0,t0)
                controlPoint2:CGPointMake(0,t0+radius*(1-softness)*1.25)];
        [path addLineToPoint:CGPointMake(0,h-r-radius)];
        [path addCurveToPoint:CGPointMake(inner,h-r)
                controlPoint1:CGPointMake(0,h-r-radius*(1-softness)*1.25)
                controlPoint2:CGPointMake(0,h-r)];
        [path addLineToPoint:CGPointMake(w-r,h-r)];
        [path addCurveToPoint:CGPointMake(w,h)
                controlPoint1:CGPointMake(w,h-r)
                controlPoint2:CGPointMake(w,h-r*softness)];
        [path closePath];
    }
    if(dockLeft) {
        CGAffineTransform flip=CGAffineTransformMake(-1,0,0,1,w,0);
        [path applyTransform:flip];
    }
    return path;
}
void FMApplySideNotch(UIView *glass,CALayer *shadow,BOOL dockLeft,BOOL compact,BOOL collapsed) {
    UIBezierPath *outline=FMSideNotchPath(glass.bounds,dockLeft,compact,collapsed);
    CAShapeLayer *clip=[CAShapeLayer layer];
    clip.frame=glass.bounds;
    clip.path=outline.CGPath;
    // Rounded-rectangle clipping would cut off the reverse shoulders.
    glass.layer.cornerRadius=0;
    glass.layer.borderWidth=0;
    glass.layer.mask=clip;
    shadow.shadowPath=outline.CGPath;
    // Native glass shades a rectangular boundary. Trace only the custom
    // contour so the reverse shoulders retain a quiet glass-edge highlight.
    CAShapeLayer *rim=[CAShapeLayer layer];
    rim.frame=glass.bounds;
    rim.path=outline.CGPath;
    rim.fillColor=UIColor.clearColor.CGColor;
    // The docked handle is a small shape with nothing but its own outline to stand on,
    // and on a pale screen a fainter one than this disappears into the wallpaper.
    rim.strokeColor=[(collapsed && !FMMenuDark()?UIColor.blackColor:UIColor.whiteColor) colorWithAlphaComponent:
        collapsed?(FMMenuDark()?.42:.32):(FMMenuDark()?.32:.58)].CGColor;
    rim.lineWidth=collapsed?.7:.75;
    [glass.layer addSublayer:rim];
    if(!collapsed) {
        // A broad, low-opacity reflection gives the custom silhouette depth
        // without replacing the live system material with an opaque fill.
        CAGradientLayer *reflection=[CAGradientLayer layer];
        reflection.frame=glass.bounds;
        reflection.colors=@[(id)[UIColor.whiteColor colorWithAlphaComponent:.13].CGColor,
                            (id)[UIColor.whiteColor colorWithAlphaComponent:.025].CGColor,
                            (id)[UIColor.blackColor colorWithAlphaComponent:.08].CGColor,
                            (id)[UIColor.whiteColor colorWithAlphaComponent:.07].CGColor];
        reflection.locations=@[@0,@.24,@.72,@1];
        reflection.startPoint=CGPointMake(dockLeft?1:0,0);
        reflection.endPoint=CGPointMake(dockLeft?0:1,1);
        [glass.layer insertSublayer:reflection atIndex:1];
    }
}
// The raised capsule has its own rounded optical fill, without an inset
// stroke. Its broader edge backing remains visible above and below it.
void FMLayoutOrbCapsule(UIView *glass, BOOL left) {
    CGFloat h=glass.bounds.size.height;
    CGFloat scale=FMOrbScale();
    CGFloat beadReach=FMOrbStyleValue(@"orbHandleReach")*scale;
    CGFloat baseGap=!FMOrbHandleIsCapsule() ? FMOrbStyleValue(@"orbDropletBase")*scale : 0;
    FMHandleMetrics pill=FMOrbHandleMetrics(YES);
    CGFloat body=FMHandleFrameSize(pill).height;
    CGFloat beadX=left ? baseGap : 0;
    CGFloat beadY=(h-body)*.5;
    CGFloat cornerScale=FMOrbStyleValue(@"orbCapsuleCorner");
    CGFloat radius=(beadReach*0.5)*cornerScale;
    for(CALayer *layer in glass.layer.sublayers) {
        if([layer.name isEqualToString:@"fm.orb.capsule"]) {
            layer.frame=CGRectMake(beadX,beadY,beadReach,body);
            layer.cornerRadius=0;
            CAShapeLayer *mask=(CAShapeLayer *)layer.mask;
            if(!mask) {mask=[CAShapeLayer layer];layer.mask=mask;}
            mask.frame=layer.bounds;
            UIBezierPath *fill=[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,beadReach,body) cornerRadius:radius];
            mask.path=fill.CGPath;
        } else if([layer.name isEqualToString:@"fm.orb.surface"]) {
            layer.frame=glass.bounds;
        }
    }
}
void FMAddOrbCapsule(UIView *glass,BOOL left) {
    CAGradientLayer *surface=[CAGradientLayer layer];
    surface.name=@"fm.orb.surface";
    surface.colors=@[(id)[UIColor.whiteColor colorWithAlphaComponent:.08].CGColor,
                     (id)[UIColor.whiteColor colorWithAlphaComponent:.02].CGColor,
                     (id)[UIColor.whiteColor colorWithAlphaComponent:.10].CGColor];
    surface.locations=@[@0,@.48,@1];
    surface.startPoint=CGPointMake(0,0);surface.endPoint=CGPointMake(1,1);
    [glass.layer addSublayer:surface];
    CAGradientLayer *capsule=[CAGradientLayer layer];
    capsule.name=@"fm.orb.capsule";
    capsule.colors=FMMenuDark()?@[(id)[UIColor.whiteColor colorWithAlphaComponent:.24].CGColor,
                     (id)[UIColor.whiteColor colorWithAlphaComponent:.09].CGColor,
                     (id)[UIColor.whiteColor colorWithAlphaComponent:.18].CGColor]:
                   @[(id)[UIColor.blackColor colorWithAlphaComponent:.16].CGColor,
                     (id)[UIColor.blackColor colorWithAlphaComponent:.07].CGColor,
                     (id)[UIColor.blackColor colorWithAlphaComponent:.12].CGColor];
    capsule.locations=@[@0,@.52,@1];
    capsule.startPoint=CGPointMake(left?1:0,0);capsule.endPoint=CGPointMake(left?0:1,1);
    capsule.cornerCurve=kCACornerCurveCircular;
    [glass.layer addSublayer:capsule];
    FMLayoutOrbCapsule(glass,left);
}
// This backdrop extends beyond the handle but never expands its hit target.
// Faded ends and a soft horizontal falloff prevent a second visible frame.
void FMLayoutOrbBackdrop(UIView *orb,BOOL left) {
    UIView *backdrop=[orb viewWithTag:9204];
    CGFloat w=16*FMOrbScale(),h=orb.bounds.size.height;
    CGFloat reach=FMOrbStyleValue(@"orbGlowLength")*FMOrbScale();
    backdrop.frame=CGRectMake(left?0:orb.bounds.size.width-w*.85,-reach,w*.85,h+reach*2);
    for(CALayer *layer in backdrop.layer.sublayers) {
        if([layer.name isEqualToString:@"fm.edge.light"]) {
            layer.frame=backdrop.bounds;
            ((CAGradientLayer *)layer).startPoint=CGPointMake(left?1:0,.5);
            ((CAGradientLayer *)layer).endPoint=CGPointMake(left?0:1,.5);
        }
    }
    backdrop.layer.mask.frame=backdrop.bounds;
    CGFloat fade=reach/MAX(1,backdrop.bounds.size.height);
    ((CAGradientLayer *)backdrop.layer.mask).locations=@[@0,@(fade),@(1-fade),@1];
}
void FMAddOrbBackdrop(UIView *orb,BOOL left) {
    UIView *backdrop=[[UIView alloc] initWithFrame:CGRectZero];
    backdrop.tag=9204;backdrop.userInteractionEnabled=NO;
    CAGradientLayer *light=[CAGradientLayer layer];
    light.name=@"fm.edge.light";
    light.colors=@[(id)UIColor.clearColor.CGColor,
                   (id)[UIColor.whiteColor colorWithAlphaComponent:FMOrbStyleValue(@"orbGlowBrightness")].CGColor];
    light.startPoint=CGPointMake(left?1:0,.5);
    light.endPoint=CGPointMake(left?0:1,.5);
    [backdrop.layer addSublayer:light];
    CAGradientLayer *fade=[CAGradientLayer layer];
    fade.colors=@[(id)UIColor.clearColor.CGColor,(id)UIColor.blackColor.CGColor,
                  (id)UIColor.blackColor.CGColor,(id)UIColor.clearColor.CGColor];
    fade.locations=@[@0,@.25,@.75,@1];backdrop.layer.mask=fade;
    [orb insertSubview:backdrop atIndex:0];
    FMLayoutOrbBackdrop(orb,left);
}
// One outline for the bead's clip, rim and shadow, set without animation. The
// caller owns the Bezier wrapper for the whole call, so the borrowed CGPath
// cannot be freed before every layer has retained it.
void FMApplyOrbOutline(UIButton *button,UIBezierPath *outline) {
    UIView *glass=[button viewWithTag:9202];
    CAShapeLayer *mask=(CAShapeLayer *)glass.layer.mask;
    if(![mask isKindOfClass:CAShapeLayer.class]) return;
    mask.frame=glass.bounds;
    mask.path=outline.CGPath;
    for(CALayer *layer in glass.layer.sublayers)
        if([layer.name isEqualToString:@"fm.orb.rim"] && [layer isKindOfClass:CAShapeLayer.class]) {
            layer.frame=glass.bounds;
            ((CAShapeLayer *)layer).path=outline.CGPath;
            break;
        }
    button.layer.shadowPath=outline.CGPath;
}
// The pulled contour uses the 1.0.13 Bezier head, neck and wall-root controls.
// Only the first 14 scaled points blend from the current resting handle. Two
// zero-length lines keep its path topology compatible with the resting outline.
UIBezierPath *FMDropletPath(CGRect bounds,BOOL dockLeft,CGFloat pullDist,CGFloat maxPull) {
    CGFloat w=CGRectGetWidth(bounds),h=CGRectGetHeight(bounds);
    CGFloat pull=Clamp(pullDist,0,MAX(maxPull,0));
    if(pull<=.01) return FMSideNotchPath(bounds,dockLeft,YES,YES);
    FMHandleMetrics handle=FMOrbHandleMetrics(FMOrbHandleIsCapsule());
    CGSize size=FMHandleFrameSize(handle);
    FMNotchParams rest=FMHandleNotchParams(handle,1,w-size.width,(h-size.height)*.5);
    CGFloat x1=rest.wall-rest.rx,x2=rest.left+rest.rdx;
    CGFloat top=rest.top+rest.ryt,bottom=rest.bottom-rest.ryb;
    CGFloat t=Clamp(pull/MAX(maxPull,1),0,1),cy=h*.5,baseW=MAX(1,w-pull*.4);
    CGFloat r=MIN(h*.20,(baseW*.5+pull*.025)*Clamp(FloatPref(@"orbDropletSize",1),.65,1.25));
    CGFloat cx=r,k=r*.55228475;
    CGFloat rootTop=h*.5*t;
    CGFloat tipControlX=w-(w-cx)*.4*t;
    CGFloat neck=h*(.22-.07*t);
    CGFloat blend=FMSmooth(pull/MAX(14*FMOrbScale(),1));
    CGPoint (^mix)(CGPoint,CGPoint)=^CGPoint(CGPoint tab,CGPoint drop) {
        return CGPointMake(FMLerp(tab.x,drop.x,blend),FMLerp(tab.y,drop.y,blend));
    };
    UIBezierPath *path=[UIBezierPath bezierPath];
    [path moveToPoint:mix(CGPointMake(rest.wall,rest.top),CGPointMake(w,rootTop))];
    [path addCurveToPoint:mix(CGPointMake(x1,top),CGPointMake(cx,cy-r))
        controlPoint1:mix(CGPointMake(rest.wall,rest.top+rest.ryt*rest.a),CGPointMake(tipControlX,cy-neck*(1-t)))
        controlPoint2:mix(CGPointMake(x1+rest.rx*rest.b,top),CGPointMake(cx+r*.9,cy-r))];
    [path addLineToPoint:mix(CGPointMake(x2,top),CGPointMake(cx,cy-r))];
    [path addCurveToPoint:mix(CGPointMake(rest.left,top+rest.rdy),CGPointMake(0,cy))
        controlPoint1:mix(CGPointMake(x2-rest.kx,top),CGPointMake(cx-k,cy-r))
        controlPoint2:mix(CGPointMake(rest.left,top+rest.rdy-rest.ky),CGPointMake(0,cy-k))];
    [path addLineToPoint:mix(CGPointMake(rest.left,bottom-rest.rdy),CGPointMake(0,cy))];
    [path addCurveToPoint:mix(CGPointMake(x2,bottom),CGPointMake(cx,cy+r))
        controlPoint1:mix(CGPointMake(rest.left,bottom-rest.rdy+rest.ky),CGPointMake(0,cy+k))
        controlPoint2:mix(CGPointMake(x2-rest.kx,bottom),CGPointMake(cx-k,cy+r))];
    [path addLineToPoint:mix(CGPointMake(x1,bottom),CGPointMake(cx,cy+r))];
    [path addCurveToPoint:mix(CGPointMake(rest.wall,rest.bottom),CGPointMake(w,h-rootTop))
        controlPoint1:mix(CGPointMake(x1+rest.rx*rest.b,bottom),CGPointMake(cx+r*.9,cy+r))
        controlPoint2:mix(CGPointMake(rest.wall,rest.bottom-rest.ryb*rest.a),CGPointMake(tipControlX,cy+neck*(1-t)))];
    [path closePath];
    if(dockLeft) [path applyTransform:CGAffineTransformMake(-1,0,0,1,w,0)];
    return path;
}
// FMDrawerMotion:begin
// The drawer grows out of the docked handle as one continuous outline, a move
// between two members of the notch family (see FMNotchParams).
FMNotchParams FMNotchLerp(FMNotchParams a,FMNotchParams b,CGFloat t) {
    FMNotchParams p={FMLerp(a.left,b.left,t),FMLerp(a.top,b.top,t),FMLerp(a.wall,b.wall,t),FMLerp(a.bottom,b.bottom,t),
        FMLerp(a.rx,b.rx,t),FMLerp(a.ryt,b.ryt,t),FMLerp(a.ryb,b.ryb,t),FMLerp(a.a,b.a,t),FMLerp(a.b,b.b,t),
        FMLerp(a.rdx,b.rdx,t),FMLerp(a.rdy,b.rdy,t),FMLerp(a.kx,b.kx,t),FMLerp(a.ky,b.ky,t)};
    return p;
}
// Width follows the finger one to one. Height starts later (t^1.3) so the first
// thing that appears is a round head. A capsule turns into the droplet within the
// first fifth of the way, as in the wloc dock, which is where the softness
// setting shows; from there both styles move alike. capsule and droplet are the
// two handles around one centre (pass the droplet twice for the droplet style).
FMNotchParams FMNotchMorphParams(FMNotchParams capsule,FMNotchParams droplet,FMNotchParams drawer,CGFloat t) {
    t=Clamp(t,0,1);
    FMNotchParams bead=FMNotchLerp(droplet,capsule,1-FMSmooth(t/.2));
    CGFloat tw=t,th=pow(t,1.3);
    FMNotchParams p;
    p.left=FMLerp(bead.left,drawer.left,tw);
    p.top=FMLerp(bead.top,drawer.top,th);
    p.bottom=FMLerp(bead.bottom,drawer.bottom,th);
    p.wall=drawer.wall;
    p.rx=FMLerp(bead.rx,drawer.rx,tw);
    p.ryt=FMLerp(bead.ryt,drawer.ryt,th);
    p.ryb=FMLerp(bead.ryb,drawer.ryb,th);
    p.a=FMLerp(bead.a,drawer.a,t);
    p.b=FMLerp(bead.b,drawer.b,t);
    // A corner can neither pass the start of the root flare nor leave the
    // straight side shorter than zero. Its radii grow from the handle's to the
    // drawer's over the first 40% of the way.
    CGFloat reach=(p.wall-p.rx)-p.left;
    CGFloat room=((p.bottom-p.ryb)-(p.top+p.ryt))*.5;
    CGFloat grow=FMSmooth(t/.4);
    p.rdx=MAX(0,MIN(FMLerp(bead.rdx,drawer.rdx,grow),reach));
    p.rdy=MAX(0,MIN(FMLerp(bead.rdy,drawer.rdy,grow),room));
    CGFloat blend=FMSmooth(t/.5);
    p.kx=p.rdx*FMLerp(bead.kx/MAX(bead.rdx,1e-6),drawer.kx/MAX(drawer.rdx,1e-6),blend);
    p.ky=p.rdy*FMLerp(bead.ky/MAX(bead.rdy,1e-6),drawer.ky/MAX(drawer.rdy,1e-6),blend);
    return p;
}
// The silhouette at progress t, in the drawer's own coordinates. drawer comes
// from FMDrawerNotchParams for these same bounds (callers keep it for the whole
// transition so a frame never reads preferences). Progress 1 is the regular
// drawer outline so the last frame matches a normal build exactly.
UIBezierPath *FMDrawerMorphPath(CGRect bounds,FMNotchParams capsule,FMNotchParams droplet,FMNotchParams drawer,BOOL dockLeft,BOOL compact,CGFloat t) {
    if(t>=1) return FMSideNotchPath(bounds,dockLeft,compact,NO);
    UIBezierPath *path=FMNotchFamilyPath(FMNotchMorphParams(capsule,droplet,drawer,t));
    if(dockLeft) [path applyTransform:CGAffineTransformMake(-1,0,0,1,CGRectGetWidth(bounds),0)];
    return path;
}
// Both handle styles laid out around one centre in the drawer's own coordinates, as a
// capsule turns into the droplet on its way out. unit converts screen points into
// those coordinates, pw and ph are the drawer's size, centre is where the bead sits
// along it. The centre is held where the taller of the two frames (the droplet's)
// still fits inside the drawer; shift is how far it had to move. NO when a handle
// cannot fit in the drawer at all. For the droplet style bead and dropletBead are
// the same.
BOOL FMPlaceHandles(FMHandleMetrics capsule,FMHandleMetrics droplet,BOOL capsuleStyle,CGFloat unit,CGFloat pw,CGFloat ph,
                           CGFloat centre,FMNotchParams *bead,FMNotchParams *dropletBead,CGFloat *shift) {
    CGFloat capsuleHeight=FMHandleFrameSize(capsule).height*unit,dropletHeight=FMHandleFrameSize(droplet).height*unit;
    CGFloat tallest=MAX(capsuleHeight,dropletHeight);
    if(droplet.reach*unit>=pw || tallest>ph) return NO;
    CGFloat held=Clamp(centre,tallest*.5,ph-tallest*.5);
    *dropletBead=FMHandleNotchParams(droplet,unit,pw-droplet.reach*unit,held-dropletHeight*.5);
    *bead=capsuleStyle?FMHandleNotchParams(capsule,unit,pw-capsule.reach*unit,held-capsuleHeight*.5):*dropletBead;
    *shift=centre-held;
    return YES;
}
// Pull needed to commit opening: about a third of the travel, kept within a
// range a thumb can judge. scale follows the bead size setting.
CGFloat FMDrawerCommitDistance(CGFloat travel,CGFloat scale) {
    return Clamp(travel*.35,28*scale,72*scale);
}
int FMBeadPanIntent(CGFloat inward,CGFloat vertical) {
    if(vertical>=8 && vertical>inward*1.2) return FMBeadPanMove;
    if(inward>=6 && inward>vertical) return FMBeadPanPull;
    return FMBeadPanUnclear;
}
// How far the bead must be pulled to count as opening when no drawer follows the
// finger (Reduce Motion). scale follows the bead size setting.
CGFloat FMQuietPullDistance(CGFloat scale) {
    return 40*scale;
}
// Release after pulling the bead: far enough, flicked inward without drifting
// sideways, or barely moved at all (a tap that slipped into a pan).
BOOL FMDrawerShouldOpenAfterPull(CGFloat pull,CGFloat commit,CGFloat inwardVelocity,CGFloat vertical,CGFloat total) {
    return pull>=commit || (inwardVelocity>180 && vertical<60) || total<6;
}
// Release after dragging the open drawer toward its edge. A fast flick
// decides alone; otherwise the progress it would reach in 0.12 s must fall
// below 0.62. progress is 1 when fully open, travel in screen points.
BOOL FMDrawerShouldCloseAfterDrag(CGFloat progress,CGFloat outwardVelocity,CGFloat travel) {
    if(outwardVelocity>450) return YES;
    if(outwardVelocity<-450) return NO;
    return progress-outwardVelocity*.12/MAX(travel,1)<.62;
}
// Spring advanced by exactly dt seconds. It is the closed form, so the result
// does not depend on the frame rate. omega is the natural frequency in rad/s
// (2*pi/response); zeta is the damping ratio: 1 never overshoots, below 1 it
// overshoots by exp(-pi*zeta/sqrt(1-zeta^2)) (about 5.4% at .68) and rings down.
void FMSpringStep(CGFloat *x,CGFloat *v,CGFloat target,CGFloat omega,CGFloat zeta,CGFloat dt) {
    CGFloat u=*x-target;
    if(zeta>=.999) {
        CGFloat c=*v+omega*u,decay=exp(-omega*dt);
        *x=target+(u+c*dt)*decay;
        *v=(*v-omega*c*dt)*decay;
        return;
    }
    CGFloat damping=zeta*omega,ringing=omega*sqrt(1-zeta*zeta);
    CGFloat decay=exp(-damping*dt),cosine=cos(ringing*dt),sine=sin(ringing*dt);
    CGFloat b=(*v+damping*u)/ringing;
    *x=target+decay*(u*cosine+b*sine);
    *v=decay*((*v)*cosine-(u*omega*omega+damping*(*v))/ringing*sine);
}
// Elastic resistance past a limit: it starts at slope one, so the finger and the
// drawer move together at first, and it never exceeds limit.
CGFloat FMRubberBand(CGFloat over,CGFloat limit) {
    over=MAX(0,over);
    limit=MAX(limit,1e-6);
    return limit*(1-1/(1+over/limit));
}
// Progress as a finger drags it: beyond fully open the drawer stretches against
// rising resistance, up to about 6%, and springs back when released.
CGFloat FMRubberProgress(CGFloat progress) {
    return progress<=1?progress:1+FMRubberBand(progress-1,.06);
}
// Pop-in of the drawer contents, after the wloc dock: the index-th of count
// elements (0 is the lowest one) starts this many seconds after the shell is
// wide enough. Neighbours are .05 s apart, squeezed so a long list still
// finishes its stagger within a third of a second.
CGFloat FMPopDelay(NSUInteger index,NSUInteger count) {
    CGFloat step=MIN(.05,.3/MAX(1.,(CGFloat)count-1));
    return .02+(CGFloat)index*step;
}
// The pop-in setting: 0 one element after another (the dock's), 1 all together, 2 off.
int FMPopMode(void) {
    CGFloat value=FloatPref(@"popAnimation",0);
    return !(value>=.5)?0:(value<1.5?1:2);
}
// Seconds before the index-th of count elements starts popping in under that
// setting, or a negative number when nothing should animate.
CGFloat FMPopStart(int mode,NSUInteger index,NSUInteger count) {
    if(mode==2) return -1;
    return mode==1?FMPopDelay(0,1):FMPopDelay(index,count);
}
// A SwiftUI-style spring (response in seconds, damping fraction) as the
// mass-one stiffness and damping coefficient CASpringAnimation takes.
CGFloat FMSpringStiffness(CGFloat response) {
    CGFloat omega=2*M_PI/MAX(response,1e-3);
    return omega*omega;
}
CGFloat FMSpringDamping(CGFloat response,CGFloat fraction) {
    return 2*fraction*sqrt(FMSpringStiffness(response));
}
// Long-press scrub, after the wloc dock. The row under the finger, given every
// row's top and bottom in order; between rows the current one stays.
NSInteger FMScrubIndexAtY(CGFloat y,const CGFloat *tops,const CGFloat *bottoms,NSUInteger count,NSInteger current) {
    NSUInteger low=0,high=count;
    while(low<high) {
        NSUInteger mid=low+(high-low)/2;
        if(bottoms[mid]<=y) low=mid+1;
        else high=mid;
    }
    if(low<count && y>=tops[low]) return (NSInteger)low;
    return current;
}
// The lens follows the finger but stays between the first and last row centers.
CGFloat FMScrubLensCenter(CGFloat y,CGFloat first,CGFloat last) {
    return Clamp(y,first,MAX(first,last));
}
// Dragging this far past either side of the drawer turns letting go into a cancel.
BOOL FMScrubIsOutside(CGFloat x,CGFloat width) {
    return x<-44 || x>width+44;
}
// Sliding toward the top or bottom edge of a long list scrolls it that way, so every app
// can be reached without letting go: nothing until the finger is within 44 pt of the edge,
// then faster the nearer it gets, 560 pt/s at the edge itself and up to one and a half
// times that beyond it. Negative scrolls toward the top. It only counts when the finger
// has gone 12 pt toward that edge from where it first pressed (startY), so resting on a
// row that happens to sit near an edge never scrolls the list.
CGFloat FMScrubScrollSpeed(CGFloat y,CGFloat top,CGFloat bottom,CGFloat startY) {
    const CGFloat zone=44,fastest=560,push=12;
    CGFloat above=startY-y>=push?Clamp((zone-(y-top))/zone,0,1.5):0;
    CGFloat below=y-startY>=push?Clamp((zone-(bottom-y))/zone,0,1.5):0;
    return fastest*(below-above);
}
// FMDrawerMotion:end
// The drawer and settings preview apply the same outline in a disabled-actions transaction.
void FMSetDrawerOutline(UIView *glass,CALayer *shadow,UIBezierPath *outline) {
    CAShapeLayer *clip=(CAShapeLayer *)glass.layer.mask;
    if([clip isKindOfClass:CAShapeLayer.class]) clip.path=outline.CGPath;
    for(CALayer *layer in glass.layer.sublayers)
        if([layer isKindOfClass:CAShapeLayer.class] && [layer.name isEqualToString:@"fm.panel.rim"])
            ((CAShapeLayer *)layer).path=outline.CGPath;
    shadow.shadowPath=outline.CGPath;
}
@implementation FMAppRowsStack
- (void)layoutSubviews {
    [super layoutSubviews];
    _layoutGeneration++;
}
@end

BOOL FMClearGlassEnabled(void) {
    if(@available(iOS 26.0,*)) return BoolPref(@"clearGlass",NO);
    return NO;
}
CGFloat FMGlassTintStrength(void) {
    return Clamp(.16+FloatPref(@"glassTint",0),0,.40);
}
// Clear keeps the full system glass visible. The accent supplies the selected
// theme's identity without placing an opaque sheet below the material.
CGFloat FMClearGlassTintStrength(void) {
    return Clamp(.18+FloatPref(@"glassTint",0)*.65,.18,.29);
}
CGFloat FMReadableRowAlpha(void) {
    if(UIAccessibilityIsReduceTransparencyEnabled()) return .94;
    if(UIAccessibilityDarkerSystemColorsEnabled()) return FMClearGlassEnabled()?.72:.90;
    return FMClearGlassEnabled()?(FMMenuDark()?.55:.52):.84;
}
// The line down the middle of the handle, at rest. Its colour is the view's own fill, so
// the red it turns while an update waits works the same on both styles.
// The glow line colour: defaults to clean bright blue (#3899FF), or user custom color from orbGlowColor.
UIColor *FMOrbLineColor(void) {
    NSString *hex=StringPref(@"orbGlowColor",@"#3899FF");
    return FMFromHex(hex, 0x3899FF);
}
// Applies the one colour the line is allowed to have. With the glow setting on, the bar is
// solid and a soft halo bleeds out of it; with it off, the bar keeps its colour and the halo
// goes away entirely. Nothing here depends on light or dark mode: the line is blue at rest and
// red while an update waits, in both.
void FMApplyOrbLineTint(UIView *line,UIColor *color) {
    BOOL glow=BoolPref(@"glowLine",YES);
    line.backgroundColor=color;
    line.layer.shadowColor=color.CGColor;
    line.layer.shadowOffset=CGSizeZero;
    line.layer.shadowOpacity=glow?.55:0;
    line.layer.shadowRadius=glow?MAX(4,CGRectGetWidth(line.bounds)*.9):0;
    for(CALayer *layer in line.layer.sublayers) {
        if([layer.name isEqualToString:@"fm.orb.line.spread"]) {
            layer.backgroundColor=color.CGColor;
            layer.shadowColor=color.CGColor;
            layer.shadowOffset=CGSizeZero;
            layer.shadowOpacity=glow?.55:0;
            layer.shadowRadius=glow?MAX(8,CGRectGetWidth(line.bounds)*2.6):0;
        } else if([layer.name isEqualToString:@"fm.orb.line.lit"] && [layer isKindOfClass:CAGradientLayer.class]) {
            CAGradientLayer *lit=(CAGradientLayer *)layer;
            lit.colors=@[(id)[UIColor.whiteColor colorWithAlphaComponent:.85].CGColor,
                         (id)[color colorWithAlphaComponent:.55].CGColor,
                         (id)[color colorWithAlphaComponent:.90].CGColor];
        }
    }
}
void FMApplyOrbLineRest(UIView *line) {
    FMApplyOrbLineTint(line,FMOrbLineColor());
}
void FMApplyOrbLineAnimation(UIView *line, BOOL redBreathing, BOOL blueBreathing) {
    if(!line) return;
    [line.layer removeAnimationForKey:@"fm.update.red-breath"];
    if(redBreathing) {
        FMApplyOrbLineTint(line,[UIColor colorWithRed:1 green:.17 blue:.23 alpha:1]);
    } else if(blueBreathing) {
        FMApplyOrbLineTint(line,FMOrbLineColor());
    } else {
        FMApplyOrbLineRest(line);
    }
    line.alpha = 1;
    if((redBreathing || blueBreathing) && !UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *pulse=[CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue=@.38;
        pulse.toValue=@1;
        pulse.duration=1.15;
        pulse.autoreverses=YES;
        pulse.repeatCount=HUGE_VALF;
        pulse.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [line.layer addAnimation:pulse forKey:@"fm.update.red-breath"];
    }
}
// v1.3.2: FMSeparatorColor 已删（全库零调用，被 FMMakeGlowSeparator 取代）。
// Separator with centered highlight and tapering soft ends in both light and dark modes.
UIView *FMMakeGlowSeparator(CGRect frame) {
    UIView *sep=[[UIView alloc] initWithFrame:frame];
    sep.userInteractionEnabled=NO;
    sep.backgroundColor=UIColor.clearColor;
    CAGradientLayer *grad=[CAGradientLayer layer];
    grad.frame=sep.bounds;
    grad.startPoint=CGPointMake(0,0.5);
    grad.endPoint=CGPointMake(1,0.5);
    BOOL dark=FMMenuDark();
    UIColor *centerGlow=dark ? [UIColor colorWithWhite:1.0 alpha:0.95] : [UIColor colorWithWhite:1.0 alpha:0.92];
    UIColor *midTone=[FMThemeColor(FMColorBorder) colorWithAlphaComponent:dark?0.42:0.32];
    UIColor *edge=[UIColor colorWithWhite:dark?1.0:0.0 alpha:0.0];
    grad.colors=@[(id)edge.CGColor, (id)midTone.CGColor, (id)centerGlow.CGColor, (id)midTone.CGColor, (id)edge.CGColor];
    grad.locations=@[@0.0, @0.22, @0.5, @0.78, @1.0];
    [sep.layer addSublayer:grad];
    return sep;
}
// The author's line is a thin hairline. The other is the one from the reference render: a
// bar about a fifth of the handle wide and a third of its body tall, lit from the top and
// carrying a halo. bounds is the handle's frame, flares and all; the bar is measured
// against the straight body so a droplet's neck does not stretch it.
UIView *FMOrbLine(CGRect bounds, BOOL docksLeft) {
    BOOL glow=BoolPref(@"glowLine",YES);
    CGFloat scale=FMOrbScale(),height=CGRectGetHeight(bounds);
    FMHandleMetrics handle=FMOrbHandleMetrics(FMOrbHandleIsCapsule());
    CGFloat body=2*handle.half;
    CGFloat beadReach=FMOrbStyleValue(@"orbHandleReach")*scale;
    CGFloat baseGap=!FMOrbHandleIsCapsule() ? FMOrbStyleValue(@"orbDropletBase")*scale : 0;
    CGFloat w=glow?MAX(3.8*scale,beadReach*.23):3*scale;
    CGFloat h=glow?MIN(body*.33,height*.44):MIN(18*scale,height*.30);
    UIView *line=[[UIView alloc] initWithFrame:CGRectMake(0,0,w,h)];
    CGFloat centerX=docksLeft ? (baseGap + beadReach*.5) : (beadReach*.5);
    line.center=CGPointMake(centerX,height*.5);
    line.layer.cornerRadius=w*.5;
    line.layer.cornerCurve=kCACornerCurveCircular;
    line.layer.borderWidth=glow?.5:.4;
    line.layer.borderColor=[UIColor.whiteColor colorWithAlphaComponent:glow?.55:.4].CGColor;
    line.userInteractionEnabled=NO;
    line.accessibilityIdentifier=@"fm.orb.update-indicator";
    if(glow) {
        // Soft halo: a wide, heavily blurred copy of the bar sitting behind it, plus a
        // smaller one hugging the edge. Both are ordinary CALayer shadows on sublayers, so
        // the glow survives the parent mask that clips the handle's own shadow.
        CALayer *spread=[CALayer layer];
        spread.name=@"fm.orb.line.spread";
        spread.frame=line.bounds;
        spread.cornerRadius=w*.5;
        spread.cornerCurve=kCACornerCurveCircular;
        spread.backgroundColor=UIColor.clearColor.CGColor;
        [line.layer insertSublayer:spread atIndex:0];
        // Top-lit gradient inside the bar for depth.
        CAGradientLayer *lit=[CAGradientLayer layer];
        lit.name=@"fm.orb.line.lit";
        lit.frame=line.bounds;
        lit.cornerRadius=w*.5;
        lit.cornerCurve=kCACornerCurveCircular;
        lit.masksToBounds=YES;
        UIColor *accent=FMOrbLineColor();
        lit.colors=@[(id)[UIColor.whiteColor colorWithAlphaComponent:.85].CGColor,
                     (id)[accent colorWithAlphaComponent:.55].CGColor,
                     (id)[accent colorWithAlphaComponent:.90].CGColor];
        lit.locations=@[@0,@.45,@1];
        [line.layer addSublayer:lit];
    }
    FMApplyOrbLineRest(line);
    return line;
}
void FMSwizzle(Class cls, SEL orig, SEL swiz) {
    Method origMethod = class_getInstanceMethod(cls, orig);
    Method swizMethod = class_getInstanceMethod(cls, swiz);
    if(!origMethod || !swizMethod) return;
    if(class_addMethod(cls, orig, method_getImplementation(swizMethod), method_getTypeEncoding(swizMethod))) {
        class_replaceMethod(cls, swiz, method_getImplementation(origMethod), method_getTypeEncoding(origMethod));
    } else {
        method_exchangeImplementations(origMethod, swizMethod);
    }
}

BOOL FMShouldEnforceScreenAwake(void) {
    if(!BoolPref(@"keepScreenAwake", NO)) return NO;
    if(UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    if(@available(iOS 13.0, *)) {
        for(UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if([s isKindOfClass:UIWindowScene.class] &&
               s.activationState == UISceneActivationStateForegroundActive) {
                return YES;
            }
        }
        return NO;
    }
    return YES;
}

void FMInstallOrientationHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
        
        FMSwizzle(UIViewController.class, @selector(supportedInterfaceOrientations), @selector(fm_supportedInterfaceOrientations));
        SEL dunder = NSSelectorFromString(@"__supportedInterfaceOrientations");
        if(class_getInstanceMethod(UIViewController.class, dunder)) {
            FMSwizzle(UIViewController.class, dunder, @selector(fm___supportedInterfaceOrientations));
        }
        SEL single = NSSelectorFromString(@"_supportedInterfaceOrientations");
        if(class_getInstanceMethod(UIViewController.class, single)) {
            FMSwizzle(UIViewController.class, single, @selector(fm__supportedInterfaceOrientations));
        }
        FMSwizzle(UIViewController.class, @selector(preferredInterfaceOrientationForPresentation), @selector(fm_preferredInterfaceOrientationForPresentation));
        FMSwizzle(UIViewController.class, @selector(shouldAutorotate), @selector(fm_shouldAutorotate));
        SEL shouldTo = NSSelectorFromString(@"shouldAutorotateToInterfaceOrientation:");
        if(class_getInstanceMethod(UIViewController.class, shouldTo)) {
            FMSwizzle(UIViewController.class, shouldTo, @selector(fm_shouldAutorotateToInterfaceOrientation:));
        }
        FMSwizzle(UIViewController.class, @selector(viewWillTransitionToSize:withTransitionCoordinator:), @selector(fm_viewWillTransitionToSize:withTransitionCoordinator:));
        
        FMSwizzle(UIWindow.class, @selector(layoutSubviews), @selector(fm_layoutSubviews));
        
        FMSwizzle(UIApplication.class, @selector(setDelegate:), @selector(fm_setDelegate:));
        FMSwizzle(UIApplication.class, @selector(supportedInterfaceOrientationsForWindow:), @selector(fm_supportedInterfaceOrientationsForWindow:));
        FMSwizzle(UIApplication.class, @selector(setIdleTimerDisabled:), @selector(fm_setIdleTimerDisabled:));
        if(UIApplication.sharedApplication.delegate) {
            FMHookAppDelegate(UIApplication.sharedApplication.delegate);
        }
        
        [NSNotificationCenter.defaultCenter addObserverForName:UIDeviceOrientationDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            FMEnsureWindowOrientationLayout();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                FMEnsureWindowOrientationLayout();
            });
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification * _Nonnull note) {
            FMEnsureWindowOrientationLayout();
        }];
    });
}

void FMApplyNavigationTheme(UINavigationController *nav) {
    if(!nav) return;
    UINavigationBarAppearance *appearance=[UINavigationBarAppearance new];
    [appearance configureWithOpaqueBackground];
    UIColor *navBg=[FMThemeColor(FMColorSurface) colorWithAlphaComponent:.96];
    appearance.backgroundColor=navBg;
    appearance.titleTextAttributes=@{
        NSForegroundColorAttributeName:FMThemeColor(FMColorText),
        NSFontAttributeName:[UIFont systemFontOfSize:17 weight:UIFontWeightBold]
    };
    appearance.largeTitleTextAttributes=@{
        NSForegroundColorAttributeName:FMThemeColor(FMColorText),
        NSFontAttributeName:[UIFont systemFontOfSize:34 weight:UIFontWeightBold]
    };
    nav.navigationBar.standardAppearance=appearance;
    nav.navigationBar.scrollEdgeAppearance=appearance;
    nav.navigationBar.compactAppearance=appearance;
    nav.navigationBar.tintColor=FMAccent();
}
UIView *FMGlassContent(UIView *surface) {
    for(UIView *child in surface.subviews)
        if([child isKindOfClass:UIVisualEffectView.class])
            return ((UIVisualEffectView *)child).contentView;
    return surface;
}
// LiveContainer exports the full-size icon (often 1024x1024) into LCAppIconLight.png.
// A drawer row is at most ~50pt, so decoding the original costs megabytes of backing
// store per app and blows up the moment a device has more apps than the cache holds.
size_t FMImageCost(UIImage *image) {
    if(![image isKindOfClass:UIImage.class]) return 0;
    CGImageRef cg=image.CGImage;
    if(!cg) return (size_t)MAX(1,image.size.width*image.size.height*4);
    return (size_t)CGImageGetBytesPerRow(cg)*(size_t)CGImageGetHeight(cg);
}
UIImage *FMResampleIcon(UIImage *image, CGFloat pixels) {
    if(!image || pixels<=0) return image;
    CGImageRef cg=image.CGImage;
    if(!cg) return image;
    CGFloat widest=MAX((CGFloat)CGImageGetWidth(cg),(CGFloat)CGImageGetHeight(cg));
    if(widest<=pixels*1.05) return image;
    CGFloat ratio=pixels/widest;
    CGSize target=CGSizeMake(MAX(1,floor(CGImageGetWidth(cg)*ratio)),
                             MAX(1,floor(CGImageGetHeight(cg)*ratio)));
    UIGraphicsImageRendererFormat *format=UIGraphicsImageRendererFormat.defaultFormat;
    format.scale=1; format.opaque=NO;
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:target format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx){
        [image drawInRect:CGRectMake(0,0,target.width,target.height)];
    }];
}
// pixels is the on-screen edge already multiplied by the screen scale.
UIImage *FMGuestIconSized(NSDictionary *app, CGFloat pixels) {
    NSString *folder=app[@"folder"];
    if(![folder isKindOfClass:NSString.class] || !folder.length) return nil;
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        cache=[NSCache new];
        cache.countLimit=400;
        cache.totalCostLimit=32*1024*1024;
    });
    // Bucket to 4px steps so the handful of real row sizes share one entry.
    NSInteger edge=(NSInteger)MIN(1024.0,MAX(24.0,round(pixels/4.0)*4.0));
    NSString *cacheKey=[NSString stringWithFormat:@"%@#%ld",folder,(long)edge];
    id saved=[cache objectForKey:cacheKey];
    if(saved) return saved==NSNull.null?nil:saved;
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"Info.plist"]];
    if(![info isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *icons=info[@"CFBundleIcons"];
    if(![icons isKindOfClass:NSDictionary.class]) icons=info[@"CFBundleIcons~ipad"];
    NSDictionary *primary=[icons isKindOfClass:NSDictionary.class]?icons[@"CFBundlePrimaryIcon"]:nil;
    NSMutableArray<NSString*> *names=[NSMutableArray array];
    if([primary[@"CFBundleIconName"] isKindOfClass:NSString.class])
        [names addObject:primary[@"CFBundleIconName"]];
    NSArray *files=primary[@"CFBundleIconFiles"];
    if([files isKindOfClass:NSArray.class]) {
        for(id name in [files reverseObjectEnumerator])
            if([name isKindOfClass:NSString.class]) [names addObject:name];
    }
    for(id name in @[info[@"CFBundleIconFile"]?:@"", @"AppIcon60x60",@"AppIcon",@"Icon"])
        if([name isKindOfClass:NSString.class] && [name length]) [names addObject:name];
    // LC already exports the real rendered icon to these cache files.
    // This is the exact same source LCAppInfo.iconIsDarkIcon: displays in LC.
    UIImage *result=[UIImage imageWithContentsOfFile:
        [folder stringByAppendingPathComponent:@"LCAppIconLight.png"]];
    if(!result) result=[UIImage imageWithContentsOfFile:
        [folder stringByAppendingPathComponent:@"LCAppIconDark.png"]];
    NSBundle *bundle=[NSBundle bundleWithPath:folder];
    NSFileManager *fm=NSFileManager.defaultManager;
    for(NSString *name in result?@[]:names) {
        if(![name isKindOfClass:NSString.class] || !name.length) continue;
        @try {
            result=[UIImage imageNamed:name inBundle:bundle compatibleWithTraitCollection:nil];
            if(result) break;
        } @catch(NSException *ex) {}
        NSString *base=name.stringByDeletingPathExtension;
        NSArray<NSString*> *variants=@[name,[base stringByAppendingString:@"@3x.png"],
            [base stringByAppendingString:@"@2x.png"],[base stringByAppendingString:@".png"],
            [base stringByAppendingString:@".jpg"]];
        for(NSString *variant in variants) {
            NSString *full=[folder stringByAppendingPathComponent:variant];
            if([fm fileExistsAtPath:full]) {
                result=[UIImage imageWithContentsOfFile:full];
                if(result) break;
            }
        }
        if(result) break;
    }
    if(result) result=FMResampleIcon(result,(CGFloat)edge);
    if(result) [cache setObject:result forKey:cacheKey cost:FMImageCost(result)];
    else [cache setObject:NSNull.null forKey:cacheKey cost:0];
    return result;
}
@implementation FMHitButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    // The bead is flush against a screen edge: symmetric insets waste half
    // the extra width offscreen. Keep >=44pt on the *inside* of that edge.
    CGFloat width=MAX(44.,CGRectGetWidth(self.bounds));
    CGFloat height=MAX(44.,CGRectGetHeight(self.bounds)+20.);
    CGFloat x=self.docksLeft?0:CGRectGetWidth(self.bounds)-width;
    CGRect hit=CGRectMake(x,(CGRectGetHeight(self.bounds)-height)*.5,width,height);
    return CGRectContainsPoint(hit,p);
}
// 1.1.4 diagnostics: only record when the system says the finger landed or
// lifted; super still does all the tracking and action sending.
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t=touches.anyObject; if(t) self.fmTouchBeganAt=t.timestamp;
    [super touchesBegan:touches withEvent:event];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t=touches.anyObject; if(t) self.fmTouchEndedAt=t.timestamp;
    [super touchesEnded:touches withEvent:event];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t=touches.anyObject; if(t) self.fmTouchEndedAt=t.timestamp;
    [super touchesCancelled:touches withEvent:event];
}
@end

// 侧滑轮盘把手热区：尺寸每次触摸实时按当前设置算（凸出宽度/长度滑杆的键），
// 与 edgeHandleBuildVisualInView 同源取形——胶囊调大热区同步变大，调小同步变小。
// 外扩容错：沿边（上下）±12，向屏幕内 +14（总宽保底 44 方便抓取），
// 贴屏幕边一侧不加（手指摸不到屏幕外）。
@implementation FMEdgeHandleHitView
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    // v1.3.18.2: 与可视层同源（FMHandleFloat）——横屏用横屏那套规格。
    FMHandleMetrics m=FMHandleMetricsFor(Clamp(FMHandleFloat(self.window,@"edgeHandleReach",22),14,34),
                                          Clamp(FMHandleFloat(self.window,@"edgeHandleLength",56),40,120),
                                          FMOrbStyleValue(@"orbSoftness"),
                                          FMOrbHandleIsCapsule(),
                                          FMOrbStyleValue(@"orbCapsuleCorner"));
    CGSize size=FMHandleFrameSize(m);
    CGFloat hitH=MAX(44.,size.height+24);
    CGFloat hitW=MAX(44.,size.width+14);
    CGFloat x=self.docksLeft?0:MAX(0.,CGRectGetWidth(self.bounds)-hitW);
    CGRect hit=CGRectMake(x,(CGRectGetHeight(self.bounds)-hitH)*.5,hitW,hitH);
    return CGRectContainsPoint(hit,p);
}
@end
@implementation FMCloseHitButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    CGRect hit=CGRectInset(self.bounds,-8,-8);
    return CGRectContainsPoint(hit,p);
}
@end

@implementation FMGroupedRowControl
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if(!self.userInteractionEnabled) return;
    if(highlighted) {
        BOOL dark = FMMenuDark();
        self.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.12] : [UIColor colorWithWhite:0.0 alpha:0.08];
    } else {
        self.backgroundColor = self.idleBackgroundColor ?: [UIColor clearColor];
    }
}
@end

UIView *FMCreateGroupedCard(NSArray<UIView *> *rows, CGFloat indent) {
    if(!rows.count) return nil;
    UIView *card=[UIView new];
    card.translatesAutoresizingMaskIntoConstraints=NO;
    card.backgroundColor=FMThemeColor(FMColorSurface);
    card.layer.cornerRadius=12;
    card.layer.masksToBounds=YES;
    card.clipsToBounds=YES;
    
    UIStackView *stack=[UIStackView new];
    stack.translatesAutoresizingMaskIntoConstraints=NO;
    stack.axis=UILayoutConstraintAxisVertical;
    stack.alignment=UIStackViewAlignmentFill;
    stack.spacing=0;
    [card addSubview:stack];
    
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor]
    ]];
    
    BOOL dark=FMMenuDark();
    UIColor *sepColor=dark ? [UIColor colorWithWhite:1.0 alpha:0.12] : [UIColor colorWithWhite:0.0 alpha:0.09];
    
    for(NSUInteger i=0; i<rows.count; i++) {
        UIView *row=rows[i];
        if([row isKindOfClass:[FMGroupedRowControl class]]) {
            ((FMGroupedRowControl *)row).idleBackgroundColor=[UIColor clearColor];
        }
        row.backgroundColor=[UIColor clearColor];
        row.layer.cornerRadius=0;
        [stack addArrangedSubview:row];
        
        if(i < rows.count - 1) {
            UIView *sepContainer=[UIView new];
            sepContainer.translatesAutoresizingMaskIntoConstraints=NO;
            sepContainer.backgroundColor=[UIColor clearColor];
            [sepContainer.heightAnchor constraintEqualToConstant:1.0 / [UIScreen mainScreen].scale].active=YES;
            
            UIView *sepLine=[UIView new];
            sepLine.translatesAutoresizingMaskIntoConstraints=NO;
            sepLine.backgroundColor=sepColor;
            [sepContainer addSubview:sepLine];
            
            [NSLayoutConstraint activateConstraints:@[
                [sepLine.topAnchor constraintEqualToAnchor:sepContainer.topAnchor],
                [sepLine.bottomAnchor constraintEqualToAnchor:sepContainer.bottomAnchor],
                [sepLine.leadingAnchor constraintEqualToAnchor:sepContainer.leadingAnchor constant:indent],
                [sepLine.trailingAnchor constraintEqualToAnchor:sepContainer.trailingAnchor constant:-16]
            ]];
            [stack addArrangedSubview:sepContainer];
        }
    }
    return card;
}

UIControl *FMSettingsNavigationRow(NSString *name,NSString *subtitle,NSString *symbol,UIColor *badgeColor,id target,SEL action) {
    FMGroupedRowControl *row=[FMGroupedRowControl new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    row.layer.cornerRadius=12;
    row.backgroundColor=FMThemeColor(FMColorSurface);
    row.idleBackgroundColor=FMThemeColor(FMColorSurface);

    UIView *badge=nil;
    if(symbol.length) {
        badge=[UIView new];
        badge.translatesAutoresizingMaskIntoConstraints=NO;
        badge.layer.cornerRadius=8;
        badge.layer.masksToBounds=YES;
        badge.backgroundColor=badgeColor?:[UIColor colorWithRed:0 green:122/255.0 blue:255/255.0 alpha:1.0];
        [row addSubview:badge];

        UIImageSymbolConfiguration *config=[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
        UIImage *baseImg=[UIImage systemImageNamed:symbol withConfiguration:config] ?: [UIImage systemImageNamed:symbol];
        UIImageView *icon=[[UIImageView alloc] initWithImage:
            [baseImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
        icon.translatesAutoresizingMaskIntoConstraints=NO;
        icon.tintColor=UIColor.whiteColor;
        icon.contentMode=UIViewContentModeScaleAspectFit;
        [badge addSubview:icon];

        [NSLayoutConstraint activateConstraints:@[
            [badge.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14],
            [badge.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [badge.widthAnchor constraintEqualToConstant:32],
            [badge.heightAnchor constraintEqualToConstant:32],
            [icon.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
            [icon.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:19],
            [icon.heightAnchor constraintEqualToConstant:19]
        ]];
    }

    UIStackView *textStack=[UIStackView new];
    textStack.translatesAutoresizingMaskIntoConstraints=NO;
    textStack.axis=UILayoutConstraintAxisVertical;
    textStack.alignment=UIStackViewAlignmentLeading;
    textStack.spacing=3;
    textStack.userInteractionEnabled=NO;
    [row addSubview:textStack];

    UILabel *title=[UILabel new];
    title.text=name;
    title.textColor=FMThemeColor(FMColorText);
    title.font=[UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [textStack addArrangedSubview:title];

    if(subtitle.length) {
        UILabel *detail=[UILabel new];
        detail.text=subtitle;
        detail.textColor=FMThemeColor(FMColorSecondary);
        detail.font=[UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        detail.numberOfLines=1;
        detail.tag=9235;
        [textStack addArrangedSubview:detail];
    }

    UIImageView *arrow=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    arrow.tintColor=FMThemeColor(FMColorSecondary);
    arrow.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:arrow];

    NSLayoutXAxisAnchor *leadingAnchor = badge ? badge.trailingAnchor : row.leadingAnchor;
    CGFloat leadingConst = badge ? 12 : 16;
    [NSLayoutConstraint activateConstraints:@[
        [textStack.leadingAnchor constraintEqualToAnchor:leadingAnchor constant:leadingConst],
        [textStack.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [textStack.trailingAnchor constraintLessThanOrEqualToAnchor:arrow.leadingAnchor constant:-10],
        [arrow.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [arrow.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [arrow.heightAnchor constraintEqualToConstant:14],
        [arrow.widthAnchor constraintEqualToConstant:9]
    ]];
    if(action) [row addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    else {arrow.hidden=YES;row.userInteractionEnabled=NO;}
    row.accessibilityLabel=subtitle.length?[NSString stringWithFormat:@"%@，%@",name,subtitle]:name;
    row.accessibilityTraits=action?UIAccessibilityTraitButton:UIAccessibilityTraitStaticText;
    return row;
}

UIControl *FMSettingsNavigationRowCustom(NSString *name,NSString *subtitle,NSString *symbol,UIColor *badgeColor,BOOL subtle,id target,SEL action) {
    return FMSettingsNavigationRow(name,subtitle,symbol,badgeColor,target,action);
}

id FMOrientationObserver=nil;
id FMLayoutChangeObserver=nil;
id FMScreenAwakeActiveObserver=nil;
id FMScreenAwakeBackgroundObserver=nil;
id FMScreenAwakeResignObserver=nil;

// One element of the drawer popping in like the wloc dock icons: it starts
// small, transparent and pushed toward the wall, then springs into place
// (response .42 s, damping .62, about 8% overshoot). The spring and its slight
// overshoot are what make the stagger feel smooth and alive; flattening it into
// a plain ease reads stiff. The model layer already holds the final state; the
// backwards fill keeps the first frame in place while the delay runs.
void FMPopInLayer(CALayer *layer,CGFloat hidden,CFTimeInterval delay) {
    CGFloat stiffness=FMSpringStiffness(.42),damping=FMSpringDamping(.42,.62);
    NSArray<NSArray *> *specs=@[@[@"opacity",@0,@1],@[@"transform.scale",@.6,@1],
                                @[@"transform.translation.x",@(hidden),@0]];
    NSMutableArray<CAAnimation *> *parts=[NSMutableArray array];
    CFTimeInterval length=0;
    for(NSArray *spec in specs) {
        CASpringAnimation *spring=[CASpringAnimation animationWithKeyPath:spec[0]];
        spring.mass=1;spring.stiffness=stiffness;spring.damping=damping;spring.initialVelocity=0;
        spring.fromValue=spec[1];spring.toValue=spec[2];
        spring.duration=spring.settlingDuration;
        length=MAX(length,spring.duration);
        [parts addObject:spring];
    }
    CAAnimationGroup *group=[CAAnimationGroup animation];
    group.animations=parts;
    group.duration=length;
    group.beginTime=[layer convertTime:CACurrentMediaTime() fromLayer:nil]+delay;
    group.fillMode=kCAFillModeBackwards;
    [layer addAnimation:group forKey:@"fm.pop.in"];
}
// A divider only fades in, after everything else has popped.
void FMPopInDivider(CALayer *layer,CFTimeInterval delay) {
    CABasicAnimation *fade=[CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue=@0;fade.toValue=@1;
    fade.duration=.4;
    fade.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    fade.beginTime=[layer convertTime:CACurrentMediaTime() fromLayer:nil]+delay;
    fade.fillMode=kCAFillModeBackwards;
    [layer addAnimation:fade forKey:@"fm.pop.in"];
}
// Pulling back: quick and without a bounce, so nothing hangs outside a shell
// that has already shrunk away. The layer stays hidden until the drawer goes.
void FMPopOutLayer(CALayer *layer,CGFloat hidden,BOOL fadeOnly) {
    CGFloat shown=layer.presentationLayer?layer.presentationLayer.opacity:layer.opacity;
    [layer removeAnimationForKey:@"fm.pop.in"];
    NSArray<NSArray *> *specs=fadeOnly?@[@[@"opacity",@(shown),@0]]:
        @[@[@"opacity",@(shown),@0],@[@"transform.scale",@1,@.6],@[@"transform.translation.x",@0,@(hidden)]];
    NSMutableArray<CAAnimation *> *parts=[NSMutableArray array];
    for(NSArray *spec in specs) {
        CABasicAnimation *move=[CABasicAnimation animationWithKeyPath:spec[0]];
        move.fromValue=spec[1];move.toValue=spec[2];
        move.duration=.14;
        move.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
        [parts addObject:move];
    }
    CAAnimationGroup *group=[CAAnimationGroup animation];
    group.animations=parts;
    group.duration=.14;
    group.fillMode=kCAFillModeForwards;
    group.removedOnCompletion=NO;
    [layer addAnimation:group forKey:@"fm.pop.out"];
}
// Plays the drawer contents in or out. Each item is @{view,row,gap}: lowest row first and,
// within a row, the one nearest the wall first, one after another or all at once as the
// pop-in setting says. Dividers only fade, after the rest. With the setting off nothing
// animates. The real drawer and the settings preview both go through here.
void FMPopItems(NSArray<NSDictionary *> *items,NSArray<UIView *> *dividers,BOOL left,BOOL reveal) {
    NSArray<NSDictionary *> *ordered=[items sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b) {
        NSComparisonResult lowerFirst=[b[@"row"] compare:a[@"row"]];
        return lowerFirst!=NSOrderedSame?lowerFirst:[a[@"gap"] compare:b[@"gap"]];
    }];
    CGFloat toWall=left?-1:1;
    NSUInteger count=ordered.count;
    int mode=FMPopMode();
    for(NSUInteger index=0;index<count;index++) {
        UIView *view=ordered[index][@"view"];
        CGFloat hidden=toWall*(MIN(CGRectGetHeight(view.bounds),56)+16);
        if(mode==2) {
            [view.layer removeAnimationForKey:@"fm.pop.in"];
            [view.layer removeAnimationForKey:@"fm.pop.out"];
            continue;
        }
        if(reveal) {
            [view.layer removeAnimationForKey:@"fm.pop.out"];
            CGFloat start=FMPopStart(mode,index,count);
            if(start>=0) FMPopInLayer(view.layer,hidden,start);
        } else if(mode!=2) FMPopOutLayer(view.layer,hidden,NO);
    }
    for(UIView *divider in dividers) {
        if(mode==2) {
            [divider.layer removeAnimationForKey:@"fm.pop.in"];
            [divider.layer removeAnimationForKey:@"fm.pop.out"];
            continue;
        }
        if(reveal) {
            [divider.layer removeAnimationForKey:@"fm.pop.out"];
            CGFloat start=FMPopStart(mode,count,count+1);
            if(start>=0) FMPopInDivider(divider.layer,start);
        } else if(mode!=2) FMPopOutLayer(divider.layer,0,YES);
    }
}

// LCFloatingMenu 品牌徽标：紫色圆底 + 白色闪电，尺寸由 diameter 决定。
// 用于 App 图标右下角的 JIT 需求角标（与锁定/隐藏徽标同尺寸）。
UIImage *FMLogoBadgeImage(CGFloat diameter) {
    if(diameter<=0) return nil;
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter,diameter)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef c=context.CGContext;
        CGContextSetFillColorWithColor(c,[UIColor colorWithRed:130/255.0 green:82/255.0 blue:190/255.0 alpha:1.0].CGColor);
        CGContextFillEllipseInRect(c,CGRectMake(0,0,diameter,diameter));
        UIImageSymbolConfiguration *conf=[UIImageSymbolConfiguration
            configurationWithPointSize:round(diameter*.52) weight:UIImageSymbolWeightBold];
        UIImage *bolt=[UIImage systemImageNamed:@"bolt.fill" withConfiguration:conf];
        bolt=[bolt imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        if(!bolt) return;
        CGSize size=bolt.size;
        [bolt drawInRect:CGRectMake((diameter-size.width)*.5,(diameter-size.height)*.5,size.width,size.height)];
    }];
}
@implementation FMDockSlider
@end
@implementation FMDockSwitch
@end
@implementation FMDockSegments
@end

// The settings this page adds to the two option tables, in the same form.
NSArray<NSDictionary *> *FMDockExtraOptions(void) {
    // v1.3.18.32: built once, like the two tables above (callers only read it).
    static NSArray *options;static dispatch_once_t once;
    dispatch_once(&once, ^{ options=@[
        @{@"key":@"orbScale",@"title":@"微珠缩放",@"min":@.7,@"max":@1.9,@"default":@1,@"unit":@"%",@"step":@.05},
        @{@"key":@"idleAlpha",@"title":@"平时的透明度",@"min":@.25,@"max":@1,@"default":@.72,@"unit":@"%",@"step":@.05},
        @{@"key":@"panelScale",@"title":@"弹出菜单缩放",@"min":@.5,@"max":@1.2,@"default":@1,@"unit":@"%",@"step":@.05},
        @{@"key":@"glassTint",@"title":@"玻璃主题着色增强",@"min":@0,@"max":@.15,@"default":@0,@"unit":@"%",@"step":@.01}
    ]; });
    return options;
}
// One setting by key, optionally under another title.
NSDictionary *FMDockOption(NSString *key,NSString *title) {
    NSArray<NSArray<NSDictionary *> *> *tables=@[FMOrbStyleOptions(),FMMenuStyleOptions(),FMDockExtraOptions()];
    for(NSArray<NSDictionary *> *table in tables) for(NSDictionary *option in table) if([option[@"key"] isEqualToString:key]) {
        if(!title) return option;
        NSMutableDictionary *renamed=[option mutableCopy];
        renamed[@"title"]=title;
        return renamed;
    }
    return nil;
}
CGFloat FMDockStoredValue(NSDictionary *option) {
    // The bead size may still come from the old width setting; show what is in use.
    if([option[@"key"] isEqualToString:@"orbScale"]) return FMOrbScale();
    CGFloat fallback=[option[@"default"] doubleValue],value=FloatPref(option[@"key"],fallback);
    return Clamp(isfinite(value)?value:fallback,[option[@"min"] doubleValue],[option[@"max"] doubleValue]);
}
// "22 pt", "83%", "5 秒" (two decimals when the step is finer than a second).
NSString *FMDockValueText(NSDictionary *option,CGFloat value) {
    NSString *unit=option[@"unit"];
    if([unit isEqualToString:@"%"]) return [NSString stringWithFormat:@"%ld%%",lround(value*100)];
    if([unit isEqualToString:@"秒"])
        return [option[@"step"] doubleValue]<1?[NSString stringWithFormat:@"%.2f 秒",value]:[NSString stringWithFormat:@"%ld 秒",lround(value)];
    return [NSString stringWithFormat:@"%ld pt",lround(value)];
}
UILabel *FMDockLabelWithWeight(NSString *text,CGFloat size,UIFontWeight weight,UIColor *color) {
    UILabel *label=[UILabel new];
    label.text=text;
    label.font=[UIFont systemFontOfSize:size weight:weight];
    label.textColor=color;
    label.numberOfLines=0;
    return label;
}
// v1.3.2: FMDockLabel 已删（全库零调用，FMDockLabelWithWeight 直接用）。
CGFloat FMDockCardRadius(void) {
    if(@available(iOS 26.0,*)) return 26;
    return 14;
}
// One row of a group: the content inset like a list row, a hairline above it and at
// least minHeight tall. A row is only ever in the stack while it is on show (closing a
// group takes it out), so its own height can be stated outright.
UIView *FMDockRow(UIView *content,CGFloat padding,BOOL separator,CGFloat minHeight) {
    UIView *row=[UIView new];
    content.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:content];
    // The content decides the height; the minimum wins for a short one.
    NSLayoutConstraint *natural=[row.heightAnchor constraintEqualToAnchor:content.heightAnchor constant:2*padding];
    natural.priority=250;
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-20],
        [content.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:padding],
        [content.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor constant:-padding],
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:minHeight],
        natural
    ]];
    if(separator) {
        UIView *line=[UIView new];
        line.translatesAutoresizingMaskIntoConstraints=NO;
        line.backgroundColor=[FMThemeColor(FMColorBorder) colorWithAlphaComponent:.38];
        line.userInteractionEnabled=NO;
        [row addSubview:line];
        [NSLayoutConstraint activateConstraints:@[
            [line.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:20],
            [line.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-20],
            [line.topAnchor constraintEqualToAnchor:row.topAnchor],
            [line.heightAnchor constraintEqualToConstant:1/UIScreen.mainScreen.scale]
        ]];
    }
    return row;
}
// A group's rounded container: the same glass the drawer is made of, so the page has the
// material rather than a painted copy of it. The rows sit above the glass instead of inside
// its content view, because their height is what gives the card its own, and a view the
// effect positions by itself cannot carry that.
UIView *FMDockCard(UIStackView *rows) {
    UIView *card=[UIView new];
    card.translatesAutoresizingMaskIntoConstraints=NO;
    card.backgroundColor=FMThemeColor(FMColorSurface);
    card.layer.cornerRadius=FMDockCardRadius();
    card.layer.cornerCurve=kCACornerCurveContinuous;
    card.clipsToBounds=YES;
    card.layer.masksToBounds=YES;
    rows.translatesAutoresizingMaskIntoConstraints=NO;
    [card addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [rows.topAnchor constraintEqualToAnchor:card.topAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:card.bottomAnchor]
    ]];
    return card;
}

// v1.3.2: FMDropletPullDistance 已删——唯一调用点在 Gesture.m 死旗标分支
// （水滴跟手拉出量计算），自 v1.3 起不可达。
// Release of a swipe that started on the bead without the one-second hold:
// short pulls go home, long pulls open the multitask switcher, and a quick
// flick always reads as home even when it travels far.
// The wheel needs a real app icon; LC keeps a rendered copy in the app folder
// and falls back to the bundle's own icon files.
UIImage *FMWheelIconForTask(NSDictionary *task) {
    NSString *folder=task[@"folder"];
    if(![folder isKindOfClass:NSString.class]||!folder.length) return nil;
    for(NSString *file in @[@"LCAppIconLight.png",@"LCAppIconDark.png"]) {
        UIImage *icon=[UIImage imageWithContentsOfFile:[folder stringByAppendingPathComponent:file]];
        if(icon) return icon;
    }
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"Info.plist"]];
    id icons=info[@"CFBundleIcons"]?:info[@"CFBundleIcons~ipad"];
    id primary=[icons isKindOfClass:NSDictionary.class]?icons[@"CFBundlePrimaryIcon"]:nil;
    if(![primary isKindOfClass:NSDictionary.class]) primary=nil;
    NSMutableArray *names=[NSMutableArray array];
    for(id name in @[primary[@"CFBundleIconName"]?:@"",info[@"CFBundleIconFile"]?:@""])
        if([name isKindOfClass:NSString.class]&&[name length]) [names addObject:name];
    for(id files in @[primary[@"CFBundleIconFiles"]?:@[],info[@"CFBundleIconFiles"]?:@[]])
        if([files isKindOfClass:NSArray.class]) for(id name in [files reverseObjectEnumerator])
            if([name isKindOfClass:NSString.class]) [names addObject:name];
    NSBundle *bundle=[NSBundle bundleWithPath:folder];
    for(NSString *name in names) {
        UIImage *icon=nil;
        @try { if(bundle) icon=[UIImage imageNamed:name inBundle:bundle compatibleWithTraitCollection:nil]; }
        @catch(NSException *exception) {}
        if(icon) return icon;
        NSString *base=name.stringByDeletingPathExtension;
        for(NSString *variant in @[name,[base stringByAppendingString:@"@3x.png"],
                                   [base stringByAppendingString:@"@2x.png"],
                                   [base stringByAppendingString:@".png"]]) {
            icon=[UIImage imageWithContentsOfFile:[folder stringByAppendingPathComponent:variant]];
            if(icon) return icon;
        }
    }
    return nil;
}
// The icon plate is a continuous rounded rect with clipsToBounds (that clip is what
// trims the system icon's 1px highlight ring), so a status badge parked flush in the
// bottom-right corner gets its outer sliver shaved off by the corner arc. Nudge the
// badge inside the arc instead of shrinking it: a circular badge of diameter `side`
// stays clear once its centre sits r*(1-1/sqrt2) further in along both edges, where
// r = size*.225 is the plate's corner radius.
CGFloat FMBadgeCornerInset(CGFloat size,CGFloat side) {
    CGFloat r=size*.225;
    CGFloat needed=MAX(0,(r-side*.5))*(1.0-1.0/M_SQRT2);
    return MAX(0.5,needed+0.5);
}
// A restrained emerald status light, not a large success badge.
// The outer halo breathes subtly; the solid center always stays readable.
UIView *FMRunningBreathingLight(CGFloat size) {
    UIView *light=[[UIView alloc] initWithFrame:CGRectMake(0,0,size,size)];
    light.userInteractionEnabled=NO;
    light.accessibilityIdentifier=@"fm.running.breathing-light";
    UIView *halo=[[UIView alloc] initWithFrame:CGRectInset(light.bounds,1,1)];
    halo.layer.cornerRadius=CGRectGetWidth(halo.bounds)*.5;
    halo.backgroundColor=[UIColor colorWithRed:.16 green:.79 blue:.41 alpha:.28];
    [light addSubview:halo];
    CGFloat coreSize=MAX(5,MIN(7,size*.50));
    UIView *core=[[UIView alloc] initWithFrame:CGRectMake((size-coreSize)*.5,(size-coreSize)*.5,coreSize,coreSize)];
    core.backgroundColor=[UIColor colorWithRed:.19 green:.88 blue:.47 alpha:1];
    core.layer.cornerRadius=coreSize*.5;
    core.layer.shadowColor=core.backgroundColor.CGColor;
    core.layer.shadowRadius=2;
    core.layer.shadowOpacity=.30;
    core.layer.shadowOffset=CGSizeZero;
    [light addSubview:core];
    if(!UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *breath=[CABasicAnimation animationWithKeyPath:@"opacity"];
        breath.fromValue=@.18;breath.toValue=@.78;
        breath.duration=1.85;breath.autoreverses=YES;breath.repeatCount=HUGE_VALF;
        breath.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [halo.layer addAnimation:breath forKey:@"fm.running.breath"];
    }
    return light;
}
void FMDrawAppIcon(UIView *box,NSDictionary *app,CGFloat size,BOOL current) {
    box.layer.cornerRadius=size*.225;
    if (@available(iOS 13.0, *)) {
        box.layer.cornerCurve=kCACornerCurveContinuous;
    }
    box.clipsToBounds=YES;
    box.layer.masksToBounds=YES;
    box.backgroundColor=UIColor.clearColor;
    UIImage *real=FMGuestIconSized(app,(size+3)*MAX(1.0,UIScreen.mainScreen.scale));
    if(real) {
        // 彻底消除四角白边：系统 IconServices 生成的图标图片外圈自带 1px 高光描边与四角抗锯齿高亮杂色，
        // 将图片略微外扩 1.5pt（3x 屏幕约 4.5 物理像素），由 box 的超椭圆连续曲率统一进行严格 masksToBounds 裁切，
        // 物理级将原图外圈的所有系统高光描边和白角推出视界外，彻底消除白边！
        CGFloat bleed=1.5;
        UIImageView *iv=[[UIImageView alloc] initWithFrame:CGRectMake(-bleed,-bleed,size+bleed*2,size+bleed*2)];
        iv.image=[real imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        iv.contentMode=UIViewContentModeScaleAspectFill;
        iv.userInteractionEnabled=NO;
        iv.clipsToBounds=YES;
        [box addSubview:iv];
    } else {
        box.backgroundColor=[FMThemeColor(FMColorRow) colorWithAlphaComponent:.50];
        UIImageView *fallback=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"app.fill"]];
        fallback.tintColor=FMAccent();fallback.contentMode=UIViewContentModeScaleAspectFit;
        fallback.frame=CGRectInset(box.bounds,size*.26,size*.26);
        fallback.userInteractionEnabled=NO;
        [box addSubview:fallback];
    }
    BOOL blocked=![app[@"launchable"] boolValue] && ![app[@"builtin"] boolValue];
    BOOL hidden=[app[@"hidden"] boolValue];
    BOOL locked=[app[@"locked"] boolValue];
    if(current) {
        CGFloat side=MIN(13,MAX(10,size*.30));
        CGFloat inset=FMBadgeCornerInset(size,side);
        UIView *light=FMRunningBreathingLight(side);
        light.frame=CGRectMake(size-side-inset,size-side-inset,side,side);
        light.userInteractionEnabled=NO;
        [box addSubview:light];
    } else if(hidden) {
        // App 被隐藏时：整体覆盖一层加重的暗色半透明蒙版
        UIView *darkMask=[[UIView alloc] initWithFrame:box.bounds];
        darkMask.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        darkMask.backgroundColor=[UIColor colorWithWhite:0.0 alpha:0.70];
        darkMask.userInteractionEnabled=NO;
        [box addSubview:darkMask];

        // 原生 lock.circle.fill 红底白锁角标。位置需内缩到圆角弧内，否则右下角被裁。
        CGFloat side=MIN(16,MAX(14,size*.34));
        CGFloat inset=FMBadgeCornerInset(size,side);
        UIImageView *mark=[[UIImageView alloc] initWithFrame:CGRectMake(size-side-inset,size-side-inset,side,side)];
        mark.contentMode=UIViewContentModeScaleAspectFit;
        mark.userInteractionEnabled=NO;

        UIImageSymbolConfiguration *sym=[UIImageSymbolConfiguration configurationWithPointSize:side*0.95 weight:UIImageSymbolWeightSemibold];
        if(@available(iOS 15.0, *)) {
            sym=[sym configurationByApplyingConfiguration:[UIImageSymbolConfiguration configurationWithPaletteColors:@[UIColor.whiteColor, UIColor.systemRedColor]]];
            mark.image=[UIImage systemImageNamed:@"lock.circle.fill" withConfiguration:sym];
        } else {
            mark.tintColor=UIColor.systemRedColor;
            mark.image=[[UIImage systemImageNamed:@"lock.circle.fill" withConfiguration:sym] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        [box addSubview:mark];
    } else if(locked) {
        // 单独在 LiveContainer 设置锁定：原生 lock.circle.fill 暖橙黄底白锁角标（与红底白锁同尺寸）
        CGFloat side=MIN(16,MAX(14,size*.34));
        CGFloat inset=FMBadgeCornerInset(size,side);
        UIImageView *mark=[[UIImageView alloc] initWithFrame:CGRectMake(size-side-inset,size-side-inset,side,side)];
        mark.contentMode=UIViewContentModeScaleAspectFit;
        mark.userInteractionEnabled=NO;

        UIColor *warmYellow=[UIColor colorWithRed:226.0/255.0 green:154.0/255.0 blue:46.0/255.0 alpha:1.0];
        UIImageSymbolConfiguration *sym=[UIImageSymbolConfiguration configurationWithPointSize:side*0.95 weight:UIImageSymbolWeightSemibold];
        if(@available(iOS 15.0, *)) {
            sym=[sym configurationByApplyingConfiguration:[UIImageSymbolConfiguration configurationWithPaletteColors:@[UIColor.whiteColor, warmYellow]]];
            mark.image=[UIImage systemImageNamed:@"lock.circle.fill" withConfiguration:sym];
        } else {
            mark.tintColor=warmYellow;
            mark.image=[[UIImage systemImageNamed:@"lock.circle.fill" withConfiguration:sym] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        [box addSubview:mark];
    } else if(blocked) {
        // JIT 需求角标：改用 LCFloatingMenu 紫色圆形闪电徽标（fm.logo），
        // 尺寸与左侧锁定/隐藏徽标完全一致，替换原来的灰色感叹号。
        // 该徽标是近方形自绘图形，四角都是实的，更需要避开圆角裁切。
        CGFloat side=MIN(16,MAX(14,size*.34));
        CGFloat inset=FMBadgeCornerInset(size,side);
        UIImageView *mark=[[UIImageView alloc] initWithFrame:CGRectMake(size-side-inset,size-side-inset,side,side)];
        mark.contentMode=UIViewContentModeScaleAspectFit;
        mark.image=FMLogoBadgeImage(side);
        mark.userInteractionEnabled=NO;
        [box addSubview:mark];
    }

}
// 标记本次冷启动是否已尝试过自动启动，防止在运行中因切前台或返回首页而死循环拉起
BOOL sHasAttemptedAutoLaunch=NO;
