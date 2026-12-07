// LCFloatingMenu 微珠 — 共享助手声明（FMKit）
// 由 LCFloatingMenu.m 拆出：偏好读写、主题配色、水滴/把手几何、弹出动画、行控件工厂。
// 规则：所有 C 助手在这里声明，定义在 FMKit.m / FMSystemHooks.m；编译用 -fvisibility=hidden，不对外导出。
#import <UIKit/UIKit.h>
#import "../LCOrbit/Core/LCOrbitCore.h"
#import "../LCOrbit/Core/LCOrbitHost.h"
#import "../LCOrbit/Core/LCOrbitStorage.h"
#import "../LCOrbit/Core/LCOrbitLog.h"
#import "../LCOrbit/Core/LCOrbitOverlayManager.h"
#import "../LCOrbit/Core/LCOrbitGuestService.h"
#import "../LCOrbit/Core/LCOrbitMultitask.h"
#import "../LCOrbit/Core/LCOrbitTaskSwitcher.h"
#import "../LCOrbit/Core/LCOrbitHostSettings.h"
#import "../LCOrbit/Core/LCOrbitKeepAlive.h"
#import "../LCOrbit/Core/LCOrbitAudioGuard.h"
#import "../LCOrbit/Core/LCOrbitWheel.h"
#import "../LCOrbit/Core/LCOrbitSharedTweaksViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

#if __IPHONE_OS_VERSION_MAX_ALLOWED < 170000
// The iOS 16.5 SDK predates the trait-change API. These declarations let the
// iOS 17 code path compile against it; the selectors only run on iOS 17+.
@interface UIWindowScene (FMCompatTraitChanges)
- (id)registerForTraitChanges:(NSArray *)traits
                  withHandler:(void (^)(id<UITraitEnvironment> environment, UITraitCollection *previous))handler;
- (void)unregisterForTraitChanges:(id)token;
@end
@interface UITraitUserInterfaceStyle : NSObject
@end
#endif

// 版本号只在这里改；build\build-win.ps1 会读它命名输出目录。提交号由脚本从 git 自动嵌入。
#define FM_MENU_VERSION @"1.3.18.21"
#ifndef FM_BUILD_COMMIT
#define FM_BUILD_COMMIT @"unknown"
#endif

// v1.3.18.2: 轮盘把手三滑杆（凸出宽度/长度/透明度）横竖屏分套。
// 方向=窗口宽>高；横屏读写加 "land." 前缀的键。读不到回落竖屏键（沿用现值）。
// window 传 nil 时按活跃场景兜底，再不行当竖屏。
extern BOOL FMWindowIsLandscape(UIWindow *window);
extern NSString *FMHandleKey(UIWindow *window, NSString *base);
extern CGFloat FMHandleFloat(UIWindow *window, NSString *base, CGFloat def);
extern BOOL FMHandleBool(UIWindow *window, NSString *base, BOOL def);

