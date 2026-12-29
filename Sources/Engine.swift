import Foundation
import Darwin

// MARK: - Движок игрового режима: свойства, конфиг, состояние, вход в режим

final class GameModeEngine {
    static let shared = GameModeEngine()

    let fm = FileManager.default
    let supportDir: URL
    let stateURL: URL
    let configURL: URL
    let commandURL: URL
    let logURL: URL
    let backupURL: URL
    let uid: uid_t = getuid()
    /// Счётчик промахов watchdog по каждому замороженному заданию (только в памяти агента).
    var missingTicks: [String: Int] = [:]
    /// Сколько раз watchdog уже повторно добивал каждый вернувшийся прожорливый процесс (в памяти агента).
    var hogRekillCounts: [String: Int] = [:]

    struct UITarget {
        let label: String
        let plist: String
    }

    /// Агенты оформления, которые «убиваются и замораживаются на старте».
    /// Это KeepAlive-задания launchd: после kill launchd поднимает новый процесс,
    /// мы ловим его в первые миллисекунды и шлём SIGSTOP, пока он ещё ничего не загрузил.
    let uiTargets: [UITarget] = [
        // com.apple.Dock.agent НЕ убиваем и НЕ замораживаем: Dock управляет Spaces и
        // переходом в полноэкранный режим. Замороженный Dock не даёт приложению
        // развернуться на весь экран. Вместо этого Dock перезапускается с autohide=true
        // (и большой задержкой показа), поэтому остаётся невидимым, но работает.
        UITarget(label: "com.apple.notificationcenterui.agent", plist: "/System/Library/LaunchAgents/com.apple.notificationcenterui.plist"),
        UITarget(label: "com.apple.controlcenter", plist: "/System/Library/LaunchAgents/com.apple.controlcenter.plist"),
        UITarget(label: "com.apple.MenuBarAgent", plist: "/System/Library/LaunchAgents/com.apple.MenuBarAgent.plist"),
        // com.apple.SystemUIServer.agent НЕ замораживаем: он регистрирует системные
        // горячие клавиши скриншотов (⌘⇧3/4/5/6) и запускает /usr/sbin/screencapture.
        // Замороженный SystemUIServer ломает скриншоты на всё время игрового режима.
        UITarget(label: "com.apple.Finder", plist: "/System/Library/LaunchAgents/com.apple.Finder.plist"),
        // com.apple.WindowManager.agent НЕ замораживаем: на macOS 26+ создание любого
        // NSWindow (в т.ч. окна запускаемой игры) синхронно ходит к WindowManager за
        // stage frames. Замороженный агент навсегда блокирует initWithContentRect: —
        // приложение стартует, но его окно так и не появляется.
        UITarget(label: "com.apple.campo", plist: "/System/Library/LaunchAgents/com.apple.campo.plist"),
        UITarget(label: "com.apple.Siri.agent", plist: "/System/Library/LaunchAgents/com.apple.Siri.agent.plist"),
        UITarget(label: "com.apple.chronod", plist: "/System/Library/LaunchAgents/com.apple.chronod.plist"),
        UITarget(label: "com.apple.wallpaper.agent", plist: "/System/Library/LaunchAgents/com.apple.wallpaper.plist")
    ]

