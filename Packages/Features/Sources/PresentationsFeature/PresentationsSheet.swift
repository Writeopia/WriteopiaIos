import SwiftUI
import WrDesign
import WrModels
import WrPresentations
import WrTheme

/// The presentation of the document, opened from the menus: the cloud AI writes a slide deck and
/// the backend keeps it as a web page, private until published, which then lives in the documents menu.
package struct PresentationsSheet: View {
    let viewModel: PresentationsViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    package init(viewModel: PresentationsViewModel) {
        self.viewModel = viewModel
    }

    package var body: some View {
        NavigationStack {
            WrSheetList {
                Section {
                    Text("The AI writes a slide deck of this document as a web page. It shows in the documents menu, in the folder of this document. Only the members of the workspace can open it, until you publish it.")
                        .foregroundStyle(.secondary)
                }

                if let created = viewModel.created {
                    Section {
                        createdRow(created)
                    }
                }

                Section {
                    generateRow
                }
            }
            .navigationTitle("Presentation")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert(
                "Something went wrong",
                isPresented: Binding(get: { viewModel.error != nil }, set: { if !$0 { viewModel.error = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.error ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        .tint(WrTheme.Colors.accent)
    }

    @ViewBuilder
    private var generateRow: some View {
        if viewModel.isGenerating {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text(verbatim: viewModel.stage ?? WebPresentationJob.stageText(WebPresentationJob.Status.queued))
                Spacer()
                Button("Cancel") { viewModel.cancel() }
                    .accessibilityIdentifier("presentations.cancel")
                // Only closes the sheet: the view model goes on (on iOS 26, also once the person
                // leaves the app).
                Button("Do in background") { dismiss() }
                    .accessibilityIdentifier("presentations.inBackground")
            }
        } else {
            WrSheetRow("Create presentation", systemImage: "sparkles", tint: WrTheme.Colors.accent) {
                generate()
            }
            .accessibilityIdentifier("presentations.create")
        }
    }

    /// The page just made: the title opens it in the browser. It can be published, then its link copied.
    private func createdRow(_ presentation: WebPresentation) -> some View {
        HStack(spacing: 12) {
            Button {
                open(presentation)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: presentation.title)
                        Group {
                            if presentation.isPublished {
                                Text(verbatim: presentation.url)
                            } else {
                                Text("Only the members of the workspace can open it")
                            }
                        }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                }
                .foregroundStyle(WrTheme.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("presentations.published")

            if presentation.isPublished {
                Button {
                    copyLink(presentation.url)
                } label: {
                    Image(systemName: "link")
                        .frame(width: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy link")
                .accessibilityLabel("Copy link")
            } else {
                Button("Publish to web") { Task { await viewModel.publishCreated() } }
                    .disabled(viewModel.isPublishing)
                    .accessibilityIdentifier("presentations.publish")
            }
        }
    }

    private func copyLink(_ url: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        #else
        UIPasteboard.general.string = url
        #endif
    }

    private func open(_ presentation: WebPresentation) {
        Task {
            if let url = await viewModel.link(for: presentation) { openURL(url) }
        }
    }

    /// The generation goes on if the sheet closes meanwhile: the view model outlives it. The page
    /// opens in the browser and stays here.
    private func generate() {
        Task {
            if let page = await viewModel.generate() {
                open(page)
            }
        }
    }
}
