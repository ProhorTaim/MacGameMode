import AppKit
import QuartzCore

// MARK: - Расходящиеся кольца вокруг иконки игры

final class HubPulseRingsView: HubFlippedView {
    private var rings: [CAShapeLayer] = []
    private var started = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let colors = [HubTheme.blue, HubTheme.red, HubTheme.indigo]
        for i in 0..<3 {
            let ring = CAShapeLayer()
            ring.fillColor = NSColor.clear.cgColor
            ring.strokeColor = colors[i].withAlphaComponent(0.55).cgColor
            ring.lineWidth = 1.5
            ring.opacity = 0
            layer?.addSublayer(ring)
            rings.append(ring)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        guard bounds.width > 4 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in rings {
            ring.frame = bounds
            let side = min(bounds.width, bounds.height)
            let inset: CGFloat = 20
            let r = side / 2 - inset
            let c = CGPoint(x: bounds.midX, y: bounds.midY)
            ring.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
            ring.shadowColor = HubTheme.blue.cgColor
            ring.shadowOpacity = 0.0
        }
        CATransaction.commit()
        startIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            for ring in rings { ring.removeAllAnimations() }
            started = false
        } else {
            startIfNeeded()
        }
    }

    private func startIfNeeded() {
        guard window != nil, !started, bounds.width > 4 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            rings.first?.opacity = 0.35
            return
        }
        let now = CACurrentMediaTime()
        for (i, ring) in rings.enumerated() {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.72
            scale.toValue = 1.32
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.62
            opacity.toValue = 0.0
            let group = CAAnimationGroup()
            group.animations = [scale, opacity]
            group.duration = 2.8
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.beginTime = now + Double(i) * (2.8 / 3.0)
            group.isRemovedOnCompletion = false
            ring.add(group, forKey: "pulse")
        }
        started = true
    }
}

// MARK: - Полноэкранный экран загрузки (запуск игры / выключение режима)

final class HubLoadingView: HubFlippedView {
    private let background = HubBackgroundView()
    private let iconContainer = HubFlippedView()
    private let iconView = NSImageView()
    private let ringView = HubPulseRingsView()
    private let spinner = HubSpinnerView()
    private let kickerLabel = HubLabelField(labelWithString: "")
    private let nameLabel = HubLabelField(wrappingLabelWithString: "")
    private let subtitleLabel = HubTheme.label("", size: 13, weight: .medium, color: HubTheme.textSecondary)
    private let hintGlass = HubGlassPanel(cornerRadius: 18, tint: NSColor(hex: 0x6F8CFF, alpha: 0.12))
    private let hintLabel = HubTheme.label("⌃⌥⌘G — выйти из режима", size: 11.5, weight: .medium, color: HubTheme.textSecondary)

    private let maxTextWidth: CGFloat = 760

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(background)

        iconContainer.wantsLayer = true
        iconContainer.layer?.shadowColor = NSColor.black.cgColor
        iconContainer.layer?.shadowOpacity = 0.45
        iconContainer.layer?.shadowRadius = 26
        iconContainer.layer?.shadowOffset = CGSize(width: 0, height: -10)
        addSubview(iconContainer)

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 27
        iconView.layer?.masksToBounds = true
        iconView.layer?.cornerCurve = .continuous
        iconContainer.addSubview(iconView)

        spinner.lineWidth = 4.5
        addSubview(spinner)
        addSubview(ringView)

        kickerLabel.alignment = .center
        kickerLabel.maximumNumberOfLines = 1
        kickerLabel.lineBreakMode = .byClipping
        addSubview(kickerLabel)

        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.cell?.truncatesLastVisibleLine = true
        addSubview(nameLabel)

        subtitleLabel.alignment = .center
        addSubview(subtitleLabel)

        hintLabel.alignment = .center
        addSubview(hintGlass)
        hintGlass.addSubview(hintLabel)

