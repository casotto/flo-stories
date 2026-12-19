import Testing

@testable import StoriesKit

@Suite struct LabelListTests {
  let labels: [(String, Int)] = [("Warp", 12), ("Rhino", 36), ("éditions Mego", 3), ("4AD", 12)]

  func names(_ q: String, _ order: LabelListOrder) -> [String] {
    LabelList.arrange(labels, query: q, order: order, name: \.0, albums: \.1).map(\.0)
  }

  @Test func mostAlbumsFirstTiesByName() {
    #expect(names("", .mostAlbums) == ["Rhino", "4AD", "Warp", "éditions Mego"])
  }

  @Test func nameOrderIgnoresCaseAndAccents() {
    #expect(names("", .name) == ["4AD", "éditions Mego", "Rhino", "Warp"])
  }

  @Test func searchIsAccentAndCaseInsensitive() {
    #expect(names("EDITIONS", .mostAlbums) == ["éditions Mego"])
    #expect(names(" wa ", .name) == ["Warp"])
    #expect(names("zzz", .name).isEmpty)
  }
}
