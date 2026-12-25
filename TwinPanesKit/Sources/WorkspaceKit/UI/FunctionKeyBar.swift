import AppKit

/// The function-key bar along the bottom of the main window (D51,
/// docs/spec/workspace.md#single-main-frame-and-layout): the F-keys that run something for
/// what has focus, each drawn as its key name and the command's title, with no button
/// bezel, so it reads like a toolbar rather than a row of buttons; a theme that restyles
/// the panes draws each in a keycap (#233). Labels come from the command registry; a key
/// sends that command through the responder chain and is enabled by the same validation as
/// the menu (D21, docs/spec/workspace.md#command-registry-and-responder-chain).
@MainActor
public final class FunctionKeyBar: NSView {
    public static let keyCount = 10
    private static let keySpacing: CGFloat = 18
    private static let capSpacing: CGFloat = 4
    private static let sideMargin: CGFloat = 8
    private static let separatorThickness: CGFloat = 1

    /// `nil` under a theme that leaves the bar as it is.
    var style: KeycapStyle? {
        didSet {
            guard style != oldValue else { return }
            showStyle()
        }
    }

    private let dispatcher: CommandDispatcher
    private let buttons: [KeycapButton]
    private let separator = NSBox()
    private let stack: NSStackView
    /// The command each key runs from the current focus.
    private var commands: [Command?] = Array(repeating: nil, count: keyCount)

