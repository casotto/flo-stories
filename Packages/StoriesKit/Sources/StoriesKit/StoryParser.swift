import Foundation

/// Story file format (Markdown subset):
///
/// ```
/// ---
/// id: best-albums-2026
/// title: The Best Albums of 2026
/// dek: One line under the title.
/// date: 2026-12-13
/// links:
///   - https://example.com/source
///   - story:another-story
/// ---
/// Intro paragraph, may wrap over several lines and contain [links](story:other-id).
///
/// ## A heading
///
/// ::album{artist="Boards of Canada" title="Inferno" location="Scotland" bandcamp="https://…"}
/// Text about the album. Every paragraph up to the next heading or embed belongs to it.
///
/// ::track{artist="Boards of Canada" album="Inferno" title="Introit"}
/// ```
///
/// - Front matter is required and needs `id` and `title`. Values may be quoted with `"` or `'`.
///   `links` takes an indented `- item` list or an inline `[a, b]` list. Unknown keys are ignored.
/// - `#` to `######` lines are headings. Blank lines separate paragraphs; lines inside a
///   paragraph are joined with a space. Paragraph text is kept as inline Markdown.
/// - An embed is a whole line `::album{…}` or `::track{…}` with `key="value"` attributes
///   (`\"` and `\\` escape inside values). album needs `artist` and `title`; track needs
///   `artist` and `title`. Unknown attributes are ignored.
/// - Paragraphs after an album embed become the album's `text` (rendered under its card,
///   before the Bandcamp link), so the album, its cover and its words scroll as one block and
///   the album's id does not change when its text is edited.
/// - A line starting with `::` that is not a valid embed (unknown name, missing `}` or
///   unterminated quote, missing required attribute) is kept as ordinary paragraph text, so
///   the mistake shows in the reader instead of silently disappearing.
public enum StoryParser {
  public enum ParseError: Error, Equatable {
    case missingFrontMatter
    case missingField(String)
  }

  public static func parse(_ source: String) throws -> Story {
    let lines = source.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)

