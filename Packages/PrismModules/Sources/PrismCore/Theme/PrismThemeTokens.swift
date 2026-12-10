import SwiftUI
import UIKit

public enum PrismThemeID: String, CaseIterable, Codable, Sendable, Identifiable {
    case crimsonLiquidGlass
    case iPhoneDuo
    case glacierLiquidGlass
    case anodizedObsidian
    case saharaSand
    case classicStock
    case frostLight
    case obsidianProMax

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .crimsonLiquidGlass: return "Crimson Liquid Glass"
        case .iPhoneDuo: return "iPhone Duo"
        case .glacierLiquidGlass: return "Glacier Liquid Glass"
        case .anodizedObsidian: return "Anodized Obsidian"
        case .saharaSand: return "Sahara Sand"
        case .classicStock: return "Classic Stock"
        case .frostLight: return "Frost Light"
        case .obsidianProMax: return "Obsidian Pro Max"
        }
    }

    public var subtitle: String {
        switch self {
        case .crimsonLiquidGlass: return "Obsidian ruby silk-wave · Neon Crimson"
        case .iPhoneDuo: return "Space Black silk-wave · Electric Sapphire"
        case .glacierLiquidGlass: return "Arctic obsidian silk-wave · Electric Cyan"
        case .anodizedObsidian: return "Pitch-obsidian silk-wave · Luminous Emerald"
        case .saharaSand: return "Espresso obsidian silk-wave · Molten Gold"
        case .classicStock: return "Charcoal silk-wave · Crisp Cobalt Blue"
        case .frostLight: return "Light-frost silk-wave · High-contrast Crimson"
        case .obsidianProMax: return "OLED midnight silk-wave · Studio Violet & Emerald"
        }
    }

    /// Cached immutable token instances so reading `tokens` during 60/120fps scrolling
    /// or SwiftUI body evaluations performs zero Color allocations.
    public var tokens: PrismThemeTokens {
        switch self {
        case .crimsonLiquidGlass: return Self.crimsonLiquidGlassTokens
        case .iPhoneDuo: return Self.iPhoneDuoTokens
        case .glacierLiquidGlass: return Self.glacierLiquidGlassTokens
        case .anodizedObsidian: return Self.anodizedObsidianTokens
        case .saharaSand: return Self.saharaSandTokens
        case .classicStock: return Self.classicStockTokens
        case .frostLight: return Self.frostLightTokens
        case .obsidianProMax: return Self.obsidianProMaxTokens
        }
    }

    private static let crimsonLiquidGlassTokens = PrismThemeTokens(
        id: .crimsonLiquidGlass,
        canvasTop: .prismHex(0x110307),
        canvasMid: .prismHex(0x240710),
        canvasGlow: .prismHex(0x3D0B1B),
        canvasEdge: .prismHex(0x080103),
        elevatedSurface: .prismHex(0x1E070E),
        cardSurface: .prismHex(0x230811, alpha: 0.64),
        plainCellSurface: .prismHex(0x230811, alpha: 0.50),
        glassTint: .prismHex(0x230811),
        glassAlpha: 0.62,
        glassStroke: .prismHex(0xFFE0E8, alpha: 0.26),
        glassSecondaryStroke: .prismHex(0xFF2D55, alpha: 0.34),
        sheen: .prismHex(0xFFD6E0),
        sheenAlpha: 0.07,
        hairline: .prismHex(0xFFDCE4, alpha: 0.14),
        primaryText: .prismHex(0xFFFFFF),
        secondaryText: .prismHex(0xF0B6C3),
        tertiaryText: .prismHex(0xFFDCE4, alpha: 0.78),
        accent: .prismHex(0xFF2D55),
        secondaryAccent: .prismHex(0xFF6482),
        textAccent: .prismHex(0xFF4D6D),
        accentText: .prismHex(0xFFFFFF),
        activePill: .prismHex(0xA81838),
        destructive: .prismHex(0xFF453A),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC77DFF),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x1A050A),
        glowAccent: .prismHex(0xFF2D55),
        cardRimGlow: .prismHex(0xFF4D6D, alpha: 0.44),
        ribbonPrimary: .prismHex(0xFF2D55),
        ribbonSecondary: .prismHex(0x8C0E2E)
    )

    private static let iPhoneDuoTokens = PrismThemeTokens(
        id: .iPhoneDuo,
        canvasTop: .prismHex(0x05070B),
        canvasMid: .prismHex(0x0B101A),
        canvasGlow: .prismHex(0x111E33),
        canvasEdge: .prismHex(0x020305),
        elevatedSurface: .prismHex(0x111620),
        cardSurface: .prismHex(0x111621, alpha: 0.72),
        plainCellSurface: .prismHex(0x111621, alpha: 0.58),
        glassTint: .prismHex(0x111621),
        glassAlpha: 0.70,
        glassStroke: .prismHex(0xE6F2FF, alpha: 0.26),
        glassSecondaryStroke: .prismHex(0x2997FF, alpha: 0.34),
        sheen: .prismHex(0xFFFFFF),
        sheenAlpha: 0.07,
        hairline: .prismHex(0xFFFFFF, alpha: 0.10),
        primaryText: .prismHex(0xFFFFFF),
        secondaryText: .prismHex(0x9BA6B8),
        tertiaryText: .prismHex(0xC3CBD9, alpha: 0.80),
        accent: .prismHex(0x2997FF),
        secondaryAccent: .prismHex(0x5AC8FA),
        textAccent: .prismHex(0x40A6FF),
        accentText: .prismHex(0xFFFFFF),
        activePill: .prismHex(0x0071E3),
        destructive: .prismHex(0xFF453A),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC77DFF),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x0B101A),
        glowAccent: .prismHex(0x2997FF),
        cardRimGlow: .prismHex(0x5AC8FA, alpha: 0.42),
        ribbonPrimary: .prismHex(0x2997FF),
        ribbonSecondary: .prismHex(0x0F4D92)
    )

    private static let glacierLiquidGlassTokens = PrismThemeTokens(
        id: .glacierLiquidGlass,
        canvasTop: .prismHex(0x040D17),
        canvasMid: .prismHex(0x0A1F33),
        canvasGlow: .prismHex(0x10394E),
        canvasEdge: .prismHex(0x02060B),
        elevatedSurface: .prismHex(0x0C1E30),
        cardSurface: .prismHex(0x0B2136, alpha: 0.60),
        plainCellSurface: .prismHex(0x0B2136, alpha: 0.46),
        glassTint: .prismHex(0x0B2136),
        glassAlpha: 0.58,
        glassStroke: .prismHex(0xE0FFFF, alpha: 0.28),
        glassSecondaryStroke: .prismHex(0x00F5FF, alpha: 0.32),
        sheen: .prismHex(0xE0FFFF),
        sheenAlpha: 0.06,
        hairline: .prismHex(0xD1E8FA, alpha: 0.15),
        primaryText: .prismHex(0xFFFFFF),
        secondaryText: .prismHex(0xA8DCF8),
        tertiaryText: .prismHex(0xD1E8FA, alpha: 0.82),
        accent: .prismHex(0x00F5FF),
        secondaryAccent: .prismHex(0x4FFFB0),
        textAccent: .prismHex(0x00F5FF),
        accentText: .prismHex(0x041624),
        activePill: .prismHex(0x0E5A74),
        destructive: .prismHex(0xFF6961),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC77DFF),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x0A1F33),
        glowAccent: .prismHex(0x00F5FF),
        cardRimGlow: .prismHex(0x4FFFB0, alpha: 0.40),
        ribbonPrimary: .prismHex(0x00F5FF),
        ribbonSecondary: .prismHex(0x189E8E)
    )

    private static let anodizedObsidianTokens = PrismThemeTokens(
        id: .anodizedObsidian,
        canvasTop: .prismHex(0x040A06),
        canvasMid: .prismHex(0x07150C),
        canvasGlow: .prismHex(0x0B2615),
        canvasEdge: .prismHex(0x020503),
        elevatedSurface: .prismHex(0x0C1510),
        cardSurface: .prismHex(0x0B150F, alpha: 0.72),
        plainCellSurface: .prismHex(0x0B150F, alpha: 0.58),
        glassTint: .prismHex(0x0A140E),
        glassAlpha: 0.70,
        glassStroke: .prismHex(0xD8FFE5, alpha: 0.22),
        glassSecondaryStroke: .prismHex(0x22E568, alpha: 0.34),
        sheen: .prismHex(0xE0FFEC),
        sheenAlpha: 0.06,
        hairline: .prismHex(0xD8FFE5, alpha: 0.11),
        primaryText: .prismHex(0xFFFFFF),
        secondaryText: .prismHex(0x9FB3A7),
        tertiaryText: .prismHex(0xC2D6CA, alpha: 0.80),
        accent: .prismHex(0x22E568),
        secondaryAccent: .prismHex(0x63F59A),
        textAccent: .prismHex(0x22E568),
        accentText: .prismHex(0x041208),
        activePill: .prismHex(0x147A38),
        destructive: .prismHex(0xFF453A),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC77DFF),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x07150C),
        glowAccent: .prismHex(0x00FF66),
        cardRimGlow: .prismHex(0x22E568, alpha: 0.42),
        ribbonPrimary: .prismHex(0x00E65B),
        ribbonSecondary: .prismHex(0x0B6E32)
    )

    private static let saharaSandTokens = PrismThemeTokens(
        id: .saharaSand,
        canvasTop: .prismHex(0x120B05),
        canvasMid: .prismHex(0x20150B),
        canvasGlow: .prismHex(0x332110),
        canvasEdge: .prismHex(0x0A0603),
        elevatedSurface: .prismHex(0x1E140B),
        cardSurface: .prismHex(0x22170D, alpha: 0.70),
        plainCellSurface: .prismHex(0x22170D, alpha: 0.54),
        glassTint: .prismHex(0x22170D),
        glassAlpha: 0.68,
        glassStroke: .prismHex(0xF8DDA8, alpha: 0.30),
        glassSecondaryStroke: .prismHex(0xF5B841, alpha: 0.36),
        sheen: .prismHex(0xF5D6A7),
        sheenAlpha: 0.08,
        hairline: .prismHex(0xF5D6A7, alpha: 0.15),
        primaryText: .prismHex(0xFFF7EB),
        secondaryText: .prismHex(0xD6C0A6),
        tertiaryText: .prismHex(0xEAD7BF, alpha: 0.82),
        accent: .prismHex(0xF5B841),
        secondaryAccent: .prismHex(0xE5A952),
        textAccent: .prismHex(0xF5B841),
        accentText: .prismHex(0x170E05),
        activePill: .prismHex(0x945B18),
        destructive: .prismHex(0xFF453A),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC77DFF),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x20150B),
        glowAccent: .prismHex(0xF5B841),
        cardRimGlow: .prismHex(0xE5A952, alpha: 0.44),
        ribbonPrimary: .prismHex(0xF5B841),
        ribbonSecondary: .prismHex(0x9E5D1A)
    )

    private static let classicStockTokens = PrismThemeTokens(
        id: .classicStock,
        canvasTop: .prismHex(0x040507),
        canvasMid: .prismHex(0x0E1014),
        canvasGlow: .prismHex(0x181D26),
        canvasEdge: .prismHex(0x000000),
        elevatedSurface: .prismHex(0x1A1C20),
        cardSurface: .prismHex(0x1B1D22, alpha: 0.84),
        plainCellSurface: .prismHex(0x1B1D22, alpha: 0.76),
        glassTint: .prismHex(0x1B1D22),
        glassAlpha: 0.82,
        glassStroke: .prismHex(0xFFFFFF, alpha: 0.18),
        glassSecondaryStroke: .prismHex(0x0A84FF, alpha: 0.28),
        sheen: .prismHex(0xFFFFFF),
        sheenAlpha: 0.04,
        hairline: .prismHex(0x545458, alpha: 0.42),
        primaryText: .prismHex(0xFFFFFF),
        secondaryText: .prismHex(0xA4A8B2),
        tertiaryText: .prismHex(0xD1D4DC, alpha: 0.82),
        accent: .prismHex(0x0A84FF),
        secondaryAccent: .prismHex(0x64D2FF),
        textAccent: .prismHex(0x409CFF),
        accentText: .prismHex(0xFFFFFF),
        activePill: .prismHex(0x0071E3),
        destructive: .prismHex(0xFF453A),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC77DFF),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x0E1014),
        glowAccent: .prismHex(0x0A84FF),
        cardRimGlow: .prismHex(0x64D2FF, alpha: 0.34),
        ribbonPrimary: .prismHex(0x0A84FF),
        ribbonSecondary: .prismHex(0x16427A)
    )

    private static let frostLightTokens = PrismThemeTokens(
        id: .frostLight,
        canvasTop: .prismHex(0xF4F7FC),
        canvasMid: .prismHex(0xEBF0F9),
        canvasGlow: .prismHex(0xF8E7EC),
        canvasEdge: .prismHex(0xE6ECF7),
        elevatedSurface: .prismHex(0xFFFFFF),
        cardSurface: .prismHex(0xFFFFFF, alpha: 0.82),
        plainCellSurface: .prismHex(0xFFFFFF, alpha: 0.72),
        glassTint: .prismHex(0xFFFFFF),
        glassAlpha: 0.78,
        glassStroke: .prismHex(0x11131A, alpha: 0.14),
        glassSecondaryStroke: .prismHex(0xDC143C, alpha: 0.24),
        sheen: .prismHex(0xFFFFFF),
        sheenAlpha: 0.28,
        hairline: .prismHex(0x11131A, alpha: 0.12),
        primaryText: .prismHex(0x11131A),
        secondaryText: .prismHex(0x3F4659),
        tertiaryText: .prismHex(0x555E73),
        accent: .prismHex(0xDC143C),
        secondaryAccent: .prismHex(0xE8385C),
        textAccent: .prismHex(0xB80F32),
        accentText: .prismHex(0xFFFFFF),
        activePill: .prismHex(0xDC143C),
        destructive: .prismHex(0xD70015),
        success: .prismHex(0x1B7A34),
        warning: .prismHex(0x9A5500),
        incognitoAccent: .prismHex(0x7B2CBF),
        preferredColorScheme: .light,
        swatchBackground: .prismHex(0xF4F7FC),
        glowAccent: .prismHex(0xE01B46),
        cardRimGlow: .prismHex(0xDC143C, alpha: 0.28),
        ribbonPrimary: .prismHex(0xF25C7A),
        ribbonSecondary: .prismHex(0xF9A8BC)
    )

    private static let obsidianProMaxTokens = PrismThemeTokens(
        id: .obsidianProMax,
        canvasTop: .prismHex(0x090D16),
        canvasMid: .prismHex(0x0F172A),
        canvasGlow: .prismHex(0x1E1B4B),
        canvasEdge: .prismHex(0x04060B),
        elevatedSurface: .prismHex(0x141A29),
        cardSurface: .prismHex(0x192134, alpha: 0.78),
        plainCellSurface: .prismHex(0x192134, alpha: 0.62),
        glassTint: .prismHex(0x141A29),
        glassAlpha: 0.68,
        glassStroke: .prismHex(0xE2E8F0, alpha: 0.20),
        glassSecondaryStroke: .prismHex(0x7C3AED, alpha: 0.30),
        sheen: .prismHex(0xFFFFFF),
        sheenAlpha: 0.05,
        hairline: .prismHex(0xFFFFFF, alpha: 0.10),
        primaryText: .prismHex(0xFFFFFF),
        secondaryText: .prismHex(0x9BA8BE),
        tertiaryText: .prismHex(0x8E9CB3),
        accent: .prismHex(0x7C3AED),
        secondaryAccent: .prismHex(0x22C55E),
        textAccent: .prismHex(0xA78BFA),
        accentText: .prismHex(0xFFFFFF),
        activePill: .prismHex(0x6D28D9),
        destructive: .prismHex(0xFF5A52),
        success: .prismHex(0x30D158),
        warning: .prismHex(0xFFB340),
        incognitoAccent: .prismHex(0xC084FC),
        preferredColorScheme: .dark,
        swatchBackground: .prismHex(0x0F172A),
        glowAccent: .prismHex(0x7C3AED),
        cardRimGlow: .prismHex(0xA78BFA, alpha: 0.36),
        ribbonPrimary: .prismHex(0x7C3AED),
        ribbonSecondary: .prismHex(0x1D4ED8)
    )
}

