import AppKit
import TypTopCore

/// Builds the menu bar in code so it is easy to extend (new menus, view modes, formatting...).
enum MainMenu {
    /// Shows or hides the Format menu's Highlight as TypTop's own syntax is turned on or off.
    @MainActor private static var customSyntaxObserver: NSObjectProtocol?

    @MainActor
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        // App menu
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About TypTop", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ",", target))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Make TypTop the Default Markdown App", #selector(AppDelegate.makeDefaultMarkdownApp(_:)), "", target))
        appMenu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu()
        NSApp.servicesMenu = services.submenu
        appMenu.addItem(services)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide TypTop", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit TypTop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, titled: "TypTop", to: main)

        // File menu
        let file = NSMenu(title: "File")
        file.addItem(item("New", #selector(AppDelegate.newDocument(_:)), "n", target))
        file.addItem(item("Open…", #selector(AppDelegate.openDocument(_:)), "o", target))
        file.addItem(item("Add Folder to Sidebar…", #selector(AppDelegate.addSidebarFolder(_:)), "", target))
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(item("Save", #selector(AppDelegate.saveDocument(_:)), "s", target))
        let saveAs = item("Save As…", #selector(AppDelegate.saveDocumentAs(_:)), "S", target)
        file.addItem(saveAs)
        file.addItem(item("Revert to Saved", #selector(AppDelegate.revertDocumentToSaved(_:)), "", target))
        file.addItem(.separator())
        file.addItem(item("Clear Recent Files", #selector(AppDelegate.clearRecents(_:)), "", target))
        add(file, to: main)

        // Edit menu (standard responder-chain actions, so text editing just works)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Move Footnotes to End", action: #selector(LiveTextView.moveFootnotesToEnd(_:)), keyEquivalent: "")
        edit.addItem(.separator())
        let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: "Find")
        let findItem = findMenu.addItem(withTitle: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        let next = findMenu.addItem(withTitle: "Find Next", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "g")
        next.tag = Int(NSFindPanelAction.next.rawValue)
        find.submenu = findMenu
        edit.addItem(find)
        add(edit, to: main)

        // Format menu: inline formatting of the selection (or the word the cursor is in), in the formatted view.
        let format = NSMenu(title: "Format")
        format.addItem(withTitle: "Bold", action: #selector(LiveTextView.formatBold(_:)), keyEquivalent: "b")
        format.addItem(withTitle: "Italic", action: #selector(LiveTextView.formatItalic(_:)), keyEquivalent: "i")
        format.addItem(withTitle: "Strikethrough", action: #selector(LiveTextView.formatStrikethrough(_:)), keyEquivalent: "X")
        format.addItem(withTitle: "Underline", action: #selector(LiveTextView.formatUnderline(_:)), keyEquivalent: "u")
        // TypTop's own syntax: shown only while it's on.
        let custom = [
            format.addItem(withTitle: "Highlight", action: #selector(LiveTextView.formatHighlight(_:)), keyEquivalent: "H"),
        ]
        func showCustomSyntax() { custom.forEach { $0.isHidden = !MarkdownSpanParser.customSyntax } }
        showCustomSyntax()
        customSyntaxObserver = NotificationCenter.default.addObserver(forName: .typtopSyntaxChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { showCustomSyntax() }
        }
        format.addItem(withTitle: "Subscript", action: #selector(LiveTextView.formatSubscript(_:)), keyEquivalent: "-")
            .keyEquivalentModifierMask = [.command, .control]
        format.addItem(withTitle: "Superscript", action: #selector(LiveTextView.formatSuperscript(_:)), keyEquivalent: "=")
            .keyEquivalentModifierMask = [.command, .control]
        format.addItem(withTitle: "Code", action: #selector(LiveTextView.formatCode(_:)), keyEquivalent: "e")
        format.addItem(.separator())
        format.addItem(withTitle: "Link", action: #selector(LiveTextView.formatLink(_:)), keyEquivalent: "k")
        format.addItem(.separator())
        // Return starts a new paragraph; this starts a new line in the same one (a hard break).
        format.addItem(withTitle: "New Line in Paragraph", action: #selector(LiveTextView.insertLineBreakInParagraph(_:)), keyEquivalent: "\r")
        add(format, to: main)

        // View menu
        let view = NSMenu(title: "View")
        view.addItem(item("Formatted", #selector(AppDelegate.showFormattedMode(_:)), "1", target))
        view.addItem(item("Source", #selector(AppDelegate.showSourceMode(_:)), "2", target))
        view.addItem(item("Lock Editing", #selector(AppDelegate.toggleEditingLock(_:)), "3", target))
        view.addItem(.separator())
        let sidebar = view.addItem(withTitle: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        add(view, to: main)

        // Window menu
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        add(window, to: main)
        NSApp.windowsMenu = window

        return main
    }

    private static func item(_ title: String, _ action: Selector, _ key: String, _ target: AnyObject) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    private static func add(_ menu: NSMenu, titled title: String? = nil, to main: NSMenu) {
        let holder = NSMenuItem(title: title ?? menu.title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        main.addItem(holder)
    }
}
