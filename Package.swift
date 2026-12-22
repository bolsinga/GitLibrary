// swift-tools-version: 6.4

import PackageDescription

let package = Package(
  name: "GitLibrary",
  platforms: [.macOS(.v27), .iOS(.v27), .tvOS(.v27)],
  products: [.library(name: "GitLibrary", targets: ["GitLibrary"])],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.0"),
    .package(url: "https://github.com/apple/swift-system", from: "1.5.0"),
    // libgit2 itself has no Package.swift, and this is it with one.
    .package(url: "https://github.com/ibrahimcetin/libgit2.git", from: "1.9.2"),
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
        .product(name: "libgit2", package: "libgit2"),
      ]),
    .testTarget(
      name: "GitLibraryTests",
      dependencies: ["GitLibrary", .product(name: "libgit2", package: "libgit2")]),
  ]
)