    let (meta, bodyStart) = try frontMatter(lines)
    guard let id = meta.scalars["id"], !id.isEmpty else { throw ParseError.missingField("id") }
    guard let title = meta.scalars["title"], !title.isEmpty else {
      throw ParseError.missingField("title")
    }
    return Story(
      id: id, title: title, dek: meta.scalars["dek"] ?? "",
      date: meta.scalars["date"].flatMap(parseDate), links: meta.lists["links"] ?? [],
      blocks: blocks(Array(lines[bodyStart...])))
  }

  // MARK: Front matter

  struct FrontMatter {
    var scalars: [String: String] = [:]
    var lists: [String: [String]] = [:]
  }

  static func frontMatter(_ lines: [String]) throws -> (FrontMatter, Int) {
    var i = 0
    while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
    guard i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) == "---" else {
      throw ParseError.missingFrontMatter
    }
    i += 1
    var meta = FrontMatter()
    var listKey: String?
    while i < lines.count {
      let line = lines[i]
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      i += 1
      if trimmed == "---" { return (meta, i) }
      if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
      if trimmed.hasPrefix("- ") {
        if let key = listKey {
          meta.lists[key, default: []].append(unquote(String(trimmed.dropFirst(2))))
        }
        continue
      }
      guard let colon = trimmed.firstIndex(of: ":") else { continue }
      let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      if value.isEmpty {
        listKey = key
        meta.lists[key] = meta.lists[key] ?? []
      } else if value.hasPrefix("["), value.hasSuffix("]") {
        listKey = nil
        meta.lists[key] = value.dropFirst().dropLast().split(separator: ",")
          .map { unquote($0.trimmingCharacters(in: .whitespaces)) }
          .filter { !$0.isEmpty }
      } else {
        listKey = nil
        meta.scalars[key] = unquote(value)
      }
    }
    throw ParseError.missingFrontMatter  // no closing ---
  }

  static func unquote(_ s: String) -> String {
    if s.count >= 2, let f = s.first, f == "\"" || f == "'", s.last == f {
      return String(s.dropFirst().dropLast())
    }
    return s
  }

  static func parseDate(_ s: String) -> Date? {
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  // MARK: Body

  static func blocks(_ lines: [String]) -> [StoryBlock] {
    var out: [StoryBlock] = []
    var para: [String] = []
    // An album whose text is still being collected.
    var album: (ref: StoryAlbumRef, paragraphs: [String])?

    func flushParagraph() {
      guard !para.isEmpty else { return }
      let text = para.joined(separator: " ")
      para = []
      if album != nil { album!.paragraphs.append(text) } else { out.append(.paragraph(text)) }
    }
    func flushAlbum() {
      guard let a = album else { return }
      album = nil
      out.append(
        .album(
          StoryAlbumRef(
            artist: a.ref.artist, title: a.ref.title, location: a.ref.location,
            bandcampURL: a.ref.bandcampURL, text: a.paragraphs.joined(separator: "\n\n"))))
    }

    for raw in lines {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.isEmpty {
        flushParagraph()
      } else if let heading = heading(line) {
        flushParagraph()
        flushAlbum()
        out.append(.heading(heading))
      } else if let embed = embed(line) {
        flushParagraph()
        flushAlbum()
        switch embed {
        case .album(let ref): album = (ref, [])
        default: out.append(embed)
        }
      } else {
        para.append(line)
      }
    }
    flushParagraph()
    flushAlbum()
    return out
  }

  static func heading(_ line: String) -> String? {
    let hashes = line.prefix(while: { $0 == "#" }).count
    guard (1...6).contains(hashes) else { return nil }
    let rest = line.dropFirst(hashes)
    guard rest.first == " " else { return nil }
    let text = rest.trimmingCharacters(in: .whitespaces)
    return text.isEmpty ? nil : text
  }

  /// Parses `::name{attrs}`. Nil for anything malformed or unknown.
  static func embed(_ line: String) -> StoryBlock? {
    guard line.hasPrefix("::"), let brace = line.firstIndex(of: "{"), line.hasSuffix("}") else {
      return nil
    }
    let name = line[line.index(line.startIndex, offsetBy: 2)..<brace]
    let body = line[line.index(after: brace)..<line.index(before: line.endIndex)]
    guard let attrs = attributes(String(body)) else { return nil }
    func req(_ k: String) -> String? {
      guard let v = attrs[k]?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
      return v
    }
    switch name {
    case "album":
      guard let artist = req("artist"), let title = req("title") else { return nil }
      return .album(
        StoryAlbumRef(
          artist: artist, title: title, location: attrs["location"] ?? "",
          bandcampURL: attrs["bandcamp"] ?? "", text: ""))
    case "track":
      guard let artist = req("artist"), let title = req("title") else { return nil }
      return .track(StoryTrackRef(artist: artist, album: attrs["album"] ?? "", title: title))
    default:
      return nil
    }
  }

  /// `key="value" key2="value 2"`; nil when a quote is unterminated or a pair is malformed.
  static func attributes(_ s: String) -> [String: String]? {
    var result: [String: String] = [:]
    var chars = Array(s)[...]
    func skipSpace() { while let c = chars.first, c.isWhitespace { chars = chars.dropFirst() } }
    skipSpace()
    while !chars.isEmpty {
      var key = ""
      while let c = chars.first, c.isLetter || c.isNumber || c == "-" || c == "_" {
        key.append(c)
        chars = chars.dropFirst()
      }
      guard !key.isEmpty, chars.first == "=" else { return nil }
      chars = chars.dropFirst()
      guard chars.first == "\"" else { return nil }
      chars = chars.dropFirst()
      var value = ""
      var closed = false
      while let c = chars.first {
        chars = chars.dropFirst()
        if c == "\\", let next = chars.first {
          value.append(next)
          chars = chars.dropFirst()
        } else if c == "\"" {
          closed = true
          break
        } else {
          value.append(c)
        }
      }
      guard closed else { return nil }
      result[key] = value
      skipSpace()
    }
    return result
  }
}

/// Inline helpers for paragraph and album text.
public enum StoryText {
  public static let scheme = "story:"

  public struct StoryLink: Hashable {
    public let text: String
    public let storyID: String
  }

  // [text](story:id) — text without brackets, id without spaces or parentheses.
  private static let pattern = try! NSRegularExpression(
    pattern: #"\[([^\]\n]*)\]\(story:([^)\s]*)\)"#)

  public static func storyLinks(in s: String) -> [StoryLink] {
    let ns = s as NSString
    return pattern.matches(in: s, range: NSRange(location: 0, length: ns.length)).map {
      StoryLink(text: ns.substring(with: $0.range(at: 1)), storyID: ns.substring(with: $0.range(at: 2)))
    }
  }

  /// Replaces each `[text](story:id)` with `text`; other Markdown is left alone.
  public static func replacingStoryLinks(in s: String) -> String {
    pattern.stringByReplacingMatches(
      in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "$1")
  }
}
