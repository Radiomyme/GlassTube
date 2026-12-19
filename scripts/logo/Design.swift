// GlassTube logo generator — the "Obsidian" look: the glass mark on a very dark take on the app's
// indigo → violet → rose gradient, lit by an iridescent rim light.
// Every layer is resolution independent: effect sizes derive from the mark side S.
//
// tvOS parallax layers:
//   Back   — the ground (opaque): dark gradient, violet pool behind the mark, rose corner glow.
//   Middle — only a soft, wide halo (nothing hard-edged that could separate from the glass).
//   Front  — the glass with its rim light (both contours) and a tight outer halo, all locked together.
// The hole of the play triangle stays near-black in every layer: that is what keeps it legible small.

import CoreGraphics
import Foundation

// MARK: - Palette

let indigo = RGB(hex: 0x1a1250), violet = RGB(hex: 0x5c33a8), rose = RGB(hex: 0xb84d8f)
/// Iridescent sweep sampled from the glass itself: cyan → azure → violet → magenta → pink → cyan.
let iridescentStops: [RGB] = [
    RGB(hex: 0x5ee2ff), RGB(hex: 0x4d7bff), RGB(hex: 0x8a55ff), RGB(hex: 0xd651f0), RGB(hex: 0xff6fae),
    RGB(hex: 0x5ee2ff),
]
func iridescent(_ t: Float) -> RGB {
    var u = t - floor(t)
    u *= Float(iridescentStops.count - 1)
    let i = min(Int(u), iridescentStops.count - 2)
    let f = u - Float(i)
    let s = f * f * (3 - 2 * f)
    return iridescentStops[i].mix(iridescentStops[i + 1], s)
}

// MARK: - Stage

/// A canvas with the mark placed: S = side of the (square) master crop in px, centred at (cx, cy).
struct Stage {
    let w: Int, h: Int
    let S: Double, cx: Double, cy: Double
    var scale: Float { Float(S) / 700 }  // effect sizes are tuned at S = 700
    /// Mark-relative coordinates: (0,0) at the mark centre, ±0.5 at the crop edges.
    func uv(_ x: Int, _ y: Int) -> (Float, Float) {
        (Float((Double(x) + 0.5 - cx) / S), Float((Double(y) + 0.5 - cy) / S))
    }
}

struct Layers { let back: Img; let middle: Img; let front: Img }

func flatten(_ l: Layers) -> Img {
    let o = l.back.copy(); o.over(l.middle); o.over(l.front); o.clampAll(); return o
}

/// The mark placed on a stage: glass, ring coverage, and the hole / outside masks around it.
struct Placed {
    let glass: Img
    let shape: Plane
    /// 1 inside the play-triangle hole, 0 elsewhere (anti-aliased).
    let hole: Plane
    /// 1 outside the outer contour, 0 elsewhere (anti-aliased).
    let outside: Plane
}

func place(_ glass: Img, _ shape: Plane, on st: Stage) -> Placed {
    let g = Img(st.w, st.h)
    g.place(glass, x: st.cx - st.S / 2, y: st.cy - st.S / 2, w: st.S, h: st.S)
    let sImg = Img(shape.w, shape.h)
    for i in 0..<(shape.w * shape.h) { let v = shape.v[i]; for c in 0..<4 { sImg.p[i * 4 + c] = v } }
    let s = Img(st.w, st.h)
    s.place(sImg, x: st.cx - st.S / 2, y: st.cy - st.S / 2, w: st.S, h: st.S)
    let cover = Plane(st.w, st.h, values: s.alphaPlane())
    // Empty pixels not connected to the canvas border are the hole.
    let empty = cover.v.map { $0 < 0.5 }
    let comp = components(empty, w: st.w, h: st.h)
    var hole = Plane(st.w, st.h), outside = Plane(st.w, st.h)
    for i in 0..<(st.w * st.h) where comp.labels[i] != 0 {
        if comp.touchesBorder[Int(comp.labels[i])] { outside.v[i] = 1 } else { hole.v[i] = 1 }
    }
    // Anti-alias the masks so they meet the ring's own soft edge.
    let aa = Double(max(0.6, st.S / 1400))
    return Placed(glass: g, shape: cover, hole: hole.blurred(aa), outside: outside.blurred(aa))
}

/// Coloured light as an "over" layer: premultiplied colour = c·I, alpha = I.
func lightLayer(_ st: Stage, intensity: Plane, color: (Int, Int) -> RGB, gain: Float) -> Img {
    let o = Img(st.w, st.h)
    for y in 0..<st.h {
        for x in 0..<st.w {
            let i = y * st.w + x
            let I = clamp01(intensity.v[i] * gain)
            guard I > 1e-4 else { continue }
            let c = color(x, y)
            o.p[i * 4] = c.r * I; o.p[i * 4 + 1] = c.g * I; o.p[i * 4 + 2] = c.b * I; o.p[i * 4 + 3] = I
        }
    }
    return o
}

func luminance(_ g: Img, _ i: Int) -> Float { 0.2126 * g.p[i * 4] + 0.7152 * g.p[i * 4 + 1] + 0.0722 * g.p[i * 4 + 2] }

