//
//  AddAppRequest.swift
//  Ice
//

import Foundation

/// The one pending Add of an Add App sheet. Resolving an app reads the disk off the main actor
/// and can be slow, so a request may finish after the user cancelled or picked another app:
/// starting a request cancels the one before, and only the current request commits.
@MainActor
final class AddAppRequest {
    private var task: Task<Void, Never>?
    /// Counts the requests started and cancelled; a request commits only while it is the latest.
    private var current = 0
    /// Called once when the current request ends.
    private var onEnd: (@MainActor () -> Void)?

    /// Starts resolving, cancelling any request before. `commit` runs on the main actor only if
    /// this request is still current when `resolve` finishes, and `resolve` gave an app.
    /// `onEnd` runs once when the request ends: after the commit, when `resolve` gave no app, or
    /// at once when it is cancelled or replaced, without waiting for a `resolve` that may stall.
    func start(
        resolve: @escaping @Sendable () async -> ResolvedApp?,
        commit: @escaping @MainActor (ResolvedApp) -> Void,
        onEnd: (@MainActor () -> Void)? = nil
    ) {
        endCurrent()
        current += 1
        let id = current
        self.onEnd = onEnd
        task = Task { [weak self] in
            let app = await resolve()
            // A cancelled or replaced request already ended; it commits nothing.
            guard let self, !Task.isCancelled, self.current == id else {
                return
            }
            self.task = nil
            let onEnd = self.onEnd
            self.onEnd = nil
            if let app {
                commit(app)
            }
            onEnd?()
        }
    }

    /// Drops the pending request (Cancel, or the sheet closing).
    func cancel() {
        endCurrent()
        current += 1
    }

    /// Cancels the current request and ends it now.
    private func endCurrent() {
        task?.cancel()
        task = nil
        let onEnd = onEnd
        self.onEnd = nil
        onEnd?()
    }
}
