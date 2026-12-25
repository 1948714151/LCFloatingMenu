// ---------------------------------------------------------------------------
// FMInternal.h — 微珠模块内部头：FMManager 的类扩展（实例变量 + 全部方法声明）、
// 设置页控制器接口。所有 FMManager+*.m 分类与控制器文件都只 import 这一个头。
// 文件地图：
//   - LCFloatingMenu.m（核心：安装/生命周期/绘制入口/刷新/提示）
//   - FMManager+Orb.m（水滴把手：绘制、玻璃、边缘热区、淡入淡出）
//   - FMManager+Gesture.m（手势：拖动、水滴拉出、面板拖拽、长按滚动选择、排序）
//   - FMManager+Panel.m（抽屉：展开/收起动画、形变、面板构建）
//   - FMManager+Apps.m（应用：列表、收藏、隐藏、启动/切换/关闭任务）
//   - FMManager+Settings.m（设置页：行为/外观/多任务/兼容/重置/日志导出）
//   - FMManager+Wheel.m（转盘：条目、预览、尺寸设置）
//   - FMManager+UI.m（通用行/标签/堆叠工厂）
//   - FMKit.h / FMKit.m：共享 C 助手；FMSystemHooks.m：系统钩子；
//   - FMSettingsRoot.m / FMSettingsSection.m：设置首页与分页；
//   - FMSettingsComponents.m：设置页共用滚动容器、子视图查找、手风琴基类；
//   - FMDockPreview.m / FMDockSettings.m：侧栏（dock）预览与设置页；
//   - LCFloatingMenuModule.m：注册到 LCOrbit 的模块入口。
#import "FMKit.h"

// 把手命中区尺寸（点，含透明抓取边距）：把手本体和横屏呼出热区窗共用，
// 两者必须同形同位（v1.3.18.9 起热区不再是整条竖边）。可视部分就是微珠
// 本珠——同一套画法、同一个尺寸。
extern const CGFloat FMEdgeHandleHitWidth;
extern const CGFloat FMEdgeHandleHitHeight;

// 轮盘滑杆的 tag。这些值会在设置页、设置子页和预览分发之间传递，集中定义
// 后新增滑杆或调整一个范围时不必在三处同步一串魔法数字。
typedef NS_ENUM(NSInteger, FMWheelSliderTag) {
    FMWheelSliderTagItemCount = 39,
    FMWheelSliderTagReach = 40,
    FMWheelSliderTagSpan = 41,
    FMWheelSliderTagBulge = 42,
    FMWheelSliderTagArcGap = 43,
    FMWheelSliderTagIconSize = 44,
    FMWheelSliderTagOuterCount = 62,
};

static inline BOOL FMIsWheelSliderTag(NSInteger tag) {
    return tag == FMWheelSliderTagItemCount ||
           (tag >= FMWheelSliderTagReach && tag <= FMWheelSliderTagIconSize) ||
           tag == FMWheelSliderTagOuterCount;
}

UIScrollView *FMSettingsAddScrollView(UIViewController *owner);
UIView *FMFirstSubviewOfClass(UIView *view, Class cls);

// 侧边栏和轮盘设置页共用的手风琴：分组行、展开状态、行的增删与动画。
@interface FMSettingsAccordionController : UIViewController
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIStackView *stack;
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *bodyRows;
@property(nonatomic,strong) NSMutableArray<UIStackView *> *groupStacks;
@property(nonatomic,strong) NSMutableArray<UIImageView *> *chevrons;
@property(nonatomic,strong) NSMutableArray<UIControl *> *headers;
@property(nonatomic,assign) NSInteger openGroup;
- (void)prepareAccordion;
- (UIControl *)accordionHeaderForGroup:(NSInteger)group titles:(NSArray<NSString *> *)titles
                               symbols:(NSArray<NSString *> *)symbols;
- (void)applyVisibilityAnimated:(BOOL)animated;
- (void)headerTapped:(UIControl *)header;
// 两页的差异由子类覆盖这些钩子，主流程只保留一份。
- (void)accordionWillApplyVisibility;
- (void)accordionDidApplyVisibility;
- (BOOL)accordionShowsEntry:(NSDictionary *)entry;
- (void)accordionDidChangeOpenGroup:(NSInteger)group opening:(BOOL)opening;
@end

