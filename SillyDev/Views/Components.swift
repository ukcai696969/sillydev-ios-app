import SwiftUI

// MARK: - Theme
//
// Matches the SillyDev mobile web UI: deep navy/purple background,
// slightly lighter purple-tinted cards, subtle white borders and a
// vivid purple accent.

enum Theme {
    /// Deep navy/purple page background (~#14101F).
    static let background = Color(red: 0.08, green: 0.06, blue: 0.12)
    /// Purple-tinted card surface, a step lighter than `background`.
    static let card = Color(red: 0.12, green: 0.09, blue: 0.20)
    /// Lighter card surface for nested / highlighted elements.
    static let cardElevated = Color(red: 0.17, green: 0.13, blue: 0.27)
    static let cardBorder = Color.white.opacity(0.09)
    /// Primary purple accent (~#7C5CFF).
    static let accent = Color(red: 0.49, green: 0.36, blue: 1.0)
    /// Teal secondary accent (usage bars, links); kept bright enough to
    /// stay readable on the dark purple surfaces.
    static let accentSecondary = Color(red: 0.30, green: 0.90, blue: 0.82)
    /// Secondary / muted text on dark surfaces.
    static let mutedText = Color.white.opacity(0.60)
    /// Running / healthy / positive amounts.
    static let positive = Color(red: 0.30, green: 0.85, blue: 0.45)
    /// Transitional states (starting, stopping) and warnings.
    static let warning = Color(red: 1.0, green: 0.65, blue: 0.25)
    /// Suspended / failed / destructive.
    static let negative = Color(red: 1.0, green: 0.38, blue: 0.42)

    /// Purple gradient for hero cards (balance, avatar).
    static let accentGradient = LinearGradient(
        colors: [accent, Color(red: 0.35, green: 0.20, blue: 0.85)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

extension View {
    func cardStyle() -> some View {
        self
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.cardBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.25), radius: 8, x: 0, y: 4)
    }
}

// MARK: - Formatting helpers

func formatBytes(_ bytes: Int64) -> String {
    if bytes < 0 { return "0 B" }
    let units = ["B", "KiB", "MiB", "GiB", "TiB"]
    var value = Double(bytes)
    var unitIndex = 0
    while value >= 1024 && unitIndex < units.count - 1 {
        value /= 1024
        unitIndex += 1
    }
    if unitIndex == 0 {
        return "\(bytes) B"
    }
    return String(format: "%.1f %@", value, units[unitIndex])
}

func formatPercent(_ percent: Double) -> String {
    if percent >= 100 {
        return String(format: "%.0f%%", percent)
    }
    return String(format: "%.1f%%", percent)
}

func formatUptime(ms: Int64) -> String {
    guard ms > 0 else { return "—" }
    let totalSeconds = ms / 1000
    let days = totalSeconds / 86400
    let hours = (totalSeconds % 86400) / 3600
    let minutes = (totalSeconds % 3600) / 60
    let seconds = totalSeconds % 60
    if days > 0 { return "\(days)d \(hours)h" }
    if hours > 0 { return "\(hours)h \(minutes)m" }
    if minutes > 0 { return "\(minutes)m \(seconds)s" }
    return "\(seconds)s"
}

/// Colour for a power state string ("running", "offline", ...).
func stateColor(_ state: String) -> Color {
    switch state.lowercased() {
    case "running": return Theme.positive
    case "starting", "stopping": return Theme.warning
    case "offline": return Color.white.opacity(0.40)
    case "suspended": return Theme.negative
    default: return Theme.mutedText
    }
}

// MARK: - StatusDot

struct StatusDot: View {
    let state: String
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(stateColor(state))
            .frame(width: size, height: size)
            .shadow(color: stateColor(state).opacity(0.7), radius: 4)
            .accessibilityLabel(state)
    }
}

// MARK: - UsageBar

struct UsageBar: View {
    let label: String
    let valueText: String
    /// 0...1 (values above 1 are clamped for display).
    let fraction: Double
    var color: Color = Theme.accent

    private var clamped: Double { min(max(fraction, 0), 1) }
    private var barColor: Color {
        if fraction >= 0.9 { return Theme.negative }
        if fraction >= 0.75 { return Theme.warning }
        return color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundColor(Theme.mutedText)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.primary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(geo.size.width * clamped, clamped > 0 ? 4 : 0))
                }
            }
            .frame(height: 6)
            .animation(.easeInOut(duration: 0.4), value: clamped)
        }
    }
}

// MARK: - ErrorBanner

struct ErrorBanner: View {
    let message: String
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Theme.warning)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundColor(Theme.mutedText)
                }
            }
        }
        .padding(12)
        .background(Theme.warning.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.warning.opacity(0.40), lineWidth: 1)
        )
    }
}

// MARK: - LoadingView

struct LoadingView: View {
    var message: String = "Loading…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(Theme.accent)
            Text(message)
                .font(.subheadline)
                .foregroundColor(Theme.mutedText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.15))
                    .frame(width: 72, height: 72)
                Image(systemName: systemImage)
                    .font(.system(size: 30))
                    .foregroundColor(Theme.accent)
            }
            Text(title)
                .font(.headline)
                .foregroundColor(.primary)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(Theme.mutedText)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
