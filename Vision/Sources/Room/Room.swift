import SwiftUI
import RealityKit

@MainActor @Observable
final class Room {
    enum Phase { case closed, opening, open, closing }
    var phase = Phase.closed
    var pending: WindowLink?
    var saving = false
    var ready = false
    var problem: String?
    var foundSurfaces = false
    var visible = Set<WindowLink>()
    @ObservationIgnored let root = Entity()
    @ObservationIgnored var tracker: RoomTracker?

    var switching: Bool { phase == .opening || phase == .closing || saving }

    func enter(_ action: OpenImmersiveSpaceAction, box: Mailbox, carrying: WindowLink? = nil) {
        guard !switching else { return }
        pending = carrying
        if phase == .open { return }
        phase = .opening
        Task {
            switch await action(id: "room") {
            case .opened: break // RoomSpace owns the open/close lifecycle, including system dismissals.
            case .userCancelled: close()
            default:
                close()
                box.warning = "Couldn’t open Room. Close any other immersive experience and try again."
            }
        }
    }

    func start(_ box: Mailbox) {
        stop()
        problem = nil
        let next = RoomTracker(box: box, room: self)
        tracker = next
        next.start()
    }

    func stop() {
        tracker?.stop()
        tracker = nil
        root.children.removeAll()
        visible = []
        foundSurfaces = false
        ready = false
        saving = false
    }

    func close() {
        stop()
        phase = .closed
        pending = nil
        problem = nil
    }

    func takeDown(_ link: WindowLink, from box: Mailbox) {
        do {
            try box.place(link, at: nil)
            if pending == link { pending = nil }
        } catch { box.warning = error.localizedDescription }
    }
}

struct RoomSpace: View {
    @GestureState private var dragging = false
    @Environment(Mailbox.self) private var box
    @Environment(Room.self) private var room
    @Environment(\.scenePhase) private var activity
    @Environment(\.dismissImmersiveSpace) private var dismissRoom
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        RealityView { content, _ in
            content.add(room.root)
        } update: { _, attachments in
            if let pending = room.pending, room.ready, let view = attachments.entity(for: "preview") {
                room.tracker?.attach(view, to: pending, preview: true)
            }
            for link in room.visible {
                if let view = attachments.entity(for: link) {
                    room.tracker?.attach(view, to: link)
                }
            }
        } attachments: {
            if let pending = room.pending {
                Attachment(id: "preview") {
                    RoomPaper(link: pending, move: {}, unplace: {})
                        .environment(box).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            ForEach(box.placements.filter { room.visible.contains($0.link) }) { item in
                Attachment(id: item.link) {
                    RoomPaper(link: item.link) {
                        guard !room.saving else { return }
                        room.pending = item.link
                        openWindow(id: "home", value: HomeKey.mail)
                    } unplace: {
                        room.takeDown(item.link, from: box)
                    }
                    .environment(box)
                }
            }
        }
        .gesture(SpatialTapGesture().targetedToAnyEntity().onEnded { tap in
            let point = tap.convert(tap.location3D, from: .local, to: room.root)
            room.tracker?.tap(tap.entity, at: point)
        })
        .simultaneousGesture(DragGesture().targetedToAnyEntity()
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { drag in
                let point = drag.convert(drag.location3D, from: .local, to: room.root)
                room.tracker?.drag(drag.entity, through: point, commit: false)
            }
            .onEnded { drag in
                let point = drag.convert(drag.location3D, from: .local, to: room.root)
                room.tracker?.drag(drag.entity, through: point, commit: true)
            })
        .onChange(of: dragging) {
            if !dragging { room.tracker?.hidePreview() }
        }
        .onAppear {
            room.phase = .open
            room.start(box)
        }
        .onDisappear { room.close() }
        .onChange(of: activity) { _, state in
            if state == .background { room.stop() }
            if state == .active && room.phase == .open && room.tracker == nil { room.start(box) }
        }
        .onChange(of: box.id) {
            room.close()
            Task { await dismissRoom() }
        }
        .onChange(of: room.pending) { room.tracker?.refreshSurfaces() }
        .onChange(of: box.placements) { before, after in
            if let link = room.pending, !box.contains(link) { room.pending = nil }
            guard room.phase == .open, room.tracker != nil else { return }
            room.tracker?.reconcile()
            if before.compactMap({ $0.pin.image?.id }) != after.compactMap({ $0.pin.image?.id }) {
                room.start(box)
            }
        }
        .onChange(of: box.mail.notes) { cancelIfRemoved() }
        .onChange(of: box.mail.stacks) { cancelIfRemoved() }
    }

    private func cancelIfRemoved() {
        if let link = room.pending, !box.contains(link) { room.pending = nil }
    }
}
