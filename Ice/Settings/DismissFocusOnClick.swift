import AppKit
import SwiftUI

private struct DismissFocusOnClick: ViewModifier {
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    guard let window = NSApp.keyWindow,
                          event.window === window,
                          !isTextInput(window.contentView?.hitTest(event.locationInWindow))
                    else {
                        return event
                    }
                    window.makeFirstResponder(nil)
                    return event
                }
            }
            .onDisappear {
                if let monitor {
                    NSEvent.removeMonitor(monitor)
                }
                monitor = nil
            }
    }

    private func isTextInput(_ view: NSView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate is NSTextField || candidate is NSTextView || candidate is NSText {
                return true
            }
            current = candidate.superview
        }
        return false
    }
}

extension View {
    func dismissFocusOnClick() -> some View {
        modifier(DismissFocusOnClick())
    }
}
