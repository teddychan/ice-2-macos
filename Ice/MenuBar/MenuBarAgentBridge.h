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
/// (`identifier`, `name`). `complete`, when given, says whether the walk read the whole tree:
/// a failed, empty or partial read (any failed read of the tree's shape, a process that quit
/// mid-walk, the walk's depth cap, a single menu bar window's size cap, or more menu bar windows
/// than the walk may enter) sets it to NO, and its rows are then no evidence of anything. The
/// size cap is per window so repeated bars across displays and Spaces do not share one budget; a
/// separate window count still bounds total work. `reason`, when given, says why a read was
/// incomplete, for the log.
NSArray<NSDictionary<NSString *, NSString *> *> *ICEMenuBarAgentSnapshot(BOOL * _Nullable complete,
                                                                         NSString * _Nullable * _Nullable reason);
/// The process id the fake tree below treats as MenuBarAgent's own.
static const pid_t ICEFakeAgentPID = 1;
/// For tests: the same walk over a fake tree. Each node is a dictionary of AX attributes
/// (`AXRole`, `AXChildren`, `AXIdentifier`, `AXTitle`, …) plus `pid` (the owner, default
/// ICEFakeAgentPID), `errors` (attribute → AXError to return) and `pidError` (an AXError for the
/// owner read). `root` is the application element; `apps` maps a pid to its `bundle` and `name`
/// (a pid missing from it reads as a process that quit).
NSArray<NSDictionary<NSString *, NSString *> *> *ICEMenuBarAgentSnapshotOfFakeTree(
    NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps, BOOL * _Nullable complete);
/// Presses the menu bar item that belongs to `bundle` (an app) or carries one of `identifiers`
/// (a system item), which opens its menu. Returns the pressed element's process id, or 0 when
/// no such item is on screen.
pid_t ICEMenuBarAgentPress(NSString * _Nullable bundle, NSArray<NSString *> *identifiers);
/// Whether the accessibility element at `point` (or one of its children) has `identifier`.
BOOL ICEMenuBarAgentElementHasIdentifier(CGPoint point, NSString *identifier);
NS_ASSUME_NONNULL_END
