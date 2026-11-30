import SwiftUI

// MARK: - Static 6-Layer Atmospheric Backdrop (wqfiles WQPrismBackgroundView parity, zero GPU loops)

/// Battery-friendly multi-stop atmospheric backdrop matching `wqfiles` material richness.
/// Completely static at rest so iPhone ProMotion drops cleanly to 1–10 Hz with zero continuous GPU wake-ups.
public struct PrismThemeBackdropView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine
    private let overrideTokens: PrismThemeTokens?

    public init(overrideTokens: PrismThemeTokens? = nil) {
        self.overrideTokens = overrideTokens
    }

    public var body: some View {
        let tokens = overrideTokens ?? themeEngine.tokens
        let glowScale: Double = tokens.isClassicStock ? 0.12 : (tokens.isLight ? 0.45 : 1.0)

        GeometryReader { geo in
            let w = max(geo.size.width, 320)
            let h = max(geo.size.height, 640)

            ZStack {
                // Layer 1: 4-stop diagonal base gradient
                LinearGradient(
                    stops: [
                        .init(color: tokens.canvasTop, location: 0.0),
                        .init(color: tokens.canvasMid, location: 0.32),
                        .init(color: tokens.canvasGlow, location: 0.64),
                        .init(color: tokens.canvasEdge, location: 1.0),
                    ],
                    startPoint: UnitPoint(x: 0.35, y: 0.0),
                    endPoint: UnitPoint(x: 0.65, y: 1.0)
                )

                // Layer 2: Subtle diagonal polar-glow ribbon
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: tokens.accent.opacity(0.10 * glowScale), location: 0.35),
                        .init(color: tokens.secondaryAccent.opacity(0.08 * glowScale), location: 0.65),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: UnitPoint(x: 0.0, y: 0.25),
                    endPoint: UnitPoint(x: 1.0, y: 0.75)
                )

                // Layers 3–6: 4 static radial ambient glow blooms
                RadialGradient(
                    colors: [tokens.accent.opacity(0.20 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.47
                )
                .frame(width: w * 0.94, height: w * 0.94)
                .position(x: w * 0.13, y: h * 0.18)

                RadialGradient(
                    colors: [tokens.secondaryAccent.opacity(0.12 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.43
                )
                .frame(width: w * 0.86, height: w * 0.86)
                .position(x: w * 0.83, y: h * 0.14)

                RadialGradient(
                    colors: [tokens.canvasGlow.opacity(0.46 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.48
                )
                .frame(width: w * 0.96, height: w * 0.96)
                .position(x: w * 0.72, y: h * 0.78)

                RadialGradient(
                    colors: [tokens.canvasEdge.opacity(tokens.isLight ? 0.22 : 0.60), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.39
                )
                .frame(width: w * 0.78, height: w * 0.78)
                .position(x: w * 0.09, y: h * 0.86)
            }
            .clipped()
            .drawingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Alpine Glacier Layered Mountain Wallpaper (Safari iOS 26 reference preset)

public struct PrismAlpineWallpaperView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine

    public init() {}

    public var body: some View {
        let isLightTheme = themeEngine.tokens.isLight

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                LinearGradient(
                    colors: [.prismHex(0xDCE5F2), .prismHex(0xB8CBE8), .prismHex(0x8BB2E3)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Distant sunlit ridge (smooth quadratic Bezier contours)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.46))
                    p.addQuadCurve(
                        to: CGPoint(x: w * 0.41, y: h * 0.41),
                        control: CGPoint(x: w * 0.24, y: h * 0.35)
                    )
                    p.addQuadCurve(
                        to: CGPoint(x: w * 0.72, y: h * 0.38),
                        control: CGPoint(x: w * 0.56, y: h * 0.46)
                    )
                    p.addQuadCurve(
                        to: CGPoint(x: w, y: h * 0.40),
                        control: CGPoint(x: w * 0.85, y: h * 0.31)
                    )
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(LinearGradient(
                    colors: [.prismHex(0x7DA7E0), .prismHex(0x4E80CE)],
                    startPoint: .top,
                    endPoint: .bottom
                ))

                // Mid alpine ridge (smooth quadratic Bezier contours)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.56))
                    p.addQuadCurve(
                        to: CGPoint(x: w * 0.36, y: h * 0.52),
                        control: CGPoint(x: w * 0.20, y: h * 0.46)
                    )
                    p.addQuadCurve(
                        to: CGPoint(x: w * 0.66, y: h * 0.50),
                        control: CGPoint(x: w * 0.50, y: h * 0.57)
                    )
                    p.addQuadCurve(
                        to: CGPoint(x: w, y: h * 0.54),
                        control: CGPoint(x: w * 0.80, y: h * 0.44)
                    )
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(LinearGradient(
                    colors: [.prismHex(0x3D78C4), .prismHex(0x286796)],
                    startPoint: .top,
                    endPoint: .bottom
                ))

                // Foreground glacier valley (smooth quadratic Bezier contours)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.72))
                    p.addQuadCurve(
                        to: CGPoint(x: w * 0.48, y: h * 0.70),
                        control: CGPoint(x: w * 0.28, y: h * 0.63)
                    )
                    p.addQuadCurve(
                        to: CGPoint(x: w, y: h * 0.69),
                        control: CGPoint(x: w * 0.72, y: h * 0.78)
                    )
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(LinearGradient(
                    colors: [.prismHex(0x1E6584), .prismHex(0x134B67)],
                    startPoint: .top,
                    endPoint: .bottom
                ))

                // Adaptive dark-theme contrast scrim so light foreground text remains legible
                if !isLightTheme {
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.46),
                            Color.black.opacity(0.32),
                            Color.black.opacity(0.54),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .clipped()
            .drawingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Liquid Glass Surface Modifiers

private struct PrismGlassCardModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(PrismThemeEngine.self) private var themeEngine

    let cornerRadius: CGFloat
    let prominent: Bool

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        let highContrast = colorSchemeContrast == .increased
        let useSolidFallback = reduceTransparency || highContrast || themeEngine.isLowPowerModeEnabled
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if useSolidFallback {
            content
                .background(tokens.elevatedSurface, in: shape)
                .overlay(
                    shape.strokeBorder(
                        prominent ? tokens.accent.opacity(highContrast ? 0.90 : 0.60) : tokens.glassStroke,
                        lineWidth: highContrast ? 1.5 : (prominent ? 1.15 : 0.85)
                    )
                )
        } else {
            let tintColor = tokens.glassTint.opacity(tokens.glassAlpha)
            content
                .glassEffect(.regular.tint(tintColor), in: shape)
                .overlay(
                    shape.strokeBorder(
                        prominent ? tokens.accent.opacity(0.65) : Color.clear,
                        lineWidth: prominent ? 1.15 : 0
                    )
                )
        }
    }
}

private struct PrismGlassPillModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(PrismThemeEngine.self) private var themeEngine

    let prominent: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        let highContrast = colorSchemeContrast == .increased
        let useSolidFallback = reduceTransparency || highContrast || themeEngine.isLowPowerModeEnabled
        let tintColor = prominent ? tokens.accent : tokens.glassTint.opacity(tokens.glassAlpha)

        if useSolidFallback {
            content
                .background(prominent ? tokens.accent : tokens.elevatedSurface, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        prominent ? tokens.secondaryAccent.opacity(highContrast ? 0.90 : 0.65) : tokens.glassStroke,
                        lineWidth: highContrast ? 1.4 : 0.9
                    )
                )
        } else {
            content
                .glassEffect(
                    interactive ? .regular.tint(tintColor).interactive() : .regular.tint(tintColor),
                    in: .capsule
                )
                .overlay(
                    Capsule().strokeBorder(
                        prominent ? tokens.secondaryAccent.opacity(0.65) : tokens.glassStroke,
                        lineWidth: 0.9
                    )
                )
        }
    }
}

private struct PrismGlassCircleButtonModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(PrismThemeEngine.self) private var themeEngine

    let size: CGFloat
    let prominent: Bool
    let active: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        let highContrast = colorSchemeContrast == .increased
        let useSolidFallback = reduceTransparency || highContrast || themeEngine.isLowPowerModeEnabled
        let tintColor = prominent
            ? tokens.accent
            : (active ? tokens.activePill.opacity(0.78) : tokens.glassTint.opacity(tokens.glassAlpha))

        if useSolidFallback {
            content
                .frame(width: size, height: size)
                .background(prominent ? tokens.accent : tokens.elevatedSurface, in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        (prominent || active) ? tokens.accent.opacity(highContrast ? 0.95 : 0.75) : tokens.glassStroke,
                        lineWidth: highContrast ? 1.5 : 0.95
                    )
                )
                .contentShape(Circle())
        } else {
            content
                .frame(width: size, height: size)
                .glassEffect(
                    interactive ? .regular.tint(tintColor).interactive() : .regular.tint(tintColor),
                    in: .circle
                )
                .overlay(
                    Circle().strokeBorder(
                        (prominent || active) ? tokens.accent.opacity(0.75) : tokens.glassStroke,
                        lineWidth: 0.95
                    )
                )
                .shadow(
                    color: (prominent || active) ? tokens.accent.opacity(0.30) : .clear,
                    radius: 8,
                    y: 2
                )
                .contentShape(Circle())
        }
    }
}

