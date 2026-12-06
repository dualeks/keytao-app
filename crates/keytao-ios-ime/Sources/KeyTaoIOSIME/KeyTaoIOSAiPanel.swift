import UIKit

struct KeyTaoIOSAiSource: Equatable {
    let text: String
    let selected: Bool
    let before: String
    let after: String

    static func latestSentence(_ before: String) -> String {
        let terminal = "。！？!?；;."
        let end = before.lastIndex { !$0.isWhitespace } ?? before.startIndex
        let content = before.isEmpty ? before[...] : before[...end]
        let boundary = content.lastIndex { !terminal.contains($0) }.flatMap { last in
            content[...last].lastIndex { terminal.contains($0) || $0.isNewline }
        }
        let start = boundary.map { before.index(after: $0) } ?? before.startIndex
        return String(before[start...].drop(while: \.isWhitespace))
    }
}

@MainActor
final class KeyTaoIOSAiPanel: UIView {
    private let stack = UIStackView()
    private let capture: () -> KeyTaoIOSAiSource?
    private let write: (KeyTaoIOSAiSource, String, Bool) -> Bool
    private let hasFullAccess: () -> Bool
    private let modeChanged: () -> Void
    private let openSubscription: (String) -> Void
    private let close: () -> Void
    private var theme: KeyTaoImeTheme
    private let languages = [
        ("en", "英语"), ("zh", "中文"), ("ja", "日语"), ("ko", "韩语"),
        ("fr", "法语"), ("de", "德语"), ("es", "西班牙语"), ("ru", "俄语"),
    ]
    private let styles = [("natural", "自然"), ("formal", "正式"), ("concise", "精简"), ("friendly", "友好")]
    private var translates = false
    private var target = "en"
    private var style = "natural"
    private var source: KeyTaoIOSAiSource?
    private var result: AiTransformResult?
    private var status = ""
    private var subscription: (label: String, reason: String)?
    private var request: URLSessionDataTask?
    private var pendingRefresh: DispatchWorkItem?
    private var generation = 0
    private(set) var live = false

    init(
        theme: KeyTaoImeTheme,
        capture: @escaping () -> KeyTaoIOSAiSource?,
        write: @escaping (KeyTaoIOSAiSource, String, Bool) -> Bool,
        hasFullAccess: @escaping () -> Bool,
        modeChanged: @escaping () -> Void,
        openSubscription: @escaping (String) -> Void,
        close: @escaping () -> Void
    ) {
        self.theme = theme
        self.capture = capture
        self.write = write
        self.hasFullAccess = hasFullAccess
        self.modeChanged = modeChanged
        self.openSubscription = openSubscription
        self.close = close
        super.init(frame: .zero)
        clipsToBounds = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func open() { load() }

    func updateTheme(_ theme: KeyTaoImeTheme) {
        self.theme = theme
        render()
    }

    func editorChanged() {
        guard live else { return }
        pendingRefresh?.cancel()
        let refresh = DispatchWorkItem { [weak self] in self?.load(force: false) }
        pendingRefresh = refresh
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: refresh)
    }

    func cancel() {
        generation += 1
        pendingRefresh?.cancel()
        request?.cancel()
    }

    private func load(force: Bool = true) {
        let next = capture()
        if !force && next == source { return }
        cancel()
        source = next
        result = nil
        subscription = nil
        status = hasFullAccess()
            ? (next == nil ? "请选择文字或输入一句话" : "处理中…")
            : "请在系统设置中允许 KeyTao 完全访问"
        render()
        guard hasFullAccess(), let next else { return }
        let revision = generation
        request = KeyTaoIOSCloudPredictionClient.shared.transform(
            mode: translates ? "translate" : "polish",
            text: next.text,
            targetLang: translates ? target : nil,
            style: translates ? nil : style,
            hasFullAccess: hasFullAccess()
        ) { [weak self] response in
            guard let self, generation == revision else { return }
            switch response {
            case .success(let value):
                result = value
                status = ""
            case .failure(let error):
                status = error.guidance?.message ?? error.message
                if let action = error.guidance?.action, let code = error.code {
                    subscription = (action, code)
                }
            }
            render()
        }
    }