public struct PrismThemeTokens: Sendable {
    public let id: PrismThemeID
    public let canvasTop: Color
    public let canvasMid: Color
    public let canvasGlow: Color
    public let canvasEdge: Color
    public let elevatedSurface: Color
    public let cardSurface: Color
    public let plainCellSurface: Color
    public let glassTint: Color
    public let glassAlpha: Double
    public let glassStroke: Color
    public let glassSecondaryStroke: Color
    public let sheen: Color
    public let sheenAlpha: Double
    public let hairline: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let tertiaryText: Color
    public let accent: Color
    public let secondaryAccent: Color
    public let textAccent: Color
    public let accentText: Color
    public let activePill: Color
    public let destructive: Color
    public let success: Color
    public let warning: Color
    public let incognitoAccent: Color
    public let preferredColorScheme: ColorScheme
    public let swatchBackground: Color
    public let glowAccent: Color
    public let cardRimGlow: Color
    public let ribbonPrimary: Color
    public let ribbonSecondary: Color

    public var canvasBackground: Color { canvasTop }
    public var isLight: Bool { preferredColorScheme == .light }
    public var isClassicStock: Bool { id == .classicStock }
}

public enum PrismWallpaperOption: String, CaseIterable, Codable, Sendable, Identifiable {
    case matchActiveTheme
    case alpineGlacier
    case crimsonRubyGlow
    case glacierAuroraIce
    case anodizedMintMesh
    case saharaDuskDunes
    case spaceBlackSapphire
    case pureObsidianMatte
    case customPhoto

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .matchActiveTheme: return "Match Active Theme"
        case .alpineGlacier: return "Alpine Glacier"
        case .crimsonRubyGlow: return "Crimson Ruby Glow"
        case .glacierAuroraIce: return "Glacier Aurora Ice"
        case .anodizedMintMesh: return "Anodized Mint Mesh"
        case .saharaDuskDunes: return "Sahara Dusk Dunes"
        case .spaceBlackSapphire: return "Space Black Sapphire"
        case .pureObsidianMatte: return "Pure Obsidian Matte"
        case .customPhoto: return "Custom Photo"
        }
    }

    public var previewColors: [Color] {
        switch self {
        case .matchActiveTheme:
            return [.prismHex(0x110307), .prismHex(0xFF2D55)]
        case .alpineGlacier:
            return [.prismHex(0xB8CBE8), .prismHex(0x4F83D1), .prismHex(0x1E6A8A)]
        case .crimsonRubyGlow:
            return [.prismHex(0x110307), .prismHex(0x3D0B1B), .prismHex(0xFF2D55)]
        case .glacierAuroraIce:
            return [.prismHex(0x040D17), .prismHex(0x10394E), .prismHex(0x00F5FF)]
        case .anodizedMintMesh:
            return [.prismHex(0x040A06), .prismHex(0x0B2615), .prismHex(0x22E568)]
        case .saharaDuskDunes:
            return [.prismHex(0x120B05), .prismHex(0x332110), .prismHex(0xF5B841)]
        case .spaceBlackSapphire:
            return [.prismHex(0x05070B), .prismHex(0x111E33), .prismHex(0x2997FF)]
        case .pureObsidianMatte:
            return [.prismHex(0x0A0A0F), .prismHex(0x161620), .prismHex(0x262634)]
        case .customPhoto:
            return [.prismHex(0x2A2D36), .prismHex(0x52586A)]
        }
    }
}

