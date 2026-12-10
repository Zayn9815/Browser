import SwiftUI

/// Centralized 3-level Dynamic Type hierarchy for PrismDM.
/// Uses semantic SwiftUI font styles so all text scales cleanly with Accessibility sizes
/// without clipping or introducing competing ad-hoc point sizes.
public enum PrismTypography {
    /// Level 1: Screen and sheet headers
    public static var heroTitle: Font { .title3.weight(.semibold) }
    /// Level 2: Primary row titles, omnibox host, and key metric values
    public static var primaryBody: Font { .body.weight(.medium) }
    /// Level 3: Secondary metadata, captions, and status labels
    public static var secondaryCaption: Font { .footnote }
}

public extension View {
    /// Applies tabular numerals to prevent horizontal layout jitter on live
    /// download speeds, percentages, ETAs, and badge counters.
    func prismTabularMetric() -> some View {
        self.monospacedDigit()
    }
}
