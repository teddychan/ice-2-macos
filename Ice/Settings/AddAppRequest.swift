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

    /// Starts resolving, cancelling any request before. `commit` runs on the main actor only if
    /// this request is still current when `resolve` finishes, and `resolve` gave an app. The
    /// returned task ends after the commit, or when the request ends without one.
    @discardableResult
    func start(
        resolve: @escaping @Sendable () async -> ResolvedApp?,
        commit: @escaping @MainActor (ResolvedApp) -> Void
    ) -> Task<Void, Never> {
        task?.cancel()
        current += 1
        let id = current
        let task = Task { [weak self] in
            let app = await resolve()
            guard let self, !Task.isCancelled, self.current == id, let app else {
                return
            }
            self.task = nil
            commit(app)
        }
        self.task = task
        return task
    }

    /// Drops the pending request (Cancel, or the sheet closing).
    func cancel() {
        task?.cancel()
        task = nil
        current += 1
    }
}
