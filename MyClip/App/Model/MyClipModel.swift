import AppKit
import Combine
import MyClipCore

@MainActor
final class ClipPreferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var enabledAgent: ClipAgent? { didSet { defaults.set(enabledAgent?.rawValue, forKey: "myclip.enabledAgent") } }
    @Published var autoOrganize: Bool { didSet { defaults.set(autoOrganize, forKey: "myclip.autoOrganize") } }
    @Published var captureEnabled: Bool { didSet { defaults.set(captureEnabled, forKey: "myclip.captureEnabled") } }
    @Published var captureSettings: CaptureSettings { didSet { captureSettings.save(to: defaults) } }
    @Published var retentionDays: Int { didSet { defaults.set(retentionDays, forKey: "myclip.retentionDays") } }
    @Published var excludedApps: String { didSet { defaults.set(excludedApps, forKey: "myclip.excludedApps") } }
    @Published var codexPath: String { didSet { defaults.set(codexPath, forKey: "myclip.codexPath") } }
    @Published var claudePath: String { didSet { defaults.set(claudePath, forKey: "myclip.claudePath") } }
    @Published var opencodePath: String { didSet { defaults.set(opencodePath, forKey: "myclip.opencodePath") } }
    @Published var cursorPath: String { didSet { defaults.set(cursorPath, forKey: "myclip.cursorPath") } }
    @Published var workbuddyPath: String { didSet { defaults.set(workbuddyPath, forKey: "myclip.workbuddyPath") } }
    @Published var qwenworkPath: String { didSet { defaults.set(qwenworkPath, forKey: "myclip.qwenworkPath") } }
    @Published private(set) var agentModels: [String: String] { didSet { defaults.set(agentModels, forKey: "myclip.agentModels") } }
    @Published var mcpClients: Set<MCPClient> { didSet { defaults.set(mcpClients.map(\.rawValue).sorted(), forKey: "myclip.mcpClients") } }

    init(preview: Bool, defaults suppliedDefaults: UserDefaults? = nil) {
        let defaults = suppliedDefaults ?? (preview ? UserDefaults(suiteName: "MyClip.Preview")! : .standard)
        self.defaults = defaults
        enabledAgent = ClipAgent(rawValue: defaults.string(forKey: "myclip.enabledAgent") ?? "")
        autoOrganize = defaults.object(forKey: "myclip.autoOrganize") as? Bool ?? true
        captureEnabled = defaults.object(forKey: "myclip.captureEnabled") as? Bool ?? true
        captureSettings = CaptureSettings.load(from: defaults)
        retentionDays = defaults.object(forKey: "myclip.retentionDays") as? Int ?? 30
        excludedApps = defaults.string(forKey: "myclip.excludedApps") ?? "com.apple.Passwords\ncom.agilebits.onepassword7\ncom.1password.1password"
        codexPath = defaults.string(forKey: "myclip.codexPath") ?? ""
        claudePath = defaults.string(forKey: "myclip.claudePath") ?? ""
        opencodePath = defaults.string(forKey: "myclip.opencodePath") ?? ""
        cursorPath = defaults.string(forKey: "myclip.cursorPath") ?? ""
        workbuddyPath = defaults.string(forKey: "myclip.workbuddyPath") ?? ""
        qwenworkPath = defaults.string(forKey: "myclip.qwenworkPath") ?? ""
        agentModels = defaults.dictionary(forKey: "myclip.agentModels") as? [String: String] ?? [:]
        mcpClients = defaults.stringArray(forKey: "myclip.mcpClients").map { Set($0.compactMap(MCPClient.init(rawValue:))) } ?? [.codex, .claudeCode]
    }

    func path(for agent: ClipAgent) -> String {
        switch agent {
        case .codex: codexPath
        case .claude: claudePath
        case .opencode: opencodePath
        case .cursor: cursorPath
        case .workbuddy: workbuddyPath
        case .qwenwork: qwenworkPath
        }
    }

    func selectedModel(for agent: ClipAgent) -> String? { agentModels[agent.rawValue] }

    func setSelectedModel(_ id: String?, for agent: ClipAgent) {
        agentModels[agent.rawValue] = id
    }
}

