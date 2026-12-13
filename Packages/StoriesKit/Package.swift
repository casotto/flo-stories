// swift-tools-version:5.9
// StoriesKit: the platform-independent logic of Flo Stories (story model, format,
// library resolution, offline manifest, listening log, sync). Everything here must
// build and test on macOS with `swift test`; UI and flo-specific glue stay in the app.
import PackageDescription

let package = Package(
  name: "StoriesKit",
  platforms: [.iOS(.v16), .macOS(.v13)],
  products: [.library(name: "StoriesKit", targets: ["StoriesKit"])],
  targets: [
    .target(name: "StoriesKit", resources: [.copy("stories")]),
    .testTarget(name: "StoriesKitTests", dependencies: ["StoriesKit"]),
  ]
)
