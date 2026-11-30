import SwiftUI

// MARK: - Static Luminous Silk-Wave Atmospheric Backdrop (zero continuous GPU loops)

/// Battery-friendly luminous silk-wave backdrop across all 7 PrismDM themes.
/// Completely static at rest so iPhone ProMotion drops cleanly to 1–10 Hz with zero continuous GPU wake-ups.
public struct PrismThemeBackdropView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    private let overrideTokens: PrismThemeTokens?

    public init(overrideTokens: PrismThemeTokens? = nil) {
        self.overrideTokens = overrideTokens
    }

    public var body: some View {
        let tokens = overrideTokens ?? themeEngine.tokens
        let highContrast = colorSchemeContrast == .increased
        let baseScale: Double = tokens.isClassicStock ? 0.50 : (tokens.isLight ? 0.42 : 1.0)
        let glowScale: Double = highContrast ? baseScale * 0.55 : baseScale

        GeometryReader { geo in
            let w = max(geo.size.width, 320)
            let h = max(geo.size.height, 640)

            ZStack {
                // Layer 1: Deep obsidian / light-frost diagonal base canvas
                LinearGradient(
                    stops: [
                        .init(color: tokens.canvasTop, location: 0.0),
                        .init(color: tokens.canvasMid, location: 0.34),
                        .init(color: tokens.canvasGlow, location: 0.68),
                        .init(color: tokens.canvasEdge, location: 1.0),
                    ],
                    startPoint: UnitPoint(x: 0.25, y: 0.0),
                    endPoint: UnitPoint(x: 0.78, y: 1.0)
                )

                // Layer 2: Ambient volumetric radial blooms behind silk ribbons
                RadialGradient(
                    colors: [tokens.ribbonSecondary.opacity(0.42 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.62
                )
                .frame(width: w * 1.24, height: w * 1.24)
                .position(x: w * 0.88, y: h * 0.12)

                RadialGradient(
                    colors: [tokens.ribbonPrimary.opacity(0.22 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.52
                )
                .frame(width: w * 1.04, height: w * 1.04)
                .position(x: w * 0.14, y: h * 0.11)

                RadialGradient(
                    colors: [tokens.ribbonSecondary.opacity(0.36 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.58
                )
                .frame(width: w * 1.16, height: w * 1.16)
                .position(x: w * 0.82, y: h * 0.86)

                RadialGradient(
                    colors: [tokens.ribbonPrimary.opacity(0.20 * glowScale), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: w * 0.48
                )
                .frame(width: w * 0.96, height: w * 0.96)
                .position(x: w * 0.12, y: h * 0.88)

                // Layer 3: Upper sweeping luminous silk-wave veil + neon filament
                upperSilkVeilPath(w: w, h: h)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: tokens.ribbonPrimary.opacity(0.28 * glowScale), location: 0.0),
                                .init(color: tokens.ribbonSecondary.opacity(0.24 * glowScale), location: 0.48),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: UnitPoint(x: 0.85, y: 0.0),
                            endPoint: UnitPoint(x: 0.15, y: 0.34)
                        )
                    )
                    .blur(radius: 24)

                upperSilkArcPath(w: w, h: h)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: tokens.ribbonPrimary.opacity(0.55 * glowScale), location: 0.30),
                                .init(color: tokens.glowAccent.opacity(0.70 * glowScale), location: 0.65),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 16, lineCap: .round)
                    )
                    .blur(radius: 12)

                upperSilkArcPath(w: w, h: h)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.04),
                                .init(color: tokens.glowAccent.opacity(0.75 * glowScale), location: 0.36),
                                .init(color: tokens.secondaryAccent.opacity(0.90 * glowScale), location: 0.68),
                                .init(color: .clear, location: 0.96),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                    .blur(radius: 1.8)

                // Layer 4: Mid-flank secondary silk fold for volumetric card depth
                midSilkArcPath(w: w, h: h)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: tokens.ribbonSecondary.opacity(0.48 * glowScale), location: 0.35),
                                .init(color: tokens.ribbonPrimary.opacity(0.32 * glowScale), location: 0.72),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        style: StrokeStyle(lineWidth: 28, lineCap: .round)
                    )
                    .blur(radius: 22)

                // Layer 5: Lower cradle silk-wave ribbon behind search bar & dock
                lowerSilkVeilPath(w: w, h: h)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: tokens.ribbonSecondary.opacity(0.30 * glowScale), location: 0.45),
                                .init(color: tokens.ribbonPrimary.opacity(0.26 * glowScale), location: 0.80),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: UnitPoint(x: 0.0, y: 0.78),
                            endPoint: UnitPoint(x: 1.0, y: 0.98)
                        )
                    )
                    .blur(radius: 22)

                lowerSilkArcPath(w: w, h: h)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: tokens.ribbonPrimary.opacity(0.52 * glowScale), location: 0.25),
                                .init(color: tokens.glowAccent.opacity(0.62 * glowScale), location: 0.68),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round)
                    )
                    .blur(radius: 12)

                lowerSilkArcPath(w: w, h: h)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.06),
                                .init(color: tokens.glowAccent.opacity(0.68 * glowScale), location: 0.32),
                                .init(color: tokens.secondaryAccent.opacity(0.82 * glowScale), location: 0.72),
                                .init(color: .clear, location: 0.95),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
                    )
                    .blur(radius: 1.6)
            }
            .clipped()
            .drawingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func upperSilkArcPath(w: CGFloat, h: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: -w * 0.08, y: h * 0.13))
            p.addCurve(
                to: CGPoint(x: w * 0.86, y: -h * 0.02),
                control1: CGPoint(x: w * 0.34, y: h * 0.14),
                control2: CGPoint(x: w * 0.58, y: h * 0.05)
            )
        }
    }

    private func upperSilkVeilPath(w: CGFloat, h: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: -w * 0.10, y: h * 0.16))
            p.addCurve(
                to: CGPoint(x: w * 0.96, y: -h * 0.02),
                control1: CGPoint(x: w * 0.34, y: h * 0.15),
                control2: CGPoint(x: w * 0.62, y: h * 0.04)
            )
            p.addLine(to: CGPoint(x: w * 1.12, y: h * 0.24))
            p.addCurve(
                to: CGPoint(x: -w * 0.10, y: h * 0.28),
                control1: CGPoint(x: w * 0.72, y: h * 0.22),
                control2: CGPoint(x: w * 0.32, y: h * 0.32)
            )
            p.closeSubpath()
        }
    }

    private func midSilkArcPath(w: CGFloat, h: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: -w * 0.10, y: h * 0.30))
            p.addCurve(
                to: CGPoint(x: w * 1.10, y: h * 0.16),
                control1: CGPoint(x: w * 0.32, y: h * 0.18),
                control2: CGPoint(x: w * 0.68, y: h * 0.32)
            )
        }
    }

    private func lowerSilkArcPath(w: CGFloat, h: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: -w * 0.08, y: h * 0.85))
            p.addCurve(
                to: CGPoint(x: w * 1.08, y: h * 0.83),
                control1: CGPoint(x: w * 0.28, y: h * 0.78),
                control2: CGPoint(x: w * 0.72, y: h * 0.96)
            )
        }
    }

    private func lowerSilkVeilPath(w: CGFloat, h: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: -w * 0.10, y: h * 0.82))
            p.addCurve(
                to: CGPoint(x: w * 1.10, y: h * 0.80),
                control1: CGPoint(x: w * 0.30, y: h * 0.75),
                control2: CGPoint(x: w * 0.70, y: h * 0.94)
            )
            p.addLine(to: CGPoint(x: w * 1.10, y: h * 1.05))
            p.addLine(to: CGPoint(x: -w * 0.10, y: h * 1.05))
            p.closeSubpath()
        }
    }
}

