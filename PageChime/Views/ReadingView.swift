import SwiftUI

/// While reading: a dark, dimmed screen whose glow follows the scene, so the
/// phone can sit beside the book without lighting up the room.
struct ReadingView: View {
    let copy: Copy
    let state: ListeningState
    let isPaused: Bool
    /// The book page being read, if the book was photographed.
    let page: BookPage?
    var pageCount = 0
    let firedCueCount: Int
    let sceneIDs: [String]
    let lastSound: StoryEvent?
    /// What speech recognition has heard so far.
    var heard: String = ""
    /// Sounds set off but not (yet) heard, by sound ID.
    var soundStatus: [String: SoundStatus] = [:]
    /// What the reader should know right now.
    var notice: ReadingNotice?
    let onStop: () -> Void
    let onPauseToggle: () -> Void
    var onNextPage: () -> Void = {}
    var onPreviousPage: () -> Void = {}
    /// What's being read hasn't matched a page for a while.
    var isPageLost = false
    /// The page just turned to by following the reading.
    var autoTurnedTo: Int?
    var onPickPage: (Int) -> Void = { _ in }
    /// Reading a book known only by its cover, with guessed sounds.
    var isPrediction = false
    /// The reading language's name, when it has no keyword list yet: its
    /// sounds come from the photographed book or AI, never from keywords.
    var noKeywordsLanguage: String?
    /// The latest one-shot and what set it off, for "that's wrong".
    var lastPlayed: PlayedSound?
    /// Reading a book (a "wrong" is kept with it) or not.
    var isBook = false
    var alternatives: (PlayedSound) -> [String] = { _ in [] }
    var onMarkWrong: (PlayedSound, String?) -> Void = { _, _ in }

    @State private var wrongSound: PlayedSound?

    @AppStorage("dimWhileReading") private var dimWhileReading = true
    @AppStorage("showHeardWords") private var showHeardWords = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var dimmer = ScreenDimmer()
    @State private var drift = false
    @State private var ripple: CGFloat = 1

    private var mood: SceneMood { SceneMood(sceneIDs: sceneIDs) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            center
            Spacer()
            justPlayed
                .padding(.bottom, 18)
            progress
                .padding(.bottom, 30)
            controls
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // Swipe like turning the page: right to left for the next one.
        .gesture(
            DragGesture(minimumDistance: 40).onEnded { drag in
                guard page != nil, abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                if drag.translation.width < -60, canGoForward { onNextPage() }
                if drag.translation.width > 60, canGoBack { onPreviousPage() }
            }
        )
        // In the background the oversized glow can't widen the layout.
        .background {
            ZStack {
                Theme.deepNight
                glow
            }
            .ignoresSafeArea()
        }
        .onAppear {
            drift = true
            if dimWhileReading { dimmer.dim() }
        }
        .onDisappear { dimmer.restore() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, dimWhileReading { dimmer.dim() } else { dimmer.restore() }
        }
        .sheet(item: $wrongSound) { sound in
            WrongSoundView(
                copy: copy, sound: sound, candidates: alternatives(sound), isBook: isBook,
                onReplace: { onMarkWrong(sound, $0) }, onSilence: { onMarkWrong(sound, nil) }
            )
        }
        // Ripple when a sound is heard, not while it is still downloading.
        .onChange(of: playingSoundID) { _, id in
            guard id != nil else { return }
            ripple = 0.6
            withAnimation(.easeOut(duration: 1.6)) { ripple = 1 }
        }
    }

    // MARK: - Pieces