private struct PrismThemedScrollChromeModifier: ViewModifier {
    @Environment(PrismThemeEngine.self) private var themeEngine

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        content
            .scrollContentBackground(.hidden)
            .background(PrismThemeBackdropView())
            .toolbarBackground(.hidden, for: .navigationBar)
            .preferredColorScheme(tokens.preferredColorScheme)
            .tint(tokens.accent)
    }
}

private struct PrismGlassListRowModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(PrismThemeEngine.self) private var themeEngine

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        let useSolidFallback = reduceTransparency || colorSchemeContrast == .increased || themeEngine.isLowPowerModeEnabled
        content
            .listRowBackground(
                useSolidFallback ? tokens.elevatedSurface : tokens.cardSurface
            )
            .listRowSeparatorTint(tokens.hairline)
    }
}

private struct PrismThemedSheetChromeModifier: ViewModifier {
    @Environment(PrismThemeEngine.self) private var themeEngine

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        content
            .presentationBackground {
                PrismThemeBackdropView()
            }
            .preferredColorScheme(tokens.preferredColorScheme)
            .tint(tokens.accent)
    }
}

public extension View {
    func prismGlassCard(cornerRadius: CGFloat = 20, prominent: Bool = false) -> some View {
        modifier(PrismGlassCardModifier(cornerRadius: cornerRadius, prominent: prominent))
    }

    func prismGlassPill(prominent: Bool = false, interactive: Bool = false) -> some View {
        modifier(PrismGlassPillModifier(prominent: prominent, interactive: interactive))
    }

    func prismGlassCircleButton(
        size: CGFloat = 46,
        prominent: Bool = false,
        active: Bool = false,
        interactive: Bool = true
    ) -> some View {
        modifier(PrismGlassCircleButtonModifier(size: size, prominent: prominent, active: active, interactive: interactive))
    }

    func prismThemedScrollChrome() -> some View {
        modifier(PrismThemedScrollChromeModifier())
    }

    func prismGlassListRow() -> some View {
        modifier(PrismGlassListRowModifier())
    }

    func prismThemedSheetChrome() -> some View {
        modifier(PrismThemedSheetChromeModifier())
    }
}
