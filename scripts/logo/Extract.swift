// GlassTube logo generator — difference matting of the glass mark from the source render.

import CoreGraphics
import Foundation

struct Mark {
    /// Premultiplied RGBA glass (translucent), square.
    let glass: Img
    /// Geometric coverage of the ring (0…1), same size as `glass`.
    let shape: Plane
}

/// Fits c0 + c1 x + c2 y + c3 x² + c4 xy + c5 y² by least squares (normalised coordinates).
func fitQuadratic(_ samples: [(x: Double, y: Double, v: Double)]) -> [Double] {
    var ata = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 6)
    var atb = [Double](repeating: 0, count: 6)
    for s in samples {
        let f = [1, s.x, s.y, s.x * s.x, s.x * s.y, s.y * s.y]
        for i in 0..<6 {
            atb[i] += f[i] * s.v
            for j in 0..<6 { ata[i][j] += f[i] * f[j] }
        }
    }
    // Gaussian elimination with partial pivoting
    var a = ata, b = atb
    for col in 0..<6 {
        let piv = (col..<6).max { abs(a[$0][col]) < abs(a[$1][col]) }!
        a.swapAt(col, piv); b.swapAt(col, piv)
        for r in (col + 1)..<6 {
            let k = a[r][col] / a[col][col]
            for c in col..<6 { a[r][c] -= k * a[col][c] }
            b[r] -= k * b[col]
        }
    }
    var x = [Double](repeating: 0, count: 6)
    for r in stride(from: 5, through: 0, by: -1) {
        var s = b[r]
        for c in (r + 1)..<6 { s -= a[r][c] * x[c] }
        x[r] = s / a[r][r]
    }
    return x
}

func evalQuadratic(_ c: [Double], _ x: Double, _ y: Double) -> Float {
    Float(c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y)
}