// ---------------------------------------------------------------------------
// 设置页控制器接口（原 LCFloatingMenu.m 内部声明）
@interface FMSettingsRootController : UIViewController <UIDocumentPickerDelegate>
@property(nonatomic,strong) UIScrollView *contentScroll;
@property(nonatomic,assign) BOOL isImportingConfig;
- (void)rebuild;
@end
@interface FMSettingsSectionController : UIViewController
@property(nonatomic,copy) NSString *sectionKey;
@property(nonatomic,strong) UIScrollView *contentScroll;
- (instancetype)initWithSection:(NSString *)key;
- (void)rebuild;
@end
// The sidebar page: the bead, the drawer and the pop-in, with a preview.
@interface FMDockSettingsController : FMSettingsAccordionController
- (void)rebuild;
// Fires after any sidebar preference changes so the live bead and drawer pick it up
// without forcing the user to close and reopen the settings page.
@property(nonatomic,copy) void (^dockSettingsChanged)(void);
- (void)commitStagedSlider;
@end
// v1.3.4: the wheel's own page — a live wheel preview pinned on top and the
// wheel's groups (handle / fade / shape / behavior) in an accordion, one open
// at a time. Same pattern as the sidebar page above.
@interface FMWheelSettingsController : FMSettingsAccordionController
- (void)rebuild;
// v1.3.18.19: 主题色换色后把手预览即时重建（原只在滑杆回调里用，换色同步也要调）。
- (void)refreshHandlePreviewWithTag:(NSInteger)tag value:(CGFloat)value;
@end

// ---------------------------------------------------------------------------
// FMManager 公开接口（原 LCFloatingMenu.m 1925-2035 行）
@interface FMManager : NSObject <UIScrollViewDelegate,UIGestureRecognizerDelegate>
@property(nonatomic,strong) UIWindow *window;
@property(nonatomic,strong) UIView *overlayView;
@property(nonatomic,strong) LCOrbitContext *orbitContext;
@property(nonatomic,strong) UIButton *orb;
@property(nonatomic,strong) UIView *panel;
@property(nonatomic,assign) CGFloat panelContentScale;
@property(nonatomic,assign) CGFloat panelFooterHeight;
@property(nonatomic,assign) BOOL panelShowsHeader;
@property(nonatomic,strong) UIView *dismissLayer;
@property(nonatomic,strong) NSMutableArray<UIView*> *manageRows;
@property(nonatomic,weak) UIScrollView *appsScroll;
@property(nonatomic,weak) UIView *appsHeaderGlass;
@property(nonatomic,copy) NSArray<UIView *> *appsHeaderTiles;
@property(nonatomic,assign) BOOL appsScrollRestorePending;
@property(nonatomic,assign) BOOL appsRefreshScheduled;
@property(nonatomic,assign) BOOL inventoryRefreshPending;
@property(nonatomic,assign) NSUInteger morphGeneration;
@property(nonatomic,assign) NSUInteger launchGeneration;
- (void)toggle;
- (void)toggleMenu:(BOOL)forceMenu;
- (void)openSettingsPresented;
- (void)closePresentedSettings;
@property(nonatomic,assign) BOOL launchPending;
@property(nonatomic,assign) BOOL launchMultitaskMode;
@property(nonatomic,assign) BOOL launchSystemMenuMode;
@property(nonatomic,strong) UIView *settingsScreen;
@property(nonatomic,assign) BOOL settingsDockRedrawScheduled;
@property(nonatomic,assign) BOOL themeRedrawScheduled;
@property(nonatomic,strong) UIWindow *settingsWindow;
@property(nonatomic,strong) UIView *orbPreviewHost;
@property(nonatomic,weak) UIView *dimensionsPreview;
@property(nonatomic,strong) UINavigationController *settingsNavigation;
@property(nonatomic,weak) UIWindow *previousKeyWindow;
@property(nonatomic,assign) UIUserInterfaceStyle lastSystemStyle;
@property(nonatomic,assign) UIUserInterfaceStyle lastMenuStyle;
@property(nonatomic,weak) UIWindowScene *appearanceScene;
@property(nonatomic,strong) id appearanceRegistration;
@property(nonatomic,assign) BOOL appearanceRefreshPending;
@property(nonatomic,assign) BOOL appearancePollScheduled;
@property(nonatomic,assign) NSUInteger appearancePollGeneration;
@property(nonatomic,assign) CGFloat appsScrollOffset;
@property(nonatomic,assign) CGFloat orbY;
@property(nonatomic,assign) BOOL left;
@property(nonatomic,assign) BOOL isOpen;
@property(nonatomic,strong) NSTimer *orbFadeTimer;
@property(nonatomic,assign) BOOL orbFaded;
@property(nonatomic,assign) CGFloat orbNormalAlpha;
@property(nonatomic,strong) id screenTouchObserver;
@property(nonatomic,weak) UIView *orbUpdateLine;
@property(nonatomic,copy) NSString *page;
@property(nonatomic,strong) NSArray<NSDictionary*> *apps;
// visibleApps sorts a copy on every call and one drawer build calls it seven
// times. Remember the last result until the inventory or the order changes.
+ (instancetype)shared;
- (void)installIfPossible;
- (void)applyOrbUpdateIndicator;
- (void)draw;
- (void)refreshSystemAppearance;
- (void)scheduleAppearanceCheck;
- (void)cancelAppearanceCheck;
- (void)detachFromScene;
- (void)observeAppearanceInScene:(UIWindowScene *)scene;
- (void)queueAppearanceRefresh;
- (void)refreshUI;
- (void)refreshAppsContent;
- (void)requestAppsRefresh;
- (void)refreshInventoryInBackground;
- (BOOL)usesAdaptiveDrawer;
- (BOOL)presentAdaptiveDrawer;
- (void)persistAppsScroll;
- (void)loadAppsScroll;
- (void)rememberCurrentApp;
- (NSArray<NSDictionary *> *)orderedAppsForMenu;
- (void)closeSettings;
- (void)populateSettingsCategory:(NSString *)category stack:(UIStackView *)stack;
- (void)compatibilityPage:(UIStackView *)stack;
- (void)updateSettingsContent;
- (void)appendResetStyleRow:(UIStackView *)stack;
- (void)launchApp:(NSDictionary *)app;
- (void)switchToApp:(NSDictionary *)app;
- (void)invalidatePendingLaunch;
- (void)showMessage:(NSString *)title details:(NSString *)detail;
- (void)showMultitaskMenuExpanded:(BOOL)expanded;
- (void)openSettingsInScene:(UIWindowScene *)scene;
- (void)syncScreenAwakeState;
- (void)checkAutoLaunchLastAppIfNeeded;
- (UIView *)switchRowWithTitle:(NSString *)title key:(NSString *)key defaultValue:(BOOL)def tag:(NSInteger)tag;
- (void)settingHapticSlider:(UIStackView *)s;
- (void)settingWheelLiveSlider:(UIStackView *)s title:(NSString *)title key:(NSString *)key
                           min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag
                        format:(NSString *(^)(CGFloat))format hint:(NSString *)hintText;
