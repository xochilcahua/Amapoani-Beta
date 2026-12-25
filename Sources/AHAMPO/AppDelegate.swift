import AppKit
import Darwin
import AmapoaniCore
import AmapoaniFeatures

@MainActor
final class StatusMenuAdapter: NSObject, StatusMenuPresenting {
    let menu = NSMenu()
    var onShowCapsule: (() -> Void)?
    var onMenuCommand: ((ShellMenuCommand) -> Void)?
    var onQuit: (() -> Void)?
    weak var statusItem: NSStatusItem?
    private var commands: [ShellMenuCommand] = []
    private var shownIconStyle: IconStyle?

    func updateIcon(_ style: IconStyle) {
        guard shownIconStyle != style, let button = statusItem?.button else { return }
        button.image = BrandIcon.menuImage(style: style)
        shownIconStyle = style
    }

    func updateStatusMenu(_ state: StatusMenuState) {
        rebuildMenu(state)
        guard let item = menu.items.first else { return }
        if state.summonAvailable {
            if state.summonOption == SummonShortcut.commandControlA.rawValue {
                item.keyEquivalent = "a"
                item.keyEquivalentModifierMask = [.command, .control]
            } else {
                item.keyEquivalent = " "
                item.keyEquivalentModifierMask = [state.summonOption == 1 ? .control : .option, .shift]
            }
        } else {
            item.keyEquivalent = state.microphoneReady ? String(UnicodeScalar(NSF13FunctionKey)!) : ""
            item.keyEquivalentModifierMask = []
        }
        item.toolTip = state.tooltip
        statusItem?.button?.toolTip = "Amapoani · " + state.tooltip
    }

    private func rebuildMenu(_ state: StatusMenuState) {
        menu.removeAllItems()
        commands.removeAll()
        let show = NSMenuItem(title: "Show Capsule", action: #selector(handleShow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())

        for entry in ShellMenuBuilder.entries(for: state.capsuleMenu) {
            if entry.id == "settings" {
                menu.addItem(.separator())
            }
            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: entry.id == "settings" ? "," : "")
            item.state = entry.isSelected ? .on : .off
            item.isEnabled = entry.isEnabled
            if entry.submenu.isEmpty {
                if let command = entry.command {
                    item.target = self
                    item.action = #selector(handleCommand(_:))
                    item.tag = register(command)
                }
            } else {
                let submenu = NSMenu(title: entry.title)
                for child in entry.submenu {
                    let childItem = NSMenuItem(title: child.title, action: nil, keyEquivalent: "")
                    childItem.state = child.isSelected ? .on : .off
                    childItem.isEnabled = child.isEnabled
                    if let command = child.command {
                        childItem.target = self
                        childItem.action = #selector(handleCommand(_:))
                        childItem.tag = register(command)
                    }
                    submenu.addItem(childItem)
                }
                item.submenu = submenu
            }
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Amapoani", action: #selector(handleQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func register(_ command: ShellMenuCommand) -> Int {
        commands.append(command)
        return commands.count - 1
    }

    @objc private func handleShow() {
        onShowCapsule?()
    }

    @objc private func handleCommand(_ sender: NSMenuItem) {
        guard commands.indices.contains(sender.tag) else { return }
        onMenuCommand?(commands[sender.tag])
    }

    @objc private func handleQuit() {
        onQuit?()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusMenuAdapter = StatusMenuAdapter()
    private var composition: LiveComposition?
    private var statusItem: NSStatusItem?
    private var wakeObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var terminationSignal: TerminationSignalHandler?

    var shell: AppShell? {
        composition?.shell
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        NSApp.setActivationPolicy(.accessory)

        let live = Composition.makeLive(statusMenuAdapter: statusMenuAdapter)
        composition = live

        statusMenuAdapter.onShowCapsule = { [weak self] in self?.composition?.shell.handle(.showCapsule) }
        statusMenuAdapter.onMenuCommand = { [weak self] command in self?.composition?.shell.handleMenuCommand(command) }
        statusMenuAdapter.onQuit = { [weak self] in self?.composition?.shell.handle(.quit) }

        buildMainMenu()

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.menu = statusMenuAdapter.menu
        statusMenuAdapter.statusItem = status
        statusItem = status
        statusMenuAdapter.updateIcon(Preferences(defaults: .standard).iconStyle)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.composition?.shell.handleDidWake()
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.composition?.capsuleHost.handleScreensChanged()
            }
        }

        live.shell.start()
        let signalHandler = TerminationSignalHandler(source: SystemTerminationSignalSource()) {
            NSApp.terminate(nil)
        }
        signalHandler.start()
        terminationSignal = signalHandler
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        composition?.shell.handleReopen()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let shell = composition?.shell else { return .terminateNow }
        return shell.handleTerminationRequest() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        terminationSignal?.stop()
        terminationSignal = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        composition?.settingsController.stop()
        composition?.shell.prepareForQuit()
        composition?.speechRuntime.shutdownSynchronously(timeoutSeconds: 0.6)
    }

    @objc(readSelectedText:userData:error:)
    func readSelectedText(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        guard let text = pasteboard.string(forType: .string) else {
            error?.pointee = "Select text before using Read Selection in Amapoani."
            return
        }
        if let message = composition?.shell.handleServiceRead(text: text) {
            error?.pointee = message as NSString
        }
    }

    private func buildMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(makeItem("Show Capsule", #selector(showCapsule), ""))
        appMenu.addItem(makeItem("Settings…", #selector(openSettings), ","))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem("Quit Amapoani", #selector(quitApp), "q"))

        let main = NSMenu()
        let appItem = NSMenuItem(title: "Amapoani", action: nil, keyEquivalent: "")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func makeItem(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func showCapsule() {
        composition?.shell.handle(.showCapsule)
    }

    @objc private func openSettings() {
        composition?.shell.handle(.openSettings)
    }

    @objc private func quitApp() {
        composition?.shell.handle(.quit)
    }
}
