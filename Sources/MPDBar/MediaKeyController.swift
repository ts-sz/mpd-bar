import Combine
import Foundation
import MediaPlayer
import MPDBarCore

/// Opt-in integration with macOS Now Playing and Apple keyboard media keys (F7 / F8 / F9).
/// Disabled by default so shared-room servers never hijack media keys from local music apps.
@MainActor
final class MediaKeyController {
    private weak var model: AppModel?
    private var isRegistered = false
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        model.$config
            .receive(on: RunLoop.main)
            .sink { [weak self] cfg in
                self?.setEnabled(cfg?.mediaKeysEnabled == true)
            }
            .store(in: &cancellables)

        model.$status
            .combineLatest(model.$stations)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateNowPlaying()
            }
            .store(in: &cancellables)
    }

    func tearDown() {
        setEnabled(false)
    }

    private func setEnabled(_ enabled: Bool) {
        if enabled == isRegistered {
            if enabled { updateNowPlaying() }
            return
        }
        let center = MPRemoteCommandCenter.shared()
        if enabled {
            isRegistered = true
            bind(center.togglePlayPauseCommand) { await $0.togglePlay() }
            bind(center.playCommand) { m in
                if !m.isPlaying { await m.togglePlay() }
            }
            bind(center.pauseCommand) { m in
                if m.isPlaying { await m.togglePlay() }
            }
            bind(center.stopCommand) { await $0.stop() }
            bind(center.nextTrackCommand) { await $0.step(1) }
            bind(center.previousTrackCommand) { await $0.step(-1) }
            updateNowPlaying()
        } else {
            isRegistered = false
            for cmd in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand,
                        center.stopCommand, center.nextTrackCommand, center.previousTrackCommand] {
                cmd.removeTarget(nil)
                cmd.isEnabled = false
            }
            let info = MPNowPlayingInfoCenter.default()
            info.nowPlayingInfo = nil
            info.playbackState = .unknown
        }
    }

    private func bind(_ command: MPRemoteCommand, action: @escaping @MainActor (AppModel) async -> Void) {
        command.removeTarget(nil)
        command.isEnabled = true
        command.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let m = self?.model else { return }
                await action(m)
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard isRegistered, let model else { return }
        let infoCenter = MPNowPlayingInfoCenter.default()
        guard model.config != nil else {
            infoCenter.nowPlayingInfo = nil
            infoCenter.playbackState = .stopped
            return
        }

        var dict: [String: Any] = [
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let stream = model.status.streamTitle, !stream.isEmpty, stream != model.headline {
            dict[MPMediaItemPropertyTitle] = stream
            dict[MPMediaItemPropertyArtist] = model.headline
        } else {
            dict[MPMediaItemPropertyTitle] = model.headline
            dict[MPMediaItemPropertyArtist] = "MPD Bar"
        }
        infoCenter.nowPlayingInfo = dict

        switch model.status.state {
        case .playing: infoCenter.playbackState = .playing
        case .paused: infoCenter.playbackState = .paused
        case .stopped: infoCenter.playbackState = .stopped
        }
    }
}
