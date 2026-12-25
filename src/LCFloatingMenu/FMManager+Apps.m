// FMManager+Apps.m — 应用：可见列表、排序/收藏/隐藏、应用页构建、启动与切换任务、关闭任务、回桌面。
// 纯搬家文件：方法体与 1.0.94 完全一致，实例变量和方法声明见 FMInternal.h。
#import "FMInternal.h"

@implementation FMManager (Apps)


- (UIView *)iconViewForApp:(NSDictionary*)app size:(CGFloat)size {
    UIButton *box=[UIButton buttonWithType:UIButtonTypeCustom];
    box.frame=CGRectMake(0,0,size,size);
    box.tag=9233; // The long-press scrub enlarges the icon under its lens.
    BOOL current=[LCOrbitGuestService isCurrentGuest:app];
    FMDrawAppIcon(box,app,size,current);
    objc_setAssociatedObject(box,@selector(switchFromRow:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [box addTarget:self action:@selector(switchFromRow:) forControlEvents:UIControlEventTouchUpInside];

    if(![app[@"builtin"] boolValue] && !current) {
        UILongPressGestureRecognizer *hold=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(appIconHold:)];
        hold.minimumPressDuration=0.45;
        objc_setAssociatedObject(hold,@selector(appIconHold:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [box addGestureRecognizer:hold];
    }
    return box;
}
- (void)toggleAppHide:(NSDictionary *)app {
    if(!app || [app[@"builtin"] boolValue] || [LCOrbitGuestService isCurrentGuest:app]) return;
    BOOL current=[app[@"hidden"] boolValue];
    BOOL target=!current;
    if(FMSetAppHidden(app, target)) {
        if(HapticStrength()>0) {
            if(@available(iOS 13.0, *)) {
                [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
            }
        }
        self.apps=InstalledAppsCached();
        [self draw];
    }
}
- (CGFloat)taskCloseSize {
    return 48/MAX(.50,self.panelContentScale?:1);
}
- (CGFloat)appRowHeight {
    return MAX(56,[self taskCloseSize]);
}
- (UIView *)appRow:(NSDictionary *)app {
    // Standard mode extends the drawer without changing its optical material.
    CGFloat height=[self appRowHeight];
    UIControl *row=[[UIControl alloc] initWithFrame:CGRectMake(0,0,216,height)];
    row.backgroundColor=UIColor.clearColor;
    row.layer.cornerRadius=17;
    // Localized contrast only under list text, not behind the entire glass.
    row.backgroundColor=[FMThemeColor(FMColorRow) colorWithAlphaComponent:
        FMHostUI()?(FMClearGlassEnabled()?.79:.88):FMReadableRowAlpha()];
    CGFloat iconSize=FMMenuStyleValue(@"menuListIconSize");
    UIView *icon=[self iconViewForApp:app size:iconSize];
    icon.frame=CGRectMake(12,(height-iconSize)*.5,iconSize,iconSize);
    [row addSubview:icon];
        UILabel *title=[self label:FMAppRowTitle(app) size:13 weight:UIFontWeightSemibold];
    title.translatesAutoresizingMaskIntoConstraints=NO;
    title.numberOfLines=1;
    title.lineBreakMode=NSLineBreakByTruncatingTail;
    [row addSubview:title];
    BOOL current=[LCOrbitGuestService isCurrentGuest:app];
    BOOL running=[LCOrbitMultitask isRunningGuest:app];
    UIImageView *arrow=[[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"chevron.right"]];
    arrow.translatesAutoresizingMaskIntoConstraints=NO;
    arrow.tintColor=FMThemeColor(FMColorText);
    arrow.contentMode=UIViewContentModeScaleAspectFit;
    arrow.hidden=running || current;
    [row addSubview:arrow];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],
        [title.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:arrow.leadingAnchor constant:-4],
        [arrow.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [arrow.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-4],
        [arrow.widthAnchor constraintEqualToConstant:18],
        [arrow.heightAnchor constraintEqualToConstant:18]
    ]];
    row.accessibilityLabel=FMAppCaption(app);
    row.accessibilityTraits=UIAccessibilityTraitButton;
    row.enabled=!current;
    objc_setAssociatedObject(row,@selector(switchFromRow:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [row addTarget:self action:@selector(switchFromRow:)
        forControlEvents:UIControlEventTouchUpInside];
    if(!running) return row;
    // Sibling controls keep close taps independent of the row's switch action.
    UIView *container=[[UIView alloc] initWithFrame:row.frame];
    CGFloat closeSize=[self taskCloseSize];
    row.frame=CGRectMake(0,0,container.bounds.size.width-closeSize-4,height);
    row.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [container addSubview:row];
    UIButton *close=[FMCloseHitButton buttonWithType:UIButtonTypeCustom];
    close.frame=CGRectMake(container.bounds.size.width-closeSize,(height-closeSize)*.5,
                           closeSize,closeSize);
    close.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;
    UIImageSymbolConfiguration *symbol=[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:symbol] forState:UIControlStateNormal];
    close.tintColor=UIColor.systemRedColor;
    close.accessibilityLabel=[@"关闭 " stringByAppendingString:FMAppCaption(app)];
    objc_setAssociatedObject(close,@selector(closeTaskFromButton:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [close addTarget:self action:@selector(closeTaskFromButton:) forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:close];
    return container;
}
- (NSArray<NSDictionary*> *)visibleApps {
    // Visibility is not launch eligibility. Keep the current app and blocked
    // entries; controls and the guest service independently guard execution.
    NSMutableArray *found=[self.apps mutableCopy] ?: [NSMutableArray array];
    NSArray *order=[HostDefaults() arrayForKey:Pref(@"menuOrder")];
    if([order isKindOfClass:NSArray.class] && order.count) {
        // indexOfObject: inside the comparator is a linear scan on an NSArray of
        // strings; a 50-app drawer then pays O(n log n * n) string comparisons.
        // Build the first-occurrence table once instead.
        NSMutableDictionary<NSString*,NSNumber*> *rank=[NSMutableDictionary dictionaryWithCapacity:order.count];
        for(NSUInteger i=0;i<order.count;i++) {
            id key=order[i];
            if([key isKindOfClass:NSString.class] && !rank[key]) rank[key]=@(i);
        }
        [found sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b){
            BOOL hiddenA=[a[@"hidden"] boolValue];
            BOOL hiddenB=[b[@"hidden"] boolValue];
            if(hiddenA!=hiddenB) return hiddenA?NSOrderedDescending:NSOrderedAscending;
            NSNumber *ar=rank[a[@"identity"] ?: a[@"path"] ?: @""];
            NSNumber *br=rank[b[@"identity"] ?: b[@"path"] ?: @""];
            // Read pre-fix preferences without merging new private/shared keys.
            if(!ar && a[@"path"]) ar=rank[a[@"path"]];
            if(!br && b[@"path"]) br=rank[b[@"path"]];
            NSUInteger ai=ar?ar.unsignedIntegerValue:NSNotFound;
            NSUInteger bi=br?br.unsignedIntegerValue:NSNotFound;
            if(ai!=bi) return ai<bi?NSOrderedAscending:NSOrderedDescending;
            return [a[@"title"] localizedStandardCompare:b[@"title"]];
        }];
    } else {
        [found sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b){
            BOOL hiddenA=[a[@"hidden"] boolValue];
            BOOL hiddenB=[b[@"hidden"] boolValue];
            if(hiddenA!=hiddenB) return hiddenA?NSOrderedDescending:NSOrderedAscending;
            return [a[@"title"] localizedStandardCompare:b[@"title"]];
        }];
    }
    // v1.3.18.30: 收藏置顶——稳定分块把勾选的应用连着排到最前（收藏块），未收藏的
    // 跟在后面，两块内部都保持上面排好的相对顺序。所以轮盘收藏固定位和抽屉顶部
    // 收藏条的先后完全不变，只是管理应用/抽屉里勾选的不再散着。
    NSArray<NSString *> *pins=[self favorites];
    if(pins.count) {
        NSSet<NSString *> *pinSet=[NSSet setWithArray:pins];
        NSMutableArray *favored=[NSMutableArray arrayWithCapacity:pins.count];
        NSMutableArray *rest=[NSMutableArray arrayWithCapacity:found.count];
        for(NSDictionary *app in found) {
            NSString *key=FMAppKey(app);
            NSString *path=[app[@"path"] isKindOfClass:NSString.class]?app[@"path"]:nil;
            BOOL fav=(key&&[pinSet containsObject:key])||(path&&[pinSet containsObject:path]);
            [(fav?favored:rest) addObject:app];
        }
        [favored addObjectsFromArray:rest];
        return favored;
    }
    return found;
}
// 记录当前活跃页面状态：若处于子 App 则记录该 App；若处于 LiveContainer 主页则记录 @"ui"
- (void)rememberCurrentApp {
    if(FMHostUI()) {
        if([LCOrbitMultitask isEnabled]) {
            id activeWin=[LCOrbitMultitask activeWindow];
            if(!activeWin) {
                // 无活跃子窗口时分两种情况，必须区分：
                // 1) 用户主动关闭了 App（走 forgetWindow，窗口从 TaskWindows 移除），
                //    此时应记录主页 —— 否则「关掉 App 回主页再杀后台」重进会错误拉起旧 App。
                // 2) 系统在后台回收子 App 窗口（只走 didHideWindow，窗口对象仍存活），
                //    此时不能覆盖原值 —— 否则「系统自动杀进程后」会丢记录只进主页。
                if([LCOrbitMultitask windows].count==0) SetPref(@"lastActiveAppKey",@"ui");
                return;
            }
            for(NSDictionary *app in (self.apps.count?self.apps:InstalledAppsCached())) {
                if([LCOrbitMultitask isCurrentGuest:app]) {
                    FMRememberOpenedApp(app);
                    return;
                }
            }
            SetPref(@"lastActiveAppKey",@"ui");
            return;
        } else {
            // 经典模式下的宿主环境即为 LiveContainer 主页
            SetPref(@"lastActiveAppKey",@"ui");
            return;
        }
    }
    // 处于子 App 内部环境
    for(NSDictionary *app in (self.apps.count?self.apps:InstalledAppsCached())) {
        if([LCOrbitGuestService isCurrentGuest:app]) {
            FMRememberOpenedApp(app);
            break;
        }
    }
}
- (NSArray<NSDictionary *> *)orderedAppsForMenu {
    NSArray<NSDictionary *> *apps=[self visibleApps];
    if(!BoolPref(@"recentAppsFirst",NO) || apps.count<2) return apps;
    id preference=[HostDefaults() objectForKey:Pref(@"recentOpenedAppKeys")];
    NSArray *recent=[preference isKindOfClass:NSArray.class]?preference:@[];
    NSMutableArray<NSDictionary *> *sorted=[apps mutableCopy];
    // The comparator used to call isCurrentGuest: twice per comparison (each one
    // realpaths two folders) plus two linear scans. Resolve all three keys once.
    NSMutableSet<NSValue *> *current=[[NSMutableSet alloc] initWithCapacity:apps.count];
    NSMutableDictionary<NSString *,NSNumber *> *recentRank=[NSMutableDictionary dictionaryWithCapacity:recent.count];
    NSMutableDictionary<NSValue *,NSNumber *> *manualRank=[NSMutableDictionary dictionaryWithCapacity:apps.count];
    NSMutableSet<NSValue *> *favored=[NSMutableSet setWithCapacity:apps.count];
    NSSet<NSString *> *pinSet=[NSSet setWithArray:[self favorites]];
    for(NSUInteger i=0;i<apps.count;i++) {
        NSDictionary *app=apps[i];
        if([LCOrbitGuestService isCurrentGuest:app])
            [current addObject:[NSValue valueWithPointer:(__bridge const void *)app]];
        NSString *key=FMAppKey(app);
        NSString *path=[app[@"path"] isKindOfClass:NSString.class]?app[@"path"]:nil;
        if((key&&[pinSet containsObject:key])||(path&&[pinSet containsObject:path]))
            [favored addObject:[NSValue valueWithPointer:(__bridge const void *)app]];
        if(key && !recentRank[key]) {
            NSUInteger recentIndex=[recent indexOfObject:key];
            if(recentIndex!=NSNotFound) recentRank[key]=@(recentIndex);
        }
        manualRank[[NSValue valueWithPointer:(__bridge const void *)app]]=@(i);
    }
    [sorted sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b) {
        // v1.3.18.30: 收藏置顶优先于「最近使用排前面」和隐藏分组——抽屉里勾选的也
        // 连着排最前，块内再按当前/最近/手动顺序。
        BOOL favA=[favored containsObject:[NSValue valueWithPointer:(__bridge const void *)a]];
        BOOL favB=[favored containsObject:[NSValue valueWithPointer:(__bridge const void *)b]];
        if(favA!=favB) return favA?NSOrderedAscending:NSOrderedDescending;
        BOOL hiddenA=[a[@"hidden"] boolValue];
        BOOL hiddenB=[b[@"hidden"] boolValue];
        if(hiddenA!=hiddenB) return hiddenA?NSOrderedDescending:NSOrderedAscending;
        BOOL currentA=[current containsObject:[NSValue valueWithPointer:(__bridge const void *)a]];
        BOOL currentB=[current containsObject:[NSValue valueWithPointer:(__bridge const void *)b]];
        if(currentA!=currentB) return currentA?NSOrderedAscending:NSOrderedDescending;
        NSNumber *ra=recentRank[FMAppKey(a)]?:nil, *rb=recentRank[FMAppKey(b)]?:nil;
        NSUInteger indexA=ra?ra.unsignedIntegerValue:NSNotFound;
        NSUInteger indexB=rb?rb.unsignedIntegerValue:NSNotFound;
        if(indexA!=indexB) return indexA<indexB?NSOrderedAscending:NSOrderedDescending;
        NSNumber *ma=manualRank[[NSValue valueWithPointer:(__bridge const void *)a]];
        NSNumber *mb=manualRank[[NSValue valueWithPointer:(__bridge const void *)b]];
        NSUInteger manualA=ma?ma.unsignedIntegerValue:NSNotFound;
        NSUInteger manualB=mb?mb.unsignedIntegerValue:NSNotFound;
        return manualA<manualB?NSOrderedAscending:manualA>manualB?NSOrderedDescending:NSOrderedSame;
    }];
    return sorted;
}
- (NSArray<NSString*> *)favorites {
    NSArray *v=[HostDefaults() arrayForKey:Pref(@"favoritePaths")];
    return [v isKindOfClass:NSArray.class]?v:@[];
}
// v1.3.18.25: 收藏的排列顺序改成跟随应用列表（管理应用里拖拽排好的 visibleApps 序），
// 不按收藏添加的先后。对不上任何应用的条目（已卸载/部分清单缺失）保留收藏时的相对
// 顺序排在最后，仍可在管理页显式移除。轮盘收藏固定位和抽屉顶部收藏条都用这份顺序，
// 两处位置一致、肌肉记忆才稳。
- (NSArray<NSString*> *)favoritesInListOrder {
    NSArray<NSString*> *pins=[self favorites];
    if(pins.count<2) return pins;
    NSMutableArray<NSString*> *sorted=[NSMutableArray arrayWithCapacity:pins.count];
    NSMutableSet<NSString*> *placed=[NSMutableSet setWithCapacity:pins.count];
    for(NSDictionary *app in [self visibleApps]) {
        NSString *key=FMAppKey(app);
        NSString *path=[app[@"path"] isKindOfClass:NSString.class]?app[@"path"]:nil;
        for(NSString *pin in pins) {
            if([placed containsObject:pin]) continue;
            if([key isEqualToString:pin]||(path&&[path isEqualToString:pin])) {
                [placed addObject:pin];
                [sorted addObject:pin];
                break;
            }
        }
    }
    for(NSString *pin in pins) if(![placed containsObject:pin]) [sorted addObject:pin];
    return sorted;
}
- (NSArray<NSString*> *)unavailableFavorites {
    // Guest inventories can be partial. Expose absent identities for explicit
    // removal without assuming that a missing entry has been uninstalled.
    NSMutableArray *missing=[NSMutableArray array];
    NSArray *apps=[self visibleApps];
    for(NSString *key in [self favorites]) {
        BOOL found=NO;
        for(NSDictionary *app in apps)
            if([key isEqualToString:FMAppKey(app)] || [key isEqualToString:app[@"path"]]) {
                found=YES;break;
            }
        if(!found) [missing addObject:key];
    }
    return missing;
}
- (void)appPage:(UIStackView *)stack {
    NSArray<NSDictionary*> *apps=[self orderedAppsForMenu];
    NSMutableArray<NSDictionary *> *normalApps=[NSMutableArray array];
    NSMutableArray<NSDictionary *> *hiddenApps=[NSMutableArray array];
    for(NSDictionary *app in apps) {
        if([app[@"hidden"] boolValue]) [hiddenApps addObject:app];
        else [normalApps addObject:app];
    }
    NSArray<NSDictionary *> *displayApps = apps;
    if(hiddenApps.count > 1 && !_hiddenAppsExpanded) {
        displayApps = normalApps;
    }

    if(BoolPref(@"compactMode",NO)) {
        if(hiddenApps.count >= 2 && _hiddenAppsExpanded) {
            [self addRow:[self compactHiddenCollapseBarWithCount:hiddenApps.count] height:22 to:stack];
        }
        for(NSDictionary *app in displayApps) {
            // Preserve the 63pt full-width hit area, independent of the
            // smaller 46pt icon and its painted backing.
            UIControl *row=[[UIControl alloc] initWithFrame:CGRectMake(0,0,88,63)];
            row.backgroundColor=UIColor.clearColor;
            // The 63pt row stays clickable, but its painted backing is inset
            // around the app icon so compact/single-task tiles feel lighter. The plate
            // used to be drawn in the LC host only; it is what gives an icon its seat on
            // the glass, so it is a setting now and a Guest gets one too.
            if(FMHostUI() && BoolPref(@"iconFrame",NO)) {
                UIView *backing=[UIView new];
                backing.translatesAutoresizingMaskIntoConstraints=NO;
                backing.backgroundColor=[FMThemeColor(FMColorRow) colorWithAlphaComponent:
                    FMClearGlassEnabled()?.64:.74];
                backing.layer.cornerRadius=14;
                backing.userInteractionEnabled=NO;
                [row addSubview:backing];
                [NSLayoutConstraint activateConstraints:@[
                    [backing.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
                    [backing.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                    [backing.widthAnchor constraintEqualToConstant:54],
                    [backing.heightAnchor constraintEqualToConstant:54]
                ]];
            }
            row.accessibilityLabel=FMAppCaption(app);
            row.accessibilityTraits=UIAccessibilityTraitButton;
            row.enabled=![LCOrbitGuestService isCurrentGuest:app];
            CGFloat iconSize=FMMenuStyleValue(@"menuCompactIconSize");
            UIView *icon=[self iconViewForApp:app size:iconSize];
            icon.translatesAutoresizingMaskIntoConstraints=NO;
            [row addSubview:icon];
            [NSLayoutConstraint activateConstraints:@[
                [icon.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
                [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                [icon.widthAnchor constraintEqualToConstant:iconSize],
                [icon.heightAnchor constraintEqualToConstant:iconSize]
            ]];
            objc_setAssociatedObject(row,@selector(switchFromRow:),
                                     app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [row addTarget:self action:@selector(switchFromRow:)
                forControlEvents:UIControlEventTouchUpInside];
            if([LCOrbitMultitask isRunningGuest:app]) {
                CGFloat closeSize=MIN(32,24/MAX(.70,self.panelContentScale?:1));
                UIView *container=[[UIView alloc] initWithFrame:CGRectMake(0,0,70,63)];
                // A bounded corner target preserves the icon's center for
                // switching and keeps running/nonrunning rows equally tall.
                row.translatesAutoresizingMaskIntoConstraints=NO;
                [container addSubview:row];
                [NSLayoutConstraint activateConstraints:@[
                    [row.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
                    [row.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
                    [row.topAnchor constraintEqualToAnchor:container.topAnchor],
                    [row.heightAnchor constraintEqualToConstant:63]
                ]];
                UIButton *close=[FMCloseHitButton buttonWithType:UIButtonTypeCustom];
                close.translatesAutoresizingMaskIntoConstraints=NO;
                close.contentHorizontalAlignment=UIControlContentHorizontalAlignmentRight;
                close.contentVerticalAlignment=UIControlContentVerticalAlignmentTop;
                UIImageSymbolConfiguration *symbol=[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
                [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:symbol] forState:UIControlStateNormal];
                close.tintColor=UIColor.systemRedColor;
                close.accessibilityLabel=[@"关闭 " stringByAppendingString:FMAppCaption(app)];
                objc_setAssociatedObject(close,@selector(closeTaskFromButton:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [close addTarget:self action:@selector(closeTaskFromButton:) forControlEvents:UIControlEventTouchUpInside];
                [container addSubview:close];
                [NSLayoutConstraint activateConstraints:@[
                    [close.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-2],
                    [close.topAnchor constraintEqualToAnchor:container.topAnchor],
                    [close.widthAnchor constraintEqualToConstant:closeSize],
                    [close.heightAnchor constraintEqualToConstant:closeSize]
                ]];
                [self addRow:container height:63 to:stack];
            } else [self addRow:row height:63 to:stack];
        }
        if(hiddenApps.count >= 2 && !_hiddenAppsExpanded) {
            CGFloat iconSize=FMMenuStyleValue(@"menuCompactIconSize");
            CGFloat totalHeight=(hiddenApps.count - 1) * 14.0 + iconSize;
            UIView *deck=[self compactHiddenAppsStackView:hiddenApps];
            [self addRow:deck height:totalHeight to:stack];
        }
    } else {
        if(hiddenApps.count >= 2 && _hiddenAppsExpanded) {
            [self addRow:[self standardHiddenCollapseBarWithCount:hiddenApps.count] height:26 to:stack];
        }
        for(NSDictionary *app in displayApps) {
            [self addRow:[self appRow:app] height:[self appRowHeight] to:stack];
        }
        if(hiddenApps.count >= 2 && !_hiddenAppsExpanded) {
            CGFloat rowHeight=[self appRowHeight];
            CGFloat totalHeight=(hiddenApps.count - 1) * 22.0 + rowHeight;
            UIView *deck=[self standardHiddenAppsStackView:hiddenApps];
            [self addRow:deck height:totalHeight to:stack];
        }
    }
    if(!apps.count) {
        UILabel *empty=[self label:@"暂无应用" size:13 weight:UIFontWeightMedium];
        empty.textAlignment=NSTextAlignmentCenter;
        empty.textColor=FMClearGlassEnabled()?FMThemeColor(FMColorText):FMThemeColor(FMColorSecondary);
        [self addRow:empty height:BoolPref(@"compactMode",NO)?68:[self appRowHeight] to:stack];
    }
}
- (void)buildAppHeader:(UIView *)glass {
    for(UIView *tile in self.appsHeaderTiles) [tile removeFromSuperview];
    self.appsHeaderGlass=glass;
    NSMutableArray<UIView *> *tiles=[NSMutableArray array];
    CGFloat w=glass.bounds.size.width, inner=w-24;
    // Favorites show icons only; app names remain available to VoiceOver.
    NSArray<NSDictionary *> *pinned=[self pinnedApps];
    BOOL compact=BoolPref(@"compactMode",NO);
    CGFloat gap=4,cell=(inner-gap*3)/4;
    // Fewer than four sit in the middle instead of leaving the whole gap at one end.
    CGFloat left=12+(inner-(cell*pinned.count+gap*(pinned.count?pinned.count-1:0)))*.5;
    for(NSUInteger i=0;i<pinned.count;i++) {
        NSDictionary *app=pinned[i];
        UIControl *tile=[[UIControl alloc] initWithFrame:
            CGRectMake(left+i*(cell+gap),[self menuHeadroom:compact]+2,cell,compact?48:40)];
        tile.backgroundColor=UIColor.clearColor;
        CGFloat iconSize=compact?40:32;
        UIView *icon=[self iconViewForApp:app size:iconSize];
        icon.frame=CGRectMake((cell-iconSize)*.5,4,iconSize,iconSize);
        icon.userInteractionEnabled=NO;
        [tile addSubview:icon];
        objc_setAssociatedObject(tile,@selector(switchFromRow:),app,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tile addTarget:self action:@selector(switchFromRow:) forControlEvents:UIControlEventTouchUpInside];
                tile.accessibilityLabel=FMAppCaption(app);
        tile.accessibilityTraits=UIAccessibilityTraitButton;
        tile.enabled=![LCOrbitGuestService isCurrentGuest:app];
        [FMGlassContent(glass) addSubview:tile];
        [tiles addObject:tile];
    }
    if(tiles.count) {
        CGFloat y=CGRectGetMaxY(tiles.lastObject.frame)+8;
        UIView *separator=FMMakeGlowSeparator(CGRectMake(12,y,inner,1.0));
        [FMGlassContent(glass) addSubview:separator];
        [tiles addObject:separator];
    }
    self.appsHeaderTiles=tiles;
}

- (void)toggleHiddenAppsExpansion {
    _hiddenAppsExpanded = !_hiddenAppsExpanded;
    FMHaptic(UIImpactFeedbackStyleLight,.40);
    [UIView transitionWithView:self.appsScroll duration:0.32 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        [self refreshAppsContent];
    } completion:nil];
}

- (UIView *)compactHiddenAppsStackView:(NSArray<NSDictionary *> *)hiddenApps {
    CGFloat iconSize=FMMenuStyleValue(@"menuCompactIconSize");
    CGFloat step=14.0;
    CGFloat totalHeight=(hiddenApps.count - 1) * step + iconSize;
    UIControl *stackControl=[UIControl new];
    stackControl.translatesAutoresizingMaskIntoConstraints=NO;
    stackControl.backgroundColor=UIColor.clearColor;

    for(NSInteger i=0; i<hiddenApps.count; i++) {
        NSDictionary *app=hiddenApps[i];
        UIView *icon=[self iconViewForApp:app size:iconSize];
        icon.translatesAutoresizingMaskIntoConstraints=NO;
        icon.userInteractionEnabled=NO;
        [stackControl addSubview:icon];

        [NSLayoutConstraint activateConstraints:@[
            [icon.centerXAnchor constraintEqualToAnchor:stackControl.centerXAnchor],
            [icon.topAnchor constraintEqualToAnchor:stackControl.topAnchor constant:i * step],
            [icon.widthAnchor constraintEqualToConstant:iconSize],
            [icon.heightAnchor constraintEqualToConstant:iconSize]
        ]];
    }
    stackControl.layer.shouldRasterize=YES;
    stackControl.layer.rasterizationScale=[UIScreen mainScreen].scale;
    [stackControl addTarget:self action:@selector(toggleHiddenAppsExpansion) forControlEvents:UIControlEventTouchUpInside];
    return stackControl;
}

- (UIView *)compactHiddenCollapseBarWithCount:(NSUInteger)count {
    UIControl *bar=[UIControl new];
    bar.translatesAutoresizingMaskIntoConstraints=NO;
    bar.backgroundColor=UIColor.clearColor;
    UIImageView *chevron=[[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"chevron.compact.up"]];
    chevron.translatesAutoresizingMaskIntoConstraints=NO;
    chevron.tintColor=FMThemeColor(FMColorSecondary);
    chevron.contentMode=UIViewContentModeScaleAspectFit;
    chevron.userInteractionEnabled=NO;
    [bar addSubview:chevron];
    [NSLayoutConstraint activateConstraints:@[
        [chevron.centerXAnchor constraintEqualToAnchor:bar.centerXAnchor],
        [chevron.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:24],
        [chevron.heightAnchor constraintEqualToConstant:20]
    ]];
    [bar addTarget:self action:@selector(toggleHiddenAppsExpansion) forControlEvents:UIControlEventTouchUpInside];
    return bar;
}

- (UIView *)standardHiddenAppsStackView:(NSArray<NSDictionary *> *)hiddenApps {
    CGFloat rowHeight=[self appRowHeight];
    CGFloat step=22.0;
    CGFloat totalHeight=(hiddenApps.count - 1) * step + rowHeight;
    UIControl *stackControl=[UIControl new];
    stackControl.translatesAutoresizingMaskIntoConstraints=NO;
    stackControl.backgroundColor=UIColor.clearColor;

    for(NSInteger i=0; i<hiddenApps.count; i++) {
        NSDictionary *app=hiddenApps[i];
        UIView *card=[self appRow:app];
        card.translatesAutoresizingMaskIntoConstraints=NO;
        card.userInteractionEnabled=NO;
        card.layer.borderWidth=0.5;
        card.layer.borderColor=[UIColor.whiteColor colorWithAlphaComponent:
                                FMMenuDark()?.20:.35].CGColor;
        [stackControl addSubview:card];

        [NSLayoutConstraint activateConstraints:@[
            [card.leadingAnchor constraintEqualToAnchor:stackControl.leadingAnchor],
            [card.trailingAnchor constraintEqualToAnchor:stackControl.trailingAnchor],
            [card.topAnchor constraintEqualToAnchor:stackControl.topAnchor constant:i * step],
            [card.heightAnchor constraintEqualToConstant:rowHeight]
        ]];
    }
    stackControl.layer.shouldRasterize=YES;
    stackControl.layer.rasterizationScale=[UIScreen mainScreen].scale;
    [stackControl addTarget:self action:@selector(toggleHiddenAppsExpansion) forControlEvents:UIControlEventTouchUpInside];
    return stackControl;
}

- (UIView *)standardHiddenCollapseBarWithCount:(NSUInteger)count {
    UIControl *bar=[UIControl new];
    bar.translatesAutoresizingMaskIntoConstraints=NO;
    bar.backgroundColor=UIColor.clearColor;

    UILabel *title=[self label:[NSString stringWithFormat:@"已隐藏应用 (%lu)", (unsigned long)count] size:11 weight:UIFontWeightMedium];
    title.translatesAutoresizingMaskIntoConstraints=NO;
    title.textColor=FMThemeColor(FMColorSecondary);
    title.userInteractionEnabled=NO;
    [bar addSubview:title];

    UIImageView *chevron=[[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:@"chevron.up"]];
    chevron.translatesAutoresizingMaskIntoConstraints=NO;
    chevron.tintColor=FMThemeColor(FMColorSecondary);
    chevron.contentMode=UIViewContentModeScaleAspectFit;
    chevron.userInteractionEnabled=NO;
    [bar addSubview:chevron];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:14],
        [title.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [chevron.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-14],
        [chevron.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:16],
        [chevron.heightAnchor constraintEqualToConstant:16]
    ]];

    [bar addTarget:self action:@selector(toggleHiddenAppsExpansion) forControlEvents:UIControlEventTouchUpInside];
    return bar;
}

// The apps pinned as favorites, at most four — the strip only fits four cells and any
// extra favorites keep working on the wheel. v1.3.18.25: the order follows the app list
// (favoritesInListOrder, i.e. the drag order in 管理应用), not the order they were pinned.
// Empty when every app is pinned: the strip is a shortcut into a longer list, and repeating
// the whole list above the rows would only say the same thing twice.
- (NSArray<NSDictionary *> *)pinnedApps {
    NSArray<NSDictionary *> *apps=[self visibleApps];
    NSMutableArray<NSDictionary *> *pinned=[NSMutableArray array];
    for(NSString *key in [self favoritesInListOrder]) for(NSDictionary *item in apps)
        if(([key isEqualToString:FMAppKey(item)] || [key isEqualToString:item[@"path"]]) && pinned.count<4) {
            [pinned addObject:item];
            break;
        }
    return pinned.count<apps.count?pinned:@[];
}
- (void)buildAppFooter:(UIView *)glass {
    BOOL compact=BoolPref(@"compactMode",NO);
    NSMutableArray<NSArray*> *items=[NSMutableArray array];
    if(compact) {
        [items addObject:@[@"house.fill",NSStringFromSelector(@selector(compactReturnHome)),@"返回首页"]];
        // AVKit's PiP close affordance varies across iOS versions. Give the
        // compact drawer an explicit stop control only while PiP is active.
        if([LCOrbitMultitask isPiPActive])
            [items addObject:@[@"pip.exit",NSStringFromSelector(@selector(closePictureInPicture)),@"关闭画中画"]];
    } else {
        if([LCOrbitMultitask isEnabled]) {
            [items addObject:@[@"house.fill",NSStringFromSelector(@selector(goHome)),@"返回 LC，保留运行任务"]];
            [items addObject:@[@"xmark.circle",NSStringFromSelector(@selector(closeMultitaskGuest)),@"关闭当前任务"]];
            if([LCOrbitMultitask isPiPActive])
                [items addObject:@[@"pip.exit",NSStringFromSelector(@selector(closePictureInPicture)),@"关闭画中画"]];
        }
        if(!FMHostUI()) {
            // v1.3.19: 「重新启动」按钮删除（开关已下线）。
            [items addObject:@[@"house.fill",NSStringFromSelector(@selector(goHome)),@"返回 LiveContainer"]];
        }
        [items addObjectsFromArray:@[
            @[@"gearshape.fill",NSStringFromSelector(@selector(openSettings)),@"设置"],
            @[self.left?@"chevron.compact.left":@"chevron.compact.right",NSStringFromSelector(@selector(toggle)),@"收起菜单"]
        ]];
    }
    CGFloat w=glass.bounds.size.width;
    CGFloat height=self.panelFooterHeight;
    UIView *footer=[[UIView alloc] initWithFrame:CGRectMake(compact?3:12,
                       glass.bounds.size.height-height-6-(compact?22:28),w-(compact?6:24),height)];
    footer.backgroundColor=UIColor.clearColor;
    footer.tag=9232; // The drawer pop-in animates its buttons one by one.
    [FMGlassContent(glass) addSubview:footer];
    if(compact) {
        // Keep one continuous drawer shell rather than nesting another
        // pill-shaped control panel inside it.
        UIView *separator=FMMakeGlowSeparator(CGRectMake(13,0,footer.bounds.size.width-26,1.0));
        [footer addSubview:separator];
    }
    CGFloat slot=compact?(height-4)/MAX(1,items.count):footer.bounds.size.width/items.count;
    for(NSUInteger i=0;i<items.count;i++) {
        NSArray *spec=items[i];
        CGRect hit=compact?
            CGRectMake(0,4+i*slot,footer.bounds.size.width,slot):
            CGRectMake(i*slot,0,slot,height);
        UIControl *button=[[UIControl alloc] initWithFrame:hit];
        button.backgroundColor=UIColor.clearColor;
        button.accessibilityLabel=spec[2];
        button.accessibilityTraits=UIAccessibilityTraitButton;
        button.accessibilityHint=@"轻触执行";
        CGFloat tileSize=compact?50:36;
        UIView *tile=[[UIView alloc] initWithFrame:
            CGRectMake((hit.size.width-tileSize)*.5,(hit.size.height-tileSize)*.5,
                       tileSize,tileSize)];
        if(!compact) {
            button.frame=CGRectOffset(tile.frame,hit.origin.x,hit.origin.y);
            tile.frame=button.bounds;
        }
        tile.layer.cornerRadius=tileSize*.26;
        tile.layer.cornerCurve=kCACornerCurveContinuous;
        tile.backgroundColor=compact?[UIColor.whiteColor colorWithAlphaComponent:FMMenuDark()?.10:.18]:FMClearGlassEnabled()?
            [FMThemeColor(FMColorTool) colorWithAlphaComponent:
                 UIAccessibilityIsReduceTransparencyEnabled()?.94:.48]:
            FMThemeColor(FMColorTool);
        tile.userInteractionEnabled=NO;
        tile.layer.borderWidth=.8;
        tile.layer.borderColor=[UIColor.whiteColor colorWithAlphaComponent:
                                  FMMenuDark()?.55:.28].CGColor;
        // The exact same optical tile size/radius rhythm as the Guest icons.
        tile.layer.shadowColor=UIColor.blackColor.CGColor;
        tile.layer.shadowOpacity=FMMenuDark()?.20:.09;
        tile.layer.shadowRadius=3;
        [button addSubview:tile];
        UIImageSymbolConfiguration *conf=[UIImageSymbolConfiguration
           configurationWithPointSize:compact?23:22 weight:UIImageSymbolWeightSemibold];
        UIImageView *glyph=[[UIImageView alloc] initWithImage:
                                     [UIImage systemImageNamed:spec[0] withConfiguration:conf]];
        glyph.frame=CGRectInset(tile.bounds,compact?12:7,compact?12:7);
        glyph.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        glyph.contentMode=UIViewContentModeScaleAspectFit;
        glyph.tintColor=compact?FMThemeColor(FMColorText):FMClearGlassEnabled()?FMThemeColor(FMColorText):FMAccent();
        glyph.userInteractionEnabled=NO;
        [tile addSubview:glyph];
        [button addTarget:self action:NSSelectorFromString(spec[1])
                    forControlEvents:UIControlEventTouchUpInside];
        if([spec[0] isEqualToString:@"house.fill"]) {
            UILongPressGestureRecognizer *homeHold=[[UILongPressGestureRecognizer alloc]
                initWithTarget:self action:@selector(holdHomeButton:)];
            homeHold.minimumPressDuration=0.38;
            [button addGestureRecognizer:homeHold];
        }
        [footer addSubview:button];
    }
}

// v1.3.18.28: 收藏点击拆两段。pinApp: + toggleFavoriteForApp: 只碰偏好（刻意不碰
// UIKit，macOS 的 run-jit-favorites-tests.sh 提取这一段做行为测试），UI 更新全部收到
// updateFavoriteViewsForApp:favored:。原来点击一次就 refreshUI 全量重建设置页，
// 应用多时每点一下重画全部行的图标，明显卡顿；现在只原地换被点行的圆圈。
- (void)pinApp:(UIControl *)button {
    [self toggleFavoriteForApp:objc_getAssociatedObject(button,@selector(pinApp:))];
}
- (void)toggleFavoriteForApp:(NSDictionary *)app {
    NSString *path=FMAppKey(app);
    if(!path.length) return;
    NSMutableArray *pins=[[self favorites] mutableCopy];
    BOOL favored;
    if([pins containsObject:path] || [pins containsObject:app[@"path"]]) {
        [pins removeObject:path];[pins removeObject:app[@"path"]];
        favored=NO;
    }
    else {
        // v1.3.18.25: 收藏数量不限（原来是第 5 个弹「常用应用已满」被拒）。多出来的
        // 收藏照常生效：抽屉顶部收藏条只显示列表序最靠前的 4 个，轮盘固定位只认内圈
        // 槽位数（多的按普通应用排），都不影响继续收藏。
        [pins addObject:path];
        favored=YES;
    }
    SetPref(@"favoritePaths",pins);
    [self updateFavoriteViewsForApp:app favored:favored];
}
- (void)removeFavorite:(UIControl *)button {
    NSString *key=objc_getAssociatedObject(button,@selector(removeFavorite:));
    if(!key.length) return;
    NSMutableArray *pins=[[self favorites] mutableCopy];
    if(![pins containsObject:key]) return;
    [pins removeObject:key];
    SetPref(@"favoritePaths",pins);
    [self refreshUI];
    if(_sortWheelPreviewActive) [self refreshSortWheelPreview];
}
// v1.3.2: promoteApp: 已删——全库零调用（排序已由 sortDrag 拖拽排序接管）。
- (void)invalidatePendingLaunch {
    self.launchGeneration++;
    self.launchPending=NO;
}
// ---- v1.3.18.28: 收藏的 UIKit 层（整行轻触 + 原地换圆圈），不参与 macOS 行为测试提取 ----
// 管理应用整行轻触 = 收藏/取消。原来只有左侧圆圈可点，点行内其他位置（图标、
// 名称、右侧空白）全是死区，得瞄准小圆圈才行。
- (void)manageRowTap:(UITapGestureRecognizer *)tap {
    UIView *row=tap.view;
    // 收藏圈是按钮，有自己的 TouchUpInside。按钮区域的触摸在这里直接跳过，否则
    // 按钮和整行手势各触发一次 = 点了两次，收藏等于没切换。tap.cancelsTouchesInView
    // 是 NO，按钮自己的点击照常送达。
    UIView *hit=[row hitTest:[tap locationInView:row] withEvent:nil];
    for(UIView *view=hit;view && view!=row;view=view.superview)
        if([view isKindOfClass:UIControl.class]) return;
    [self toggleFavoriteForApp:objc_getAssociatedObject(row,@selector(sortDrag:))];
}
// 收藏变化后的轻量 UI 刷新：只原地重画被点行的收藏圆圈，抽屉顶部收藏条按需轻刷。
// 轮盘固定位是打开时现铺的、「未显示的收藏」分区只随不可见收藏变化，都不用动。
- (void)updateFavoriteViewsForApp:(NSDictionary *)app favored:(BOOL)favored {
    for(UIView *row in self.manageRows) {
        if(objc_getAssociatedObject(row,@selector(sortDrag:))!=app) continue;
        for(UIView *sub in row.subviews) if([sub isKindOfClass:UIControl.class] &&
            objc_getAssociatedObject(sub,@selector(pinApp:)))
            [self configureSelection:(UIButton *)sub app:app favored:favored];
        break;
    }
    [self placeToggledAppAtFavoredBoundary:app];
    if(self.isOpen && self.panel) [self requestAppsRefresh];
    if(_sortWheelPreviewActive) [self refreshSortWheelPreview];
}
// ---- v1.3.18.30: 收藏置顶（勾选连成一片排最前）----
// 收藏/取消后把被点的应用挪到「除它以外最后一个收藏」的后面（没有其他收藏就放
// 最前）：新收藏落收藏块末尾（不动第 1 个收藏的正中槽位），取消收藏贴在收藏块后面
// 第一个。然后把菜单顺序落盘，管理应用的行挪到新位置——只挪行、不重建设置页，
// 保持 1.3.18.28 的秒响应。
- (void)placeToggledAppAtFavoredBoundary:(NSDictionary *)app {
    NSString *key=FMAppKey(app);
    if(!key.length) return;
    NSMutableArray<NSDictionary *> *target=[[self visibleApps] mutableCopy];  // 已按收藏置顶分块
    NSUInteger found=NSNotFound;
    for(NSUInteger i=0;i<target.count;i++)
        if([FMAppKey(target[i]) isEqualToString:key]) { found=i; break; }
    if(found==NSNotFound) return;
    NSDictionary *moving=target[found];
    [target removeObjectAtIndex:found];
    NSSet<NSString *> *pinSet=[NSSet setWithArray:[self favorites]];
    NSUInteger insert=0;
    for(NSUInteger i=0;i<target.count;i++) {
        NSDictionary *item=target[i];
        NSString *k=FMAppKey(item);
        NSString *p=[item[@"path"] isKindOfClass:NSString.class]?item[@"path"]:nil;
        if((k&&[pinSet containsObject:k])||(p&&[pinSet containsObject:p])) insert=i+1;
    }
    [target insertObject:moving atIndex:insert];
    NSMutableArray<NSString *> *order=[NSMutableArray arrayWithCapacity:target.count];
    for(NSDictionary *item in target) [order addObject:FMAppKey(item)];
    SetPref(@"menuOrder",order);
    [self snapManageRowsToItems:target animated:YES];
}
// 把管理应用的行按 items 顺序摆进组里：在位的行不动，只挪错位的（通常一行）。
// 拖拽落点跨界后的归组由 visibleApps 的收藏置顶分块 + 拖完的设置页重建自动完成，
// 这里只服务点击收藏这条秒响应路径。
- (void)snapManageRowsToItems:(NSArray<NSDictionary *> *)items animated:(BOOL)animated {
    if(!self.manageRows.count) return;
    UIStackView *group=(UIStackView *)self.manageRows.firstObject.superview;
    if(![group isKindOfClass:UIStackView.class]) return;
    NSMutableDictionary<NSString *,UIView *> *rowByKey=[NSMutableDictionary dictionaryWithCapacity:self.manageRows.count];
    for(UIView *row in self.manageRows) {
        NSDictionary *rowApp=objc_getAssociatedObject(row,@selector(sortDrag:));
        NSString *rowKey=FMAppKey(rowApp);
        if(rowKey) rowByKey[rowKey]=row;
    }
    NSMutableArray<UIView *> *targetRows=[NSMutableArray arrayWithCapacity:items.count];
    for(NSDictionary *item in items) {
        UIView *row=rowByKey[FMAppKey(item)];
        if(row) [targetRows addObject:row];
    }
    BOOL moved=NO;
    for(NSUInteger i=0;i<targetRows.count;i++) {
        if([group.arrangedSubviews indexOfObjectIdenticalTo:targetRows[i]]==i) continue;
        [group insertArrangedSubview:targetRows[i] atIndex:i];
        moved=YES;
    }
    self.manageRows=[[NSMutableArray alloc] initWithArray:group.arrangedSubviews];
    if(!moved || !animated) return;
    [group layoutIfNeeded];
    [UIView animateWithDuration:.23 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionCurveEaseInOut
        animations:^{ [group layoutIfNeeded]; } completion:nil];
}
// 收藏圆圈的图标和无障碍状态统一在这里画：建行时和点击后原地换图标共用一套。
- (void)configureSelection:(UIButton *)selection app:(NSDictionary *)app favored:(BOOL)favored {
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
}
- (void)launchApp:(NSDictionary *)app {
    NSUUID *dockToken=[LCOrbitTaskSwitcher dockLaunchTokenForApp:app];
    UIWindowScene *scene=self.settingsWindow.windowScene?:self.window.windowScene;
    LCOrbitContext *context=self.orbitContext;
    if(self.launchPending || !context || !scene ||
       ![[LCOrbitCore sharedCore] isModuleEnabled:@"FloatingMenu"] ||
       scene.activationState!=UISceneActivationStateForegroundActive ||
       UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) {
        [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
        return;
    }
    // Reserve before publishing events that may reenter.
    // A mode change must cancel this request rather than choose a new backend.
    NSUInteger generation=++self.launchGeneration;
    self.launchPending=YES;
    BOOL multitask=[LCOrbitMultitask isEnabled],systemMenu=[LCOrbitMultitask usesSystemMenu];
    self.launchMultitaskMode=multitask;
    self.launchSystemMenuMode=systemMenu;
    BOOL hostUI=FMHostUI();
    NSString *guestID=[GuestID() copy]?:@"";
    NSDictionary *target=[app copy];
    // Persist before launch: classic switching may destroy this Guest process.
    [self persistAppsScroll];
    FMLog(@"switch-request",FMAppKey(target));
    {
        typeof(self) manager=self;
        if(manager.launchGeneration!=generation || !manager.launchPending) {
            [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
            return;
        }
        UIWindowScene *currentScene=manager.settingsWindow.windowScene?:manager.window.windowScene;
        if(manager.orbitContext!=context || currentScene!=scene ||
           scene.activationState!=UISceneActivationStateForegroundActive ||
           UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
           ![[LCOrbitCore sharedCore] isModuleEnabled:@"FloatingMenu"] ||
           [LCOrbitMultitask isEnabled]!=multitask || [LCOrbitMultitask usesSystemMenu]!=systemMenu ||
           FMHostUI()!=hostUI || ![(GuestID()?:@"") isEqualToString:guestID]) {
            [manager invalidatePendingLaunch];
            [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
            FMLog(@"switch-cancelled",@"launch-context-changed");
            return;
        }
        NSError *error=nil;
        [LCOrbitTaskSwitcher beginDockLaunch:dockToken];
        BOOL accepted=[LCOrbitGuestService launchGuest:target error:&error];
        if(manager.launchGeneration!=generation) {
            [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
            return;
        }
        manager.launchPending=NO;
        if(!accepted) {
            [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
            FMLog(@"switch-rejected",error.localizedDescription);
            [manager showMessage:@"暂不可切换" details:error.localizedDescription];
            return;
        }
        FMRememberOpenedApp(target);
        FMLog(@"switch-accepted",multitask?@"host-multitask":@"classic");
        manager.isOpen=NO;[manager draw];
    }
}
- (void)showMultitaskMenuExpanded:(BOOL)expanded {
    FMBeginPreferenceSnapshot();
    @try {
    if(![LCOrbitMultitask isEnabled]) return;
    [self installIfPossible];
    if(!self.window || self.settingsWindow) return;
    if([LCOrbitMultitask usesSystemMenu]) { [self draw];return; }
    self.apps=InstalledAppsCached();self.page=@"apps";
    [self rememberCurrentApp];
    if(expanded && [self usesAdaptiveDrawer]) { [self presentAdaptiveDrawer];return; }
    if(expanded && !self.isOpen) {
        [self loadAppsScroll];
        self.isOpen=YES;
    }
    if(self.isOpen && self.appsScroll && self.panel) [self requestAppsRefresh];
    else [self draw];
    } @finally { FMEndPreferenceSnapshot(); }
}
- (void)launchPath:(NSString *)path uuid:(NSString *)uuid {
    [self persistAppsScroll];
    FMLog(@"switch-request",[path isEqualToString:@"ui"]?@"return-home":@"new-guest");
    if([path isEqualToString:@"ui"]) {
        sHasAttemptedAutoLaunch=YES;
    }
    if(![path isEqualToString:@"ui"] &&
       ![LCOrbitGuestService isEligibleGuestPath:path uuid:uuid]) {
        FMLog(@"switch-rejected",@"guest-ineligible");
        [self showMessage:@"不可安全切换" details:@"目标 App 不存在、已锁定、需要 JIT，或补丁需要在 LC 中重新签名。请先返回 LC 启动。"];
        return;
    }
    NSError *error=nil;
    // The service revalidates eligibility before invoking LC's launcher.
    if(![LCOrbitGuestService launchGuestPath:path uuid:uuid error:&error]) {
        FMLog(@"switch-rejected",error.domain?:@"unknown");
        NSString *title=error.code==LCOrbitGuestErrorIneligible?@"不可安全切换":@"切换失败";
        [self showMessage:title details:error.localizedDescription?:@"启动失败"];
        return;
    }
    if(![path isEqualToString:@"ui"]) for(NSDictionary *app in self.apps) {
        if([app[@"path"] isEqualToString:path] && [app[@"uuid"] isEqualToString:uuid]) {
            FMRememberOpenedApp(app);break;
        }
    }
    FMLog(@"switch-accepted",@"LCOrbitGuestService");
}

- (void)checkAutoLaunchLastAppIfNeeded {
    // 仅在 LiveContainer 宿主前台界面有效，Guest App 内部不触发
    if(!FMHostUI()) return;
    // 检查用户是否开启了“启动自动打开上次应用”
    if(!BoolPref(@"autoLaunchLastApp",NO)) return;
    // 单次进程生命周期内只触发一次
    if(sHasAttemptedAutoLaunch) return;
    sHasAttemptedAutoLaunch=YES;

    NSString *lastAppKey=StringPref(@"lastActiveAppKey",nil);
    if(!lastAppKey.length || [lastAppKey isEqualToString:@"ui"] || [lastAppKey isEqualToString:@"builtin/SideStore"]) {
        FMLog(@"auto-launch-skip",@"last-page-was-home");
        return;
    }

    __weak typeof(self) weakSelf=self;
    // 延迟 0.35 秒，等待 LiveContainer 宿主界面与 Scene 彻底完成前台就绪
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        typeof(self) manager=weakSelf;
        if(!manager) return;
        // 若已不再处于宿主 UI，或正在拉起/处于设置页面，则安全取消
        if(!FMHostUI() || manager.launchPending || manager.settingsWindow) return;

        NSArray<NSDictionary *> *allApps=InstalledAppsCached();
        NSDictionary *target=nil;
        for(NSDictionary *app in allApps) {
            if([FMAppKey(app) isEqualToString:lastAppKey] || [app[@"identity"] isEqualToString:lastAppKey]) {
                target=app;
                break;
            }
        }

        if(!target) {
            FMLog(@"auto-launch-skip",@"app-not-found-or-deleted");
            return;
        }

        // 安全检查：如果该 App 已被隐藏、锁定、不可启动或需要 JIT 等，则留在首页
        if(![target[@"launchable"] boolValue] || [target[@"locked"] boolValue] || [target[@"hidden"] boolValue]) {
            FMLog(@"auto-launch-blocked",target[@"status"]?:@"not-launchable");
            return;
        }

        [manager installIfPossible];
        FMLog(@"auto-launch-exec",FMAppKey(target));
        [manager launchApp:target];
    });
}
- (void)openBuiltinSideStore {
    [self persistAppsScroll];
    NSError *error=nil;
    if(![LCOrbitGuestService launchBuiltInSideStoreWithError:&error]) {
        FMLog(@"sidestore-failed",error.domain?:@"unknown");
        NSString *title=error.code==LCOrbitGuestErrorSideStoreMissing?@"SideStore 不可用":@"切换失败";
        [self showMessage:title details:error.localizedDescription?:@"SideStore 启动失败"];
        return;
    }
    FMLog(@"sidestore-launch",@"one-shot builtinSideStore selected token");
}
- (void)compactReturnHome {
    // Compact mode has one explicit Home action. Never treat it as a
    // collapse-only control or ask for the standard-mode confirmation.
    [self persistAppsScroll];
    FMLog(@"compact-home",FMHostUI()?@"host":@"guest");
    SetPref(@"lastActiveAppKey",@"ui");
    sHasAttemptedAutoLaunch=YES;
    if([LCOrbitMultitask isEnabled]) {
        [LCOrbitMultitask showHome];
        self.isOpen=NO;
        [self draw];
        return;
    }
    if(FMHostUI()) {
        // The host already displays LC's home; dismiss the drawer.
        if(self.isOpen) [self toggle];
        return;
    }
    [self launchPath:@"ui" uuid:nil];
}
- (void)goHome {
    SetPref(@"lastActiveAppKey",@"ui");
    sHasAttemptedAutoLaunch=YES;
    if([LCOrbitMultitask isEnabled]) {
        [LCOrbitMultitask showHome];self.isOpen=NO;[self draw];
        return;
    }
    if(FMHostUI()) {
        [self toggle];
        return;
    }
    [self confirmTitle:@"返回 LiveContainer？" action:^{
        [self launchPath:@"ui" uuid:nil];
    }];
}
- (void)closeApp:(NSDictionary *)app sender:(UIControl *)sender collapse:(BOOL)collapse {
    NSDictionary *target=[app copy];
    if(!target || ![LCOrbitMultitask isRunningGuest:target]) {
        FMLog(@"task-close-rejected",@"not-running-or-stale");
        [self showMessage:@"任务未运行" details:@"应用已退出或运行状态已变化，没有关闭其他任务。"];
        return;
    }
    [self persistAppsScroll];
    NSError *error=nil;
    if(![LCOrbitMultitask closeGuest:target error:&error]) {
        FMLog(@"task-close-rejected",error.localizedDescription?:@"unknown");
        [self showMessage:@"关闭任务失败" details:error.localizedDescription?:@"请稍后重试。"];
        return;
    }
    sender.enabled=NO;
    FMLog(@"task-close-requested",FMAppKey(target));
    if(collapse) { self.isOpen=NO;[self draw]; }
}
- (void)closeTaskFromButton:(UIControl *)sender {
    NSDictionary *app=objc_getAssociatedObject(sender,@selector(closeTaskFromButton:));
    [self closeApp:app sender:sender collapse:NO];
}
- (void)closePictureInPicture {
    NSError *error=nil;
    if(![LCOrbitMultitask stopPiPIfActive:&error]) {
        FMLog(@"pip-close-rejected",error.localizedDescription?:@"not-active");
        [self showMessage:@"关闭画中画失败" details:error.localizedDescription?:@"画中画可能已经结束。"];
        return;
    }
    FMLog(@"pip-close-requested",nil);
    self.isOpen=NO;
    [self draw];
}
- (void)closeMultitaskGuest {
    if([LCOrbitMultitask usesNativeTaskWindows]) {
        NSString *sceneIdentifier=self.window.windowScene.session.persistentIdentifier;
        for(NSDictionary *task in [LCOrbitMultitask runningTasks]) {
            if(!sceneIdentifier || ![task[@"sceneIdentifier"] isEqual:sceneIdentifier]) continue;
            NSError *error=nil;
            if([LCOrbitMultitask closeTask:task error:&error]) {self.isOpen=NO;[self draw];}
            else [self showMessage:@"关闭任务失败" details:error.localizedDescription];
            return;
        }
        [self showMessage:@"没有当前任务" details:@"当前窗口没有正在运行的 App。"];return;
    }
    for(NSDictionary *app in self.apps)
        if([LCOrbitMultitask isCurrentGuest:app]) {
            [self closeApp:app sender:nil collapse:YES];return;
        }
    [self showMessage:@"没有当前任务" details:@"先从微珠打开或切回一个 App。"];
}
- (void)switchFromRow:(UIControl *)sender {
    NSDictionary *app=objc_getAssociatedObject(sender,@selector(switchFromRow:));
    [self switchToApp:app];
}
- (void)switchToApp:(NSDictionary *)app {
    if(!app)return;
    NSUUID *dockToken=[LCOrbitTaskSwitcher dockLaunchTokenForApp:app];
    if([LCOrbitGuestService isCurrentGuest:app]) {
        [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
        return;
    }
    if(![app[@"builtin"] boolValue] && ![app[@"launchable"] boolValue]) {
        [LCOrbitTaskSwitcher cancelDockLaunch:dockToken];
        NSString *detail=app[@"status"] ?: @"请从 LC 启动。";
        if([app[@"hidden"] boolValue]) {
            detail=@"App 已隐藏无法开启，请解除隐藏状态或去 LiveContainer 验证启用";
        } else if([app[@"locked"] boolValue]) {
            detail=@"App 已上锁，请在 LiveContainer 解除锁定状态";
        } else if([detail isEqualToString:@"需要 JIT"]) {
            detail=@"已开启 JIT，请在 LiveContainer 主页启用";
        }
        [self showMessage:@"暂不可切换" details:detail];
        return;
    }
    if([app[@"builtin"] boolValue]) {
        [self confirmTitle:@"切换到 SideStore？" action:^{ [self openBuiltinSideStore]; }];
        return;
    }
    [self confirmTitle:[NSString stringWithFormat:@"切换到 %@？",app[@"title"]] action:^{
        [self launchApp:app];
    } cancellation:^{[LCOrbitTaskSwitcher cancelDockLaunch:dockToken];}];
}

@end