    /// Фоновые демоны и XPC-помощники, которые можно безопасно убить в игровом режиме.
    /// Все они — задания launchd «по требованию» (без KeepAlive): после kill они не
    /// перезапускаются сами, пока какой-нибудь клиент снова не обратится к ним через XPC.
    ///
    /// Список составлен вручную после ревизии живого снимка процессов (в режиме):
    /// сюда НЕ входят сеть и локальное обнаружение устройств (neagent, networkserviceproxy,
    /// trustd, rapportd, AMPDeviceDiscoveryAgent, SidecarRelay, ContinuityCaptureAgent),
    /// ввод и раскладка
    /// (TextInputSwitcher, keyboardservicesd, lsd, cfprefsd), звук и Bluetooth
    /// (audio*, bluetoothuserd, audioaccessoryd), безопасность и авторизация (secd, tccd,
    /// coreauth*, universalaccess*), геймпады (gamecontrolleragentd), док/окна/сессия,
    /// а также KeepAlive-задания — их код всё равно пропускает.
    let backgroundAgentLabels: Set<String> = [
        // Siri, Spotlight, Intelligence, рекомендации, аналитика и обучение
        "com.apple.duetexpertd",
        "com.apple.corespotlightd",
        "com.apple.spotlightknowledged",
        "com.apple.spotlightknowledged.importer",
        "com.apple.spotlightknowledged.updater",
        "com.apple.siriactionsd",
        "com.apple.assistantd",
        "com.apple.assistant_cdmd",
        "com.apple.assistant_service",
        "com.apple.siriknowledged",
        "com.apple.sirittsd",
        "com.apple.siriinferenced",
        "com.apple.siriusergroundingd",
        "com.apple.generativeexperiencesd",
        "com.apple.GenerativeFunctions.agentstored",
        "com.apple.routined",
        "com.apple.suggestd",
        "com.apple.donotdisturbd",
        "com.apple.mlhostd",
        "com.apple.applespell",
        "com.apple.linkd",
        "com.apple.biomesyncd",
        "com.apple.BiomeAgent",
        "com.apple.proactived",
        "com.apple.UsageTrackingAgent",
        "com.apple.akd",
        "com.apple.intelligencecontextd",
        "com.apple.intelligenceflowd",
        "com.apple.intelligencetasksd",
        "com.apple.intelligenceplatformd",
        "com.apple.textunderstandingd",
        "com.apple.parsecd",
        "com.apple.naturallanguaged",
        "com.apple.voicebankingd",
        "com.apple.analyticsagent",
        "com.apple.geoanalyticsd",
        "com.apple.metadata.mdbulkimport",
        "com.apple.metadata.mdwrite",
        "com.apple.shazameventsd",
        "com.apple.triald",
        "com.apple.progressd",
        "com.apple.ModelCatalogAgent",
        "com.apple.visualintelligenced",
        "com.apple.imageplaygroundd",
        "com.apple.feedbackd",
        "com.apple.speechmaintenanced",
        "com.apple.followupd",
        "com.apple.recentsd",
        "com.apple.intelligentroutingd",
        "com.apple.CoreLocationAgent",
        "com.apple.mdworker.application",
        "com.apple.mdworker.mail",
        "com.apple.mdworker.shared",
        "com.apple.mdworker.single.arm64",
        "com.apple.mdworker.single.x86_64",
        "com.apple.mdworker.sizing",
        "com.apple.managedcorespotlightd",
        "com.apple.proactiveeventtrackerd",
        "com.apple.ap.adprivacyd",
        "com.apple.ap.promotedcontentd",

        // Медиа, облако, аккаунты, связь, Find My, магазины, Safari-помощники
        "com.apple.ScreenTimeAgent",
        "com.apple.ScreenTimeSettingsAgent",
        "com.apple.calaccessd",
        "com.apple.replayd",
        "com.apple.bird",
        "com.apple.cloudd",
        "com.apple.cloudphotod",
        "com.apple.photoanalysisd",
        "com.apple.mediaanalysisd",
        "com.apple.appstoreagent",
        "com.apple.appstorecomponentsd",
        "com.apple.itunescloudd",
        "com.apple.amsengagementd",
        "com.apple.amsaccountsd",
        "com.apple.amsondevicestoraged",
        "com.apple.quicklook.ThumbnailsAgent",
        "com.apple.contactsd",
        "com.apple.remindd",
        "com.apple.accountsd",
        "com.apple.appleaccountd",
        "com.apple.appleaccounttransparencyd",
        "com.apple.telephonyutilities.callservicesd",
        "com.apple.transparencyd",
        "com.apple.icloud.searchpartyuseragent",
        "com.apple.findmy.findmylocateagent",
        "com.apple.milod",
        "com.apple.syncdefaultsd",
        "com.apple.CallHistorySyncHelper",
        "com.apple.CallHistoryPluginHelper",
        "com.apple.facetimemessagestored",
        "com.apple.StatusKitAgent",
        "com.apple.sociallayerd",
        "com.apple.peopled",
        "com.apple.communicationtrustd",
        "com.apple.financed",
        "com.apple.stickersd",
        "com.apple.Maps.mapssyncd",
        "com.apple.passd",
        "com.apple.commerce",
        "com.apple.privatecloudcomputed",
        "com.apple.cdpd",
        "com.apple.iCloudNotificationAgent",
        "com.apple.protectedcloudstorage.protectedcloudkeysyncing",
        "com.apple.SecureBackupDaemon",
        "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
        "com.apple.AppSSOAgent",
        "com.apple.email.maild",
        "com.apple.Safari.SafeBrowsing.Service",
        "com.apple.SafariBookmarksSyncAgent",
        "com.apple.Safari.History",
        "com.apple.gamed",
        "com.apple.nsurlsessiond",

        // Системные и фоновые помощники (не сеть, не ввод, не звук, не безопасность)
        "com.apple.uikitsystemapp",
        "com.apple.pluginkit.pkd",
        "com.apple.ensemble",
        "com.apple.SoftwareUpdateNotificationManager",
        "com.apple.swcd",
        "com.apple.tipsd",
        "com.apple.backgroundtaskmanagement.agent",
        "com.apple.backgroundassets.user",
        "com.apple.managedappdistributionagent",
        "com.apple.ManagedSettingsAgent",
        "com.apple.FamilyControlsAgent",
        "com.apple.usernotificationsd",
        "com.apple.MENotificationService",
        "com.apple.cache_delete",
        "com.apple.coreservices.useractivityd",
        "com.apple.localizationswitcherd",
        "com.apple.jetpackassetd",
        "com.apple.imautomatichistorydeletionagent",
        "com.apple.DeviceConfigurationAgent",
        "com.apple.businessservicesd",
        "com.apple.devicecheckd",
        "com.apple.ecosystemagent",
        "com.apple.appplaceholdersyncd",
        "com.apple.frauddefensed",
        "com.apple.webprivacyd",
        "com.apple.dprivacyd",
        "com.apple.AssetCacheLocatorService",
        "com.apple.swtransparencyd",
        "com.apple.ciphermld"
        // Не убивать com.apple.iconservices.iconservicesagent: без него
        // NSWorkspace.icon(forFile:) в хабе отдаёт пустые заглушки вместо иконок игр.
    ]

