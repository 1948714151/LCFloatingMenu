#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Keeps real audio running across LiveContainer's own foreground transitions.
// The plugin's own background keep-alive (LCOrbitKeepAlive) deactivates the host
// session on every return to the foreground; the guard keeps that deactivation
// from silencing other audio (skip while other audio plays, or at least strip
// NotifyOthersOnDeactivation) and records every audio/scene transition to the
// runtime log. v1.3.18.31: the guest keep-alive interception and the 最小化省电
// scene guard were removed along with the rest of the modified-LC (CZF) support
// — official LC ships neither tweak nor method, so both were dead weight.
@interface LCOrbitAudioGuard : NSObject
+ (void)install;                   // idempotent and retryable; host hooks in LC, no-op inside Guests
+ (BOOL)deactivationGuardEnabled;  // key audioGuardEnabled, default YES (host only)
@end
NS_ASSUME_NONNULL_END
