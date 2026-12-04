import AppKit
import SwiftUI

/// How much the app's content is magnified (View ▸ Zoom In / Zoom Out, ⌘+ and ⌘-). One setting
/// for the trial balances, reports and every other window; the sidebar, toolbar and menus stay
/// their own size.
final class ZoomSetting: ObservableObject {
    static let shared = ZoomSetting()
    static let key = "view.zoom"
    static let steps: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
    static let changed = Notification.Name("TBZoomChanged")

    @Published private(set) var factor: Double

    private init() {
        let saved = UserDefaults.standard.double(forKey: ZoomSetting.key)
        factor = saved >= 0.5 && saved <= 2.0 ? saved : 1.0
    }

    var percent: String { "\(Int((factor * 100).rounded()))%" }
    var canZoomIn: Bool { factor < (ZoomSetting.steps.last ?? 2) - 0.001 }
    var canZoomOut: Bool { factor > (ZoomSetting.steps.first ?? 0.5) + 0.001 }

    /// `remember` false changes the zoom for this run only (pictures for the manual).
    func set(_ value: Double, remember: Bool = true) {
        let clamped = min(max(value, 0.5), 2.0)
        guard abs(clamped - factor) > 0.0001 else { return }
        factor = clamped
        if remember {
            if abs(clamped - 1) < 0.0001 { UserDefaults.standard.removeObject(forKey: ZoomSetting.key) } else { UserDefaults.standard.set(clamped, forKey: ZoomSetting.key) }
        }
        NotificationCenter.default.post(name: ZoomSetting.changed, object: nil)
        AppModel.shared.status = "Zoom \(percent)"
    }

    func zoomIn() { set(ZoomSetting.steps.first { $0 > factor + 0.001 } ?? factor) }
    func zoomOut() { set(ZoomSetting.steps.last { $0 < factor - 0.001 } ?? factor) }
    func reset() { set(1) }

    /// ⌘= zooms in as well as ⌘+, so the Shift key isn't needed.
    static func installKeys() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command, event.charactersIgnoringModifiers == "=" {
                shared.zoomIn()
                return nil
            }
            return event
        }
    }
}

/// Holds SwiftUI content and shows it larger or smaller. AppKit does the scaling: the content
/// sits in a canvas whose coordinate system is scaled by the zoom (its bounds are its frame
/// divided by the zoom), so the content is laid out in the larger or smaller space and drawn,
/// sharp, to fill the view. AppKit's grids, fields, buttons and menus all follow the scale.
/// SwiftUI's own taps and gestures do not (they read a click as if the page were not zoomed);
/// `ZoomEvents` gives them the position they expect.
final class ZoomHost: NSView {
    private let canvas = ZoomCanvas()
    private let host: NSHostingView<AnyView>
    private var observer: NSObjectProtocol?

    init(_ root: AnyView) {
        host = NSHostingView(rootView: root)
        host.sizingOptions = []
        super.init(frame: .zero)
        // Nothing of the content may show outside this view, whatever the zoom.
        clipsToBounds = true
        canvas.clipsToBounds = true
        addSubview(canvas)
        canvas.addSubview(host)
        ZoomEvents.hosts.add(self)
        observer = NotificationCenter.default.addObserver(forName: ZoomSetting.changed, object: nil, queue: .main) { [weak self] _ in
            self?.needsLayout = true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    func setRoot(_ root: AnyView) {
        host.rootView = root
    }

    /// SwiftUI keeps a window's Tab order up to date only when its hosting view is the window's
    /// content. Here it is inside this view, so AppKit is asked to: otherwise fields that appear
    /// after the window opens (a journal entry's added lines) can't be tabbed to.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.autorecalculatesKeyViewLoop = true
    }

    override func layout() {
        super.layout()
        let zoom = CGFloat(ZoomSetting.shared.factor)
        canvas.frame = bounds
        // The canvas's own coordinates: the view's size divided by the zoom.
        let space = NSRect(x: 0, y: 0, width: bounds.width / zoom, height: bounds.height / zoom)
        if canvas.bounds != space { canvas.bounds = space }
        if host.frame != space { host.frame = space }
    }

    /// The top left of the zoomed area, in its window's coordinates.
    var topLeftInWindow: NSPoint {
        let box = convert(bounds, to: nil)
        return NSPoint(x: box.minX, y: box.maxY)
    }
}

/// The scaled coordinate system the zoomed content lives in. Flipped, as SwiftUI is, so the
/// content stays anchored at the top left as the zoom changes.
private final class ZoomCanvas: NSView {
    override var isFlipped: Bool { true }

