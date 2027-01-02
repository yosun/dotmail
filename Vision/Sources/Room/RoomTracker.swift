import ARKit
import RealityKit
import SwiftUI

/// One provider set per open Room. Only the IDs survive on device. Never render a
/// last-known world transform in a new origin, even while ARKit is relocalizing.
@MainActor final class RoomTracker {
    private let box: Mailbox
    private unowned let room: Room
    private let workspace: UUID
    private let session = ARKitSession()
    private let world = WorldTrackingProvider()
    private let planes = PlaneDetectionProvider(alignments: [.vertical, .horizontal])
    private var observers = [Task<Void, Never>]()
    private var surfaces = [UUID: ModelEntity]()
    private var meshes = [UUID: Task<Void, Never>]()
    private var bodies = [WindowLink: Entity]()
    private var locations = RoomLocations()
    private var trackedBodies = [UUID: WindowLink]()
    private let threads = RoomThreads()
    private weak var readerView: ViewAttachmentEntity?
    private var known = Set<UUID>()
    private var adding: UUID?
    private let preview = Entity()
    private var active: Bool { room.tracker === self && workspace == box.id }

    init(box: Mailbox, room: Room) {
        self.box = box
        self.room = room
        workspace = box.id
    }

    func start() {
        preview.isEnabled = false
        room.root.addChild(preview)
        #if targetEnvironment(simulator)
        room.ready = true
        PreviewSurfaces.install(in: room.root)
        reconcile()
        refreshSurfaces()
        #if DEBUG
        if CommandLine.arguments.contains("-RoomPreview"), box.mode == .demo,
           box.placements.isEmpty, let day = box.timeline.sections(.day).dropFirst().first {
            // Run the same placement and save path as a tap on each test surface.
            for wall in [true, false] {
                room.pending = wall ? box.peel("budget-0") : box.peelDay(day)
                refreshSurfaces()
                if let panel = surfaces.values.first(where: { ($0.position.x > 0) == wall }) {
                    tap(panel, at: panel.position)
                }
            }
            refreshSurfaces()
            reconcile()
        }
        if CommandLine.arguments.contains("-ThreadPreview"), box.mode == .demo,
           let wall = box.threadMap.links(for: "budget").last {
            room.follow("budget", on: wall, in: box)
            connect()
        }
        #endif
        #else
        observers.append(Task { await run() })
        #endif
    }

    func stop() {
        for task in observers { task.cancel() }
        observers.removeAll()
        clearSurfaces()
        session.stop()
    }

    private func run() async {
        guard WorldTrackingProvider.isSupported, PlaneDetectionProvider.isSupported else {
            room.problem = "Room tracking is unavailable. You can still open notes from Desktop."
            return
        }
        let access = await session.requestAuthorization(for: [.worldSensing])
        guard active else { return }
        guard access[.worldSensing] == .allowed else {
            room.problem = "Allow World Sensing for Dotmail in Settings to place and find notes."
            return
        }
        let targets = box.placements.compactMap { $0.pin.image }
        let references = await Task.detached { targets.compactMap { try? $0.reference() } }.value
        guard active else { return }
        var providers: [any DataProvider] = [world, planes]
        var imageProvider: ImageTrackingProvider?
        if !references.isEmpty && ImageTrackingProvider.isSupported {
            let provider = ImageTrackingProvider(referenceImages: references)
            imageProvider = provider
            providers.append(provider)
        }
        if targets.count > references.count || (!targets.isEmpty && imageProvider == nil) {
            box.warning = "Some image targets are unavailable. You can move their notes from Desktop."
        }
        do {
            try await session.run(providers)
        } catch {
            if active { room.problem = "Couldn’t start tracking. Check World Sensing and try again." }
            return
        }
        guard active else { session.stop(); return }
        room.ready = true
        observers.append(Task {
            for await update in world.anchorUpdates {
                guard active, !Task.isCancelled else { return }
                let anchor = update.anchor
                if update.event == .removed {
                    known.remove(anchor.id)
                } else {
                    known.insert(anchor.id)
                }
                updatePose(anchor.id, anchor: anchor.id,
                           pose: update.event != .removed && anchor.isTracked ? anchor.originFromAnchorTransform : nil)
            }
        })
        observers.append(Task {
            for await update in planes.anchorUpdates {
                guard active, !Task.isCancelled else { return }
                guard room.pending != nil else { continue }
                surface(update.anchor, removed: update.event == .removed)
            }
        })
        if let imageProvider {
            observers.append(Task {
                for await update in imageProvider.anchorUpdates {
                    guard active, !Task.isCancelled else { return }
                    let anchor = update.anchor
                    guard let name = anchor.referenceImage.name, let id = UUID(uuidString: name) else { continue }
                    let tracked = update.event != .removed && anchor.isTracked
                    updatePose(id, anchor: anchor.id, pose: tracked ? RoomPose.image(anchor.originFromAnchorTransform) : nil)
                }
            })
        }
        observers.append(Task {
            for await event in session.events {
                guard active, !Task.isCancelled else { return }
                switch event {
                case .authorizationChanged(.worldSensing, .denied):
                    room.problem = "Allow World Sensing for Dotmail in Settings to continue."
                case .dataProviderStateChanged(_, .stopped, _):
                    room.problem = "Tracking stopped. Try again to find your notes."
                default: continue
                }
                room.stop()
                return
            }
        })
        refreshSurfaces()
    }

