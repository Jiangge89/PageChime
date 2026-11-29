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
                CircleIconButton(systemName: "chevron.left", label: copy("Previous page", "上一页"), action: onPreviousPage)
                    .opacity(canGoBack ? 1 : 0.3)
                    .disabled(!canGoBack)
            }
            if let page {
                // Tap to say which page you're on, when following goes wrong.
                Menu {
                    ForEach(1...max(pageCount, 1), id: \.self) { number in
                        Button(copy("Page \(number)", "第 \(number) 页")) { onPickPage(number) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(copy("Page \(page.number) of \(pageCount)", "第 \(page.number) / \(pageCount) 页"))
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
                    Text(copy("Reading", "朗读中"))
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("pageNumber")
                    if isPrediction {
                        Text(copy("Sounds guessed from the cover", "按封面推测的音效"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.gold)
                            .accessibilityIdentifier("predictionNote")
                    }
                }
            }
            Spacer()
        }
        .frame(height: 44)
        .overlay(alignment: .bottom) {
            if let autoTurnedTo {
                Text(copy("Turned to page \(autoTurnedTo)", "翻到第 \(autoTurnedTo) 页了"))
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
            ? copy("Lost the page · tap to pick it", "没跟上页码 · 点这里选")
            : copy("Following your reading", "自动跟页")
    }

    @ViewBuilder
    private var center: some View {
        switch state {
        case .permissionRequired:
            message(
                icon: "mic.slash",
                text: copy("PageChime needs the microphone and speech recognition to follow your reading.",
                           "PageChime 需要麦克风和语音识别权限，才能跟上你的朗读。"),
                action: (copy("Open Settings", "打开设置"), {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
            )
        case .error(let error):
            message(icon: "exclamationmark.triangle", text: error, action: nil)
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
            soundStatus[id] == .downloading ? SoundName.scene(id) + copy(" (downloading)", "（下载中）") : SoundName.scene(id)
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
        .accessibilityLabel(copy("Background", "背景声") + ": " + names)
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
            .accessibilityLabel(copy("Heard", "听到") + ": " + tail)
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
            return ("wifi.slash", copy(
                "No internet: sounds on this phone still play, the rest return once you're online.",
                "没有网络。手机里已有的音效照常播放，其他的联网后自动恢复。"))
        case .serviceTrouble:
            return ("exclamationmark.icloud", copy(
                "The sound service isn't answering. Keyword sounds still play; retrying.",
                "音效服务暂时没有响应。关键词音效照常播放，会自动重试。"))
        case .dailyLimit:
            return ("hourglass", copy(
                "Today's live analysis on this phone is used up. Keyword sounds and photographed books still play; it's back tomorrow.",
                "这台手机今天的实时分析已经用完了。关键词音效和拍过的书照常响，明天恢复。"))
        case .freeLimit(let perDay):
            let count = perDay.map { " (\($0) a day)" } ?? ""
            let countZh = perDay.map { "（每天 \($0) 遍）" } ?? ""
            return ("hourglass", copy(
                "Today's free live analysis without a book is used up\(count). Keyword sounds still play. Photograph just the cover next time for much better sounds; a subscription has no limit.",
                "今天不拍书直接读的免费实时分析用完了\(countZh)，现在只按关键词响。下次拍一下封面，效果会好很多；订阅不限次数。"))
        case .listeningAgain:
            return ("arrow.clockwise", copy(
                "Recognition got stuck, restarting it. Just keep reading.",
                "语音识别卡住了，正在重新开始，继续读就好。"))
        case .noSoundYet(let phrase):
            return ("sparkles", phrase.isEmpty
                ? copy("No sound for this part yet. Noted for a future update.",
                       "这一段还没有合适的音效，已经记下，以后会补上。")
                : copy("No sound for “\(phrase)” yet. Noted for a future update.",
                       "“\(phrase)”还没有音效，已经记下，以后会补上。"))
        case .downloading(let soundID):
            return ("arrow.down.circle", copy(
                "First time for “\(SoundName.display(soundID))”: downloading, it plays as soon as it's here.",
                "第一次用到“\(SoundName.display(soundID))”，正在下载，下好马上播放。"))
        case .downloadedLate(let soundID):
            return ("checkmark.circle", copy(
                "“\(SoundName.display(soundID))” arrived a moment late. Saved, it plays right away next time.",
                "“\(SoundName.display(soundID))”下载慢了一步没赶上，已经存好，下次马上就能听到。"))
        case .downloadFailed(let soundID):
            return ("exclamationmark.triangle", copy(
                "Couldn't download “\(SoundName.display(soundID))”. Check the internet; it retries next time.",
                "“\(SoundName.display(soundID))”下载失败，请检查网络，下次会自动重试。"))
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
        if isPaused { return copy("Paused", "已暂停") }
        if state == .starting { return copy("Starting…", "正在启动…") }
        if let lastSound { return SoundName.display(lastSound.soundID) }
        return copy("Listening…", "正在聆听…")
    }

    private var centerCaption: String {
        if isPaused { return copy("Tap play to keep reading", "点播放继续朗读") }
        if lastSound != nil, state == .listening {
            switch lastSoundStatus {
            case .playing: return copy("Last sound", "刚刚的音效")
            case .downloading: return copy("Downloading…", "下载中…")
            case .nextTime: return copy("Plays next time", "下次播放")
            case .failed: return copy("Not downloaded", "没下载成功")
            }
        }
        return copy("Start reading aloud", "开始大声朗读吧")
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
                Text(copy("Just played: \(lastPlayed.map { SoundName.display($0.soundID) } ?? "")",
                          "刚响：\(lastPlayed.map { SoundName.display($0.soundID) } ?? "")"))
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let trigger = lastPlayed?.trigger, !trigger.isEmpty {
                    Text(copy("At “\(trigger)”", "读到「\(trigger)」"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(copy("Wrong", "不对")) {
                if let lastPlayed { wrongSound = lastPlayed }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.gold)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .overlay(Capsule().stroke(Theme.gold, lineWidth: 1))
            .contentShape(Capsule())
            .accessibilityLabel(copy("That sound is wrong", "这个音效不对"))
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
                Text(copy("This page's sounds are still getting ready…", "这一页的音效还在准备中…"))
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
                Text(copy("\(firedCueCount) of \(page.cues.count) sounds on this page",
                          "这一页 \(page.cues.count) 个音效，已响 \(firedCueCount) 个"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pageProgress")
        }
    }

    private var controls: some View {
        HStack(alignment: .bottom) {
            labeledButton(copy("Stop", "结束"), width: 80) {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.text.opacity(0.9))
                        .frame(width: 52, height: 52)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .accessibilityLabel(copy("Stop reading", "结束朗读"))
            }
            Spacer()
            labeledButton(isPaused ? copy("Resume", "继续") : copy("Pause", "暂停"), width: 90) {
                Button(action: onPauseToggle) {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.night)
                        .frame(width: 80, height: 80)
                        .background(Theme.text, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .disabled(state == .starting)
                .accessibilityLabel(isPaused ? copy("Resume", "继续") : copy("Pause", "暂停"))
            }
            Spacer()
            labeledButton(copy("Next page", "下一页"), width: 80) {
                Button(action: onNextPage) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                        .frame(width: 52, height: 52)
                        .background(Theme.gold.opacity(0.18), in: Circle())
                }
                .accessibilityLabel(copy("Next page", "下一页"))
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