    /// Which view a click at `point` (in the zoom host's coordinates) goes to. Every view inside
    /// SwiftUI's hosting view answers this correctly in a scaled coordinate system, but the
    /// hosting view's own answer does not: zoomed in, it misses everything beyond the unzoomed
    /// size of the page and picks the wrong view elsewhere. So when zoomed, the hosting view's
    /// own step is skipped and its children are asked directly, front to back.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let host = subviews.first, abs(ZoomSetting.shared.factor - 1) > 0.0001 else { return super.hitTest(point) }
        guard NSMouseInRect(point, frame, superview?.isFlipped ?? false) else { return nil }
        let inCanvas = convert(point, from: superview)
        guard !host.isHidden, NSMouseInRect(inCanvas, host.frame, isFlipped) else { return self }
        let inHost = host.convert(inCanvas, from: self)
        for child in host.subviews.reversed() where !child.isHidden {
            if let hit = child.hitTest(inHost) {
                // SwiftUI's containers can stop short too: an AppKit control inside one (a text
                // field) is found by its frame.
                return Self.control(in: hit, at: hit.convert(inHost, from: host)) ?? hit
            }
        }
        return host
    }

    /// The AppKit view under `point` (in `view`'s coordinates) inside SwiftUI's view `view`, if any.
    private static func control(in view: NSView, at point: NSPoint) -> NSView? {
        guard isContainer(view) else { return nil }
        for child in view.subviews.reversed() where !child.isHidden {
            let inChild = child.convert(point, from: view)
            if isContainer(child) {
                if let hit = control(in: child, at: inChild) { return hit }
            } else if NSMouseInRect(inChild, child.bounds, child.isFlipped), let hit = child.hitTest(child.convert(inChild, to: view)) {
                return hit
            }
        }
        return nil
    }

    /// One of SwiftUI's own views, not a control (SwiftUI's text fields and buttons are AppKit's).
    private static func isContainer(_ view: NSView) -> Bool {
        !(view is NSControl || view is NSText) && NSStringFromClass(type(of: view)).contains("SwiftUI")
    }
}

/// Mouse events for SwiftUI's own views in a zoomed area. SwiftUI reads where a click is as its
/// distance from the top left of the zoomed area in window points, without the zoom, so at 150%
/// a click a third of the way down lands half way down. A click (and the drag and release that
/// follow it) that goes to one of SwiftUI's views is handed to it at the position SwiftUI will
/// read correctly: that distance divided by the zoom. AppKit's own views (grids, text fields,
/// buttons, menus, scroll bars) follow the zoom already and get the event as it is.
enum ZoomEvents {
    static let hosts = NSHashTable<ZoomHost>.weakObjects()
    /// The SwiftUI view a press went to, so the drags and the release that follow go to it too.
    private static var pressed: NSView?
    private static var installed = false

