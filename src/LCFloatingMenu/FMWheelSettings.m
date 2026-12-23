// FMWheelSettings.m — 轮盘设置子页：真轮盘预览钉顶 + 四组手风琴（一次展开一组）。
// 结构与微珠侧边栏（FMDockSettings）对称：外观页只留一行动航行进来，
// 形状/把手/淡化/行为全部收进本页，解决外观页 22 行翻不过来的问题。
// 滑杆实时预览复用 FMManager 现有机制（attachWheelPreviewToSlider /
// updateWheelPreviewForSlider），进页即亮一次真轮盘当预览底图。
#import "FMInternal.h"

typedef NS_ENUM(NSInteger, FMWheelGroup) {
    FMWheelGroupHandle,    // 把手样式：凸出宽度/长度/透明度
    FMWheelGroupFade,      // 停手自动淡化：开关 + 秒数 + 淡化透明度
    FMWheelGroupShape,     // 转盘形状：伸展/张开/鼓度/图标大小/黄弧距离
    FMWheelGroupBehavior,  // 转盘行为：应用数/第二圈/向内拉回桌面/显示形式
    FMWheelGroupCount
};

@interface FMWheelSettingsController () <UIScrollViewDelegate>
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIStackView *stack;
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *bodyRows;
@property(nonatomic,strong) NSMutableArray<UIStackView *> *groupStacks;
@property(nonatomic,strong) NSMutableArray<UIImageView *> *chevrons;
@property(nonatomic,strong) NSMutableArray<UIControl *> *headers;
@property(nonatomic,assign) NSInteger openGroup;
// v1.3.7: 把手样式实时预览——把手画在预览卡片里，滑杆拖动时按当前值重建。
@property(nonatomic,strong) UIView *handlePreviewHost;
// v1.3.12: 本页 rebuild 进行中（开关事件的重建重入保险丝）。
@property(nonatomic,assign) BOOL rebuilding;
// v1.3.15: 浓度滑杆的全屏预览纱（按住铺上、拖动变色、松手淡出）。
@property(nonatomic,strong) UIView *alphaVeil;
@property(nonatomic,assign) BOOL alphaVeilDim;
@end

@implementation FMWheelSettingsController

