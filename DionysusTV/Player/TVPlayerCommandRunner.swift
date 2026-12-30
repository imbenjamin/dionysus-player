import Foundation

/// The only code that acts on `PlayerViewModel` for a press.
@MainActor
struct TVPlayerCommandRunner {
    let viewModel: PlayerViewModel
    let close: () -> Void
    let playNext: () -> Void
    /// A pick from the Episodes tab (#33): the host decides its version and
    /// plays it in place.
    var playEpisode: (String) -> Void = { _ in }

    func run(_ commands: [TVPlayerCommand]) {
        for command in commands {
            switch command {
            case .play: viewModel.play()
            case .pause: viewModel.pause()
            case .togglePlayPause: viewModel.togglePlayPause()
            case .seek(let time): viewModel.seek(to: time)
            case .seekExact(let time): viewModel.seek(to: time, exact: true)
            case .skipSegment(let id):
                if let segment = viewModel.mediaSegments.first(where: { $0.id == id }) {
                    viewModel.skipSegment(segment)
                }
            case .playNext: playNext()
            case .dismissNextUp: viewModel.dismissNextUp()
            case .selectAudio(let id): viewModel.selectAudioTrack(id: id)
            case .selectSubtitle(let id): viewModel.selectSubtitleTrack(id: id)
            case .stepAudioOffset(let steps): viewModel.audioOffset.step(by: steps)
            case .setAudioOffsetScope(let scope): viewModel.audioOffset.setScope(scope)
            case .resetAudioOffset: viewModel.audioOffset.resetToGlobal()
            case .setNightMode(let on): viewModel.nightMode.setOn(on)
            case .setNightAudio(let on): viewModel.nightMode.setNightAudio(on)
            case .stepVolume(let step):
                viewModel.nightMode.setVolumePercent(viewModel.nightMode.settings.volumePercent + step)
            case .setVolume(let percent): viewModel.nightMode.setVolumePercent(percent)
            case .stepBrightness(let step):
                viewModel.nightMode.setBrightnessPercent(viewModel.nightMode.settings.brightnessPercent + step)
            case .setBrightness(let percent): viewModel.nightMode.setBrightnessPercent(percent)
            case .selectEpisodeSeason(let index): viewModel.episodeList?.selectSeason(at: index)
            case .playEpisode(let id): playEpisode(id)
            case .retryEpisodes:
                let list = viewModel.episodeList
                Task { await list?.load() }
            case .close: close()
            }
        }
    }
}
