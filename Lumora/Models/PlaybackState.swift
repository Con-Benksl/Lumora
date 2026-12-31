import Foundation

nonisolated struct PlaybackState: Equatable, Sendable {
    var bundleIdentifier: String? = nil
    var isPlaying: Bool = false
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var playbackRate: Double = 1
    var lastUpdated: Date = .distantPast
    var artworkData: Data? = nil

    var hasDisplayableContent: Bool {
        title.contains { !$0.isWhitespace } || artist.contains { !$0.isWhitespace }
    }
}
