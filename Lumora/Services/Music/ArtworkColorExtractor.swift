//
//  ArtworkColorExtractor.swift
//  Lumora
//
//  Off-main-thread native CoreImage (CIAreaAverage) dominant color extractor
//  with bounded per-track caching and obsidian-luminous HSB normalization.
//

import CoreImage
import Foundation
import SwiftUI

nonisolated struct AdaptiveAuraPalette: Equatable, Sendable {
    let primaryR: Double
    let primaryG: Double
    let primaryB: Double
    let secondaryR: Double
    let secondaryG: Double
    let secondaryB: Double
    let accentR: Double
    let accentG: Double
    let accentB: Double

    var primaryColor: Color { Color(red: primaryR, green: primaryG, blue: primaryB) }
    var secondaryColor: Color { Color(red: secondaryR, green: secondaryG, blue: secondaryB) }
    var accentColor: Color { Color(red: accentR, green: accentG, blue: accentB) }

    var auraGradientStops: [Color] {
        [primaryColor, secondaryColor, accentColor, secondaryColor, primaryColor]
    }

    var equalizerColors: [Color] {
        [primaryColor, secondaryColor, accentColor]
    }
}

nonisolated final class ArtworkColorExtractor: @unchecked Sendable {
    static let shared = ArtworkColorExtractor()

    private let lock = NSLock()
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
    private var cache: [String: AdaptiveAuraPalette] = [:]
    private let maxCacheEntries = 32

    private init() {}

    func extractPalette(from cgImage: CGImage, cacheKey: String) -> AdaptiveAuraPalette? {
        if let cached = cachedPalette(for: cacheKey) {
            return cached
        }

        let ciImage = CIImage(cgImage: cgImage)
        let extent = ciImage.extent
        guard !extent.isEmpty,
              let filter = CIFilter(name: "CIAreaAverage") else { return nil }

        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return nil }

        var bitmap = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            output,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        let palette = Self.buildLuminousPalette(
            r: Double(bitmap[0]) / 255.0,
            g: Double(bitmap[1]) / 255.0,
            b: Double(bitmap[2]) / 255.0
        )
        storePalette(palette, for: cacheKey)
        return palette
    }

    static func buildLuminousPalette(r: Double, g: Double, b: Double) -> AdaptiveAuraPalette {
        let (h, s, v) = rgbToHSV(r: r, g: g, b: b)
        // Ensure dark or desaturated covers still produce a vibrant OLED-friendly glow
        let baseSat = s < 0.14 ? 0.42 : min(0.92, max(0.58, s * 1.18))
        let baseVal = min(1.0, max(0.76, v * 1.25))
        let baseHue = s < 0.08 ? 0.62 : h // Near-monochrome artwork leans to cool cobalt

        let p = hsvToRGB(h: baseHue, s: baseSat, v: baseVal)
        let sec = hsvToRGB(h: (baseHue + 0.085).truncatingRemainder(dividingBy: 1.0), s: min(0.95, baseSat * 1.05), v: min(1.0, baseVal * 1.04))
        let acc = hsvToRGB(h: (baseHue + 0.915).truncatingRemainder(dividingBy: 1.0), s: max(0.45, baseSat * 0.88), v: min(1.0, baseVal * 1.08))

        return AdaptiveAuraPalette(
            primaryR: p.0, primaryG: p.1, primaryB: p.2,
            secondaryR: sec.0, secondaryG: sec.1, secondaryB: sec.2,
            accentR: acc.0, accentG: acc.1, accentB: acc.2
        )
    }

    private func cachedPalette(for key: String) -> AdaptiveAuraPalette? {
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    private func storePalette(_ palette: AdaptiveAuraPalette, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if cache.count >= maxCacheEntries {
            cache.removeAll()
        }
        cache[key] = palette
    }

    private static func rgbToHSV(r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        let h: Double
        if delta < 0.0001 {
            h = 0
        } else if maxC == r {
            h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0) / 6.0
        } else if maxC == g {
            h = (((b - r) / delta) + 2.0) / 6.0
        } else {
            h = (((r - g) / delta) + 4.0) / 6.0
        }
        let normH = h < 0 ? h + 1.0 : h
        let s = maxC < 0.0001 ? 0 : delta / maxC
        return (normH, s, maxC)
    }

    private static func hsvToRGB(h: Double, s: Double, v: Double) -> (Double, Double, Double) {
        let hh = (h < 0 ? h + 1.0 : h).truncatingRemainder(dividingBy: 1.0) * 6.0
        let i = Int(floor(hh))
        let f = hh - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - s * f)
        let t = v * (1.0 - s * (1.0 - f))
        switch i % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}
