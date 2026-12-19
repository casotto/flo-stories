import Foundation
import Testing

@testable import StoriesKit

@Suite struct LibrarySortTests {
  struct A { let name: String; let played: String; let added: String }
  let albums = [
    A(name: "Zebra", played: "", added: "2026-12-10T10:00:00Z"),
    A(name: "alpha", played: "2026-12-01T08:00:00.123456789Z", added: "2025-01-01T00:00:00Z"),
    A(name: "Beta", played: "2026-12-17T21:30:00Z", added: "2024-06-01T00:00:00Z"),
    A(name: "Échos", played: "", added: ""),
    A(name: "Gamma", played: "", added: "2026-12-15T10:00:00Z"),
  ]
  func names(_ order: LibraryAlbumOrder) -> [String] {
    LibrarySort.sorted(albums, by: order) {
      LibrarySortKey(name: $0.name, playDate: $0.played, createdAt: $0.added)
    }.map(\.name)
  }

  @Test func lastPlayedPutsPlayedFirstThenNewestUploads() {
    #expect(names(.lastPlayed) == ["Beta", "alpha", "Gamma", "Zebra", "Échos"])
  }

  @Test func recentlyAddedIsNewestUploadFirst() {
    #expect(names(.recentlyAdded) == ["Gamma", "Zebra", "alpha", "Beta", "Échos"])
  }

  @Test func nameIgnoresCaseAndAccents() {
    #expect(names(.name) == ["alpha", "Beta", "Échos", "Gamma", "Zebra"])
  }

  @Test func tiesFallBackToName() {
    let same = [A(name: "b", played: "", added: ""), A(name: "a", played: "", added: "")]
    let out = LibrarySort.sorted(same, by: .lastPlayed) { LibrarySortKey(name: $0.name) }.map(\.name)
    #expect(out == ["a", "b"])
  }

  @Test(arguments: [
    "2026-12-18T09:15:02.123456789Z", "2026-12-18T09:15:02Z", "2026-12-18T10:15:02.1+01:00",
  ])
  func parsesNavidromeDates(_ raw: String) throws {
    let d = try #require(LibrarySort.parseDate(raw))
    #expect(abs(d.timeIntervalSince1970 - 1_797_585_302) < 1)
  }

  @Test(arguments: ["", "0001-01-01T00:00:00Z", "yesterday"])
  func emptyZeroOrJunkIsNil(_ raw: String) {
    #expect(LibrarySort.parseDate(raw) == nil)
  }

  @Test func storedOrderFallsBackToLastPlayed() {
    #expect(LibraryAlbumOrder(stored: nil) == .lastPlayed)
    #expect(LibraryAlbumOrder(stored: "bogus") == .lastPlayed)
    #expect(LibraryAlbumOrder(stored: "recentlyAdded") == .recentlyAdded)
  }
}
