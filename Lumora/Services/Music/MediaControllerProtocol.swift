import Combine
import Foundation

@MainActor
protocol MediaControllerProtocol: AnyObject {
    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> { get }
    func refresh()
    func restartStreaming()
    func togglePlayPause(displayedTime: TimeInterval?)
    func nextTrack()
    func previousTrack()
    func seekTo(_ time: TimeInterval)
    func openSourceApp()
}