func extractMark(source path: String, debugDir: String?) -> Mark {
    let src = Img.load(path)
    let (w, h) = (src.w, src.h)
    let n = w * h
    log("source \(w)x\(h)")

    // 1. Smooth background model from a border band, robust to the (darker) drop shadow.
    let band = Int(Double(w) * 0.11)
    var coeffs = [[Double]]()
    for c in 0..<3 {
        var samples = [(x: Double, y: Double, v: Double)]()
        for y in stride(from: 4, to: h - 4, by: 8) {
            for x in stride(from: 4, to: w - 4, by: 8)
            where x < band || y < band || x >= w - band || y >= h - band {
                samples.append((Double(x) / Double(w), Double(y) / Double(h), Double(src.p[(y * w + x) * 4 + c])))
            }
        }
        var cf = fitQuadratic(samples)
        for _ in 0..<3 {  // trim outliers and refit
            let res = samples.map { $0.v - Double(evalQuadratic(cf, $0.x, $0.y)) }
            let sd = (res.map { $0 * $0 }.reduce(0, +) / Double(res.count)).squareRoot()
            samples = zip(samples, res).filter { abs($0.1) < 2.2 * sd + 1e-4 }.map(\.0)
            cf = fitQuadratic(samples)
        }
        coeffs.append(cf)
    }
    var bg = [Plane](repeating: Plane(w, h), count: 3)
    for c in 0..<3 {
        for y in 0..<h {
            for x in 0..<w { bg[c][x, y] = evalQuadratic(coeffs[c], Double(x) / Double(w), Double(y) / Double(h)) }
        }
    }
    let centre = (0..<3).map { bg[$0][w / 2, h / 2] * 255 }
    let corner = (0..<3).map { bg[$0][0, 0] * 255 }
    log("background centre rgb \(centre.map { Int($0.rounded()) }) corner \(corner.map { Int($0.rounded()) })")

    // 2. Per-pixel minimum alpha that explains the colour against the background
    //    (the most transparent glass consistent with the photo), and a "lift" signal
    //    that ignores darkening (shadows) so the drop shadow is not part of the mark.
    var aMin = Plane(w, h), lift = Plane(w, h)
    for i in 0..<n {
        var am: Float = 0, up: Float = 0
        for c in 0..<3 {
            let s = src.p[i * 4 + c], b = bg[c].v[i]
            if s > b { am = max(am, (s - b) / max(1 - b, 1e-3)); up = max(up, s - b) }
            else { am = max(am, (b - s) / max(b, 1e-3)) }
        }
        aMin.v[i] = am; lift.v[i] = up
    }

    // 3. Ring shape: threshold the lift, close small gaps (clear glass), keep the biggest
    //    component, re-open the triangular hole, fill bubbles, then anti-alias.
    let liftS = lift.blurred(1.2)
    var core = liftS.v.map { $0 > 0.12 }
    // morphological closing (radius rc): dilate then erode via distance transforms
    let rc: Float = 26
    let dOut = distanceTransform(core, w: w, h: h)
    let dilated = dOut.map { $0 <= rc * rc }
    let dIn = distanceTransform(dilated.map { !$0 }, w: w, h: h)
    core = dIn.map { $0 > rc * rc }
    // keep largest component
    let comp = components(core, w: w, h: h)
    let biggest = comp.sizes.indices.dropFirst().max { comp.sizes[$0] < comp.sizes[$1] }!
    var ring = comp.labels.map { Int($0) == biggest }
    // holes: complement components not touching the border; keep only the largest (the triangle) open
    let holes = components(ring.map { !$0 }, w: w, h: h)
    let interior = holes.sizes.indices.dropFirst().filter { !holes.touchesBorder[$0] }
    let mainHole = interior.max { holes.sizes[$0] < holes.sizes[$1] }
    for i in 0..<n {
        let l = Int(holes.labels[i])
        if l != 0 && !holes.touchesBorder[l] && l != mainHole { ring[i] = true }
    }
    log("ring px \(ring.filter { $0 }.count), hole px \(mainHole.map { holes.sizes[$0] } ?? 0)")
    // Both contours of the ring are convex (a rounded play triangle), so take the convex hull
    // of the outer silhouette and of the triangular hole: removes bloom bumps and rim notches
    // and gives vector-clean, anti-aliased edges.
    let outerHull = convexHull(of: ring, w: w, h: h)
    // The hole is re-detected with a stricter, luminance-like criterion: the teal light that
    // spills into the hole's top-left corner must not be mistaken for glass.
    var meanLift = Plane(w, h)
    for i in 0..<n {
        var s: Float = 0
        for c in 0..<3 { s += src.p[i * 4 + c] - bg[c].v[i] }
        meanLift.v[i] = s / 3
    }
    meanLift = meanLift.blurred(1.2)
    let strict = meanLift.v.map { $0 > 0.16 }
    let sd = distanceTransform(strict, w: w, h: h).map { $0 <= rc * rc }
    let strictClosed = distanceTransform(sd.map { !$0 }, w: w, h: h).map { $0 > rc * rc }
    let strictHoles = components(strictClosed.map { !$0 }, w: w, h: h)
    // the hole component is the one covering most of the first-pass hole
    var votes = [Int](repeating: 0, count: strictHoles.sizes.count)
    for i in 0..<n where mainHole != nil && Int(holes.labels[i]) == mainHole! { votes[Int(strictHoles.labels[i])] += 1 }
    votes[0] = 0
    let strictHole = votes.indices.max { votes[$0] < votes[$1] }!
    let holeMask = strictHoles.labels.map { Int($0) == strictHole }
    log("strict hole px \(strictHoles.sizes[strictHole])")
    let holeHull = convexHull(of: holeMask, w: w, h: h, inset: 0)
    let shapeImg = Img(w, h)
    shapeImg.draw { ctx in
        let path = CGMutablePath()
        func add(_ pts: [CGPoint]) {
            path.addLines(between: pts.map { CGPoint(x: $0.x, y: Double(h) - $0.y) }); path.closeSubpath()
        }
        add(outerHull); add(holeHull)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath(using: .evenOdd)
    }
    var shape = Plane(w, h, values: shapeImg.alphaPlane())
    log("hull points outer \(outerHull.count), hole \(holeHull.count)")
    // depth inside the ring (px), used to fade in the glass body behind the rim highlights
    let depth = Plane(w, h, values: distanceTransform(shape.v.map { $0 < 0.5 }, w: w, h: h).map { $0.squareRoot() })

    // 4. Alpha + un-premultiplied colour.
    let floorA: Float = 0.42
    let out = Img(w, h)
    for i in 0..<n {
        let m = shape.v[i]
        guard m > 0 else { continue }
        let a = max(aMin.v[i] * 1.04, floorA * smoothstep(0.5, 7, depth.v[i]), 0.02)
        let alpha = min(1, a) * m
        for c in 0..<3 {
            let fg = clamp01((src.p[i * 4 + c] - (1 - a) * bg[c].v[i]) / a)
            out.p[i * 4 + c] = fg * alpha
        }
        out.p[i * 4 + 3] = alpha
    }

    // 5. Square crop around the optical centre (between bbox centre and area centroid).
    var minX = w, maxX = 0, minY = h, maxY = 0
    var sx: Double = 0, sy: Double = 0, sa: Double = 0
    for y in 0..<h {
        for x in 0..<w where shape[x, y] > 0.5 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            sx += Double(x); sy += Double(y); sa += 1
        }
    }
    let bw = maxX - minX, bh = maxY - minY
    let cx = (Double(minX + maxX) / 2 * 0.5 + sx / sa * 0.5)
    let cy = Double(minY + maxY) / 2
    let side = Int(Double(max(bw, bh)) * 1.08)
    let ox = Int(cx - Double(side) / 2), oy = Int(cy - Double(side) / 2)
    log("bbox \(minX),\(minY) \(bw)x\(bh); optical centre \(Int(cx)),\(Int(cy)); crop \(side)px")
    let glass = out.crop(x: ox, y: oy, w: side, h: side)
    var shapeCrop = Plane(side, side)
    for y in 0..<side {
        for x in 0..<side {
            let X = x + ox, Y = y + oy
            if X >= 0 && Y >= 0 && X < w && Y < h { shapeCrop[x, y] = shape[X, Y] }
        }
    }
    shape = shapeCrop

    if let dir = debugDir {
        func planeImg(_ p: Plane, gain: Float = 1) -> Img {
            let o = Img(p.w, p.h)
            for i in 0..<(p.w * p.h) { let v = clamp01(p.v[i] * gain); o.p[i * 4] = v; o.p[i * 4 + 1] = v; o.p[i * 4 + 2] = v; o.p[i * 4 + 3] = 1 }
            return o
        }
        planeImg(lift, gain: 6).resized(1000, 1000).save("\(dir)/debug-lift.png")
        planeImg(aMin, gain: 2).resized(1000, 1000).save("\(dir)/debug-amin.png")
        planeImg(shape).resized(1000, 1000).save("\(dir)/debug-shape.png")
    }
    return Mark(glass: glass, shape: shape)
}