enum LibraryPage: String, CaseIterable, Identifiable {
    case memory, captures, dashboard, calendar, agents, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: "Kanban"
        case .memory: "Memory"
        case .captures: "Timeline"
        case .calendar: "Calendar"
        case .agents: "Backstage"
        case .settings: String(localized: "设置")
        }
    }
    var supportsSearch: Bool { self == .memory || self == .captures || self == .dashboard }
    var searchPlaceholder: String {
        switch self {
        case .memory: String(localized: "搜索记忆")
        case .captures: String(localized: "搜索截图")
        case .dashboard: String(localized: "搜索任务")
        case .calendar: ""
        case .agents, .settings: ""
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: "rectangle.split.3x1"
        case .memory: "folder"
        case .captures: "rectangle.on.rectangle"
        case .calendar: "calendar"
        case .agents: "square.stack.3d.up"
        case .settings: "gearshape"
        }
    }
}

enum OrganizationSection: String, CaseIterable, Identifiable {
    case status, history, usage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .status: String(localized: "运行状态")
        case .history: String(localized: "执行记录")
        case .usage: String(localized: "用量")
        }
    }
}

struct ClipPermission: Identifiable {
    let agent: ClipAgent
    let request: ACPPermissionRequest
    var id: String { agent.rawValue + request.id }
}

enum MCPSetupResult {
    case configured
    case failed(String)
}