// 1.1.5: hold length comes from the "长按时长" slider (holdOpenSeconds); this
// reads it fresh each call. Always within 0.10–2.00 s, default 0.35.
extern NSTimeInterval FMHoldOpenSeconds(void);
extern NSString *const FMWheelHomePayload;
extern NSString *FMCommitSummary(void);
extern UIColor *RGBA(CGFloat r,CGFloat g,CGFloat b,CGFloat a);
// Reading a setting locks the config file and parses it twice (see LCOrbitStorage), and
// building the drawer or settings preview reads a few hundred of them. Between Begin and
// End one synchronous draw/input event reads one copy. Writes still go to the store.
@interface FMPreferenceSnapshot : LCOrbitPreferences
@property(nonatomic,copy) NSDictionary *values;
@end
extern FMPreferenceSnapshot *FMSnapshot;
extern NSUInteger FMSnapshotDepth;
extern LCOrbitPreferences *HostDefaults(void);
extern void FMBeginPreferenceSnapshotUsingValues(NSDictionary *values);
extern void FMBeginPreferenceSnapshot(void);
extern void FMEndPreferenceSnapshot(void);
extern NSDictionary *GuestInfo(void);
extern BOOL FMHostUI(void);
extern NSString *GuestID(void);
extern NSString *FMAppKey(NSDictionary *app);
extern NSString *FMAppStatus(NSDictionary *app,BOOL current);
extern NSString *FMAppCaption(NSDictionary *app);
extern NSString *FMAppRowTitle(NSDictionary *app);
extern NSString *Pref(NSString *key);
extern NSMutableDictionary *FMStaged;
extern NSUInteger FMStagedRev;
extern BOOL BoolPref(NSString *key,BOOL def);
extern CGFloat HapticStrength(void);
extern NSString *FMHapticPercent(CGFloat value);
extern void FMHaptic(UIImpactFeedbackStyle style,CGFloat intensity);
extern CGFloat FloatPref(NSString *key,CGFloat def);
extern NSString *StringPref(NSString *key,NSString *def);
extern void SetPref(NSString *key,id value);
extern void FMStagePreference(NSString *key,id value);
extern BOOL FMHasStagedPreferences(void);
extern void FMCommitStagedPreferences(void);
extern NSString *AppPref(void);
extern void FMRememberOpenedApp(NSDictionary *app);
// v1.3.2: 轮盘自己的 MRU 记忆（wheelRecentKeys），独立于抽屉的 recentOpenedAppKeys。
extern void FMRememberWheelApp(NSDictionary *task);
extern void FMLog(NSString *event, NSString *detail);
extern NSArray<NSDictionary*> *InstalledApps(void);
extern NSArray<NSDictionary*> *FMInstalledAppsSnapshot;
extern CFTimeInterval FMInstalledAppsSnapshotAt;
extern BOOL FMInstalledAppsSnapshotValid;
extern void FMInvalidateInstalledApps(void);
extern NSArray<NSDictionary*> *InstalledAppsCached(void);
extern BOOL FMSetAppHidden(NSDictionary *app, BOOL hidden);
extern __weak UIWindowScene *FMStyleScene;
extern UIUserInterfaceStyle FMLastResolvedSystemStyle;
extern BOOL FMValidStyle(UIUserInterfaceStyle style);
extern UIUserInterfaceStyle FMSystemAppearance(void);
extern UIUserInterfaceStyle FMMenuAppearance(void);
extern UIUserInterfaceStyle FMMenuOverride(void);
extern BOOL FMMenuDark(void);
typedef NS_ENUM(NSUInteger, FMColorRole) {
    FMColorAccent, FMColorText, FMColorSecondary, FMColorBackground,
    FMColorSurface, FMColorGlass, FMColorRow, FMColorTool, FMColorBorder
};
extern UIColor *FMFromHex(NSString *hex, unsigned fallback);
extern NSString *FMHex(UIColor *color);
extern UIColor *FMMix(UIColor *a,UIColor *b,CGFloat ratio);
extern UIColor *FMAccentFor(BOOL dark);
extern UIColor *FMThemeColor(FMColorRole role);
extern UIColor *FMAccent(void);
extern UIColor *FMSwitchGreen(void);
extern NSArray<UIColor *> *FMSettingsPalette(void);
extern UIColor *FMUpdatedSettingsColor(UIColor *color,NSArray *before,NSArray *after);
extern void FMRefreshSettingsColors(UIView *view,NSArray *before,NSArray *after);
extern CGFloat FMOrbScale(void);
extern NSArray<NSDictionary *> *FMOrbStyleOptions(void);
extern NSArray<NSDictionary *> *FMMenuStyleOptions(void);
extern CGFloat FMMenuStyleValue(NSString *key);
extern CGFloat FMOrbStyleValue(NSString *key);
extern BOOL FMOrbHandleIsCapsule(void);
// The side silhouettes (the docked handle, the drawer) are members of one
// nine-segment family (M C L C L C L C Z), so any frame between two of them moves
// a handful of parameters instead of blending Bezier controls, which would bulge
// the shoulders. Values describe a right-hand dock; callers mirror the finished
// path for a left dock. A root flare with a negative vertical size is a convex
// corner of the body instead of a concave flare onto the wall.
typedef struct {
    CGFloat left,top,wall,bottom; // inner edge, top and bottom at the wall, docking wall
    CGFloat rx,ryt,ryb;           // root flares: horizontal size, vertical size of the top and the bottom one
    CGFloat a,b;                  // flare handle ratios (vertical / horizontal)
    CGFloat rdx,rdy,kx,ky;        // inner corners: radii and handle lengths
} FMNotchParams;
extern UIBezierPath *FMNotchFamilyPath(FMNotchParams p);
extern BOOL FMDrawerRoundedTop(void);
extern FMNotchParams FMDrawerNotchParams(CGFloat w,CGFloat h,BOOL compact);
// The docked handle as the wloc dock draws it (its DockLayout.metrics(at: 0) with
// DockMetrics.clamped()), in screen points and measured from the docking wall.
// The capsule has four convex corners of one size; the droplet has concave
// flares onto the wall (a negative length is a convex corner, as in the capsule).
typedef struct {
    CGFloat reach,half;                                  // protrusion from the wall, half the body length
    CGFloat topLength,topDepth,bottomLength,bottomDepth; // wall corners: along the wall / out from it
    CGFloat cornerX,cornerY,cornerK;                     // outer corner radii and handle ratio
} FMHandleMetrics;
extern FMHandleMetrics FMHandleMetricsFor(CGFloat reach,CGFloat length,CGFloat softness,BOOL capsule,CGFloat cornerScale);
extern CGSize FMHandleFrameSize(FMHandleMetrics m);
extern FMNotchParams FMHandleNotchParams(FMHandleMetrics m,CGFloat unit,CGFloat left,CGFloat top);
extern FMHandleMetrics FMOrbHandleMetrics(BOOL capsule);
extern UIBezierPath *FMSideNotchPath(CGRect bounds, BOOL dockLeft, BOOL compact, BOOL collapsed);
extern void FMApplySideNotch(UIView *glass,CALayer *shadow,BOOL dockLeft,BOOL compact,BOOL collapsed);
extern void FMLayoutOrbCapsule(UIView *glass, BOOL left);
extern void FMAddOrbCapsule(UIView *glass,BOOL left);
extern void FMLayoutOrbBackdrop(UIView *orb,BOOL left);
extern void FMAddOrbBackdrop(UIView *orb,BOOL left);
extern void FMApplyOrbOutline(UIButton *button,UIBezierPath *outline);
extern UIBezierPath *FMDropletPath(CGRect bounds,BOOL dockLeft,CGFloat pullDist,CGFloat maxPull);
extern FMNotchParams FMNotchLerp(FMNotchParams a,FMNotchParams b,CGFloat t);
extern FMNotchParams FMNotchMorphParams(FMNotchParams capsule,FMNotchParams droplet,FMNotchParams drawer,CGFloat t);
extern UIBezierPath *FMDrawerMorphPath(CGRect bounds,FMNotchParams capsule,FMNotchParams droplet,FMNotchParams drawer,BOOL dockLeft,BOOL compact,CGFloat t);
extern BOOL FMPlaceHandles(FMHandleMetrics capsule,FMHandleMetrics droplet,BOOL capsuleStyle,CGFloat unit,CGFloat pw,CGFloat ph, CGFloat centre,FMNotchParams *bead,FMNotchParams *dropletBead,CGFloat *shift);
extern CGFloat FMDrawerCommitDistance(CGFloat travel,CGFloat scale);
// What a drag that began on the bead is, from how far the finger has gone inward
// (toward the screen) and along the edge since it began: neither until it has gone a few
// points one way, so a vertical slide that merely drifts inward never starts building the
// drawer, and a pull that wobbles sideways never moves the bead.
enum { FMBeadPanUnclear,FMBeadPanPull,FMBeadPanMove };
extern int FMBeadPanIntent(CGFloat inward,CGFloat vertical);
extern CGFloat FMQuietPullDistance(CGFloat scale);
extern BOOL FMDrawerShouldOpenAfterPull(CGFloat pull,CGFloat commit,CGFloat inwardVelocity,CGFloat vertical,CGFloat total);
extern BOOL FMDrawerShouldCloseAfterDrag(CGFloat progress,CGFloat outwardVelocity,CGFloat travel);
extern void FMSpringStep(CGFloat *x,CGFloat *v,CGFloat target,CGFloat omega,CGFloat zeta,CGFloat dt);
extern CGFloat FMRubberBand(CGFloat over,CGFloat limit);
extern CGFloat FMRubberProgress(CGFloat progress);
extern CGFloat FMPopDelay(NSUInteger index,NSUInteger count);
extern int FMPopMode(void);
extern CGFloat FMPopStart(int mode,NSUInteger index,NSUInteger count);
extern CGFloat FMSpringStiffness(CGFloat response);
extern CGFloat FMSpringDamping(CGFloat response,CGFloat fraction);
extern NSInteger FMScrubIndexAtY(CGFloat y,const CGFloat *tops,const CGFloat *bottoms,NSUInteger count,NSInteger current);
extern CGFloat FMScrubLensCenter(CGFloat y,CGFloat first,CGFloat last);
extern BOOL FMScrubIsOutside(CGFloat x,CGFloat width);
extern CGFloat FMScrubScrollSpeed(CGFloat y,CGFloat top,CGFloat bottom,CGFloat startY);
extern void FMSetDrawerOutline(UIView *glass,CALayer *shadow,UIBezierPath *outline);

