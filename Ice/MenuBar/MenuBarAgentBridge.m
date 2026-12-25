//
//  MenuBarAgentBridge.m
//  Ice
//

#import "MenuBarAgentBridge.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

// AX tree shape verified by our standalone prototype on 27.0 (26A428).
// Research: https://github.com/fif7y/pelmet (GPL-3.0).

// Every read of the tree goes through a reader, so a test can walk a fake tree with the same
// code (ICEMenuBarAgentSnapshotOfFakeTree, ICEMenuBarAgentPressInFakeTree). Elements are CFTypeRefs: AXUIElementRefs for real.
typedef struct {
    /// MenuBarAgent's application element (retained) and pid, or NULL without access or agent.
    CFTypeRef (*copyAgent)(pid_t *pid);
    AXError (*copyAttribute)(CFTypeRef element, CFStringRef key, CFTypeRef *value);
    AXError (*getPid)(CFTypeRef element, pid_t *pid);
    /// The app behind `pid`: `bundle` (absent for a process without one) and `name`, or nil
    /// when no such process runs any more.
    NSDictionary *_Nullable (*appForPid)(pid_t pid);
    void (*press)(CFTypeRef element);
    /// Seconds on a clock that only moves forward.
    NSTimeInterval (*now)(void);
} ICEAXReader;

static CFTypeRef ICERealCopyAgent(pid_t *pid) {
    if (!AXIsProcessTrusted()) return NULL;
    NSRunningApplication *agent = [NSRunningApplication
        runningApplicationsWithBundleIdentifier:@"com.apple.MenuBarAgent"].firstObject;
    if (!agent) return NULL;
    *pid = agent.processIdentifier;
    AXUIElementRef root = AXUIElementCreateApplication(*pid);
    if (root) AXUIElementSetMessagingTimeout(root, 0.1);
    return root;
}

static AXError ICERealCopyAttribute(CFTypeRef element, CFStringRef key, CFTypeRef *value) {
    return AXUIElementCopyAttributeValue((AXUIElementRef)element, key, value);
}

static AXError ICERealGetPid(CFTypeRef element, pid_t *pid) {
    return AXUIElementGetPid((AXUIElementRef)element, pid);
}

static NSDictionary *ICERealAppForPid(pid_t pid) {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app) return nil;
    NSString *bundle = app.bundleIdentifier;
    if (!bundle) return @{};
    return @{@"bundle": bundle, @"name": app.localizedName ?: bundle};
}

static void ICERealPress(CFTypeRef element) {
    // The owning app runs its menu inside the press handler, so the call only returns once
    // the menu closes, as kAXErrorCannotComplete after the timeout. The menu is open either way.
    AXUIElementSetMessagingTimeout((AXUIElementRef)element, 0.25);
    AXUIElementPerformAction((AXUIElementRef)element, kAXPressAction);
}

static NSTimeInterval ICERealNow(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / (NSTimeInterval)NSEC_PER_SEC;
}

static const ICEAXReader ICERealReader = {
    ICERealCopyAgent, ICERealCopyAttribute, ICERealGetPid, ICERealAppForPid, ICERealPress, ICERealNow
};
static _Thread_local const ICEAXReader *ICEReader = &ICERealReader;

// When the walk on this thread must stop (0: no limit), and what else stops it. One element's
// messaging timeout doesn't cover the elements below it, and a walk can visit thousands.
static _Thread_local NSTimeInterval ICEDeadline;
// Unretained: ARC can't own a thread-local; ICEPressWalk's caller holds the block.
static _Thread_local __unsafe_unretained BOOL (^ICEIsCancelled)(void);

/// Whether the walk must read, and press, nothing more.
static BOOL ICEMustStop(void) {
    return (ICEDeadline > 0 && ICEReader->now() >= ICEDeadline) || (ICEIsCancelled && ICEIsCancelled());
}

