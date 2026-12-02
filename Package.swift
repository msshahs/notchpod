// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Notchpod",
  platforms: [.macOS(.v26)],
  targets: [
    // Geometry, hover/gesture/self-heal state machines, wing building, event parsing. No AppKit/SwiftUI.
    .target(name: "NotchpodCore"),
    // Thin LSUIElement app: notch panel, SwiftUI morph, event sources.
    .executableTarget(name: "Notchpod", dependencies: ["NotchpodCore"]),
    // The sandboxed helper agents' hooks run (Contents/Helpers/notchpod-agent). Its Info.plist is embedded so the
    // sandbox can give it its own identity (app.notchpod.agent).
    .executableTarget(name: "notchpod-agent", dependencies: ["NotchpodCore"],
                      linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                                     "-Xlinker", Context.packageDirectory + "/Resources/agent-Info.plist"])]),
    .testTarget(name: "NotchpodCoreTests", dependencies: ["NotchpodCore"]),
  ]
)
