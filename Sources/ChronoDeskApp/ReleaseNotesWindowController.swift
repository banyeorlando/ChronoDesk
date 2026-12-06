import AppKit

enum AppReleaseVersion {
    static var current: String {
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !version.isEmpty { return version }
        let file = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("VERSION")
        return (try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? "1.1.0"
    }
}

struct ReleaseNotesEntry: Equatable {
    let version: String
    let title: String
    var notes: [String]
}

enum ReleaseNotesDocument {
    static func parse(_ text: String) -> [ReleaseNotesEntry] {
        let expression = try! NSRegularExpression(pattern: "^## (开发中|[0-9]+\\.[0-9]+\\.[0-9]+) — (.+)$")
        var result: [ReleaseNotesEntry] = []
        var acceptingNotes = false
        for line in text.components(separatedBy: .newlines) {
            let source = line as NSString
            if let match = expression.firstMatch(in: line, range: NSRange(location: 0, length: source.length)) {
                result.append(ReleaseNotesEntry(version: source.substring(with: match.range(at: 1)),
                                                title: source.substring(with: match.range(at: 2)), notes: []))
                acceptingNotes = true
            } else if line.hasPrefix("### ") || line.hasPrefix("## ") { acceptingNotes = false }
            else if acceptingNotes && line.hasPrefix("- ") && !result.isEmpty {
                result[result.count - 1].notes.append(String(line.dropFirst(2)))
            }
        }
        return result
    }
}

@MainActor
final class ReleaseNotesWindowController: NSWindowController {
    let releaseNotesViewController: ReleaseNotesViewController

    init(changelogURL: URL? = nil, version: String = AppReleaseVersion.current) {
        releaseNotesViewController = ReleaseNotesViewController(changelogURL: changelogURL, version: version)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 700),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "ChronoDesk · 更新记录"
        window.minSize = NSSize(width: 540, height: 460)
        window.isReleasedWhenClosed = false
        window.contentViewController = releaseNotesViewController
        window.center()
        super.init(window: window)
        releaseNotesViewController.onBack = { [weak self] in self?.close() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func showWindow(_ sender: Any?) { releaseNotesViewController.reload(); super.showWindow(sender) }
}

@MainActor
private final class ReleaseNotesDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class ReleaseNotesViewController: NSViewController {
    var onBack: () -> Void
    private let changelogURL: URL?
    private let version: String
    private var expanded: Set<String>
    private let rows = NSStackView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let refreshButton = AppButton(title: "重新读取", target: nil, action: nil)
    private var entries: [ReleaseNotesEntry] = []

    init(changelogURL: URL? = nil, version: String = AppReleaseVersion.current, onBack: @escaping () -> Void = {}) {
        self.changelogURL = changelogURL; self.version = version; self.onBack = onBack
        self.expanded = [version]
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let surface = AppSurfaceView()
        surface.identifier = NSUserInterfaceItemIdentifier("release-notes-content")
        view = surface
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        let document = ReleaseNotesDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = document
        surface.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: surface.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        let title = AppTypography.pageTitle("更新记录")
        let backButton = AppButton(title: "返回设置", target: self, action: #selector(back))
        backButton.font = .systemFont(ofSize: 13); backButton.contentTintColor = AppPalette.text
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
        let heading = NSStackView(views: [title, NSView(), backButton])
        heading.spacing = 12; heading.alignment = .centerY
        rows.orientation = .vertical; rows.alignment = .leading; rows.spacing = 0
        status.font = .systemFont(ofSize: 12); status.textColor = AppPalette.muted
        status.identifier = NSUserInterfaceItemIdentifier("release-notes-status")
        refreshButton.target = self; refreshButton.action = #selector(refresh)
        refreshButton.identifier = NSUserInterfaceItemIdentifier("release-notes-refresh")
        let archive = AppCardView(rows, insets: NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12))
        let stack = NSStackView(views: [heading, status, archive, refreshButton])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 17
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24),
            heading.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            archive.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        reload()
    }

    func reload() {
        _ = view
        let source = changelogURL ?? Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("CHANGELOG.md")
        let installedVersion = "当前版本 \(version)"
        do {
            entries = ReleaseNotesDocument.parse(try String(contentsOf: source, encoding: .utf8))
            guard !entries.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            status.stringValue = entries.contains(where: { $0.version == version }) ? "" : installedVersion
            status.isHidden = status.stringValue.isEmpty
            renderEntries()
            refreshButton.isHidden = true
        } catch {
            entries = []; renderEntries()
            status.stringValue = "\(installedVersion)\n无法读取更新记录，请使用完整安装包。\n\(error.localizedDescription)"
            status.isHidden = false
            refreshButton.isHidden = false
        }
    }

    private func renderEntries() {
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (index, entry) in entries.enumerated() {
            let isExpanded = expanded.contains(entry.version)
            let versionTitle = entry.version == version ? "\(entry.version)（当前版本）" : entry.version
            let toggle = AppButton(title: "\(versionTitle)    \(entry.title)", target: self, action: #selector(toggleEntry(_:)))
            toggle.appearanceRole = .text
            toggle.identifier = NSUserInterfaceItemIdentifier("release-note-" + entry.version)
            toggle.tag = index; toggle.isBordered = false; toggle.alignment = .left
            toggle.font = .systemFont(ofSize: 13, weight: .medium)
            toggle.contentTintColor = AppPalette.text
            toggle.image = NSImage(systemSymbolName: isExpanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
            toggle.imagePosition = .imageLeading
            toggle.setAccessibilityExpanded(isExpanded)
            toggle.toolTip = "\(isExpanded ? "收起" : "展开") \(entry.version) 更新说明"
            rows.addArrangedSubview(toggle)
            toggle.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
            toggle.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            if isExpanded {
                let notes = NSStackView()
                notes.orientation = .vertical; notes.alignment = .leading; notes.spacing = 9
                notes.identifier = NSUserInterfaceItemIdentifier("release-note-body-" + entry.version)
                for text in entry.notes {
                    let label = NSTextField(wrappingLabelWithString: "•  " + text)
                    label.font = .systemFont(ofSize: 13); label.textColor = AppPalette.text
                    notes.addArrangedSubview(label)
                    label.widthAnchor.constraint(equalTo: notes.widthAnchor).isActive = true
                }
                let inset = NSStackView(views: [NSView(), notes])
                inset.orientation = .horizontal; inset.alignment = .top; inset.spacing = 20
                inset.arrangedSubviews[0].widthAnchor.constraint(equalToConstant: 4).isActive = true
                rows.addArrangedSubview(inset)
                inset.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                let gap = NSView(); gap.heightAnchor.constraint(equalToConstant: 18).isActive = true
                rows.addArrangedSubview(gap)
            }
            let divider = NSBox(); divider.boxType = .custom; divider.borderWidth = 0
            divider.titlePosition = .noTitle; divider.contentViewMargins = .zero; divider.fillColor = AppPalette.line
            divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
            rows.addArrangedSubview(divider)
            divider.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
    }

    @objc private func toggleEntry(_ sender: NSButton) {
        guard entries.indices.contains(sender.tag) else { return }
        let target = entries[sender.tag].version
        let restoreFocus = view.window?.firstResponder === sender
        if expanded.contains(target) { expanded.remove(target) } else { expanded.insert(target) }
        renderEntries()
        if restoreFocus, let row = rows.arrangedSubviews.first(where: { $0.identifier == sender.identifier }) {
            view.window?.makeFirstResponder(row)
        }
    }
    @objc private func refresh() { reload() }
    @objc private func back() { onBack() }
}
