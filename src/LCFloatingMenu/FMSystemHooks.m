// FMSystemHooks.m — 系统钩子：屏幕常亮守卫、横竖屏解锁、窗口方向布局同步。
#import "FMKit.h"

@interface UIApplication (FMScreenAwakeGuard)
- (void)fm_setIdleTimerDisabled:(BOOL)disabled;
@end

@implementation UIApplication (FMScreenAwakeGuard)
- (void)fm_setIdleTimerDisabled:(BOOL)disabled {
    if(FMShouldEnforceScreenAwake()) {
        [self fm_setIdleTimerDisabled:YES];
        return;
    }
    [self fm_setIdleTimerDisabled:disabled];
}
@end


UIInterfaceOrientationMask FMCurrentSupportedOrientations(UIViewController *vc) {
    if(!BoolPref(@"unlockOrientation", YES)) {
        return UIInterfaceOrientationMaskPortrait;
    }
    if(BoolPref(@"lockBanRightLandscape", YES)) {
        // 锁定禁「右横屏」= 禁灵动岛朝右（手机顺时针躺倒、home 在左）：
        // 只放行竖屏 + 灵动岛朝左。iOS 命名坑：UIInterfaceOrientationLandscapeLeft
        // 的物理姿态恰恰是灵动岛朝右（home 在左），LandscapeRight 是灵动岛朝左（home 在右），
        // 与用户视角的左右正好相反——1.3.17 写成 Portrait|LandscapeLeft，实际禁的是
        // 灵动岛朝左，与 UI 文案「锁定禁右横屏」相反；1.3.18 起以灵动岛朝向为准。
        return (UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscapeRight);
    }
    // 关闭锁定后，竖屏与两个横屏方向都放行
    return (UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscapeRight | UIInterfaceOrientationMaskLandscapeLeft);
}

@interface UIViewController (FMOrientationUnlock)
- (UIInterfaceOrientationMask)fm_supportedInterfaceOrientations;
- (UIInterfaceOrientationMask)fm___supportedInterfaceOrientations;
- (UIInterfaceOrientationMask)fm__supportedInterfaceOrientations;
- (UIInterfaceOrientation)fm_preferredInterfaceOrientationForPresentation;
- (BOOL)fm_shouldAutorotate;
- (BOOL)fm_shouldAutorotateToInterfaceOrientation:(NSInteger)orientation;
- (void)fm_viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
@end

@implementation UIViewController (FMOrientationUnlock)
- (UIInterfaceOrientationMask)fm_supportedInterfaceOrientations {
    return FMCurrentSupportedOrientations(self);
}
- (UIInterfaceOrientationMask)fm___supportedInterfaceOrientations {
    return FMCurrentSupportedOrientations(self);
}
- (UIInterfaceOrientationMask)fm__supportedInterfaceOrientations {
    return FMCurrentSupportedOrientations(self);
}
- (UIInterfaceOrientation)fm_preferredInterfaceOrientationForPresentation {
    if(BoolPref(@"unlockOrientation", YES)) {
        UIDeviceOrientation dev = UIDevice.currentDevice.orientation;
        // 与禁右横屏 mask 对齐（dev 与 interface 的 Left/Right 命名相反）：
        // 灵动岛朝右 = dev LandscapeRight = interface LandscapeLeft，锁定时回落竖屏；
        // 灵动岛朝左 = dev LandscapeLeft = interface LandscapeRight，恒可选。
        if(dev == UIDeviceOrientationLandscapeRight) {
            if(!BoolPref(@"lockBanRightLandscape", YES)) {
                return UIInterfaceOrientationLandscapeLeft;
            }
            return UIInterfaceOrientationPortrait;
        }
        if(dev == UIDeviceOrientationLandscapeLeft) {
            return UIInterfaceOrientationLandscapeRight;
        }
        return UIInterfaceOrientationPortrait;
    }
    return [self fm_preferredInterfaceOrientationForPresentation];
}
- (BOOL)fm_shouldAutorotate {
    if(BoolPref(@"unlockOrientation", YES)) {
        return YES;
    }
    return [self fm_shouldAutorotate];
}
- (BOOL)fm_shouldAutorotateToInterfaceOrientation:(NSInteger)orientation {
    if(BoolPref(@"unlockOrientation", YES)) {
        // 与禁右横屏 mask 对齐：竖屏 + 灵动岛朝左（interface LandscapeRight）恒放行，
        // 灵动岛朝右（interface LandscapeLeft）只在解锁锁定后放行。
        if(orientation == UIInterfaceOrientationPortrait || orientation == UIInterfaceOrientationLandscapeRight) {
            return YES;
        }
        if(!BoolPref(@"lockBanRightLandscape", YES) && orientation == UIInterfaceOrientationLandscapeLeft) {
            return YES;
        }
        return NO;
    }
    return [self fm_shouldAutorotateToInterfaceOrientation:orientation];
}
- (void)fm_viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [self fm_viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    if(BoolPref(@"unlockOrientation", YES)) {
        if(coordinator) {
            [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> _Nonnull context) {
                FMEnsureWindowOrientationLayout();
            } completion:^(id<UIViewControllerTransitionCoordinatorContext> _Nonnull context) {
                FMEnsureWindowOrientationLayout();
            }];
        } else {
            FMEnsureWindowOrientationLayout();
        }
    }
}
@end