- (NSString *)wheelIconSizeText:(CGFloat)value;
- (void)applyWheelSettingsTo:(LCOrbitWheel *)wheel;
// v1.3.1: the wheel's life cycle, shared by any driver (the edge handle today).
- (BOOL)beginWheelAtAnchor:(CGPoint)anchor;
- (void)updateWheelPoint:(CGPoint)point;
- (void)endWheelAndActivate;
- (void)cancelWheel;
- (NSString *)valueSliderKeyForTag:(NSInteger)tag;
- (void)hapticSliderReleased:(UISlider *)slider;
- (void)attachWheelPreviewToSlider:(UISlider *)slider;
- (void)wheelPreviewBegan:(UISlider *)slider;
- (void)wheelPreviewEnded:(UISlider *)slider;
- (void)showWheelPreview;
- (void)hideWheelPreview;
- (void)updateWheelPreviewForSlider:(UISlider *)slider value:(CGFloat)value;
- (CGPoint)wheelPreviewCenterInHost:(UIView *)host;
- (NSArray *)wheelItemsWithCount:(NSInteger)want;
// v1.3.12: 轮盘条目（内圈数 + 外圈数量）。outerCount：-1 读偏好，
// 0 = 自动（外圈 ≈ 内圈×1.6，疏密度与内圈一致），>0 = 固定数量。
- (NSArray *)wheelItemsWithInner:(NSInteger)want outerCount:(NSInteger)outerWant;
@end

