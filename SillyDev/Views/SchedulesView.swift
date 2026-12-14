import SwiftUI

struct SchedulesView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var schedules: [Schedule] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    /// Optimistic on/off state while a toggle request is in flight,
    /// keyed by schedule id.
    @State private var activeOverrides: [Int: Bool] = [:]
    @State private var busyScheduleIds: Set<Int> = []

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                if let infoMessage {
                    SuccessBanner(message: infoMessage) { self.infoMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Schedules")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var content: some View {
        if isLoading && schedules.isEmpty {
            LoadingView(message: "Loading schedules…")
        } else if schedules.isEmpty {
            ScrollView {
                EmptyStateView(
                    systemImage: "calendar.badge.clock",
                    title: "No schedules",
                    message: "Schedules run commands, power actions and backups automatically. Create one for \(server.name) in the panel, then pull to refresh."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(schedules) { schedule in
                        scheduleRow(schedule)
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func scheduleRow(_ schedule: Schedule) -> some View {
        let isBusy = busyScheduleIds.contains(schedule.id)
        let isActive = activeOverrides[schedule.id] ?? schedule.isActive

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar.badge.clock")
                    .font(.title3)
                    .foregroundColor(isActive ? Theme.accentSecondary : .secondary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(schedule.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                        .lineLimit(2)

                    Text(cronSummary(for: schedule))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text(cronDetail(for: schedule))
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }

                Spacer()

                Toggle("", isOn: activeBinding(for: schedule))
                    .labelsHidden()
                    .tint(Theme.accent)
                    .disabled(isBusy)
                    .accessibilityLabel("\(schedule.name) active")
            }

            HStack(spacing: 16) {
                runTime(label: "Last run", date: schedule.lastRunAt, fallback: "Never")
                runTime(label: "Next run", date: schedule.nextRunAt,
                        fallback: isActive ? "—" : "Paused")
                Spacer()
                if schedule.isProcessing {
                    Label("Running", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.bold())
                        .foregroundColor(.orange)
                }
            }

            if schedule.onlyWhenOnline {
                Label("Only runs while the server is online", systemImage: "bolt.fill")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if schedule.lastRunFailed {
                Label(
                    schedule.lastFailure.map { "Last run failed: \($0)" } ?? "Last run failed",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundColor(.red)
            }

            Button {
                Task { await runNow(schedule) }
            } label: {
                HStack(spacing: 6) {
                    if isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "play.fill")
                    }
                    Text("Run Now").bold()
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .background(Color.white.opacity(0.08))
            .foregroundColor(.primary)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .disabled(isBusy || schedule.isProcessing)
        }
        .padding(14)
        .cardStyle()
        .opacity(isActive ? 1 : 0.75)
    }

    private func runTime(label: String, date: Date?, fallback: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            Text(date.map(formatDate) ?? fallback)
                .font(.caption)
                .foregroundColor(.primary)
        }
    }

    // MARK: - Cron summary

    private func cronDetail(for schedule: Schedule) -> String {
        if let timezone = schedule.timezone, !timezone.isEmpty {
            return "\(schedule.cronExpression) · \(timezone)"
        }
        return schedule.cronExpression
    }

    /// Human-readable summary for the common cron shapes; anything more
    /// exotic falls back to the raw expression (also shown underneath).
    private func cronSummary(for schedule: Schedule) -> String {
        let minute = schedule.cronMinute
        let hour = schedule.cronHour
        let dayOfMonth = schedule.cronDayOfMonth
        let month = schedule.cronMonth
        let dayOfWeek = schedule.cronDayOfWeek

        let everyDay = dayOfMonth == "*" && month == "*" && dayOfWeek == "*"

        if minute == "*" && hour == "*" && everyDay {
            return "Every minute"
        }
        if minute.hasPrefix("*/"), hour == "*", everyDay,
           let interval = Int(minute.dropFirst(2)), interval > 0 {
            return interval == 1 ? "Every minute" : "Every \(interval) minutes"
        }
        if let minuteValue = Int(minute), hour == "*", everyDay {
            return "Hourly at :\(padded(minuteValue))"
        }
        if let time = timeText(hour: hour, minute: minute) {
            if everyDay {
                return "Daily at \(time)"
            }
            if dayOfMonth == "*", month == "*", let weekday = weekdayName(dayOfWeek) {
                return "Weekly on \(weekday) at \(time)"
            }
            if month == "*", dayOfWeek == "*", let day = Int(dayOfMonth) {
                return "Monthly on day \(day) at \(time)"
            }
            if dayOfWeek == "*", let day = Int(dayOfMonth), let monthName = monthName(month) {
                return "Yearly on \(day) \(monthName) at \(time)"
            }
        }
        if hour.hasPrefix("*/"), let interval = Int(hour.dropFirst(2)), interval > 0,
           let minuteValue = Int(minute), everyDay {
            return "Every \(interval) hours at :\(padded(minuteValue))"
        }
        return "Custom schedule"
    }

    private func timeText(hour: String, minute: String) -> String? {
        guard let hourValue = Int(hour), let minuteValue = Int(minute),
              (0...23).contains(hourValue), (0...59).contains(minuteValue) else {
            return nil
        }
        return "\(padded(hourValue)):\(padded(minuteValue))"
    }

    private func padded(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    private func weekdayName(_ value: String) -> String? {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday",
                     "Thursday", "Friday", "Saturday"]
        if let number = Int(value) {
            if number == 7 { return "Sunday" }
            guard names.indices.contains(number) else { return nil }
            return names[number]
        }
        let abbreviations = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        guard let index = abbreviations.firstIndex(of: value.lowercased()) else {
            return nil
        }
        return names[index]
    }

    private func monthName(_ value: String) -> String? {
        let names = ["January", "February", "March", "April", "May", "June",
                     "July", "August", "September", "October", "November", "December"]
        if let number = Int(value), (1...12).contains(number) {
            return names[number - 1]
        }
        let abbreviations = ["jan", "feb", "mar", "apr", "may", "jun",
                             "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let index = abbreviations.firstIndex(of: value.lowercased()) else {
            return nil
        }
        return names[index]
    }

    // MARK: - Actions

    private func activeBinding(for schedule: Schedule) -> Binding<Bool> {
        Binding(
            get: { activeOverrides[schedule.id] ?? schedule.isActive },
            set: { newValue in
                Task { await setActive(schedule, to: newValue) }
            }
        )
    }

    @MainActor
    private func load() async {
        if schedules.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            let fetched = try await APIClient.shared.schedules(serverId: server.id)
            schedules = fetched.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            activeOverrides = [:]
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func setActive(_ schedule: Schedule, to newValue: Bool) async {
        guard !busyScheduleIds.contains(schedule.id) else { return }
        activeOverrides[schedule.id] = newValue
        busyScheduleIds.insert(schedule.id)
        defer { busyScheduleIds.remove(schedule.id) }
        do {
            try await APIClient.shared.setScheduleActive(
                serverId: server.id,
                scheduleId: schedule.id,
                active: newValue
            )
            infoMessage = "\"\(schedule.name)\" is now \(newValue ? "active" : "paused")."
            errorMessage = nil
            await load()
        } catch {
            activeOverrides[schedule.id] = nil
            handle(error)
        }
    }

    @MainActor
    private func runNow(_ schedule: Schedule) async {
        guard !busyScheduleIds.contains(schedule.id) else { return }
        busyScheduleIds.insert(schedule.id)
        defer { busyScheduleIds.remove(schedule.id) }
        do {
            try await APIClient.shared.executeSchedule(
                serverId: server.id,
                scheduleId: schedule.id
            )
            infoMessage = "\"\(schedule.name)\" has been queued to run now."
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func handle(_ error: Error) {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            appState.signOut()
            return
        }
        errorMessage = error.localizedDescription
    }
}

// MARK: - Success banner

private struct SuccessBanner: View {
    let message: String
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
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
        .background(Color.green.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.4), lineWidth: 1)
        )
    }
}

private func formatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
}
