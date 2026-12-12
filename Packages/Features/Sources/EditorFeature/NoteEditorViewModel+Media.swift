import DrawingFeature
import Foundation
import WriteopiaUI
import WrModels

extension NoteEditorViewModel {
    // MARK: - Images

    /// Adds a picked image: it's saved on the device and shown right away, then uploaded in the
    /// open space so other devices can see it, like `addImage` of the Compose app. When the
    /// upload fails the image stays local.
    public func addImage(_ data: Data) async {
        guard writeopiaManager.isEditable else { return }

        guard let jpeg = ImageProcessing.jpeg(from: data) else {
            imageError = String(localized: "This image can't be added.")
            return
        }

        let file: URL
        do {
            file = try ImageFiles.save(jpeg)
        } catch {
            imageError = String(localized: "The image couldn't be saved on this device.")
            return
        }

        guard let stepId = writeopiaManager.addImage(
            path: file.path(percentEncoded: false),
            uploading: imageUploader != nil
        ) else { return }

        guard let imageUploader else { return }
        let url = try? await imageUploader.uploadImage(jpeg, fileName: file.lastPathComponent, mimeType: "image/jpeg")
        writeopiaManager.imageUploadFinished(stepId: stepId, url: url)
    }

    // MARK: - Drawing

    /// Stores a drawing from the drawing editor: a new `DRAWING` step at the end of the document,
    /// or the updated strokes of the step with `stepId`. Empty new drawings are dropped.
    public func saveDrawing(_ drawing: DrawingData, stepId: String?) {
        if let stepId {
            writeopiaManager.updateText(drawing.toJson(), stepId: stepId)
        } else if !drawing.isEmpty {
            writeopiaManager.addAtTheEnd(StoryStep(type: .drawing, text: drawing.toJson(), position: Rank.first))
        }
    }

    // MARK: - Equations

    /// Whether the cloud can read and render equations right now.
    public var canConvertToEquation: Bool { equations != nil }

    /// Asks the cloud AI to read the equation in the drawing `stepId` and replaces the drawing
    /// with it, at the same position, like `convertDrawingToEquation` of the Compose editor.
    /// Undo brings the drawing back.
    public func convertDrawingToEquation(stepId: String) {
        guard writeopiaManager.isEditable, equationTasks[stepId] == nil,
              let step = writeopiaManager.step(withId: stepId),
              step.type.number == StoryType.drawing.number,
              let drawingJson = step.text, !drawingJson.isEmpty
        else { return }
        guard let equations else {
            equationError = String(localized: "Sign in to an online workspace to use the cloud AI.")
            return
        }

        writeopiaManager.convertingDrawingStepIds.insert(stepId)
        equationTasks[stepId] = Task { [weak self] in
            defer {
                // A cancelled task was replaced by another on the same step: that one owns the state now.
                if !Task.isCancelled {
                    self?.writeopiaManager.convertingDrawingStepIds.remove(stepId)
                    self?.equationTasks[stepId] = nil
                }
            }
            do {
                let equation = try await equations.recognizeEquation(drawingJson: drawingJson)
                guard !Task.isCancelled, let self else { return }
                // The drawing may have left the document while the AI read it.
                guard writeopiaManager.step(withId: stepId)?.type.number == StoryType.drawing.number else { return }
                writeopiaManager.setEquation(stepId: stepId, latex: equation.latex, imageUrl: equation.imageUrl)
            } catch {
                guard !Task.isCancelled else { return }
                self?.equationError = error.userMessage
            }
        }
    }

    /// Opens the dialog that edits the LaTeX of the equation `stepId`.
    public func editEquation(stepId: String) {
        guard writeopiaManager.isEditable, let step = writeopiaManager.step(withId: stepId) else { return }
        equationEdition = EquationEdition(stepId: stepId, latex: step.text ?? "")
    }

    /// Puts the LaTeX of the dialog in its equation, with the picture the backend renders of it.
    /// Without the cloud the step keeps the LaTeX as text and no picture.
    public func saveEquation() {
        guard let edition = equationEdition else { return }
        equationEdition = nil
        let latex = edition.latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latex.isEmpty, writeopiaManager.isEditable else { return }

        guard let equations else {
            writeopiaManager.setEquation(stepId: edition.stepId, latex: latex, imageUrl: nil)
            return
        }

        writeopiaManager.renderingEquationStepIds.insert(edition.stepId)
        equationTasks[edition.stepId]?.cancel()
        equationTasks[edition.stepId] = Task { [weak self] in
            defer {
                // A cancelled task was replaced by another on the same step: that one owns the state now.
                if !Task.isCancelled {
                    self?.writeopiaManager.renderingEquationStepIds.remove(edition.stepId)
                    self?.equationTasks[edition.stepId] = nil
                }
            }
            do {
                let equation = try await equations.renderEquation(latex: latex)
                guard !Task.isCancelled, let self else { return }
                writeopiaManager.setEquation(stepId: edition.stepId, latex: equation.latex, imageUrl: equation.imageUrl)
            } catch {
                guard !Task.isCancelled else { return }
                self?.equationError = error.userMessage
            }
        }
    }
}
