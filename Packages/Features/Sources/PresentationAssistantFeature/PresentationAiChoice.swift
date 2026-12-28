import SwiftUI
import WrDesign

/// Which AI makes a presentation.
public enum PresentationAi: String, Identifiable, Sendable {
    /// The AI of the workspace, online.
    case cloud
    /// The model running on this Mac.
    case local

    public var id: Self { self }
}

/// At the top of the wizard: the selection of the AI while there is more than one and nothing was
/// asked yet, and from then on a badge with the one in use.
struct PresentationAiChoice: View {
    private let options: [PresentationAi]
    @Binding private var selection: PresentationAi

    init(options: [PresentationAi], selection: Binding<PresentationAi>) {
        self.options = options
        _selection = selection
    }

    var body: some View {
        if options.count > 1 {
            Picker("AI", selection: $selection) {
                ForEach(options) { option in
                    switch option {
                    case .cloud: Text("Cloud AI").tag(option)
                    case .local: Text("Local AI").tag(option)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("presentation.ai")
        } else {
            Group {
                switch selection {
                case .cloud: WrPill("Connected", kind: .success)
                case .local: WrPill("Local", kind: .info)
                }
            }
            .accessibilityIdentifier("presentation.aiBadge")
        }
    }
}
