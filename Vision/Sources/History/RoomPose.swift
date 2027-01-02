import Foundation
import simd

/// ARKit planes and reference images lie in XZ. Paper uses XY, with +Z pointing out.
enum RoomPose {
    static func surface(_ point: SIMD3<Float>, normal: SIMD3<Float>,
                        viewer: SIMD3<Float>, wall: Bool) -> simd_float4x4 {
        let toward = viewer - point
        let up: SIMD3<Float> = [0, 1, 0]
        let front = wall ? normalize(dot(normal, toward) < 0 ? -normal : normal) : up
        // On a tabletop keep the near edge toward the reader, even for a side approach.
        let away = SIMD3<Float>(-toward.x, 0, -toward.z)
        let top = wall ? up : (length_squared(away) < 0.0001 ? [0, 0, -1] : normalize(away))
        let right = normalize(cross(top, front))
        return pose(point, right, cross(front, right), front)
    }

    static func image(_ transform: simd_float4x4) -> simd_float4x4 {
        transform * pose(.zero, [1, 0, 0], [0, 0, -1], [0, 1, 0])
    }

    private static func pose(_ point: SIMD3<Float>, _ right: SIMD3<Float>, _ top: SIMD3<Float>,
                             _ front: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(SIMD4(right, 0), SIMD4(top, 0), SIMD4(front, 0),
                      SIMD4(point + front * 0.002, 1))
    }
}

/// Session-only poses. A print can be reacquired with a new ARKit ID before
/// the removal of its previous detection reaches the app.
struct RoomLocations {
    private var tracked = [UUID: (anchor: UUID, pose: simd_float4x4)]()

    mutating func update(_ key: UUID, anchor: UUID, pose: simd_float4x4?) {
        if let pose { tracked[key] = (anchor, pose) }
        else if tracked[key]?.anchor == anchor { tracked[key] = nil }
    }

    subscript(_ key: UUID) -> simd_float4x4? { tracked[key]?.pose }
}
