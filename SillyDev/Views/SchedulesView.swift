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
    @State private var tasksBySchedule: [Int: [ScheduleTask]] = [:]
    @State private var sheet: ScheduleSheet?
    @State private var scheduleToDelete: Schedule?

    private enum ScheduleSheet: Identifiable {
        case create
        case addTask(Schedule)

        var id: String {
            switch self {
            case .create: return "create"
            case .addTask(let schedule): return "addTask:\(schedule.id)"
            }
        }
    }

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
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    sheet = .create
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .accessibilityLabel("Create schedule")
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .create:
                CreateScheduleView(server: server) { message in
                    infoMessage = message
                    Task { await load() }
                }
            case .addTask(let schedule):
                CreateScheduleTaskView(server: server, schedule: schedule) { message in
                    infoMessage = message
                    Task { await load() }
                }
            }
        }
        .confirmationDialog(
            "Delete \(scheduleToDelete?.name ?? "schedule")?",
            isPresented: deleteScheduleBinding,
            titleVisibility: .visible
        ) {
            Button("Delete Schedule", role: .destructive) {
                if let scheduleToDelete {
                    Task { await deleteSchedule(scheduleToDelete) }
                }
            }
            Button("Cancel", role: .cancel) { scheduleToDelete = nil }
        } message: {
            Text("The schedule and all of its tasks will be deleted.")
        }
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
                    message: "Schedules run commands, power actions and backups automatically. Tap + to create one for \(server.name)."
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

            tasksSection(schedule, isBusy: isBusy)

            HStack(spacing: 10) {
                Button {
                    sheet = .addTask(schedule)
                } label: {
                    Label("Add Task", systemImage: "plus")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .background(Color.white.opacity(0.08))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isBusy)

                Button(role: .destructive) {
                    scheduleToDelete = schedule
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline.bold())
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                }
                .background(Color.red.opacity(0.15))
                .foregroundColor(.red)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isBusy)
                .accessibilityLabel("Delete \(schedule.name)")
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

    @ViewBuilder
    private func tasksSection(_ schedule: Schedule, isBusy: Bool) -> some View {
        let tasks = tasksBySchedule[schedule.id] ?? []
        if tasks.isEmpty {
            Text("No tasks yet — add one below.")
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("TASKS")
                    .font(.caption2.bold())
                    .foregroundColor(.secondary)
                ForEach(tasks) { task in
                    HStack(spacing: 8) {
                        Image(systemName: taskIcon(task.action))
                            .font(.caption)
                            .foregroundColor(Theme.accentSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(task.summary)
                                .font(.caption)
                                .foregroundColor(.primary)
                                .lineLimit(2)
                            Text(taskDetail(task))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button(role: .destructive) {
                                Task { await deleteTask(task, from: schedule) }
                            } label: {
                                Label("Delete Task", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundColor(.secondary)
                        }
                        .disabled(isBusy)
                        .accessibilityLabel("Actions for task \(task.sequenceId)")
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func taskIcon(_ action: String) -> String {
        switch action {
        case "command": return "terminal.fill"
        case "power": return "power"
        case "backup": return "archivebox.fill"
        default: return "list.bullet"
        }
    }

    private func taskDetail(_ task: ScheduleTask) -> String {
        var parts = ["#\(task.sequenceId)"]
        if task.timeOffset > 0 {
            parts.append("waits \(task.timeOffset)s")
        }
        if task.continueOnFailure {
            parts.append("continues on failure")
        }
        if task.isQueued {
            parts.append("queued")
        }
        return parts.joined(separator: " · ")
    }

    private var deleteScheduleBinding: Binding<Bool> {
        Binding(
            get: { scheduleToDelete != nil },
            set: { if !$0 { scheduleToDelete = nil } }
        )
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
            await loadTasks(for: schedules)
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
    private func loadTasks(for schedules: [Schedule]) async {
        var loaded: [Int: [ScheduleTask]] = [:]
        for schedule in schedules {
            // Best-effort per schedule; a failure just shows no tasks.
            if let tasks = try? await APIClient.shared.scheduleTasks(
                serverId: server.id, scheduleId: schedule.id
            ) {
                loaded[schedule.id] = tasks
            }
        }
        tasksBySchedule = loaded
    }

    @MainActor
    private func deleteTask(_ task: ScheduleTask, from schedule: Schedule) async {
        guard !busyScheduleIds.contains(schedule.id) else { return }
        busyScheduleIds.insert(schedule.id)
        defer { busyScheduleIds.remove(schedule.id) }
        do {
            try await APIClient.shared.deleteScheduleTask(
                serverId: server.id, scheduleId: schedule.id, taskId: task.id
            )
            infoMessage = "Task deleted from \"\(schedule.name)\"."
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func deleteSchedule(_ schedule: Schedule) async {
        scheduleToDelete = nil
        guard !busyScheduleIds.contains(schedule.id) else { return }
        busyScheduleIds.insert(schedule.id)
        defer { busyScheduleIds.remove(schedule.id) }
        do {
            try await APIClient.shared.deleteSchedule(
                serverId: server.id, scheduleId: schedule.id
            )
            infoMessage = "\"\(schedule.name)\" deleted."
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

// MARK: - Create schedule

private struct CreateScheduleView: View {
    let server: Server
    var onCreated: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var minute = "0"
    @State private var hour = "0"
    @State private var dayOfMonth = "*"
    @State private var month = "*"
    @State private var dayOfWeek = "*"
    @State private var isActive = true
    @State private var onlyWhenOnline = false
    @State private var notifyOnFailure = false
    @State private var useLocalTimezone = true
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cronFields: [String] {
        [minute, hour, dayOfMonth, month, dayOfWeek]
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private var canCreate: Bool {
        !isWorking && !trimmedName.isEmpty
            && cronFields.allSatisfy { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let errorMessage {
                            ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        }

                        fieldLabel("Name")
                        TextField("e.g. Nightly restart", text: $name)
                            .padding(14)
                            .cardStyle()

                        fieldLabel("When (cron)")
                        VStack(spacing: 10) {
                            cronField("Minute", text: $minute, hint: "0–59, */5, 0,30")
                            cronField("Hour", text: $hour, hint: "0–23")
                            cronField("Day of month", text: $dayOfMonth, hint: "1–31 or *")
                            cronField("Month", text: $month, hint: "1–12 or *")
                            cronField("Day of week", text: $dayOfWeek, hint: "0–7 (0 = Sunday) or *")
                        }
                        .padding(14)
                        .cardStyle()

                        Text("Runs: \(cronFields.joined(separator: " "))\(useLocalTimezone ? " (\(TimeZone.current.identifier))" : " (UTC)")")
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)

                        VStack(spacing: 10) {
                            Toggle("Active", isOn: $isActive).tint(Theme.accent)
                            Toggle("Only when server is online", isOn: $onlyWhenOnline)
                                .tint(Theme.accent)
                            Toggle("Email me if a task fails", isOn: $notifyOnFailure)
                                .tint(Theme.accent)
                            Toggle("Use my timezone (\(TimeZone.current.identifier))",
                                   isOn: $useLocalTimezone)
                                .tint(Theme.accent)
                        }
                        .padding(14)
                        .cardStyle()

                        Text("The schedule is created with no tasks — add tasks to it afterwards from the schedules list.")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Button {
                            Task { await create() }
                        } label: {
                            HStack {
                                if isWorking { ProgressView().tint(.white) }
                                Text("Create Schedule").bold()
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .background(canCreate ? Theme.accent : Color.gray.opacity(0.4))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(!canCreate)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("New Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption.bold())
            .foregroundColor(.secondary)
    }

    private func cronField(_ label: String, text: Binding<String>, hint: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.subheadline)
                Text(hint)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            TextField("*", text: text)
                .font(.body.monospaced())
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .frame(width: 90)
                .padding(8)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    @MainActor
    private func create() async {
        guard canCreate else { return }
        isWorking = true
        defer { isWorking = false }
        let fields = cronFields
        do {
            let created = try await APIClient.shared.createSchedule(
                serverId: server.id, name: trimmedName,
                minute: fields[0], hour: fields[1], dayOfMonth: fields[2],
                month: fields[3], dayOfWeek: fields[4],
                isActive: isActive, onlyWhenOnline: onlyWhenOnline,
                timezone: useLocalTimezone ? TimeZone.current.identifier : nil,
                notifyOnFailure: notifyOnFailure
            )
            onCreated("\"\(created.name)\" created. Add tasks to it below.")
            dismiss()
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Add schedule task

private struct CreateScheduleTaskView: View {
    let server: Server
    let schedule: Schedule
    var onCreated: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var action = "command"
    @State private var command = ""
    @State private var powerSignal = "restart"
    @State private var backupIgnoredFiles = ""
    @State private var timeOffsetText = "0"
    @State private var continueOnFailure = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var payload: String? {
        switch action {
        case "command":
            let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case "power":
            return powerSignal
        default:
            let trimmed = backupIgnoredFiles
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private var canCreate: Bool {
        if isWorking { return false }
        if action == "command" { return payload != nil }
        return true
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let errorMessage {
                            ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        }

                        Text("Adding to \"\(schedule.name)\"")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Picker("Action", selection: $action) {
                            Text("Command").tag("command")
                            Text("Power").tag("power")
                            Text("Backup").tag("backup")
                        }
                        .pickerStyle(.segmented)

                        if action == "command" {
                            TextField("Console command, e.g. say Restarting soon",
                                      text: $command)
                                .font(.body.monospaced())
                                .autocorrectionDisabled(true)
                                .textInputAutocapitalization(.never)
                                .padding(14)
                                .cardStyle()
                        } else if action == "power" {
                            Picker("Power action", selection: $powerSignal) {
                                Text("Start").tag("start")
                                Text("Stop").tag("stop")
                                Text("Restart").tag("restart")
                                Text("Kill").tag("kill")
                            }
                            .pickerStyle(.segmented)
                        } else {
                            TextField("Files to leave out (optional)", text: $backupIgnoredFiles)
                                .font(.body.monospaced())
                                .autocorrectionDisabled(true)
                                .textInputAutocapitalization(.never)
                                .padding(14)
                                .cardStyle()
                            Text("One pattern per line, like a .gitignore. Leave empty to back up everything.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Wait before running")
                                    .font(.subheadline)
                                Text("Seconds after the previous task")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            TextField("0", text: $timeOffsetText)
                                .keyboardType(.numberPad)
                                .font(.body.monospaced())
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                                .padding(8)
                                .background(Color.white.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .padding(14)
                        .cardStyle()

                        Toggle("Continue if this task fails", isOn: $continueOnFailure)
                            .tint(Theme.accent)
                            .padding(14)
                            .cardStyle()

                        Button {
                            Task { await create() }
                        } label: {
                            HStack {
                                if isWorking { ProgressView().tint(.white) }
                                Text("Add Task").bold()
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .background(canCreate ? Theme.accent : Color.gray.opacity(0.4))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(!canCreate)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Add Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
        }
    }

    @MainActor
    private func create() async {
        guard canCreate else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await APIClient.shared.createScheduleTask(
                serverId: server.id, scheduleId: schedule.id,
                action: action, payload: payload,
                timeOffset: Int(timeOffsetText) ?? 0,
                continueOnFailure: continueOnFailure
            )
            onCreated("Task added to \"\(schedule.name)\".")
            dismiss()
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            errorMessage = error.localizedDescription
        }
    }
}
