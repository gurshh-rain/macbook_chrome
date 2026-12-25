// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PadSlider",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "PadSliderKit"),
        .executableTarget(name: "PadSlider", dependencies: ["PadSliderKit"]),
        .executableTarget(name: "Checks", dependencies: ["PadSliderKit"]),
    ]
)