- (void)viewDidLoad {
    [super viewDidLoad];
    // v1.3.6 修复：1.3.4/1.3.5 里这四个数组从未初始化——addObject: 全发给 nil，
    // 分组行没被记录、applyVisibility 无行可加，分组永远打不开。
    if(!self.bodyRows) self.bodyRows=[NSMutableArray array];
    if(!self.groupStacks) self.groupStacks=[NSMutableArray array];
    if(!self.chevrons) self.chevrons=[NSMutableArray array];
    if(!self.headers) self.headers=[NSMutableArray array];
    self.title=@"轮盘设置";
    self.view.backgroundColor=FMThemeColor(FMColorBackground);
    if(@available(iOS 11.0,*))
        self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
    UIScrollView *scroll=[UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints=NO;
    scroll.backgroundColor=UIColor.clearColor;
    scroll.alwaysBounceVertical=YES;
    scroll.showsVerticalScrollIndicator=YES;
    [self.view addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    self.scroll=scroll;
    [self rebuild];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // v1.3.6 修复：1.3.4/1.3.5 的进页主动预览已整个删除——轮盘画在设置窗口
    // 最上层，一进页就亮会盖住分组行，选项没法点。现在预览只在拖动滑杆时
    // 出现（attachWheelPreviewToSlider 的老机制：拖时实时出、松手 1.5 秒收）。
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // v1.3.15: 退页时收走可能残留的预览纱（拖动中直接返回的情况）。
    [self removeAlphaVeil];
    [[FMManager shared] hideWheelPreview];
}

- (void)rebuild {
    if(!self.isViewLoaded) return;
    // v1.3.15: 重建时收走残留的预览纱（拖动中开关触发重建的情况）。
    [self removeAlphaVeil];
    self.view.backgroundColor=FMThemeColor(FMColorBackground);
    UIScrollView *scroll=self.scroll;
    CGFloat offset=scroll.contentOffset.y;
    [self.stack removeFromSuperview];
    [self.bodyRows removeAllObjects];
    [self.groupStacks removeAllObjects];
    [self.chevrons removeAllObjects];
    [self.headers removeAllObjects];
    UIStackView *stack=[UIStackView new];
    stack.axis=UILayoutConstraintAxisVertical;
    stack.spacing=12;
    stack.translatesAutoresizingMaskIntoConstraints=NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    self.stack=stack;
    FMManager *manager=[FMManager shared];
    // v1.3.18.12: 页顶说明——轮盘设置的滑杆横竖屏各存一套（FMHandleKey 竖屏
    // 原名/横屏 land. 前缀），避免用户竖屏调完参数以为横屏也生效。
    [manager note:@"下面的滑杆横竖屏各存一套：竖屏调的只管竖屏，横屏调的只管横屏。要调横屏参数，把手机横过来再进本页调。" in:stack];
    [manager section:@"预览" sub:@"展开分组拖动里面的滑杆，屏幕上的真轮盘实时跟着变；松手后约一秒半自动收起。" in:stack];
    for(NSInteger group=0;group<FMWheelGroupCount;group++) [self addGroup:(FMWheelGroup)group];
    [self applyVisibilityAnimated:NO];
    dispatch_async(dispatch_get_main_queue(),^{
        if(self.scroll!=scroll || !scroll.window) return;
        [scroll layoutIfNeeded];
        CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height);
        [scroll setContentOffset:CGPointMake(0,MIN(offset,maxY)) animated:NO];
    });
}

// ---- rows

- (UIControl *)headerForGroup:(FMWheelGroup)group {
    NSArray<NSString *> *titles=@[@"把手样式",@"停手自动淡化",@"转盘形状",@"转盘行为"];
    NSArray<NSString *> *symbols=@[@"capsule.portrait",@"circle.lefthalf.filled",@"circle.dotted",@"hand.tap"];
    UIControl *row=[UIControl new];
    row.tag=group;
    UIImageSymbolConfiguration *regular=[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    UIImageSymbolConfiguration *small=[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
    UIImageView *icon=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbols[group] withConfiguration:regular]];
    icon.tintColor=FMThemeColor(FMColorText);
    icon.contentMode=UIViewContentModeScaleAspectFit;
    UILabel *title=FMDockLabelWithWeight(titles[group],16,UIFontWeightSemibold,FMThemeColor(FMColorText));
    UIImageView *chevron=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:small]];
    chevron.tintColor=FMThemeColor(FMColorSecondary);
    for(UIView *view in @[icon,title,chevron]) {
        view.translatesAutoresizingMaskIntoConstraints=NO;
        view.userInteractionEnabled=NO;
        [row addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:52],
        [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:20],
        [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:26],
        [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
        [title.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-8],
        [chevron.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-20],
        [chevron.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
    ]];
    row.accessibilityLabel=titles[group];
    row.accessibilityTraits=UIAccessibilityTraitButton;
    [row addTarget:self action:@selector(headerTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.chevrons addObject:chevron];
    [self.headers addObject:row];
    return row;
}

// Rows are recorded in order and go into their group's stack only while that
// group is open (see applyVisibilityAnimated:).
- (void)add:(UIView *)row to:(UIStackView *)rows group:(FMWheelGroup)group {
    [self.bodyRows addObject:@{@"view":row,@"stack":rows,@"group":@(group)}];
}

// ---- groups

- (void)addGroup:(FMWheelGroup)group {
    UIStackView *rows=[UIStackView new];
    rows.axis=UILayoutConstraintAxisVertical;
    [rows addArrangedSubview:[self headerForGroup:group]];
    [self.groupStacks addObject:rows];
    [self.stack addArrangedSubview:rows];
    FMManager *manager=[FMManager shared];
    switch(group) {
        case FMWheelGroupHandle: [self addHandleRows:rows manager:manager]; break;
        case FMWheelGroupFade: [self addFadeRows:rows manager:manager]; break;
        case FMWheelGroupShape: [self addShapeRows:rows manager:manager]; break;
        case FMWheelGroupBehavior: [self addBehaviorRows:rows manager:manager]; break;
        default: break;
    }
}

// 把手样式：v1.3.7 加实时预览卡片（真实把手同款画法），三滑杆拖动时
// 预览当场变形/变透明（不等松手）；松手才写入偏好。凸出宽度/长度/透明度。
- (void)addHandleRows:(UIStackView *)rows manager:(FMManager *)manager {
    // v1.3.18.2: 横竖屏分套——进页时手机在哪个方向，这三根滑杆调的就是哪套
    // （横屏写 land. 前缀键）。横屏那套没调过时滑杆显示竖屏现值（沿用现值）。
    UIWindow *win=self.view.window?:manager.window;
    NSString *reachKey=FMHandleKey(win,@"edgeHandleReach");
    NSString *lengthKey=FMHandleKey(win,@"edgeHandleLength");
    NSString *alphaKey=FMHandleKey(win,@"edgeHandleAlpha");
    CGFloat reachDef=FMHandleFloat(win,@"edgeHandleReach",22);
    CGFloat lengthDef=FMHandleFloat(win,@"edgeHandleLength",56);
    CGFloat alphaDef=FMHandleFloat(win,@"edgeHandleAlpha",.5);
    // 预览卡片：卡片当「屏幕」，把手按当前设置画在中间。拖滑杆时实时重建。
    UIView *previewHost=[UIView new];
    previewHost.translatesAutoresizingMaskIntoConstraints=NO;
    [previewHost.heightAnchor constraintEqualToConstant:96].active=YES;
    previewHost.backgroundColor=FMThemeColor(FMColorSurface);
    previewHost.layer.cornerRadius=12;
    previewHost.layer.masksToBounds=YES;
    previewHost.clipsToBounds=YES;
    self.handlePreviewHost=previewHost;
    [self add:previewHost to:rows group:FMWheelGroupHandle];
    [self add:[self handleRow:manager title:@"凸出宽度" key:reachKey min:14 max:34 def:reachDef tag:55
                        format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 点",v];}]
        to:rows group:FMWheelGroupHandle];
    [self add:[self handleRow:manager title:@"长度" key:lengthKey min:40 max:120 def:lengthDef tag:56
                        format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 点",v];}]
        to:rows group:FMWheelGroupHandle];
    [self add:[self handleRow:manager title:@"透明度" key:alphaKey min:0.20 max:1.00 def:alphaDef tag:57
                        format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f%%",v*100];}]
        to:rows group:FMWheelGroupHandle];
    [manager note:@"这三根滑杆横屏、竖屏各记一套：进设置时手机竖着调的就是竖屏的值，横着调的就是横屏的值。横屏第一次调之前先沿用竖屏的现值，动过之后两套彻底分开。" in:rows];
}

// 预览刷新：按三个滑杆的当前显示值（拖动中未写入的值也生效）重建把手。
// value 参数 -1 表示「没有实时值，读已存偏好」。
- (void)refreshHandlePreviewWithTag:(NSInteger)tag value:(CGFloat)value {
    UIView *host=self.handlePreviewHost;
    if(!host) return;
    FMManager *manager=[FMManager shared];
    // v1.3.18.2: 预览按当前方向那套规格画（与真实把手同源 FMHandleFloat）。
    CGFloat reach=Clamp(FMHandleFloat(self.view.window,@"edgeHandleReach",22),14,34);
    CGFloat length=Clamp(FMHandleFloat(self.view.window,@"edgeHandleLength",56),40,120);
    CGFloat alpha=Clamp(FMHandleFloat(self.view.window,@"edgeHandleAlpha",.5),.2,1);
    if(tag==55) reach=Clamp(value,14,34);
    else if(tag==56) length=Clamp(value,40,120);
    else if(tag==57) alpha=Clamp(value,.2,1);
    [manager buildEdgeHandlePreviewInView:host reach:reach length:length alpha:alpha];
}

// 停手自动淡化：开关 + 秒数 + 淡化透明度（三行整组搬入，不合行）。
// v1.3.18.3: 全部键按进页时的手机方向解析（横屏写 land. 前缀键）。
- (void)addFadeRows:(UIStackView *)rows manager:(FMManager *)manager {
    UIWindow *win=self.view.window?:manager.window;
    [self add:[self switchRow:manager title:@"停手自动淡化" key:FMHandleKey(win,@"edgeHandleAutoFade") def:YES tag:58]
        to:rows group:FMWheelGroupFade];
    if(FMHandleBool(win,@"edgeHandleAutoFade",YES)) {
        // v1.3.6: 滑杆范围按反馈改短/放全——秒数 1-10（原 3-30 太长），
        // 透明度 0-100%（原 0-60）。
        [self add:[self valueRow:manager title:@"停手多久淡化" key:FMHandleKey(win,@"edgeHandleFadeDelay") min:1 max:10 def:FMHandleFloat(win,@"edgeHandleFadeDelay",3) tag:59
                            format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 秒",v];}]
            to:rows group:FMWheelGroupFade];
        [self add:[self valueRow:manager title:@"淡化后的透明度" key:FMHandleKey(win,@"edgeHandleFadedAlpha") min:0 max:1 def:FMHandleFloat(win,@"edgeHandleFadedAlpha",.20) tag:60
                            format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f%%",v*100];}]
            to:rows group:FMWheelGroupFade];
    }
}

// 转盘形状：五滑杆带实时预览（伸展/张开/鼓度/图标大小/黄弧距离）。
// v1.3.18.3: 键按进页时的手机方向解析（横屏 land. 前缀）。
- (void)addShapeRows:(UIStackView *)rows manager:(FMManager *)manager {
    UIWindow *win=self.view.window?:manager.window;
    NSDictionary *shape=[manager wheelShapeValues];
    [self add:[self wheelRow:manager title:@"伸展距离" key:FMHandleKey(win,@"wheelReach") min:60 max:260
                          def:[shape[@"reach"] doubleValue] tag:FMWheelSliderTagReach
                       format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 点",v];}
                          hint:@"按住拖动，转盘实时伸远收近；张开的宽度和弧的鼓度不变"]
        to:rows group:FMWheelGroupShape];
    [self add:[self wheelRow:manager title:@"张开宽度" key:FMHandleKey(win,@"wheelSpan") min:80 max:520
                          def:[shape[@"span"] doubleValue] tag:FMWheelSliderTagSpan
                       format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 点",v];}
                          hint:@"按住拖动，两边图标实时上下张开收拢；伸出的距离和鼓度不变"]
        to:rows group:FMWheelGroupShape];
    [self add:[self wheelRow:manager title:@"弧的鼓度" key:FMHandleKey(win,@"wheelBulge") min:6 max:220
                          def:[shape[@"bulge"] doubleValue] tag:FMWheelSliderTagBulge
                       format:^NSString *(CGFloat v){return [manager wheelBulgeText:v];}
                          hint:@"按住拖动，弧中间实时鼓起压平；到伸展距离就是半圆（最胖）"]
        to:rows group:FMWheelGroupShape];
    [self add:[self wheelRow:manager title:@"图标大小" key:FMHandleKey(win,@"wheelIconSize") min:0 max:64 def:0 tag:FMWheelSliderTagIconSize
                       format:^NSString *(CGFloat v){return [manager wheelIconSizeText:v];}
                          hint:@"最左边是跟随转盘；往右是固定点数，圆弧不变、只有图标变。放不下时自动停在最大值"]
        to:rows group:FMWheelGroupShape];
    [self add:[self wheelRow:manager title:@"黄弧距离" key:FMHandleKey(win,@"wheelArcGap") min:30 max:200 def:FMHandleFloat(win,@"wheelArcGap",48) tag:FMWheelSliderTagArcGap
                       format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"离圈 %.0f 点",v];}
                          hint:@"按住拖动，屏幕上的黄弧会跟着内外移动；数值越小越贴近图标"]
        to:rows group:FMWheelGroupShape];
}

// 转盘行为：应用数/第二圈开关+数量/向内拉回桌面/显示形式。
// v1.3.18.3: 键与显示条件都按进页时的手机方向解析。
- (void)addBehaviorRows:(UIStackView *)rows manager:(FMManager *)manager {
    UIWindow *win=self.view.window?:manager.window;
    // v1.3.12: 内圈 3-9（默认 5——图标更大更精致；旧值 4/8 夹进新范围，
    // 老配置不用改）。0 = 自动在左端（外圈疏密度跟内圈走）。
    [self add:[self valueRow:manager title:@"轮盘应用数" key:FMHandleKey(win,@"wheelItemCount") min:3 max:9 def:FMHandleFloat(win,@"wheelItemCount",5) tag:FMWheelSliderTagItemCount
                        format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f 个",v];}]
        to:rows group:FMWheelGroupBehavior];
    [self add:[self switchRow:manager title:@"第二圈应用（更多应用上外圈）" key:FMHandleKey(win,@"wheelOuterEnabled") def:YES tag:61]
        to:rows group:FMWheelGroupBehavior];
    if(FMHandleBool(win,@"wheelOuterEnabled",YES)) {
        // v1.3.12: 数量改为「自动 + 滑杆」——最左（0）= 自动：外圈铺到和内圈
        // 一样的疏密度（内圈×1.6：5→8、6→10、9→14），扇形节奏均衡；往右是
        // 固定数量。和「图标大小：最左边是跟随转盘」同一语言。
        [self add:[self outerCountRow:manager]
            to:rows group:FMWheelGroupBehavior];
    }
    [self add:[self switchRow:manager title:@"向内拉直接回桌面（不出转盘）" key:FMHandleKey(win,@"wheelDirectHome") def:NO tag:45]
        to:rows group:FMWheelGroupBehavior];
    // v1.3.13: 背景效果 A/B——两个独立开关，可叠加可全关。拖形状滑杆
    // （如「伸展距离」）实时预览效果，选定留哪个后删另一个。
    [self add:[self switchRow:manager title:@"展开时压暗背景（黑色遮罩）" key:FMHandleKey(win,@"wheelDimBackground") def:NO tag:63]
        to:rows group:FMWheelGroupBehavior];
    if(FMHandleBool(win,@"wheelDimBackground",NO)) {
        // v1.3.15: 压暗浓度——按住时把黑纱直接铺满当前界面（看到的就是
        // 轮盘展开时的真实背景效果），拖动实时变深变浅，松手落值、纱淡出。
        [self add:[self alphaRow:manager title:@"压暗浓度" key:FMHandleKey(win,@"wheelDimAlpha") def:FMHandleFloat(win,@"wheelDimAlpha",.18) tag:66]
            to:rows group:FMWheelGroupBehavior];
    }
    [self add:[self switchRow:manager title:@"展开时清透玻璃（白纱，不模糊内容）" key:FMHandleKey(win,@"wheelGlassBackground") def:NO tag:64]
        to:rows group:FMWheelGroupBehavior];
    if(FMHandleBool(win,@"wheelGlassBackground",NO)) {
        // v1.3.15: 玻璃浓度——同上，白纱实时预览。
        [self add:[self alphaRow:manager title:@"玻璃浓度" key:FMHandleKey(win,@"wheelGlassAlpha") def:FMHandleFloat(win,@"wheelGlassAlpha",.25) tag:67]
            to:rows group:FMWheelGroupBehavior];
    }
    if(FMHostUI() && [LCOrbitMultitask isEnabled]) {
        UISegmentedControl *presentation=[[UISegmentedControl alloc] initWithItems:@[@"iPhone",@"iPad"]];
        // 同 appearanceModeControl：addSubview 到自建 holder，必须关 autoresizing 翻译。
        presentation.translatesAutoresizingMaskIntoConstraints=NO;
        presentation.selectedSegmentIndex=[LCOrbitMultitask taskSwitcherPresentation];
        presentation.accessibilityLabel=@"任务呈现方式";
        [presentation addTarget:manager action:@selector(multitaskPresentationChanged:)
          forControlEvents:UIControlEventValueChanged];
        UIView *holder=[UIView new];
        holder.translatesAutoresizingMaskIntoConstraints=NO;
        [holder.heightAnchor constraintEqualToConstant:60].active=YES;
        [holder addSubview:presentation];
        [NSLayoutConstraint activateConstraints:@[
            [presentation.leadingAnchor constraintEqualToAnchor:holder.leadingAnchor constant:16],
            [presentation.trailingAnchor constraintEqualToAnchor:holder.trailingAnchor constant:-16],
            [presentation.centerYAnchor constraintEqualToAnchor:holder.centerYAnchor]
        ]];
        [self add:holder to:rows group:FMWheelGroupBehavior];
    }
}

// v1.3.15: 背景浓度行——按住时把效果纱直接铺满当前界面（用户看到的正是
// 轮盘展开时背景的真实观感），拖动实时变深变浅/变浓变淡，松手落值、
// 纱 0.4 秒淡出。不弹假轮盘（1.3.14 的 bug：挂了轮盘预览 + 取整归零
// 拖不动，两处都根除）。
- (UIView *)alphaRow:(FMManager *)manager title:(NSString *)title key:(NSString *)key def:(CGFloat)def tag:(NSInteger)tag {
    UIStackView *s=[UIStackView new];
    s.axis=UILayoutConstraintAxisVertical;
    s.alignment=UIStackViewAlignmentFill;
    [manager settingValueSlider:s title:title key:key min:0 max:0.6 def:def tag:tag
                         format:^NSString *(CGFloat v){return [NSString stringWithFormat:@"%.0f%%",v*100];}];
    UIView *row=s.arrangedSubviews.count?s.arrangedSubviews.lastObject:[UIView new];
    UISlider *slider=[self firstSliderInView:row];
    if(slider) {
        slider.continuous=YES;
        [slider addTarget:self action:@selector(alphaSliderTouchDown:) forControlEvents:UIControlEventTouchDown];
        [slider addTarget:self action:@selector(alphaSliderChanged:) forControlEvents:UIControlEventValueChanged];
        [slider addTarget:self action:@selector(alphaSliderTouchUp:)
          forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    }
    return row;
}

// 铺纱：按住滑杆的瞬间把全屏纱放到设置窗口最上层（记录是压暗还是玻璃）。
- (void)alphaSliderTouchDown:(UISlider *)slider {
    if(slider.tag!=66 && slider.tag!=67) return;
    UIView *host=self.view.window;
    if(!host) return;
    [self removeAlphaVeil];
    BOOL dim=(slider.tag==66);
    UIView *veil=[[UIView alloc] initWithFrame:host.bounds];
    veil.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    veil.userInteractionEnabled=NO;
    veil.accessibilityLabel=@"背景浓度预览";
    CGFloat alpha=Clamp(slider.value,0,.6);
    veil.backgroundColor=[UIColor colorWithWhite:dim?0:1 alpha:alpha];
    [host addSubview:veil];
    self.alphaVeil=veil;
    self.alphaVeilDim=dim;
    FMLog(@"gesture-setting",[NSString stringWithFormat:@"veil-preview %@ %.2f",dim?@"dim":@"glass",alpha]);
}

// 收走残留的纱（rebuild/退页保险）。
- (void)removeAlphaVeil {
    [self.alphaVeil removeFromSuperview];
    self.alphaVeil=nil;
}

// 拖动：纱的颜色实时跟手（值取整 5% 由 manager 的 valueSliderChanged 完成，
// 这里只管纱的观感——用滑杆原始值，最顺滑）。
- (void)alphaSliderChanged:(UISlider *)slider {
    if(slider.tag!=66 && slider.tag!=67) return;
    UIView *veil=self.alphaVeil;
    if(!veil) return;
    CGFloat alpha=Clamp(slider.value,0,.6);
    veil.backgroundColor=[UIColor colorWithWhite:self.alphaVeilDim?0:1 alpha:alpha];
}

// 收纱：松手落值（调回 manager 的取整写偏好路径——tracking 已结束），
// 纱 0.4 秒淡出后移除。
- (void)alphaSliderTouchUp:(UISlider *)slider {
    if(slider.tag!=66 && slider.tag!=67) return;
    [[FMManager shared] valueSliderChanged:slider];
    UIView *veil=self.alphaVeil;
    if(!veil) return;
    self.alphaVeil=nil;
    [UIView animateWithDuration:.4 delay:0 options:UIViewAnimationOptionCurveEaseOut
                     animations:^{veil.alpha=0;}
                     completion:^(BOOL done){[veil removeFromSuperview];}];
}

// v1.3.12: 第二圈数量行——0（最左）= 自动，1-14 = 固定个数（构建时仍保
// 「至少比内圈多 2」）。continuous 跟手：拖动时预览里的双圈实时增减
// （updateWheelPreviewForSlider 传实时值），松手落值写偏好。
- (UIView *)outerCountRow:(FMManager *)manager {
    UIStackView *s=[UIStackView new];
    s.axis=UILayoutConstraintAxisVertical;
    s.alignment=UIStackViewAlignmentFill;
    [manager settingValueSlider:s title:@"第二圈应用数" key:FMHandleKey(self.view.window?:manager.window,@"wheelOuterCount") min:0 max:14 def:FMHandleFloat(self.view.window?:manager.window,@"wheelOuterCount",0) tag:FMWheelSliderTagOuterCount
                         format:^NSString *(CGFloat v){
        if(v<0.5) return @"自动";
        return [NSString stringWithFormat:@"%.0f 个",v];
    }];
    UIView *row=s.arrangedSubviews.count?s.arrangedSubviews.lastObject:[UIView new];
    UISlider *slider=[self firstSliderInView:row];
    if(slider) {
        slider.continuous=YES;
        // 拖动中实时预览（valueSliderChanged: 对 62 有 tracking 守卫不写偏好）。
        [slider addTarget:self action:@selector(outerSliderLive:) forControlEvents:UIControlEventValueChanged];
    }
    return row;
}

// 外圈滑杆拖动中：实时刷预览（双圈跟着变）+ 标签（自动/N 个）。
- (void)outerSliderLive:(UISlider *)slider {
    if(slider.tag!=FMWheelSliderTagOuterCount) return;
    [[FMManager shared] updateWheelPreviewForSlider:slider value:slider.value];
}

// ---- row builders (thin wrappers over FMManager's, wrapped in a card)

- (UIView *)valueRow:(FMManager *)manager title:(NSString *)title key:(NSString *)key
                  min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag
               format:(NSString *(^)(CGFloat))format {
    UIStackView *s=[UIStackView new];
    s.axis=UILayoutConstraintAxisVertical;
    s.alignment=UIStackViewAlignmentFill;
    [manager settingValueSlider:s title:title key:key min:min max:max def:def tag:tag format:format];
    return s.arrangedSubviews.count?s.arrangedSubviews.lastObject:[UIView new];
}

// v1.3.7: 把手样式专用行——和 valueRow 同一底座（manager 的 settingValueSlider），
// 但滑杆改成 continuous 且把拖动事件转给本页：拖动中实时刷新预览（值暂不写），
// 松手调回 manager 的 valueSliderChanged: 落值（此时 tracking 已结束，走完整的
// 取整 → 写偏好 → teardownEdgeHandle 路径，同轮盘滑杆的 release 模式）。
- (UIView *)handleRow:(FMManager *)manager title:(NSString *)title key:(NSString *)key
                  min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag
               format:(NSString *(^)(CGFloat))format {
    UIView *row=[self valueRow:manager title:title key:key min:min max:max def:def tag:tag format:format];
    // 从行里把滑杆翻出来（settingValueSlider 的结构：card → stack → row → slider）。
    UISlider *slider=[self firstSliderInView:row];
    if(slider) {
        slider.continuous=YES;
        [slider addTarget:self action:@selector(handleSliderChanged:) forControlEvents:UIControlEventValueChanged];
        [slider addTarget:self action:@selector(handleSliderReleased:)
          forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    }
    return row;
}

// 拖动中：实时把当前值喂给预览（不写偏好——valueSliderChanged: 对 55/56/57 有
// tracking 守卫，拖动中只刷标签）。
- (void)handleSliderChanged:(UISlider *)slider {
    if(slider.tag<55 || slider.tag>57) return;
    [self refreshHandlePreviewWithTag:slider.tag value:slider.value];
}

// 松手：调回 manager 的落值路径（取整、写偏好、拆真实把手、记日志），
// 再用落定值把预览定格。
- (void)handleSliderReleased:(UISlider *)slider {
    if(slider.tag<55 || slider.tag>57) return;
    [[FMManager shared] valueSliderChanged:slider];
    [self refreshHandlePreviewWithTag:slider.tag value:slider.value];
}

// 深度优先找行里的第一个 UISlider。
- (UISlider *)firstSliderInView:(UIView *)view {
    for(UIView *sub in view.subviews) {
        if([sub isKindOfClass:UISlider.class]) return (UISlider *)sub;
        UISlider *nested=[self firstSliderInView:sub];
        if(nested) return nested;
    }
    return nil;
}

- (UIView *)wheelRow:(FMManager *)manager title:(NSString *)title key:(NSString *)key
                 min:(CGFloat)min max:(CGFloat)max def:(CGFloat)def tag:(NSInteger)tag
              format:(NSString *(^)(CGFloat))format hint:(NSString *)hint {
    UIStackView *s=[UIStackView new];
    s.axis=UILayoutConstraintAxisVertical;
    s.alignment=UIStackViewAlignmentFill;
    [manager settingWheelLiveSlider:s title:title key:key min:min max:max def:def tag:tag format:format hint:hint];
    return s.arrangedSubviews.count?s.arrangedSubviews.lastObject:[UIView new];
}

- (UIView *)switchRow:(FMManager *)manager title:(NSString *)title key:(NSString *)key def:(BOOL)def tag:(NSInteger)tag {
    UIStackView *s=[UIStackView new];
    s.axis=UILayoutConstraintAxisVertical;
    s.alignment=UIStackViewAlignmentFill;
    [manager settingSwitch:s title:title key:key defaultValue:def tag:tag];
    UIView *row=s.arrangedSubviews.count?s.arrangedSubviews.lastObject:[UIView new];
    // v1.3.12 修复闪退：1.3.6 只在 row.subviews 第一层找 UISwitch，但实际
    // 结构是 card → 内层 stack → row → switch（第三层），永远找不到——
    // 「本页原地重建」从未生效，数量行全靠 manager 的跨页全局重建
    // （updateSettingsContent 重建整个导航栈）补场，闪退就出在那条链上。
    // 现在递归找到真正的 UISwitch，把本地监听真挂上。
    UISwitch *sw=[self firstSwitchInView:row];
    if(sw) {
        __weak typeof(self) weakSelf=self;
        [sw addTarget:weakSelf action:@selector(pageSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    }
    return row;
}

// 递归找行里的第一个 UISwitch（深度优先）。
- (UISwitch *)firstSwitchInView:(UIView *)view {
    for(UIView *sub in view.subviews) {
        if([sub isKindOfClass:UISwitch.class]) return (UISwitch *)sub;
        UISwitch *nested=[self firstSwitchInView:sub];
        if(nested) return nested;
    }
    return nil;
}

// 本页开关的重建监听：偏好已被 FMManager 的 switchChanged: 写好，
// 这里只负责把本页按新状态重建（保留展开的分组和滚动位置）。
// v1.3.16 修复「拨开关整个页面闪一下」：rebuild 末尾已经无动画把行铺好，
// 此前这里又跑一次动画版 applyVisibilityAnimated:YES——等于把展开分组的
// 全部行先拆掉、再带 0.32 秒弹簧动画加回去，整页行集体弹跳=闪一下。
// 现在只 rebuild 一次：依赖开关的行（第二圈数量/浓度行）瞬时出现/消失，
// 不闪。rebuilding 标志保留（重建重入保险丝）。
- (void)pageSwitchChanged:(UISwitch *)sw {
    if(self.rebuilding) return;
    self.rebuilding=YES;
    [self rebuild];
    self.rebuilding=NO;
}

// ---- accordion

// Puts the rows of the open group into its card, takes every other group's
// rows out, and turns the chevrons. Rows are added and removed rather than
// hidden (same reason as FMDockSettings: hiding an arranged subview twice
// leaves the stack holding it at no height for good).
- (void)applyVisibilityAnimated:(BOOL)animated {
    void (^apply)(void)=^{
        for(UIStackView *rows in self.groupStacks)
            while(rows.arrangedSubviews.count>1) [rows.arrangedSubviews.lastObject removeFromSuperview];
        for(NSDictionary *entry in self.bodyRows) {
            if([entry[@"group"] integerValue]!=self.openGroup) continue;
            UIStackView *rows=entry[@"stack"];
            UIView *row=entry[@"view"];
            row.alpha=1;
            [rows addArrangedSubview:row];
        }
        [self.chevrons enumerateObjectsUsingBlock:^(UIImageView *chevron,NSUInteger index,BOOL *stop){
            BOOL open=(NSInteger)index==self.openGroup;
            chevron.transform=open?CGAffineTransformMakeRotation(M_PI_2):CGAffineTransformIdentity;
            self.headers[index].accessibilityValue=open?@"已展开":@"已收起";
        }];
        // v1.3.7: 把手分组展开后（布局完成）画预览——addHandleRows 时卡片宽度
        // 还是零，画不了；这里等 stack 摆好再按已存偏好画一次。
        if(self.openGroup==FMWheelGroupHandle) {
            dispatch_async(dispatch_get_main_queue(),^{
                UIView *host=self.handlePreviewHost;
                if(!host || !host.superview) return;
                [host layoutIfNeeded];
                if(host.bounds.size.width>10) [self refreshHandlePreviewWithTag:0 value:0];
            });
        }
        if(animated) [self.view layoutIfNeeded];
    };
    if(!animated) { apply(); return; }
    [UIView animateWithDuration:.32 delay:0 usingSpringWithDamping:.9 initialSpringVelocity:0
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
        animations:apply completion:nil];
}

- (void)headerTapped:(UIControl *)header {
    NSInteger group=header.tag;
    BOOL opening=self.openGroup!=group;
    self.openGroup=opening?group:-1;
    [self applyVisibilityAnimated:YES];
}
@end
