import AppKit

let applicationDisplayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? "Agent Republique"

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private weak var projectsMenu: NSMenu?
    private var controller: RepublicController?
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        let application = NSApplication.shared
        let name = applicationDisplayName

        configureMenu(for: application, name: name)
        window.title = name
        window.isReleasedWhenClosed = false
        do {
            controller = try RepublicController(window: window)
        } catch {
            NSAlert(error: error).runModal()
        }
        configureStatusItem()
        if let projectsMenu { menuNeedsUpdate(projectsMenu) }
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows: Bool
    ) -> Bool {
        if !hasVisibleWindows {
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: applicationDisplayName)
        item.button?.toolTip = applicationDisplayName
        let menu = NSMenu(title: applicationDisplayName)
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu !== projectsMenu {
            addCommand("Show \(applicationDisplayName)", action: #selector(showWorkspace), to: menu)
            menu.addItem(.separator())
        }
        let canNavigate = controller?.acceptsNavigation == true
        let canNavigateChats = controller?.acceptsChatNavigation == true
        addCommand("New Workspace…", action: #selector(newWorkspace), enabled: canNavigate, to: menu)
        addCommand("New Society…", action: #selector(newSociety), key: menu === projectsMenu ? "n" : "",
                   enabled: canNavigate, to: menu)
        addCommand("New Chat", action: #selector(newChat), key: menu === projectsMenu ? "t" : "",
                   enabled: controller?.canStartSocietyChat == true, to: menu)
        addCommand("Settings…", action: #selector(openSettings), key: menu === projectsMenu ? "," : "",
                   enabled: canNavigate, to: menu)
        let projects = controller?.projectMenuEntries ?? []
        if !projects.isEmpty {
            menu.addItem(.separator())
            for (id, name) in projects {
                let item = addCommand(name, action: #selector(openProject(_:)), enabled: canNavigateChats, to: menu)
                item.representedObject = id
            }
        }
        if menu !== projectsMenu {
            menu.addItem(.separator())
            addCommand("Quit \(applicationDisplayName)", action: #selector(quit), to: menu)
        }
    }

    @discardableResult
    private func addCommand(_ title: String, action: Selector, key: String = "", enabled: Bool = true, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        menu.addItem(item)
        return item
    }

    @objc private func showWorkspace() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func newWorkspace() { showWorkspace(); controller?.createWorkspace() }
    @objc private func newSociety() { showWorkspace(); controller?.createProject() }
    @objc private func newChat() { showWorkspace(); controller?.startNewChat() }
    @objc private func openSettings() { showWorkspace(); controller?.openSettings() }
    @objc private func quit() { NSApplication.shared.terminate(nil) }

    @objc private func openProject(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        showWorkspace()
        controller?.openProject(id)
    }

    private func configureMenu(for application: NSApplication, name: String) {
        let menuBar = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About \(name)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit \(name)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        menuBar.addItem(appMenuItem)

        let projectItem = NSMenuItem()
        let projects = NSMenu(title: "Projects")
        projects.delegate = self
        projects.autoenablesItems = false
        projectItem.submenu = projects
        menuBar.addItem(projectItem)
        projectsMenu = projects

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        for (label, selector, shortcut) in [
            ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")
        ] {
            editMenu.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: shortcut)
        }
        editMenuItem.submenu = editMenu
        menuBar.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenuItem.submenu = windowMenu
        menuBar.addItem(windowMenuItem)

        application.mainMenu = menuBar
        application.windowsMenu = windowMenu
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