@interface FMAppRowsStack : UIStackView
@property(nonatomic,readonly) NSUInteger layoutGeneration;
@end
extern BOOL FMClearGlassEnabled(void);
extern CGFloat FMGlassTintStrength(void);
extern CGFloat FMClearGlassTintStrength(void);
extern CGFloat FMReadableRowAlpha(void);
extern UIColor *FMOrbLineColor(void);
extern void FMApplyOrbLineTint(UIView *line,UIColor *color);
extern void FMApplyOrbLineRest(UIView *line);
extern void FMApplyOrbLineAnimation(UIView *line, BOOL redBreathing, BOOL blueBreathing);
// v1.3.2: FMSeparatorColor 已删（全库零调用，被 FMMakeGlowSeparator 取代）。
extern UIView *FMMakeGlowSeparator(CGRect frame);
extern UIView *FMOrbLine(CGRect bounds, BOOL docksLeft);
extern void FMSwizzle(Class cls, SEL orig, SEL swiz);
extern BOOL FMShouldEnforceScreenAwake(void);
// v1.3.2 误删过仅存声明（FMKit.m 在调用），FMEnsureWindowOrientationLayout 的重复声明清理后补回。
extern void FMEnsureWindowOrientationLayout(void);
extern UIInterfaceOrientationMask FMCurrentSupportedOrientations(UIViewController *vc);
extern UIInterfaceOrientationMask FMHooked_appDelegate_supportedInterfaceOrientations(id self, SEL _cmd, UIApplication *application, UIWindow *window);
extern void FMHookAppDelegate(id<UIApplicationDelegate> delegate);
extern void FMInstallOrientationHooks(void);
extern void FMApplyNavigationTheme(UINavigationController *nav);
extern UIView *FMGlassContent(UIView *surface);
extern size_t FMImageCost(UIImage *image);
extern UIImage *FMResampleIcon(UIImage *image, CGFloat pixels);
extern UIImage *FMGuestIconSized(NSDictionary *app, CGFloat pixels);