    /// Called once when the app starts.
    static func install() {
        guard !installed,
              let original = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.sendEvent(_:))),
              let replacement = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.tb_zoomSendEvent(_:))) else { return }
        method_exchangeImplementations(original, replacement)
        installed = true
    }

    /// Where SwiftUI will read `location` (in `window`'s coordinates) correctly, if it is in a
    /// zoomed area; otherwise `location` as it is.
    static func swiftUILocation(_ location: NSPoint, in window: NSWindow?) -> NSPoint {
        let zoom = CGFloat(ZoomSetting.shared.factor)
        guard abs(zoom - 1) > 0.0001, let window, let host = host(at: location, in: window) else { return location }
        let o = host.topLeftInWindow
        return NSPoint(x: o.x + (location.x - o.x) / zoom, y: o.y - (o.y - location.y) / zoom)
    }

    private static func host(at location: NSPoint, in window: NSWindow) -> ZoomHost? {
        hosts.allObjects.first { $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.convert($0.bounds, to: nil).contains(location) }
    }

    /// Whether SwiftUI's own event handling takes a click on `view`, rather than an AppKit
    /// control's (which follows the zoom by itself).
    private static func isSwiftUIs(_ view: NSView) -> Bool {
        if view is NSControl || view is NSText || view is NSTableView || view is NSScroller || view is NSClipView { return false }
        // Rows of AppKit tables (SwiftUI's List and Table are AppKit tables) are the table's.
        var up = view.superview
        while let v = up { if v is NSTableView { return false }; if v is ZoomHost { break }; up = v.superview }
        return NSStringFromClass(type(of: view)).contains("SwiftUI")
    }

    private static func moved(_ event: NSEvent, to location: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: event.type, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                           windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
                           clickCount: event.clickCount, pressure: event.pressure)
    }

    /// Handles `event` if it is a SwiftUI view's in a zoomed area. Returns false to let the window send it as usual.
    static func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            pressed = nil
            guard abs(ZoomSetting.shared.factor - 1) > 0.0001, host(at: event.locationInWindow, in: window) != nil,
                  let frame = window.contentView?.superview,
                  let hit = frame.hitTest(frame.convert(event.locationInWindow, from: nil)),
                  hit.isDescendant(of: host(at: event.locationInWindow, in: window)!), isSwiftUIs(hit),
                  let fixed = moved(event, to: swiftUILocation(event.locationInWindow, in: window)) else { return false }
            if !window.isKeyWindow, window.canBecomeKey { window.makeKey() }
            if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                // The menu for what is under the pointer, shown at the pointer.
                // AppKit asks the view under the pointer, then the views it sits in.
                var view: NSView? = hit
                while let v = view, !(v is ZoomHost) {
                    if let menu = v.menu(for: fixed) {
                        NSMenu.popUpContextMenu(menu, with: event, for: v)
                        return true
                    }
                    view = v.superview
                }
            }
            pressed = hit
            switch event.type {
            case .leftMouseDown: hit.mouseDown(with: fixed)
            case .rightMouseDown: hit.rightMouseDown(with: fixed)
            default: hit.otherMouseDown(with: fixed)
            }
            return true
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard let target = pressed, let fixed = moved(event, to: swiftUILocation(event.locationInWindow, in: window)) else { return false }
            switch event.type {
            case .leftMouseDragged: target.mouseDragged(with: fixed)
            case .rightMouseDragged: target.rightMouseDragged(with: fixed)
            case .otherMouseDragged: target.otherMouseDragged(with: fixed)
            case .leftMouseUp: target.mouseUp(with: fixed); pressed = nil
            case .rightMouseUp: target.rightMouseUp(with: fixed); pressed = nil
            default: target.otherMouseUp(with: fixed); pressed = nil
            }
            return true
        default:
            return false
        }
    }
}

extension NSWindow {
    /// Swapped in for sendEvent(_:) by ZoomEvents.install(); calling it calls the original.
    @objc func tb_zoomSendEvent(_ event: NSEvent) {
        if ZoomEvents.handle(event, in: self) { return }
        tb_zoomSendEvent(event)
    }
}

/// The zoomed part of a SwiftUI window (the main window's detail side).
struct Zoomed<Content: View>: NSViewRepresentable {
    @ViewBuilder var content: () -> Content

    private var root: AnyView {
        AnyView(AnySize { content() }.environmentObject(AppModel.shared))
    }

    func makeNSView(context: Context) -> ZoomHost { ZoomHost(root) }

    func updateNSView(_ view: ZoomHost, context: Context) {
        view.setRoot(root)
    }
}

/// Lets a window be made any size. Content is laid out no smaller than it can be drawn without
/// being cut off; when the window is smaller than that (or zoomed in past it), it scrolls.
struct AnySize<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                FillOrScroll(viewport: geo.size) { content() }
            }
            .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
        }
    }
}

/// Gives its one child the whole viewport, or the child's smallest size where that is larger.
private struct FillOrScroll: Layout {
    var viewport: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return viewport }
        let least = child.sizeThatFits(.zero)
        // Some rows (a header full of buttons) can't shrink to what they report for nothing:
        // asked to fit the viewport they come out wider, and the page scrolls to show all of it.
        let fit = child.sizeThatFits(ProposedViewSize(width: viewport.width, height: viewport.height))
        return CGSize(width: max(viewport.width, least.width, fit.width), height: max(viewport.height, least.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}