// Set when a read of the tree's shape on this thread failed in a way that can leave a snapshot
// partial (a timeout, an element that went away mid-walk, Accessibility turned off, a process
// that quit mid-walk, the walk's depth or size cap), as opposed to an element that simply has
// no such attribute. A snapshot runs on one thread. `ICEReadIncompleteReason` says why, for logs.
// `ICEReadMayBeTransient` stays set only while every failure can pass by itself.
static _Thread_local BOOL ICEReadIncomplete;
static _Thread_local BOOL ICEReadMayBeTransient;
static _Thread_local char ICEReadIncompleteReason[96];

/// Keeps the first reason, except that one that lasts replaces one that can pass: it decides.
static void ICEMark(BOOL transient, const char *reason) {
    if (!ICEReadIncomplete || (ICEReadMayBeTransient && !transient)) {
        strlcpy(ICEReadIncompleteReason, reason, sizeof ICEReadIncompleteReason);
        ICEReadMayBeTransient = transient;
    }
    ICEReadIncomplete = YES;
}

static void ICEMarkIncomplete(const char *reason) {
    ICEMark(NO, reason);
}

/// A failed read of `name`. MenuBarAgent being busy, or an element going away mid-walk, can
/// pass; Accessibility turned off can't.
static void ICEMarkFailedRead(const char *name, AXError error) {
    char reason[sizeof ICEReadIncompleteReason];
    snprintf(reason, sizeof reason, "%s read failed (AX error %d)", name, (int)error);
    ICEMark(error != kAXErrorAPIDisabled, reason);
}

/// Every attribute read of a walk: none starts once the walk must stop, which leaves it
/// incomplete. Another read may be quicker, so that can pass.
static AXError ICECopyAttribute(CFTypeRef element, CFStringRef key, CFTypeRef *value) {
    if (ICEMustStop()) {
        ICEMark(YES, "walk out of time");
        return kAXErrorNoValue;
    }
    return ICEReader->copyAttribute(element, key, value);
}

