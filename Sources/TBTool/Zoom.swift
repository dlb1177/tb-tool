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

/// The space the zoomed content is laid out in: the view's size divided by the zoom.
private final class ZoomSpace: ObservableObject {
    @Published var size: CGSize?
    @Published var zoom: CGFloat = 1
}

/// Lays the content out in the zoom's space and scales it up or down to fill the view. The
/// scaling is SwiftUI's own, so that SwiftUI and the AppKit controls and grids inside it agree
/// about where everything is. (Scaling the hosting view from AppKit instead draws the same
/// picture, but SwiftUI then reads every click as if the page were not zoomed.)
private struct ZoomFrame: View {
    @ObservedObject var space: ZoomSpace
    let content: AnyView

    var body: some View {
        if let size = space.size {
            Color.clear.overlay(alignment: .topLeading) {
                content
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(space.zoom, anchor: .topLeading)
                    .frame(width: size.width * space.zoom, height: size.height * space.zoom, alignment: .topLeading)
            }
        } else {
            content
        }
    }
}

/// Holds SwiftUI content and shows it larger or smaller: the content is laid out in a space
/// that is the view's size divided by the zoom, then scaled to fill the view.
final class ZoomHost: NSView {
    private let host: NSHostingView<AnyView>
    private let space = ZoomSpace()
    private var observer: NSObjectProtocol?

    init(_ root: AnyView) {
        host = NSHostingView(rootView: AnyView(ZoomFrame(space: space, content: root)))
        host.sizingOptions = []
        super.init(frame: .zero)
        // Nothing of the content may show outside this view, whatever the zoom.
        clipsToBounds = true
        addSubview(host)
        observer = NotificationCenter.default.addObserver(forName: ZoomSetting.changed, object: nil, queue: .main) { [weak self] _ in
            self?.needsLayout = true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    func setRoot(_ root: AnyView) {
        host.rootView = AnyView(ZoomFrame(space: space, content: root))
    }

    override func layout() {
        super.layout()
        host.frame = bounds
        let zoom = CGFloat(ZoomSetting.shared.factor)
        // At 100% the content simply fills the view; otherwise it is told the size of its space.
        let wanted: CGSize? = abs(zoom - 1) < 0.0001 ? nil : CGSize(width: bounds.width / zoom, height: bounds.height / zoom)
        if space.zoom != zoom { space.zoom = zoom }
        if space.size != wanted { space.size = wanted }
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
        return CGSize(width: max(viewport.width, least.width), height: max(viewport.height, least.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}
