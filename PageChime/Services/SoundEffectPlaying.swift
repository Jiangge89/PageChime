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

/// How long background sounds play.
enum AmbienceTime {
    /// They set the scene, then make room for the story: they fade out after
    /// this long, unless the book's plan gives another time.
    static let usual: TimeInterval = 30
    /// The most a plan can ask for (as on the server).
    static let longest: TimeInterval = 120
    /// In a story that stays in the rain, every mention would otherwise start
    /// the rain again, so one that has played rests this long first.
    static let rest: TimeInterval = 60

    /// A page whose plan asks for more than the usual time is about that
    /// weather or place: its sound carries on, or comes back, for it.
    static func insists(_ seconds: TimeInterval?) -> Bool { (seconds ?? 0) > usual }
}

protocol SoundEffectPlaying: AnyObject {
    /// Plays a one-shot sound, or adds an ambience bed for ambience sounds.
    func play(event: StoryEvent)
    /// Makes these the only ambience beds, crossfading from the current ones.
    /// Each plays for its time and fades out. One already playing isn't
    /// extended, unless the event asks for more than the usual time.
    func setAmbience(_ events: [StoryEvent])
    /// Called while the reader is speaking, so ambience can duck under the voice.
    func noteSpeechActivity()
    func stopAll()
    func setVolume(_ volume: Float)
    /// Reports, on the main thread, sounds that had to be downloaded first.
    /// `.started` is reported during the `play` or `setAmbience` call.
    var onDownload: ((SoundDownload) -> Void)? { get set }
    /// Reports, on the main thread, a background sound fading out because its time is up.
    var onAmbienceEnded: ((String) -> Void)? { get set }
}
