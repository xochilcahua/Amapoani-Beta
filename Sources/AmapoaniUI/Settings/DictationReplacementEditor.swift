import AmapoaniCore
import AppKit

@MainActor
public final class DictationReplacementEditor: NSView {
    @MainActor
    final class Row {
        let view = NSStackView()
        let sayField = NSTextField(string: "")
        let writeField = NSTextField(string: "")
        let removeButton = NSButton(title: "Remove", target: nil, action: nil)
    }

    private(set) var rows: [Row] = []
    let addButton = NSButton(title: "Add Word", target: nil, action: nil)
    private let rowsStack = NSStackView()
    private let scroll = SettingsScrollView()

    public init(pairs: [DictationReplacement]) {
        super.init(frame: NSRect(x: 0, y: 0, width: 440, height: 230))
        build()
        for pair in pairs {
            addRow(pair)
        }
        if pairs.isEmpty {
            addRow(DictationReplacement(say: "", write: ""))
        }
        layoutSubtreeIfNeeded()
    }

    public required init?(coder: NSCoder) {
        nil
    }

    public var pairs: [DictationReplacement] {
        rows.map { DictationReplacement(say: $0.sayField.stringValue, write: $0.writeField.stringValue) }
    }

    @discardableResult
    func addRow(_ pair: DictationReplacement) -> Row {
        let row = Row()
        row.sayField.stringValue = pair.say
        row.sayField.placeholderString = "hello"
        row.sayField.setAccessibilityLabel("When I say")
        row.writeField.stringValue = pair.write
        row.writeField.placeholderString = "hi"
        row.writeField.setAccessibilityLabel("Write")
        for field in [row.sayField, row.writeField] {
            field.widthAnchor.constraint(equalToConstant: 160).isActive = true
        }
        row.removeButton.controlSize = .small
        row.removeButton.bezelStyle = .rounded
        row.removeButton.target = self
        row.removeButton.action = #selector(removeClicked(_:))
        row.view.orientation = .horizontal
        row.view.spacing = 8
        row.view.setViews([row.sayField, row.writeField, row.removeButton], in: .leading)
        rows.append(row)
        rowsStack.addArrangedSubview(row.view)
        return row
    }

    private func build() {
        let say = NSTextField(labelWithString: "When I say")
        let write = NSTextField(labelWithString: "Write")
        addButton.bezelStyle = .rounded
        addButton.target = self
        addButton.action = #selector(addClicked(_:))
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 6
        let host = SettingsFlippedView()
        host.addSubview(rowsStack)
        scroll.documentView = host
        for view in [say, write, scroll, addButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 440),
            heightAnchor.constraint(equalToConstant: 230),
            say.topAnchor.constraint(equalTo: topAnchor),
            say.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            write.topAnchor.constraint(equalTo: topAnchor),
            write.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 170),
            scroll.topAnchor.constraint(equalTo: say.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: addButton.topAnchor, constant: -8),
            addButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            addButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            host.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            host.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            host.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rowsStack.topAnchor.constraint(equalTo: host.topAnchor, constant: 2),
            rowsStack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 2),
            rowsStack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -2),
        ])
    }

    @objc private func addClicked(_ button: NSButton) {
        let row = addRow(DictationReplacement(say: "", write: ""))
        layoutSubtreeIfNeeded()
        row.view.scrollToVisible(row.view.bounds)
        window?.makeFirstResponder(row.sayField)
    }

    @objc private func removeClicked(_ button: NSButton) {
        guard let index = rows.firstIndex(where: { $0.removeButton === button }) else { return }
        let row = rows.remove(at: index)
        rowsStack.removeArrangedSubview(row.view)
        row.view.removeFromSuperview()
    }
}
