import CoreGraphics
import Foundation

/// Where the panel's web app and built-in widgets live inside the build.
public enum PanelResources {
    public static var webRoot: URL { folder("web") }
    public static var widgetsRoot: URL { folder("widgets") }

    /// Asked of the bundle by name, not built from `resourceURL`: where the copied `Resources`
    /// folder sits depends on what built the package. One build system puts it at the top of the
    /// bundle, where Foundation takes it for the bundle's own resources folder; the other puts it
    /// inside `Contents/Resources`. The lookup finds it in both.
    private static func folder(_ name: String) -> URL {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("Wingmirror_WingmirrorPanel.bundle")
        let bundle = packaged.flatMap { Bundle(url: $0) } ?? Bundle.module
        return bundle.url(forResource: name, withExtension: nil, subdirectory: "Resources")!
    }
}

/// What the placement decision needs to know about one attached screen.
public struct ScreenInfo: Equatable {
    public var name: String
    /// Full frame in global screen coordinates.
    public var frame: CGRect
    /// Frame minus the menu bar and Dock.
    public var visibleFrame: CGRect
    public var isMain: Bool
    /// What tells this display from every other, and stays the same when it is unplugged and
    /// plugged in again. Nil when macOS gives none, and then the display cannot be chosen.
    public var id: String?

    public init(name: String, frame: CGRect, visibleFrame: CGRect, isMain: Bool, id: String? = nil) {
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
        self.id = id
    }
}

/// Where the owner has said the panel goes: Panel On, in the menu.
public enum PanelChoice: Equatable {
    /// The Edge when one is attached, otherwise a window.
    case automatic
    /// The whole of one display, known by its identity. Its name is kept only to say which
    /// display is meant while it is not attached.
    case display(id: String, name: String)
    /// A window, even with the Edge attached.
    case window

    static let key = "panelOn"
    static let nameKey = "panelOnName"

    /// The choice as it was last kept. Anything that cannot be read is Automatic.
    public init(defaults: UserDefaults) {
        let kept = defaults.string(forKey: PanelChoice.key) ?? ""
        if kept == "window" {
            self = .window
        } else if kept.hasPrefix("display:"), kept.count > 8 {
            self = .display(id: String(kept.dropFirst(8)), name: defaults.string(forKey: PanelChoice.nameKey) ?? "the chosen display")
        } else {
            self = .automatic
        }
    }

    public func save(to defaults: UserDefaults) {
        switch self {
        case .automatic:
            defaults.removeObject(forKey: PanelChoice.key)
            defaults.removeObject(forKey: PanelChoice.nameKey)
        case .window:
            defaults.set("window", forKey: PanelChoice.key)
            defaults.removeObject(forKey: PanelChoice.nameKey)
        case .display(let id, let name):
            defaults.set("display:" + id, forKey: PanelChoice.key)
            defaults.set(name, forKey: PanelChoice.nameKey)
        }
    }
}

/// Where the panel goes, and the name of the chosen display when it was not there to be used.
public struct PanelDecision: Equatable {
    public var placement: PanelPlacement?
    /// The chosen display is not attached, so the panel is placed as Automatic would place it.
    public var missing: String?

    public init(placement: PanelPlacement?, missing: String? = nil) {
        self.placement = placement
        self.missing = missing
    }
}

public enum PanelPlacement: Equatable {
    /// Borderless, covering the whole of the Edge.
    case edge(screen: Int, frame: CGRect)
    /// An ordinary window on another screen, for when the Edge is not attached.
    case window(screen: Int, frame: CGRect)
    /// Borderless over a display that is not the Edge, inside its menu bar and Dock, and an
    /// ordinary window in every other way. Worked with the mouse.
    case display(screen: Int, frame: CGRect)

    public static let nativeSize = CGSize(width: 2560, height: 720)
    /// The least a window may be made: half size, below which the smallest lettering is hard to read.
    public static let minimumWindowSize = CGSize(width: 1280, height: 360)

    public static func isEdge(_ name: String) -> Bool {
        name.uppercased().contains("XENEON EDGE")
    }

    /// The Edge if one is attached and `preferWindow` is false; otherwise a 32:9 window on the main
    /// screen, at native size where it fits and scaled down where it does not. Nil with no screens.
    public static func choose(screens: [ScreenInfo], preferWindow: Bool = false) -> PanelPlacement? {
        if !preferWindow, let index = screens.firstIndex(where: { isEdge($0.name) }) {
            return .edge(screen: index, frame: screens[index].frame)
        }
        // Never fall back onto the Edge itself as an ordinary window unless it is the only screen.
        let candidates = screens.indices.filter { !isEdge(screens[$0].name) }
        guard let index = candidates.first(where: { screens[$0].isMain }) ?? candidates.first ?? screens.indices.first else { return nil }
        let area = screens[index].visibleFrame
        let scale = min(1, area.width / nativeSize.width, area.height / nativeSize.height)
        let size = CGSize(width: (nativeSize.width * scale).rounded(.down), height: (nativeSize.height * scale).rounded(.down))
        let origin = CGPoint(x: area.minX + ((area.width - size.width) / 2).rounded(.down), y: area.minY + ((area.height - size.height) / 2).rounded(.down))
        return .window(screen: index, frame: CGRect(origin: origin, size: size))
    }

    /// Where the panel goes for what the owner chose. `preferWindow`, which a run on a spare port
    /// always has, comes before the choice: such a run never covers a display. A chosen display
    /// that is the Edge is used as the Edge; any other is covered inside its menu bar and Dock;
    /// one that is not attached leaves the panel where Automatic puts it, and is named.
    public static func decide(screens: [ScreenInfo], choice: PanelChoice, preferWindow: Bool = false) -> PanelDecision {
        if preferWindow { return PanelDecision(placement: choose(screens: screens, preferWindow: true)) }
        switch choice {
        case .automatic:
            return PanelDecision(placement: choose(screens: screens))
        case .window:
            return PanelDecision(placement: choose(screens: screens, preferWindow: true))
        case .display(let id, let name):
            guard let index = screens.firstIndex(where: { $0.id == id }) else {
                return PanelDecision(placement: choose(screens: screens), missing: name)
            }
            if isEdge(screens[index].name) { return PanelDecision(placement: .edge(screen: index, frame: screens[index].frame)) }
            return PanelDecision(placement: .display(screen: index, frame: screens[index].visibleFrame))
        }
    }

    /// Whether choosing this would put the panel over the display the owner works on, which is
    /// asked about first. The Edge is not asked about: it is what the panel is for.
    public static func coversMain(_ choice: PanelChoice, screens: [ScreenInfo]) -> Bool {
        guard case .display(let id, _) = choice, let screen = screens.first(where: { $0.id == id }) else { return false }
        return screen.isMain && !isEdge(screen.name)
    }

    /// What each display is called in the menu, in the order given. The main display says so,
    /// and displays that would still read the same are numbered from the left.
    public static func titles(screens: [ScreenInfo]) -> [String] {
        var titles = screens.map { $0.isMain ? "\($0.name) (main display)" : $0.name }
        for title in Set(titles) {
            let same = titles.indices.filter { titles[$0] == title }.sorted { screens[$0].frame.minX < screens[$1].frame.minX }
            guard same.count > 1 else { continue }
            for (place, index) in same.enumerated() { titles[index] = "\(title) (\(place + 1) of \(same.count) from the left)" }
        }
        return titles
    }
}
