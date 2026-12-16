import Foundation

/// An optional, self-contained local skill. Never touch another skill or a modified copy.
public struct AssistantProgressSkill {
    public enum State { case available, installed, conflict, unavailable }
    public enum Problem: LocalizedError {
        case unavailable, conflict
        public var errorDescription: String? {
            switch self {
            case .unavailable: return "The progress skill is missing from this copy of Wingmirror."
            case .conflict: return "This skill folder already exists, was changed or uses a symbolic link. Review it in Finder."
            }
        }
    }

    private static let name = "wingmirror-progress"
    private let home: URL
    private var agents: URL { home.appendingPathComponent(".agents") }
    private var skills: URL { agents.appendingPathComponent("skills") }
    public var destination: URL { skills.appendingPathComponent(Self.name) }
    public var bundled: URL? {
        HookResources.bundle.url(forResource: Self.name, withExtension: nil, subdirectory: "Resources")
    }

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func state() -> State {
        guard let bundled else { return .unavailable }
        do {
            let manager = FileManager.default
            // Inspect each component before descending. A link to another skills library
            // must not turn a local install or removal into a change on a different Mac.
            for item in [agents, skills, destination] {
                guard try manager.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType == .typeDirectory else { return .conflict }
            }
            guard try Set(manager.contentsOfDirectory(atPath: destination.path)) == ["SKILL.md", "scripts"],
                  try manager.attributesOfItem(atPath: destination.appendingPathComponent("scripts").path)[.type] as? FileAttributeType == .typeDirectory,
                  try manager.contentsOfDirectory(atPath: destination.appendingPathComponent("scripts").path) == ["progress.sh"] else { return .conflict }
            for path in ["SKILL.md", "scripts/progress.sh"] {
                let copy = destination.appendingPathComponent(path)
                let attributes = try manager.attributesOfItem(atPath: copy.path)
                let original = try Data(contentsOf: bundled.appendingPathComponent(path))
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      attributes[.size] as? Int == original.count,
                      try Data(contentsOf: copy) == original else { return .conflict }
            }
            return .installed
        } catch CocoaError.fileReadNoSuchFile {
            return .available
        } catch {
            return .conflict
        }
    }

    public func install() throws {
        guard let bundled else { throw Problem.unavailable }
        guard state() == .available else { throw Problem.conflict }
        let manager = FileManager.default
        try manager.createDirectory(at: skills, withIntermediateDirectories: true)
        let temporary = skills.appendingPathComponent(".wingmirror-\(UUID().uuidString)")
        try manager.copyItem(at: bundled, to: temporary)
        defer { try? manager.removeItem(at: temporary) }
        try manager.moveItem(at: temporary, to: destination)
    }

    public func remove() throws {
        try remove { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }

    func remove(trash: (URL) throws -> Void) throws {
        guard state() == .installed else { throw Problem.conflict }
        try trash(destination)
    }
}