/// Normalised gradient magnitude of the blurred coverage: a thin band centred on both contours.
func rimField(_ st: Stage, _ m: Placed, sigma: Float) -> Plane {
    let b = m.shape.blurred(Double(sigma))
    var e = Plane(st.w, st.h)
    var mx: Float = 1e-6
    for y in 1..<(st.h - 1) {
        for x in 1..<(st.w - 1) {
            let gx = b[x + 1, y] - b[x - 1, y], gy = b[x, y + 1] - b[x, y - 1]
            let g = (gx * gx + gy * gy).squareRoot()
            e[x, y] = g; mx = max(mx, g)
        }
    }
    return e.map { $0 / mx }
}

// MARK: - Ground

/// Extra soft light on the ground, in canvas-relative units (0…1 on each axis).
struct Glow { let x: Float, y: Float, radius: Float, color: RGB, amount: Float }

/// The ground: #0b0820 at the top-left deepening to #07050f, a violet pool behind the mark
/// (darkened inside the hole), a faint rose glow toward the bottom-right corner.
func ground(_ st: Stage, _ m: Placed, extra: [Glow] = []) -> Img {
    let back = Img(st.w, st.h)
    let holeShade = m.hole.blurred(Double(0.016 * st.S))
    let aspect = Float(st.w) / Float(st.h)
    for y in 0..<st.h {
        for x in 0..<st.w {
            let i = y * st.w + x
            let cxn = (Float(x) + 0.5) / Float(st.w), cyn = (Float(y) + 0.5) / Float(st.h)
            var c = RGB(hex: 0x0d0a26).mix(RGB(hex: 0x07050f), clamp01((cxn * 0.45 + cyn * 0.75) / 1.2))
            // violet pool behind the mark: indigo wide, violet core
            let (u, v) = st.uv(x, y)
            let r2 = u * u + (v - 0.02) * (v - 0.02)
            let pool = 1 - 0.88 * holeShade.v[i]
            c = c.mix(indigo, 0.62 * exp(-r2 / 0.36) * pool)
            c = c.mix(violet, 0.28 * exp(-r2 / 0.07) * pool)
            // rose glow in the bottom-right corner
            let dx = (cxn - 1.02) * aspect, dy = cyn - 1.05
            c = c.mix(rose, 0.16 * exp(-(dx * dx + dy * dy) / 0.30))
            for g in extra {
                let ex = (cxn - g.x) * aspect, ey = cyn - g.y
                c = c.mix(g.color, g.amount * exp(-(ex * ex + ey * ey) / (g.radius * g.radius)))
            }
            back.p[i * 4] = c.r; back.p[i * 4 + 1] = c.g; back.p[i * 4 + 2] = c.b; back.p[i * 4 + 3] = 1
        }
    }
    return back
}

// MARK: - Layers

func renderObsidian(_ st: Stage, _ m: Placed, groundGlows: [Glow] = []) -> Layers {
    let s = st.scale
    let back = ground(st, m, extra: groundGlows)
    let angleColor: (Int, Int) -> RGB = { x, y in
        let (u, v) = st.uv(x, y)
        return iridescent(atan2(v, u) / (2 * .pi) + 0.62)
    }
    // Middle: one soft, wide halo, kept out of the hole.
    let wide = m.shape.blurred(Double(0.075 * st.S))
    let holeSoft = m.hole.blurred(Double(0.03 * st.S))
    var glow = Plane(st.w, st.h)
    for i in 0..<glow.v.count { glow.v[i] = wide.v[i] * (1 - min(1, holeSoft.v[i] * 1.35)) }
    let middle = lightLayer(st, intensity: glow, color: angleColor, gain: 0.62)

    // Front: the glass, a tight outer halo and the rim light on both contours, brighter toward
    // the top-left key light. The inner (hole) rim is dimmer, thinner and pulled toward violet.
    let front = Img(st.w, st.h)
    let tight = m.shape.blurred(Double(10 * s))
    let haloLayer = lightLayer(st, intensity: Plane(st.w, st.h, values: (0..<(st.w * st.h)).map {
        max(0, tight.v[$0] - m.shape.v[$0]) * m.outside.v[$0] * 1.4
    }), color: angleColor, gain: 0.6)
    front.over(haloLayer)
    front.over(m.glass)
    let rimSharp = rimField(st, m, sigma: max(0.7, 1.6 * s)), rimSoft = rimField(st, m, sigma: max(1.5, 6 * s))
    let nearHole = m.hole.blurred(Double(8 * s)), nearOutside = m.outside.blurred(Double(8 * s))
    for y in 0..<st.h {
        for x in 0..<st.w {
            let i = y * st.w + x
            let (u, v) = st.uv(x, y)
            let key = 0.45 + 0.55 * max(0, (-u * 0.6 - v * 0.8) / max(1e-4, (u * u + v * v).squareRoot()))
            let inner = nearHole.v[i] / max(1e-5, nearHole.v[i] + nearOutside.v[i])
            let outerK = rimSharp.v[i] * 0.9 + rimSoft.v[i] * 0.35
            let innerK = rimSharp.v[i] * 0.55
            let k = clamp01(outerK * (1 - inner) + innerK * inner) * key
            guard k > 1e-3 else { continue }
            let base = angleColor(x, y)
            let c = base.mix(RGB(hex: 0x8a55ff), 0.5 * inner).mix(RGB(1, 1, 1), 0.3)
            for (ch, cv) in [c.r, c.g, c.b].enumerated() { front.p[i * 4 + ch] += cv * k }
            front.p[i * 4 + 3] = max(front.p[i * 4 + 3], max(front.p[i * 4], front.p[i * 4 + 1], front.p[i * 4 + 2]))
        }
    }
    front.clampAll()
    return Layers(back: back, middle: middle, front: front)
}
