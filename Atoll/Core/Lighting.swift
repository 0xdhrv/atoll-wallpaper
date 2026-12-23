import Foundation

// MARK: - OKLab / OKLCH

/// A colour in OKLab: L is perceived lightness 0...1, a/b the opponent axes.
public struct OKLab: Hashable, Sendable {
    public var L: Double
    public var a: Double
    public var b: Double

    public init(L: Double, a: Double, b: Double) {
        self.L = L
        self.a = a
        self.b = b
    }

    public var chroma: Double { hypot(a, b) }
    /// Degrees, 0...360.
    public var hue: Double {
        let h = atan2(b, a) * 180 / .pi
        return h < 0 ? h + 360 : h
    }

    public init(L: Double, chroma: Double, hue: Double) {
        let r = hue * .pi / 180
        self.init(L: L, a: chroma * cos(r), b: chroma * sin(r))
    }

    public func mixed(with other: OKLab, _ t: Double) -> OKLab {
        OKLab(L: L + (other.L - L) * t, a: a + (other.a - a) * t, b: b + (other.b - b) * t)
    }
}

extension RGB {
    private static func toLinear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static func toGamma(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    public var oklab: OKLab {
        let r = Self.toLinear(self.r), g = Self.toLinear(self.g), b = Self.toLinear(self.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return OKLab(
            L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    /// Unclamped linear sRGB for an OKLab colour.
    private static func linear(_ c: OKLab) -> (Double, Double, Double) {
        let l = pow(c.L + 0.3963377774 * c.a + 0.2158037573 * c.b, 3)
        let m = pow(c.L - 0.1055613458 * c.a - 0.0638541728 * c.b, 3)
        let s = pow(c.L - 0.0894841775 * c.a - 1.2914855480 * c.b, 3)
        return (
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    /// Converts back to sRGB. Out-of-gamut colours keep L and H and lose
    /// chroma until they fit.
    public init(oklab c: OKLab) {
        func fits(_ v: (Double, Double, Double)) -> Bool {
            let e = 1e-6
            return v.0 >= -e && v.0 <= 1 + e && v.1 >= -e && v.1 <= 1 + e && v.2 >= -e && v.2 <= 1 + e
        }
        var color = OKLab(L: min(max(c.L, 0), 1), a: c.a, b: c.b)
        if !fits(Self.linear(color)) {
            var lo = 0.0, hi = color.chroma
            let hue = color.hue
            for _ in 0..<24 {
                let mid = (lo + hi) / 2
                if fits(Self.linear(OKLab(L: color.L, chroma: mid, hue: hue))) { lo = mid } else { hi = mid }
            }
            color = OKLab(L: color.L, chroma: lo, hue: hue)
        }
        let v = Self.linear(color)
        self.init(
            r: min(max(Self.toGamma(max(v.0, 0)), 0), 1),
            g: min(max(Self.toGamma(max(v.1, 0)), 0), 1),
            b: min(max(Self.toGamma(max(v.2, 0)), 0), 1)
        )
    }
}

// MARK: - Time of day

public enum LightPhase: String, CaseIterable, Sendable {
    case dawn, day, dusk, night
}

/// How much of each phase is showing right now. Weights sum to 1.
public struct Lighting: Hashable, Sendable {
    public var dawn: Double
    public var day: Double
    public var dusk: Double
    public var night: Double

    public init(dawn: Double = 0, day: Double = 0, dusk: Double = 0, night: Double = 0) {
        let sum = max(dawn + day + dusk + night, 1e-9)
        self.dawn = dawn / sum
        self.day = day / sum
        self.dusk = dusk / sum
        self.night = night / sum
    }

    public static let fullDay = Lighting(day: 1)
    public static let fullNight = Lighting(night: 1)

    /// 0 in daylight, 1 at night. Drives stars, glowing foam and lanterns.
    public var nightness: Double { night + 0.35 * (dawn + dusk) }
    /// Sunrise and sunset light. Drives the warm glint on the water.
    public var golden: Double { dawn + dusk }

    public var dominant: LightPhase {
        let all: [(LightPhase, Double)] = [(.dawn, dawn), (.day, day), (.dusk, dusk), (.night, night)]
        return all.max { $0.1 < $1.1 }!.0
    }
}

/// Approximate sunrise and sunset in minutes after midnight, for a
/// mid-northern latitude: about 9 hours of daylight in December, 15 in June.
public func sunTimes(dayOfYear: Int) -> (sunrise: Double, sunset: Double) {
    let hours = 12 + 3 * sin(2 * .pi * (Double(dayOfYear) - 80) / 365)
    let noon = 12.5 * 60
    return (noon - hours * 30, noon + hours * 30)
}

/// The light at a given local time. Dawn and dusk each take about an hour.
public func lighting(minutes m: Double, dayOfYear: Int) -> Lighting {
    let (rise, set) = sunTimes(dayOfYear: dayOfYear)
    func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }
    // Morning: night → dawn → day. Evening: day → dusk → night.
    if m < (rise + set) / 2 {
        let intoDawn = ramp(m, rise - 70, rise - 10)
        let intoDay = ramp(m, rise + 10, rise + 70)
        return Lighting(dawn: intoDawn * (1 - intoDay), day: intoDay, night: 1 - intoDawn)
    } else {
        let intoDusk = ramp(m, set - 70, set - 10)
        let intoNight = ramp(m, set + 10, set + 70)
        return Lighting(day: 1 - intoDusk, dusk: intoDusk * (1 - intoNight), night: intoNight)
    }
}

public func lighting(at date: Date, calendar: Calendar = .current) -> Lighting {
    let c = calendar.dateComponents([.hour, .minute, .second], from: date)
    let minutes = Double(c.hour ?? 12) * 60 + Double(c.minute ?? 0) + Double(c.second ?? 0) / 60
    let doy = calendar.ordinality(of: .day, in: .year, for: date) ?? 172
    return lighting(minutes: minutes, dayOfYear: doy)
}

// MARK: - Palettes per phase

/// Re-lights one colour: scales lightness and chroma, then tints it part of the way
/// toward the light. Tinting, not turning the hue: blue on its way to orange would
/// pass through green. Some of the colour's own strength always stays.
private func relight(_ rgb: RGB, L: Double, C: Double, hue: Double, pull: Double) -> RGB {
    let c = rgb.oklab
    let own = c.chroma * C
    let mixed = OKLab(L: c.L * L, chroma: own, hue: c.hue).mixed(with: OKLab(L: c.L * L, chroma: 0.1 * C, hue: hue), pull)
    return RGB(oklab: OKLab(L: c.L * L, chroma: max(mixed.chroma, own * 0.7), hue: mixed.hue))
}

private func lit(_ p: ThemePalette, plateL: Double, waterL: Double, C: Double, hue: Double, pull: Double,
                 line: RGB, accent: RGB) -> ThemePalette {
    ThemePalette(
        plate: relight(p.plate, L: plateL, C: C, hue: hue, pull: pull * 0.6),
        edge: relight(p.edge, L: waterL + 0.05, C: C, hue: hue, pull: pull),
        line: line,
        near: relight(p.near, L: waterL, C: C, hue: hue, pull: pull),
        far: relight(p.far, L: waterL, C: C, hue: hue, pull: pull),
        accent: accent,
        shadow: relight(p.shadow, L: waterL * 0.9, C: C, hue: hue, pull: pull)
    )
}

/// Every plate keeps at least 4.5:1 against white label text: lower L, keep H.
public func ensurePlateContrast(_ p: ThemePalette) -> ThemePalette {
    var p = p
    var c = p.plate.oklab
    var guardrail = 0
    while contrastRatio(p.plate, .white) < 4.55, guardrail < 100 {
        c.L -= 0.005
        p.plate = RGB(oklab: c)
        guardrail += 1
    }
    return p
}

extension ThemeDefinition {
    /// The palette for one phase. A hand-tuned `dusk` palette in the theme
    /// file is used for night; everything else is derived from the day palette.
    public func palette(for phase: LightPhase) -> ThemePalette {
        let base = palette
        let derived: ThemePalette
        // Among trees the accent is a sunlit leaf, not a sparkle, so low sun warms it instead of replacing it.
        let leaves = generator == .clearing && style != .dunes
        switch phase {
        case .day:
            return base
        case .dawn:
            derived = lit(base, plateL: 0.94, waterL: 0.9, C: 0.95, hue: 15, pull: 0.16,
                          line: relight(base.line, L: 0.98, C: 1, hue: 20, pull: 0.5),
                          accent: leaves ? relight(base.accent, L: 1, C: 1, hue: 60, pull: 0.3) : RGB(oklab: OKLab(L: 0.9, chroma: 0.07, hue: 60)))
        case .dusk:
            derived = lit(base, plateL: 0.86, waterL: 0.78, C: 1.05, hue: 45, pull: 0.25,
                          line: relight(base.line, L: 0.95, C: 1, hue: 55, pull: 0.6),
                          accent: leaves ? relight(base.accent, L: 0.95, C: 1.1, hue: 75, pull: 0.5) : RGB(oklab: OKLab(L: 0.86, chroma: 0.13, hue: 75)))
        case .night:
            if let dusk { return ensurePlateContrast(dusk) }
            derived = lit(base, plateL: 0.66, waterL: 0.5, C: 0.6, hue: 255, pull: 0.35,
                          // Foam glows faintly cyan at night, clouds and tree shadows don't; stars are warm white.
                          line: generator == .shore ? RGB(oklab: OKLab(L: 0.8, chroma: 0.09, hue: 195))
                              : relight(base.line, L: generator == .canopy ? 0.8 : 0.5, C: 0.6, hue: 255, pull: 0.35),
                          accent: RGB(oklab: OKLab(L: 0.95, chroma: 0.04, hue: 90)))
        }
        return ensurePlateContrast(derived)
    }

    /// The palette for a moment: phases blended in OKLab, then the plate guard.
    public func palette(for light: Lighting) -> ThemePalette {
        let parts: [(LightPhase, Double)] = [(.dawn, light.dawn), (.day, light.day), (.dusk, light.dusk), (.night, light.night)]
            .filter { $0.1 > 0.0001 }
        guard let first = parts.first else { return palette }
        if parts.count == 1 { return palette(for: first.0) }
        func blend(_ key: KeyPath<ThemePalette, RGB>) -> RGB {
            var L = 0.0, a = 0.0, b = 0.0
            for (phase, w) in parts {
                let c = palette(for: phase)[keyPath: key].oklab
                L += c.L * w
                a += c.a * w
                b += c.b * w
            }
            return RGB(oklab: OKLab(L: L, a: a, b: b))
        }
        return ensurePlateContrast(ThemePalette(
            plate: blend(\.plate), edge: blend(\.edge), line: blend(\.line), near: blend(\.near),
            far: blend(\.far), accent: blend(\.accent), shadow: blend(\.shadow)
        ))
    }
}

/// How the scene follows the time of day.
public enum LightingMode: String, CaseIterable, Codable, Sendable {
    /// Dawn, day, dusk and night from the Mac's clock.
    case clock
    /// Day in Light Mode, night in Dark Mode.
    case appearance
    /// Always daylight.
    case day

    public var label: String {
        switch self {
        case .clock: return "Follow the clock"
        case .appearance: return "Follow appearance"
        case .day: return "Always day"
        }
    }
}