@MainActor
final class MyClipModel: ObservableObject {
    let store: LibraryStore
    let cloudSync: CloudSyncController
    let preferences: ClipPreferences
    let preview: Bool
    @Published var page: LibraryPage? = .captures
    @Published var organizationSection: OrganizationSection = .status
    var organizationUIVisible = false
    private(set) var organizationHistoryVersion: String?
    @Published var search = "" {
        didSet {
            guard search != oldValue else { return }
            if oldValue.isEmpty { selectionBeforeSearch = (selectedEntry, memoryFolder) }
            if search.isEmpty {
                selectedEntry = selectionBeforeSearch?.entry
                memoryFolder = selectionBeforeSearch?.folder
                selectionBeforeSearch = nil
                if !captureFilter.isActive { results = library }
            } else {
                selectedEntry = nil
                memoryFolder = nil
            }
            scheduleSearch()
        }
    }
    @Published var library = LibrarySnapshot()
    @Published var results = LibrarySnapshot()
    @Published var captureFilter = CaptureFilter() {
        didSet { if captureFilter != oldValue { scheduleSearch() } }
    }
    @Published var selectedEntry: UUID?
    @Published var memoryFolder: String?
    @Published var selectedCapture: UUID?
    var memoryScrollOffsets: [UUID: CGFloat] = [:]
    @Published var capturing = false
    @Published var workTasks: [WorkTask] = []
    @Published var shouldCreateTask = false
    @Published private(set) var workTasksLoaded = false
    @Published private(set) var workTasksLoadError: String?
    @Published private(set) var workTasksUpdatedAt: Date?
    @Published var statistics = LibraryStatistics()
    @Published var tokenUsage = TokenUsageStatistics()
    @Published private(set) var tokenUsageLoaded = false
    @Published private(set) var tokenUsageLoadError: String?
    @Published var workTaskEvents: [WorkTaskEvent] = []
    @Published var calendarEvents: [CalendarEvent] = []
    @Published var calendarLoaded = false
    @Published var calendarLoadError: String?
    @Published var showingTaskReports = false
    @Published var discoveringTasks = false
    @Published var taskDiscoveryMessage: String?
    /// True when the last discovery failure happened after the batch's Memory was already saved.
    @Published var taskDiscoveryMemorySaved = false
    @Published var taskDiscoveryFailed = false
    @Published var taskIngestionSummary = TaskIngestionSummary()
    @Published var updatingTaskIDs: Set<UUID> = []
    @Published var proposals: [MemoryProposal] = []
    @Published var analyticsDays = 7 { didSet { Task { await refresh() } } }
    @Published var captureStatus = String(localized: "正在准备采集")
    var processingPaused: Bool {
        get { library.queue.paused }
        set {
            Task {
                do { try await store.setOrganizationPaused(newValue); await refresh(); wakeWorker() }
                catch { notice = error.localizedDescription }
            }
        }
    }
    @Published var dispatching = false
    var canStartOrganization: Bool {
        guard let agent = preferences.enabledAgent else { return false }
        // A disconnected Agent reconnects when a batch is due; only a failed one waits for the user.
        return !preview && !dispatching && currentJob == nil && !discoveringTasks && configuringAgentModels.isEmpty && [.ready, .disconnected].contains(state(agent).phase)
    }
    /// The batch that stopped the queue, if any. Retrying it resumes automatic organization.
    var latestFailedJob: ClipJob? { library.jobs.first { $0.state == .failed } }
    /// A batch waiting for its automatic retry, oldest first.
    var jobAwaitingRetry: ClipJob? { library.jobs.last { $0.isAwaitingRetry } }
    var canOrganizeNow: Bool {
        canStartOrganization && library.queue.pendingCount > 0 && library.queue.pauseReason == nil
            && library.queue.nextAgent == preferences.enabledAgent
    }
    var showPermissions: Bool { !preview && (!screenPermission || !accessibilityPermission) }
    @Published var screenPermission = false
    @Published var accessibilityPermission = false
    @Published var folderPermission = false
    @Published private var displayedNotice: String?
    /// Runtime failures are recorded without interrupting the user with a global modal alert.
    /// Contextual conflicts stay inside the Memory editor or the affected page.
    var notice: String? {
        get { displayedNotice }
        set {
            // Conflicts are handled by the Memory editor; they should not become a generic failure even in diagnostics.
            guard newValue != LibraryError.conflict.localizedDescription else { return }
            displayedNotice = newValue
        }
    }
    @Published var mcpEnabled: Bool
    @Published var configuringMCP = false
    @Published var mcpSetupResults: [MCPClient: MCPSetupResult] = [:]
    @Published var agents: [ClipAgent: ClipAgentState] = Dictionary(uniqueKeysWithValues: ClipAgent.allCases.map { ($0, ClipAgentState()) })
    @Published var localAgents: [ClipAgent: LocalAgentAvailability] = [:]
    @Published var selectingDefaultAgent: ClipAgent?
    @Published var configuringAgentModels: Set<ClipAgent> = []
    @Published var authorizingAccounts: Set<ClipAgent> = []
    var accountAuthorizationTasks: [ClipAgent: Task<Void, Never>] = [:]
    var modelImageCapabilities: [ClipAgent: [String: Bool]] = [:]
    var agentRetryAt: [ClipAgent: Date] = [:]
    var agentIdleTasks: [ClipAgent: Task<Void, Never>] = [:]
    @Published var permissions: [ClipPermission] = []
    @Published var currentJob: ClipJob? {
        didSet {
            if currentJob == nil {
                responseFlushTask?.cancel()
                responseFlushTask = nil
            }
            if currentJob == nil, liveActivities.last?.isResponse == true {
                liveActivities[liveActivities.count - 1].text = responseBuffer
            }
        }
    }
    struct LiveActivity: Identifiable {
        let id = UUID()
        var text: String
        let date = Date()
        var isResponse = false
        var toolID: String?
    }
    @Published var liveActivities: [LiveActivity] = []
    @Published var activityText = "" {
        didSet {
            lastActivityAt = Date()
            guard !suppressingActivityAppend, currentJob != nil, !activityText.isEmpty, activityText != oldValue else { return }
            if liveActivities.last?.isResponse == true {
                responseFlushTask?.cancel()
                responseFlushTask = nil
                liveActivities[liveActivities.count - 1].text = responseBuffer
            }
            appendActivity(activityText)
        }
    }
    var suppressingActivityAppend = false
    func appendActivity(_ text: String, toolID: String? = nil, isResponse: Bool = false) {
        liveActivities = Array((liveActivities + [LiveActivity(text: text, isResponse: isResponse, toolID: toolID)]).suffix(4))
    }
    func setActivityTextWithoutAppending(_ text: String) {
        guard activityText != text else { return }
        suppressingActivityAppend = true
        activityText = text
        suppressingActivityAppend = false
    }
    var responseBuffer = ""
    var responsePublishedAt = Date.distantPast
    var responseFlushTask: Task<Void, Never>?
    var currentJobStartedAt: Date?
    var lastActivityAt = Date()
    var onOpenWindow: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    let captureService = FocusedCaptureService()
    let runtime: AgentRuntime
    let sessionCoordinator = AgentSessionCoordinator()
    private var preferencesObservation: AnyCancellable?
    private var textWorker: Task<Void, Never>?
    private var textRecognitionFailures: Set<String> = []
    private var workspaceObservation: AnyCancellable?
    private var backgroundSuspended = false
    var worker: Task<Void, Never>?
    private var workerSleep: Task<Void, Never>?
    private var workerSleepToken: UUID?
    private var workerWakePending = false
    /// Set by a dispatch that claimed work, so the worker can start the next batch without its refresh tick.
    var didWorkInLastRun = false
    var lastPermissionRefresh = Date.distantPast
    private var searchTask: Task<Void, Never>?
    private var refreshOperation: Task<Void, Never>?
    private var refreshAgain = false
    private var forceReconcileRequested = false
    private var lastLibraryVersion: String?
    private var lastTaskVersion: String?
    var lastCalendarVersion: String?
    var lastCalendarLibraryVersion: String?
    var lastCalendarSync = Date.distantPast
    private var lastStatisticsVersion: String?
    private var lastTokenVersion: String?
    private var lastTokenRefresh = Date.distantPast
    private var refreshingTokenUsage = false
    private var tokenUsageRefreshWaiters: [CheckedContinuation<Void, Never>] = []
    private var lastLibraryRefresh = Date.distantPast
    private var lastStatisticsRefresh = Date.distantPast
    private var lastAnalyticsDays: Int?
    private var lastQuery: String?
    private var lastFilter: CaptureFilter?
    private var selectionBeforeSearch: (entry: UUID?, folder: String?)?
    var taskDiscovery: Task<Void, Never>?
    var organizationTask: Task<Void, Never>?
    var organizationAgent: ClipAgent?
    var discoveryAgent: ClipAgent?
    var cancelledJobs: Set<UUID> = []
    var interruptedJobs: Set<UUID> = []
    var lastCleanup = Date.distantPast

