import Foundation
import CoreGraphics

// MARK: - Режим дисплея (рендер в маленьком разрешении)

/// Пункт выбора разрешения экрана для окна лаунчера.
struct DisplayModeChoice {
    let spec: String   // значение для config.json displayMode: "lowest", "keep" или "1280x800"
    let title: String  // человекочитаемая подпись
}

extension GameModeEngine {

    /// Все режимы дисплея, включая HiDPI-варианты (без этого ключа система отдаёт только 1x-режимы).
    func displayModes(of displayID: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]) ?? []
    }

    func isHiDPI(_ mode: CGDisplayMode) -> Bool {
        mode.pixelWidth >= mode.width * 2 && mode.pixelHeight >= mode.height * 2
    }

    func displayRecord(from mode: CGDisplayMode, displayID: CGDirectDisplayID) -> DisplayModeRecord {
        DisplayModeRecord(
            displayID: displayID,
            width: mode.width,
            height: mode.height,
            pixelWidth: mode.pixelWidth,
            pixelHeight: mode.pixelHeight,
            refreshRate: mode.refreshRate
        )
    }

    func currentDisplayRecord(displayID: CGDirectDisplayID) -> DisplayModeRecord? {
        guard let mode = CGDisplayCopyDisplayMode(displayID) else { return nil }
        return displayRecord(from: mode, displayID: displayID)
    }

    /// Выбирает целевой режим по значению `displayMode` из конфига:
    /// "lowest" — самый маленький HiDPI-режим (960×600 pt → backing 1920×1200 px);
    /// "keep"/"off" — не трогать; "ШxВ" (например "960x600") — конкретный режим.
    func preferredDisplayMode(for spec: String, displayID: CGDirectDisplayID) -> CGDisplayMode? {
        let value = spec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty || value == "keep" || value == "off" || value == "none" { return nil }

        let modes = displayModes(of: displayID)
        guard !modes.isEmpty else { return nil }

        if value == "lowest" || value == "min" || value == "auto" {
            let hidpi = modes.filter(isHiDPI)
            let pool = hidpi.isEmpty ? modes : hidpi
            return pool.min { a, b in
                let pa = a.pixelWidth * a.pixelHeight
                let pb = b.pixelWidth * b.pixelHeight
                if pa != pb { return pa < pb }
                return a.width < b.width
            }
        }

        // "960x600" или "1920x1200" (можно указать как точки, так и backing-пиксели)
        let parts = value.split(separator: "x")
        if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) {
            if let exactHiDPI = modes.first(where: { isHiDPI($0) && $0.width == w && $0.height == h }) {
                return exactHiDPI
            }
            if let exactAny = modes.first(where: { $0.width == w && $0.height == h }) {
                return exactAny
            }
            if let exactBacking = modes.first(where: { $0.pixelWidth == w && $0.pixelHeight == h }) {
                return exactBacking
            }
        }

        log("режим дисплея «\(spec)» не найден среди \(modes.count) доступных")
        return nil
    }

    /// Список вариантов для выпадающего меню лаунчера: авто-минимум, все уникальные
    /// режимы главного дисплея по возрастанию (включая 1x-режимы) и «не менять».
    func displayModeChoices() -> [DisplayModeChoice] {
        let id = CGMainDisplayID()
        let modes = displayModes(of: id)
        var choices: [DisplayModeChoice] = []

        if let lowest = preferredDisplayMode(for: "lowest", displayID: id) {
            choices.append(DisplayModeChoice(
                spec: "lowest",
                title: "Авто — самый низкий HiDPI (\(lowest.width)×\(lowest.height))"
            ))
        } else {
            choices.append(DisplayModeChoice(spec: "lowest", title: "Авто — самый низкий HiDPI"))
        }

        // Один пункт на размер в точках; если есть HiDPI-вариант, предпочитаем его.
        var byPoints: [String: CGDisplayMode] = [:]
        for mode in modes {
            let key = "\(mode.width)x\(mode.height)"
            if let existing = byPoints[key] {
                let newHiDPI = isHiDPI(mode)
                let oldHiDPI = isHiDPI(existing)
                if (newHiDPI && !oldHiDPI) || (newHiDPI == oldHiDPI && mode.refreshRate > existing.refreshRate) {
                    byPoints[key] = mode
                }
            } else {
                byPoints[key] = mode
            }
        }
        let unique = byPoints.values.sorted { a, b in
            let wa = a.width * a.height
            let wb = b.width * b.height
            if wa != wb { return wa < wb }
            let pa = a.pixelWidth * a.pixelHeight
            let pb = b.pixelWidth * b.pixelHeight
            if pa != pb { return pa < pb }
            if a.width != b.width { return a.width < b.width }
            return a.height < b.height
        }
        for mode in unique {
            let hi = isHiDPI(mode)
            let kind = hi ? "HiDPI" : "1x"
            choices.append(DisplayModeChoice(
                spec: "\(mode.width)x\(mode.height)",
                title: "\(mode.width)×\(mode.height) pt — \(mode.pixelWidth)×\(mode.pixelHeight) px (\(kind))"
            ))
        }

        let current = currentDisplayRecord(displayID: id)
        let suffix = current.map { " — сейчас \($0.width)×\($0.height)" } ?? ""
        choices.append(DisplayModeChoice(spec: "keep", title: "Не менять разрешение\(suffix)"))
        return choices
    }

    /// Применяет режим к дисплею в рамках текущей сессии (не сохраняется в настройки системы).
    @discardableResult
    func setDisplayMode(_ mode: CGDisplayMode, displayID: CGDirectDisplayID) -> Bool {
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else {
            log("CGBeginDisplayConfiguration: ошибка \(begin.rawValue)")
            return false
        }
        let configure = CGConfigureDisplayWithDisplayMode(config, displayID, mode, nil)
        let complete = CGCompleteDisplayConfiguration(config, .forSession)
        if configure != .success || complete != .success {
            log("смена режима дисплея: configure=\(configure.rawValue) complete=\(complete.rawValue)")
            return false
        }
        return true
    }

    /// Вход: запоминает исходный режим и переключает главный дисплей на самый маленький.
    func switchDisplayForEnter(state: inout GameModeState, config: GameModeConfig) {
        let spec = config.displayMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if spec.isEmpty || spec == "keep" || spec == "off" || spec == "none" { return }

        let id = CGMainDisplayID()
        guard let original = currentDisplayRecord(displayID: id) else {
            log("не удалось прочитать текущий режим дисплея")
            return
        }
        guard let target = preferredDisplayMode(for: spec, displayID: id) else { return }

        if target.width == original.width, target.height == original.height,
           target.pixelWidth == original.pixelWidth, target.pixelHeight == original.pixelHeight {
            log("дисплей уже в целевом режиме \(original.summary)")
            return
        }

        // Исходный режим сохраняем ДО переключения, чтобы CLI мог вернуть его при падении агента.
        state.displayModeOriginal = original
        state.displaySwitched = true
        saveState(state)

        if setDisplayMode(target, displayID: id) {
            usleep(450_000)
            let now = currentDisplayRecord(displayID: id)
            state.displayModeApplied = now?.summary ?? "\(target.width)×\(target.height) pt"
            log("дисплей переключён: \(original.summary) → \(state.displayModeApplied ?? "?")")
        } else {
            state.displaySwitched = false
            state.displayModeApplied = nil
            log("не удалось переключить дисплей в \(target.width)×\(target.height) pt — остаюсь в \(original.summary)")
        }
        saveState(state)
    }

    /// Смена разрешения дисплея прямо в активном режиме (из настроек хаба).
    /// Исходный режим (до входа в игровой режим) сохраняется один раз и вернётся при выходе.
    func switchDisplayDuringMode(spec: String) {
        guard var state = loadState(), state.active, state.phase == "active" else { return }
        let id = CGMainDisplayID()
        guard let current = currentDisplayRecord(displayID: id) else { return }
        let value = spec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func same(_ a: DisplayModeRecord, _ b: DisplayModeRecord) -> Bool {
            a.width == b.width && a.height == b.height
                && a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight
        }

        // «Не менять» — возвращаем исходный режим, если до этого дисплей переключался.
        if value.isEmpty || value == "keep" || value == "off" || value == "none" {
            if state.displaySwitched, state.displayModeOriginal != nil {
                restoreDisplayMode(state)
                if let now = currentDisplayRecord(displayID: id) {
                    state.displayModeApplied = now.summary
                    log("хаб: дисплей возвращён в исходный режим \(now.summary)")
                }
                var updated = state
                updated.displaySwitched = false
                saveState(updated)
            }
            return
        }

        guard let target = preferredDisplayMode(for: value, displayID: id) else {
            log("хаб: режим дисплея «\(spec)» недоступен")
            return
        }
        let targetRecord = displayRecord(from: target, displayID: id)

        // Запоминаем исходный режим до первой смены разрешения в этой сессии.
        if state.displayModeOriginal == nil {
            state.displayModeOriginal = current
        }
        saveState(state)

        if same(targetRecord, current) {
            log("хаб: дисплей уже в режиме \(current.summary)")
            return
        }

        if setDisplayMode(target, displayID: id) {
            usleep(450_000)
            let now = currentDisplayRecord(displayID: id)
            state.displaySwitched = true
            state.displayModeApplied = now?.summary ?? "\(target.width)×\(target.height) pt"
            log("хаб: дисплей переключён: \(current.summary) → \(state.displayModeApplied ?? "?")")
        } else {
            log("хаб: не удалось переключить дисплей в \(target.width)×\(target.height) pt")
        }
        saveState(state)
    }

    /// Выход: возвращает исходный режим дисплея (если он был изменён).
    func restoreDisplayMode(_ state: GameModeState) {
        guard state.displaySwitched, let original = state.displayModeOriginal else { return }
        let id = CGMainDisplayID()
        guard let current = currentDisplayRecord(displayID: id) else { return }

        if current.width == original.width, current.height == original.height,
           current.pixelWidth == original.pixelWidth, current.pixelHeight == original.pixelHeight {
            log("дисплей уже в исходном режиме \(original.summary)")
            return
        }

        // Ищем исходный режим среди доступных: точное совпадение, затем по точкам, затем по backing-пикселям.
        let modes = displayModes(of: id)
        let match = modes.first {
            $0.width == original.width && $0.height == original.height
                && $0.pixelWidth == original.pixelWidth && $0.pixelHeight == original.pixelHeight
        } ?? modes.first {
            isHiDPI($0) == (original.pixelWidth >= original.width * 2)
                && $0.width == original.width && $0.height == original.height
        } ?? modes.first {
            $0.pixelWidth == original.pixelWidth && $0.pixelHeight == original.pixelHeight
        }

        guard let match else {
            log("WARN: исходный режим дисплея \(original.summary) не найден — оставляю текущий \(current.summary)")
            return
        }
        if setDisplayMode(match, displayID: id) {
            usleep(450_000)
            let now = currentDisplayRecord(displayID: id)
            log("дисплей возвращён: \(current.summary) → \(now?.summary ?? original.summary)")
        } else {
            log("WARN: не удалось вернуть режим дисплея \(original.summary)")
        }
    }
}
