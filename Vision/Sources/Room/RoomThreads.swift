import RealityKit
import UIKit

extension UIColor {
    /// A stable accent across launches. Membership always comes from the thread ID.
    static func thread(_ id: String) -> UIColor {
        let colors: [UIColor] = [.systemIndigo, .systemPink, .systemMint, .systemOrange, .systemCyan,
                                 UIColor(red: 0.97, green: 0.24, blue: 0.12, alpha: 1)]
        return colors[id.utf8.reduce(0) { $0 + Int($1) } % colors.count]
    }
}

/// One mesh per visible hop, no scene-wide update loop. ARKit refinements
/// only reshape the few cords that touch the moving note.
@MainActor final class RoomThreads {
    private var cords = [ThreadPath: Cord]()
    private var incident = [WindowLink: [ThreadPath]]()

    func show(_ paths: [ThreadPath], focus: String?, bodies: [WindowLink: Entity], in root: Entity) {
        var lanes = [Set<WindowLink>: Int]()
        var active = Set<ThreadPath>()
        incident.removeAll(keepingCapacity: true)
        for path in paths where focus == nil || path.threadID == focus {
            // Keep busy stacks legible. Following a thread always shows its whole chain.
            if focus == nil && active.count >= 32 { break }
            let ends: Set = [path.from, path.to]
            let lane = lanes[ends, default: 0]
            guard lane < 3, let a = bodies[path.from], let b = bodies[path.to] else { continue }
            let cord: Cord
            if let existing = cords[path] {
                cord = existing
            } else {
                guard let created = try? Cord(thread: path.threadID) else { continue }
                cord = created
                cords[path] = created
                root.addChild(cord.node)
            }
            lanes[ends] = lane + 1
            active.insert(path)
            incident[path.from, default: []].append(path)
            incident[path.to, default: []].append(path)
            cord.lane = [0, -0.038, 0.038][lane]
            cord.update(a, b)
        }
        for path in cords.keys where !active.contains(path) {
            cords.removeValue(forKey: path)?.node.removeFromParent()
        }
    }

    func moved(_ link: WindowLink, bodies: [WindowLink: Entity]) {
        for path in incident[link] ?? [] {
            if let a = bodies[path.from], let b = bodies[path.to] { cords[path]?.update(a, b) }
        }
    }

    func path(for target: Entity) -> ThreadPath? {
        cords.first { $0.value.arrow === target }?.key
    }
}

@MainActor private final class Cord {
    private static let sides = 8
    private static let segments = 32
    private static let ring: [SIMD2<Float>] = (0..<sides).map { i in
        let angle = Float(i) * 2 * Float.pi / Float(sides)
        return [cos(angle), sin(angle)]
    }
    private static let bead = MeshResource.generateSphere(radius: 0.010)
    private static let pointer = MeshResource.generateCone(height: 0.042, radius: 0.014)
    private let mesh: LowLevelMesh
    let node: ModelEntity
    let arrow: ModelEntity
    private let start, end: ModelEntity
    var lane: Float = 0

    init(thread: String) throws {
        let n = Self.sides, count = Self.segments
        mesh = try LowLevelMesh(descriptor: .init(
            vertexCapacity: (count + 1) * n,
            vertexAttributes: [.init(semantic: .position, format: .float3, offset: 0)],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: MemoryLayout<SIMD3<Float>>.stride)],
            indexCapacity: count * n * 6, indexType: .uint32))
        mesh.withUnsafeMutableIndices { raw in
            let indices = raw.bindMemory(to: UInt32.self)
            for i in 0..<(count * n) {
                let next = (i / n) * n + (i + 1) % n
                for (j, vertex) in [i, next, i+n, next, next+n, i+n].enumerated() {
                    indices[i*6+j] = UInt32(vertex)
                }
            }
        }
        let tint = UIColor.thread(thread)
        let material = UnlitMaterial(color: tint)
        node = ModelEntity(mesh: try MeshResource(from: mesh), materials: [material])
        let pin = SimpleMaterial(color: tint, roughness: 0.28, isMetallic: false)
        start = ModelEntity(mesh: Self.bead, materials: [pin])
        end = ModelEntity(mesh: Self.bead, materials: [pin])
        arrow = ModelEntity(mesh: Self.pointer, materials: [material])
        arrow.components.set(InputTargetComponent())
        arrow.components.set(CollisionComponent(shapes: [.generateSphere(radius: 0.038)],
                                                 filter: CollisionFilter(group: [], mask: [])))
        arrow.components.set(HoverEffectComponent())
        for part in [start, end, arrow] { node.addChild(part) }
    }

    func update(_ a: Entity, _ b: Entity) {
        guard let curve = ThreadCurve(from: a.transform.matrix, to: b.transform.matrix, lane: lane) else {
            node.isEnabled = false
            return
        }
        node.isEnabled = true
        start.position = curve.start
        end.position = curve.end
        arrow.position = curve.point(0.5)
        let direction = curve.point(0.51) - curve.point(0.49)
        let forward = length_squared(direction) > 1e-10 ? direction : curve.end - curve.start
        arrow.orientation = simd_quatf(from: [0, 1, 0], to: normalize(forward))

        let count = Self.segments
        var low = curve.start, high = curve.end
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            let vertices = raw.bindMemory(to: SIMD3<Float>.self)
            var axis = SIMD3<Float>(0, 1, 0)
            for i in 0...count {
                let t = Float(i) / Float(count)
                let center = curve.point(t)
                low = simd_min(low, center)
                high = simd_max(high, center)
                let change = curve.point(t + 0.001) - curve.point(t - 0.001)
                let tangent = length_squared(change) > 1e-12 ? normalize(change) : normalize(curve.end - curve.start)
                if abs(dot(tangent, axis)) > 0.99 {
                    axis = abs(tangent.x) < 0.9 ? [1, 0, 0] : [0, 0, 1]
                }
                let side = normalize(cross(tangent, axis))
                axis = cross(side, tangent)
                for (j, v) in Self.ring.enumerated() {
                    vertices[i * Self.sides + j] = center + 0.0036 * (axis * v.x + side * v.y)
                }
            }
        }
        mesh.parts.replaceAll([.init(indexCount: mesh.indexCapacity,
                                     bounds: BoundingBox(min: low - 0.004, max: high + 0.004))])
    }
}
