import AVFoundation
import NotchpodCore
import ShazamKit

/// "What's playing?" (opt-in, Settings › Music): listens with the microphone for a few seconds and asks ShazamKit for
/// the song. ShazamKit turns the sound into a signature on the Mac and matches only that signature (Apple: audio is
/// not shared and signatures can't be turned back into audio). Notchpod itself still has no network access.
@MainActor final class SongRecognizer {
  private var session: SHManagedSession?
  private var timeout: Task<Void, Never>?
  static let listenLimit = 12.0   // seconds; the HIG asks to stop recording as soon as possible

  static var access: AppModel.Access {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: .allowed; case .denied, .restricted: .denied; default: .notAsked
    }
  }

  /// Asks for the microphone the first time (only here, when the user pressed the button), then listens.
  func start(_ update: @escaping @MainActor (SongRecognition) -> Void) {
    guard session == nil else { return }
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: listen(update)
    case .notDetermined:
      update(.listening)
      AVCaptureDevice.requestAccess(for: .audio) { ok in
        Task { @MainActor in ok ? self.listen(update) : update(.failed(SongRecognition.micOff)) }
      }
    default: update(.failed(SongRecognition.micOff))
    }
  }

  func cancel() { session?.cancel(); session = nil; timeout?.cancel(); timeout = nil }

  private func listen(_ update: @escaping @MainActor (SongRecognition) -> Void) {
    let s = SHManagedSession()
    session = s
    update(.listening)
    log.info("song recognition listening")
    timeout = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Self.listenLimit))
      guard !Task.isCancelled else { return }
      self?.session?.cancel()
    }
    Task { @MainActor [weak self] in
      let result = await s.result()
      guard let self, self.session === s else { return }
      self.cancel()
      switch result {
      case .match(let m):
        let item = m.mediaItems.first
        update(.found(title: item?.title ?? "Unknown song", artist: item?.artist ?? "", link: item?.appleMusicURL))
      case .noMatch: update(.failed(SongRecognition.noMatch))
      case .error(let e, _):
        let ns = e as NSError
        log.error("song recognition error \(ns.domain, privacy: .public) \(ns.code, privacy: .public)")
        update(.failed(SongRecognition.message(domain: ns.domain, code: ns.code)))
      }
    }
  }
}
