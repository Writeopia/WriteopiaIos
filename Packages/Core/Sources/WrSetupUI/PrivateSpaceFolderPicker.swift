import SwiftUI
import UniformTypeIdentifiers
import WrDesign
import WrPersistence
import WrTheme

/// Where the private space is kept: the default location or a folder the user picks, like the
/// `WorkspacePathSelector` of the desktop app. Shown in the first-run setup and in Settings.
public struct PrivateSpaceFolderPicker: View {
    private let folder: URL?
    private let setFolder: (URL?) throws -> Void
    @State private var showsPicker = false
    @State private var errorMessage: String?

    /// `folder` is the one chosen, nil for the default; `setFolder` keeps the space there and
    /// throws when the folder can't be used.
    public init(folder: URL?, setFolder: @escaping (URL?) throws -> Void) {
        self.folder = folder
        self.setFolder = setFolder
    }

    public var body: some View {
        picker
        .animation(.default, value: errorMessage)
        .fileImporter(isPresented: $showsPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                choose(url)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    /// The whole field is the one way to change the folder (D7): the full path, wrapped when
    /// long, and "Choose…" at its end. The default location is shown as a path too.
    private var picker: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s100) {
            Button { showsPicker = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: WrTheme.Space.s100) {
                    Image(systemName: "folder")
                        .foregroundStyle(WrTheme.Colors.iconSecondary)
                    Text(verbatim: displayedPath)
                        .wrTextStyle(.bodyMedium)
                        .foregroundStyle(WrTheme.Colors.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Choose…")
                        .wrTextStyle(.labelMedium)
                        .foregroundStyle(WrTheme.Colors.accent)
                }
                .padding(.horizontal, WrTheme.Space.s150)
                .padding(.vertical, WrTheme.Space.s100)
                .frame(minHeight: 36)
                .background(WrTheme.Colors.bgHover, in: RoundedRectangle(cornerRadius: WrTheme.Radius.md))
                .contentShape(RoundedRectangle(cornerRadius: WrTheme.Radius.md))
            }
            .buttonStyle(.plain)
            .help(displayedPath)
            .accessibilityLabel(Text("Folder"))
            .accessibilityValue(Text(verbatim: displayedPath))
            .accessibilityHint(Text("Choose…"))
            .accessibilityIdentifier("folder.choose")

            HStack(spacing: WrTheme.Space.s100) {
                if let errorMessage {
                    WrErrorText(errorMessage)
                } else {
                    Label {
                        Text("Ready to use.")
                            .foregroundStyle(WrTheme.Colors.textTertiary)
                    } icon: {
                        Image(systemName: "checkmark")
                            .foregroundStyle(WrTheme.Colors.success)
                    }
                    .wrTextStyle(.bodySmall)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if folder != nil {
                    Button("Use default") { choose(nil) }
                        .buttonStyle(WrButtonStyle(kind: .ghost))
                }
            }
        }
    }

    /// The folder in use, the default one included, with the home folder as "~".
    private var displayedPath: String {
        let path = (folder ?? LocalDocumentsRepository.defaultDirectory).path(percentEncoded: false)
        let home = Self.userHome
        guard !home.isEmpty, path.hasPrefix(home) else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// The user's own home folder, not the sandbox container `NSHomeDirectory` gives.
    private static let userHome: String = {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: dir)
    }()

    private func choose(_ url: URL?) {
        do {
            try setFolder(url)
            errorMessage = nil
        } catch {
            errorMessage = String(localized: "This folder can't be used. Pick another one.")
        }
    }
}
