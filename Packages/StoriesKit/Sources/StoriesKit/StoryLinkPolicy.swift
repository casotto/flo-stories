import Foundation

/// Which links from a story (bundled or downloaded from the stories server) may be
/// rendered as tappable. Stories come over the network, so their links are untrusted:
/// anything not allowed here is shown as plain text (inline) or hidden (Bandcamp link).
public enum StoryLinkPolicy {
  /// The album's "On Bandcamp" link: only `https` to `bandcamp.com` or a subdomain of it.
  public static func bandcampURL(_ string: String) -> URL? {
    guard let url = URL(string: string.trimmingCharacters(in: .whitespaces)),
      url.scheme?.lowercased() == "https",
      url.user == nil, url.password == nil,
      let host = url.host?.lowercased()
    else { return nil }
    guard host == "bandcamp.com" || host.hasSuffix(".bandcamp.com") else { return nil }
    return url
  }

  /// Inline Markdown links: `https:` (with a host) and `story:` only. Never http, tel:,
  /// mailto:, javascript:, data:, file: or custom app schemes.
  public static func isAllowedInline(_ url: URL) -> Bool {
    switch url.scheme?.lowercased() {
    case "https": return url.host.map { !$0.isEmpty } ?? false
    case "story": return true
    default: return false
    }
  }

  /// Removes every link the policy does not allow; the link text stays, as plain text.
  public static func sanitized(_ text: AttributedString) -> AttributedString {
    var result = text
    let blocked = text.runs.compactMap { run -> Range<AttributedString.Index>? in
      guard let url = run.link else { return nil }
      return isAllowedInline(url) ? nil : run.range
    }
    for range in blocked { result[range].link = nil }
    return result
  }

  /// Inline Markdown (as in paragraphs and album text) to an AttributedString with only
  /// allowed links. `[text](story:id)` links are kept as plain text until story-to-story
  /// navigation exists. Falls back to the source as plain text when it does not parse.
  public static func attributed(markdown: String) -> AttributedString {
    let source = StoryText.replacingStoryLinks(in: markdown)
    let parsed =
      (try? AttributedString(
        markdown: source,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(source)
    return sanitized(parsed)
  }
}