    func refreshSurfaces() {
        clearSurfaces()
        guard active, room.ready, room.pending != nil else { return }
        #if targetEnvironment(simulator)
        for wall in [true, false] {
            let model = PreviewSurfaces.target(wall: wall)
            surfaces[UUID()] = model
            room.root.addChild(model)
        }
        room.foundSurfaces = true
        #else
        for plane in planes.allAnchors { surface(plane, removed: false) }
        #endif
    }

    private func clearSurfaces() {
        hidePreview()
        for task in meshes.values { task.cancel() }
        meshes.removeAll()
        for surface in surfaces.values { surface.removeFromParent() }
        surfaces.removeAll()
        room.foundSurfaces = false
    }

    private func surface(_ plane: PlaneAnchor, removed: Bool) {
        let id = plane.id
        meshes[id]?.cancel()
        guard !removed && SurfaceMesh.supports(plane) else {
            surfaces.removeValue(forKey: id)?.removeFromParent()
            meshes[id] = nil
            room.foundSurfaces = !surfaces.isEmpty
            return
        }
        meshes[id] = Task {
            let model = try? await SurfaceMesh.make(plane)
            guard !Task.isCancelled, active, room.pending != nil else { return }
            meshes[id] = nil
            if let model, let existing = surfaces[id] {
                // Keep the same input target while ARKit refines a plane mid-gesture.
                existing.transform = model.transform
                existing.model = model.model
                existing.collision = model.collision
            } else if let model {
                surfaces[id] = model
                room.root.addChild(model)
            } else {
                surfaces.removeValue(forKey: id)?.removeFromParent()
            }
            room.foundSurfaces = !surfaces.isEmpty
        }
    }