    private var glow: some View {
        ZStack {
            Circle()
                .fill(mood.primary)
                .frame(width: 560, height: 480)
                .blur(radius: 80)
                .opacity(0.55)
                .offset(x: drift ? -30 : 30, y: drift ? -60 : -20)
            Circle()
                .fill(mood.secondary)
                .frame(width: 320, height: 280)
                .blur(radius: 90)
                .opacity(0.4)
                .offset(x: drift ? 90 : 40, y: drift ? 170 : 230)
        }
        .animation(.easeInOut(duration: 9).repeatForever(autoreverses: true), value: drift)
        .animation(.easeInOut(duration: 2.5), value: sceneIDs)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var canGoBack: Bool { (page?.number ?? 1) > 1 }
    private var canGoForward: Bool { page.map { $0.number < pageCount } ?? false }

    private var topBar: some View {
        HStack(spacing: 12) {
            if page != nil {
                CircleIconButton(systemName: "chevron.left", label: String(localized: "Previous page"), action: onPreviousPage)
                    .opacity(canGoBack ? 1 : 0.3)
                    .disabled(!canGoBack)
            }
            if let page {
                // Tap to say which page you're on, when following goes wrong.
                Menu {
                    ForEach(1...max(pageCount, 1), id: \.self) { number in
                        Button(String(localized: "Page \(number)")) { onPickPage(number) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Page \(page.number) of \(pageCount)"))
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("pageNumber")
                        Text(followLine)
                            .font(.system(size: 12))
                            .foregroundStyle(isPageLost ? Theme.gold : Theme.faint)
                            .accessibilityIdentifier("pageFollow")
                    }
                }
                .accessibilityIdentifier("pagePicker")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Reading"))
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("pageNumber")
                    if isPrediction {
                        Text(String(localized: "Sounds guessed from the cover"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.gold)
                            .accessibilityIdentifier("predictionNote")
                    } else if let noKeywordsLanguage {
                        Text(String(localized: "No keyword list for \(noKeywordsLanguage) yet: sounds come from AI, a little late"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.faint)
                            .lineLimit(2)
                            .accessibilityIdentifier("noKeywordsNote")
                    }
                }
            }
            Spacer()
        }
        .frame(height: 44)
        .overlay(alignment: .bottom) {
            if let autoTurnedTo {
                Text(String(localized: "Turned to page \(autoTurnedTo)"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.surface, in: Capsule())
                    .offset(y: 34)
                    .transition(.opacity)
                    .accessibilityIdentifier("autoTurn")
            }
        }
        .animation(.easeInOut(duration: 0.3), value: autoTurnedTo)
    }

    private var followLine: String {
        isPageLost
            ? String(localized: "Lost the page · tap to pick it")
            : String(localized: "Following your reading")
    }

    @ViewBuilder
    private var center: some View {
        switch state {
        case .permissionRequired:
            message(
                icon: "mic.slash",
                text: String(localized: "PageChime needs the microphone and speech recognition to follow your reading."),
                action: (String(localized: "Open Settings"), {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
            )
        case .error(let error):
            message(icon: "exclamationmark.triangle", text: error, action: (String(localized: "Try again"), onPauseToggle))
        default:
            VStack(spacing: 18) {
                rings
                sceneLine
                if showHeardWords { heardLine }
                noticeLine
            }
        }
    }

    private var rings: some View {
        ZStack {
            Circle().stroke(Theme.text.opacity(0.10), lineWidth: 1)
            Circle().stroke(Theme.text.opacity(0.18), lineWidth: 1).padding(30)
            Circle().stroke(Theme.gold.opacity(0.55), lineWidth: 1.5).padding(60)
                .scaleEffect(ripple)
                .opacity(Double(ripple))
            VStack(spacing: 6) {
                Text(centerTitle)
                    .font(Theme.serif(28))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Theme.text.opacity(isShowingSilentSound ? 0.55 : 1))
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.4), value: centerTitle)
                Text(centerCaption)
                    .font(.system(size: 13))
                    .foregroundStyle(isShowingSilentSound ? Theme.gold : Theme.faint)
            }
            .padding(.horizontal, 70)
        }
        .frame(width: 280, height: 280)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("readingCenter")
    }

    /// The background sounds playing now, under the latest sound. Space is
    /// kept when there are none, so the rings don't jump.
    private var sceneLine: some View {
        let names = sceneIDs.prefix(3).map { id in
            soundStatus[id] == .downloading ? SoundName.scene(id) + String(localized: " (downloading)") : SoundName.scene(id)
        }.joined(separator: " · ")
        return HStack(spacing: 8) {
            Circle().fill(mood.dot).frame(width: 7, height: 7)
            Text(names)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text.opacity(0.85))
                .lineLimit(1)
        }
        .frame(height: 20)
        .opacity(names.isEmpty || isPaused ? 0 : 1)
        .animation(.easeInOut(duration: 0.6), value: names)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Background") + ": " + names)
        .accessibilityHidden(names.isEmpty || isPaused)
        .accessibilityIdentifier("sceneLine")
    }

    /// The last words heard, so the reader can tell a sound that wasn't
    /// matched (the words appear) from recognition that has stopped (they
    /// don't).
    private var heardLine: some View {
        let tail = String(heard.suffix(80))
        return Text(tail.isEmpty ? " " : tail)
            .font(.system(size: 13))
            .foregroundStyle(Theme.faint)
            .lineLimit(1)
            .truncationMode(.head)
            .frame(maxWidth: 300, minHeight: 18)
            .opacity(isPaused || state != .listening ? 0 : 1)
            .accessibilityLabel(String(localized: "Heard") + ": " + tail)
            .accessibilityHidden(tail.isEmpty || isPaused)
            .accessibilityIdentifier("heardLine")
    }

    /// What the app is doing about something the reader might wonder
    /// about (a silent sound, a stalled microphone, no connection), and what
    /// happens next. Space is kept so the rings don't jump.
    private var noticeLine: some View {
        let content = notice.map(noticeContent)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: content?.icon ?? "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.gold)
            Text(content?.text ?? " ")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text.opacity(0.85))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.text.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: 320, minHeight: 52)
        .opacity(content == nil || isPaused ? 0 : 1)
        .animation(.easeInOut(duration: 0.3), value: notice)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(content == nil || isPaused)
        .accessibilityIdentifier("noticeLine")
    }

