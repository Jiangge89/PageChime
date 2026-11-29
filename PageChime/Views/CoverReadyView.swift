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
                CircleIconButton(systemName: "chevron.left", label: String(localized: "Back"), action: onBack)
                Spacer()
                Text(String(localized: "From the cover"))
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
                    Label(String(localized: "Start reading"), systemImage: "play.fill")
                }
                .buttonStyle(GoldButtonStyle(height: 62))
                .disabled(state == .working)
                .opacity(state == .working ? 0.5 : 1)
                Button(String(localized: "Photograph every page instead"), action: onPhotographPages)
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
                Text(String(localized: "Reading the cover, looking the book up…"))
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
                Text(String(localized: "These sounds are a guess from the cover and title, and may be off. Photographing every page works much better."))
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
                Text(String(localized: "Downloaded ahead, in case the story needs them"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                Text((ambience + sounds.filter { !ambience.contains($0) }).map { SoundName.display($0) }.joined(separator: " · "))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text(String(localized: "While you read, sounds follow the words you say, as when reading without scanning."))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
            }
        case .failed:
            Text(String(localized: "The cover couldn't be worked out (no connection to the PageChime server, or no words on it). You can still read: sounds follow the words you say."))
            .foregroundStyle(Theme.text)
            .accessibilityIdentifier("coverStatus")
        }
    }
}