    init(root: URL, preview: Bool, preferences suppliedPreferences: ClipPreferences? = nil) throws {
        self.preview = preview
        store = try LibraryStore(root: root)
        cloudSync = CloudSyncController(store: store, preview: preview)
        mcpEnabled = MemoryMCP.isEnabled(in: root)
        preferences = suppliedPreferences ?? ClipPreferences(preview: preview)
        runtime = AgentRuntime(root: root.appendingPathComponent("Runtime"))
        captureService.onCapture = { [weak self] image, context in
            guard let self else { return }
            do {
                self.captureStatus = String(localized: "正在提取文字…")
                let text = await Task.detached(priority: .userInitiated) {
                    CaptureTextRecognizer.recognize(image.pngData, level: .accurate)
                }.value
                guard let text else { throw LibraryError.textRecognitionFailed }
                let repeated = self.library.captures.first?.imageID == image.textFingerprint
                try await self.store.record(image: image, context: context, agent: self.preferences.enabledAgent ?? .codex, organize: self.preferences.autoOrganize,
                                            extractedText: text, storeImage: false,
                                            filterStrategies: self.preferences.captureSettings.filterStrategies)
                await self.refreshIfNeeded()
                self.startTextRecognition()
                self.wakeWorker()
                self.captureStatus = repeated ? String(localized: "已记录本次出现，相同画面共用文本") : String(localized: "已保存 OCR 文本 · \(context.appName) · \(context.date.formatted(date: .omitted, time: .standard))")
            } catch { self.captureStatus = String(localized: "保存失败：\(error.localizedDescription)"); self.notice = error.localizedDescription }
        }
        captureService.onStatus = { [weak self] status in
            guard let self, self.captureStatus != status else { return }
            self.captureStatus = status
        }
        sessionCoordinator.onEvent = { [weak self] event, agent in self?.handle(event, agent: agent) }
        preferencesObservation = preferences.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        if preview { captureStatus = String(localized: "界面预览 · 采集已停用") }
        refreshPermissions()
    }