@interface FMHitButton : UIButton
@property(nonatomic,assign) BOOL docksLeft;
// 1.1.4 diagnostics: the system's own timestamps (same clock as CACurrentMediaTime)
// for the finger landing on and leaving this bead, recorded before the control acts.
@property(nonatomic,assign) CFTimeInterval fmTouchBeganAt, fmTouchEndedAt;
@end

// 侧滑轮盘把手的热区：判定范围跟随胶囊实际形状（凸出宽度/长度滑杆的实时值），
// 外扩一圈容错（沿边 ±12、向屏幕内 +14、贴边侧不加），不再固定 60×120。
// 与 edgeHandleBuildVisualInView 同源取形（同键、同 FMHandleMetricsFor/FMHandleFrameSize），
// 调滑杆时热区与胶囊同步缩放。
@interface FMEdgeHandleHitView : UIView
@property(nonatomic,assign) BOOL docksLeft;
@end

// 关闭按钮：视觉图标尺寸不变，仅向左下扩大点击热区（贴右上角的 xmark 更容易命中）。
@interface FMCloseHitButton : UIButton
@end

@interface FMGroupedRowControl : UIControl
@property(nonatomic,strong) UIColor *idleBackgroundColor;
@end
extern UIView *FMCreateGroupedCard(NSArray<UIView *> *rows, CGFloat indent);
extern UIControl *FMSettingsNavigationRow(NSString *name,NSString *subtitle,NSString *symbol,UIColor *badgeColor,id target,SEL action);
extern UIControl *FMSettingsNavigationRowCustom(NSString *name,NSString *subtitle,NSString *symbol,UIColor *badgeColor,BOOL subtle,id target,SEL action);
extern id FMOrientationObserver;
extern id FMLayoutChangeObserver;
extern id FMScreenAwakeActiveObserver;
extern id FMScreenAwakeBackgroundObserver;
extern id FMScreenAwakeResignObserver;
extern void FMPopInLayer(CALayer *layer,CGFloat hidden,CFTimeInterval delay);
extern void FMPopInDivider(CALayer *layer,CFTimeInterval delay);
extern void FMPopOutLayer(CALayer *layer,CGFloat hidden,BOOL fadeOnly);
extern void FMPopItems(NSArray<NSDictionary *> *items,NSArray<UIView *> *dividers,BOOL left,BOOL reveal);
extern UIImage *FMLogoBadgeImage(CGFloat diameter);
// ---------------------------------------------------------------------------
// The sidebar settings page, after the wloc dock's: a preview card stays pinned
// on top and the options below it come in groups, one open at a time.

