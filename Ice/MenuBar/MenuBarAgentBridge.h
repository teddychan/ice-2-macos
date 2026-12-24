//
//  MenuBarAgentBridge.h
//  Ice
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN
BOOL ICEMenuBarAgentAvailable(void);
id _Nullable ICEMenuBarAgentActivate(NSArray<NSNumber *> *systemItems,
                                    NSArray<NSString *> *bundles,
                                    void (^completion)(NSError * _Nullable));
void ICEMenuBarAgentInvalidate(id _Nullable assertion);
/// The items on screen, one row per app (`bundle`, `name`, `pid`) or system item
/// (`identifier`, `name`). Ice's own items (its icon and each spacer) keep one row each, with
/// `bundle`, `name`, `pid` and `identifier`. App and system rows also carry `frame` (`"x,y,w,h"`
/// on the main display; the union of an app's copies when it has several icons), `main` (`"1"`
/// when that frame is on the main display) and `count` (how many main-display copies the walk
/// found; more than one means the app has several icons).
/// `complete`,
/// when given, says whether the walk read the whole tree:
/// a failed, empty or partial read (any failed read of the tree's shape, a process that quit
/// mid-walk, `deadline` passed, the walk's depth cap, a single menu bar window's size cap, or more menu bar windows
/// than the walk may enter) sets it to NO, and its rows are then no evidence of anything. The
/// size cap is per window so repeated bars across displays and Spaces do not share one budget; a
/// separate window count still bounds total work. `mayBeTransient`, when given, says whether an
/// incomplete read failed only for reasons that can pass by themselves (a failed, missing or
/// timed-out attribute read, a process that quit mid-walk), so that reading again may help.
/// `reason`, when given, says why a read was incomplete, with the read that failed and its AX
/// error, for the log. `deadline` is in seconds on CLOCK_MONOTONIC_RAW: no read starts after it,
/// and a walk whose last read ends after it is incomplete too, but one that hangs can outlast it.
NSArray<NSDictionary<NSString *, NSString *> *> *ICEMenuBarAgentSnapshot(NSTimeInterval deadline,
                                                                         BOOL * _Nullable complete,
                                                                         BOOL * _Nullable mayBeTransient,
                                                                         NSString * _Nullable * _Nullable reason);
/// The process id the fake tree below treats as MenuBarAgent's own.
static const pid_t ICEFakeAgentPID = 1;
/// For tests: the same walk over a fake tree. Each node is a dictionary of AX attributes
/// (`AXRole`, `AXChildren`, `AXIdentifier`, `AXTitle`, …) plus `pid` (the owner, default
/// ICEFakeAgentPID), `errors` (attribute → AXError to return, or a mutable array of them, each
/// returned once before the attribute reads normally) and `pidError` (an AXError for the owner
/// read). `root` is the application element; `apps` maps a pid to its `bundle` and `name`
/// (a pid missing from it reads as a process that quit). A node's `seconds` pass on the walk's
/// clock with each attribute read of it, and its `reads` (a mutable array) collects the
/// attributes read, and `press`. The clock starts at 0, and finding the root takes its
/// `lookupSeconds`.
NSArray<NSDictionary<NSString *, NSString *> *> *ICEMenuBarAgentSnapshotOfFakeTree(
    NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps, NSTimeInterval deadline,
    BOOL * _Nullable complete, BOOL * _Nullable mayBeTransient, NSString * _Nullable * _Nullable reason);
/// Presses the menu bar item that belongs to `bundle` (an app) or carries one of `identifiers`
/// (a system item), which opens its menu. Returns the pressed element's process id, or 0 when
/// no such item is on screen. The search ends, and nothing is pressed, once `deadline` (seconds
/// on CLOCK_MONOTONIC_RAW) passes or `isCancelled` (called on this thread) returns YES.
pid_t ICEMenuBarAgentPress(NSString * _Nullable bundle, NSArray<NSString *> *identifiers,
                           NSTimeInterval deadline, BOOL (^NS_NOESCAPE isCancelled)(void));
/// For tests: the same search and press over a fake tree (see above).
pid_t ICEMenuBarAgentPressInFakeTree(NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps,
                                     NSString * _Nullable bundle, NSArray<NSString *> *identifiers,
                                     NSTimeInterval deadline, BOOL (^NS_NOESCAPE isCancelled)(void));
/// For tests: runs `body` with this thread's walks and presses on a fake tree (see above) whose
/// clock starts at `start`, so what calls the two real functions can be tested too.
void ICEMenuBarAgentWithFakeTree(NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps,
                                 NSTimeInterval start, void (^NS_NOESCAPE body)(void));
/// Whether the accessibility element at `point` (or one of its children) has `identifier`.
BOOL ICEMenuBarAgentElementHasIdentifier(CGPoint point, NSString *identifier);
NS_ASSUME_NONNULL_END
