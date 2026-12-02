// Posts com.apple.Music.playerInfo like Music does (from an UNsandboxed process), so the energy check can measure
// Notchpod with a song "playing" (compact artwork + live bars) without starting Music or making a sound.
// Usage: xcrun swift scripts/probe/fake-music.swift [Playing|Paused]
import Foundation
let state = CommandLine.arguments.dropFirst().first ?? "Playing"
DistributedNotificationCenter.default().postNotificationName(.init("com.apple.Music.playerInfo"), object: nil,
  userInfo: ["Player State": state, "Name": "Energy Test", "Artist": "Notchpod", "Total Time": 214000], deliverImmediately: true)
RunLoop.current.run(until: Date().addingTimeInterval(0.3))