func log(_ s: String) { FileHandle.standardError.write(("· " + s + "\n").data(using: .utf8)!) }

/// Convex hull (monotone chain) of the pixel squares covered by `mask`; edges pulled in by `inset` px.
func convexHull(of mask: [Bool], w: Int, h: Int, inset: Double = 0.6) -> [CGPoint] {
    var pts = [CGPoint]()
    for y in 0..<h {
        var first = -1, last = -1
        for x in 0..<w where mask[y * w + x] { if first < 0 { first = x }; last = x }
        if first >= 0 {
            pts.append(CGPoint(x: Double(first), y: Double(y))); pts.append(CGPoint(x: Double(first), y: Double(y + 1)))
            pts.append(CGPoint(x: Double(last + 1), y: Double(y))); pts.append(CGPoint(x: Double(last + 1), y: Double(y + 1)))
        }
    }
    pts.sort { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
    func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
    var lower = [CGPoint](), upper = [CGPoint]()
    for p in pts {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
        lower.append(p)
    }
    for p in pts.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
        upper.append(p)
    }
    var hull = Array(lower.dropLast() + upper.dropLast())
    // pull every vertex toward the centroid by `inset` px (tiny uniform erosion)
    let cx = hull.map(\.x).reduce(0, +) / Double(hull.count), cy = hull.map(\.y).reduce(0, +) / Double(hull.count)
    hull = hull.map { p in
        let dx = p.x - cx, dy = p.y - cy, d = (dx * dx + dy * dy).squareRoot()
        return CGPoint(x: p.x - dx / d * inset, y: p.y - dy / d * inset)
    }
    return hull
}