    public init(dispatcher: CommandDispatcher) {
        self.dispatcher = dispatcher
        buttons = (1...Self.keyCount).map { number in
            let button = KeycapButton(title: "", target: nil, action: nil)
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.tag = number
            button.isHidden = true
            button.setAccessibilityIdentifier("functionKey\(number)")
            return button
        }
        stack = NSStackView(views: buttons)
        super.init(frame: .zero)
        separator.boxType = .separator
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Self.keySpacing
        // A hidden key takes no room, so the keys shown sit together on the left.
        stack.detachesHiddenViews = true
        for view in [separator, stack] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideMargin),
            stack.trailingAnchor.constraint(
                lessThanOrEqualTo: trailingAnchor, constant: -Self.sideMargin),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 1),
        ])
        for button in buttons {
            button.target = self
            button.action = #selector(keyClicked(_:))
        }
        setAccessibilityIdentifier("functionKeyBar")
        dispatcher.registry.observe(self) { [weak self] in
            guard let self, !self.isHidden, let window = self.window else { return }
            self.update(for: window)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override var isHidden: Bool {
        didSet {
            if isHidden { hideAllKeys() }
        }
    }

    /// AppKit updates each window after every event; the bar follows, so a key's label
    /// and state track focus and selection without each view telling it.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.didUpdateNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidUpdate(_:)), name: NSWindow.didUpdateNotification,
            object: window)
        if !isHidden { update(for: window) }
    }

    /// Hides every key button so the horizontal stack detaches them and stops holding
    /// the window wide while the bar itself is hidden.
    private func hideAllKeys() {
        for index in buttons.indices {
            commands[index] = nil
            if !buttons[index].isHidden { buttons[index].isHidden = true }
        }
    }

    @objc private func windowDidUpdate(_ notification: Notification) {
        guard !isHidden else { return }
        update(for: notification.object as? NSWindow)
    }

    private func showStyle() {
        stack.spacing = style == nil ? Self.keySpacing : Self.capSpacing
        // A restyled bar draws its own line, in the caps' hairline.
        separator.isHidden = style != nil
        for button in buttons {
            button.widthLimit = nil
            button.cap = style.map { KeycapButton.Cap(face: $0.face, border: $0.hairline) }
        }
        // Updating a hidden bar would unhide its keys, which would then hold the window wide.
        if !isHidden, let window { update(for: window) }
        needsLayout = true
        needsDisplay = true
    }

    public override func layout() {
        fitCaps()
        super.layout()
    }

    /// Caps that don't all fit give up width from the widest first.
    private func fitCaps() {
        guard style != nil else { return }
        let shown = buttons.filter { !$0.isHidden }
        let gaps = Self.capSpacing * CGFloat(max(shown.count - 1, 0))
        let limit = KeycapButton.widthLimit(
            for: shown.map(\.naturalWidth),
            within: bounds.width - 2 * Self.sideMargin - gaps)
        for button in shown { button.widthLimit = limit }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let style else { return }
        style.hairline.setFill()
        NSRect(
            x: 0, y: bounds.maxY - Self.separatorThickness, width: bounds.width,
            height: Self.separatorThickness
        ).fill()
    }

    /// Labels, enables and shows each key for what has focus in `window`.
    public func update(for window: NSWindow?) {
        let chain = FocusChain.scopes(in: window)
        for (index, button) in buttons.enumerated() {
            let candidates = dispatcher.registry.candidates(
                for: .function(index + 1), chain: chain)
            let handled = candidates.first {
                CommandDispatcher.target(for: $0.action, in: window) != nil
            }
            commands[index] = handled
            if button.isHidden != (handled == nil) {
                button.isHidden = handled == nil
                needsLayout = true
            }
            guard let handled else { continue }
            let enabled =
                CommandDispatcher.target(for: handled.action, in: window).map {
                    CommandDispatcher.isEnabled(handled.action, target: $0)
                } ?? false
            if button.isEnabled != enabled { button.isEnabled = enabled }
            let title = title(key: index + 1, command: handled, isEnabled: enabled)
            if button.attributedTitle != title {
                button.attributedTitle = title
                needsLayout = true
            }
            button.cap = style.map {
                KeycapButton.Cap(
                    face: $0.face,
                    border: handled.isAccented && enabled ? $0.accent : $0.hairline)
            }
        }
    }

    /// "F5 Copy…": the key name semibold, then the title.
    private func title(key number: Int, command: Command, isEnabled: Bool) -> NSAttributedString {
        let size = NSFont.smallSystemFontSize
        let colors = titleColors(of: command, isEnabled: isEnabled)
        let keyFont: NSFont =
            style == nil
            ? .monospacedDigitSystemFont(ofSize: size, weight: .semibold)
            : .monospacedSystemFont(ofSize: size, weight: .semibold)
        let title = NSMutableAttributedString(
            string: "F\(number)",
            attributes: [.font: keyFont, .foregroundColor: colors.key])
        // The space stays proportional, so a restyled key name takes no more room for it.
        title.append(
            NSAttributedString(
                string: " ",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
                    .foregroundColor: colors.key,
                ]))
        // Condensed in a cap, so that the app's keys show whole in the narrowest window.
        let commandFont: NSFont =
            style == nil
            ? .systemFont(ofSize: size)
            : .systemFont(ofSize: size, weight: .regular, width: .condensed)
        title.append(
            NSAttributedString(
                string: command.title,
                attributes: [.font: commandFont, .foregroundColor: colors.command]))
        return title
    }

    /// A borderless button doesn't dim its title when disabled, so the colors do.
    private func titleColors(
        of command: Command, isEnabled: Bool
    ) -> (key: NSColor, command: NSColor) {
        guard isEnabled else { return (.tertiaryLabelColor, .tertiaryLabelColor) }
        guard let style else { return (.secondaryLabelColor, .labelColor) }
        return command.isAccented ? (style.accent, style.accent) : (style.number, style.title)
    }

    /// The label shown for F`number`: its command's title, or "" when it runs nothing
    /// from the current focus.
    func title(ofKey number: Int) -> String { commands[number - 1]?.title ?? "" }

    func isEnabled(key number: Int) -> Bool { buttons[number - 1].isEnabled }

    func isShown(key number: Int) -> Bool { !buttons[number - 1].isHidden }

    /// The colour of F`number`'s command title.
    func labelColor(ofKey number: Int) -> NSColor? {
        let title = buttons[number - 1].attributedTitle
        guard title.length > 0 else { return nil }
        return title.attribute(.foregroundColor, at: title.length - 1, effectiveRange: nil)
            as? NSColor
    }

    /// Clicks F`number`'s button.
    func press(key number: Int) { buttons[number - 1].performClick(nil) }

    @objc private func keyClicked(_ sender: NSButton) {
        guard let command = commands[sender.tag - 1] else { return NSSound.beep() }
        if !dispatcher.perform(command, in: window) { NSSound.beep() }
    }
}
