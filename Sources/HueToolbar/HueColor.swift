import Foundation

/// A plain RGB color (components 0...1) used to preview what a scene looks like.
struct SwatchColor: Sendable, Equatable {
    let r: Double
    let g: Double
    let b: Double
}

/// Converts Hue light color representations into approximate sRGB for previews.
enum HueColor {
    /// CIE xy (Hue color gamut) → sRGB. `brightness` is the luminance to render at.
    static func fromXY(x: Double, y: Double, brightness: Double = 1.0) -> SwatchColor {
        let yy = max(y, 1e-4)
        let Y = brightness
        let X = (Y / yy) * x
        let Z = (Y / yy) * (1 - x - y)

        // Wide-gamut RGB (D65) matrix used by the Hue SDK.
        var r =  X * 1.656492 - Y * 0.354851 - Z * 0.255038
        var g = -X * 0.707196 + Y * 1.655397 + Z * 0.036152
        var b =  X * 0.051713 - Y * 0.121364 + Z * 1.011530

        func gamma(_ c: Double) -> Double {
            let c = max(0, c)
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        r = gamma(r); g = gamma(g); b = gamma(b)

        // Normalize so the brightest channel hits its ceiling (keeps hue, avoids dark swatches).
        let m = max(r, g, b, 1)
        return SwatchColor(r: r / m, g: g / m, b: b / m)
    }

    /// Color temperature in mireds → approximate sRGB (warm/white scenes).
    static func fromMired(_ mired: Int) -> SwatchColor {
        fromKelvin(1_000_000.0 / Double(max(mired, 1)))
    }

    /// Kelvin → sRGB (Tanner Helland approximation).
    static func fromKelvin(_ kelvin: Double) -> SwatchColor {
        let t = min(max(kelvin, 1000), 40000) / 100
        let r: Double = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let g: Double = t <= 66
            ? 99.4708025861 * log(t) - 161.1195681661
            : 288.1221695283 * pow(t - 60, -0.0755148492)
        let b: Double = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307)
        func clamp(_ c: Double) -> Double { min(max(c, 0), 255) / 255 }
        return SwatchColor(r: clamp(r), g: clamp(g), b: clamp(b))
    }
}