UIInterfaceOrientationMask FMHooked_appDelegate_supportedInterfaceOrientations(id self, SEL _cmd, UIApplication *application, UIWindow *window) {
    if(BoolPref(@"unlockOrientation", YES)) {
        return FMCurrentSupportedOrientations(nil);
    }
    SEL origSel = NSSelectorFromString(@"fm_orig_supportedInterfaceOrientationsForWindow:");
    if([self respondsToSelector:origSel]) {
        return ((UIInterfaceOrientationMask(*)(id, SEL, id, id))objc_msgSend)(self, origSel, application, window);
    }
    return UIInterfaceOrientationMaskPortrait;
}

void FMHookAppDelegate(id<UIApplicationDelegate> delegate) {
    if(!delegate) return;
    Class cls = [delegate class];
    SEL sel = @selector(application:supportedInterfaceOrientationsForWindow:);
    SEL origSel = NSSelectorFromString(@"fm_orig_supportedInterfaceOrientationsForWindow:");
    if([cls instancesRespondToSelector:origSel]) return;
    Method origMethod = class_getInstanceMethod(cls, sel);
    if(origMethod) {
        class_addMethod(cls, origSel, method_getImplementation(origMethod), method_getTypeEncoding(origMethod));
        method_setImplementation(origMethod, (IMP)FMHooked_appDelegate_supportedInterfaceOrientations);
    } else {
        class_addMethod(cls, sel, (IMP)FMHooked_appDelegate_supportedInterfaceOrientations, "Q@:@@");
    }
}

@interface UIApplication (FMOrientationUnlock)
- (void)fm_setDelegate:(id<UIApplicationDelegate>)delegate;
- (UIInterfaceOrientationMask)fm_supportedInterfaceOrientationsForWindow:(UIWindow *)window;
@end

@implementation UIApplication (FMOrientationUnlock)
- (void)fm_setDelegate:(id<UIApplicationDelegate>)delegate {
    if(delegate) FMHookAppDelegate(delegate);
    [self fm_setDelegate:delegate];
}
- (UIInterfaceOrientationMask)fm_supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    if(BoolPref(@"unlockOrientation", YES)) {
        return FMCurrentSupportedOrientations(nil);
    }
    return [self fm_supportedInterfaceOrientationsForWindow:window];
}
@end

