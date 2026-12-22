import SwiftUI
import WrDesign
import WrModels
import WrTheme

/// Who can open an item: its workspace or anyone with the link, and people outside the workspace,
/// by email. The same as the dialog of the webapp and the Compose app.
package struct ShareSheet: View {
    @Bindable var viewModel: ShareViewModel
    @Environment(\.dismiss) private var dismiss

    package init(viewModel: ShareViewModel) {
        self.viewModel = viewModel
    }

    package var body: some View {
        NavigationStack {
            WrSheetList {
                if let access = viewModel.access {
                    visibility(access)
                    people(access)
                } else if viewModel.isWorking {
                    ProgressView()
                } else {
                    Button("Try again") { Task { await viewModel.load() } }
                }
                if let error = viewModel.error {
                    Text(verbatim: error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("share.error")
                }
            }
            .navigationTitle(Text("Share \"\(viewModel.title)\""))
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(WrTheme.Colors.accent)
        .task { await viewModel.load() }
    }

    private func visibility(_ access: ItemAccess) -> some View {
        Section {
            Picker(
                "Who can open it",
                selection: Binding(
                    get: { access.isPublic },
                    set: { isPublic in Task { await viewModel.setPublic(isPublic) } }
                )
            ) {
                Text("Workspace").tag(false)
                Text("Anyone with the link").tag(true)
            }
            .disabled(viewModel.isWorking)
            .accessibilityIdentifier("share.visibility")
            Button("Copy link", systemImage: "link") { copy(access.link) }
                .accessibilityIdentifier("share.copyLink")
        } footer: {
            if access.isPublic {
                Text("No account needed.")
            } else {
                Text("The members of the workspace, and the people you invite.")
            }
        }
    }

    private func people(_ access: ItemAccess) -> some View {
        Section {
            HStack {
                TextField("name@example.com", text: $viewModel.email)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { invite() }
                    .accessibilityIdentifier("share.email")
                Button("Invite") { invite() }
                    .disabled(viewModel.isWorking || viewModel.email.isEmpty)
                    .accessibilityIdentifier("share.invite")
            }
            ForEach(access.people) { person in
                HStack {
                    Text(verbatim: person.email)
                        .lineLimit(1)
                    Spacer()
                    Text("Can view")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await viewModel.remove(person) }
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isWorking)
                    .accessibilityLabel("Remove \(person.email)")
                }
            }
        } header: {
            Text("People outside the workspace")
        } footer: {
            Text("They get an email, and open it with a free account of that address.")
        }
    }

    private func invite() {
        Task { await viewModel.invite() }
    }

    private func copy(_ link: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        #else
        UIPasteboard.general.string = link
        #endif
    }
}
