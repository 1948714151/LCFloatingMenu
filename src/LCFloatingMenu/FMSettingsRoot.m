// FMSettingsRoot.m — 设置首页：分组卡片、备份/恢复配置、关于/版本、各分页入口。
#import "FMInternal.h"

// v1.3.18.37: 自更新检查。只在用户点"检查更新"时发一次请求，不轮询、不写盘。
// 版本信息和下载页都指向 GitHub Releases（tag 与 FM_MENU_VERSION 同名，如 1.3.18.37）。
static NSString * const FMUpdateLatestAPI=
    @"https://api.github.com/repos/1948714151/LCFloatingMenu/releases/latest";
static NSString * const FMUpdateReleasesPage=
    @"https://github.com/1948714151/LCFloatingMenu/releases/latest";

// 点分版本号逐段比较（"1.3.18.36" 这类格式）：只认整数段，段数不同按 0 补齐。
static NSComparisonResult FMCompareVersionTag(NSString *a, NSString *b) {
    a=a?:@"";
    b=b?:@"";
    if([a hasPrefix:@"v"]||[a hasPrefix:@"V"]) a=[a substringFromIndex:1];
    if([b hasPrefix:@"v"]||[b hasPrefix:@"V"]) b=[b substringFromIndex:1];
    NSArray<NSString*> *pa=[a componentsSeparatedByString:@"."];
    NSArray<NSString*> *pb=[b componentsSeparatedByString:@"."];
    NSUInteger n=MAX(pa.count,pb.count);
    for(NSUInteger i=0;i<n;i++) {
        NSInteger va=i<pa.count?pa[i].integerValue:0;
        NSInteger vb=i<pb.count?pb[i].integerValue:0;
        if(va!=vb) return va>vb?NSOrderedDescending:NSOrderedAscending;
    }
    return NSOrderedSame;
}