/// A read whose failure means nothing for the tree's shape (a title, a description).
static id ICEAttribute(CFTypeRef element, CFStringRef key) {
    CFTypeRef value = NULL;
    if (ICECopyAttribute(element, key, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

/// A read the walk depends on (children, a role, an identifier): a failure other than "the
/// element has no such attribute" makes the snapshot incomplete.
static id ICEStructuralAttribute(CFTypeRef element, CFStringRef key) {
    CFTypeRef value = NULL;
    AXError error = ICECopyAttribute(element, key, &value);
    if (error != kAXErrorSuccess) {
        if (error != kAXErrorNoValue && error != kAXErrorAttributeUnsupported) {
            NSString *name = [@"item " stringByAppendingString:(__bridge NSString *)key];
            ICEMarkFailedRead(name.UTF8String, error);
        }
        return nil;
    }
    return CFBridgingRelease(value);
}

/// A read the walk can't do without (the root's windows, a window's role and items): missing,
/// failed or of the wrong type, it makes the snapshot incomplete. Returns nil then. `name` is
/// what the log calls it.
static id ICERequiredAttribute(CFTypeRef element, CFStringRef key, Class type, const char *name) {
    CFTypeRef value = NULL;
    AXError error = ICECopyAttribute(element, key, &value);
    if (error != kAXErrorSuccess) {
        ICEMarkFailedRead(name, error);
        return nil;
    }
    id object = CFBridgingRelease(value);
    if (![object isKindOfClass:type]) {
        ICEMarkIncomplete([NSString stringWithFormat:@"%s of the wrong type", name].UTF8String);
        return nil;
    }
    return object;
}

/// The frame of a window or of one of its slots. NO when it has none that can be read, which means
/// nothing for the tree's shape.
static BOOL ICEFrame(CFTypeRef element, CGRect *frame) {
    id origin = ICEAttribute(element, kAXPositionAttribute);
    if (!origin || CFGetTypeID((__bridge CFTypeRef)origin) != AXValueGetTypeID()) return NO;
    id size = ICEAttribute(element, kAXSizeAttribute);
    if (!size || CFGetTypeID((__bridge CFTypeRef)size) != AXValueGetTypeID()) return NO;
    return AXValueGetValue((__bridge AXValueRef)origin, kAXValueTypeCGPoint, &frame->origin)
        && AXValueGetValue((__bridge AXValueRef)size, kAXValueTypeCGSize, &frame->size);
}

/// Whether the icon in `slot` is drawn in the menu bar `window`: an icon that is switched off can
/// still be in the tree, outside the bar. A place that can't be read counts as drawn. `frame` is
/// CGRectNull then.
static BOOL ICEIsDrawn(CFTypeRef slot, CFTypeRef window, CGRect *frame) {
    CGRect bar;
    if (!ICEFrame(slot, frame)) {
        *frame = CGRectNull;
        return YES;
    }
    if (CGRectIsEmpty(*frame)) return NO;
    return !ICEFrame(window, &bar) || CGRectIntersectsRect(bar, *frame);
}

NSString *const ICEOverflowIdentifier = @"menu-bar-overflow-indicator";

/// A live activity in the menu bar is no icon, whichever app it belongs to.
static BOOL ICEIsActivityPill(id identifier) {
    return [identifier isKindOfClass:NSString.class] && [identifier hasPrefix:@"live-activity-pill-"];
}

static NSArray *ICEChildren(CFTypeRef element) {
    id children = ICEStructuralAttribute(element, kAXChildrenAttribute);
    return [children isKindOfClass:NSArray.class] ? children : @[];
}

/// Adds the names of the SystemUIServer extras at or below `element` to `extras`.
/// MenuBarAgent hosts an extra either directly (the extra's own element) or, on some
/// displays, as SystemUIServer's application → menu bar → extra, so an element without
/// a description is searched; only a leaf without one is an extra that has no name.
static void ICECollectSystemUIExtras(CFTypeRef element, NSUInteger depth,
                                     NSMutableArray<NSString *> *extras, BOOL *unnamed) {
    id extra = ICEAttribute(element, kAXDescriptionAttribute);
    if ([extra isKindOfClass:NSString.class] && [extra length]) {
        // Descriptions are not consistently capitalized ("eject", "VPN").
        NSString *label = [[extra substringToIndex:1].localizedUppercaseString
            stringByAppendingString:[extra substringFromIndex:1]];
        if (![extras containsObject:label]) [extras addObject:label];
        return;
    }
    NSArray *children = depth < 3 ? ICEChildren(element) : @[];
    if (children.count == 0) {
        *unnamed = YES;
        return;
    }
    for (id child in children) {
        ICECollectSystemUIExtras((__bridge CFTypeRef)child, depth + 1, extras, unnamed);
    }
}

static void ICECollect(CFTypeRef element, pid_t agentPID, NSUInteger depth,
                       NSMutableDictionary<NSString *, NSDictionary *> *items, NSMutableSet<NSString *> *found,
                       NSUInteger *budget) {
    // Before the owner's read, which doesn't go through ICECopyAttribute.
    if (ICEMustStop()) {
        ICEMark(YES, "walk out of time");
        return;
    }
    // A subtree the caps cut off could hold any app's item.
    if (*budget == 0) {
        ICEMarkIncomplete("walk too large");
        return;
    }
    if (depth > 4) {
        ICEMarkIncomplete("walk too deep");
        return;
    }
    (*budget)--;
    pid_t pid = 0;
    AXError pidError = ICEReader->getPid(element, &pid);
    if (pidError != kAXErrorSuccess) {
        ICEMarkFailedRead("item owner", pidError);
    } else if (pid > 0 && pid != agentPID) {
        NSDictionary *app = ICEReader->appForPid(pid);
        if (!app) ICEMark(YES, "owner quit");
        NSString *bundle = app[@"bundle"];
        if (bundle) {
            [found addObject:bundle];
            NSString *name = app[@"name"] ?: bundle;
            // SystemUIServer hosts several unrelated extras (VPN, …): name the item after
            // the extras it shows, joined, since they can only be hidden together.
            if ([bundle isEqualToString:@"com.apple.systemuiserver"]) {
                // Only an extra's description names it; the process element's title is just
                // "SystemUIServer". Each display repeats the extras, so skip known names.
                // Some extras (Time Machine) have no description at all; they still move with
                // the item, so the name gets a trailing "…" rather than leaving them out.
                NSMutableArray<NSString *> *extras = [items[bundle][@"extras"] mutableCopy] ?: [NSMutableArray array];
                BOOL unnamed = [items[bundle][@"unnamed"] boolValue];
                ICECollectSystemUIExtras(element, 0, extras, &unnamed);
                if (extras.count) {
                    name = [extras componentsJoinedByString:@", "];
                    if (unnamed) name = [name stringByAppendingString:@", …"];
                }
                NSMutableDictionary *row = [items[bundle] mutableCopy] ?: [NSMutableDictionary dictionary];
                [row addEntriesFromDictionary:
                    @{@"bundle": bundle, @"name": name, @"extras": extras, @"unnamed": @(unnamed)}];
                items[bundle] = row;
                return;
            }
            // The first process found keeps the row, so its pid belongs to the item it names.
            if (!items[bundle]) {
                items[bundle] = @{@"bundle": bundle, @"name": name, @"pid": [NSString stringWithFormat:@"%d", pid]};
            }
            return;
        }
    }
    id identifier = ICEStructuralAttribute(element, kAXIdentifierAttribute);
    if (ICEIsActivityPill(identifier)) return;
    // The button macOS shows while the bar is too full, with its folded icons stacked under it.
    if ([identifier isEqual:ICEOverflowIdentifier]) {
        [found addObject:identifier];
        if (!items[identifier]) items[identifier] = @{@"identifier": identifier, @"name": identifier};
        return;
    }
    if ([identifier isKindOfClass:NSString.class] && [identifier hasPrefix:@"com.apple.menuextra."]) {
        id title = ICEAttribute(element, kAXTitleAttribute);
        if (![title isKindOfClass:NSString.class] || ![title length]) {
            title = ICEAttribute(element, kAXDescriptionAttribute);
        }
        [found addObject:identifier];
        NSMutableDictionary *row = [items[identifier] mutableCopy] ?: [NSMutableDictionary dictionary];
        [row addEntriesFromDictionary:@{@"identifier": identifier,
                                        @"name": [title isKindOfClass:NSString.class] ? title : identifier}];
        items[identifier] = row;
        return;
    }
    for (id child in ICEChildren(element)) {
        ICECollect((__bridge CFTypeRef)child, agentPID, depth + 1, items, found, budget);
    }
}

/// Adds to the rows of `found`, the items in `slot`, whether they are drawn and where: the left
/// edge (`x`) and the number of the window it was measured in, since places in two menu bars can't
/// be compared. The first window that draws an item keeps it, and there its leftmost icon counts.
/// So the copies of the bar on other displays and Spaces take no extra reads.
static void ICEPlace(CFTypeRef slot, CFTypeRef window, NSUInteger number, NSSet<NSString *> *found,
                     NSMutableDictionary<NSString *, NSDictionary *> *items) {
    NSString *index = [NSString stringWithFormat:@"%lu", (unsigned long)number];
    NSMutableArray<NSString *> *open = [NSMutableArray array];
    for (NSString *key in found) {
        NSDictionary *row = items[key];
        if (![row[@"drawn"] isEqual:@"1"] || [row[@"window"] isEqual:index]) [open addObject:key];
    }
    if (open.count == 0) return;
    CGRect frame;
    BOOL drawn = ICEIsDrawn(slot, window, &frame);
    for (NSString *key in open) {
        NSMutableDictionary *row = [items[key] mutableCopy];
        if (!drawn) {
            if (!row[@"drawn"]) row[@"drawn"] = @"0";
        } else {
            row[@"drawn"] = @"1";
            if (!CGRectIsNull(frame) && !(row[@"x"] && [row[@"x"] doubleValue] <= CGRectGetMinX(frame))) {
                row[@"x"] = [NSString stringWithFormat:@"%.1f", CGRectGetMinX(frame)];
                row[@"right"] = [NSString stringWithFormat:@"%.1f", CGRectGetMaxX(frame)];
                row[@"window"] = index;
            }
            // Each slot in the measured window is one icon.
            row[@"icons"] = [NSString stringWithFormat:@"%d", [row[@"icons"] intValue] + 1];
        }
        items[key] = row;
    }
}

/// Node budget for one menu bar window (or one press search through one window). MenuBarAgent
/// exposes a copy of the bar per display and full-screen Space; the cap is per window so that
/// count cannot mark a full read incomplete (#262). Exhausting it inside one window still does.
static const NSUInteger ICEMenuBarWalkNodeBudget = 256;
/// How many menu bar windows (snapshot) or press roots a single walk may enter. Without this,
/// each window's fresh node budget would let a pathological tree delay refresh and reveal without
/// bound. Real multi-display + Spaces setups are far smaller (about a dozen in #262).
static const NSUInteger ICEMenuBarWalkWindowBudget = 64;

/// Finds MenuBarAgent and walks its tree with the current reader, until `deadline` on the reader's
/// clock at most (but for a single read that hangs).
static NSArray<NSDictionary<NSString *, NSString *> *> *ICESnapshotWalk(NSTimeInterval deadline,
                                                                       BOOL *complete, BOOL *mayBeTransient,
                                                                       NSString **reason) {
    if (complete) *complete = NO;
    if (mayBeTransient) *mayBeTransient = NO;
    if (reason) *reason = @"no Accessibility access or no MenuBarAgent";
    pid_t agentPID = 0;
    CFTypeRef root = ICEReader->copyAgent(&agentPID);
    if (!root) return @[];
    ICEReadIncomplete = NO;
    ICEReadMayBeTransient = NO;
    ICEDeadline = deadline;
    NSMutableDictionary *items = [NSMutableDictionary dictionary];
    BOOL sawWindow = NO;
    NSUInteger windowsLeft = ICEMenuBarWalkWindowBudget;
    // The root's window list and each window's role are required: a display's menu bar window
    // that can't be read must not hide behind another display's good one.
    for (id window in ICERequiredAttribute(root, kAXChildrenAttribute, NSArray.class, "window list")) {
        CFTypeRef element = (__bridge CFTypeRef)window;
        NSString *role = ICERequiredAttribute(element, kAXRoleAttribute, NSString.class, "window role");
        if (![role isEqualToString:@"AXWindow"]) continue;
        if (windowsLeft == 0) {
            ICEMarkIncomplete("too many menu bar windows");
            break;
        }
        windowsLeft--;
        sawWindow = YES;
        // Fresh budget per window: copies across displays/Spaces must not share one cap.
        NSUInteger budget = ICEMenuBarWalkNodeBudget;
        // A menu bar window always lists its items.
        for (id group in ICERequiredAttribute(element, kAXChildrenAttribute, NSArray.class, "window items")) {
            NSMutableSet<NSString *> *found = [NSMutableSet set];
            ICECollect((__bridge CFTypeRef)group, agentPID, 0, items, found, &budget);
            ICEPlace((__bridge CFTypeRef)group, element, ICEMenuBarWalkWindowBudget - windowsLeft, found, items);
        }
    }
    // The last read may be the slow one, with no later one to notice.
    if (ICEMustStop()) ICEMark(YES, "walk out of time");
    ICEDeadline = 0;
    CFRelease(root);
    // Rows are typed as string dictionaries: drop the non-string bookkeeping keys
    // ICECollect keeps while it merges SystemUIServer's extras.
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:items.count];
    for (NSDictionary *row in items.allValues) {
        NSMutableDictionary *clean = [row mutableCopy];
        [clean removeObjectsForKeys:@[@"extras", @"unnamed"]];
        [rows addObject:clean];
    }
    // A menu bar always has items (the clock, Ice's own icon), so an empty walk is a failed one.
    // After a failed read, the empty walk is only its result.
    if (!ICEReadIncomplete && !sawWindow) ICEMarkIncomplete("no menu bar window");
    else if (!ICEReadIncomplete && rows.count == 0) ICEMarkIncomplete("no items");
    if (complete) *complete = !ICEReadIncomplete;
    if (mayBeTransient) *mayBeTransient = ICEReadMayBeTransient;
    if (reason) *reason = ICEReadIncomplete ? @(ICEReadIncompleteReason) : nil;
    return rows;
}

NSArray<NSDictionary<NSString *, NSString *> *> *ICEMenuBarAgentSnapshot(NSTimeInterval deadline,
                                                                         BOOL *complete, BOOL *mayBeTransient,
                                                                         NSString **reason) {
    return ICESnapshotWalk(deadline, complete, mayBeTransient, reason);
}

// MARK: Fake tree, for tests

// Unretained: ARC can't own a thread-local; the caller holds both for the whole walk.
static _Thread_local __unsafe_unretained NSDictionary *ICEFakeRoot;
static _Thread_local __unsafe_unretained NSDictionary<NSNumber *, NSDictionary *> *ICEFakeApps;
static _Thread_local NSTimeInterval ICEFakeClock;

static CFTypeRef ICEFakeCopyAgent(pid_t *pid) {
    ICEFakeClock += [ICEFakeRoot[@"lookupSeconds"] doubleValue];
    *pid = ICEFakeAgentPID;
    return CFBridgingRetain(ICEFakeRoot);
}

static AXError ICEFakeCopyAttribute(CFTypeRef element, CFStringRef key, CFTypeRef *value) {
    NSDictionary *node = (__bridge NSDictionary *)element;
    [node[@"reads"] addObject:(__bridge NSString *)key];
    ICEFakeClock += [node[@"seconds"] doubleValue];
    id error = node[@"errors"][(__bridge NSString *)key];
    if ([error isKindOfClass:NSMutableArray.class]) {
        NSMutableArray<NSNumber *> *errors = error;
        error = errors.firstObject;
        if (error) [errors removeObjectAtIndex:0];
    }
    if (error) return (AXError)[error intValue];
    id found = node[(__bridge NSString *)key];
    if (!found) return kAXErrorNoValue;
    *value = CFBridgingRetain(found);
    return kAXErrorSuccess;
}

static AXError ICEFakeGetPid(CFTypeRef element, pid_t *pid) {
    NSDictionary *node = (__bridge NSDictionary *)element;
    NSNumber *error = node[@"pidError"];
    if (error) return (AXError)error.intValue;
    *pid = [node[@"pid"] intValue] ?: ICEFakeAgentPID;
    return kAXErrorSuccess;
}

static NSDictionary *ICEFakeAppForPid(pid_t pid) {
    return ICEFakeApps[@(pid)];
}

static void ICEFakePress(CFTypeRef element) {
    [((__bridge NSDictionary *)element)[@"reads"] addObject:@"press"];
}

static NSTimeInterval ICEFakeNow(void) {
    return ICEFakeClock;
}

static const ICEAXReader ICEFakeReader = {
    ICEFakeCopyAgent, ICEFakeCopyAttribute, ICEFakeGetPid, ICEFakeAppForPid, ICEFakePress, ICEFakeNow
};

void ICEMenuBarAgentWithFakeTree(NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps,
                                 NSTimeInterval start, void (^NS_NOESCAPE body)(void)) {
    ICEFakeApps = apps;
    ICEFakeRoot = root;
    ICEFakeClock = start;
    ICEReader = &ICEFakeReader;
    body();
    ICEReader = &ICERealReader;
    ICEFakeApps = nil;
    ICEFakeRoot = nil;
}

NSArray<NSDictionary<NSString *, NSString *> *> *ICEMenuBarAgentSnapshotOfFakeTree(
    NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps, NSTimeInterval deadline,
    BOOL *complete, BOOL *mayBeTransient, NSString **reason) {
    __block NSArray *rows;
    ICEMenuBarAgentWithFakeTree(root, apps, 0, ^{
        rows = ICESnapshotWalk(deadline, complete, mayBeTransient, reason);
    });
    return rows;
}

static CFTypeRef ICEFindItem(CFTypeRef element, pid_t agentPID, NSString *bundle,
                             NSArray<NSString *> *identifiers, NSUInteger depth, NSUInteger *budget) {
    if (depth > 4 || *budget == 0 || ICEMustStop()) return NULL;
    (*budget)--;
    pid_t pid = 0;
    if (ICEReader->getPid(element, &pid) == kAXErrorSuccess && pid > 0 && pid != agentPID) {
        NSString *owner = ICEReader->appForPid(pid)[@"bundle"];
        return bundle && [owner isEqualToString:bundle] ? CFRetain(element) : NULL;
    }
    id identifier = ICEAttribute(element, kAXIdentifierAttribute);
    if ([identifier isKindOfClass:NSString.class] && [identifiers containsObject:identifier]) {
        return CFRetain(element);
    }
    if (ICEIsActivityPill(identifier)) return NULL;
    for (id child in ICEChildren(element)) {
        CFTypeRef found = ICEFindItem((__bridge CFTypeRef)child, agentPID, bundle, identifiers, depth + 1, budget);
        if (!found) continue;
        // `element` is a window at the top, and `child` the slot. An icon outside the bar is still
        // switched off: pressing it would open its menu nowhere.
        CGRect frame;
        if (depth > 0 || ICEIsDrawn((__bridge CFTypeRef)child, element, &frame)) return found;
        CFRelease(found);
    }
    return NULL;
}

/// Finds MenuBarAgent and the item in it, and presses that with the current reader, unless
/// `deadline` on the reader's clock passes or `isCancelled` says so first: a press the caller no
/// longer waits for would open the wrong menu. Returns the pressed element's process id, or 0.
static pid_t ICEPressWalk(NSString *bundle, NSArray<NSString *> *identifiers,
                          NSTimeInterval deadline, BOOL (^NS_NOESCAPE isCancelled)(void)) {
    pid_t agentPID = 0;
    CFTypeRef root = ICEReader->copyAgent(&agentPID);
    if (!root) return 0;
    ICEDeadline = deadline;
    ICEIsCancelled = isCancelled;
    CFTypeRef item = NULL;
    NSUInteger windowsLeft = ICEMenuBarWalkWindowBudget;
    for (id window in ICEChildren(root)) {
        if (windowsLeft == 0) break;
        windowsLeft--;
        NSUInteger budget = ICEMenuBarWalkNodeBudget;
        item = ICEFindItem((__bridge CFTypeRef)window, agentPID, bundle, identifiers, 0, &budget);
        if (item) break;
    }
    pid_t pid = 0;
    if (item) {
        ICEReader->getPid(item, &pid);
        // Last, since the read that found the item may be the slow one.
        if (ICEMustStop()) pid = 0;
        else ICEReader->press(item);
        CFRelease(item);
    }
    ICEDeadline = 0;
    ICEIsCancelled = nil;
    CFRelease(root);
    return pid;
}

pid_t ICEMenuBarAgentPress(NSString *bundle, NSArray<NSString *> *identifiers, NSTimeInterval deadline,
                           BOOL (^NS_NOESCAPE isCancelled)(void)) {
    return ICEPressWalk(bundle, identifiers, deadline, isCancelled);
}

pid_t ICEMenuBarAgentPressInFakeTree(NSDictionary *root, NSDictionary<NSNumber *, NSDictionary *> *apps,
                                     NSString *bundle, NSArray<NSString *> *identifiers,
                                     NSTimeInterval deadline, BOOL (^NS_NOESCAPE isCancelled)(void)) {
    __block pid_t pid = 0;
    ICEMenuBarAgentWithFakeTree(root, apps, 0, ^{
        pid = ICEPressWalk(bundle, identifiers, deadline, isCancelled);
    });
    return pid;
}
