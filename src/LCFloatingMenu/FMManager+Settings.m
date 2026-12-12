// FMManager+Settings.m — 设置页：打开/关闭设置窗口、各分类页面、开关与滑杆回调、重置、日志导出。
// 纯搬家文件：方法体与 1.0.94 完全一致，实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

@implementation FMManager (Settings)

- (void)openSettings {
    [self openSettingsInScene:self.window.windowScene?:[self foregroundScene]];
}
// The settings window is a separate UIWindow built from a scene; inside a Guest
// that scene lookup fails silently and nothing appears. Presenting from the overlay
// root can also fail when the root view is not in the hierarchy, so the settings
// controller is embedded straight into the overlay window's root view instead.
- (void)openSettingsPresented {
    if(self.settingsNavigation || self.settingsScreen) return;
    UIWindow *hostWindow=self.window?:self.overlayView.window;
    if(!hostWindow) return;
    @try {
        UIViewController *root=hostWindow.rootViewController;
        if(!root) {
            root=[UIViewController new];
            root.view.backgroundColor=[UIColor clearColor];
            hostWindow.rootViewController=root;
        }
        UIView *parent=root.view;
        if(!parent) return;
        parent.userInteractionEnabled=YES;
        FMSettingsRootController *home=[FMSettingsRootController new];
        UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:home];
        nav.navigationBar.prefersLargeTitles=YES;
        FMApplyNavigationTheme(nav);
        home.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]
            initWithImage:[UIImage systemImageNamed:@"chevron.left"] style:UIBarButtonItemStylePlain
            target:self action:@selector(closePresentedSettings)];
        home.navigationItem.leftBarButtonItem.accessibilityLabel=@"返回";
        nav.view.frame=parent.bounds;
        nav.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        [root addChildViewController:nav];
        [parent addSubview:nav.view];
        [nav didMoveToParentViewController:root];
        self.settingsNavigation=nav;
        self.settingsScreen=nav.view;
        self.page=@"settings";
        self.isOpen=NO;
        [self removePanel];
        // The page covers the screen: park the bead and stop every press clock so a
        // finger resting where the bead used to be cannot keep buzzing on top of it.
        [self clearOrbPress];
        if(self.orb) {
            self.orb.hidden=YES;
            self.orb.userInteractionEnabled=NO;
        }
        FMLog(@"settings-open",@"embedded");
    } @catch(NSException *exception) {
        FMLog(@"settings-open",[NSString stringWithFormat:@"embedded-failed %@",exception.reason?:@""]);
    }
}
- (void)closePresentedSettings {
    [self hideWheelPreview];
    UINavigationController *nav=self.settingsNavigation;
    if(!nav) return;
    self.settingsNavigation=nil;
    [nav willMoveToParentViewController:nil];
    UIView *view=nav.view;
    [view removeFromSuperview];
    [nav removeFromParentViewController];
    self.settingsScreen=nil;
    self.page=@"apps";
    self.isOpen=NO;
    [self draw];
}
- (void)openSettingsInScene:(UIWindowScene *)scene {
    if(self.settingsWindow || !scene) return;
    [self clearOrbPress];
    if(!self.orbitContext) self.orbitContext=[LCOrbitCore sharedCore].context;
    // The Guest is still running, but its window must not receive any taps
    // while native navigation is open. This is a separate opaque UIWindow.
    [self persistAppsScroll];
    self.page=@"settings";
    self.isOpen=NO;
    [self removePanel];
    [self.orb removeFromSuperview];self.orb=nil;
    self.previousKeyWindow=nil;
    for(UIWindow *candidate in scene.windows) {
        if(candidate.isKeyWindow && candidate!=self.window) {
            self.previousKeyWindow=candidate;
            break;
        }
    }
    [self.orbitContext.overlays setModule:@"FloatingMenu" visible:NO];
    UIWindow *settings=[[UIWindow alloc] initWithWindowScene:scene];
    settings.frame=scene.coordinateSpace.bounds;
    settings.windowLevel=UIWindowLevelNormal+90;
    settings.backgroundColor=FMThemeColor(FMColorBackground);
    settings.overrideUserInterfaceStyle=FMMenuOverride();
    FMSettingsRootController *home=[FMSettingsRootController new];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:home];
    nav.navigationBar.prefersLargeTitles=YES;
    FMApplyNavigationTheme(nav);
    home.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]
        initWithImage:[UIImage systemImageNamed:@"chevron.left"] style:UIBarButtonItemStylePlain
        target:self action:@selector(closeSettings)];
    home.navigationItem.leftBarButtonItem.accessibilityLabel=@"返回";
    settings.rootViewController=nav;
    self.settingsNavigation=nav;
    self.settingsWindow=settings;
    [settings makeKeyAndVisible];
    self.orbPreviewHost=[[UIView alloc] initWithFrame:settings.bounds];
    self.orbPreviewHost.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.orbPreviewHost.userInteractionEnabled=NO;
    self.orbPreviewHost.accessibilityElementsHidden=YES;
    [settings addSubview:self.orbPreviewHost];
    [self refreshOrbPreview];
    FMLog(@"settings-open",@"navigation-window");
}
- (void)closeSettings {
    if(!self.settingsWindow) return;
    [self hideWheelPreview];
    UIWindow *prior=self.previousKeyWindow;
    UIWindow *old=self.settingsWindow;
    UIWindowScene *scene=old.windowScene;
    [self.orbPreviewHost removeFromSuperview];self.orbPreviewHost=nil;self.dimensionsPreview=nil;
    self.settingsWindow=nil;
    self.settingsNavigation=nil;
    self.previousKeyWindow=nil;
    old.hidden=YES;
    old.rootViewController=nil;
    BOOL visible=[LCOrbitMultitask shouldShowFloatingMenu];
    [self.orbitContext.overlays setModule:@"FloatingMenu" visible:visible];
    if(prior && prior!=old && !prior.hidden) [prior makeKeyWindow];
    else {
        // Try to return keyboard status to a normal Guest window.
        for(UIWindow *candidate in scene.windows) {
            if(candidate!=self.window && candidate!=old && !candidate.hidden &&
               candidate.windowLevel<UIWindowLevelAlert) {
                [candidate makeKeyWindow]; break;
            }
        }
    }
    self.page=@"apps";
    self.isOpen=visible;
    self.apps=InstalledAppsCached();
    if(visible) { [self rememberCurrentApp]; [self loadAppsScroll]; }
    FMLog(@"settings-close",FMHostUI()?@"lc-host-foreground":@"guest-foreground");
    [self draw];
}
- (void)updateSettingsContent {
    [self refreshOrbPreview];
    self.settingsWindow.backgroundColor=FMThemeColor(FMColorBackground);
    FMApplyNavigationTheme(self.settingsNavigation);
    // Refresh all loaded pages so Back never reveals the previous palette.
    for(UIViewController *controller in self.settingsNavigation.viewControllers) {
        if(!controller.isViewLoaded) continue;
        controller.view.backgroundColor=FMThemeColor(FMColorBackground);
        if([controller isKindOfClass:FMSettingsSectionController.class])
            [(FMSettingsSectionController*)controller rebuild];
        else if([controller isKindOfClass:FMSettingsRootController.class])
            [(FMSettingsRootController*)controller rebuild];
        else if([controller isKindOfClass:FMDockSettingsController.class])
            [(FMDockSettingsController*)controller rebuild];
    }
}
- (void)populateSettingsCategory:(NSString *)category stack:(UIStackView *)s {
    // The page is being rebuilt: a wheel left over from a slider is stale.
    [self hideWheelPreview];
    if([category isEqualToString:@"appearance"]) {
        [self section:@"日间与夜间" sub:FMHostUI()?@"仅调整悬浮菜单，不影响 LC 主界面。":@"仅调整悬浮菜单，不影响 Guest App。" in:s];
        [self appearanceModeControl:s];
        [self spacer:s size:14];
        // v1.3.1: 切换手势跟在日间与夜间后面——它是这个模块的第一决定（谁负责
        // 切换），侧边栏（微珠形态那些）也收进了微珠模式里，选了微珠才有。
        [self gestureSettingsInStack:s];
        [self spacer:s size:16];
        [self diyPage:s];
    } else if([category isEqualToString:@"behavior"]) {
        {
            [self section:@"多任务" sub:@"开启后切换 App 会保留其他任务；子任务不需要单独启用微珠。切换入口在下面「切换手势」里选。" in:s];
            [self settingSwitch:s title:@"开启多任务" key:@"fullscreenMultitask" defaultValue:NO tag:19];
            // v1.3.1: 「多任务切换模式」（系统/微珠/自适应）分节删掉了——切换入口归
            // 「切换手势」三选一（自适应一并退役），iPhone/iPad 显示形式跟着轮盘走、
            // 只在多任务开着且手势=侧滑轮盘时出现。
            [self spacer:s size:14];
            if(!FMHostUI()) [self note:@"多任务需要运行在 LiveContainer 本体：在 LiveContainer 设置里连点版本号 5 次进入开发者模式，开启「Load Tweaks to LiveContainer Itself」。" in:s];
        }
        // 1.1.6: the keep-alive rows were written for the old embedded sheet
        // (settingsPage:), which the navigation root never calls, so since 1.1.0
        // they were unreachable and the engine sat at its default (off). Now
        // under 多任务 — host only, like the engine.
        // 1.1.7: the length only matters once keep-alive is on, so the row only
        // exists then (the switch rebuilds this page). The watchdog is no longer
        // a choice: it costs nothing measurable and keep-alive needs it.
        if(FMHostUI()) {
            [self spacer:s size:10];
            [self section:@"后台保活" sub:@"切到后台时循环播放一段听不见的音频，让系统认为 LC 还在工作，从而不挂起多任务任务。前台完全不播。" in:s];
            [self settingSwitch:s title:@"后台保活" key:@"keepAliveEnabled" defaultValue:NO tag:28];
            if(BoolPref(@"keepAliveEnabled",NO)) {
                [self settingValueSlider:s title:@"保活时长" key:@"keepAliveMinutes" min:5 max:120 def:30 tag:29
                                  format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 分钟",v];}];
            }
            // v1.3.2: 音乐保护两开关从死页（settingsPage:）搬到行为页——引擎
            // LCOrbitAudioGuard 一直在读这两个键，此前开关锁在导航根不可达的
            // 死页里，用户从来没见过它们。
            [self settingSwitch:s title:@"回前台不打断音乐" key:@"audioGuardEnabled" defaultValue:YES tag:41];
            [self settingSwitch:s title:@"最小化省电保护" key:@"audioSceneGuardEnabled" defaultValue:NO tag:42];
            [self note:@"后台保活是主动放假音频让系统不冻结任务；音乐保护是收拾它的副作用——LC 修改版自带的 CZFKeepAlive 会注入每个 App，这两个开关防止保活回前台时把真音乐掐掉（游客内的拦截常开，不受开关控制）。" in:s];
        }
        [self section:@"屏幕与旋转" sub:@"开启后跟随设备自由进入横屏自适应，播放视频时可保持屏幕常亮防息屏。" in:s];
        UIView *sw1=[self switchRowWithTitle:@"横屏自适应" key:@"unlockOrientation" defaultValue:YES tag:22];
        UIView *sw2=[self switchRowWithTitle:@"锁定禁右横屏" key:@"lockBanRightLandscape" defaultValue:YES tag:24];
        UIView *sw3=[self switchRowWithTitle:@"保持屏幕常亮" key:@"keepScreenAwake" defaultValue:NO tag:23];
        UIView *rotCard=FMCreateGroupedCard(@[sw1,sw2,sw3],16);
        if(rotCard) [s addArrangedSubview:rotCard];
        [self note:@"「横屏自适应」是总开关：关掉就锁死竖屏。「锁定禁右横屏」禁的是灵动岛朝右的那个横屏（充电口在左、灵动岛在屏幕右侧），LiveContainer 这个方向有 BUG，默认锁定后仅保留竖屏与灵动岛朝左的横屏，按需启用。" in:s];
        [self spacer:s size:14];
        [self section:@"悬浮控件" sub:nil in:s];
        UIView *hideLand=[self switchRowWithTitle:@"横屏时自动隐藏" key:@"hideOrbLandscape" defaultValue:YES tag:36];
        // v1.3.18.12: 「点边缘或侧拉呼出」整套退役——根因是 LC 对 guest 横屏
        // 触摸做假旋转路由（事件直投主窗 guest 内容，绕过 hit-test），热区的
        // 两种载体（独立窗/层内条）在 guest 横屏都不被问询，四轮日志实锤。
        // 隐藏后呼出=转回竖屏，或 LC 底栏的微珠。
        NSMutableArray *hideRows=[NSMutableArray arrayWithObject:hideLand];
        UIView *hideCard=FMCreateGroupedCard(hideRows,16);
        if(hideCard) [s addArrangedSubview:hideCard];
        [self note:@"横屏时隐藏悬浮控件（微珠/侧滑轮盘的把手）。隐藏后想呼出：转回竖屏即可恢复，或用 LC 底栏的微珠。「隐藏微珠」开关已由侧滑轮盘的「停手自动淡化」取代。" in:s];
        [self spacer:s size:10];
        [self settingHapticSlider:s];
        [self spacer:s size:14];
        [self section:@"应用切换" sub:nil in:s];
        UIView *sw4=[self switchRowWithTitle:@"抽屉里最近使用的排前面" key:@"recentAppsFirst" defaultValue:NO tag:20];
        // 启动时自动打开上次退出或使用的页面（若在 LC 主页退出则停留在主页，在子 App 退出则打开子 App）
        UIView *sw7=[self switchRowWithTitle:@"启动上次选择的页面" key:@"autoLaunchLastApp" defaultValue:NO tag:26];
        UIView *sw5=[self switchRowWithTitle:@"切换前二次确认" key:@"confirm" defaultValue:YES tag:2];
        UIView *sw6=[self switchRowWithTitle:@"显示重启按钮" key:@"showRestart" defaultValue:YES tag:3];
        // v1.3.18.25: 「抽屉里最近使用的排前面」只管抽屉列表（recentOpenedAppKeys），
        // 轮盘模式抽屉整个退场，这行没有落点就不显示；切回微珠/系统（LC）再出现。
        // 开关已存的值不动，只是行不画出来。
        NSMutableArray *appSwitchRows=[NSMutableArray array];
        if([self switchGestureIndex]!=2) [appSwitchRows addObject:sw4];
        [appSwitchRows addObject:sw7];
        [appSwitchRows addObject:sw5];
        [appSwitchRows addObject:sw6];
        UIView *appCard=FMCreateGroupedCard(appSwitchRows,16);
        if(appCard) [s addArrangedSubview:appCard];
        // v1.3.1: 手势整组搬到外观分节（日间与夜间下面）了，行为页不再重复。
    } else if([category isEqualToString:@"compatibility"]) {
        [self compatibilityPage:s];
    } else if([category isEqualToString:@"apps"]) {
        [self managePage:s];
        [self spacer:s size:20];
        [self perAppPage:s];
    } else {
        // 1.1.2: the two log-viewer pages went away in 1.1.0, but these rows still
        // pointed at their (deleted) actions, so a tap was an unrecognized selector.
        // The page now offers the same two actions as the home page's 诊断 block.
        [self section:@"诊断日志" sub:@"导出当前运行日志，或清空。" in:s];
        [self addRow:[self rowForTitle:@"导出诊断日志" icon:@"square.and.arrow.up" height:44 action:@selector(exportLogs)] height:44 to:s];
        [self addRow:[self rowForTitle:@"清空日志" icon:@"trash" height:44 action:@selector(clearLogs)] height:44 to:s];
    }
}
// v1.3.2: openDIY/openPerApp/openManage/backToSettings/backToApps 五个转发方法
// 已删除——全库零调用（导航结构 1.1.0 重构后的残留）。
- (UIView *)switchRowWithTitle:(NSString *)title key:(NSString *)key defaultValue:(BOOL)def tag:(NSInteger)tag {
    UIView *row=[UIView new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    [row.heightAnchor constraintEqualToConstant:52].active=YES;
    UILabel *l=[self label:title size:15 weight:UIFontWeightMedium];
    l.translatesAutoresizingMaskIntoConstraints=NO;
    l.adjustsFontSizeToFitWidth=YES;
    l.minimumScaleFactor=.79;
    [row addSubview:l];
    UISwitch *sw=[UISwitch new]; sw.on=BoolPref(key,def); sw.tag=tag;
    if(tag==19) sw.enabled=FMHostUI() && [[LCOrbitCore sharedCore] isModuleEnabled:@"FloatingMenu"];
    sw.translatesAutoresizingMaskIntoConstraints=NO;
    sw.onTintColor=FMSwitchGreen();
    [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    [row addSubview:sw];
    [NSLayoutConstraint activateConstraints:@[
        [l.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [l.trailingAnchor constraintLessThanOrEqualToAnchor:sw.leadingAnchor constant:-10],
        [l.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [sw.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [sw.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
    ]];
    return row;
}
- (UIView *)gestureLegendRow:(NSString *)symbol title:(NSString *)title detail:(NSString *)detail {
    UIView *row=[UIView new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    [row.heightAnchor constraintEqualToConstant:42].active=YES;
    UIImageView *icon=[[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:symbol withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium]]];
    icon.tintColor=FMAccent();
    icon.contentMode=UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:icon];
    UILabel *name=[self label:title size:14 weight:UIFontWeightMedium];
    name.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:name];
    UILabel *desc=[self label:detail size:12 weight:UIFontWeightRegular];
    desc.textColor=FMThemeColor(FMColorSecondary);
    desc.textAlignment=NSTextAlignmentRight;
    desc.translatesAutoresizingMaskIntoConstraints=NO;
    [desc setContentHuggingPriority:250 forAxis:UILayoutConstraintAxisHorizontal];
    [row addSubview:desc];
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:24],
        [icon.heightAnchor constraintEqualToConstant:24],
        [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
        [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [desc.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [desc.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [desc.leadingAnchor constraintGreaterThanOrEqualToAnchor:name.trailingAnchor constant:8]
    ]];
    row.accessibilityLabel=[NSString stringWithFormat:@"%@，%@",title,detail];
    row.accessibilityTraits=UIAccessibilityTraitStaticText;
    return row;
}
// Gesture rows shared by the settings sheet and the navigation category, so
// the two pages can never drift apart again.
// v1.3.1: the section is headed by 切换手势 (three-way, exclusive); what
// follows depends on the choice — nothing for 系统（LC）, the bead's legend
// for 微珠, the full wheel block (with the presentation row when multitask is
// on) for 侧滑轮盘.
- (void)gestureSettingsInStack:(UIStackView *)s {
    [self section:@"切换手势" sub:@"三种互斥，选谁负责切换 App。多任务开关管不管保留任务，跟这里无关，随时可换。" in:s];
    [self switchGestureRow:s];
    NSInteger gesture=[self switchGestureIndex];
    if(gesture==0) {
        [self note:@"多任务开着时微珠不出现，用 LC 自带的后台切换；多任务关着时微珠照常当启动器用。本模式没有子设置。注意：这不是「关闭模块」——横屏、保活、音乐保护等功能照常，长按微珠仍可进设置。" in:s];
        return;
    }
    if(gesture==1) {
        [self section:@"微珠手势" sub:@"原版悬浮珠的全部手势。" in:s];
        NSArray *legend=@[
            @[@"hand.tap",@"轻点",@"打开抽屉栏（应用列表）"],
            @[@"arrow.up.arrow.down",@"上下滑",@"挪微珠，松手贴边"],
            @[@"hand.point.up.left",@"按住不动",@"震一下，松手开设置"]];
        NSMutableArray<UIView *> *legendRows=[NSMutableArray array];
        for(NSArray *item in legend)
            [legendRows addObject:[self gestureLegendRow:item[0] title:item[1] detail:item[2]]];
        UIView *legendCard=FMCreateGroupedCard(legendRows,16);
        if(legendCard) [s addArrangedSubview:legendCard];
        // v1.3.13: 向内快速轻扫 = 打开抽屉（和轻点同结果、更顺手）。默认开；
        // 慢拉/挪位/长按不受影响（速度+位移双阈值判定，见 pan: 的 Ended）。
        [self settingSwitch:s title:@"向内快速轻扫打开抽屉" key:@"orbSwipeOpensDrawer" defaultValue:YES tag:65];
        [self settingValueSlider:s title:@"长按时长" key:@"holdOpenSeconds" min:0.10 max:2.00 def:0.35 tag:46
                             format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.2f 秒",v];}];
        // v1.3.2: 侧边栏调的就是微珠（形态/展开栏/透明度/回弹），所以只有选了
        // 微珠才有这个入口；别的模式下微珠不在，调它没有意义。
        [self spacer:s size:10];
        [self addRow:FMSettingsNavigationRow(@"侧边栏",@"微珠形态、展开栏布局、透明度与回弹动画",nil,nil,self,@selector(openDock)) height:60 to:s];
        return;
    }
    // 侧滑轮盘：屏幕边上的胶囊把手，转盘从把手位置长出来。
    [self section:@"把手手势" sub:@"把手可沿边拖动换位置（高度和左右边记住）。" in:s];
    NSArray *legend=@[
        @[@"hand.tap",@"轻点",@"进后台：多任务开着时出任务卡片/网格（按下面 iPhone/iPad），关着时出应用列表"],
        @[@"arrow.right",@"按住往里拉",@"出转盘，图标铺满整条弧"],
        @[@"hand.point.up.left",@"沿弧滑",@"压着的图标放大，换一个震一下"],
        @[@"hand.tap",@"松手",@"压着图标就打开；没压着就收回"],
        @[@"arrow.left",@"推过黄弧",@"松手回桌面，不震不闪"],
        @[@"arrow.up.arrow.down",@"沿边拖",@"挪把手位置，松手吸边"],
        @[@"gearshape",@"长按",@"进设置"]];
    NSMutableArray *legendRows=[NSMutableArray array];
    for(NSArray *item in legend)
        [legendRows addObject:[self gestureLegendRow:item[0] title:item[1] detail:item[2]]];
    UIView *legendCard=FMCreateGroupedCard(legendRows,16);
    if(legendCard) [s addArrangedSubview:legendCard];
    // v1.3.4: 本分支从 22 行瘦身——把手样式/停手淡化/转盘形状/转盘行为（含
    // 第二圈、向内拉回桌面、显示形式）整组搬进「轮盘设置」子页（微珠侧边栏
    // 同款手风琴），翻不过来的问题在子页里一次展开一组地解决。
    [self settingValueSlider:s title:@"转盘应用数" key:FMHandleKey(self.settingsWindow?:self.window,@"wheelItemCount") min:4 max:8 def:FMHandleFloat(self.settingsWindow?:self.window,@"wheelItemCount",6) tag:39
                       format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 个",v];}];
    [self spacer:s size:10];
    [self addRow:FMSettingsNavigationRow(@"轮盘设置",@"把手样式、停手淡化、转盘形状与第二圈、向内拉回桌面",
        @"slider.horizontal.3",nil,self,@selector(openWheelSettings)) height:60 to:s];
}
// v1.3.4: 轮盘设置子页入口（微珠「侧边栏」入口的同款对应物）。
- (void)openWheelSettings {
    FMWheelSettingsController *controller=[FMWheelSettingsController new];
    [self.settingsNavigation pushViewController:controller animated:YES];
    FMLog(@"settings-open",@"wheel-settings");
}
- (void)settingSwitch:(UIStackView*)s title:(NSString*)title key:(NSString*)key defaultValue:(BOOL)def tag:(NSInteger)tag {
    UIView *row=[self switchRowWithTitle:title key:key defaultValue:def tag:tag];
    UIView *card=FMCreateGroupedCard(@[row],16);
    if(card) [s addArrangedSubview:card];
}
// A switch can only say off or on. The slider keeps that off position at its left
// end, puts the old fixed feel in the middle and lets the right end reach twice
// the intensity. Only the release writes, so dragging does not hammer the config
// file, and the touch that lands the value previews the new strength.
- (void)settingHapticSlider:(UIStackView*)s {
    UIView *row=[UIView new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    [row.heightAnchor constraintEqualToConstant:74].active=YES;
    UILabel *title=[self label:@"触觉反馈" size:15 weight:UIFontWeightMedium];
    title.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:title];
    // Percent sits opposite the title, sharing its baseline so the two sizes line up.
    UILabel *pct=[self label:@"" size:12 weight:UIFontWeightMedium];
    pct.tag=1113;
    pct.textAlignment=NSTextAlignmentRight;
    pct.textColor=FMThemeColor(FMColorSecondary);
    pct.translatesAutoresizingMaskIntoConstraints=NO;
    [pct setContentHuggingPriority:1000 forAxis:UILayoutConstraintAxisHorizontal];
    [pct setContentCompressionResistancePriority:1000 forAxis:UILayoutConstraintAxisHorizontal];
    [row addSubview:pct];
    UISlider *slider=[UISlider new];
    slider.minimumValue=0;slider.maximumValue=1;
    slider.value=HapticStrength();slider.tag=113;
    slider.continuous=YES; // The percent follows the thumb; only touch-up persists.
    slider.tintColor=FMAccent();
    slider.accessibilityLabel=@"触觉反馈强度";
    slider.translatesAutoresizingMaskIntoConstraints=NO;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    // The release is what writes; dragging only updates the percent shown.
    [slider addTarget:self action:@selector(hapticSliderReleased:)
     forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    [row addSubview:slider];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [title.topAnchor constraintEqualToAnchor:row.topAnchor constant:12],
        [pct.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [pct.firstBaselineAnchor constraintEqualToAnchor:title.firstBaselineAnchor],
        [pct.leadingAnchor constraintGreaterThanOrEqualToAnchor:title.trailingAnchor constant:8],
        [slider.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [slider.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [slider.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8]
    ]];
    pct.text=FMHapticPercent(slider.value);
    UIView *card=FMCreateGroupedCard(@[row],16);
    if(card) [s addArrangedSubview:card];
}
- (void)settingSlider:(UIStackView*)s title:(NSString*)title key:(NSString*)key min:(float)min max:(float)max def:(float)def tag:(NSInteger)tag {
    UILabel *l=[self label:title size:14 weight:UIFontWeightMedium];
    [s addArrangedSubview:l];
    UISlider *slider=[UISlider new];slider.minimumValue=min;slider.maximumValue=max;
    slider.value=FloatPref(key,def);slider.tag=tag;
    // One persisted write on release, not each frame (tag 12's preview follows
    // the thumb live in sliderChanged:, the write waits for appAlphaSliderReleased:).
    if(tag==12) slider.continuous=NO;
    slider.tintColor=FMAccent();
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    if(tag==12) [slider addTarget:self action:@selector(appAlphaSliderReleased:)
      forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    [self addRow:slider height:28 to:s];
}
// A slider that shows its value as text. Gesture and keep-alive settings are
// numbers a thumb has to judge, so the row must say what the thumb picked.
- (void)settingValueSlider:(UIStackView*)s title:(NSString*)title key:(NSString*)key
                        min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag
                     format:(NSString *(^)(CGFloat))format {
    UIView *row=[UIView new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    [row.heightAnchor constraintEqualToConstant:64].active=YES;
    UILabel *caption=[self label:title size:14 weight:UIFontWeightMedium];
    caption.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:caption];
    UILabel *value=[self label:format(FloatPref(key,def)) size:12 weight:UIFontWeightMedium];
    value.tag=1200+tag;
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
    slider.continuous=NO; // One write when the thumb lands, not on every frame.
    slider.tintColor=FMAccent();
    [slider addTarget:self action:@selector(valueSliderChanged:) forControlEvents:UIControlEventValueChanged];
    if(tag==39) {
        // The app-count slider shows the live wheel too, so every stop must
        // arrive while the thumb is still down.
        slider.continuous=YES;
        [self attachWheelPreviewToSlider:slider];
    }
    slider.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:slider];
    [NSLayoutConstraint activateConstraints:@[
        [caption.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [caption.topAnchor constraintEqualToAnchor:row.topAnchor constant:10],
        [value.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [value.firstBaselineAnchor constraintEqualToAnchor:caption.firstBaselineAnchor],
        [value.leadingAnchor constraintGreaterThanOrEqualToAnchor:caption.trailingAnchor constant:8],
        [slider.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [slider.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [slider.topAnchor constraintEqualToAnchor:caption.bottomAnchor constant:4]
    ]];
    UIView *card=FMCreateGroupedCard(@[row],16);
    if(card) [s addArrangedSubview:card];
}
- (NSString *)valueSliderTextForTag:(NSInteger)tag value:(CGFloat)value {
    if(tag==29) return [NSString stringWithFormat:@"%.0f 分钟",value];
    // v1.3: the shape sliders all read in points; the bulge names the
    // semicircle ceiling when it gets there.
    if(tag==40) return [NSString stringWithFormat:@"%.0f 点",value];
    if(tag==41) return [NSString stringWithFormat:@"%.0f 点",value];
    if(tag==42) return [self wheelBulgeText:value];
    if(tag==43) return [NSString stringWithFormat:@"离圈 %.0f 点",value];
    if(tag==44) return [self wheelIconSizeText:value];
    // v1.3.1: 把手样式 + 停手自动淡化。
    if(tag==55||tag==56) return [NSString stringWithFormat:@"%.0f 点",value];
    if(tag==57||tag==60) return [NSString stringWithFormat:@"%.0f%%",value*100];
    if(tag==59) return [NSString stringWithFormat:@"%.0f 秒",value];
    if(tag==39) return [NSString stringWithFormat:@"%.0f 个",value];
    // v1.3.4: 第二圈数量（实际下限 = 内圈+2，构建时夹紧）。
    if(tag==62) return [NSString stringWithFormat:@"%.0f 个",value];
    // v1.3.14: 背景浓度（0-60%，显示成百分比）。
    if(tag==66 || tag==67) return [NSString stringWithFormat:@"%.0f%%",value*100];
    if(tag==46) return [NSString stringWithFormat:@"%.2f 秒",value];
    return [NSString stringWithFormat:@"%.0f 点",value];
}
- (NSString *)valueSliderKeyForTag:(NSInteger)tag {
    if(tag==39) return @"wheelItemCount";
    if(tag==40) return @"wheelReach";
    if(tag==41) return @"wheelSpan";
    if(tag==42) return @"wheelBulge";
    if(tag==43) return @"wheelArcGap";
    if(tag==44) return @"wheelIconSize";
    // v1.3.1: 把手样式 + 停手自动淡化。
    if(tag==55) return @"edgeHandleReach";
    if(tag==56) return @"edgeHandleLength";
    if(tag==57) return @"edgeHandleAlpha";
    if(tag==59) return @"edgeHandleFadeDelay";
    if(tag==60) return @"edgeHandleFadedAlpha";
    // v1.3.4: 第二圈数量（轮盘行为分组）。
    if(tag==62) return @"wheelOuterCount";
    // v1.3.14: 背景浓度（压暗/玻璃，0-60%）。
    // v1.3.5 修复前史：66/67 映射其实一直在；真正拖不动是上面的取整归零。
    if(tag==66) return @"wheelDimAlpha";
    if(tag==67) return @"wheelGlassAlpha";
    if(tag==29) return @"keepAliveMinutes";
    if(tag==46) return @"holdOpenSeconds";
    return nil;
}
- (void)valueSliderChanged:(UISlider*)slider {
    NSString *key=[self valueSliderKeyForTag:slider.tag];
    if(!key) return;
    // v1.3.18.2: 把手三滑杆横竖屏分套——落值写当前方向自己的键（竖屏原名，
    // 横屏 land. 前缀），跟手机方向走。v1.3.18.3: 扩到整套轮盘设置
    // （应用数/形状五滑杆/把手三滑杆/淡化两滑杆/第二圈数/背景浓度）。
    if(slider.tag==39||(slider.tag>=40&&slider.tag<=44)||
       slider.tag==55||slider.tag==56||slider.tag==57||
       slider.tag==59||slider.tag==60||slider.tag==62||
       slider.tag==66||slider.tag==67)
        key=FMHandleKey(slider.window?:self.window,key);
    // 1.1.5: the hold-length slider steps in 0.05 s; 1.1.7: keep-alive minutes
    // step in 5; v1.3: the wheel's belly steps in 0.05; v1.3.18.12: the handle's
    // alpha sliders (57/60) and the background strengths (66/67) step in 1%
    //（原 5%，用户要 finer 精度）; the others stay whole points.
    // v1.3.15 修复浓度滑杆拖不动：66/67（0-0.6 范围）此前落进「其余整数」
    // 分支被 round(0.25)=0 归零——每次拖动值瞬间跳回 0。改百分比步进（同
    // 把手透明度），0.18→0.20、0.25→0.25 都落得准。
    CGFloat value=slider.tag==46 ? round(slider.value*20)/20
               :(slider.tag==42 ? round(slider.value*20)/20
               :(slider.tag==57||slider.tag==60 ? round(slider.value*100)/100
               :(slider.tag==66||slider.tag==67 ? round(slider.value*100)/100
               :(slider.tag==29 ? round(slider.value/5)*5 : round(slider.value)))));
    slider.value=value;
    UILabel *text=(UILabel *)[slider.superview viewWithTag:1200+slider.tag];
    text.text=[self valueSliderTextForTag:slider.tag value:value];
    // The wheel sliders are continuous: while the thumb is down only the
    // label and the live wheel follow, and the write waits for release.
    // v1.3: the spread (41) and belly (42) rows drive the same live wheel.
    // v1.3.4: the second-ring count (62) rebuilds the live wheel too — the
    // outer ring's item count is part of what the preview shows.
    // v1.3.15: 浓度滑杆（66/67）不再走轮盘预览——按住时直接把效果纱铺满
    // 当前界面（FMWheelSettingsController 的 alphaSlider 三件套），看到
    // 的就是轮盘展开时背景的真实效果，不弹图标假轮盘。
    if(slider.tag==39 || slider.tag==40 || slider.tag==41 || slider.tag==42
       || slider.tag==43 || slider.tag==44 || slider.tag==62) {
        [self updateWheelPreviewForSlider:slider value:value];
        // Whether the icon size had to be cut depends on the ring and the app
        // count too, so its label is refreshed after any wheel slider moved.
        text.text=[self valueSliderTextForTag:slider.tag value:value];
        UILabel *iconLabel=(UILabel *)[self.settingsScreen viewWithTag:1244];
        UISlider *iconSlider=(UISlider *)[self.settingsScreen viewWithTag:44];
        if(iconLabel && slider.tag!=44 && [iconSlider isKindOfClass:UISlider.class])
            iconLabel.text=[self wheelIconSizeText:round(iconSlider.value)];
        if(slider.tracking) return;
    }
    // v1.3.7: 把手三滑杆（55/56/57）改为连续跟手（驱动轮盘设置页的把手预览）——
    // 拖动中只刷标签不写偏好不拆把手；落值由子页 handleSliderReleased: 在松手时
    // 调回本方法（tracking 已结束）完成，同轮盘滑杆的老模式。
    if((slider.tag==55||slider.tag==56||slider.tag==57) && slider.tracking) return;
    SetPref(key,@(value));
    if(slider.tag==29) [[LCOrbitKeepAlive shared] refreshConfiguration];
    // v1.3.1: 把手样式变了——拆掉旧的，下次 draw 按新样式重建（设置页盖着屏幕，
    // 现在重建看不见，关掉设置页自然生效）。
    if(slider.tag==55||slider.tag==56||slider.tag==57) [self teardownEdgeHandle];
    FMLog(@"gesture-setting",[NSString stringWithFormat:(slider.tag==46?@"%@=%.2f":@"%@=%.1f"),key,value]);
}
- (void)note:(NSString *)text in:(UIStackView *)stack {
    UILabel *description=[self label:text size:12 weight:UIFontWeightRegular];
    description.textColor=FMThemeColor(FMColorSecondary);
    [stack addArrangedSubview:description];
}
- (void)section:(NSString *)title sub:(NSString *)sub in:(UIStackView *)stack {
    UILabel *heading=[self label:title size:13 weight:UIFontWeightSemibold];
    heading.textColor=FMThemeColor(FMColorSecondary);
    [stack addArrangedSubview:heading];
    if(sub.length) [self note:sub in:stack];
}
// v1.3.2: settingsPage: 已删除——唯一调用点是 buildPanel 的 page≠@"apps" 分支，
// 而 page 全库只会是 apps/settings 且 settings 时面板必然关闭，从 1.1.0 起就
// 不可达（注释原话）。音乐保护两开关已搬到行为页活页。

- (void)appearanceModeSegmentChanged:(UISegmentedControl *)control {
    NSInteger mode=control.selectedSegmentIndex;
    if(mode<0 || mode>2) return;
    SetPref(@"appearanceMode",@(mode));
    dispatch_async(dispatch_get_main_queue(), ^{
        UIUserInterfaceStyle style=FMMenuOverride();
        self.overlayView.overrideUserInterfaceStyle=style;
        if(self.settingsWindow) self.settingsWindow.overrideUserInterfaceStyle=style;
        [self draw];
        [self updateSettingsContent];
    });
}
- (void)appearanceModeControl:(UIStackView *)stack {
    // v1.3.2: 三段控件入卡——原先裸行（无底色无圆角）与 behavior 页的卡片
    // 风格不一致，统一卡片化。
    NSArray *titles=@[@"跟随系统",@"日间模式",@"夜间模式"];
    UISegmentedControl *control=[[UISegmentedControl alloc] initWithItems:titles];
    // 它是 holder 的普通 addSubview 子视图（不经过 UIStackView，UIKit 不会自动关
    // autoresizing 翻译），漏了这行就会与下面的 leading/trailing/centerY 约束冲突，
    // 布局退化成"缩在左上角、右侧一大片空白"。
    control.translatesAutoresizingMaskIntoConstraints=NO;
    NSInteger selected=[HostDefaults() integerForKey:Pref(@"appearanceMode")];
    control.selectedSegmentIndex=(selected>=0 && selected<=2)?selected:0;
    control.accessibilityLabel=@"日间与夜间外观模式";
    [control addTarget:self action:@selector(appearanceModeSegmentChanged:) forControlEvents:UIControlEventValueChanged];
    UIView *holder=[UIView new];
    holder.translatesAutoresizingMaskIntoConstraints=NO;
    [holder.heightAnchor constraintEqualToConstant:60].active=YES;
    [holder addSubview:control];
    [NSLayoutConstraint activateConstraints:@[
        [control.leadingAnchor constraintEqualToAnchor:holder.leadingAnchor constant:16],
        [control.trailingAnchor constraintEqualToAnchor:holder.trailingAnchor constant:-16],
        [control.centerYAnchor constraintEqualToAnchor:holder.centerYAnchor]
    ]];
    UIView *card=FMCreateGroupedCard(@[holder],16);
    if(card) [stack addArrangedSubview:card];
    else [self addRow:control height:38 to:stack];
}
// v1.3.18.18 起：换主题色后当页即时跟色 + 把手/微珠即时同步。
// v1.3.18.19 真机实测补三个漏网（.18 后把手和顶栏还是老样子）：
//   ① 把手不重建——drawEdgeHandle 幂等（尺寸没变直接 return），.18 只重画没拆旧，
//      永远撞在守卫上。滑杆 55/56/57 松手是 teardownEdgeHandle 后下次 draw 才重建
//      （这就是"调一下滑杆就同步"的原因），照抄：先拆再画。
//   ② 顶栏不跟色——内嵌模式（guest 里嵌进 overlay 根视图，没有 settingsWindow）
//      原来整条导航主题都不刷；且导航栏背景不在任何页面 VC 的视图树里，
//      现在导航主题无条件重放、换色扫描从窗口/屏幕根整体进。
//   ③ 轮盘设置页的把手预览是自配混合色，换色认亲认不出，按滑杆那套直接重建。
- (void)themeColorChanged:(UIColorWell *)well {
    BOOL dark=well.tag==201;
    NSString *hex=FMHex(well.selectedColor);
    if(!hex) return;
    NSArray *before=FMSettingsPalette();
    SetPref(dark?@"accentDark":@"accentLight",hex);
    NSArray *after=FMSettingsPalette();
    FMApplyNavigationTheme(self.settingsNavigation);
    if(self.settingsWindow) self.settingsWindow.backgroundColor=FMThemeColor(FMColorBackground);
    // 换图层色禁止隐式动画：CALayer 的 borderColor/渐变色直接赋值默认带 0.25s
    // 动画，拖取色器时颜色会拖尾糊掉，关掉后逐帧即刷即见。
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIView *root=self.settingsWindow?(UIView *)self.settingsWindow:self.settingsScreen;
    if(root) FMRefreshSettingsColors(root,before,after);
    for(UIViewController *controller in self.settingsNavigation.viewControllers) {
        if(!controller.isViewLoaded) continue;
        if([controller isKindOfClass:FMWheelSettingsController.class])
            [(FMWheelSettingsController *)controller refreshHandlePreviewWithTag:0 value:-1];
        else if([controller isKindOfClass:FMDockSettingsController.class])
            [[(FMDockSettingsController *)controller preview] reload];
    }
    [CATransaction commit];
    [self refreshOrbPreview];
    if(self.settingsWindow) [self scheduleThemeRedraw];
    else {
        [self teardownEdgeHandle];   // 拆旧把手，draw 才会按新色重建（幂等守卫）
        [self draw];
    }
    FMLog(@"theme-color",[NSString stringWithFormat:@"%@=%@",dark?@"dark":@"light",hex]);
}
// 和 dockSettingsChanged 同款防抖：拖取色器连续触发时 0.12s 合成一帧，不闪不卡。
- (void)scheduleThemeRedraw {
    if(self.themeRedrawScheduled) return;
    self.themeRedrawScheduled=YES;
    __weak typeof(self) weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        FMManager *manager=weakSelf;
        if(!manager) return;
        manager.themeRedrawScheduled=NO;
        // 先拆把手再画——同 ①：不拆旧的，drawEdgeHandle 的幂等守卫直接 return。
        [manager teardownEdgeHandle];
        [manager drawOrb];                 // 微珠/把手同一条链（wheel 模式转 drawEdgeHandle）
        [manager applyOrbUpdateIndicator];
        [manager refreshOrbPreview];
    });
}
- (void)customThemeColorRow:(UIView **)outRow title:(NSString *)title dark:(BOOL)dark {
    // v1.3.2: 行构建抽出来供 diyPage 打包成一张卡（原来自带 13 圆角底色、
    // 与全页卡片风格不一致）。
    UIView *row=[UIView new];
    row.translatesAutoresizingMaskIntoConstraints=NO;
    UILabel *label=[self label:title size:14 weight:UIFontWeightMedium];
    label.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:label];
    UIColorWell *well=[UIColorWell new];
    well.translatesAutoresizingMaskIntoConstraints=NO;
    well.title=title;
    well.tag=dark?201:200;
    well.supportsAlpha=NO;
    well.selectedColor=FMAccentFor(dark);
    [well addTarget:self action:@selector(themeColorChanged:)
      forControlEvents:UIControlEventValueChanged];
    [row addSubview:well];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [well.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [well.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [well.widthAnchor constraintEqualToConstant:64],
        [well.heightAnchor constraintEqualToConstant:42],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:well.leadingAnchor constant:-8]
    ]];
    [row.heightAnchor constraintEqualToConstant:54].active=YES;
    if(outRow) *outRow=row;
}
- (void)diyPage:(UIStackView*)s {
    [self section:@"自定义主题配色"
        sub:@"日间与夜间分别选择颜色，菜单会自动生成配套颜色。" in:s];
    UIView *lightRow=nil,*darkRow=nil;
    [self customThemeColorRow:&lightRow title:@"日间主题色" dark:NO];
    [self customThemeColorRow:&darkRow title:@"夜间主题色" dark:YES];
    // v1.3.2: 两行合一张卡（清透卡片风格与全页统一，替换各自的 13 圆角底色）。
    NSMutableArray<UIView *> *colorRows=[NSMutableArray array];
    if(lightRow) [colorRows addObject:lightRow];
    if(darkRow) [colorRows addObject:darkRow];
    UIView *colorCard=FMCreateGroupedCard(colorRows,16);
    if(colorCard) [s addArrangedSubview:colorCard];
    else {
        if(lightRow) [self addRow:lightRow height:54 to:s];
        if(darkRow) [self addRow:darkRow height:54 to:s];
    }
}
- (void)openDock {
    FMDockSettingsController *controller=[FMDockSettingsController new];
    __weak typeof(self) weakSelf=self;
    controller.dockSettingsChanged=^{
        // The settings page keeps a window of its own, so the bead behind it is
        // redrawn on the next close. Rebuild it now anyway so reopening shows the
        // new shape, size and colours instead of the ones from before the edit.
        // One redraw per burst, not one per control event.
        FMManager *manager=weakSelf;
        if(!manager || manager.settingsDockRedrawScheduled) return;
        manager.settingsDockRedrawScheduled=YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            manager.settingsDockRedrawScheduled=NO;
            [manager drawOrb];
            [manager applyOrbUpdateIndicator];
            [manager refreshOrbPreview];
        });
    };
    [self.settingsNavigation pushViewController:controller animated:YES];
}
// Everything the sidebar page edits, back to its default.
- (void)resetDockSettings {
    for(NSDictionary *option in FMOrbStyleOptions()) SetPref(option[@"key"],option[@"default"]);
    for(NSDictionary *option in FMMenuStyleOptions()) SetPref(option[@"key"],option[@"default"]);
    SetPref(@"orbHandleStyle",@0);SetPref(@"orbScale",@(1.0));
    SetPref(@"idleAlpha",@(.72));SetPref(@"idleFade",@YES);
    SetPref(@"compactMode",@NO);SetPref(@"panelScale",@(1.0));
    SetPref(@"popAnimation",@0);SetPref(@"iconFrame",@NO);SetPref(@"glowLine",@YES);
    SetPref(@"blueBreathingLight",@NO);
    SetPref(@"orbGlowColor",@"#3899FF");
    SetPref(@"roundedTop",@YES);SetPref(@"previewFollowsMode",@YES);
    SetPref(@"glassTint",@(0));SetPref(@"clearGlass",@NO);
}
- (void)managePage:(UIStackView*)stack {
    BOOL hostUI=FMHostUI();
    [self section:@"应用列表" sub:hostUI?
        @"左侧圆圈收藏 · 长按整行排序 · 右侧开关控制离开 LC 自动画中画":
        @"左侧圆圈收藏 · 长按整行排序" in:stack];
    NSArray<NSDictionary*> *apps=[self visibleApps];
    NSArray<NSString *> *pins=[self favorites];
    self.manageRows=[NSMutableArray arrayWithCapacity:apps.count];
    UIStackView *group=[UIStackView new];
    group.axis=UILayoutConstraintAxisVertical;
    group.alignment=UIStackViewAlignmentFill;
    group.distribution=UIStackViewDistributionFill;
    group.spacing=0;
    group.backgroundColor=FMThemeColor(FMColorSurface);
    group.layer.cornerRadius=17;
    // Don't clip a lifted row during the full-row drag gesture.
    group.clipsToBounds=NO;
    [stack addArrangedSubview:group];
    for(NSUInteger i=0;i<apps.count;i++) {
        NSDictionary *app=apps[i];
        UIView *row=[UIView new];
        row.backgroundColor=UIColor.clearColor;
        [row.heightAnchor constraintEqualToConstant:68].active=YES;
        [group addArrangedSubview:row];
        // Selected circular control = favorite. Scoped private/shared identity is
        // handled by the existing pinApp:; v1.3.18.25 起收藏数量不限。
        BOOL favored=[pins containsObject:FMAppKey(app)] || [pins containsObject:app[@"path"]];
        UIButton *selection=[UIButton buttonWithType:UIButtonTypeCustom];
        selection.translatesAutoresizingMaskIntoConstraints=NO;
        UIImageSymbolConfiguration *symConfig=[UIImageSymbolConfiguration
            configurationWithPointSize:22 weight:UIImageSymbolWeightRegular];
        UIColor *iosBlue=[UIColor systemBlueColor];
        UIColor *iosGray;
        if(@available(iOS 13.0, *)) {
            iosGray=[UIColor systemGrayColor];
        } else {
            iosGray=[UIColor colorWithRed:142/255.0 green:142/255.0 blue:147/255.0 alpha:1.0];
        }
        if(favored) {
            selection.tintColor=iosBlue;
            UIImage *img=nil;
            if(@available(iOS 15.0, *)) {
                UIImageSymbolConfiguration *palette=[UIImageSymbolConfiguration
                    configurationWithPaletteColors:@[UIColor.whiteColor, iosBlue]];
                img=[UIImage systemImageNamed:@"checkmark.circle.fill"
                             withConfiguration:[symConfig configurationByApplyingConfiguration:palette]];
            } else {
                img=[[UIImage systemImageNamed:@"checkmark.circle.fill"
                             withConfiguration:symConfig] imageWithTintColor:iosBlue renderingMode:UIImageRenderingModeAlwaysOriginal];
            }
            [selection setImage:[img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]
                       forState:UIControlStateNormal];
        } else {
            selection.tintColor=iosGray;
            UIImage *img=[[UIImage systemImageNamed:@"circle"
                         withConfiguration:symConfig] imageWithTintColor:iosGray renderingMode:UIImageRenderingModeAlwaysOriginal];
            [selection setImage:img forState:UIControlStateNormal];
        }
        selection.accessibilityLabel=[NSString stringWithFormat:@"%@，%@",
            app[@"title"]?:@"App",favored?@"已收藏，点击取消":@"未收藏，点击收藏"];
        selection.accessibilityTraits=UIAccessibilityTraitButton|
            (favored?UIAccessibilityTraitSelected:0);
        objc_setAssociatedObject(selection,@selector(pinApp:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [selection addTarget:self action:@selector(pinApp:) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:selection];
        UIView *icon=[self iconViewForApp:app size:42];
        icon.translatesAutoresizingMaskIntoConstraints=NO;
        icon.userInteractionEnabled=NO;
        [row addSubview:icon];
        UILabel *name=[self label:app[@"title"] size:15 weight:UIFontWeightMedium];
        name.translatesAutoresizingMaskIntoConstraints=NO;
        name.numberOfLines=1;
        name.lineBreakMode=NSLineBreakByTruncatingTail;
        [row addSubview:name];
        [NSLayoutConstraint activateConstraints:@[
            [selection.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:9],
            [selection.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [selection.widthAnchor constraintEqualToConstant:42],
            [selection.heightAnchor constraintEqualToConstant:54],
            [icon.leadingAnchor constraintEqualToAnchor:selection.trailingAnchor constant:5],
            [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:42],
            [icon.heightAnchor constraintEqualToConstant:42],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:11],
            [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [name.trailingAnchor constraintLessThanOrEqualToAnchor:row.trailingAnchor constant:-16]
        ]];
        UILongPressGestureRecognizer *drag=[[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(sortDrag:)];
        drag.minimumPressDuration=.35;
        drag.cancelsTouchesInView=YES;
        [row addGestureRecognizer:drag];
        objc_setAssociatedObject(row,@selector(sortDrag:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        row.accessibilityIdentifier=[@"fm.manage.row." stringByAppendingString:FMAppKey(app)];
        if(i+1<apps.count) {
            UIView *divider=[UIView new];
            divider.translatesAutoresizingMaskIntoConstraints=NO;
            divider.backgroundColor=[FMThemeColor(FMColorBorder) colorWithAlphaComponent:.38];
            [row addSubview:divider];
            [NSLayoutConstraint activateConstraints:@[
                [divider.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
                [divider.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
                [divider.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
                [divider.heightAnchor constraintEqualToConstant:.5]
            ]];
        }
        [self.manageRows addObject:row];
    }
    if(!apps.count) {
        UILabel *empty=[self label:@"暂无可管理的应用" size:14 weight:UIFontWeightRegular];
        empty.textColor=FMThemeColor(FMColorSecondary);
        empty.textAlignment=NSTextAlignmentCenter;
        [self addRow:empty height:64 to:group];
    }
    NSArray<NSString *> *missing=[self unavailableFavorites];
    if(missing.count) {
        [self spacer:stack size:12];
        [self section:@"未显示的收藏"
            sub:@"以下收藏未出现在当前应用列表中，仍保留原标识。轻触可取消收藏并释放名额。" in:stack];
        for(NSString *key in missing) {
            UIView *row=[self rowForTitle:key icon:@"star.slash" height:54 action:@selector(removeFavorite:)];
            row.accessibilityLabel=[@"取消收藏 " stringByAppendingString:key];
            objc_setAssociatedObject(row,@selector(removeFavorite:),key,OBJC_ASSOCIATION_COPY_NONATOMIC);
            [self addRow:row height:54 to:stack];
        }
    }
}

- (void)compatibilityPage:(UIStackView *)stack {
    [self section:@"应用兼容性" sub:@"默认：完整窗口由 App 自行避让；UIKit：实验性同步宿主安全区，不压缩 App 画面；物理：将窗口避开顶部，可能压缩部分内容。部分 App 需关闭任务后重启。" in:stack];
    [self spacer:stack size:10];

    // Settings is a one-off screen, not the drawer's hot path; keep the
    // uncached scan so the switches never render a stale inventory.
    NSArray<NSDictionary *> *apps=InstalledApps();
    NSMutableArray<UIView *> *rows=[NSMutableArray arrayWithCapacity:apps.count];
    for(NSDictionary *app in apps) {
        // LC's scene bundleId is the relative installation path, not CFBundleIdentifier.
        NSString *bundle=app[@"path"];
        NSString *title=app[@"title"]?:bundle?:@"App";
        UIView *row=[UIView new];
        UIView *icon=[self iconViewForApp:app size:42];
        icon.translatesAutoresizingMaskIntoConstraints=NO;
        icon.userInteractionEnabled=NO;
        [row addSubview:icon];
        UILabel *name=[self label:title size:15 weight:UIFontWeightMedium];
        name.translatesAutoresizingMaskIntoConstraints=NO;
        name.numberOfLines=1;
        name.lineBreakMode=NSLineBreakByTruncatingTail;
        [row addSubview:name];
        UISegmentedControl *mode=[[UISegmentedControl alloc] initWithItems:@[@"默认",@"UIKit",@"物理"]];
        mode.translatesAutoresizingMaskIntoConstraints=NO;
        mode.selectedSegmentIndex=[LCOrbitMultitask topInsetModeForBundle:bundle];
        mode.enabled=bundle.length>0;
        mode.accessibilityLabel=[title stringByAppendingString:@"，顶部安全区模式"];
        [mode setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        objc_setAssociatedObject(mode,@selector(guestTopInsetModeChanged:),bundle,OBJC_ASSOCIATION_COPY_NONATOMIC);
        [mode addTarget:self action:@selector(guestTopInsetModeChanged:) forControlEvents:UIControlEventValueChanged];
        [row addSubview:mode];
        [NSLayoutConstraint activateConstraints:@[
            [row.heightAnchor constraintEqualToConstant:68],
            [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:15],
            [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:42],
            [icon.heightAnchor constraintEqualToConstant:42],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:11],
            [name.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [name.trailingAnchor constraintLessThanOrEqualToAnchor:mode.leadingAnchor constant:-8],
            [mode.widthAnchor constraintEqualToConstant:174],
            [mode.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
            [mode.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
        ]];
        [rows addObject:row];
    }
    UIView *card=FMCreateGroupedCard(rows,68);
    if(card) [stack addArrangedSubview:card];
    if(!apps.count) [self note:@"暂无已安装的应用" in:stack];
}
- (void)guestTopInsetModeChanged:(UISegmentedControl *)control {
    NSString *bundle=objc_getAssociatedObject(control,@selector(guestTopInsetModeChanged:));
    if(bundle.length) [LCOrbitMultitask setTopInsetMode:control.selectedSegmentIndex forBundle:bundle];
}

- (void)perAppPage:(UIStackView*)s {
    [self section:FMHostUI()?@"LC 主界面独立设置":@"当前 App 独立设置" sub:GuestID() in:s];
    [self settingSwitch:s title:@"启用独立设置" key:[@"override." stringByAppendingString:GuestID()] defaultValue:NO tag:7];
    [self spacer:s size:4];
    [self section:@"外观与位置" sub:nil in:s];
    [self settingSlider:s title:@"当前 App 微珠透明度" key:[@"appAlpha." stringByAppendingString:GuestID()] min:.20 max:1 def:FloatPref(@"idleAlpha",.72) tag:12];
    [self settingSwitch:s title:@"双击展开（游戏防误触）" key:[@"doubleTap." stringByAppendingString:GuestID()] defaultValue:NO tag:8];
    [self spacer:s size:4];
    [self section:@"单任务切换行为" sub:nil in:s];
    [self settingSwitch:s title:@"当前 App 切换前确认" key:AppPref() defaultValue:BoolPref(@"confirm",YES) tag:4];

}
// v1.3.1: 「切换手势」三选一停在哪儿：0 系统（LC）、1 微珠、2 侧滑轮盘。
// 键 switchGesture 是模块自己的共享偏好，游客里也能读；没存过时从老的
// 「多任务切换模式」一次性迁过来（系统→系统（LC），微珠/自适应→微珠），
// 顺手把 LC 侧的自适应关掉，之后就只认新键。
- (NSInteger)switchGestureIndex {
    id saved=[HostDefaults() objectForKey:Pref(@"switchGesture")];
    NSInteger index;
    if([saved isKindOfClass:NSNumber.class]) {
        index=[saved integerValue];
        if(index<0 || index>2) index=1;
    } else {
        // v1.3 一次性迁移：老「多任务切换模式」→ 新三选一。系统→系统（LC），
        // 微珠/自适应→微珠。
        index=[LCOrbitMultitask usesSystemMenu]?0:1;
        SetPref(@"switchGesture",@(index));
    }
    // v1.3.1 布线（一次性、幂等）：后台（任务卡片/网格）是轮盘的——只有侧滑轮盘
    // 模式开「自适应切换器」（轻点把手进后台）；微珠模式关掉它，微珠轻点打开的
    // 是抽屉栏（应用列表）；系统（LC）走 LC 自己的菜单。
    if(!BoolPref(@"switchGestureWired2",NO)) {
        SetPref(@"switchGestureWired2",@YES);
        if(FMHostUI()) {
            if(index==0) {
                [LCOrbitMultitask setUseSystemMenu:YES error:NULL];
                [LCOrbitMultitask setUseAdaptiveSwitcher:NO error:NULL];
            } else if(index==1) {
                [LCOrbitMultitask setUseSystemMenu:NO error:NULL];
                [LCOrbitMultitask setUseAdaptiveSwitcher:NO error:NULL];
            } else {
                [LCOrbitMultitask setUseSystemMenu:NO error:NULL];
                [LCOrbitMultitask setUseAdaptiveSwitcher:YES error:NULL];
            }
        }
    }
    return index;
}
- (void)switchGestureRow:(UIStackView *)s {
    UISegmentedControl *segment=[[UISegmentedControl alloc] initWithItems:@[@"系统（LC）",@"微珠",@"侧滑轮盘"]];
    segment.selectedSegmentIndex=[self switchGestureIndex];
    // 「系统（LC）」要写 LC 本体的多任务菜单，只有 LC 主界面能选；游客里灰掉。
    [segment setEnabled:FMHostUI() forSegmentAtIndex:0];
    segment.accessibilityLabel=@"切换手势：系统 LC、微珠或侧滑轮盘";
    [segment addTarget:self action:@selector(switchGestureChanged:) forControlEvents:UIControlEventValueChanged];
    [self addRow:segment height:38 to:s];
}
// 分段拨到哪：
//   0 系统（LC）→ 微珠/把手退场；LC 多任务菜单 = 系统（多任务开着时微珠不出现）
//   1 微珠      → 原版微珠（向内滑出转盘已删）；LC 多任务菜单 = 微珠
//   2 侧滑轮盘  → 微珠退场，屏幕上只有边缘把手；LC 多任务菜单也必须是微珠，
//                 否则多任务一开 LC 就把悬浮层整个藏掉，把手跟着没了。
- (void)switchGestureChanged:(UISegmentedControl *)segment {
    NSInteger choice=segment.selectedSegmentIndex;
    if(choice<0 || choice>2) return;
    if(choice==1 || choice==2) {
        // 微珠/侧滑轮盘：多任务菜单从「系统」切走（它会让悬浮层消失）。
        // 后台（任务卡片/网格）是轮盘的：只有侧滑轮盘开「自适应切换器」
        // （轻点把手进后台）；微珠模式关掉它，微珠轻点打开的是抽屉栏。
        NSError *error=nil;
        if(FMHostUI()) {
            BOOL wantAdaptive=(choice==2);
            if(([LCOrbitMultitask usesSystemMenu] && ![LCOrbitMultitask setUseSystemMenu:NO error:&error])
               || ([LCOrbitMultitask usesAdaptiveSwitcher]!=wantAdaptive
                   && ![LCOrbitMultitask setUseAdaptiveSwitcher:wantAdaptive error:&error])) {
                segment.selectedSegmentIndex=[self switchGestureIndex];
                [self showMessage:@"无法切换手势" details:error.localizedDescription?:@"当前 LC 不支持此功能。"];
                return;
            }
        }
    } else {
        NSError *error=nil;
        if(FMHostUI()) {
            if((![LCOrbitMultitask usesSystemMenu] && ![LCOrbitMultitask setUseSystemMenu:YES error:&error])
               || ([LCOrbitMultitask usesAdaptiveSwitcher] && ![LCOrbitMultitask setUseAdaptiveSwitcher:NO error:&error])) {
                // 没切成系统菜单：分段如实弹回。
                segment.selectedSegmentIndex=[self switchGestureIndex];
                [self showMessage:@"无法切到系统（LC）" details:error.localizedDescription?:@"当前 LC 不支持此功能。"];
                return;
            }
        }
    }
    SetPref(@"switchGesture",@(choice));
    FMLog(@"switch-gesture",[NSString stringWithFormat:@"gesture=%@",choice==2?@"edge-wheel":(choice==0?@"lc-system":@"bead")]);
    // 页面按新手势重建（图例、滑杆整组换），微珠/把手在设置页关掉时由 draw 换。
    [self refreshUI];
}
- (void)multitaskPresentationChanged:(UISegmentedControl *)control {
    NSError *error=nil;NSInteger presentation=control.selectedSegmentIndex==1?1:0;
    if(![LCOrbitMultitask setTaskSwitcherPresentation:presentation error:&error]) {
        control.selectedSegmentIndex=[LCOrbitMultitask taskSwitcherPresentation];
        [self showMessage:@"无法切换任务呈现方式" details:error.localizedDescription?:@"当前 LC 宿主暂不支持此模式。"];
    } else {
        FMLog(@"multitask-presentation",presentation==1?@"ipad":@"iphone");
        [self refreshUI];
    }
}
- (void)switchChanged:(UISwitch*)sw {
    if(sw.tag==19) {
        NSError *error=nil;
        if(![LCOrbitMultitask setEnabled:sw.isOn error:&error]) {
            sw.on=[LCOrbitMultitask isEnabled];
            [self showMessage:@"无法调整多任务" details:error.localizedDescription];
        }
        [self refreshUI];return;
    }
    NSString *key=nil;
    switch(sw.tag) {
        // v1.3.2: case 1（haptic，已由触觉滑杆 tag 113 接管）与 case 27
        // （adaptiveActivePreviewOnly，全库无 tag:27 开关）两个死分支已删。
        case 2:key=@"confirm";break;
        case 3:key=@"showRestart";break;
        case 7:key=[@"override." stringByAppendingString:GuestID()];break;
        case 8:key=[@"doubleTap." stringByAppendingString:GuestID()];break;
        case 20:key=@"recentAppsFirst";break;
        case 22:key=@"unlockOrientation";break;
        case 23:key=@"keepScreenAwake";break;
        case 24:key=@"lockBanRightLandscape";break;
        case 26:key=@"autoLaunchLastApp";break;
        case 28:key=@"keepAliveEnabled";break;
        case 41:key=@"audioGuardEnabled";break;
        case 42:key=@"audioSceneGuardEnabled";break;
        case 36:key=@"hideOrbLandscape";break;
        // v1.3.18.12: 「点边缘或侧拉呼出」（37）与「呼出后无操作自动再隐藏」
        // （68）退役，开关行与分支一并删除。
        case 45:key=@"wheelDirectHome";break;
        case 58:key=@"edgeHandleAutoFade";break;
        // v1.3.4: 第二圈（轮盘行为分组，见 FMWheelSettingsController）。
        case 61:key=@"wheelOuterEnabled";break;
        // v1.3.13: 轮盘背景效果 A/B（可叠加；选定后删另一个）。
        case 63:key=@"wheelDimBackground";break;
        case 64:key=@"wheelGlassBackground";break;
        // v1.3.13: 微珠向内快速轻扫 = 打开抽屉（与点按同结果，更快的手势）。
        case 65:key=@"orbSwipeOpensDrawer";break;
        case 4:key=AppPref();break;
        default:return;
    }
    // v1.3.18.3: 轮盘行为/淡化开关横竖屏分套——写当前方向自己的键。
    if(sw.tag==45||sw.tag==58||sw.tag==61||sw.tag==63||sw.tag==64)
        key=FMHandleKey(sw.window?:self.window,key);
    SetPref(key,@(sw.isOn));
    if(sw.tag==28) {
        [[LCOrbitKeepAlive shared] refreshConfiguration];
        FMLog(@"keep-alive",sw.isOn?@"on":@"off");
        // The 保活时长 row exists only while keep-alive is on: rebuild the page
        // in place (scroll position is kept) so the row appears or leaves now.
        [self updateSettingsContent];
    }
    if(sw.tag==36) {
        [self draw];
        // 原地重建本页（同保活 tag 28 的链路，保留滚动位置）。
        [self updateSettingsContent];
    }
    if(sw.tag==58) {
        FMLog(@"edge-wheel",sw.isOn?@"auto-fade on":@"auto-fade off");
        // v1.3.12: 停手多久/淡化透明度两行只在开关开着时存在——轮盘设置
        // 子页现在自己监听开关原地重建（见 pageSwitchChanged:），这里不再
        // 触发跨页全局重建（updateSettingsContent 重建整个导航栈，是
        // 1.3.6 第二圈开关闪退的链路；关掉它，全局只留日志）。
    }
    if(sw.tag==45) FMLog(@"wheel-direct-home",sw.isOn?@"on":@"off");
    // v1.3.4: 第二圈开关——数量行跟着出现/消失：轮盘设置子页自己原地重建
    // （pageSwitchChanged: 保留了展开的分组），这里只写偏好和日志。
    // v1.3.12 修复闪退：去掉 updateSettingsContent 跨页重建——旧链路里
    // 全局重建重进本页时数组/视图生命周期交错，是闪退主因。
    if(sw.tag==61) {
        FMLog(@"edge-wheel",sw.isOn?@"second-ring on":@"second-ring off");
    }
    if(sw.tag==24) {
        FMLog(@"lock-ban-right-landscape",sw.isOn?@"on":@"off");
    }
    if(sw.tag==26) {
        FMLog(@"auto-launch-last-app",sw.isOn?@"on":@"off");
    }
    if(sw.tag==27) {
        FMLog(@"adaptive-active-preview-only",sw.isOn?@"on":@"off");
    }
    if(sw.tag==23) {
        [self syncScreenAwakeState];
        FMLog(@"keep-screen-awake",sw.isOn?@"on":@"off");
    }
    if(sw.tag==20) {
        if(sw.isOn) { self.appsScrollOffset=0; [self rememberCurrentApp]; }
        FMLog(@"recent-apps-first",sw.isOn?@"on":@"off");
    }
    if(sw.tag==3||sw.tag==7||sw.tag==8) [self draw];
}
// The per-app bead opacity slider.
- (void)sliderChanged:(UISlider*)slider {
    if(slider.tag==113) {
        // Follow the thumb so the percent tracks it, but leave the write to release.
        CGFloat strength=round(Clamp(slider.value,0,1)*20)/20; // 5% steps keep the middle a real midpoint
        ((UILabel *)[slider.superview viewWithTag:1113]).text=FMHapticPercent(strength);
        return;
    }
    if(slider.tag!=12) return;
    // v1.3.2: 拖动中只实时预览（不写偏好、不刷新整个预览视图），落手才持久化。
    // 旧实现每帧 SetPref 写 UserDefaults + refreshOrbPreview 重建预览，与触觉
    // 滑杆「只在 release 写」的策略相悖。
    CGFloat alpha=Clamp(slider.value,.20,1);
    self.orb.alpha=alpha;
    return;
}
// The per-app opacity slider's thumb has landed: persist and refresh the preview once.
- (void)appAlphaSliderReleased:(UISlider*)slider {
    if(slider.tag!=12) return;
    CGFloat alpha=Clamp(slider.value,.20,1);
    slider.value=alpha;
    SetPref([@"appAlpha." stringByAppendingString:GuestID()],@(alpha));
    [self refreshOrbPreview];
    FMLog(@"per-app-setting",[NSString stringWithFormat:@"appAlpha=%.2f",alpha]);
}
// Settle the haptic strength slider: snap to the 5% grid, store it, preview it.
- (void)hapticSliderReleased:(UISlider*)slider {
    CGFloat strength=round(Clamp(slider.value,0,1)*20)/20;
    slider.value=strength;
    ((UILabel *)[slider.superview viewWithTag:1113]).text=FMHapticPercent(strength);
    FMStagePreference(@"hapticStrength",@(strength));
    // The boolean is what older builds read. Keep it in step with the slider.
    SetPref(@"haptic",@(strength>0));
    FMCommitStagedPreferences();
    FMHaptic(UIImpactFeedbackStyleLight,.40);
}
- (void)exportLogs {
    FMLog(@"diagnostics-export",@"user-requested");
    NSData *content=[LCOrbitLog dataForKind:@"runtime"];
    NSString *out=[NSTemporaryDirectory() stringByAppendingPathComponent:@"LCOrbit-Runtime.json"];
    if(![content writeToFile:out atomically:YES]) {
        [self showMessage:@"导出失败" details:@"无法准备诊断文件"];
        return;
    }
    UIViewController *presenter=self.settingsNavigation.topViewController ?: self.window.rootViewController;
    if(presenter.presentedViewController) return;
    UIActivityViewController *share=[[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:out]] applicationActivities:nil];
    UIPopoverPresentationController *popover=share.popoverPresentationController;
    if(popover) {
        popover.sourceView=presenter.view;
        popover.sourceRect=CGRectMake(CGRectGetMidX(presenter.view.bounds), 80, 1, 1);
    }
    [presenter presentViewController:share animated:YES completion:nil];
}
- (void)clearLogs {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"清空诊断日志？"
        message:@"只会清除悬浮菜单日志，不影响 App 或设置。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [LCOrbitLog clearKind:@"runtime"];
    }]];
    UIViewController *presenter=self.settingsNavigation.topViewController ?: self.window.rootViewController;
    if(!presenter.presentedViewController)
        [presenter presentViewController:alert animated:YES completion:nil];
}
- (void)appendResetStyleRow:(UIStackView *)stack {
    [self appendResetRow:stack title:@"恢复默认设置" action:@selector(resetStyle)];
}
- (void)appendResetRow:(UIStackView *)stack title:(NSString *)title action:(SEL)action {
    UIView *row=[UIView new];
    row.backgroundColor=FMThemeColor(FMColorSurface);
    row.layer.cornerRadius=14;
    UIControl *button=[UIControl new];
    button.translatesAutoresizingMaskIntoConstraints=NO;
    [row addSubview:button];
    
    UIView *badge=[UIView new];
    badge.translatesAutoresizingMaskIntoConstraints=NO;
    badge.layer.cornerRadius=8;
    badge.layer.masksToBounds=YES;
    // v1.3.2: 与下方文字同用 systemRed（原硬编码 RGB 在暗色下与文字红不一致）。
    badge.backgroundColor=UIColor.systemRedColor;
    [button addSubview:badge];
    
    UIImageSymbolConfiguration *config=[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
    UIImage *baseImg=[UIImage systemImageNamed:@"arrow.counterclockwise" withConfiguration:config] ?: [UIImage systemImageNamed:@"arrow.counterclockwise"];
    UIImageView *symbol=[[UIImageView alloc] initWithImage:
        [baseImg imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
    symbol.translatesAutoresizingMaskIntoConstraints=NO;
    symbol.tintColor=UIColor.whiteColor;
    symbol.contentMode=UIViewContentModeScaleAspectFit;
    [badge addSubview:symbol];
    
    UILabel *label=[self label:title size:15.5 weight:UIFontWeightSemibold];
    label.textColor=UIColor.systemRedColor;
    label.translatesAutoresizingMaskIntoConstraints=NO;
    [button addSubview:label];
    
    [NSLayoutConstraint activateConstraints:@[
        [button.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [button.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [button.topAnchor constraintEqualToAnchor:row.topAnchor],
        [button.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
        [badge.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:14],
        [badge.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [badge.widthAnchor constraintEqualToConstant:32],
        [badge.heightAnchor constraintEqualToConstant:32],
        [symbol.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
        [symbol.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
        [symbol.widthAnchor constraintEqualToConstant:19],
        [symbol.heightAnchor constraintEqualToConstant:19],
        [label.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:12],
        [label.centerYAnchor constraintEqualToAnchor:button.centerYAnchor]
    ]];
    button.accessibilityLabel=title;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self addRow:row height:60 to:stack];
}
- (void)resetStyle {
    UIViewController *top=self.settingsNavigation.topViewController?:self.settingsWindow.rootViewController;
    if(top.presentedViewController) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"恢复所有默认设置？"
        message:@"悬浮微珠、展开栏布局、透明度、主题配色及基础交互等所有设置都会恢复为初始默认值。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf=self;
    [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf performResetAllSettings];
    }]];
    if(top) {
        [top presentViewController:alert animated:YES completion:nil];
    } else {
        [self performResetAllSettings];
    }
}
- (void)performResetAllSettings {
    [self resetDockSettings];
    SetPref(@"showRestart",@YES);
    SetPref(@"haptic",@YES);
    FMStagePreference(@"hapticStrength",@(.5));
    FMCommitStagedPreferences();
    SetPref(@"recentAppsFirst",@NO);
    SetPref(@"appearanceMode",@(0));
    SetPref(@"unlockOrientation",@YES);
    SetPref(@"lockBanRightLandscape",@YES);
    for(NSString *key in @[@"accentLight",@"accentDark",@"theme",@"preferDarkIcons",@"orbWidth"]) {
        [HostDefaults() removeObjectForKey:Pref(key)];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIUserInterfaceStyle skin=FMMenuOverride();
        self.overlayView.overrideUserInterfaceStyle=skin;
        if(self.settingsWindow) self.settingsWindow.overrideUserInterfaceStyle=skin;
        [self refreshUI];
    });
}

@end

