import SwiftUI

/// First launch: what PageChime does, a one-sentence demo that asks for the
/// microphone in context, and a few tips. Every step can be skipped.
struct OnboardingView: View {
    @ObservedObject var viewModel: ReadingSessionViewModel
    /// Shown again from Settings, so the microphone may already be allowed.
    let isReplay: Bool
    let onFinish: () -> Void

    enum Step: Int { case welcome, tryIt, tips }

    @State private var step: Step = .welcome
    @State private var listening = false
    /// "Heard nothing?" help, shown if the demo stays silent for a while.
    @State private var showSilenceHelp = false

    private var copy: Copy { Copy() }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 24)
                .padding(.top, 12)

            Group {
                switch step {
                case .welcome: welcome
                case .tryIt: tryIt
                case .tips: tips
                }
            }
            .transition(.opacity)
            .frame(maxHeight: .infinity, alignment: .top)

            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0x1B2654), Theme.night], startPoint: .top, endPoint: .center)
                .opacity(step == .welcome ? 1 : 0)
                .ignoresSafeArea()
        }
        .background(Theme.night)
        .animation(.easeInOut(duration: 0.3), value: step)
        .animation(.easeInOut(duration: 0.3), value: listening)
        .preferredColorScheme(.dark)
        .onDisappear(perform: stopDemo)
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack {
            if step == .welcome {
                languageMenu
            } else {
                CircleIconButton(systemName: "chevron.left", label: String(localized: "Back")) {
                    go(to: Step(rawValue: step.rawValue - 1) ?? .welcome)
                }
            }
            Spacer()
            if step != .tips {
                Button(String(localized: "Skip"), action: finish)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(height: 44)
                    .padding(.horizontal, 8)
            }
        }
        .frame(height: 44)
    }

    private var languageMenu: some View {
        Menu {
            Picker(String(localized: "Reading language"), selection: Binding(
                get: { viewModel.language },
                set: { viewModel.changeLanguage($0) }
            )) {
                ForEach(ReadingLanguage.allCases) { Text($0.displayName).tag($0) }
            }
        } label: {
            Text(viewModel.language.profile.shortLabel)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .accessibilityLabel(String(localized: "Reading language: \(viewModel.language.displayName)"))
    }

    private var footer: some View {
        VStack(spacing: 18) {
            if step == .tryIt, listening, showSilenceHelp, heardCount == 0 {
                Text(String(localized: "Heard nothing? Check that silent mode is off and the volume is up, then read it again."))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .multilineTextAlignment(.center)
            }
            if step == .tips {
                Text(String(localized: "You can find these again in Settings"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faint)
            }

            HStack(spacing: 8) {
                ForEach(0..<3) { index in
                    Capsule()
                        .fill(index == step.rawValue ? Theme.gold : Color(hex: 0x3A4475))
                        .frame(width: index == step.rawValue ? 22 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Step \(step.rawValue + 1) of 3"))

            primaryButton
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch step {
        case .welcome:
            Button(String(localized: "Get started")) { go(to: .tryIt) }
                .buttonStyle(GoldButtonStyle(height: 62))
        case .tryIt:
            if listening {
                Button(String(localized: "Continue")) { go(to: .tips) }
                    .buttonStyle(GoldButtonStyle(height: 62))
            } else {
                Button(action: startDemo) {
                    Label(isReplay ? String(localized: "Start listening") : String(localized: "Turn on the microphone"), systemImage: "mic")
                }
                .buttonStyle(GoldButtonStyle(height: 62))
            }
        case .tips:
            Button(String(localized: "Start my first story"), action: finish)
                .buttonStyle(GoldButtonStyle(height: 62))
        }
    }

    // MARK: - Steps

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(localized: "You read the story.\nThe sounds follow it."))
                        .font(Theme.serif(32, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("welcomeTitle")
                    Text(String(localized: "First let PageChime get to know the book you're about to read, then read it aloud to your child as you always do."))
                    .font(.system(size: 16))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 20)

                VStack(spacing: 14) {
                    welcomeStep(1, String(localized: "Photograph the book"), String(localized: "The cover is quickest, every page works best. Books you photograph stay on your shelf."))
                    welcomeStep(2, String(localized: "Read aloud"), String(localized: "The app turns the pages with you. No need to touch the phone."))
                    welcomeStep(3, String(localized: "It gets better"), String(localized: "Tap when a sound is wrong, and it won't happen there again."))
                }

                Text(String(localized: "Next, PageChime asks to use the microphone and speech recognition."))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func welcomeStep(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.gold)
                .frame(width: 32, height: 32)
                .background(Theme.numberFill, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var tryIt: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if listening {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Circle().fill(Theme.success).frame(width: 7, height: 7)
                            Text(statusText)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.success)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.success.opacity(0.14), in: Capsule())

                        Text(heardCount >= 2 ? String(localized: "That's PageChime.") : String(localized: "Read this line out loud."))
                            .font(Theme.serif(32))
                            .foregroundStyle(Theme.text)
                        if heardCount >= 2 {
                            Text(String(localized: "Every book works like this: sounds play as you read the words."))
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(String(localized: "Try it now"))
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(1)
                            .textCase(.uppercase)
                            .foregroundStyle(Theme.gold)
                        Text(String(localized: "Read this line out loud."))
                            .font(Theme.serif(32))
                            .foregroundStyle(Theme.text)
                    }
                }

                Text(sentence)
                    .font(Theme.serif(22, weight: .regular))
                    .lineSpacing(6)
                    .foregroundStyle(Theme.ink)
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 15, y: 12)

                if listening {
                    VStack(spacing: 10) {
                        ForEach(demo.parts, id: \.soundID) { part in
                            soundRow(part)
                        }
                    }
                } else {
                    Label(String(localized: "Turn your volume up so you can hear it"), systemImage: "speaker.wave.2")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)

                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "mic")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.gold)
                            .frame(width: 40, height: 40)
                            .background(Theme.numberFill, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "PageChime needs to hear you read"))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                            Text(String(localized: "That's how it knows where you are in the story. Your voice is never saved."))
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                if viewModel.state == .permissionRequired {
                    permissionHelp
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var tips: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text(String(localized: "For the best results"))
                    .font(Theme.serif(32))
                    .foregroundStyle(Theme.text)
                    .padding(.top, 24)
                tip("iphone.and.arrow.forward", String(localized: "Keep the phone beside the book"),
                    String(localized: "Within arm's reach is plenty. A normal reading voice is all it needs."))
                tip("book.pages", String(localized: "Photograph the book first"),
                    String(localized: "Every page works best: sounds play right on the word. Just the cover takes seconds. Lay the page flat in good light."))
                tip("globe", String(localized: "Match the book's language"),
                    String(localized: "\(ReadingLanguage.allCases.map(\.displayName).formatted(.list(type: .or).locale(AppLanguage.locale))), switched at the top of the home screen."))
                tip("moon", String(localized: "Read the way you always do"),
                    String(localized: "No need to slow down. The screen dims itself so it won't light up the room."))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Pieces

    private func tip(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 19))
                .foregroundStyle(Theme.gold)
                .frame(width: 44, height: 44)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func soundRow(_ part: DemoSentence.Part) -> some View {
        let played = heard.contains(part.soundID)
        return HStack(spacing: 12) {
            Image(systemName: part.symbol)
                .font(.system(size: 18))
                .foregroundStyle(Theme.gold)
                .frame(width: 24)
            HStack(spacing: 4) {
                // Keys added to the catalog by hand ("Dog bark", "Thunder", "Rain").
                Text(String(localized: String.LocalizationValue(part.name)))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                if part.isBackground {
                    Text(String(localized: "· background"))
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: played ? "checkmark" : "circle.dotted")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(played ? Theme.success : Theme.faint)
                .contentTransition(.symbolEffect(.replace))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(played ? 1 : 0.6)
        .animation(.easeOut(duration: 0.3), value: played)
        .accessibilityElement(children: .combine)
        .accessibilityValue(played ? String(localized: "Played") : String(localized: "Waiting"))
    }

    private var permissionHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "The microphone is off for PageChime. Turn on Microphone and Speech Recognition in Settings to use it."))
            .font(.system(size: 14))
            .foregroundStyle(Theme.text)
            Button(String(localized: "Open Settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(OutlineButtonStyle())
        }
        .padding(18)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Demo

    private var demo: DemoSentence { DemoSentence.for(viewModel.language) }

    /// Sounds from the demo sentence that have played.
    private var heard: Set<String> { Set(viewModel.story?.soundIDs ?? []).intersection(demo.parts.map(\.soundID)) }
    private var heardCount: Int { heard.count }

    private var statusText: String {
        switch viewModel.state {
        case .starting: return String(localized: "Starting…")
        case .listening: return String(localized: "Listening")
        default: return String(localized: "Not listening")
        }
    }

    /// The sentence with each phrase marked once its sound has played.
    private var sentence: AttributedString {
        var result = AttributedString()
        for piece in demo.pieces {
            var text = AttributedString(piece.text)
            if let id = piece.soundID, heard.contains(id) {
                text.backgroundColor = Theme.highlight
            }
            result += text
        }
        return result
    }

    private func startDemo() {
        viewModel.resetStory()
        viewModel.startReading()
        listening = true
        showSilenceHelp = false
        Task {
            try? await Task.sleep(for: .seconds(8))
            showSilenceHelp = true
        }
    }

    private func stopDemo() {
        if listening || viewModel.story != nil { viewModel.resetStory() }
        listening = false
    }

    private func go(to next: Step) {
        if step == .tryIt { stopDemo() }
        step = next
    }

    private func finish() {
        stopDemo()
        onFinish()
    }
}

/// The demo line: every sound in it is bundled and matched by keyword, so it
/// works instantly and offline.
struct DemoSentence {
    struct Part {
        let soundID: String
        let name: String
        let nameChinese: String
        let symbol: String
        var isBackground = false
    }

    struct Piece {
        let text: String
        var soundID: String?
    }

    let pieces: [Piece]
    let parts: [Part]

    private static let parts: [Part] = [
        Part(soundID: "dog_bark", name: "Dog bark", nameChinese: "狗叫", symbol: "pawprint"),
        Part(soundID: "thunder", name: "Thunder", nameChinese: "雷声", symbol: "cloud.bolt"),
        Part(soundID: "rain_light", name: "Rain", nameChinese: "雨声", symbol: "cloud.rain", isBackground: true),
    ]

    static func `for`(_ language: ReadingLanguage) -> DemoSentence {
        switch language {
        case .chinese:
            return DemoSentence(pieces: [
                Piece(text: "小狗汪汪叫", soundID: "dog_bark"), Piece(text: "，"),
                Piece(text: "天上打雷了", soundID: "thunder"), Piece(text: "，接着"),
                Piece(text: "下起了雨", soundID: "rain_light"), Piece(text: "。"),
            ], parts: parts)
        case .traditionalChinese:
            return DemoSentence(pieces: [
                Piece(text: "小狗汪汪叫", soundID: "dog_bark"), Piece(text: "，"),
                Piece(text: "天上打雷了", soundID: "thunder"), Piece(text: "，接著"),
                Piece(text: "下起了雨", soundID: "rain_light"), Piece(text: "。"),
            ], parts: parts)
        case .cantonese:
            return DemoSentence(pieces: [
                Piece(text: "隻狗仔汪汪聲", soundID: "dog_bark"), Piece(text: "，"),
                Piece(text: "天上面行雷", soundID: "thunder"), Piece(text: "，跟住"),
                Piece(text: "落起雨嚟", soundID: "rain_light"), Piece(text: "。"),
            ], parts: parts)
        case .spanish:
            return DemoSentence(pieces: [
                Piece(text: "El perro ladró", soundID: "dog_bark"), Piece(text: ", luego "),
                Piece(text: "sonó un trueno", soundID: "thunder"), Piece(text: " y "),
                Piece(text: "empezó a llover", soundID: "rain_light"), Piece(text: "."),
            ], parts: parts)
        case .french:
            return DemoSentence(pieces: [
                Piece(text: "Le chien aboya", soundID: "dog_bark"), Piece(text: ", puis "),
                Piece(text: "le tonnerre gronda", soundID: "thunder"), Piece(text: " et "),
                Piece(text: "la pluie se mit à tomber", soundID: "rain_light"), Piece(text: "."),
            ], parts: parts)
        case .german:
            return DemoSentence(pieces: [
                Piece(text: "Der Hund bellte", soundID: "dog_bark"), Piece(text: ", dann "),
                Piece(text: "grollte der Donner", soundID: "thunder"), Piece(text: " und "),
                Piece(text: "es fing an zu regnen", soundID: "rain_light"), Piece(text: "."),
            ], parts: parts)
        case .japanese:
            return DemoSentence(pieces: [
                Piece(text: "犬がワンワンほえて", soundID: "dog_bark"), Piece(text: "、"),
                Piece(text: "雷がゴロゴロ鳴って", soundID: "thunder"), Piece(text: "、"),
                Piece(text: "雨が降ってきました", soundID: "rain_light"), Piece(text: "。"),
            ], parts: parts)
        case .korean:
            return DemoSentence(pieces: [
                Piece(text: "강아지가 멍멍 짖고", soundID: "dog_bark"), Piece(text: ", "),
                Piece(text: "천둥이 우르릉 치더니", soundID: "thunder"), Piece(text: ", "),
                Piece(text: "비가 내리기 시작했어요", soundID: "rain_light"), Piece(text: "."),
            ], parts: parts)
        case .portuguese:
            return DemoSentence(pieces: [
                Piece(text: "O cachorro latiu", soundID: "dog_bark"), Piece(text: ", depois "),
                Piece(text: "veio um trovão", soundID: "thunder"), Piece(text: " e "),
                Piece(text: "começou a chover", soundID: "rain_light"), Piece(text: "."),
            ], parts: parts)
        default:
            return DemoSentence(pieces: [
                Piece(text: "The dog barked", soundID: "dog_bark"), Piece(text: ", then "),
                Piece(text: "thunder rolled", soundID: "thunder"), Piece(text: " and "),
                Piece(text: "rain began to fall", soundID: "rain_light"), Piece(text: "."),
            ], parts: parts)
        }
    }
}