    private var viewer: SIMD3<Float>? {
        #if targetEnvironment(simulator)
        return [0, 1.6, 0]
        #else
        guard let device = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()),
              device.isTracked else { return nil }
        let eye = device.originFromAnchorTransform.columns.3
        return SIMD3(eye.x, eye.y, eye.z)
        #endif
    }

    func hidePreview() { preview.isEnabled = false }

    // Gesture locations can float off the original plane. Always hit-test the
    // current triangles so releasing over a gap can't create a free-floating note.
    func drag(_ surface: Entity, through point: SIMD3<Float>, commit: Bool) {
        guard active, room.pending != nil, !room.saving, let viewer,
              surfaces.values.contains(where: { $0 === surface }),
              distance(point, viewer) > 0.01,
              let hit = room.root.scene?.raycast(origin: viewer, direction: normalize(point - viewer),
                  query: .nearest, mask: .placementSurface, relativeTo: room.root).first else {
            hidePreview()
            return
        }
        if commit {
            hidePreview()
            tap(hit.entity, at: hit.position)
            return
        }
        let normal = hit.entity.orientation.act([0, 1, 0])
        let wall = abs(normal.y) < 0.5
        preview.transform = Transform(matrix: RoomPose.surface(hit.position, normal: normal,
                                                              viewer: viewer, wall: wall))
        preview.isEnabled = wall || viewer.y > hit.position.y
    }

    func tap(_ surface: Entity, at point: SIMD3<Float>) {
        if active, room.pending == nil, let path = threads.path(for: surface) {
            room.follow(path.threadID, on: path.to, in: box)
            return
        }
        guard active, room.ready, !room.saving, let link = room.pending,
              surfaces.values.contains(where: { $0 === surface }) else { return }
        let normal = surface.orientation.act([0, 1, 0])
        let wall = abs(normal.y) < 0.5
        #if targetEnvironment(simulator)
        do {
            try box.place(link, at: .preview(point: point, wall: wall))
            room.pending = nil
        } catch { box.warning = error.localizedDescription }
        #else
        guard let viewer else {
            box.warning = "Tracking is catching up. Look around the room and try again."
            return
        }
        guard wall || viewer.y > point.y else {
            box.warning = "Choose the top of the surface."
            return
        }
        let pose = RoomPose.surface(point, normal: normal, viewer: viewer, wall: wall)
        let anchor = WorldAnchor(originFromAnchorTransform: pose)
        adding = anchor.id
        room.saving = true
        Task {
            defer {
                adding = nil
                if active { room.saving = false }
            }
            do {
                try await world.addAnchor(anchor)
                guard active, room.pending == link, box.contains(link) else {
                    try? await world.removeAnchor(anchor)
                    return
                }
                do {
                    try box.place(link, at: wall ? .wall(anchor.id) : .table(anchor.id))
                    room.pending = nil
                    reconcile()
                } catch {
                    box.warning = error.localizedDescription
                    try? await world.removeAnchor(anchor)
                }
            } catch {
                if active {
                    box.warning = "Couldn’t save this spot. Look around and try another surface, or take down an older note."
                }
            }
        }
        #endif
    }

    private func updatePose(_ key: UUID, anchor: UUID, pose: simd_float4x4?) {
        locations.update(key, anchor: anchor, pose: pose)
        if let link = trackedBodies[key], let entity = bodies[link], let current = locations[key] {
            // Refinements are frequent. Move only this entity without rebuilding SwiftUI.
            entity.transform = Transform(matrix: current)
            threads.moved(link, bodies: bodies)
            if room.reading?.link == link, let readerView {
                positionReader(readerView, on: entity)
            }
        } else {
            reconcile()
        }
    }

    /// Resolve visibility when tracking changes or another window edits the Desktop.
    func reconcile() {
        guard active else { return }
        let placements = box.placements
        #if !targetEnvironment(simulator)
        // ARKit replays our old anchors even when a note was removed outside Room.
        // Reserve the in-flight ID because .added can arrive before addAnchor returns.
        let keep = Set(placements.compactMap { $0.pin.anchorID })
        for id in known.subtracting(keep) where id != adding && box.canRetireAnchors {
            known.remove(id)
            locations.update(id, anchor: id, pose: nil)
            Task { try? await world.removeAnchor(forID: id) }
        }
        #endif

        trackedBodies.removeAll(keepingCapacity: true)
        var visible = Set<WindowLink>()
        for item in placements where item.link.workspace == workspace {
            let pose: simd_float4x4?
            switch item.pin {
            case .wall(let id), .table(let id): pose = locations[id]
            case .image(let target): pose = locations[target.id]
            #if targetEnvironment(simulator)
            case .preview(let point, let wall):
                pose = RoomPose.surface(point, normal: PreviewSurfaces.wallNormal, viewer: [0, 1.6, 0], wall: wall)
            #endif
            }
            guard let pose else { continue }
            visible.insert(item.link)
            if let body = bodies[item.link] {
                body.transform = Transform(matrix: pose)
            } else {
                let body = PaperBody.make(stack: item.link.stack)
                body.transform = Transform(matrix: pose)
                bodies[item.link] = body
                room.root.addChild(body)
            }
            if let key = item.pin.anchorID ?? item.pin.image?.id {
                trackedBodies[key] = item.link
            }
        }
        for link in room.visible.subtracting(visible) {
            bodies.removeValue(forKey: link)?.removeFromParent()
        }
        if visible != room.visible { room.visible = visible }
        connect()
    }

    func connect() {
        guard active else { return }
        if let selection = room.reading, !room.visible.contains(selection.link)
            || !box.threadMap.threads(at: selection.link).contains(selection.threadID) { room.reading = nil }
        if room.reading == nil {
            readerView?.removeFromParent()
            readerView = nil
        }
        let paths = room.showThreads ? box.threadMap.paths(visible: room.visible) : []
        threads.show(paths, focus: room.reading?.threadID, bodies: bodies, in: room.root)
    }

    func attachReader(_ view: ViewAttachmentEntity, to link: WindowLink) {
        guard let body = bodies[link] else { return }
        if readerView !== view {
            readerView?.removeFromParent()
            readerView = view
        }
        let width = view.attachment.bounds.extents.x
        view.scale = SIMD3(repeating: width > 0 ? 0.38 / width : 1)
        positionReader(view, on: body)
        if view.parent !== body { body.addChild(view) }
    }

    private func positionReader(_ view: ViewAttachmentEntity, on body: Entity) {
        // Stand the reader up on a desk, or suspend it just above a wall note.
        let flat = body.orientation.act([0, 0, 1]).y > 0.7
        view.position = flat ? [0, 0.18, 0.15] : [0, 0.29, 0.035]
        view.orientation = simd_quatf(angle: flat ? 1.16 : 0, axis: [1, 0, 0])
    }

    func attach(_ view: ViewAttachmentEntity, to link: WindowLink, preview isPreview: Bool = false) {
        guard let body = isPreview ? preview : bodies[link], view.parent !== body else { return }
        if isPreview { body.children.removeAll() }
        let width = view.attachment.bounds.extents.x
        view.scale = SIMD3(repeating: width > 0 ? 0.36 / width : 1)
        view.position = [0, 0, 0.0045]
        body.addChild(view)
    }
}
