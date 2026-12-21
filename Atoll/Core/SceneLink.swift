import Foundation

// Scenes travel as links: atoll://scene?c=<base64url of the theme file's JSON>.
// The website's Scene Lab writes the same format (web/src/lib/atoll/lab.ts).

public enum SceneLinkError: Error, Hashable, Sendable {
    case notASceneLink
    case unreadable
    case badID
    /// The plate fails 4.5:1 against Finder's white labels.
    case illegible(contrast: Double)
}

/// Theme ids become file names: lowercase letters, digits and dashes.
public func isValidThemeID(_ id: String) -> Bool {
    !id.isEmpty && id.count <= 48 && id.unicodeScalars.allSatisfy {
        ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
    }
}

public func decodeSceneLink(_ url: URL) -> Result<ThemeDefinition, SceneLinkError> {
    guard url.scheme?.lowercased() == "atoll", url.host?.lowercased() == "scene",
          let c = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "c" })?.value
    else { return .failure(.notASceneLink) }
    guard let data = base64URLDecode(c), let theme = try? JSONDecoder().decode(ThemeDefinition.self, from: data) else {
        return .failure(.unreadable)
    }
    guard isValidThemeID(theme.id) else { return .failure(.badID) }
    guard theme.isLegible else { return .failure(.illegible(contrast: theme.plateContrast)) }
    return .success(theme)
}

public func encodeSceneLink(_ theme: ThemeDefinition) -> URL? {
    guard let data = try? themeFileData(theme) else { return nil }
    return URL(string: "atoll://scene?c=\(base64URLEncode(data))")
}

/// The theme as a file in Atoll/Themes: sorted keys, two-space indent.
public func themeFileData(_ theme: ThemeDefinition) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(theme)
}

public func base64URLEncode(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

public func base64URLDecode(_ s: String) -> Data? {
    var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b.count % 4 != 0 { b += "=" }
    return Data(base64Encoded: b)
}
