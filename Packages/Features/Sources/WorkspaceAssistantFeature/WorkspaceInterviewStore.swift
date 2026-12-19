import Foundation
import WrStorage

/// The interview of each user on the device.
public protocol WorkspaceInterviewStore: AnyObject {
    /// The interview of `userId`, or nil when there is none or it can't be read anymore.
    func load(userId: String) -> WorkspaceInterviewState?
    func save(_ state: WorkspaceInterviewState, userId: String)
}

/// The interviews in the preferences, one JSON entry per user (`wr.workspaceInterviews`).
public final class PreferencesWorkspaceInterviewStore: WorkspaceInterviewStore {
    private let preferences: Preferences

    public init(preferences: Preferences) {
        self.preferences = preferences
    }

    public func load(userId: String) -> WorkspaceInterviewState? {
        all()[userId]
    }

    public func save(_ state: WorkspaceInterviewState, userId: String) {
        var interviews = all()
        interviews[userId] = state
        preferences.setCodable(interviews, for: .workspaceInterviews)
    }

    private func all() -> [String: WorkspaceInterviewState] {
        preferences.codable([String: WorkspaceInterviewState].self, .workspaceInterviews) ?? [:]
    }
}

/// Kept in memory only: for previews and tests.
public final class InMemoryWorkspaceInterviewStore: WorkspaceInterviewStore {
    private var interviews: [String: WorkspaceInterviewState] = [:]

    public init() {}

    public func load(userId: String) -> WorkspaceInterviewState? {
        interviews[userId]
    }

    public func save(_ state: WorkspaceInterviewState, userId: String) {
        interviews[userId] = state
    }
}
