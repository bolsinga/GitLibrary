// swift-tools-version: 6.4

import PackageDescription

let package = Package(
  name: "GitLibrary",
  platforms: [.macOS(.v27), .iOS(.v27)],
  products: [.library(name: "GitLibrary", targets: ["GitLibrary"])],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.0"),
    .package(url: "https://github.com/apple/swift-system", from: "1.5.0"),
    .package(url: "https://github.com/ibrahimcetin/SwiftGitX.git", from: "0.1.7")
  ],
  targets: [
    .target(
      name: "GitLibrary",
      dependencies: [
        .product(
          name: "Subprocess", package: "swift-subprocess",
          condition: .when(platforms: [.macOS, .linux])),
        // Apple platforms use the System module from the SDK instead.
        .product(
          name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux])),
      ]),
    .testTarget(name: "GitLibraryTests", dependencies: ["GitLibrary"]),
  ]
)
