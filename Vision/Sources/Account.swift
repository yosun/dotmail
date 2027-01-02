import SwiftUI
import UniformTypeIdentifiers

struct Account: View {
    @Environment(Mailbox.self) private var box
    @Environment(\.dismiss) private var dismiss
    @State private var owner = ""
    @State private var dot = ""
    @State private var pending: History?
    @State private var importing = false
    @State private var action: AccountAction?
    @State private var failure: String?

    enum AccountAction: String {
        case snapshot = "Import history"
        case sample = "Reset to sample"
        case live = "Connect Gmail"
        case disconnect = "Disconnect and clear"
    }

    var body: some View {
        VStack {
            HStack {
                Text("Dotmail settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.disabled(box.busy)
            }
            if let failure { Text(failure).foregroundStyle(.yellow) }
            Form {
                Section("Current mailbox") {
                    LabeledContent(box.mode.rawValue, value: "\(box.mail.threads.count) conversations")
                    if box.mode != .live {
                        Button("Import history", systemImage: "square.and.arrow.down") { importing = true }
                        Button("Reset to sample", systemImage: "arrow.counterclockwise") { action = .sample }
                        Text("Choose a Dotmail history JSON file from Files. Sample and imported mail stay offline. Imported notes and day stacks appear on Desktop.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Primary address", value: box.owner ?? "")
                        LabeledContent("Dot", value: box.dot ?? "")
                        Button("Disconnect and clear local mailbox", role: .destructive) { action = .disconnect }
                    }
                }
                Section("Google account") {
                    if box.configured {
                        if box.mode != .live {
                            TextField("Primary Gmail or Workspace address", text: $owner)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            TextField("Your Dot’s @dotmail.com address", text: $dot)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        Button(box.mode == .live ? "Reconnect" : "Connect Gmail") {
                            if box.mode == .live { Task { await connect() } }
                            else { action = .live }
                        }.disabled(owner.isEmpty || dot.isEmpty)
                        Text("Google grants mailbox-wide read and send access. Dotmail uses it only for mail with your Dot. Refresh manually to load new messages.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("Live mail needs a Google OAuth client. Configure Local.xcconfig in the Vision project and rebuild to connect.")
                            .font(.callout)
                    }
                }
            }
            .disabled(box.busy)
        }
        .padding(24)
        .frame(width: 685, height: 620)
        .interactiveDismissDisabled(box.busy)
        .onAppear { owner = box.owner ?? ""; dot = box.dot ?? "" }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { selection in
            Task {
                do {
                    pending = try await Snapshot.read(selection.get())
                    failure = nil
                    action = .snapshot
                } catch { failure = error.localizedDescription }
            }
        }
        .alert("Replace local workspace?", isPresented: Binding(get: { action != nil },
            set: { if !$0 { action = nil } }), presenting: action) { choice in
            Button(choice.rawValue, role: .destructive) {
                do {
                    switch choice {
                    case .live: Task { await connect() }; return
                    case .disconnect: try box.disconnect()
                    case .sample: box.replace(nil)
                    case .snapshot: if let pending { box.replace(pending) }
                    }
                    dismiss()
                } catch { failure = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { choice in
            if choice == .disconnect {
                Text("This clears the local credential, saved messages, Desktop, room placements and image targets. You can revoke Google access in your Google Account.")
            } else if choice == .snapshot {
                Text("Clear room placements and image targets and replace local mail and Desktop with \(pending?.threads.count ?? 0) imported conversations? The original file stays unchanged.")
            } else {
                Text("Switching mailboxes replaces this device’s mail, Desktop notes, room placements and image targets. Your original mail in Gmail stays unchanged.")
            }
        }
    }

    func connect() async {
        do {
            try await box.connect(owner, dot)
            dismiss()
            await box.sync()
        } catch { failure = error.localizedDescription }
    }
}
