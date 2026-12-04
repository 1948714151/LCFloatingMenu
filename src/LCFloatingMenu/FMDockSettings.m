// FMDockSettings.m — 侧栏（dock）设置页：分组手风琴、滑杆/开关/分段行、说明文字。
#import "FMInternal.h"

@implementation FMDockSettingsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"侧边栏";
    self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor=FMThemeColor(FMColorBackground);
    self.bodyRows=[NSMutableArray array];
    self.groupStacks=[NSMutableArray array];
    self.chevrons=[NSMutableArray array];
    self.headers=[NSMutableArray array];
    // Default closed to avoid visual clutter until the user chooses a group.
    self.openGroup=-1;
    FMDockPreviewView *preview=[FMDockPreviewView new];
    preview.translatesAutoresizingMaskIntoConstraints=NO;
    self.previewHeight=[preview.heightAnchor constraintEqualToConstant:190];
    preview.heightConstraint=self.previewHeight;
    __weak typeof(self) weakSelf=self;
    preview.onToggle=^(BOOL open) {
        weakSelf.stateControl.selectedSegmentIndex=open?1:0;
    };
    UISegmentedControl *state=[[UISegmentedControl alloc] initWithItems:@[@"收起",@"展开"]];
    state.translatesAutoresizingMaskIntoConstraints=NO;
    state.selectedSegmentIndex=0;
    state.accessibilityLabel=@"预览状态";
    [state addTarget:self action:@selector(previewStateChanged:) forControlEvents:UIControlEventValueChanged];
    UIScrollView *scroll=[UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints=NO;
    scroll.alwaysBounceVertical=YES;
    scroll.backgroundColor=UIColor.clearColor;
    [self.view addSubview:scroll];
    [self.view addSubview:preview];
    [self.view addSubview:state];
    UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [preview.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [preview.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [preview.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        self.previewHeight,
        [state.topAnchor constraintEqualToAnchor:preview.bottomAnchor constant:10],
        [state.leadingAnchor constraintEqualToAnchor:preview.leadingAnchor],
        [state.trailingAnchor constraintEqualToAnchor:preview.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:state.bottomAnchor constant:6],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    self.preview=preview;
    self.stateControl=state;
    self.scroll=scroll;
    [self rebuild];
}
// The card may take about half of the room, so the options stay in reach on a small phone.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // v1.3.2: applyBackdrop 已删——backdrop 属性全库无赋值点，原实现只是
    // 把 nil 从 nil 的 superlayer 上摘下来，恒为空操作的脚手架残留。
    BOOL wide=CGRectGetWidth(self.view.bounds)>CGRectGetHeight(self.view.bounds);
    CGFloat cap=Clamp(self.view.safeAreaLayoutGuide.layoutFrame.size.height*(wide?.45:.55),120,420);
    if(fabs(self.preview.maxHeight-cap)>.5) self.preview.maxHeight=cap;
}
// The page shows the bead itself, so the one floating over the settings steps aside.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    FMManager *manager=[FMManager shared];
    manager.dimensionsPreview=self.preview;
    manager.orbPreviewHost.hidden=YES;
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // A slider can still have its last value staged when the settings page
    // closes. Commit it now so the next adaptive Dock reads the chosen size.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(commitStagedSlider) object:nil];
    [self commitStagedSlider];
    FMManager *manager=[FMManager shared];
    if(manager.dimensionsPreview!=self.preview) return;
    manager.dimensionsPreview=nil;
    manager.orbPreviewHost.hidden=NO;
    [manager refreshOrbPreview];
}
- (void)rebuild {
    if(!self.isViewLoaded) return;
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
    stack.spacing=20;
    stack.translatesAutoresizingMaskIntoConstraints=NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    self.stack=stack;
    FMBeginPreferenceSnapshot();
    for(NSInteger group=0;group<FMDockGroupCount;group++) [self addGroup:(FMDockGroup)group];
    [self addResetCard];
    FMEndPreferenceSnapshot();
    [self applyVisibilityAnimated:NO];
    [self.preview reload];
    dispatch_async(dispatch_get_main_queue(), ^{
        if(self.scroll!=scroll || !scroll.window) return;
        [scroll layoutIfNeeded];
        CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height);
        [scroll setContentOffset:CGPointMake(0,MIN(offset,maxY)) animated:NO];
    });
}

