import AppKit
import MenoteCore

protocol MenuBarManagerDelegate: AnyObject {
    func menuBarDidRequestNewNote()
    func menuBarDidRequestQuit()
}

final class MenuBarManager {
    weak var delegate: MenuBarManagerDelegate?

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var popoverContent: ScratchpadViewController?
    private var isPopoverVisible = false

    var cardListProvider: (() -> [(id: UUID, title: String)])?
    var onSelectCard: ((UUID) -> Void)?

    deinit { Logger.shared.log("MenuBarManager deinit") }

    func setup(with contentController: ScratchpadViewController) {
        self.popoverContent = contentController

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let logoURL = Bundle.main.url(forResource: "logo", withExtension: "png"),
           let logo = NSImage(contentsOf: logoURL) {
            logo.size = NSSize(width: 18, height: 18)
            logo.isTemplate = false
            item.button?.image = logo
        } else {
            let icon = FeatherIcon.note.image(size: 18)
            icon.isTemplate = true
            item.button?.image = icon
        }
        item.button?.toolTip = "Menote"
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = contentController
        popover.animates = true
        self.popover = popover

        // Let the controller manipulate the popover for pin (stay-on-top) behavior.
        contentController.hostingPopover = popover

        statusItem = item
    }

    func teardown() {
        popover?.close()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        popover = nil
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    internal func togglePopover() {
        guard let popover = popover, let button = statusItem?.button else { return }

        if popover.isShown {
            if let view = popover.contentViewController?.view {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    view.animator().alphaValue = 0
                }, completionHandler: {
                    popover.close()
                    view.alphaValue = 1
                })
            } else {
                popover.close()
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            if let view = popover.contentViewController?.view {
                view.alphaValue = 0
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            if let view = popover.contentViewController?.view {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    view.animator().alphaValue = 1
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.popoverContent?.applyFocus(.editor)
            }
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "About Menote", action: #selector(aboutAction(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Menote", action: #selector(quitAction(_:)), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }

        if let event = NSApp.currentEvent, let button = statusItem?.button {
            NSMenu.popUpContextMenu(menu, with: event, for: button)
        }
    }

    @objc private func aboutAction(_ sender: NSMenuItem) {
        AboutWindowController.shared.showAbout()
    }

    @objc private func newNoteAction(_ sender: NSMenuItem) {
        if popover?.isShown == false { togglePopover() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.delegate?.menuBarDidRequestNewNote()
        }
    }
    @objc private func quitAction(_ sender: NSMenuItem) { delegate?.menuBarDidRequestQuit() }

    @objc private func checkForUpdates(_ sender: NSMenuItem) {
        Task { @MainActor in
            await self.performUpdateCheck()
        }
    }

    @MainActor
    private func performUpdateCheck() async {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let currentVersion = current.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let url = URL(string: "https://api.github.com/repos/rrohitmishraa/menote/releases/latest")!
            var req = URLRequest(url: url)
            req.setValue("MenoteUpdateCheck/1.0", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                showUpdateAlert(title: "Couldn’t check for updates", message: "GitHub did not return a valid response. Please try again later.")
                return
            }

            struct Asset: Decodable { let name: String; let browser_download_url: String }
            struct Release: Decodable { let tag_name: String; let html_url: String; let assets: [Asset] }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))

            if Self.isVersion(latest, newerThan: currentVersion) {
                let alert = NSAlert()
                alert.messageText = "Update available"
                alert.informativeText = "Menote \(latest) is available (you have \(currentVersion)).\n\nDo you want to download and install the update?"
                alert.addButton(withTitle: "Update")
                alert.addButton(withTitle: "Later")
                alert.addButton(withTitle: "View Release")
                let choice = alert.runModal()
                if choice == .alertFirstButtonReturn {
                    if let pkg = release.assets.first(where: { $0.name.lowercased().hasSuffix(".pkg") }) {
                        downloadAndOpenUpdate(from: pkg.browser_download_url, fileName: pkg.name)
                    } else {
                        NSWorkspace.shared.open(URL(string: release.html_url)!)
                    }
                } else if choice == .alertThirdButtonReturn {
                    NSWorkspace.shared.open(URL(string: release.html_url)!)
                }
            } else {
                showUpdateAlert(title: "You’re up to date", message: "Menote \(currentVersion) is the latest version.")
            }
        } catch {
            showUpdateAlert(title: "Couldn’t check for updates", message: error.localizedDescription)
        }
    }

    private func downloadAndOpenUpdate(from urlString: String, fileName: String) {
        guard let url = URL(string: urlString) else { return }
        Task { @MainActor in
            do {
                let (tempURL, _) = try await URLSession.shared.download(from: url)
                let dest = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(fileName)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tempURL, to: dest)
                NSWorkspace.shared.open(dest)
            } catch {
                showUpdateAlert(title: "Update download failed", message: error.localizedDescription)
            }
        }
    }

    private func showUpdateAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    private static func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}