    /// XPC-помощники и фоновые службы, которые запускает launchd по требованию,
    /// но у которых нет отдельного plist в /System/Library/LaunchAgents
    /// (лежат внутри системных framework'ов как *.xpc или отдельные демоны).
    /// Проверяются по имени исполняемого файла и только для путей внутри /System, /usr, /Library/Apple.
    /// Тоже отобраны вручную по снимку режима: Siri/поиск/фото/сообщения/локация/удалённое управление.
    static let backgroundXPCHelperNames: Set<String> = [
        "ReportMemoryException",
        "com.apple.SafariPlatformSupport.Helper",
        "ThemeWidgetControlViewService",
        "IMDPersistenceAgent",
        "SetStoreUpdateService",
        "CategoriesService",
        "CampoRemoteService",
        "ShortcutsViewService",
        "com.apple.iCloudHelper",
        "com.apple.geod",
        "ContextService",
        "CloudPhotosConfiguration",
        "BKAgentService",
        "PodcastContentService",
        "TrialArchivingService",
        "StreamingUnzipService",
        "com.apple.siri.embeddedspeech",
        "AccountSubscriber",
        "ASConfigurationSubscriber",
        "PasscodeSettingsSubscriber",
        "DeviceConfigurationSubscriber",
        "ExtensibleSSOSubscriber",
        "ManagedAppsSubscriber",
        "NetworkExtensionSubscriber",
        "ManagedSettingsSubscriber",
        "ManagementTestSubscriber"
    ]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("GameMode", isDirectory: true)
        supportDir = dir
        stateURL = dir.appendingPathComponent("state.json")
        configURL = dir.appendingPathComponent("config.json")
        commandURL = dir.appendingPathComponent("command.txt")
        logURL = dir.appendingPathComponent("gamemode.log")
        backupURL = dir.appendingPathComponent("dock-backup.plist")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // MARK: Конфигурация

    func loadConfig() -> GameModeConfig {
        if let data = try? Data(contentsOf: configURL),
           let config = try? JSONDecoder().decode(GameModeConfig.self, from: data) {
            return config
        }
        let config = GameModeConfig()
        saveConfig(config)
        return config
    }

    func saveConfig(_ config: GameModeConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    // MARK: Состояние (атомарная запись, чтобы CLI всегда читал целый файл)

    func loadState() -> GameModeState? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(GameModeState.self, from: data)
    }

