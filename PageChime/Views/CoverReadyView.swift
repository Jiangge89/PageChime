import SwiftUI

/// After photographing only the cover of a book nobody has shared yet: the
/// sounds guessed from it, said plainly to be a guess.
struct CoverReadyView: View {
    let copy: Copy
    let state: CoverState?
    let onBack: () -> Void
    let onPhotographPages: () -> Void
    let onStart: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                CircleIconButton(systemName: "chevron.left", label: copy("Back", "返回"), action: onBack)
                Spacer()
                Text(copy("From the cover", "只拍了封面"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button(action: onStart) {
                    Label(copy("Start reading", "开始朗读"), systemImage: "play.fill")
                }
                .buttonStyle(GoldButtonStyle(height: 62))
                .disabled(state == .working)
                .opacity(state == .working ? 0.5 : 1)
                Button(copy("Photograph every page instead", "改为逐页拍照"), action: onPhotographPages)
                    .buttonStyle(OutlineButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .background(Theme.night)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .working, nil:
            HStack(spacing: 10) {
                ProgressView().tint(Theme.gold)
                Text(copy("Reading the cover, looking the book up…", "正在识别封面、查找这本书…"))
                    .foregroundStyle(Theme.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("coverStatus")
        case .prediction(let title, let sounds, let ambience):
            if !title.isEmpty {
                Text(title)
                    .font(Theme.serif(26))
                    .foregroundStyle(Theme.text)
            }
            Label {
                Text(copy(
                    "These sounds are a guess from the cover and title, and may be off. Photographing every page works much better.",
                    "这是根据封面和书名推测的音效，可能不准。逐页拍照的效果会好很多。"
                ))
            } icon: {
                Image(systemName: "sparkles")
            }
            .font(.system(size: 15))
            .foregroundStyle(Theme.gold)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("coverPrediction")

            VStack(alignment: .leading, spacing: 10) {
                Text(copy("Downloaded ahead, in case the story needs them", "已提前下载，故事里用到就能马上响"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                Text((ambience + sounds.filter { !ambience.contains($0) }).map { SoundName.display($0) }.joined(separator: " · "))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text(copy(
                    "While you read, sounds follow the words you say, as when reading without scanning.",
                    "读的时候，音效按你读到的词来响，和“不扫描，直接读”一样。"
                ))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
            }
        case .failed:
            Text(copy(
                "The cover couldn't be worked out (no connection to the PageChime server, or no words on it). You can still read: sounds follow the words you say.",
                "没能识别这个封面（连不上 PageChime 服务器，或者封面上没有字）。仍然可以直接读：音效会按你读到的词来响。"
            ))
            .foregroundStyle(Theme.text)
            .accessibilityIdentifier("coverStatus")
        }
    }
}
