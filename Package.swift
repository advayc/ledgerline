// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Ledgerline",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LedgerCore", targets: ["LedgerCore"]),
        .executable(name: "ledger", targets: ["LedgerCLI"]),
        .executable(name: "Ledgerline", targets: ["Ledgerline"]),
    ],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")],
    targets: [
        .target(name: "LedgerCore", dependencies: ["ZIPFoundation"]),
        .executableTarget(name: "Ledgerline", dependencies: ["LedgerCore"]),
        .executableTarget(name: "LedgerCLI", dependencies: ["LedgerCore"]),
        .testTarget(name: "LedgerCoreTests", dependencies: ["LedgerCore", "ZIPFoundation"]),
    ],
    swiftLanguageModes: [.v5]
)