public enum PrismAlternateAppIcon: String, CaseIterable, Codable, Sendable, Identifiable {
    case crimsonDefault = "AppIcon"
    case iPhoneDuo = "AppIcon-Duo"
    case glacier = "AppIcon-Glacier"
    case obsidianMint = "AppIcon-ObsidianMint"
    case sahara = "AppIcon-Sahara"
    case classic = "AppIcon-Classic"
    case frost = "AppIcon-Frost"

    public var id: String { rawValue }

    /// Value passed to `UIApplication.shared.setAlternateIconName(_:)`. `nil` restores the primary icon.
    public var alternateIconName: String? {
        self == .crimsonDefault ? nil : rawValue
    }

    public var previewAssetName: String {
        "IconPreview-\(rawValue)"
    }

    public var displayName: String {
        switch self {
        case .crimsonDefault: return "Crimson"
        case .iPhoneDuo: return "Duo"
        case .glacier: return "Glacier"
        case .obsidianMint: return "Obsidian Mint"
        case .sahara: return "Sahara"
        case .classic: return "Classic"
        case .frost: return "Frost"
        }
    }

    public var previewAccent: Color {
        switch self {
        case .crimsonDefault: return .prismHex(0xFF2D55)
        case .iPhoneDuo: return .prismHex(0x2997FF)
        case .glacier: return .prismHex(0x00F5FF)
        case .obsidianMint: return .prismHex(0x22E568)
        case .sahara: return .prismHex(0xF5B841)
        case .classic: return .prismHex(0x0A84FF)
        case .frost: return .prismHex(0xDC143C)
        }
    }

    public var previewBackground: Color {
        switch self {
        case .crimsonDefault: return .prismHex(0x110307)
        case .iPhoneDuo: return .prismHex(0x05070B)
        case .glacier: return .prismHex(0x040D17)
        case .obsidianMint: return .prismHex(0x040A06)
        case .sahara: return .prismHex(0x120B05)
        case .classic: return .prismHex(0x040507)
        case .frost: return .prismHex(0xF4F7FC)
        }
    }
}

public extension Color {
    static func prismHex(_ rgb: UInt32, alpha: Double = 1.0) -> Color {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
