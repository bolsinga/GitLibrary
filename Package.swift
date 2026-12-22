// swift-tools-version: 6.4

import PackageDescription

let applePlatforms: [Platform] = [.macOS, .macCatalyst, .iOS, .tvOS]

let package = Package(
  name: "GitLibrary",
  platforms: [.macOS(.v27), .iOS(.v27), .tvOS(.v27)],
  products: [.library(name: "GitLibrary", targets: ["GitLibrary"])],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.0"),
    .package(url: "https://github.com/apple/swift-system", from: "1.5.0"),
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
        "libgit2",
      ]),
    // libgit2 has no Package.swift, so this is one for it. `upstream` is a submodule of its repository,
    // and `platform` has what depends on the platform.
    .target(
      name: "libgit2",
      exclude: [
        "upstream/deps/llhttp/CMakeLists.txt",
        "upstream/deps/llhttp/LICENSE-MIT",
        "upstream/deps/xdiff/CMakeLists.txt",
        "upstream/src/libgit2/CMakeLists.txt",
        "upstream/src/libgit2/config.cmake.in",
        "upstream/src/libgit2/experimental.h.in",
        "upstream/src/libgit2/git2.rc",
        "upstream/src/util/CMakeLists.txt",
        "upstream/src/util/git2_features.h.in",
        // These are built by way of `platform`, or are for other platforms.
        "upstream/deps/xdiff/xpatience.c",
        "upstream/src/libgit2/indexer.c",
        "upstream/src/util/hash",
        "upstream/src/util/unix/process.c",
        "upstream/src/util/win32",
      ],
      sources: [
        "platform",
        "upstream/deps/llhttp",
        "upstream/deps/ntlmclient/ntlm.c",
        "upstream/deps/ntlmclient/unicode_builtin.c",
        "upstream/deps/ntlmclient/util.c",
        "upstream/deps/xdiff",
        "upstream/src/libgit2",
        "upstream/src/util",
      ],
      publicHeadersPath: "upstream/include",
      cSettings: [
        .headerSearchPath("platform"),
        .headerSearchPath("upstream/src/libgit2"),
        .headerSearchPath("upstream/src/util"),
        .headerSearchPath("upstream/src/util/hash"),
        .headerSearchPath("upstream/src/util/hash/rfc6234"),
        .headerSearchPath("upstream/src/util/hash/sha1dc"),
        .headerSearchPath("upstream/deps/llhttp"),
        .headerSearchPath("upstream/deps/ntlmclient"),
        .headerSearchPath("upstream/deps/xdiff"),
        .define("NTLM_STATIC", to: "1"),
        .define("UNICODE_BUILTIN", to: "1"),
        .define("CRYPT_COMMONCRYPTO", to: "", .when(platforms: applePlatforms)),
        .define("CRYPT_OPENSSL", to: "", .when(platforms: [.linux])),
        .define("CRYPT_OPENSSL_DYNAMIC", to: "", .when(platforms: [.linux])),
        .define("OPENSSL_API_COMPAT", to: "0x10100000L"),
        .define("_GNU_SOURCE", .when(platforms: [.linux])),
        // libgit2's own build does not have these either.
        .disableWarning("shorten-64-to-32"),
        .disableWarning("deprecated-declarations"),
      ],
      linkerSettings: [
        .linkedLibrary("z"),
        .linkedLibrary("iconv", .when(platforms: applePlatforms)),
        .linkedLibrary("dl", .when(platforms: [.linux])),
      ]),
    .testTarget(
      name: "GitLibraryTests",
      dependencies: ["GitLibrary", "libgit2"]),
  ]
)
