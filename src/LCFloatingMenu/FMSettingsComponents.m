// FMSettingsComponents.m — 设置页共用部件：滚动容器、子视图查找、分组手风琴。
#import "FMInternal.h"

UIScrollView *FMSettingsAddScrollView(UIViewController *owner) {
    UIScrollView *scroll=[UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints=NO;
    scroll.backgroundColor=UIColor.clearColor;
    scroll.alwaysBounceVertical=YES;
    scroll.showsVerticalScrollIndicator=YES;
    [owner.view addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:owner.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:owner.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:owner.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:owner.view.bottomAnchor]
    ]];
    return scroll;
}

UIView *FMFirstSubviewOfClass(UIView *view, Class cls) {
    for(UIView *sub in view.subviews) {
        if([sub isKindOfClass:cls]) return sub;
        UIView *nested=FMFirstSubviewOfClass(sub,cls);
        if(nested) return nested;
    }
    return nil;
}

@implementation FMSettingsAccordionController

- (void)prepareAccordion {
    if(!self.bodyRows) self.bodyRows=[NSMutableArray array];
    if(!self.groupStacks) self.groupStacks=[NSMutableArray array];
    if(!self.chevrons) self.chevrons=[NSMutableArray array];
    if(!self.headers) self.headers=[NSMutableArray array];
}

- (UIControl *)accordionHeaderForGroup:(NSInteger)group titles:(NSArray<NSString *> *)titles
                               symbols:(NSArray<NSString *> *)symbols {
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

// Hooks for the two pages' deliberate differences: the dock page filters rows and
// snapshots preferences; the wheel page refreshes its handle preview after a group opens.
- (void)accordionWillApplyVisibility {}
- (void)accordionDidApplyVisibility {}
- (BOOL)accordionShowsEntry:(NSDictionary *)entry { return YES; }
- (void)accordionDidChangeOpenGroup:(NSInteger)group opening:(BOOL)opening {}

// Puts the rows of the open group that apply into their card, takes every other row
// out, and turns the chevrons. Rows are added and removed rather than hidden: hiding
// the same arranged subview twice leaves a stack view holding it at no height for good.
- (void)applyVisibilityAnimated:(BOOL)animated {
    void (^apply)(void)=^{
        [self accordionWillApplyVisibility];
        for(UIStackView *rows in self.groupStacks)
            while(rows.arrangedSubviews.count>1) [rows.arrangedSubviews.lastObject removeFromSuperview];
        for(NSDictionary *entry in self.bodyRows) {
            if([entry[@"group"] integerValue]!=self.openGroup) continue;
            if(![self accordionShowsEntry:entry]) continue;
            UIStackView *rows=entry[@"stack"];
            UIView *row=entry[@"view"];
            row.alpha=1;
            [rows addArrangedSubview:row];
        }
        [self accordionDidApplyVisibility];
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

- (void)headerTapped:(UIControl *)header {
    NSInteger group=header.tag;
    BOOL opening=self.openGroup!=group;
    self.openGroup=opening?group:-1;
    [self applyVisibilityAnimated:YES];
    [self accordionDidChangeOpenGroup:group opening:opening];
}

@end
