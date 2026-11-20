import Foundation

/// What happened to a sound that wasn't on the device when it was asked for,
/// so the reader can be told why it was silent.
struct SoundDownload: Equatable {
    enum Phase: Equatable {
        /// Downloading; it plays when it arrives, if still in time.
        case started
        /// Arrived in time and is playing.
        case played
        /// Arrived after its moment passed; it's on the device now and plays
        /// instantly next time.
        case tooLate
        /// Couldn't be downloaded (no internet?); tried again next time.
        case failed
        /// Arrived after the scene moved on (background sounds).
        case notNeeded
    }

    let soundID: String
    let phase: Phase
}

protocol SoundEffectPlaying: AnyObject {
    /// Plays a one-shot sound, or adds an ambience bed for ambience sounds.
    func play(event: StoryEvent)
    /// Makes these the only ambience beds, crossfading from the current ones.
    func setAmbience(_ events: [StoryEvent])
    /// Called while the reader is speaking, so ambience can duck under the voice.
    func noteSpeechActivity()
    func stopAll()
    func setVolume(_ volume: Float)
    /// Reports, on the main thread, sounds that had to be downloaded first.
    /// `.started` is reported during the `play` or `setAmbience` call.
    var onDownload: ((SoundDownload) -> Void)? { get set }
}