@implementation FMSettingsRootController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"设置";
    self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeAlways;
    self.view.backgroundColor=FMThemeColor(FMColorBackground);
    self.contentScroll=FMSettingsAddScrollView(self);
    [self rebuild];
}
- (UIControl *)navigationRow:(NSString *)name subtitle:(NSString *)subtitle
                     symbol:(NSString *)symbol badgeColor:(UIColor *)badgeColor action:(SEL)action {
    return FMSettingsNavigationRow(name,subtitle,symbol,badgeColor,self,action);
}
- (BOOL)isSettingsRootVisible {
    return self.isViewLoaded && self.view.window && !self.view.window.hidden &&
        self.navigationController.topViewController==self && !self.isBeingDismissed &&
        !self.navigationController.isBeingDismissed &&
        UIApplication.sharedApplication.applicationState==UIApplicationStateActive &&
        (!self.view.window.windowScene ||
         self.view.window.windowScene.activationState==UISceneActivationStateForegroundActive);
}
- (void)presentAlertTitle:(NSString *)title message:(NSString *)message {
    if(![self isSettingsRootVisible]) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
// v1.3.28: 手动检查更新改双通道。主通道走 GitHub Releases 网页跳转（不受 API
// 未登录每小时 60 次/IP 的限流，梯子共享 IP 常被 API 限流导致 403 检查失败），
// 跟随跳转后最终地址形如 .../releases/tag/1.3.28；若失败再自动用原 API 兜底。
// 只在用户点击时联网，不轮询、不写盘；失败弹窗列出两通道的具体原因便于排查。
- (void)checkForUpdate {
    if(self.presentedViewController) return;
    UIAlertController *wait=[UIAlertController alertControllerWithTitle:@"正在检查更新…"
        message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakself=self;
    __weak UIAlertController *weakWait=wait;
    __block BOOL finished=NO;
    void (^finish)(NSString *,NSString *,NSString *)=^(NSString *tag,NSString *webErr,NSString *apiErr){
        if(finished) return;
        finished=YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakself) strongSelf=weakself;
            UIAlertController *w=weakWait;
            void (^showResult)(void)=^{
                if(!strongSelf) return;
                if(tag.length) {
                    [strongSelf presentUpdateResultWithTag:tag];
                } else {
                    [strongSelf presentAlertTitle:@"检查失败"
                        message:[NSString stringWithFormat:@"网页通道：%@\nAPI 通道：%@\n\n大陆直连 GitHub 不稳定时，可把梯子切为全局模式或换个节点再试。",
                            webErr.length?webErr:@"未知错误",apiErr.length?apiErr:@"未执行"]];
                }
            };
            if(w && w.presentingViewController) [w dismissViewControllerAnimated:NO completion:showResult];
            else showResult();
        });
    };
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakself) strongSelf=weakself;
        if(!strongSelf || !strongSelf.isSettingsRootVisible) return;
        if(strongSelf.presentedViewController) return;
        [strongSelf presentViewController:wait animated:YES completion:nil];
    });
    [self queryLatestTagViaWebPage:^(NSString *tag,NSString *webErr){
        if(tag.length) { finish(tag,nil,nil); return; }
        [self queryLatestTagViaAPI:^(NSString *apiTag,NSString *apiErr){
            if(apiTag.length) finish(apiTag,nil,nil);
            else finish(nil,webErr,apiErr);
        }];
    }];
}
- (void)queryLatestTagViaWebPage:(void (^)(NSString *tag,NSString *errorText))completion {
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:FMUpdateReleasesPage]];
    request.timeoutInterval=15;
    [request setValue:@"LCFloatingMenu-UpdateCheck" forHTTPHeaderField:@"User-Agent"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data,NSURLResponse *response,NSError *error) {
        if(error) {
            completion(nil,[NSString stringWithFormat:@"%@（错误码 %ld）",
                error.localizedDescription?:@"网络无响应",(long)error.code]);
            return;
        }
        NSHTTPURLResponse *http=[response isKindOfClass:NSHTTPURLResponse.class]?(NSHTTPURLResponse *)response:nil;
        NSString *finalURL=response.URL.absoluteString?:@"";
        NSRange range=[finalURL rangeOfString:@"/tag/"];
        if(http.statusCode==200 && range.location!=NSNotFound) {
            NSString *tag=[finalURL substringFromIndex:range.location+range.length];
            NSRange cut=[tag rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]];
            if(cut.location!=NSNotFound) tag=[tag substringToIndex:cut.location];
            if(tag.length) { completion(tag,nil); return; }
        }
        completion(nil,[NSString stringWithFormat:@"状态码 %ld，最终地址：%@",
            (long)http.statusCode,finalURL]);
    }] resume];
}
- (void)queryLatestTagViaAPI:(void (^)(NSString *tag,NSString *errorText))completion {
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:FMUpdateLatestAPI]];
    request.timeoutInterval=15;
    [request setValue:@"LCFloatingMenu-UpdateCheck" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data,NSURLResponse *response,NSError *error) {
        if(error) {
            completion(nil,[NSString stringWithFormat:@"%@（错误码 %ld）",
                error.localizedDescription?:@"网络无响应",(long)error.code]);
            return;
        }
        NSHTTPURLResponse *http=[response isKindOfClass:NSHTTPURLResponse.class]?(NSHTTPURLResponse *)response:nil;
        id json=data.length?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        NSString *tag=[json isKindOfClass:NSDictionary.class]?json[@"tag_name"]:nil;
        if([tag isKindOfClass:NSString.class] && tag.length) {
            completion(tag,nil);
            return;
        }
        id msg=[json isKindOfClass:NSDictionary.class]?json[@"message"]:nil;
        if([msg isKindOfClass:NSString.class] && [msg length])
            completion(nil,[NSString stringWithFormat:@"HTTP %ld：%@",(long)http.statusCode,msg]);
        else
            completion(nil,[NSString stringWithFormat:@"HTTP %ld，返回内容无版本号",(long)http.statusCode]);
    }] resume];
}
- (void)presentUpdateResultWithTag:(NSString *)tag {
    if(![tag isKindOfClass:NSString.class] || !tag.length) return;
    if(FMCompareVersionTag(tag,FM_MENU_VERSION)!=NSOrderedDescending) {
        [self presentAlertTitle:@"已是最新版本"
            message:[NSString stringWithFormat:@"当前 v%@ 就是 GitHub 上的最新版本。",FM_MENU_VERSION]];
        return;
    }
    if(![self isSettingsRootVisible]) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"发现新版本"
        message:[NSString stringWithFormat:@"最新 %@，当前 v%@。\n下载新 dylib 后到 LiveContainer 的 Tweaks 页替换导入。",tag,FM_MENU_VERSION]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"去下载" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
        NSURL *page=[NSURL URLWithString:FMUpdateReleasesPage];
        UIApplication *app=UIApplication.sharedApplication;
        if(page && app) [app openURL:page options:@{} completionHandler:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"以后再说" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)backupConfigToiCloud {
    if(self.presentedViewController) return;
    NSDictionary *prefs=[[LCOrbitStorage preferences] dictionaryRepresentation];
    NSMutableDictionary *doc=[NSMutableDictionary dictionary];
    doc[@"name"]=@"LCFloatingMenu";
    doc[@"version"]=FM_MENU_VERSION;
    doc[@"exportTime"]=[NSDateFormatter localizedStringFromDate:[NSDate date]
                                                    dateStyle:NSDateFormatterMediumStyle
                                                    timeStyle:NSDateFormatterMediumStyle];
    doc[@"preferences"]=prefs?:@{};

    NSError *error=nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:doc
        options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:&error];
    if(!data || error) {
        [self presentAlertTitle:@"备份失败" message:error.localizedDescription?:@"JSON 序列化失败。"];
        return;
    }
    NSString *tempDir=NSTemporaryDirectory();
    NSString *file=[tempDir stringByAppendingPathComponent:@"LCFloatingMenu.json"];
    if(![data writeToFile:file options:NSDataWritingAtomic error:&error]) {
        [self presentAlertTitle:@"备份失败" message:error.localizedDescription?:@"写入临时文件失败。"];
        return;
    }
    self.isImportingConfig=NO;
    NSURL *fileURL=[NSURL fileURLWithPath:file];
    UIDocumentPickerViewController *picker=nil;
    if(@available(iOS 14.0, *)) {
        picker=[[UIDocumentPickerViewController alloc] initForExportingURLs:@[fileURL] asCopy:YES];
    } else {
        picker=[[UIDocumentPickerViewController alloc] initWithURL:fileURL inMode:UIDocumentPickerModeExportToService];
    }
    picker.delegate=self;
    picker.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)restoreConfigFromiCloud {
    if(self.presentedViewController) return;
    self.isImportingConfig=YES;
    UIDocumentPickerViewController *picker=nil;
    if(@available(iOS 14.0, *)) {
        id jsonType=[NSClassFromString(@"UTType") performSelector:@selector(typeWithIdentifier:) withObject:@"public.json"];
        if(jsonType) {
            picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[jsonType] asCopy:YES];
        } else {
            picker=[[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.json"] inMode:UIDocumentPickerModeImport];
        }
    } else {
        picker=[[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.json"] inMode:UIDocumentPickerModeImport];
    }
    picker.delegate=self;
    picker.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if(!self.isImportingConfig) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self presentAlertTitle:@"备份完成" message:@"配置已成功导出并保存到云端文件（覆盖为最新备份）。"];
        });
        return;
    }
    self.isImportingConfig=NO;
    NSURL *url=urls.firstObject;
    if(!url) return;
    BOOL security=[url startAccessingSecurityScopedResource];
    NSError *readError=nil;
    NSData *data=[NSData dataWithContentsOfURL:url options:0 error:&readError];
    if(security) [url stopAccessingSecurityScopedResource];

    if(!data || readError) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self presentAlertTitle:@"恢复失败" message:readError.localizedDescription?:@"无法读取所选备份文件。"];
        });
        return;
    }

    NSError *jsonError=nil;
    id parsed=[NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if(![parsed isKindOfClass:NSDictionary.class] || jsonError) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self presentAlertTitle:@"恢复失败" message:@"备份文件内容损坏或不是有效的 JSON 配置。"];
        });
        return;
    }

    NSDictionary *doc=(NSDictionary *)parsed;
    NSDictionary *prefs=[doc[@"preferences"] isKindOfClass:NSDictionary.class]?doc[@"preferences"]:doc;
    BOOL hasValidKey=NO;
    for(id k in prefs) {
        if([k isKindOfClass:NSString.class] &&
           ([(NSString *)k hasPrefix:@"LCFloatingMenu."] || [(NSString *)k hasPrefix:@"LCOrbit."])) {
            hasValidKey=YES;break;
        }
    }
    if(!hasValidKey) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self presentAlertTitle:@"恢复失败" message:@"备份文件中未发现有效的 LCFloatingMenu 配置项。"];
        });
        return;
    }

    LCOrbitPreferences *storage=[LCOrbitStorage preferences];
    NSUInteger importedCount=0;
    for(id key in prefs) {
        if(![key isKindOfClass:NSString.class]) continue;
        id val=prefs[key];
        [storage setObject:val forKey:(NSString *)key];
        importedCount++;
    }
    [storage synchronize];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        UIUserInterfaceStyle skin=FMMenuOverride();
        FMManager *mgr=[FMManager shared];
        mgr.overlayView.overrideUserInterfaceStyle=skin;
        if(mgr.settingsWindow) mgr.settingsWindow.overrideUserInterfaceStyle=skin;
        [mgr refreshUI];
        [self rebuild];
        [self presentAlertTitle:@"配置恢复成功"
            message:[NSString stringWithFormat:@"已成功从云端备份恢复 %lu 项自定义设置，并已即时生效！",(unsigned long)importedCount]];
    });
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    if(url) [self documentPicker:controller didPickDocumentsAtURLs:@[url]];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    self.isImportingConfig=NO;
}
- (void)openCompatibility {
    FMSettingsSectionController *detail=[[FMSettingsSectionController alloc] initWithSection:@"compatibility"];
    [self.navigationController pushViewController:detail animated:YES];
}
- (void)openApps {
    FMSettingsSectionController *detail=[[FMSettingsSectionController alloc] initWithSection:@"apps"];
    [self.navigationController pushViewController:detail animated:YES];
}
- (void)openDiagnostics {
    FMSettingsSectionController *detail=[[FMSettingsSectionController alloc] initWithSection:@"diagnostics"];
    [self.navigationController pushViewController:detail animated:YES];
}
// v1.3：插件管理中心接回共享插件页（查看 / 启停 / 共享 / 按 App 分配）。
// 游客里这一行也显示：进去会说明只能在 LC 主界面操作。
- (void)openSharedTweaks {
    LCOrbitSharedTweaksViewController *manager=
        [[LCOrbitSharedTweaksViewController alloc]
            initWithBackground:FMThemeColor(FMColorBackground)
            surface:FMThemeColor(FMColorSurface)
            text:FMThemeColor(FMColorText)
            secondary:FMThemeColor(FMColorSecondary)
            accent:FMAccent()];
    // v1.3.2: 插件管理中心常驻 LC 主界面——把微珠设置入口挂在这里，
    // 「系统（LC）+ 多任务开着」悬浮层退场时用户仍能进设置。
    __weak typeof(self) weakSelf=self;
    __weak LCOrbitSharedTweaksViewController *weakManager=manager;
    manager.pluginSettingsHandler=^{
        // handler 从插件管理中心的 didSelect 里同步触发：直接把设置首页
        // 压进它自己的导航栈（不依赖悬浮层，悬浮层退场时照样可用）。
        FMSettingsRootController *home=[FMSettingsRootController new];
        home.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc]
            initWithImage:[UIImage systemImageNamed:@"chevron.left"] style:UIBarButtonItemStylePlain
            target:weakSelf action:@selector(backFromPluginCenter)];
        home.navigationItem.leftBarButtonItem.accessibilityLabel=@"返回";
        [weakManager.navigationController pushViewController:home animated:YES];
    };
    [self.navigationController pushViewController:manager animated:YES];
    FMLog(@"settings-open",@"plugin-center");
}
// v1.3.2: 从插件管理中心压进来的设置首页的返回——导航栈自己 pop 回管理中心，
// 不走 closePresentedSettings（那套会拆 overlay 里的内嵌页，这里没有）。
- (void)backFromPluginCenter {
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)rebuild {
    if(!self.isViewLoaded || !self.contentScroll) return;
    self.view.backgroundColor=FMThemeColor(FMColorBackground);
    UIScrollView *scroll=self.contentScroll;
    CGFloat oldOffset=scroll.contentOffset.y;
    for(UIView *view in [scroll.subviews copy])
        if([view isKindOfClass:UIStackView.class]) [view removeFromSuperview];
    UIStackView *stack=[UIStackView new];
    stack.axis=UILayoutConstraintAxisVertical;
    stack.alignment=UIStackViewAlignmentFill;
    stack.spacing=12;
    stack.translatesAutoresizingMaskIntoConstraints=NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:18],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-18],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:18],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-36],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-36]
    ]];
    FMManager *manager=[FMManager shared];
    // Display/Appearance and Interaction are inline on the root settings
    // page. Less frequently used management sections navigate.
    [manager populateSettingsCategory:@"appearance" stack:stack];
    UIView *gap=[UIView new];[gap.heightAnchor constraintEqualToConstant:12].active=YES;
    [stack addArrangedSubview:gap];
    [manager populateSettingsCategory:@"behavior" stack:stack];
    UIView *secondGap=[UIView new];
    [secondGap.heightAnchor constraintEqualToConstant:12].active=YES;
    [stack addArrangedSubview:secondGap];
    [manager section:@"管理与支持" sub:nil in:stack];
    // v1.3.2: badge 颜色统一改系统色（自动适配深浅模式，清透不发闷），
    // 替换原先的硬编码 RGB（暗色下不变色的问题）。
    UIControl *apps=[self navigationRow:@"应用排序" subtitle:@"收藏、排序与独立设置"
                                symbol:@"square.stack.3d.up.fill"
                            badgeColor:UIColor.systemBlueColor
                                action:@selector(openApps)];
    [apps.heightAnchor constraintEqualToConstant:60].active=YES;
    UIControl *compatibility=[self navigationRow:@"应用兼容性" subtitle:@"按 App 选择兼容性启动方式"
        symbol:@"checkmark.shield.fill"
        badgeColor:UIColor.systemOrangeColor
        action:@selector(openCompatibility)];
    [compatibility.heightAnchor constraintEqualToConstant:60].active=YES;
    UIControl *logs=[self navigationRow:@"诊断日志" subtitle:@"导出和清除运行日志"
                                symbol:@"waveform.path.ecg.rectangle.fill"
                            badgeColor:UIColor.systemPurpleColor
                                action:@selector(openDiagnostics)];
    [logs.heightAnchor constraintEqualToConstant:60].active=YES;
    // v1.3：插件管理中心回到「管理与支持」。
    UIControl *plugins=[self navigationRow:@"插件管理中心" subtitle:@"查看、启停与共享插件"
                                symbol:@"puzzlepiece.extension.fill"
                            badgeColor:UIColor.systemIndigoColor
                                action:@selector(openSharedTweaks)];
    [plugins.heightAnchor constraintEqualToConstant:60].active=YES;
    NSMutableArray<UIView *> *mgmtRows=[NSMutableArray array];
    if(apps) [mgmtRows addObject:apps];
    if(compatibility) [mgmtRows addObject:compatibility];
    if(plugins) [mgmtRows addObject:plugins];
    if(logs) [mgmtRows addObject:logs];
    UIView *mgmtCard=FMCreateGroupedCard(mgmtRows,58);
    if(mgmtCard) [stack addArrangedSubview:mgmtCard];
    UIView *space=[UIView new];[space.heightAnchor constraintEqualToConstant:14].active=YES;
    [stack addArrangedSubview:space];
    [manager appendResetStyleRow:stack];
    // Keep About at the very bottom, below Reset as requested.
    UIView *aboutGap=[UIView new];
    [aboutGap.heightAnchor constraintEqualToConstant:14].active=YES;
    [stack addArrangedSubview:aboutGap];
    [manager section:@"配置与关于" sub:nil in:stack];
    // Diagnostics travel with the version row so a screenshot of Settings is
    // enough to tell which launch route the current process will take.
    NSInteger lcMulti=-1;
    SEL sharedSel=NSSelectorFromString(@"lcSharedDefaults");
    if([NSUserDefaults respondsToSelector:sharedSel]) {
        NSUserDefaults *shared=(NSUserDefaults *)[NSUserDefaults performSelector:sharedSel];
        lcMulti=[shared integerForKey:@"LCMultitaskMode"];
    }
    NSString *diag=[NSString stringWithFormat:@" · 本体%@ 多任务%@ %@ LC模式%ld",
        [LCOrbitHost isHostUI]?@"是":@"否",
        [LCOrbitMultitask isEnabled]?@"开":@"关",
        [LCOrbitMultitask usesNativeTaskWindows]?@"系统窗":@"虚拟窗",
        (long)lcMulti];
    NSString *version=[NSString stringWithFormat:@"v%@ · %@%@",FM_MENU_VERSION,FMCommitSummary(),diag];
    UIControl *versionRow=[self navigationRow:@"当前版本" subtitle:version
        symbol:@"info.circle.fill"
        badgeColor:UIColor.systemGrayColor
        action:NULL];
    [versionRow.heightAnchor constraintEqualToConstant:60].active=YES;
    // v1.3.18.37: 手动检查更新入口，紧跟版本行（都是"关于"语义）。
    UIControl *updateRow=[self navigationRow:@"检查更新"
        subtitle:@"检查 GitHub 上的新版本"
        symbol:@"arrow.triangle.2.circlepath"
        badgeColor:UIColor.systemGreenColor
        action:@selector(checkForUpdate)];
    [updateRow.heightAnchor constraintEqualToConstant:60].active=YES;
    UIControl *backupRow=[self navigationRow:@"备份配置"
        subtitle:@"导出并覆盖保存到 iCloud 云盘 (JSON)"
        symbol:@"icloud.and.arrow.up.fill"
        badgeColor:UIColor.systemBlueColor
        action:@selector(backupConfigToiCloud)];
    [backupRow.heightAnchor constraintEqualToConstant:60].active=YES;
    UIControl *restoreRow=[self navigationRow:@"恢复配置"
        subtitle:@"从 iCloud 云盘备份中选择并导入设置"
        symbol:@"icloud.and.arrow.down.fill"
        badgeColor:UIColor.systemOrangeColor
        action:@selector(restoreConfigFromiCloud)];
    [restoreRow.heightAnchor constraintEqualToConstant:60].active=YES;
    NSMutableArray<UIView *> *configRows=[NSMutableArray array];
    if(versionRow) [configRows addObject:versionRow];
    if(updateRow) [configRows addObject:updateRow];
    if(backupRow) [configRows addObject:backupRow];
    if(restoreRow) [configRows addObject:restoreRow];
    UIView *configCard=FMCreateGroupedCard(configRows,58);
    if(configCard) [stack addArrangedSubview:configCard];
    [manager note:@"" in:stack];
    dispatch_async(dispatch_get_main_queue(), ^{
        if(self.contentScroll!=scroll || !scroll.window) return;
        [scroll layoutIfNeeded];
        CGFloat maxY=MAX(0,scroll.contentSize.height-scroll.bounds.size.height);
        [scroll setContentOffset:CGPointMake(0,MIN(oldOffset,maxY)) animated:NO];
    });
}
@end
