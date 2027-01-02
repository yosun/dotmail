import SwiftUI

struct Inbox: View {
    @Environment(Mailbox.self) private var box
    @State private var query = ""
    @State private var archived = false

    var body: some View {
        let hits = box.mail.results(query, archived: archived)
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search all loaded mail, including Archive", text: $query)
                        .textFieldStyle(.plain).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 56)
                .background(.thinMaterial, in: .capsule)
                if query.isEmpty {
                    Picker("Folder", selection: $archived) {
                        Text("Inbox").tag(false)
                        Text("Archive").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
            }
            .padding(.top, 20)
            if hits.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No conversations" : "No matching messages",
                                       systemImage: "tray")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(hits) { hit in
                            VStack(alignment: .leading, spacing: 3) {
                                Button { box.show(hit.message.id) } label: {
                                    HStack(spacing: 16) {
                                        Topic(thread: hit.thread)
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                if hit.thread.unread { Circle().fill(.cyan).frame(width: 9) }
                                                Text(hit.thread.name).font(.headline).lineLimit(1)
                                                if hit.thread.pinned { Image(systemName: "pin.fill") }
                                                if hit.thread.action { Image(systemName: "flag.fill") }
                                                if hit.thread.archived { Image(systemName: "archivebox") }
                                                Spacer()
                                                Text(hit.message.time, format: .dateTime.month().day().year())
                                                    .font(.callout).foregroundStyle(.secondary)
                                            }
                                            Text(hit.preview).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 18).padding(.vertical, 12)
                                    .contentShape(.rect(cornerRadius: 22))
                                }
                                .buttonStyle(.plain).hoverEffect(.highlight)
                                RecapView(messages: hit.thread.messages)
                                    .padding(.horizontal, 18).padding(.bottom, 8)
                            }
                            .background(.regularMaterial, in: .rect(cornerRadius: 22))
                        }
                    }
                    .padding(.bottom, 28)
                }
            }
        }
        .padding(.horizontal, 32)
    }
}

struct RecapView: View {
    let messages: [MailMessage]
    @State private var active = false
    @State private var recap: String?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(active ? "Hide recap" : "AI recap", systemImage: "sparkles") {
                active.toggle()
            }
            .font(.callout)
            if active {
                VStack(alignment: .leading, spacing: 6) {
                    if let recap {
                        Text(recap)
                        Text("On-device summary of recent excerpts. Check the original before relying on details.")
                            .foregroundStyle(.secondary).font(.caption)
                    } else if let failure {
                        Text(failure).font(.callout).foregroundStyle(.secondary)
                    } else {
                        ProgressView("Summarizing on device")
                    }
                }
                .task(id: messages) {
                    recap = nil
                    failure = nil
                    let input = messages.sorted { $0.date < $1.date }.suffix(12)
                        .map { ($0.mine ? "You" : "Dot") + " · " + $0.time.formatted() + "\n" + $0.excerpt.prefix(430) }
                        .joined(separator: "\n\n")
                    do {
                        let result = try await Recap.summarize(input)
                        if !Task.isCancelled { recap = result }
                    } catch {
                        if !Task.isCancelled { failure = error.localizedDescription }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Conversation: View {
    let source: Exchange
    let anchor: String
    @Environment(Mailbox.self) private var box
    @State private var replying = false

    var thread: MailThread { source.thread }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button(box.tab.rawValue, systemImage: "chevron.left") { box.focus = nil }
                Spacer()
                Text(thread.name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Menu("Options", systemImage: "ellipsis") {
                    Button(thread.pinned ? "Unpin" : "Pin", systemImage: "pin") {
                        box.change(thread.id) { $0.pinned.toggle() }
                    }
                    Button(thread.action ? "Clear action" : "Mark for action", systemImage: "flag") {
                        box.change(thread.id) { $0.action.toggle() }
                    }
                    Button(thread.archived ? "Move to Inbox" : "Archive", systemImage: "archivebox") {
                        box.change(thread.id) { $0.archived.toggle() }
                        box.focus = nil
                    }
                }
                .labelStyle(.iconOnly)
                if box.connected {
                    Button("Reply", systemImage: "arrowshape.turn.up.left") { replying = true }
                        .disabled(box.busy)
                }
            }
            .padding(.vertical, 12)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 18) {
                        RecapView(messages: thread.messages)
                        ForEach(thread.messages) { message in
                            let focused = anchor == message.id
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(message.mine ? "You" : "Dot").font(.headline)
                                    Text(message.time, format: .dateTime.month().day().year().hour().minute())
                                        .foregroundStyle(.secondary)
                                    if focused { Label("Original", systemImage: "scope").foregroundStyle(.cyan) }
                                    Spacer()
                                    Peel(id: message.id)
                                }
                                .font(.callout)
                                Text(message.text)
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(20)
                            .background(message.mine ? Color.blue.opacity(0.27) : Color.white.opacity(0.11),
                                        in: .rect(cornerRadius: 22))
                            .overlay {
                                if focused { RoundedRectangle(cornerRadius: 22).strokeBorder(.cyan, lineWidth: 2) }
                            }
                            .padding(.leading, message.mine ? 100 : 0)
                            .padding(.trailing, message.mine ? 0 : 100)
                            .id(message.id)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 24)
                }
                .task(id: anchor) {
                    await Task.yield()
                    scroll.scrollTo(anchor, anchor: .top)
                }
            }
        }
        .padding(.horizontal, 32)
        .sheet(isPresented: $replying) { Compose(thread: thread) }
    }
}

struct Compose: View {
    @Environment(Mailbox.self) private var box
    @Environment(\.dismiss) private var dismiss
    let thread: MailThread?
    @State private var subject = ""
    @State private var text = ""
    @State private var failure: String?
    @State private var confirm = false
    @State private var uncertain = false
    var title: String { thread?.title ?? subject }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button("Cancel") { dismiss() }.disabled(box.busy)
                Spacer()
                Text(thread == nil ? "New message" : "Reply to Dot").font(.headline)
                Spacer()
                Button("Send", systemImage: "paperplane.fill") { confirm = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(box.busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || uncertain)
            }
            Text("To  \(box.dot ?? "")").foregroundStyle(.secondary)
            if thread == nil { TextField("Subject", text: $subject) }
            else { Text(title).font(.title3.bold()) }
            TextEditor(text: $text).padding(8).background(.regularMaterial, in: .rect(cornerRadius: 18))
            if let failure { Text(failure).foregroundStyle(.yellow) }
        }
        .padding(28)
        .frame(width: 680, height: 530)
        .interactiveDismissDisabled(box.busy || !text.isEmpty)
        .alert("Send to \(box.dot ?? "")?", isPresented: $confirm) {
            Button("Send email") {
                Task {
                    do {
                        try await box.send(title: title, text: text, replyTo: thread?.id)
                        dismiss()
                    } catch {
                        if case GmailError.uncertain = error { uncertain = true }
                        failure = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(title) }
    }
}
