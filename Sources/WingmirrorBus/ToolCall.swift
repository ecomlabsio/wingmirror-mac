import CryptoKit
import Foundation

/// Identity carried by a permission request or a tool completion, within one session.
/// The panel text is deliberately shorter than the input and cannot identify a call.
struct ToolCall: Equatable {
    let agent: String
    let helper: String?
    let tool: String
    let useID: String?
    private let prompt: String?
    private let cwd: String?
    private let input: SHA256.Digest?
    private let command: SHA256.Digest?

    private static func fingerprint(_ input: [String: Any]) -> SHA256.Digest? {
        guard let data = try? JSONSerialization.data(withJSONObject: input, options: .sortedKeys) else { return nil }
        return SHA256.hash(data: data)
    }

    init(agent: String, tool: String, helper: String?, input: [String: Any]?, event: [String: Any]) {
        func value(_ keys: String...) -> String? {
            keys.compactMap { event[$0] as? String }.first { !$0.isEmpty }
        }
        self.agent = agent
        self.tool = tool
        self.helper = helper
        useID = value("tool_use_id", "tool_call_id", "toolCallId", "call_id")
        prompt = value("prompt_id")
        cwd = value("cwd")
        // Compare argument boundaries, types and complete file contents without keeping
        // another copy of a potentially large file while the request waits.
        self.input = input.flatMap(Self.fingerprint)
        if var args = input, args["command"] != nil {
            // Some hooks add a timeout or description only when reporting a finish.
            if args["timeout"] == nil && args["description"] == nil {
                command = self.input
            } else {
                args.removeValue(forKey: "timeout")
                args.removeValue(forKey: "description")
                command = Self.fingerprint(args)
            }
        } else {
            command = nil
        }
    }

    func duplicates(_ other: ToolCall) -> Bool {
        (input != nil || useID != nil) && self == other
    }

    /// One tool finish can settle at most one request. When two callers sent the same
    /// input and the finish omits the helper name, neither is safe to clear by guesswork.
    func completed<T>(among candidates: [T], call: (T) -> ToolCall) -> T? {
        var possible = candidates.filter {
            let asked = call($0)
            guard agent == asked.agent, tool == asked.tool else { return false }
            if let helper, asked.helper != helper { return false }
            if let prompt, let other = asked.prompt, prompt != other { return false }
            if let useID, let other = asked.useID { return useID == other }
            if let cwd, let other = asked.cwd, cwd != other { return false }
            return (input != nil && input == asked.input) || (command != nil && command == asked.command)
        }
        if let useID, possible.contains(where: { call($0).useID == useID }) {
            possible = possible.filter { call($0).useID == useID }
        } else if let input, possible.contains(where: { call($0).input == input }) {
            possible = possible.filter { call($0).input == input }
        }
        return possible.count == 1 ? possible[0] : nil
    }
}
