import Foundation
import WrModels

extension LocalDocumentsRepository {
    // MARK: - StepStore

    /// The editor's word: a step it deletes leaves a tombstone, so no sync brings it back until
    /// the backend is told; a step it writes again (an undo, say) loses its tombstone.
    public func saveEdit(document: WrDocument, changedSteps: [StoryStep], deletedStepIds: [String]) throws {
        let document = try keepingStoredIcon(document)
        let now = Date.nowMillis
        try db.transaction {
            try writeMetadata(document)
            for step in changedSteps {
                try db.run("DELETE FROM story_step_tombstone WHERE step_id = ?", [.text(step.id)])
                try writeStep(step, documentId: document.id)
            }
            for id in deletedStepIds {
                try db.run("DELETE FROM story_step WHERE id = ? AND document_id = ?", [.text(id), .text(document.id)])
                try db.run(
                    "INSERT OR REPLACE INTO story_step_tombstone (step_id, document_id, workspace_id, deleted_at) VALUES (?, ?, ?, ?)",
                    [.text(id), .text(document.id), .text(document.workspaceId.isEmpty ? workspaceId : document.workspaceId), .integer(now)]
                )
            }
        }
    }

    // MARK: - Step tombstones, used by the sync

    /// The steps deleted here that the backend has not been told about yet, oldest first.
    public func storedStepTombstones() throws -> [StepTombstone] {
        try db.query(
            "SELECT step_id, document_id, workspace_id, deleted_at FROM story_step_tombstone ORDER BY deleted_at"
        ) { row in
            guard let stepId = row.text(0) else { return nil }
            return StepTombstone(
                stepId: stepId,
                documentId: row.text(1) ?? "",
                workspaceId: row.text(2) ?? workspaceId,
                deletedAt: row.integer(3) ?? 0
            )
        }
    }

    /// Forgets the tombstones of `stepIds`, once the backend has them.
    public func deleteStepTombstones(_ stepIds: [String]) throws {
        for id in stepIds {
            try db.run("DELETE FROM story_step_tombstone WHERE step_id = ?", [.text(id)])
        }
    }
}