    func saveState(_ state: GameModeState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    func removeState() {
        try? fm.removeItem(at: stateURL)
    }

    // MARK: Команды от CLI через файл (работает без прав и без хрупких IPC)

    func writeCommand(_ action: String) {
        try? Data(action.utf8).write(to: commandURL, options: .atomic)
    }

    func takeCommand() -> String? {
        guard let data = try? Data(contentsOf: commandURL) else { return nil }
        try? fm.removeItem(at: commandURL)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Лог

    func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if fm.fileExists(atPath: logURL.path),
           let handle = try? FileHandle(forWritingTo: logURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }

    // MARK: Текущая игра (для `gamemode play` и лаунчера)

    /// Запоминает в state.json, какая игра запущена (pid 0 — ещё запускается).
    func markGame(name: String, path: String, pid: Int32, autoExit: Bool) {
        guard var state = loadState(), state.active else { return }
        state.gameName = name
        state.gamePath = path
        state.gamePid = pid
        state.gameAutoExit = autoExit
        saveState(state)
    }

    func setGameAutoExit(_ value: Bool) {
        guard var state = loadState(), state.active else { return }
        state.gameAutoExit = value
        saveState(state)
    }

    /// Забывает текущую игру (после её выхода режим остаётся включённым — открывается хаб).
    func clearGame() {
        guard var state = loadState(), state.active else { return }
        state.gameName = nil
        state.gamePath = nil
        state.gamePid = nil
        state.gameAutoExit = nil
        saveState(state)
    }

    // MARK: Вход в игровой режим

    func enter(config: GameModeConfig, appsToQuit: [QuitCandidate], protection: HogProtection = HogProtection()) -> EnterResult {
        if let existing = loadState(), existing.active, existing.phase == "active" {
            return EnterResult(ok: true, state: existing, message: "already active")
        }

        var state = GameModeState()
        state.active = true
        state.startedAt = Date()
        state.reopenApps = config.reopenApps
        state.phase = "preparing"
        saveState(state)
        log("=== enter: start ===")

        var freedKB = 0

        // 0. Дисплей: переключаем в самый маленький HiDPI-режим (рендерим меньше пикселей).
        //    Исходный режим сохраняется в состоянии и вернётся при выходе (в т.ч. из CLI при падении агента).
        state.phase = "display-mode"
        switchDisplayForEnter(state: &state, config: config)
        saveState(state)

        if config.killUIChrome {
            state.phase = "dock-prefs"
            if prepareDockPrefs(&state) {
                log("настройки Dock сохранены в \(backupURL.path), autohide включён")
                restartDock()
                log("Dock перезапущен: скрыт, но работает (нужен для полноэкранного режима)")
            } else {
                state.dockTouched = false
                log("не удалось сохранить настройки Dock — auto-hide не трогаю")
            }
            saveState(state)

            state.phase = "freeze-ui"
            for target in uiTargets {
                let program = programPath(fromPlist: target.plist)
                let preKB = program.map { path in pids(withPath: path).reduce(0) { $0 + rssKB(of: $1) } } ?? 0
                if let item = quarantine(target.label, plistPath: target.plist) {
                    state.frozen.append(item)
                    freedKB += max(0, item.rssBeforeKB - item.rssAfterKB)
                } else if let program {
                    // Задание запускается по требованию и сейчас не перезапустилось.
                    // Старый процесс убит (память освобождена), а watchdog поймает новый, если он появится.
                    state.frozen.append(FrozenItem(
                        label: target.label,
                        title: title(for: target.label),
                        pid: 0,
                        program: program,
                        plistPath: target.plist,
                        rssBeforeKB: preKB,
                        rssAfterKB: 0
                    ))
                    freedKB += preKB
                    log("\(target.label): сейчас не перезапущен, старый процесс убит (~\(preKB / 1024) МБ) — наблюдаю")
                }
                saveState(state)
                usleep(30_000)
            }

            if config.killExtensions {
                state.phase = "kill-extensions"
                state.extensionsEnabled = true
                saveState(state)
                usleep(120_000)
                let ext = killExtensionProcesses()
                state.extensionsKilled += ext.count
                freedKB += ext.rssKB
                log("убито расширений: \(ext.count), освобождено ~\(ext.rssKB / 1024) МБ")
                saveState(state)
            }
        }

        if config.quitApps && !appsToQuit.isEmpty {
            state.phase = "quit-apps"
            state.quitApps = appsToQuit
            saveState(state)
            freedKB += appsToQuit.reduce(0) { $0 + $1.rssKB }
            quitApps(appsToQuit)
            log("закрыто приложений: \(appsToQuit.count)")
            saveState(state)
        }

        // Фоновые агенты и XPC-помощники — после закрытия приложений: часть из них
        // просыпается от событий выхода приложений, так что этот порядок экономит лишние запуски.
        if config.killBackgroundAgents {
            state.phase = "kill-background"
            let bg = killBackgroundAgents(config: config, state: state, protection: protection)
            state.killedAgents.append(contentsOf: bg.agents)
            freedKB += bg.rssKB
            log("убито фоновых агентов и XPC-помощников: \(bg.agents.count), освобождено ~\(bg.rssKB / 1024) МБ")
            saveState(state)
        }

        // Последний шаг входа: добиваем топ-N самых прожорливых по памяти процессов.
        // Делаем это после закрытия приложений, потому что часть демонов (например, siriactionsd)
        // перезапускается launchd по событиям смены состояния приложений.
        if config.topHogsCount > 0 {
            state.phase = "top-hogs"
            hogRekillCounts.removeAll()
            saveState(state)
            let hogs = killTopHogs(state: &state, config: config, protection: protection)
            freedKB += hogs.rssKB
            log("добито самых прожорливых: \(hogs.count), освобождено ~\(hogs.rssKB / 1024) МБ")
            saveState(state)
        }

        state.phase = "active"
        state.freedEstimateMB = freedKB / 1024
        saveState(state)
        log("=== enter: done, ~\(state.freedEstimateMB) МБ, заморожено \(state.frozen.count), расширений убито \(state.extensionsKilled), агентов \(state.killedAgents.count), приложений \(state.quitApps.count), прожорливых \(state.topHogs.count) ===")
        return EnterResult(ok: true, state: state, message: "ok")
    }
}