void FMEnsureWindowOrientationLayout(void) {
    if(!BoolPref(@"unlockOrientation", YES)) return;
    static BOOL isEnsuring = NO;
    if(isEnsuring) return;
    isEnsuring = YES;
    
    @try {
        UIScreen *screen = UIScreen.mainScreen;
        if(!screen) { isEnsuring = NO; return; }
        CGSize screenSize = screen.bounds.size;
        CGFloat portraitW = MIN(screenSize.width, screenSize.height);
        CGFloat portraitH = MAX(screenSize.width, screenSize.height);
        
        BOOL isLandscape = NO;
        BOOL allowRightLandscape = !BoolPref(@"lockBanRightLandscape", YES);
        // 与禁右横屏 mask 对齐：灵动岛朝左（interface LandscapeRight）恒算横屏，
        // 灵动岛朝右（interface LandscapeLeft）只在解锁锁定后算横屏。
        if(@available(iOS 13.0, *)) {
            for(UIScene *s in UIApplication.sharedApplication.connectedScenes) {
                if([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) {
                    UIInterfaceOrientation orient = ((UIWindowScene *)s).interfaceOrientation;
                    if(orient == UIInterfaceOrientationLandscapeRight || (allowRightLandscape && orient == UIInterfaceOrientationLandscapeLeft)) {
                        isLandscape = YES;
                        break;
                    }
                }
            }
        }
        if(!isLandscape) {
            UIDeviceOrientation dev = UIDevice.currentDevice.orientation;
            if(dev == UIDeviceOrientationLandscapeLeft || (allowRightLandscape && dev == UIDeviceOrientationLandscapeRight)) {
                isLandscape = YES;
            }
        }
        
        // 关键防护：竖屏状态下（包括应用启动）绝对不干涉 Window 布局，直接返回，杜绝死循环
        if(!isLandscape) {
            isEnsuring = NO;
            return;
        }
        
        CGRect targetBounds = CGRectMake(0, 0, portraitH, portraitW);
        CGFloat targetW = targetBounds.size.width;
        CGFloat targetH = targetBounds.size.height;
        
        NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
        if(@available(iOS 13.0, *)) {
            for(UIScene *s in UIApplication.sharedApplication.connectedScenes) {
                if([s isKindOfClass:UIWindowScene.class]) {
                    [windows addObjectsFromArray:((UIWindowScene *)s).windows];
                }
            }
        }
        if(windows.count == 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            [windows addObjectsFromArray:UIApplication.sharedApplication.windows];
#pragma clang diagnostic pop
        }
        
        for(UIWindow *w in windows) {
            if(w.windowLevel >= UIWindowLevelAlert) continue;
            if([w isKindOfClass:NSClassFromString(@"LCOrbitOverlayWindow")]) continue;
            if(fabs(w.bounds.size.width - targetW) > 1.0 || fabs(w.bounds.size.height - targetH) > 1.0) {
                w.frame = targetBounds;
                w.bounds = targetBounds;
                UIViewController *root = w.rootViewController;
                if(root && root.isViewLoaded) {
                    if([root isKindOfClass:NSClassFromString(@"LCOrbitOverlayController")]) continue;
                    if([root isKindOfClass:NSClassFromString(@"FMSettingsRootController")]) continue;
                    root.view.frame = targetBounds;
                    root.view.bounds = targetBounds;
                    [root.view setNeedsLayout];
                }
            }
        }
    } @catch(NSException *e) {
    }
    
    isEnsuring = NO;
}

@interface UIWindow (FMOrientationLayout)
- (void)fm_layoutSubviews;
@end

@implementation UIWindow (FMOrientationLayout)
- (void)fm_layoutSubviews {
    [self fm_layoutSubviews];
    if(!BoolPref(@"unlockOrientation", YES) || self.windowLevel >= UIWindowLevelAlert) return;
    if([self isKindOfClass:NSClassFromString(@"LCOrbitOverlayWindow")]) return;
    
    BOOL isLandscape = NO;
    BOOL allowRightLandscape = !BoolPref(@"lockBanRightLandscape", YES);
    if(@available(iOS 13.0, *)) {
        UIWindowScene *scene = self.windowScene;
        if(scene) {
            UIInterfaceOrientation orient = scene.interfaceOrientation;
            // 与禁右横屏 mask 对齐：灵动岛朝左（interface LandscapeRight）恒算横屏，
            // 灵动岛朝右（interface LandscapeLeft）只在解锁后算横屏。
            if(orient == UIInterfaceOrientationLandscapeRight || (allowRightLandscape && orient == UIInterfaceOrientationLandscapeLeft)) {
                isLandscape = YES;
            }
        }
    }
    if(!isLandscape) {
        UIDeviceOrientation dev = UIDevice.currentDevice.orientation;
        if(dev == UIDeviceOrientationLandscapeLeft || (allowRightLandscape && dev == UIDeviceOrientationLandscapeRight)) {
            isLandscape = YES;
        }
    }
    if(!isLandscape) return; // 竖屏下完全不触发重排
    
    FMEnsureWindowOrientationLayout();
}
@end