// ---------------------------------------------------------------------------
// FMManager 类扩展：实例变量从 @implementation 搬到这里，分类（FMManager+*.m）才能直接访问
@interface FMManager () {
    CGPoint _panStartPoint;
    CGRect _panOriginalOrbFrame;
    BOOL _dropletPanelPrepared;
    BOOL _drawerSlideActive;
    CGPoint _drawerSlideRestCenter;
    BOOL _panOriginalLeft;
    CGFloat _panMaxInwardDist;
    CGFloat _panMaxVerticalDist;
    BOOL _panIsRepositioning;
    BOOL _panIsInwardPull;
    BOOL _panIsEdgeSwipe;
    // A fresh swipe whose direction has not been decided yet: vertical movement
    // will move the bead, a pull toward the centre will grow the wheel.
    BOOL _panPending;
    // Press time on the bead, measured from the button's own touch-down. The
    // long-press recognizer cannot be relied on here (it never armed on device),
    // so the hold duration is also judged from this timestamp.
    NSTimeInterval _orbTouchAt;
    // Bumped on every touch-down and on every swipe/tap, so a pending one- or
    // three-second timer can tell it has been superseded.
    NSUInteger _pressGeneration;
    // Set once the bead has been held long enough and the haptic has fired; the
    // settings page itself waits for the finger to lift.
    BOOL _holdReady;
    CADisplayLink *_holdWatch;
    // 1.1.3: the finger is on the bead right now. This is the duplicate-touch
    // guard (a touch-down that arrives while the finger is still down is the
    // same press); every release path clears it, so a tap that follows a swipe
    // starts a fresh press.
    BOOL _orbTouching;
    // 1.1.4 diagnostics: when the system says the finger landed (touch.timestamp)
    // and when the hold haptic was requested, both on the CACurrentMediaTime clock.
    CFTimeInterval _holdDownAt, _holdBuzzAt;
    BOOL _wheelActive;
    NSArray *_wheelItems;
    // v1.3.24: 轮盘专用置顶显示窗口（只显示不接收触摸），防止被 App 窗口盖住看不见。
    UIWindow *_fmTopWheelWindow;
    UIView *_fmTopWheelHost;
    // v1.3.1: the edge handle (切换手势 = 侧滑轮盘). Intent: 0 idle, 1 pulling
    // the wheel out, 2 dragging the handle along the edge. BuiltSize lets draw
    // skip rebuilds; pulledInward serves the direct-home release.
    UIView *_edgeHandleHandle;
    // v1.3.18.38: 全屏侧边呼出的右缘隐形热区（开关开着时替代把手）。
    UIView *_edgeZoneView;
    // v1.3.25: 热区独立窗口（右缘窄条，动态层级压过前台 App 窗口）——overlay
    // 窗口固定 Normal+75，进 App 后被前台窗口盖住，触摸到不了热区（「App 内
    // 热区失效」的根源）。selector 版窗口可见性观察者负责 App 窗口一出现就重算
    // 层级（iOS 9+ 随实例释放自动注销，无泄漏）。
    UIWindow *_fmEdgeZoneWindow;
    CGPoint _edgeZoneStartPoint;
    CGSize _edgeHandleBuiltSize;
    // v1.3.18.27: 建造时的主题签名（日/夜 + 主题色 hex）。把手颜色是建造时
    // 一次性画死的，换日/夜模式或换主题色时尺寸没变，旧幂等守卫直接跳过重建，
    // 把手就停在旧颜色；签名变了才拆旧重建。
    NSString *_edgeHandleBuiltTheme;
    NSInteger _edgeHandleIntent;
    CGPoint _edgeHandleStartCenter;
    CGFloat _edgeHandlePulledInward;
    // v1.3.1: 停手自动淡化的计时器和当前状态（「隐藏微珠」的替代品）。
    NSTimer *_edgeHandleFadeTimer;
    BOOL _edgeHandleFaded;
    // The live wheel on the settings page: how many slider thumbs are down and
    // which hide request is the current one, so an old request cannot dismiss
    // a preview a newer touch has just brought back.
    NSInteger _wheelPreviewTouches;
    NSUInteger _wheelPreviewGeneration;
    // v1.3.25: 应用排序页的常驻轮盘预览开关状态（离开页面收起）。
    BOOL _sortWheelPreviewActive;
    NSTimeInterval _suppressToggleAt;
    BOOL _isPanning;
    NSDictionary *_panPreferences;
    __weak UIButton *_panOrb;
    // Bead <-> drawer morph. Progress 0 is the docked bead, 1 the open drawer;
    // a finger or a spring moves it, and every transition goes through it.
    FMNotchParams _morphBead,_morphDroplet,_morphDrawer;
    CGPoint _morphRestCenter,_morphShift;
    CGFloat _morphProgress,_morphVelocity,_morphTarget,_morphTravel;
    // Outline rate limiting: when the last exact outline was made, the progress it was made
    // at, how much overshoot the transform already carries, and the tick itself.
    CFTimeInterval _morphFrameAt,_morphFrameTick;
    CGFloat _morphShownT;
    CGFloat _morphBeadAlpha,_morphElapsed,_panelDragStart;
    CGFloat _morphScale,_morphOmega,_morphZeta;
    CFTimeInterval _morphTick;
    CADisplayLink *_morphLink;
    BOOL _morphCompact,_morphActive,_morphDragging,_morphOpening,_morphFromBead;
    BOOL _drawDeferred,_panelDragLive;
    BOOL _popRevealed,_popStarted;
    // Long-press scrub: a glass lens over the app list.
    UIView *_scrubLens,*_scrubLabel;
    NSArray<UIView *> *_scrubRows;
    NSArray<UIControl *> *_scrubControls;
    NSData *_scrubEdges; // Sorted row tops, followed by row bottoms, in stack coordinates.
    __weak FMAppRowsStack *_scrubStack;
    NSUInteger _scrubLayoutGeneration;
    CGRect _scrubViewport;
    CGFloat _scrubFirstMid,_scrubLastMid,_scrubHalf,_scrubStartY;
    CGPoint _scrubPoint;
    CADisplayLink *_scrubLink;
    CFTimeInterval _scrubScrollTick;
    NSInteger _scrubIndex;
    BOOL _scrubActive,_scrubCancelling;
    BOOL _hiddenAppsExpanded;
}