typedef NS_ENUM(NSInteger, FMDockGroup) {
    FMDockGroupPosition,FMDockGroupHandle,FMDockGroupOpacity,FMDockGroupTray,FMDockGroupCount
};
// When a row shows inside its open group.
typedef NS_ENUM(NSInteger, FMDockWhen) {
    FMDockWhenAlways,FMDockWhenCapsule,FMDockWhenDroplet,FMDockWhenFade,FMDockWhenCompact,FMDockWhenList,FMDockWhenAdaptive
};

@interface FMDockSlider : UISlider
@property(nonatomic,copy) NSDictionary *option;
@property(nonatomic,weak) UILabel *valueLabel;
@end
@interface FMDockSwitch : UISwitch
@property(nonatomic,copy) NSString *key;
@end
@interface FMDockSegments : UISegmentedControl
@property(nonatomic,copy) NSString *key;
@end
extern NSArray<NSDictionary *> *FMDockExtraOptions(void);
extern NSDictionary *FMDockOption(NSString *key,NSString *title);
extern CGFloat FMDockStoredValue(NSDictionary *option);
extern NSString *FMDockValueText(NSDictionary *option,CGFloat value);
extern UILabel *FMDockLabelWithWeight(NSString *text,CGFloat size,UIFontWeight weight,UIColor *color);
// v1.3.2: FMDockLabel 已删（全库零调用，FMDockLabelWithWeight 直接用）。
extern CGFloat FMDockCardRadius(void);
extern UIView *FMDockRow(UIView *content,CGFloat padding,BOOL separator,CGFloat minHeight);
extern UIView *FMDockCard(UIStackView *rows);

// The card pinned at the top of the page: the drawer and its bead as the settings
// would draw them, on the dock's own pastel gradient. It is built like the real
// thing (glass shell clipped to the same morph outline, same contents), moves with
// the same springs and pops its contents in the way the setting says. Tapping it
// opens and closes it.
@interface FMDockPreviewView : UIView
@property(nonatomic,weak) NSLayoutConstraint *heightConstraint;
@property(nonatomic,assign) CGFloat maxHeight;
@property(nonatomic,copy) void (^onToggle)(BOOL open);
@property(nonatomic,readonly) BOOL isOpen;
- (void)reload;
- (void)setOpen:(BOOL)open animated:(BOOL)animated;
- (void)replay;
@end
// v1.3.2/1.3.3: 原此处的六个 extern 重复声明块已删（与上方逐字相同）；
// FMDropletPullDistance 随死旗标链删除。FMWheelIconForTask 唯一声明曾一并误删，补回。
extern UIImage *FMWheelIconForTask(NSDictionary *task);
extern CGFloat FMBadgeCornerInset(CGFloat size,CGFloat side);
extern UIView *FMRunningBreathingLight(CGFloat size);
extern void FMDrawAppIcon(UIView *box,NSDictionary *app,CGFloat size,BOOL current);
extern BOOL sHasAttemptedAutoLaunch;

// ---- static inline 助手（放在原型之后，函数体里引用的都是上面已声明的符号） ----
static inline CGFloat Clamp(CGFloat x, CGFloat a, CGFloat b) { return fmax(a,fmin(b,x)); }
static inline CGFloat FMLerp(CGFloat from,CGFloat to,CGFloat t) { return from+(to-from)*t; }
static inline CGFloat FMSmooth(CGFloat x) { x=Clamp(x,0,1); return x*x*(3-2*x); }
