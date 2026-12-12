#if os(macOS)
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Renders the app's own main window to PNG files and quits, for screenshots and
/// visual review without granting Screen Recording or Accessibility access to any
/// other process: an app may always draw its own views into a bitmap.
///
/// Requested through the environment, and honored only together with an isolated
/// store (`ROMANESCO_UI_TEST_STORE_ID`), so it can never take over the real library:
///
///     ROMANESCO_SNAPSHOT=planning,recipes,shopping,recipe  (recipe: the first recipe's detail)
///     ROMANESCO_SNAPSHOT_APPEARANCE=light,dark   (default: light)
///     ROMANESCO_SNAPSHOT_SIZE=1180x760           (window content size in points)
///     ROMANESCO_SNAPSHOT_PLANNER_POSE=select|drag|paste
///         (planner: a selected meal, a drag in progress, or ⌘C/⌘V through the menu
///          with focus in the sidebar; paste writes its findings to Snapshots/notes.txt)
///
/// Files are written to `Application Support/Romanesco/Snapshots/<screen>-<appearance>.png`
/// inside the app's container. `Scripts/showcase-mac.sh --snapshot` drives this.
@MainActor
final class MacSnapshotDriver: ObservableObject {
    static let shared = MacSnapshotDriver()

    /// The sidebar destination the root view should show (its raw value).
    @Published private(set) var destination: String?
    /// Overrides the saved appearance preference while a snapshot is taken.
    @Published private(set) var colorScheme: ColorScheme?
    /// Poses the planner in a state a pointer would otherwise be needed for.
    private(set) var plannerPose: String?
    /// For `edit-<section>` poses, the recipe section to show open.
    var editSectionPose: MacRecipeSection? {
        switch plannerPose {
        case "edit-title": .title
        case "edit-facts": .facts
        case "edit-ingredients": .ingredients
        case "edit-directions": .directions
        case "edit-notes": .notes
        default: nil
        }
    }

    private struct Request {
        var screens: [String]
        var appearances: [ColorScheme]
        var size: CGSize
    }

    private let request: Request?
    private var hasRun = false

    private init() {
        let environment = ProcessInfo.processInfo.environment
        let store = environment["ROMANESCO_UI_TEST_STORE_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let screens = Self.list(environment["ROMANESCO_SNAPSHOT"])
        guard !store.isEmpty, !screens.isEmpty else { request = nil; return }
        let appearances = Self.list(environment["ROMANESCO_SNAPSHOT_APPEARANCE"]).compactMap { name -> ColorScheme? in
            switch name { case "light": .light; case "dark": .dark; default: nil }
        }
        let size = environment["ROMANESCO_SNAPSHOT_SIZE"].flatMap { value -> CGSize? in
            let parts = value.lowercased().split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2, parts.allSatisfy({ $0 >= 400 && $0 <= 4_000 }) else { return nil }
            return CGSize(width: parts[0], height: parts[1])
        } ?? CGSize(width: 1_180, height: 760)
        request = Request(screens: screens, appearances: appearances.isEmpty ? [.light] : appearances, size: size)
        destination = screens.first
        colorScheme = request?.appearances.first
        plannerPose = environment["ROMANESCO_SNAPSHOT_PLANNER_POSE"]?.lowercased()
    }

    /// Clicks inside the app's own main window, at a point measured from its top-left corner.
    /// An app may always send events to its own windows, so this needs no permission.
    func click(atTopLeft point: CGPoint) async {
        guard request != nil, let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        let location = CGPoint(x: point.x, y: window.frame.height - point.y)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        // A mouse-down may start AppKit's tracking loop, which waits for the mouse-up on the
        // event queue; queue it first so the loop ends.
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// Presses a ⌘ shortcut through the main menu, as the keyboard does. Returns whether a
    /// menu item took it (false when the item is missing or disabled).
    func pressCommand(_ key: String) -> Bool {
        guard request != nil, let window = NSApp.keyWindow,
              let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
              ) else { return false }
        return NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
    }

    private(set) var poseStarted = false
    func beginPose() -> Bool {
        guard !poseStarted else { return false }
        poseStarted = true
        return true
    }

    var firstResponderName: String {
        NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
    }

    /// Appends a line to `Snapshots/notes.txt`, for checks a picture cannot show.
    func note(_ line: String) {
        guard request != nil,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = support.appending(path: "Romanesco/Snapshots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "notes.txt")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile(); handle.write(data); try? handle.close()
        } else {
            try? data.write(to: file)
        }
    }

    private static func list(_ value: String?) -> [String] {
        (value ?? "").lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    func runIfRequested(_ model: AppModel) async {
        guard let request, !hasRun else { return }
        hasRun = true
        while model.isStarting {
            try? await Task.sleep(for: .milliseconds(200))
        }
        do {
            let directory = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appendingPathComponent("Romanesco/Snapshots", isDirectory: true)
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for appearance in request.appearances {
                colorScheme = appearance
                NSApp.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
                for screen in request.screens {
                    destination = screen
                    guard let window = mainWindow() else { continue }
                    window.setContentSize(request.size)
                    // Let navigation, layout and photo loading settle.
                    // A planner pose needs time for its scripted clicks before the picture.
                    try? await Task.sleep(for: .seconds(plannerPose == nil ? 2 : 7))
                    if plannerPose == "listfocus", screen.hasPrefix("recipe") {
                        // Click the first library row so the list shows its focused (blue) selection.
                        NSApp.activate()
                        window.makeKeyAndOrderFront(nil)
                        await click(atTopLeft: CGPoint(x: 300, y: 80))
                        try? await Task.sleep(for: .seconds(1))
                    }
                    let name = "\(screen)-\(appearance == .dark ? "dark" : "light").png"
                    let image = await capture(window) ?? render(window)
                    try image.flatMap { opaque($0, appearance: appearance) ?? $0 }?
                        .write(to: directory.appendingPathComponent(name), options: .atomic)
                }
            }
        } catch {
            FileHandle.standardError.write(Data("Snapshot failed: \(error)\n".utf8))
        }
        NSApp.terminate(nil)
    }

    private func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.contentView != nil }
    }

    /// Captures the window as the window server composites it, including materials and
    /// selection highlights. Content of the app's own process needs no screen-capture consent.
    private func capture(_ window: NSWindow) async -> Data? {
        do {
            let content = try await SCShareableContent.currentProcess
            guard let shareable = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                return nil
            }
            let configuration = SCStreamConfiguration()
            let scale = window.backingScaleFactor
            configuration.width = Int(shareable.frame.width * scale)
            configuration.height = Int(shareable.frame.height * scale)
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: shareable),
                configuration: configuration
            )
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        } catch {
            FileHandle.standardError.write(Data("Window capture unavailable, drawing instead: \(error)\n".utf8))
            return nil
        }
    }

    /// App Store Connect rejects screenshots with an alpha channel. The window's rounded
    /// corners are transparent, so fill them with the canvas color of the captured appearance.
    private func opaque(_ png: Data, appearance: ColorScheme) -> Data? {
        guard let image = NSBitmapImageRep(data: png)?.cgImage,
              let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        var fill = CGColor(gray: 1, alpha: 1)
        NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            fill = NSColor(RomanescoTheme.canvas).cgColor
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(fill)
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let flattened = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: flattened).representation(using: .png, properties: [:])
    }

    /// Fallback: draws the window's view hierarchy, including the title bar and toolbar.
    /// System materials such as the sidebar selection are not drawn faithfully.
    private func render(_ window: NSWindow) -> Data? {
        guard let content = window.contentView else { return nil }
        let view = content.superview ?? content
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }
}
#endif