    private func noticeContent(_ notice: ReadingNotice) -> (icon: String, text: String) {
        switch notice {
        case .offline:
            if page == nil, let noKeywordsLanguage {
                return ("wifi.slash", String(localized: "No internet: in \(noKeywordsLanguage) sounds come from AI, so they return once you're online."))
            }
            return ("wifi.slash", String(localized: "No internet: sounds on this phone still play, the rest return once you're online."))
        case .serviceTrouble:
            if noKeywordsLanguage != nil {
                return ("exclamationmark.icloud", String(localized: "The sound service isn't answering. Photographed pages still play; retrying."))
            }
            return ("exclamationmark.icloud", String(localized: "The sound service isn't answering. Keyword sounds still play; retrying."))
        case .dailyLimit:
            if noKeywordsLanguage != nil {
                return ("hourglass", String(localized: "Today's live analysis on this phone is used up. Photographed books still play; it's back tomorrow."))
            }
            return ("hourglass", String(localized: "Today's live analysis on this phone is used up. Keyword sounds and photographed books still play; it's back tomorrow."))
        case .planLimit(let until):
            let back = until.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.locale)) }
            if noKeywordsLanguage != nil {
                if let back {
                    return ("hourglass", String(localized: "This month's live analysis for your subscription is used up. Photographed books still play; it's back on \(back)."))
                }
                return ("hourglass", String(localized: "This month's live analysis for your subscription is used up. Photographed books still play; it's back next month."))
            }
            if let back {
                return ("hourglass", String(localized: "This month's live analysis for your subscription is used up. Keyword sounds and photographed books still play; it's back on \(back)."))
            }
            return ("hourglass", String(localized: "This month's live analysis for your subscription is used up. Keyword sounds and photographed books still play; it's back next month."))
        case .freeLimit(let perDay):
            if let perDay {
                return ("hourglass", String(localized: "Today's free live analysis without a book is used up (\(perDay) a day). Keyword sounds still play. Photograph just the cover next time for much better sounds; a subscription has no limit."))
            }
            return ("hourglass", String(localized: "Today's free live analysis without a book is used up. Keyword sounds still play. Photograph just the cover next time for much better sounds; a subscription has no limit."))
        case .listeningAgain:
            return ("arrow.clockwise", String(localized: "Recognition got stuck, restarting it. Just keep reading."))
        case .noSoundYet(let phrase):
            return ("sparkles", phrase.isEmpty
                ? String(localized: "No sound for this part yet. Noted for a future update.")
                : String(localized: "No sound for “\(phrase)” yet. Noted for a future update."))
        case .downloading(let soundID):
            return ("arrow.down.circle", String(localized: "First time for “\(SoundName.display(soundID))”: downloading, it plays as soon as it's here."))
        case .downloadedLate(let soundID):
            return ("checkmark.circle", String(localized: "“\(SoundName.display(soundID))” arrived a moment late. Saved, it plays right away next time."))
        case .downloadFailed(let soundID):
            return ("exclamationmark.triangle", String(localized: "Couldn't download “\(SoundName.display(soundID))”. Check the internet; it retries next time."))
        }
    }

    private var lastSoundStatus: SoundStatus {
        lastSound.flatMap { soundStatus[$0.soundID] } ?? .playing
    }

    /// The center names a sound that isn't being heard (yet).
    private var isShowingSilentSound: Bool {
        !isPaused && state == .listening && lastSound != nil && lastSoundStatus != .playing
    }

    private var playingSoundID: UUID? {
        lastSoundStatus == .playing ? lastSound?.id : nil
    }

    private var centerTitle: String {
        if isPaused { return String(localized: "Paused") }
        if state == .starting { return String(localized: "Starting…") }
        if let lastSound { return SoundName.display(lastSound.soundID) }
        return String(localized: "Listening…")
    }

    private var centerCaption: String {
        if isPaused { return String(localized: "Tap play to keep reading") }
        if lastSound != nil, state == .listening {
            switch lastSoundStatus {
            case .playing: return String(localized: "Last sound")
            case .downloading: return String(localized: "Downloading…")
            case .nextTime: return String(localized: "Plays next time")
            case .failed: return String(localized: "Not downloaded")
            }
        }
        return String(localized: "Start reading aloud")
    }

    /// The sound that just played, what set it off, and "wrong". Space is
    /// kept so the layout doesn't jump.
    private var justPlayed: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.2")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.gold)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Just played: \(lastPlayed.map { SoundName.display($0.soundID) } ?? "")"))
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let trigger = lastPlayed?.trigger, !trigger.isEmpty {
                    Text(String(localized: "At “\(trigger)”"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(String(localized: "Wrong")) {
                if let lastPlayed { wrongSound = lastPlayed }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.gold)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .overlay(Capsule().stroke(Theme.gold, lineWidth: 1))
            .contentShape(Capsule())
            .accessibilityLabel(String(localized: "That sound is wrong"))
            .accessibilityIdentifier("wrongButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surfaceLow.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(minHeight: 58)
        .opacity(lastPlayed == nil || isPaused ? 0 : 1)
        .disabled(lastPlayed == nil || isPaused)
        .accessibilityHidden(lastPlayed == nil || isPaused)
        .animation(.easeInOut(duration: 0.3), value: lastPlayed)
    }

    @ViewBuilder
    private var progress: some View {
        if let page, !page.isSettled {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Theme.gold)
                Text(String(localized: "This page's sounds are still getting ready…"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pageProgress")
        } else if let page, !page.cues.isEmpty {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(0..<min(page.cues.count, 10), id: \.self) { index in
                        Capsule()
                            .fill(index < firedCueCount ? Theme.gold : Theme.text.opacity(0.18))
                            .frame(width: 26, height: 5)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: firedCueCount)
                Text(String(localized: "\(firedCueCount) of \(page.cues.count) sounds on this page"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pageProgress")
        }
    }

    private var controls: some View {
        HStack(alignment: .bottom) {
            labeledButton(String(localized: "Stop"), width: 80) {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.text.opacity(0.9))
                        .frame(width: 52, height: 52)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .accessibilityLabel(String(localized: "Stop reading"))
            }
            Spacer()
            labeledButton(bigButtonLabel, width: 90) {
                Button(action: onPauseToggle) {
                    Image(systemName: needsRetry ? "arrow.clockwise" : isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.night)
                        .frame(width: 80, height: 80)
                        .background(Theme.text, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .disabled(state == .starting)
                .accessibilityLabel(bigButtonLabel)
            }
            Spacer()
            labeledButton(String(localized: "Next page"), width: 80) {
                Button(action: onNextPage) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                        .frame(width: 52, height: 52)
                        .background(Theme.gold.opacity(0.18), in: Circle())
                }
                .accessibilityLabel(String(localized: "Next page"))
            }
            .opacity(canGoForward ? 1 : 0)
            .disabled(!canGoForward)
        }
    }

    private func labeledButton<Content: View>(_ title: String, width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 8) {
            content()
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.faint)
                .accessibilityHidden(true)
        }
        .frame(width: width)
    }

    /// After an error or without permission, the big button tries again.
    private var needsRetry: Bool {
        if case .error = state { return true }
        return state == .permissionRequired
    }

    private var bigButtonLabel: String {
        needsRetry ? String(localized: "Try again") : isPaused ? String(localized: "Resume") : String(localized: "Pause")
    }

    private func message(icon: String, text: String, action: (String, () -> Void)?) -> some View {
        VStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(Theme.gold)
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(OutlineButtonStyle())
                    .frame(maxWidth: 220)
            }
        }
        .padding(.horizontal, 16)
    }
}

/// Colours for the glow, from the ambience that's playing.
struct SceneMood {
    let primary: Color
    let secondary: Color
    let dot: Color

    init(sceneIDs: [String]) {
        let ids = sceneIDs.joined(separator: " ")
        func has(_ words: String...) -> Bool { words.contains { ids.contains($0) } }
        if has("fire", "candle", "hearth") {
            (primary, secondary, dot) = (Color(hex: 0x8A3E16), Color(hex: 0xC9762E), Color(hex: 0xF2B45A))
        } else if has("sea", "ocean", "beach", "wave", "underwater", "lake") {
            (primary, secondary, dot) = (Color(hex: 0x0F5A7A), Color(hex: 0x1F8AA8), Color(hex: 0x7FD3E8))
        } else if has("rain", "storm", "thunder", "wind", "snow", "blizzard") {
            (primary, secondary, dot) = (Color(hex: 0x2E4A8A), Color(hex: 0x5A6FA8), Color(hex: 0x8FA6E0))
        } else if has("forest", "wood", "jungle", "garden", "meadow", "farm", "brook", "river", "stream") {
            (primary, secondary, dot) = (Color(hex: 0x1F5A48), Color(hex: 0x2F7A5E), Color(hex: 0x7FD1A6))
        } else if has("cave", "night", "castle", "space") {
            (primary, secondary, dot) = (Color(hex: 0x3A2E7A), Color(hex: 0x5A4AA8), Color(hex: 0xB1A6F0))
        } else {
            (primary, secondary, dot) = (Color(hex: 0x25336B), Color(hex: 0x3A4A86), Color(hex: 0xA7AEC8))
        }
    }
}

/// Lowers screen brightness while reading and puts it back afterwards.
@MainActor
final class ScreenDimmer {
    private var saved: CGFloat?
    private let level: CGFloat = 0.3

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    func dim() {
        guard saved == nil, let screen else { return }
        saved = screen.brightness
        if screen.brightness > level { screen.brightness = level }
    }

    func restore() {
        guard let saved, let screen else { return }
        screen.brightness = saved
        self.saved = nil
    }
}
