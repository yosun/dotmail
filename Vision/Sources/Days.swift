import SwiftUI

struct Days: View {
    @Environment(Mailbox.self) private var box
    @State private var scale = Scale.day
    @State private var anchor: Date?

    var body: some View {
        GeometryReader { proxy in
            let columns = proxy.size.width >= 1080 ? 3 : 2
            let sections = box.timeline.sections(scale)
            let start = anchor.flatMap { date in
                sections.firstIndex { Calendar.dotmail.isDate($0.id, equalTo: date, toGranularity: scale.component) }
            } ?? 0
            let visible = sections.dropFirst(start).prefix(columns)

            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    Picker("Time scale", selection: $scale) {
                        ForEach(Scale.allCases) { item in Text(item.rawValue).tag(item) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 405)
                    .onChange(of: scale) { old, new in
                        if let anchor, let section = box.timeline.sections(old).first(where: {
                            Calendar.dotmail.isDate($0.id, equalTo: anchor, toGranularity: old.component)
                        }), let latest = section.cards.first?.message.time {
                            self.anchor = latest
                        }
                    }
                    Spacer()
                    Button("Latest") { anchor = nil }.disabled(start == 0)
                    Button("Older", systemImage: "chevron.left") {
                        if start + columns < sections.count { anchor = sections[start + columns].cards.first?.message.time }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(start + columns >= sections.count)
                    Button("Newer", systemImage: "chevron.right") {
                        anchor = sections[max(0, start - columns)].cards.first?.message.time
                    }
                    .labelStyle(.iconOnly)
                    .disabled(start == 0)
                }
                .padding(.horizontal, 30)
                .padding(.top, 18)

                if visible.isEmpty {
                    ContentUnavailableView("No mail here yet", systemImage: "calendar",
                        description: Text(box.connected ? "Refresh Gmail to check for conversations with Dot." : "Import a history file to browse your messages by date."))
                } else {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(visible) { section in
                            DayColumn(period: section, scale: scale) {
                                anchor = section.cards.first?.message.time
                                scale = .day
                            }
                        }
                        if visible.count < columns {
                            Spacer(minLength: 0).frame(width: max(0, (proxy.size.width - 60) / CGFloat(columns) * CGFloat(columns - visible.count) - 18))
                        }
                    }
                    .id(scale)
                    .padding(.horizontal, 28)
                }
            }
        }
    }
}

private struct DayColumn: View {
    @Environment(Mailbox.self) private var box
    @Environment(\.openWindow) private var openWindow
    let period: Period
    let scale: Scale
    let drill: () -> Void

    var saved: Bool {
        box.mail.stacks.contains { $0.messages == period.cards.map(\.id) }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(period.title(scale)).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if scale == .day {
                    Button(saved ? "Open stack" : "Peel day", systemImage: "square.stack.3d.up") {
                        openWindow(id: "stack", value: box.peelDay(period))
                    }.font(.callout)
                } else {
                    Button("Browse days", systemImage: "calendar") { drill() }.font(.callout)
                }
            }
            .padding(.horizontal, 5)
            .frame(minHeight: 62)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if scale == .day {
                        ForEach(period.cards) { card in
                            DayCard(card: card)
                        }
                    } else {
                        RecapView(messages: period.cards.flatMap { [$0.question, $0.message].compactMap { $0 } })
                        ForEach(period.topics) { card in
                            DayCard(card: card, overview: true)
                        }
                    }
                }
                .padding(.horizontal, 3)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity)
    }

    var subtitle: String {
        switch scale {
        case .day: period.id.formatted(.dateTime.month().day().year())
        case .week, .month: period.id.formatted(.dateTime.year()) + "  ·  \(period.cards.count) cards"
        case .year: "\(period.cards.count) cards"
        }
    }
}

struct DayCard: View {
    @Environment(Mailbox.self) private var box
    let card: Exchange
    var overview = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { box.show(card.id) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 9) {
                        Topic(thread: card.thread)
                        Text(card.thread.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(card.message.time, format: overview ? .dateTime.month().day() : .dateTime.hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(card.headline).font(.title3.weight(.semibold)).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(card.answer).foregroundStyle(.secondary).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 4)
                .contentShape(.rect(cornerRadius: 24))
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            HStack {
                if card.hasLater {
                    Label("Later replies", systemImage: "arrow.turn.down.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Peel(id: card.id)
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.bottom, 9)
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.12)) }
        .shadow(color: .black.opacity(0.09), radius: 4, y: 2)
    }
}

struct Peel: View {
    @Environment(Mailbox.self) private var box
    @Environment(\.openWindow) private var openWindow
    let id: String

    var body: some View {
        let saved = box.mail.notes.contains(id)
        Button(saved ? "Open note" : "Peel", systemImage: saved ? "arrow.up.right.square" : "note") {
            openWindow(id: "note", value: box.peel(id))
        }
        .font(.callout)
        .help(saved ? "Open in a separate window" : "Save to Desktop and open in a separate window")
    }
}
