// swift-tools-version: 6.0
import PackageDescription

// The optional parts of Scan4D: vendor SDKs, and features that only some builds should have.
// A build has none of them unless SCAN4D_WITH names them:
//
//   bundle exec fastlane beta with:meta          SCAN4D_WITH=meta xcodebuild ...
//   python3 scripts/optional_features.py xcode meta
//
// This package links what each one needs. The app's code for it sits behind `#if NAME`, set from
// the same variable in Config/Scan4D.xcconfig.
// Building with one: docs/BUILDING.md. Adding one: CONTRIBUTING.md, "Optional features".

struct Feature {
    var packages: [Package.Dependency] = []
    var products: [Target.Dependency] = []
}

// Same names as features.json: lowercase letters, digits and underscores, because each one in
// capitals is also a Swift flag.
let features: [String: Feature] = [
    // The exact version is pinned in the Xcode project, where Dependabot updates it. This range
    // only has to contain it.
    "meta": Feature(
        packages: [.package(url: "https://github.com/facebook/meta-wearables-dat-ios", "1.0.0"..<"2.0.0")],
        products: [
            .product(name: "MWDATCore", package: "meta-wearables-dat-ios"),
            .product(name: "MWDATCamera", package: "meta-wearables-dat-ios")
        ])
]

let names = Set((Context.environment["SCAN4D_WITH"] ?? "").split(separator: " ").map(String.init)).sorted()
let selected = names.map { name in
    guard let feature = features[name] else {
        // Stop: a misspelled name must not quietly build the app without the feature.
        fatalError("SCAN4D_WITH names \"\(name)\", which is not an optional feature. Known: "
            + features.keys.sorted().joined(separator: ", ") + ". Separate several with spaces.")
    }
    return feature
}

let package = Package(
    name: "OptionalFeatures",
    platforms: [.iOS(.v18)],
    products: [.library(name: "OptionalFeatures", targets: ["OptionalFeatures"])],
    dependencies: selected.flatMap(\.packages),
    targets: [.target(name: "OptionalFeatures", dependencies: selected.flatMap(\.products))]
)