    private func apply(replace: Bool) {
        guard let source, let result else { return }
        if write(source, result.result, replace) {
            close()
        } else {
            cancel()
            self.result = nil
            status = "编辑位置已变化，请重试"
            render()
        }
    }

    private func setLive(_ value: Bool) {
        live = value
        modeChanged()
        if value {
            translates = true
            load()
        } else {
            render()
        }
    }

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        backgroundColor = theme.panel.background.uiColor.withAlphaComponent(1)
        stack.axis = live ? .horizontal : .vertical
        stack.spacing = 3
        stack.alignment = live ? .center : .fill
        if live {
            let dismiss = button("×", action: close)
            dismiss.accessibilityLabel = "关闭边打边译"
            stack.addArrangedSubview(dismiss)
            stack.addArrangedSubview(button("译→" + target.uppercased()) { [weak self] in self?.setLive(false) })
            let preview = label(result?.result ?? status)
            preview.numberOfLines = 1
            preview.lineBreakMode = .byTruncatingTail
            preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(preview)
            let action = subscription.map { entry in
                button(entry.label) { [weak self] in self?.openSubscription(entry.reason) }
            } ?? (result == nil
                ? button("翻译") { [weak self] in self?.load() }
                : button("替换上屏") { [weak self] in self?.apply(replace: true) })
            stack.addArrangedSubview(action)
            return
        }

        addRow([
            button("← 返回", action: close),
            button("润色", selected: !translates) { [weak self] in self?.selectMode(false) },
            button("翻译", selected: translates) { [weak self] in self?.selectMode(true) },
            button("边打边译") { [weak self] in self?.setLive(true) },
        ])
        addRow((translates ? languages : styles).map { id, name in
            button(id == "en" ? "英语 EN" : name, selected: id == (translates ? target : style)) { [weak self] in
                guard let self else { return }
                if translates { target = id } else { style = id }
                load()
            }
        })

        let preview = UIStackView()
        preview.axis = .vertical
        preview.spacing = 5
        if let source { preview.addArrangedSubview(label("原文  " + source.text)) }
        if translates, let language = result?.detectedLang, !language.isEmpty {
            let code = language.split(separator: "-").first?.lowercased()
            let detected = languages.first { $0.0 == code }?.1 ?? language
            let destination = languages.first { $0.0 == target }?.1 ?? target
            preview.addArrangedSubview(label("自动检测: " + detected + " → " + destination))
        }
        preview.addArrangedSubview(label(result?.result ?? status))
        let scroll = UIScrollView()
        preview.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 6),
            preview.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -6),
            preview.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
            preview.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -4),
            preview.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -12),
        ])
        stack.addArrangedSubview(scroll)
        addRow([
            button("替换原文", enabled: result != nil) { [weak self] in self?.apply(replace: true) },
            button("插入", enabled: result != nil) { [weak self] in self?.apply(replace: false) },
            subscription.map { entry in
                button(entry.label) { [weak self] in self?.openSubscription(entry.reason) }
            }
                ?? button("重试") { [weak self] in self?.load() },
        ])
    }

    private func selectMode(_ translate: Bool) {
        translates = translate
        load()
    }

    private func addRow(_ buttons: [UIButton]) {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let row = UIStackView(arrangedSubviews: buttons)
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 34),
        ])
        stack.addArrangedSubview(scroll)
    }

    private func label(_ text: String) -> UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13)
        label.textColor = theme.candidate.foreground.uiColor
        label.numberOfLines = 0
        label.text = text
        return label
    }

    private func button(
        _ text: String, selected: Bool = false, enabled: Bool = true, action: @escaping () -> Void
    ) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = text
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 13)
            return attributes
        }
        configuration.baseForegroundColor = (selected ? theme.candidate.selectedForeground : theme.candidate.foreground).uiColor
        if selected { configuration.background.backgroundColor = theme.candidate.selectedBackground.uiColor }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.isEnabled = enabled
        if selected { button.accessibilityTraits.insert(.selected) }
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
}