        setKicker("ЗАПУСК ИГРЫ")
        nameLabel.stringValue = "Запускаю игру…"
        subtitleLabel.stringValue = "Готовлю игровой режим…"
        iconView.image = HubTheme.appIcon
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Скрытый экран загрузки не должен перехватывать клики: проверяем isHidden/alpha,
    /// иначе полноэкранный оверлей «съедает» mouseUp у кнопок под ним.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    private func setKicker(_ text: String) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byClipping
        kickerLabel.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [
                .font: HubTheme.font(11, .heavy),
                .foregroundColor: HubTheme.blueLight,
                .kern: 2.4,
                .paragraphStyle: paragraph
            ]
        )
    }

    private func configureNameFont() {
        nameLabel.font = HubTheme.font(31, .bold, rounded: true)
        nameLabel.textColor = NSColor.white.withAlphaComponent(0.97)
    }

    func showGame(name: String, path: String) {
        setKicker("ЗАПУСК ИГРЫ")
        nameLabel.stringValue = name.isEmpty ? "Запускаю игру…" : name
        configureNameFont()
        subtitleLabel.stringValue = "Готовлю игровой режим и экран игры…"
        if !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            iconView.image = NSWorkspace.shared.icon(forFile: path)
        } else {
            iconView.image = HubTheme.appIcon
        }
        iconView.layer?.cornerRadius = path.isEmpty ? 27 : 27
        hintGlass.isHidden = false
        needsLayout = true
    }

    func showShutdown() {
        setKicker("ИГРОВОЙ РЕЖИМ")
        nameLabel.stringValue = "Выключаю режим…"
        configureNameFont()
        subtitleLabel.stringValue = "Возвращаю систему в обычное состояние"
        iconView.image = HubTheme.appIcon
        hintGlass.isHidden = true
        needsLayout = true
    }

    func showEntering() {
        setKicker("ИГРОВОЙ РЕЖИМ")
        nameLabel.stringValue = "Включаю игровой режим…"
        configureNameFont()
        subtitleLabel.stringValue = "Готовлю систему к игре"
        iconView.image = HubTheme.appIcon
        hintGlass.isHidden = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        background.frame = bounds

        let cy = floor(h * 0.365)
        let cx = floor(w / 2)

        let iconSide: CGFloat = h < 640 ? 104 : 116
        iconContainer.frame = NSRect(x: cx - iconSide / 2, y: cy - iconSide / 2, width: iconSide, height: iconSide)
        iconView.frame = iconContainer.bounds
        iconView.layer?.cornerRadius = floor(iconSide * 0.235)

        let ringSide = iconSide + 84
        ringView.frame = NSRect(x: cx - ringSide / 2, y: cy - ringSide / 2, width: ringSide, height: ringSide)
        let spinSide = iconSide + 46
        spinner.frame = NSRect(x: cx - spinSide / 2, y: cy - spinSide / 2, width: spinSide, height: spinSide)

        let maxNameW = min(maxTextWidth, max(200, w - 120))
        let font = HubTheme.font(31, .bold, rounded: true)
        nameLabel.font = font
        let nameBounds = NSRect(x: 0, y: 0, width: maxNameW, height: 120)
        let nameSize = nameLabel.cell?.cellSize(forBounds: nameBounds) ?? NSSize(width: maxNameW, height: 38)
        let nameH = min(ceil(nameSize.height) + 4, 84)
        let nameW = min(maxNameW, ceil(nameSize.width) + 12)

        let kickerH: CGFloat = 14
        let kickerY = cy + iconSide / 2 + 34
        kickerLabel.frame = NSRect(x: 40, y: kickerY, width: w - 80, height: kickerH)

        let nameY = kickerY + kickerH + 10
        nameLabel.frame = NSRect(x: floor((w - nameW) / 2), y: nameY, width: nameW, height: nameH)

        let subtitleY = nameY + nameH + 8
        subtitleLabel.frame = NSRect(x: 40, y: subtitleY, width: w - 80, height: 20)

        // Ширина подсказки подстраивается под текст, чтобы он не обрезался многоточием.
        let hintFont = HubTheme.font(11.5, .medium)
        let hintTextW = ceil((hintLabel.stringValue as NSString).size(withAttributes: [.font: hintFont]).width)
        let hintW = min(max(170, w - 40), hintTextW + 46)
        let hintH: CGFloat = 36
        let hintY = h - 26 - hintH
        hintGlass.frame = NSRect(x: floor((w - hintW) / 2), y: hintY, width: hintW, height: hintH)
        hintGlass.setCornerRadius(hintH / 2)
        hintLabel.frame = NSRect(x: 0, y: floor((hintH - 18) / 2), width: hintW, height: 18)
    }
}
