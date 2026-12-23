import CryptoKit
import Foundation

// Skills over MCP (SEP-2640): a SKILL.md served as a resource. Clients without
// the extension reach the same text as a plain resource, a prompt or a tool.

public struct MCPSkill: Hashable, Sendable {
    public var name: String
    public var description: String
    public var markdown: String

    /// Reads a SKILL.md. Nil unless it opens with `name` and `description` on one line each.
    public init?(markdown: String) {
        let lines = markdown.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        var fields: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            fields[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // The listing must repeat every field, so refuse ones it wouldn't carry.
        guard fields.count == 2, let name = fields["name"], let description = fields["description"], !name.isEmpty, !description.isEmpty else { return nil }
        self.name = name
        self.description = description
        self.markdown = markdown
    }

    public var uri: String { "skill://\(name)/SKILL.md" }

    /// The guide without its frontmatter.
    public var body: String {
        let parts = markdown.components(separatedBy: "\n---\n")
        return parts.dropFirst().joined(separator: "\n---\n").trimmingCharacters(in: .newlines)
    }

    /// An entry of `skills/list`.
    var json: JSONValue {
        let bytes = Data(markdown.utf8)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return [
            "uri": .string(uri),
            "frontmatter": ["name": .string(name), "description": .string(description)],
            "resources": [["uri": .string(uri), "digest": .string("sha256:" + digest), "size": .number(Double(bytes.count))]],
        ]
    }

    /// An entry of `resources/list`.
    var resourceJSON: JSONValue {
        ["uri": .string(uri), "name": .string(name), "description": .string(description), "mimeType": "text/markdown"]
    }

    var promptJSON: JSONValue {
        [
            "name": .string(name), "description": .string(description),
            "arguments": [["name": "idea", "description": "The place, mood or colours to design.", "required": false]],
        ]
    }

    func prompt(idea: String?) -> JSONValue {
        let idea = idea?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ask = idea.isEmpty ? "Design a new Atoll scene of your choice." : "Design a new Atoll scene: \(idea)"
        return [
            "description": .string(description),
            "messages": [["role": "user", "content": ["type": "text", "text": .string("\(ask)\n\nFollow this guide.\n\n\(body)")]]],
        ]
    }
}