// ---- 分类实现的方法声明（拆分前都在同一个 @implementation 里，跨分类调用需要可见声明） ----
+ (instancetype)shared;
- (UIWindowScene *)foregroundScene;
- (void)installIfPossible;
- (void)syncScreenAwakeState;
- (void)handleOrientationOrLayoutChange;
- (void)refreshLayoutForOrientation;
- (CGFloat)orbWidth;
- (CGFloat)orbHeight;
- (CGRect)orbFrame;
- (UIView *)glass:(CGRect)frame radius:(CGFloat)radius strong:(BOOL)strong;
- (void)captureAppsScroll;
- (void)persistAppsScroll;
- (void)loadAppsScroll;
- (void)scrollViewDidScroll:(UIScrollView *)scrollView;
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate;
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView;
- (void)removePanel;
- (void)applyOrbUpdateIndicator;
- (void)scheduleOrbFade;
- (void)cancelOrbFade;
- (void)fadeOrb;
- (void)screenTouched;
- (void)wakeOrb;
- (void)startHoldWatch;
- (void)stopHoldWatch;
- (void)tickHoldWatch;
- (void)clearOrbPress;
- (void)drawOrb;
- (void)syncOverlayLayerToWindow;
- (void)holdPanel:(UILongPressGestureRecognizer *)gesture;
- (void)draw;
// updateDropletPull:/dropletPullFrame: 已随水滴跟手链删除。
- (void)applyDropletPull:(CGFloat)pull offsetY:(CGFloat)offsetY;
- (void)restoreDropletToOriginalAnimated:(BOOL)animated;
- (void)pan:(UIPanGestureRecognizer *)g;
- (NSArray *)wheelItems;
- (void)showSortWheelPreview;
- (void)refreshSortWheelPreview;
- (void)hideSortWheelPreview;
- (void)sortPreviewSwitchChanged:(UISwitch *)sw;
- (void)activateWheelTask:(NSDictionary *)task;
- (void)goHomeSwipe;
- (void)announceDrawerState;
- (void)commitDrawerOpen;
- (void)commitDrawerClose;
- (void)toggle;
- (BOOL)prepareDrawerMorph;
- (void)applyMorphProgress:(CGFloat)progress;
- (void)popContent:(BOOL)reveal;
// v1.3.2: prepareDropletDrawer 声明已随实现删除。
- (void)openDrawerFromDroplet;
// v1.3.2: beginDrawerDragFromBead 已随死旗标链删除。
- (void)backFromPluginCenter;
- (void)setDrawerContentsHidden:(BOOL)hidden inPanel:(UIView *)panel;
- (void)slideDropletDrawerOpen;
- (void)morphDrawerOpen:(BOOL)open;
- (void)settleDrawerMorphOpen:(BOOL)open velocity:(CGFloat)velocity;
- (void)morphFrame:(CADisplayLink *)link;
- (void)endDrawerMorph;
- (void)finishDrawerMorph;
- (void)completeDrawerMorphNow;
- (void)abortDrawerMorph;
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer;
- (void)panelPan:(UIPanGestureRecognizer *)g;
- (UIControl *)switchControlIn:(UIView *)view;
- (NSArray<UIView *> *)scrubRowsWithControls:(NSArray<UIControl *> **)controls;
- (NSUInteger)scrubRowIndexAtPoint:(CGPoint)point;
- (NSUInteger)scrubRowIndexAtPoint:(CGPoint)point rows:(NSArray<UIView *> *)rows;
- (UIView *)scrubLensWithFrame:(CGRect)frame;
- (void)updateScrubLabel;
- (void)scrubFocus:(NSInteger)index previous:(NSInteger)previous;
- (void)beginScrub:(UILongPressGestureRecognizer *)g;
- (void)scrubMeasure;
- (NSInteger)scrubIndexAtLensY:(CGFloat)y;
- (void)refreshScrub;
- (void)moveScrub:(UILongPressGestureRecognizer *)g;
- (void)scrubScrollRangeLow:(CGFloat *)low high:(CGFloat *)high;
- (CGFloat)scrubAutoScrollSpeed;
- (void)updateScrubAutoScroll;
- (void)scrubScrollFrame:(CADisplayLink *)link;
- (void)endScrubAnimated:(BOOL)animated;
- (void)finishScrub:(BOOL)commit;
- (void)scrubPress:(UILongPressGestureRecognizer *)g;
- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight;
- (UIView *)rowForTitle:(NSString *)title icon:(NSString *)icon height:(CGFloat)height action:(SEL)action;
- (UIView *)iconViewForApp:(NSDictionary*)app size:(CGFloat)size;
- (void)toggleAppHide:(NSDictionary *)app;
- (void)appIconHold:(UILongPressGestureRecognizer *)g;
- (CGFloat)taskCloseSize;
- (CGFloat)appRowHeight;
- (UIView *)appRow:(NSDictionary *)app;
- (UIStackView *)stack;
- (UIStackView *)stackOfClass:(Class)stackClass;
- (void)spacer:(UIStackView *)stack size:(CGFloat)height;
- (void)addRow:(UIView *)row height:(CGFloat)height to:(UIStackView *)stack;
- (CGFloat)menuHeadroom:(BOOL)compact;
- (CGFloat)menuHeaderDepth;
- (void)buildPanel;
// v1.3.2: header:title:sub: 声明已随实现删除（全库零调用）。
- (NSArray<NSDictionary*> *)visibleApps;
- (void)rememberCurrentApp;
- (NSArray<NSDictionary *> *)orderedAppsForMenu;
- (NSArray<NSString*> *)favorites;
// v1.3.18.25: 收藏按应用列表（管理应用拖拽序）排列的顺序返回，不再是收藏添加顺序；
// 对不上应用列表的（已卸载）保持原相对顺序排在最后。
- (NSArray<NSString*> *)favoritesInListOrder;
- (NSArray<NSString*> *)unavailableFavorites;
- (void)appPage:(UIStackView *)stack;
- (void)buildAppHeader:(UIView *)glass;
- (void)toggleHiddenAppsExpansion;
- (UIView *)compactHiddenAppsStackView:(NSArray<NSDictionary *> *)hiddenApps;
- (UIView *)compactHiddenCollapseBarWithCount:(NSUInteger)count;
- (UIView *)standardHiddenAppsStackView:(NSArray<NSDictionary *> *)hiddenApps;
- (UIView *)standardHiddenCollapseBarWithCount:(NSUInteger)count;
- (NSArray<NSDictionary *> *)pinnedApps;
- (void)buildAppFooter:(UIView *)glass;
- (void)refreshUI;
- (void)refreshInventoryInBackground;
- (void)refreshAppsContent;
- (void)requestAppsRefresh;
- (void)holdHomeButton:(UILongPressGestureRecognizer *)gesture;
- (void)openSettings;
- (void)openSettingsPresented;
- (void)closePresentedSettings;
- (void)closeSettings;
- (UIView *)orbPreviewWithFrame:(CGRect)frame left:(BOOL)left;
- (void)refreshOrbPreview;
- (void)updateSettingsContent;
- (void)queueAppearanceRefresh;
- (void)refreshSystemAppearance;
- (void)cancelAppearanceCheck;
- (void)scheduleAppearanceCheck;
- (void)detachFromScene;
// v1.3.2: openDIY/openPerApp/openManage/backToSettings/backToApps 五个转发方法声明
// 已随实现删除（全库零调用）。
- (UIView *)gestureLegendRow:(NSString *)symbol title:(NSString *)title detail:(NSString *)detail;
- (void)gestureSettingsInStack:(UIStackView *)s;
- (void)settingWheelLiveSlider:(UIStackView *)s title:(NSString *)title key:(NSString *)key min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag format:(NSString *(^)(CGFloat))format hint:(NSString *)hintText;
// v1.3.4: 轮盘设置子页入口（外观页侧滑轮盘分支里的导航行）。
- (void)openWheelSettings;
// v1.3.4: settingReachRow/SpanRow/BulgeRow/IconSizeRow/ArcGapRow 五个包装方法
// 声明已随实现删除（FMWheelSettings 直接用 settingWheelLiveSlider）。
- (NSString *)wheelBulgeText:(CGFloat)value;
- (NSDictionary *)wheelShapeValues;
// v1.3.1: 切换手势三选一（0 系统 LC / 1 微珠 / 2 侧滑轮盘），替换旧「多任务切换模式」。
- (NSInteger)switchGestureIndex;
- (void)switchGestureRow:(UIStackView *)s;
- (void)switchGestureChanged:(UISegmentedControl *)segment;
// v1.3.1: 侧滑轮盘的边缘把手（绘制/定位/手势），见 FMManager+EdgeHandle.m。
- (void)drawEdgeHandle;
- (void)teardownEdgeHandle;
- (BOOL)edgeHandleLeft;
- (CGFloat)edgeHandleAnchor;
- (CGFloat)edgeHandleUsableHeight;
- (CGFloat)edgeHandleAnchorForY:(CGFloat)y;
- (CGPoint)edgeHandleCenter;
- (void)edgeHandleApplySide:(BOOL)left;
- (void)edgeHandleBuildVisualInView:(UIView *)hit left:(BOOL)left;
// v1.3.7: 把手样式实时预览——在轮盘设置页的「把手样式」卡片里画一个真实
// 同款画法的把手（预览尺寸/透明度按传入值，不读全局偏好），拖滑杆时实时变形。
- (void)buildEdgeHandlePreviewInView:(UIView *)host reach:(CGFloat)reach length:(CGFloat)length alpha:(CGFloat)alpha;
- (void)edgeHandlePan:(UIPanGestureRecognizer *)g;
- (void)edgeHandleHold:(UILongPressGestureRecognizer *)g;
- (void)edgeHandleTapped:(UITapGestureRecognizer *)g;
// v1.3.18.38: 全屏侧边呼出——右缘隐形热区替代把手（开关在轮盘设置页，
// 仅呼出方式=侧滑轮盘时生效）。宽=凸出宽度滑杆值，高避开上下安全区。
- (BOOL)edgeZoneEnabled;
- (void)buildEdgeZone;
- (void)teardownEdgeZone;
// v1.3.25: 热区独立窗口的动态层级（压过前台 App 窗口，低于设置窗/Alert/轮盘窗）。
- (void)refreshEdgeZoneWindowLevel;
// v1.3.25: UIWindowDidBecomeVisibleNotification 的 selector 观察者回调。
- (void)edgeZoneWindowVisibilityChanged:(NSNotification *)note;
- (void)edgeZonePan:(UIPanGestureRecognizer *)g;
- (void)edgeZoneHold:(UILongPressGestureRecognizer *)g;
// v1.3.1: 停手自动淡化（「隐藏微珠」的替代品）。
- (void)edgeHandleScheduleFade;
- (void)edgeHandleCancelFade;
- (void)edgeHandleFade;
- (void)edgeHandleWake;
- (void)settingSwitch:(UIStackView*)s title:(NSString*)title key:(NSString*)key defaultValue:(BOOL)def tag:(NSInteger)tag;
- (void)settingSlider:(UIStackView*)s title:(NSString*)title key:(NSString*)key min:(float)min max:(float)max def:(float)def tag:(NSInteger)tag;
- (void)settingValueSlider:(UIStackView*)s title:(NSString*)title key:(NSString*)key min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag format:(NSString *(^)(CGFloat))format;
- (NSString *)valueSliderTextForTag:(NSInteger)tag value:(CGFloat)value;
- (void)valueSliderChanged:(UISlider*)slider;
- (void)showWheelPreview;
- (void)hideWheelPreview;
- (void)note:(NSString *)text in:(UIStackView *)stack;
- (void)section:(NSString *)title sub:(NSString *)sub in:(UIStackView *)stack;
// v1.3.2: settingsPage: 声明已随实现删除（死页，见 FMManager+Settings.m）。
- (void)appearanceModeSegmentChanged:(UISegmentedControl *)control;
- (void)appearanceModeControl:(UIStackView *)stack;
- (void)themeColorChanged:(UIColorWell *)well;
// v1.3.2: 签名改为输出行（diyPage 打包成一张卡），见 FMManager+Settings.m。
- (void)customThemeColorRow:(UIView **)outRow title:(NSString *)title dark:(BOOL)dark;
- (void)diyPage:(UIStackView*)s;
- (void)openDock;
- (void)resetDockSettings;
- (void)pinApp:(UIControl *)button;
// v1.3.18.28: 收藏点击拆两段——toggleFavoriteForApp: 只做偏好逻辑（秒响应：不再
// 每次全量重建设置页），updateFavoriteViewsForApp:/configureSelection:/manageRowTap:
// 是 UIKit 层（整行轻触收藏、原地换圆圈）。
- (void)toggleFavoriteForApp:(NSDictionary *)app;
- (void)updateFavoriteViewsForApp:(NSDictionary *)app favored:(BOOL)favored;
- (void)configureSelection:(UIButton *)selection app:(NSDictionary *)app favored:(BOOL)favored;
- (void)manageRowTap:(UITapGestureRecognizer *)tap;
// v1.3.18.30: 收藏置顶——勾选/取消后把应用挪到收藏块边界、落盘并挪行。
- (void)placeToggledAppAtFavoredBoundary:(NSDictionary *)app;
- (void)snapManageRowsToItems:(NSArray<NSDictionary *> *)items animated:(BOOL)animated;
- (void)removeFavorite:(UIControl *)button;
// v1.3.2: promoteApp: 声明已随实现删除（排序由 sortDrag 接管）。
- (void)sortDrag:(UILongPressGestureRecognizer *)gesture;
- (void)managePage:(UIStackView*)stack;
- (void)guestTopInsetModeChanged:(UISegmentedControl *)control;
- (void)perAppPage:(UIStackView*)s;
- (void)multitaskPresentationChanged:(UISegmentedControl *)control;
- (void)switchChanged:(UISwitch*)sw;
- (void)sliderChanged:(UISlider*)slider;
- (void)exportLogs;
- (void)clearLogs;
- (void)appendResetRow:(UIStackView *)stack title:(NSString *)title action:(SEL)action;
- (void)resetStyle;
- (void)performResetAllSettings;
- (void)invalidatePendingLaunch;
- (void)launchPath:(NSString *)path uuid:(NSString *)uuid;
- (void)checkAutoLaunchLastAppIfNeeded;
- (void)confirmTitle:(NSString*)title action:(void(^)(void))action;
- (void)confirmTitle:(NSString *)title action:(void (^)(void))action cancellation:(void (^)(void))cancel;
- (void)openBuiltinSideStore;
- (void)compactReturnHome;
- (BOOL)usesAdaptiveDrawer;
- (BOOL)presentAdaptiveDrawer;
- (void)goHome;
- (void)closeApp:(NSDictionary *)app sender:(UIControl *)sender collapse:(BOOL)collapse;
- (void)closeTaskFromButton:(UIControl *)sender;
- (void)closePictureInPicture;
- (void)closeMultitaskGuest;
- (void)restart;
- (void)switchFromRow:(UIControl *)sender;
@end

// ---------------------------------------------------------------------------
// FMDockSettingsController 类扩展（侧栏设置页私有属性）
@interface FMDockSettingsController ()
@property(nonatomic,strong) FMDockPreviewView *preview;
@property(nonatomic,strong) UISegmentedControl *stateControl;
@property(nonatomic,strong) NSLayoutConstraint *previewHeight;
@property(nonatomic,strong) UILabel *handleNote;
@end
