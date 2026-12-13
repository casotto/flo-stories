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

  /// Inline Markdown links stay tappable only for `https:` with a host. Everything else
  /// (http, tel:, mailto:, javascript:, data:, file:, custom app schemes, and `story:`
  /// in any spelling) becomes plain text: a `story:` URL handed to the system would open
  /// whatever other app registers that scheme. Story-to-story navigation, when it
  /// exists, must be handled in-app (see `systemMayOpen`).
  public static func isAllowedInline(_ url: URL) -> Bool { systemMayOpen(url) }

  /// The only URLs from story content that may reach the system URL opener: https with
  /// a host, no user info. The reader's `openURL` handler uses this as a second line of
  /// defence for anything that slipped past `sanitized` (and for the Bandcamp link).
  public static func systemMayOpen(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
      let host = url.host, !host.isEmpty
    else { return false }
    return true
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
  /// https links. `[text](story:id)` links are plain text until story-to-story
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
