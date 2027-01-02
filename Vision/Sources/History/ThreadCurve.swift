import simd

/// A thread exits at the facing edge of each 36 × 26 cm sheet. The two
/// surface normals can differ, e.g. a desk and a wall meeting at right angles.
struct ThreadCurve {
    let start, end: SIMD3<Float>
    private let liftA, liftB, sag: SIMD3<Float>
    private let bend: Float

    init?(from a: simd_float4x4, to b: simd_float4x4, lane: Float = 0) {
        func xyz(_ v: SIMD4<Float>) -> SIMD3<Float> { [v.x, v.y, v.z] }
        let delta = xyz(b.columns.3 - a.columns.3)
        func edge(_ pose: simd_float4x4, toward direction: SIMD3<Float>) -> SIMD3<Float> {
            let horizontal = dot(direction, xyz(pose.columns.0))
            let vertical = dot(direction, xyz(pose.columns.1))
            let local: SIMD4<Float>
            if abs(horizontal) * 0.13 >= abs(vertical) * 0.18 {
                local = [horizontal < 0 ? -0.179 : 0.179, lane, 0.009, 1]
            } else {
                local = [lane, vertical < 0 ? -0.129 : 0.129, 0.009, 1]
            }
            return xyz(pose * local)
        }
        start = edge(a, toward: delta)
        end = edge(b, toward: -delta)
        let span = distance(start, end)
        guard length(delta) > 0.03, span > 0.01 else { return nil }
        let normalA = xyz(a.columns.2), normalB = xyz(b.columns.2)
        liftA = normalA * min(span * 0.14, 0.14)
        liftB = normalB * min(span * 0.14, 0.14)
        // Keep a thread between two tabletop notes above the surface.
        let suspended = 1 - max(0, min(normalA.y, normalB.y))
        // A long cord running from a desk to a higher wall should rise near
        // the wall, leaving the central reading area clear in either direction.
        let run = length(SIMD2(end.x - start.x, end.z - start.z))
        let rise = end.y - start.y
        let turn = min(1, max(0, (normalA.y - normalB.y) * rise * 3))
        bend = turn * min(1, run) * (rise < 0 ? -1 : 1)
        let depth = min(span * span * 0.13, 0.44)
        sag = [0, -(depth - abs(bend) * max(0, depth - 0.145)) * suspended, 0]
    }

    func point(_ t: Float) -> SIMD3<Float> {
        let u = 1 - t
        let lift = (u * liftA + t * liftB) * (3 * t * u)
        let bow = 4 * t * u
        let along = bend > 0 ? t : u
        let across = t + bend * along * t * u
        let height = t + bend * (along * along * along * along * along - along)
        var position = start * (1 - across) + end * across
        position.y = start.y * (1 - height) + end.y * height
        return position + lift + sag * (bow * bow)
    }
}
