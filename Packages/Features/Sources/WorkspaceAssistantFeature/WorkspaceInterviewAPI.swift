import Foundation
import WrNetwork

/// The workspace interview with the cloud AI, and the workspace made from it.
public protocol WorkspaceInterviewAPI {
    /// The next step: another question, or the workspace the AI proposes.
    func next(answers: [InterviewAnswer], languages: [String]) async throws -> WorkspaceInterviewResponse

    /// Creates the workspace `name` with `structure` and the Tutorials folder; answers its id.
    func create(name: String, structure: WorkspaceStructure) async throws -> String
}

public struct WorkspaceInterviewError: LocalizedError, Equatable {
    public let message: String

    public var errorDescription: String? { message }
}

/// The backend's AI service: `POST api/ai/workspace-interview/next` and `.../workspace`.
public final class WorkspaceInterviewService: WorkspaceInterviewAPI {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func next(answers: [InterviewAnswer], languages: [String]) async throws -> WorkspaceInterviewResponse {
        let response: WorkspaceInterviewResponse = try await client.send(
            .post,
            "api/ai/workspace-interview/next",
            body: WorkspaceInterviewRequest(answers: answers, languages: languages)
        )
        guard response.question != nil || response.structure != nil else {
            throw WorkspaceInterviewError(message: response.error ?? "Workspace interview failed")
        }
        return response
    }

    public func create(name: String, structure: WorkspaceStructure) async throws -> String {
        let response: CreateWorkspaceFromInterviewResponse = try await client.send(
            .post,
            "api/ai/workspace-interview/workspace",
            body: CreateWorkspaceFromInterviewRequest(name: name, structure: structure)
        )
        guard let workspaceId = response.workspaceId else {
            throw WorkspaceInterviewError(message: "The workspace was not created")
        }
        return workspaceId
    }
}