// MARK: - 3D-Faceted Geometric Prism Logo Emblem

/// Sleek glowing 3D-faceted geometric prism icon tinted with the active theme's accent palette.
public struct PrismLogoEmblemView: View {
    @Environment(PrismThemeEngine.self) private var themeEngine
    private let size: CGFloat

    public init(size: CGFloat = 44) {
        self.size = size
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        let isLight = tokens.isLight

        ZStack {
            // Soft ambient aura behind the prism crystal
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            tokens.glowAccent.opacity(isLight ? 0.24 : 0.42),
                            tokens.accent.opacity(isLight ? 0.08 : 0.16),
                            .clear,
                        ],
                        center: .center,
                        startRadius: size * 0.05,
                        endRadius: size * 0.62
                    )
                )
                .frame(width: size * 1.24, height: size * 1.24)

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                let topApex = CGPoint(x: w * 0.50, y: h * 0.05)
                let leftWing = CGPoint(x: w * 0.08, y: h * 0.70)
                let rightWing = CGPoint(x: w * 0.92, y: h * 0.70)
                let bottomApex = CGPoint(x: w * 0.50, y: h * 0.95)
                let innerCore = CGPoint(x: w * 0.50, y: h * 0.62)
                let leftBevel = CGPoint(x: w * 0.31, y: h * 0.67)
                let rightBevel = CGPoint(x: w * 0.69, y: h * 0.67)

                ZStack {
                    // Left outer wing facet (bright luminous accent)
                    Path { p in
                        p.move(to: topApex)
                        p.addLine(to: leftWing)
                        p.addLine(to: leftBevel)
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tokens.secondaryAccent, tokens.accent],
                            startPoint: .top,
                            endPoint: .bottomLeading
                        )
                    )

                    // Left inner core facet (deep shaded facet for 3D depth)
                    Path { p in
                        p.move(to: topApex)
                        p.addLine(to: leftBevel)
                        p.addLine(to: innerCore)
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                tokens.accent.opacity(isLight ? 0.78 : 0.55),
                                tokens.canvasTop.opacity(isLight ? 0.22 : 0.82),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    // Right inner specular facet (brightest crystal catch-light)
                    Path { p in
                        p.move(to: topApex)
                        p.addLine(to: innerCore)
                        p.addLine(to: rightBevel)
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isLight ? 0.75 : 0.92),
                                tokens.secondaryAccent,
                                tokens.glowAccent,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                    // Right outer wing facet (vivid luminous accent)
                    Path { p in
                        p.move(to: topApex)
                        p.addLine(to: rightBevel)
                        p.addLine(to: rightWing)
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tokens.glowAccent, tokens.accent],
                            startPoint: .top,
                            endPoint: .bottomTrailing
                        )
                    )

                    // Lower left beveled base facet
                    Path { p in
                        p.move(to: leftWing)
                        p.addLine(to: bottomApex)
                        p.addLine(to: innerCore)
                        p.addLine(to: leftBevel)
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                tokens.accent.opacity(0.85),
                                tokens.ribbonSecondary.opacity(isLight ? 0.65 : 0.90),
                            ],
                            startPoint: .leading,
                            endPoint: .bottomTrailing
                        )
                    )

                    // Lower right beveled base facet
                    Path { p in
                        p.move(to: rightWing)
                        p.addLine(to: rightBevel)
                        p.addLine(to: innerCore)
                        p.addLine(to: bottomApex)
                        p.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tokens.secondaryAccent.opacity(0.90), tokens.accent],
                            startPoint: .topTrailing,
                            endPoint: .bottom
                        )
                    )

                    // Specular central ridge highlight
                    Path { p in
                        p.move(to: topApex)
                        p.addLine(to: innerCore)
                        p.addLine(to: bottomApex)
                    }
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                tokens.secondaryAccent.opacity(0.75),
                                tokens.glowAccent.opacity(0.30),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        style: StrokeStyle(lineWidth: max(1.0, size * 0.028), lineCap: .round, lineJoin: .round)
                    )

                    // Crisp outer diamond edge rim
                    Path { p in
                        p.move(to: topApex)
                        p.addLine(to: leftWing)
                        p.addLine(to: bottomApex)
                        p.addLine(to: rightWing)
                        p.closeSubpath()
                    }
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isLight ? 0.55 : 0.72),
                                tokens.glowAccent.opacity(0.85),
                                tokens.accent.opacity(0.55),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        style: StrokeStyle(lineWidth: max(0.8, size * 0.02), lineJoin: .round)
                    )
                }
            }
            .frame(width: size, height: size)
            .shadow(
                color: tokens.glowAccent.opacity(isLight ? 0.25 : 0.55),
                radius: size * 0.18,
                y: 0
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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

// MARK: - Card Bottom-Edge Luminous Light-Leak Overlay

private struct PrismCardBottomGlowOverlay: View {
    let tokens: PrismThemeTokens
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let intensity: Double = tokens.isLight ? 0.36 : 1.0

        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)

            ZStack {
                // Soft elliptical luminous light pool rising from the bottom rim
                RadialGradient(
                    colors: [
                        tokens.glowAccent.opacity(0.38 * intensity),
                        tokens.ribbonPrimary.opacity(0.20 * intensity),
                        .clear,
                    ],
                    center: UnitPoint(x: 0.5, y: 1.06),
                    startRadius: 2,
                    endRadius: max(w * 0.58, 90)
                )

                // Sweeping curved silk highlight arc along the bottom edge
                Path { p in
                    p.move(to: CGPoint(x: -w * 0.04, y: h * 0.94))
                    p.addCurve(
                        to: CGPoint(x: w * 1.04, y: h * 0.88),
                        control1: CGPoint(x: w * 0.28, y: h * 0.80),
                        control2: CGPoint(x: w * 0.68, y: h * 1.03)
                    )
                }
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: tokens.glowAccent.opacity(0.65 * intensity), location: 0.25),
                            .init(color: tokens.secondaryAccent.opacity(0.85 * intensity), location: 0.72),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .blur(radius: 8)

                // Crisp luminous hairline core along the curved bottom wave
                Path { p in
                    p.move(to: CGPoint(x: -w * 0.02, y: h * 0.95))
                    p.addCurve(
                        to: CGPoint(x: w * 1.02, y: h * 0.89),
                        control1: CGPoint(x: w * 0.28, y: h * 0.82),
                        control2: CGPoint(x: w * 0.68, y: h * 1.02)
                    )
                }
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.04),
                            .init(color: tokens.secondaryAccent.opacity(0.75 * intensity), location: 0.30),
                            .init(color: Color.white.opacity(0.65 * intensity), location: 0.74),
                            .init(color: .clear, location: 0.98),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                )
                .blur(radius: 1.0)
            }
            .clipShape(shape)
        }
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
    let bottomGlow: Bool

    func body(content: Content) -> some View {
        let tokens = themeEngine.tokens
        let highContrast = colorSchemeContrast == .increased
        let useSolidFallback = reduceTransparency || highContrast || themeEngine.isLowPowerModeEnabled
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if useSolidFallback {
            content
                .background {
                    ZStack {
                        shape.fill(tokens.elevatedSurface)
                        if bottomGlow {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.68),
                                    .init(color: tokens.glowAccent.opacity(tokens.isLight ? 0.14 : 0.22), location: 1.0),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .clipShape(shape)
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        (prominent || bottomGlow)
                            ? tokens.accent.opacity(highContrast ? 0.92 : 0.68)
                            : tokens.glassStroke,
                        lineWidth: highContrast ? 1.5 : ((prominent || bottomGlow) ? 1.15 : 0.9)
                    )
                )
        } else {
            let tintColor = tokens.glassTint.opacity(tokens.glassAlpha)
            let rimGradient = LinearGradient(
                stops: [
                    .init(
                        color: prominent
                            ? tokens.glowAccent.opacity(tokens.isLight ? 0.60 : 0.80)
                            : tokens.glassStroke,
                        location: 0.0
                    ),
                    .init(
                        color: tokens.cardRimGlow.opacity(prominent ? 0.90 : 0.68),
                        location: 0.52
                    ),
                    .init(
                        color: (bottomGlow || prominent)
                            ? tokens.glowAccent.opacity(tokens.isLight ? 0.55 : 0.85)
                            : tokens.cardRimGlow.opacity(0.85),
                        location: 1.0
                    ),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            content
                .glassEffect(.regular.tint(tintColor), in: shape)
                .overlay {
                    ZStack {
                        // Subtle upper-edge glass sheen
                        LinearGradient(
                            stops: [
                                .init(color: tokens.sheen.opacity(tokens.sheenAlpha), location: 0.0),
                                .init(color: .clear, location: 0.36),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .clipShape(shape)
                        .allowsHitTesting(false)

                        if bottomGlow {
                            PrismCardBottomGlowOverlay(tokens: tokens, cornerRadius: cornerRadius)
                        }

                        shape.strokeBorder(
                            rimGradient,
                            lineWidth: (prominent || bottomGlow) ? 1.25 : 0.95
                        )
                    }
                }
                .shadow(
                    color: (prominent || bottomGlow)
                        ? tokens.glowAccent.opacity(tokens.isLight ? 0.14 : 0.24)
                        : tokens.canvasEdge.opacity(tokens.isLight ? 0.10 : 0.30),
                    radius: bottomGlow ? 14 : (prominent ? 10 : 8),
                    y: bottomGlow ? 5 : 2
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
                        prominent
                            ? tokens.glowAccent.opacity(highContrast ? 0.95 : 0.80)
                            : tokens.cardRimGlow.opacity(highContrast ? 0.85 : 0.65),
                        lineWidth: highContrast ? 1.5 : (prominent ? 1.25 : 0.95)
                    )
                )
        } else {
            let borderGradient = LinearGradient(
                colors: prominent
                    ? [
                        tokens.secondaryAccent.opacity(0.95),
                        tokens.glowAccent.opacity(0.95),
                    ]
                    : [
                        tokens.glassStroke,
                        tokens.cardRimGlow.opacity(0.85),
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            content
                .glassEffect(
                    interactive ? .regular.tint(tintColor).interactive() : .regular.tint(tintColor),
                    in: .capsule
                )
                .overlay(
                    Capsule().strokeBorder(
                        borderGradient,
                        lineWidth: prominent ? 1.35 : 1.0
                    )
                )
                .shadow(
                    color: prominent
                        ? tokens.glowAccent.opacity(tokens.isLight ? 0.24 : 0.45)
                        : tokens.glowAccent.opacity(tokens.isLight ? 0.06 : 0.16),
                    radius: prominent ? 11 : 6,
                    y: prominent ? 2 : 1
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
        let isAccented = prominent || active
        let tintColor = prominent
            ? tokens.accent
            : (active ? tokens.activePill.opacity(0.78) : tokens.glassTint.opacity(tokens.glassAlpha))

        if useSolidFallback {
            content
                .frame(width: size, height: size)
                .background(prominent ? tokens.accent : tokens.elevatedSurface, in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        isAccented
                            ? tokens.glowAccent.opacity(highContrast ? 0.95 : 0.85)
                            : tokens.glassStroke,
                        lineWidth: highContrast ? 1.5 : (isAccented ? 1.35 : 0.95)
                    )
                )
                .contentShape(Circle())
        } else {
            let rimGradient = LinearGradient(
                colors: isAccented
                    ? [tokens.secondaryAccent.opacity(0.95), tokens.glowAccent]
                    : [tokens.glassStroke, tokens.cardRimGlow.opacity(0.65)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            content
                .frame(width: size, height: size)
                .glassEffect(
                    interactive ? .regular.tint(tintColor).interactive() : .regular.tint(tintColor),
                    in: .circle
                )
                .overlay(
                    Circle().strokeBorder(
                        rimGradient,
                        lineWidth: isAccented ? 1.45 : 0.95
                    )
                )
                .shadow(
                    color: isAccented
                        ? tokens.glowAccent.opacity(tokens.isLight ? 0.24 : 0.48)
                        : .clear,
                    radius: isAccented ? 12 : 0,
                    y: isAccented ? 2 : 0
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
    func prismGlassCard(
        cornerRadius: CGFloat = 20,
        prominent: Bool = false,
        bottomGlow: Bool = false
    ) -> some View {
        modifier(
            PrismGlassCardModifier(
                cornerRadius: cornerRadius,
                prominent: prominent,
                bottomGlow: bottomGlow
            )
        )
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
        modifier(
            PrismGlassCircleButtonModifier(
                size: size,
                prominent: prominent,
                active: active,
                interactive: interactive
            )
        )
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
