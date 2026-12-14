import SwiftUI

// MARK: - Theme

enum Theme {
    static let background = Color(red: 0.05, green: 0.06, blue: 0.09)
    static let card = Color(red: 0.10, green: 0.11, blue: 0.15)
    static let cardBorder = Color.white.opacity(0.08)
    static let accent = Color(red: 0.45, green: 0.35, blue: 1.0)
    static let accentSecondary = Color(red: 0.0, green: 0.85, blue: 0.75)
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
    case "running": return .green
    case "starting", "stopping": return .orange
    case "offline": return .gray
    case "suspended": return .red
    default: return .gray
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
        if fraction >= 0.9 { return .red }
        if fraction >= 0.75 { return .orange }
        return color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundColor(.secondary)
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
                .foregroundColor(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.4), lineWidth: 1)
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
                .foregroundColor(.secondary)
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
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text(title)
                .font(.headline)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
