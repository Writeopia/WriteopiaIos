import Foundation
import WrModels

/// Saves an edit of a document step by step, like `OnUpdateDocumentTracker` of the Compose
/// app: only the steps that changed are written.
public protocol StepStore: AnyObject {
    func saveEdit(document: WrDocument, changedSteps: [StoryStep], deletedStepIds: [String]) throws
}
