// FMFloatingPiP.h — picture-in-picture via LC's own window scale channel.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Shrinks the foreground multitask window's guest picture down to a
// picture-in-picture size through LC's own scale channel (the same
// scaleRatio + contentView transform pair the window's scale slider uses).
// The view hierarchy is never touched, so the mirrored app stays fully
// interactive, keeps playing, and there is no view-controller containment
// validation to trip.
BOOL FMFloatingPiPIsActive(void);
BOOL FMFloatingPiPMount(NSError **error);
BOOL FMFloatingPiPUnmount(NSError **error);

NS_ASSUME_NONNULL_END