// ---- rows
- (UIControl *)headerForGroup:(FMDockGroup)group {
    NSArray<NSString *> *titles=@[@"回弹",@"微珠",@"透明度",@"展开栏"];
    NSArray<NSString *> *symbols=@[@"arrow.left.and.right",@"capsule.portrait",@"circle.lefthalf.filled",@"square.grid.2x2"];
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
- (UIView *)sliderRow:(NSDictionary *)option {
    UILabel *title=FMDockLabelWithWeight(option[@"title"],14.5,UIFontWeightMedium,FMThemeColor(FMColorText));
    UILabel *value=FMDockLabelWithWeight(nil,13,UIFontWeightMedium,FMThemeColor(FMColorSecondary));
    value.font=[UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    value.textAlignment=NSTextAlignmentRight;
    [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line=[[UIStackView alloc] initWithArrangedSubviews:@[title,value]];
    line.axis=UILayoutConstraintAxisHorizontal;
    line.spacing=12;
    FMDockSlider *slider=[FMDockSlider new];
    [slider addTarget:self action:@selector(commitStagedSlider)
     forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    slider.option=option;
    slider.valueLabel=value;
    slider.minimumValue=[option[@"min"] floatValue];
    slider.maximumValue=[option[@"max"] floatValue];
    CGFloat current=FMDockStoredValue(option);
    slider.value=current;
    slider.tintColor=FMAccent();
    value.text=FMDockValueText(option,current);
    slider.accessibilityLabel=option[@"title"];
    slider.accessibilityValue=value.text;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *column=[[UIStackView alloc] initWithArrangedSubviews:@[line,slider]];
    column.axis=UILayoutConstraintAxisVertical;
    column.spacing=6;
    return FMDockRow(column,11,YES,0);
}
- (UIView *)switchRow:(NSString *)title key:(NSString *)key defaultValue:(BOOL)defaultValue {
    UILabel *label=FMDockLabelWithWeight(title,14.5,UIFontWeightMedium,FMThemeColor(FMColorText));
    FMDockSwitch *toggle=[FMDockSwitch new];
    toggle.key=key;
    toggle.on=BoolPref(key,defaultValue);
    toggle.onTintColor=FMSwitchGreen();
    toggle.accessibilityLabel=title;
    [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *line=[[UIStackView alloc] initWithArrangedSubviews:@[label,toggle]];
    line.axis=UILayoutConstraintAxisHorizontal;
    line.alignment=UIStackViewAlignmentCenter;
    line.spacing=12;
    return FMDockRow(line,10,YES,52);
}
- (UIView *)colorRow:(NSString *)title key:(NSString *)key defaultHex:(NSString *)defaultHex {
    UILabel *label=FMDockLabelWithWeight(title,14.5,UIFontWeightMedium,FMThemeColor(FMColorText));
    UIColorWell *well=[UIColorWell new];
    well.title=title;
    well.supportsAlpha=NO;
    NSString *hex=StringPref(key,defaultHex);
    well.selectedColor=FMFromHex(hex,0x3899FF);
    objc_setAssociatedObject(well,"FMColorKey",key,OBJC_ASSOCIATION_COPY_NONATOMIC);
    [well addTarget:self action:@selector(colorWellChanged:) forControlEvents:UIControlEventValueChanged];
    [well setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line=[[UIStackView alloc] initWithArrangedSubviews:@[label,well]];
    line.axis=UILayoutConstraintAxisHorizontal;
    line.alignment=UIStackViewAlignmentCenter;
    line.spacing=12;
    return FMDockRow(line,10,YES,52);
}
- (void)colorWellChanged:(UIColorWell *)well {
    NSString *key=objc_getAssociatedObject(well,"FMColorKey");
    if(!key) return;
    NSString *hex=FMHex(well.selectedColor);
    if(hex) SetPref(key,hex);
    [self.preview reload];
    if(self.dockSettingsChanged) self.dockSettingsChanged();
}
// A segmented choice under an optional title; the stored number is the chosen index.
- (UIView *)segmentRow:(NSString *)title items:(NSArray<NSString *> *)items key:(NSString *)key selected:(NSInteger)selected {
    FMDockSegments *control=[[FMDockSegments alloc] initWithItems:items];
    control.key=key;
    control.selectedSegmentIndex=selected;
    control.accessibilityLabel=title?:key;
    [control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    if(!title) return FMDockRow(control,10,YES,52);
    UIStackView *column=[[UIStackView alloc] initWithArrangedSubviews:@[FMDockLabelWithWeight(title,14.5,UIFontWeightMedium,FMThemeColor(FMColorText)),control]];
    column.axis=UILayoutConstraintAxisVertical;
    column.spacing=8;
    return FMDockRow(column,10,YES,52);
}
// Rows are recorded in the order they are written and go into their group's stack only
// while that group is open (see applyVisibilityAnimated:).
- (void)add:(UIView *)row to:(UIStackView *)rows group:(FMDockGroup)group when:(FMDockWhen)when {
    [self.bodyRows addObject:@{@"view":row,@"stack":rows,@"group":@(group),@"when":@(when)}];
}
- (void)addNote:(NSString *)text to:(UIStackView *)rows group:(FMDockGroup)group {
    [self add:FMDockRow(FMDockLabelWithWeight(text,12,UIFontWeightRegular,FMThemeColor(FMColorSecondary)),10,YES,0) to:rows group:group when:FMDockWhenAlways];
}
- (void)addSlider:(NSDictionary *)option to:(UIStackView *)rows group:(FMDockGroup)group when:(FMDockWhen)when {
    [self add:[self sliderRow:option] to:rows group:group when:when];
}

// ---- groups
- (void)addGroup:(FMDockGroup)group {
    UIStackView *rows=[UIStackView new];
    rows.axis=UILayoutConstraintAxisVertical;
    [rows addArrangedSubview:[self headerForGroup:group]];
    [self.groupStacks addObject:rows];
    switch(group) {
        case FMDockGroupPosition: [self addPositionRows:rows]; break;
        case FMDockGroupHandle: [self addHandleRows:rows]; break;
        case FMDockGroupOpacity: [self addOpacityRows:rows]; break;
        default: [self addTrayRows:rows]; break;
    }
    [self.stack addArrangedSubview:FMDockCard(rows)];
}
// The bead has no place to set here: it is dragged on the screen itself.
- (void)addPositionRows:(UIStackView *)rows {
    FMDockGroup group=FMDockGroupPosition;
    [self addSlider:FMDockOption(@"orbSnapDuration",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"orbSnapDamping",nil) to:rows group:group when:FMDockWhenAlways];
    [self addNote:@"微珠的位置不在这里调：在屏幕上直接把它拖到想放的地方，松手会吸到最近的一边。上面两项管松手吸边时的快慢和回弹。" to:rows group:group];
}
- (UIView *)handleCombinedRow {
    // v1.3.2: 「拉动水滴」选项已删（死旗标链，选了等于没选）——胶囊/水滴二选一。
    NSInteger selected = FMOrbHandleIsCapsule() ? 0 : 1;
    return [self segmentRow:nil items:@[@"胶囊",@"水滴"] key:@"orbHandleCombined" selected:selected];
}
- (void)addHandleRows:(UIStackView *)rows {
    FMDockGroup group=FMDockGroupHandle;
    [self add:[self handleCombinedRow] to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"orbHandleReach",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"orbDropletCurve",nil) to:rows group:group when:FMDockWhenDroplet];
    [self addSlider:FMDockOption(@"orbDropletExtend",nil) to:rows group:group when:FMDockWhenDroplet];
    [self addSlider:FMDockOption(@"orbDropletBase",nil) to:rows group:group when:FMDockWhenDroplet];
    [self addSlider:FMDockOption(@"orbHandleLength",nil) to:rows group:group when:FMDockWhenAlways];
    // Only the capsule has a corner setting.
    [self addSlider:FMDockOption(@"orbCapsuleCorner",nil) to:rows group:group when:FMDockWhenCapsule];
    [self addSlider:FMDockOption(@"orbSoftness",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"orbScale",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"orbGlowLength",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"orbGlowBrightness",nil) to:rows group:group when:FMDockWhenAlways];
    [self add:[self switchRow:@"发光呼吸灯" key:@"glowLine" defaultValue:YES] to:rows group:group when:FMDockWhenAlways];
    [self add:[self switchRow:@"装饰呼吸灯" key:@"blueBreathingLight" defaultValue:NO] to:rows group:group when:FMDockWhenAlways];
    [self add:[self colorRow:@"呼吸灯颜色" key:@"orbGlowColor" defaultHex:@"#3899FF"] to:rows group:group when:FMDockWhenAlways];
    UILabel *note=FMDockLabelWithWeight(nil,12,UIFontWeightRegular,FMThemeColor(FMColorSecondary));
    self.handleNote=note;
    [self applyHandleNote];
    [self add:FMDockRow(note,10,YES,0) to:rows group:group when:FMDockWhenAlways];
}
- (void)applyHandleNote {
    NSString *shape=FMOrbHandleIsCapsule()?
        @"圆角越小，顶边越平越方，调到最大接近正半圆；柔和度决定拉出时它和屏幕边缘之间那截水滴颈的长短。":
        @"凹角弧度与上下延长度控制水滴微珠两端与屏幕贴合的弧度与延展；柔和度越大，微珠和屏幕边缘连得越平缓。";
    NSString *lightNote=@"\n拉动水滴：向内拉时微珠会拉成水滴，拉够后松手展开菜单；未拉够会回弹。关闭后使用菜单跟手展开。\n发光呼吸灯：开启后线条带有发光光晕效果，关闭不影响呼吸灯闪烁。\n装饰呼吸灯：开启后微珠把手线条会一直呼吸闪烁，纯装饰美观（默认关闭）。\n呼吸灯颜色：自定义呼吸灯与光条线条的颜色，支持网格、光谱、滑块自由选取。";
    self.handleNote.text=[shape stringByAppendingString:lightNote];
}
- (void)addOpacityRows:(UIStackView *)rows {
    FMDockGroup group=FMDockGroupOpacity;
    [self addSlider:FMDockOption(@"idleAlpha",nil) to:rows group:group when:FMDockWhenAlways];
    [self add:[self switchRow:@"停手后自动淡化" key:@"idleFade" defaultValue:YES] to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"fadeDelay",nil) to:rows group:group when:FMDockWhenFade];
    [self addSlider:FMDockOption(@"fadedOpacity",nil) to:rows group:group when:FMDockWhenFade];
    [self addNote:@"停手一阵后，收起的微珠会慢慢淡到很淡，不挡视线；手一碰就亮回来。" to:rows group:group];
}
- (void)addTrayRows:(UIStackView *)rows {
    FMDockGroup group=FMDockGroupTray;
    [self add:[self switchRow:@"精简模式（单列图标）" key:@"compactMode" defaultValue:NO] to:rows group:group when:FMDockWhenAlways];
    [self add:[self switchRow:@"图标玻璃底座" key:@"iconFrame" defaultValue:NO] to:rows group:group when:FMDockWhenCompact];
    [self add:[self switchRow:@"上方常规圆角" key:@"roundedTop" defaultValue:YES] to:rows group:group when:FMDockWhenAlways];
    [self add:[self switchRow:@"预览底色跟随深浅" key:@"previewFollowsMode" defaultValue:YES] to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"panelScale",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"menuTopPadding",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"menuExtension",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"menuCornerRadius",nil) to:rows group:group when:FMDockWhenAlways];
    [self addSlider:FMDockOption(@"menuCurveSoftness",nil) to:rows group:group when:FMDockWhenAlways];
    // The two layouts each keep their own icon size; only the one in use shows.
    [self addSlider:FMDockOption(@"menuCompactIconSize",@"图标大小") to:rows group:group when:FMDockWhenCompact];
    [self addSlider:FMDockOption(@"menuListIconSize",@"图标大小") to:rows group:group when:FMDockWhenList];
    [self addSlider:FMDockOption(@"adaptiveDockIconSize",@"Dock 图标大小") to:rows group:group when:FMDockWhenAdaptive];
    [self add:[self segmentRow:@"弹出动画" items:@[@"逐个",@"一起",@"关"] key:@"popAnimation" selected:FMPopMode()]
           to:rows group:group when:FMDockWhenAlways];
    if(@available(iOS 26.0,*)) {
        [self add:[self segmentRow:@"材质" items:@[@"标准玻璃",@"透明玻璃"] key:@"clearGlass" selected:BoolPref(@"clearGlass",NO)?1:0]
               to:rows group:group when:FMDockWhenAlways];
    }
    [self addSlider:FMDockOption(@"glassTint",nil) to:rows group:group when:FMDockWhenAlways];
    [self addNote:@"「上方常规圆角」开着时菜单上方是普通圆角、只有下方顺着屏幕边缘扫出去；关掉则上下都是对称的贴合弧。「上方留白」默认是 0，也就是只让开头部本身；想松一点往右调，嫌这点也多就往左调成负数，整块内容会往上提，一直提到贴着顶边。「预览底色跟随深浅」让上面那张预览卡在夜间换成深色底，看玻璃更接近真机；关掉就一直是浅色。\n展开后，长按某个 App 再上下滑，一块玻璃镜片会跟着手指走，松手切换，拖出菜单外松手则取消。App 很多时，把手指推到列表上下边缘，列表会自己滚动。" to:rows group:group];
}
- (void)addResetCard {
    UIControl *button=[UIControl new];
    UIImageSymbolConfiguration *regular=[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    UIImageView *icon=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.counterclockwise" withConfiguration:regular]];
    icon.tintColor=UIColor.systemRedColor;
    icon.contentMode=UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints=NO;
    icon.userInteractionEnabled=NO;
    [button addSubview:icon];

    UILabel *label=FMDockLabelWithWeight(@"恢复默认",16,UIFontWeightSemibold,UIColor.systemRedColor);
    label.translatesAutoresizingMaskIntoConstraints=NO;
    label.userInteractionEnabled=NO;
    [button addSubview:label];

    [NSLayoutConstraint activateConstraints:@[
        [button.heightAnchor constraintEqualToConstant:52],
        [icon.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:20],
        [icon.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:26],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:button.trailingAnchor constant:-20],
        [label.centerYAnchor constraintEqualToAnchor:button.centerYAnchor]
    ]];
    button.accessibilityLabel=@"恢复默认";
    button.accessibilityTraits=UIAccessibilityTraitButton;
    [button addTarget:self action:@selector(confirmReset) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *rows=[UIStackView new];
    rows.axis=UILayoutConstraintAxisVertical;
    [rows addArrangedSubview:button];
    [self.stack addArrangedSubview:FMDockCard(rows)];
}

// ---- what shows
- (BOOL)whenHolds:(FMDockWhen)when {
    switch(when) {
        case FMDockWhenCapsule: return FMOrbHandleIsCapsule();
        case FMDockWhenDroplet: return !FMOrbHandleIsCapsule();
        case FMDockWhenFade: return BoolPref(@"idleFade",YES);
        case FMDockWhenCompact: return ![LCOrbitMultitask usesAdaptiveSwitcher] && BoolPref(@"compactMode",NO);
        case FMDockWhenList: return ![LCOrbitMultitask usesAdaptiveSwitcher] && !BoolPref(@"compactMode",NO);
        case FMDockWhenAdaptive: return [LCOrbitMultitask usesAdaptiveSwitcher];
        default: return YES;
    }
}
// Puts the rows of the open group that apply into their card, takes every other row out,
// and turns the chevrons. Rows are added and removed rather than hidden: hiding the same
// arranged subview twice leaves a stack view holding it at no height for good.
- (void)applyVisibilityAnimated:(BOOL)animated {
    void (^apply)(void)=^{
        FMBeginPreferenceSnapshot();
        for(UIStackView *rows in self.groupStacks)
            while(rows.arrangedSubviews.count>1) [rows.arrangedSubviews.lastObject removeFromSuperview];
        for(NSDictionary *entry in self.bodyRows) {
            if([entry[@"group"] integerValue]!=self.openGroup) continue;
            if(![self whenHolds:(FMDockWhen)[entry[@"when"] integerValue]]) continue;
            UIStackView *rows=entry[@"stack"];
            UIView *row=entry[@"view"];
            row.alpha=1;
            [rows addArrangedSubview:row];
        }
        FMEndPreferenceSnapshot();
        for(NSUInteger index=0;index<self.chevrons.count;index++) {
            BOOL open=(NSInteger)index==self.openGroup;
            self.chevrons[index].transform=open?CGAffineTransformMakeRotation(M_PI_2):CGAffineTransformIdentity;
            self.headers[index].accessibilityValue=open?@"已展开":@"已收起";
        }
        if(animated) [self.view layoutIfNeeded];
    };
    if(!animated) {
        apply();
        return;
    }
    [UIView animateWithDuration:.32 delay:0 usingSpringWithDamping:.9 initialSpringVelocity:0
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
        animations:apply completion:nil];
}

// ---- actions
// Opening a group shows the state it is about: the tray group the open drawer, the rest the docked bead.
- (void)headerTapped:(UIControl *)header {
    NSInteger group=header.tag;
    BOOL opening=self.openGroup!=group;
    self.openGroup=opening?group:-1;
    [self applyVisibilityAnimated:YES];
    if(!opening) return;
    BOOL wantsOpen=group==FMDockGroupTray;
    [self.preview setOpen:wantsOpen animated:YES];
    self.stateControl.selectedSegmentIndex=wantsOpen?1:0;
}
- (void)previewStateChanged:(UISegmentedControl *)control {
    [self.preview setOpen:control.selectedSegmentIndex==1 animated:YES];
}
- (void)sliderChanged:(FMDockSlider *)slider {
    NSDictionary *option=slider.option;
    CGFloat step=[option[@"step"] doubleValue],value=slider.value;
    if(step>0) value=round(value/step)*step;
    value=Clamp(value,[option[@"min"] doubleValue],[option[@"max"] doubleValue]);
    slider.value=value;
    slider.valueLabel.text=FMDockValueText(option,value);
    slider.accessibilityValue=slider.valueLabel.text;
    // The preview is what has to follow the finger, and it throttles its own rebuilds. The
    // bead and the rest of the page wait for the drag to end.
    FMStagePreference(option[@"key"],@(value));
    [self.preview reload];
    [self scheduleSliderCommit];
}
// The finger has stopped: the value reaches the configuration file and the bead is redrawn.
- (void)scheduleSliderCommit {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(commitStagedSlider) object:nil];
    [self performSelector:@selector(commitStagedSlider) withObject:nil afterDelay:.18];
}
- (void)commitStagedSlider {
    if(!FMHasStagedPreferences()) return;
    FMCommitStagedPreferences();
    if(self.dockSettingsChanged) self.dockSettingsChanged();
}
- (void)switchChanged:(FMDockSwitch *)toggle {
    SetPref(toggle.key,@(toggle.isOn));
    if([toggle.key isEqualToString:@"compactMode"]) FMLog(@"display-mode",toggle.isOn?@"icons":@"list");
    // The fade settings and the icon size follow these switches.
    [self applyVisibilityAnimated:YES];
    [self.preview reload];
    if(self.dockSettingsChanged) self.dockSettingsChanged();
}
- (void)segmentChanged:(FMDockSegments *)control {
    if([control.key isEqualToString:@"orbHandleCombined"]) {
        // v1.3.2: 「拉动水滴」选项已随死旗标链删除——orbDropletPull 只会被
        // 死代码读取，选了等于没选。三选一收成胶囊/水滴二选一。
        if(control.selectedSegmentIndex == 0) {
            SetPref(@"orbHandleStyle", @0);
        } else {
            SetPref(@"orbHandleStyle", @1);
        }
        [self applyHandleNote];
        [self applyVisibilityAnimated:YES];
        [self.preview reload];
        if(self.dockSettingsChanged) self.dockSettingsChanged();
        return;
    }
    SetPref(control.key,@(control.selectedSegmentIndex));
    // v1.3.2: orbHandleStyle 永假分支已删——没有任何 segment 控件再用它作
    // key（把手选择统一走 orbHandleCombined）。
    [self.preview reload];
    if(self.dockSettingsChanged) self.dockSettingsChanged();
    // Show what the pop-in setting does.
    if([control.key isEqualToString:@"popAnimation"]) {
        [self.preview replay];
        self.stateControl.selectedSegmentIndex=1;
    }
}
- (void)confirmReset {
    if(self.presentedViewController) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"恢复侧边栏的默认设置？"
        message:@"微珠、展开菜单、透明度和弹出动画都会回到默认，主题配色和其他设置不受影响。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf=self;
    [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[FMManager shared] resetDockSettings];
        [weakSelf rebuild];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