    /// Background catch-up (the nightly dream and the hourly digest) waits a minute after launch, so opening the
    /// window never reaches out to an Agent on its own. Batches and manual work are not delayed.
    static let maintenanceGrace: TimeInterval = 60
    private(set) var maintenanceReadyAt = Date.distantPast

    func start() {
        guard worker == nil else { return }
        textRecognitionFailures.removeAll()
        backgroundSuspended = false
        maintenanceReadyAt = Date().addingTimeInterval(Self.maintenanceGrace)
        cloudSync.start()
        let center = NSWorkspace.shared.notificationCenter
        let sleepNames = [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification]
        let wakeNames = [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification]
        if !preview, let agent = preferences.enabledAgent, agents[agent]?.phase == .disconnected {
            agents[agent]?.detail = String(localized: "等待整理")
        }
        workspaceObservation = Publishers.MergeMany((sleepNames + wakeNames).map { center.publisher(for: $0) })
            .sink { [weak self] notification in
                let sleeping = sleepNames.contains(notification.name)
                Task { @MainActor in
                    guard let self else { return }
                    self.backgroundSuspended = sleeping
                    if !sleeping { self.refreshPermissions() }
                    self.wakeWorker()
                }
            }
        worker = Task { [weak self] in
            guard let self else { return }
            do {
                try await store.recoverInterruptedJobs()
                if let agent = preferences.enabledAgent { try await store.handoffQueuedOrganizationJobs(to: agent) }
                await runColdStartIngestionIfNeeded()
                if preview { try await seedPreview() }
                await refresh()
                startTextRecognition()
                #if DEBUG
                if preview {
                    try await previewPanelState()
                    if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--page=") }) {
                        page = LibraryPage(rawValue: String(argument.dropFirst("--page=".count)))
                    }
                }
                #endif
            } catch { notice = error.localizedDescription }
            while !Task.isCancelled {
                if !backgroundSuspended { refreshPermissionsIfNeeded() }
                if !preview && !backgroundSuspended {
                    await cleanupIfNeeded()
                    await recoverOrganizationIfNeeded()
                    let didWork: Bool
                    if processingPaused { didWork = false } else { didWork = await processNext() }
                    await refreshIfNeeded()
                    startTextRecognition()
                    // A finished batch does not wait for the next tick: the backlog drains back to back.
                    if didWork { continue }
                }
                await waitForWorker(nextWorkerDelay())
            }
        }
        refreshPermissions()
    }

    private func startTextRecognition() {
        guard textWorker == nil else { return }
        textWorker = Task(priority: .utility) { [weak self] in
            defer { self?.textWorker = nil }
            while !Task.isCancelled {
                guard let self else { return }
                if backgroundSuspended { return }
                do {
                    if let image = try await store.nextImageForTextIndex(excluding: textRecognitionFailures) {
                        // Thermal pressure delays only background OCR; explicit document reads still work.
                        if !BackgroundWorkBudget.allowsOCR {
                            try await Task.sleep(for: .seconds(15))
                            continue
                        }
                        do {
                            _ = try await store.recognizeImageText(id: image.id, level: .accurate)
                            await refreshIfNeeded()
                        } catch is CancellationError { return }
                        catch { textRecognitionFailures.insert(image.id) }
                    } else { return }
                } catch is CancellationError { return }
                catch { return }
            }
        }
    }

    func stop() {
        cloudSync.stop()
        workspaceObservation?.cancel()
        workspaceObservation = nil
        worker?.cancel()
        worker = nil
        workerSleep?.cancel()
        workerSleep = nil
        workerSleepToken = nil
        workerWakePending = false
        captureService.stop()
        capturing = false
        textWorker?.cancel()
        searchTask?.cancel()
        refreshOperation?.cancel()
        taskDiscovery?.cancel()
        organizationTask?.cancel()
        accountAuthorizationTasks.values.forEach { $0.cancel() }
        agentIdleTasks.values.forEach { $0.cancel() }
        agentIdleTasks.removeAll()
        Task { [sessionCoordinator] in await sessionCoordinator.stopAll() }
    }

    func open(_ page: LibraryPage? = nil) {
        if page == .settings, let onOpenSettings {
            onOpenSettings()
            return
        }
        if let page { self.page = page }
        onOpenWindow?()
    }

    func requestNewTask() {
        page = .dashboard
        shouldCreateTask = true
        onOpenWindow?()
    }

    func setCaptureEnabled(_ enabled: Bool) {
        guard !preview else { return }
        preferences.captureEnabled = enabled
        refreshPermissions()
    }

    func toggleCapture() { setCaptureEnabled(!preferences.captureEnabled) }

    func wakeWorker() {
        workerWakePending = true
        workerSleepToken = nil
        workerSleep?.cancel()
        workerSleep = nil
    }

    private func waitForWorker(_ duration: Duration) async {
        guard !Task.isCancelled else { return }
        if workerWakePending {
            workerWakePending = false
            return
        }
        let token = UUID()
        let sleep = Task<Void, Never> {
            do { try await Task.sleep(for: duration) } catch { }
        }
        workerSleepToken = token
        workerSleep = sleep
        await sleep.value
        if workerSleepToken == token {
            workerSleepToken = nil
            workerSleep = nil
        } else {
            workerWakePending = false
        }
    }

    private func nextWorkerDelay(at date: Date = Date()) -> Duration {
        guard !backgroundSuspended else { return .seconds(60) }
        if currentJob != nil || dispatching || discoveringTasks { return .seconds(3) }
        var next = date.addingTimeInterval(30)
        if !processingPaused {
            if library.queue.pendingCount > 0, let ready = library.queue.readyAt { next = min(next, ready) }
            if let retry = jobAwaitingRetry?.retryAt { next = min(next, retry) }
        }
        if let agent = preferences.enabledAgent, let retry = agentRetryAt[agent] { next = min(next, retry) }
        return .seconds(max(1, next.timeIntervalSince(date)))
    }

    func state(_ agent: ClipAgent) -> ClipAgentState { agents[agent] ?? .init() }

    /// Explicit reads reconcile disk immediately. Worker ticks use cheap domain versions instead.
    func refresh() async { await requestRefresh(forceReconcile: true) }
    func refreshIfNeeded() async { await requestRefresh(forceReconcile: false) }

    private func requestRefresh(forceReconcile: Bool) async {
        refreshAgain = true
        forceReconcileRequested = forceReconcileRequested || forceReconcile
        if let refreshOperation { await refreshOperation.value; return }
        let operation = Task { [weak self] in
            guard let self else { return }
            while refreshAgain && !Task.isCancelled {
                refreshAgain = false
                let force = forceReconcileRequested
                forceReconcileRequested = false
                await performRefresh(forceReconcile: force)
            }
            // Clear ownership before completing, so a caller cannot join an already-finished refresh.
            refreshOperation = nil
        }
        refreshOperation = operation
        await operation.value
    }

    private func performRefresh(forceReconcile: Bool) async {
        do {
            let versions = try await store.refreshVersions()
            let reconcile = Date().timeIntervalSince(lastLibraryRefresh) >= 60
            let libraryChanged = forceReconcile || reconcile || lastLibraryVersion != versions.library
            // The independent board must remain readable even when a Memory file fails validation.
            if reconcile || lastTaskVersion != versions.tasks || !workTasksLoaded || workTasksLoadError != nil {
                if await refreshWorkTasks() { lastTaskVersion = versions.tasks }
            }
            if page == .calendar {
                await refreshCalendar()
            }
            if libraryChanged {
                let snapshot = try await store.snapshot()
                let historyChanged = organizationHistoryVersion != versions.library
                organizationHistoryVersion = versions.library
                if library != snapshot { library = snapshot }
                else if historyChanged && page == .agents && organizationSection == .history && organizationUIVisible {
                    // An older job can change without changing the latest-100 snapshot. Wake only visible history.
                    objectWillChange.send()
                }
                cloudSync.observe(snapshot.entries)
                let nextProposals = try await store.proposals()
                if proposals != nextProposals { proposals = nextProposals }
                lastLibraryVersion = versions.library
                lastLibraryRefresh = Date()
            }
            if reconcile || lastStatisticsVersion != versions.statistics || lastAnalyticsDays != analyticsDays
                || Date().timeIntervalSince(lastStatisticsRefresh) >= 60 {
                let next = try await store.statistics(since: analyticsDays == 0 ? .distantPast : Calendar.current.date(byAdding: .day, value: -analyticsDays, to: Date())!)
                if statistics != next { statistics = next }
                lastStatisticsVersion = versions.statistics
                lastAnalyticsDays = analyticsDays
                lastStatisticsRefresh = Date()
            }
            if page == .agents && organizationSection == .usage && organizationUIVisible {
                await refreshTokenUsageIfNeeded(version: versions.tokens)
            }
            let query = search
            let filter = captureFilter
            if libraryChanged || lastQuery != query || lastFilter != filter {
                let found = query.isEmpty && !filter.isActive ? library : try await store.snapshot(query: query, captureFilter: filter)
                if search == query && captureFilter == filter {
                    if results != found { results = found }
                    lastQuery = query
                    lastFilter = filter
                }
            }
        } catch {
            if notice != error.localizedDescription { notice = error.localizedDescription }
        }
    }

    /// Usage is an on-demand utility page, not part of each background library refresh.
    func refreshTokenUsageIfNeeded(version suppliedVersion: String? = nil) async {
        // A quick leave/re-entry must not lose its refresh behind a cancelled previous request.
        while refreshingTokenUsage {
            await withCheckedContinuation { tokenUsageRefreshWaiters.append($0) }
        }
        guard !Task.isCancelled else { return }
        refreshingTokenUsage = true
        defer {
            refreshingTokenUsage = false
            let waiting = tokenUsageRefreshWaiters
            tokenUsageRefreshWaiters.removeAll(keepingCapacity: true)
            waiting.forEach { $0.resume() }
        }
        do {
            let version: String
            if let suppliedVersion { version = suppliedVersion }
            else { version = try await store.refreshVersions().tokens }
            guard !tokenUsageLoaded || tokenUsageLoadError != nil || lastTokenVersion != version
                    || Date().timeIntervalSince(lastTokenRefresh) >= 60 else { return }
            let next = try await store.tokenUsageStatistics()
            try Task.checkCancellation()
            if tokenUsage != next { tokenUsage = next }
            if !tokenUsageLoaded { tokenUsageLoaded = true }
            if tokenUsageLoadError != nil { tokenUsageLoadError = nil }
            lastTokenVersion = version
            lastTokenRefresh = Date()
        } catch is CancellationError { return }
        catch {
            if tokenUsageLoadError != error.localizedDescription { tokenUsageLoadError = error.localizedDescription }
        }
    }

    @discardableResult
    private func refreshWorkTasks() async -> Bool {
        do {
            let tasks = try await store.workTasks()
            let events = try await store.workTaskEvents()
            let summary = try await store.taskIngestionSummary()
            let changed = workTasks != tasks || workTaskEvents != events || taskIngestionSummary != summary
            if workTasks != tasks { workTasks = tasks }
            if workTaskEvents != events { workTaskEvents = events }
            if taskIngestionSummary != summary { taskIngestionSummary = summary }
            if !workTasksLoaded { workTasksLoaded = true }
            if workTasksLoadError != nil { workTasksLoadError = nil }
            if changed || workTasksUpdatedAt == nil { workTasksUpdatedAt = Date() }
            return true
        } catch {
            // Keep the last readable board while the normal refresh loop retries.
            if workTasksLoadError != error.localizedDescription { workTasksLoadError = error.localizedDescription }
            if notice != error.localizedDescription { notice = error.localizedDescription }
            return false
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            await self?.refresh()
        }
    }
}
