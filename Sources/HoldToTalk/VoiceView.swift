import SwiftUI

/// Records 30 seconds of speech and registers it for "My Voice Only".
struct VoiceView: View {
    let model: AppModel
    @State private var started = Date.now

    private var text: String {
        Locale.preferredLanguages.first?.hasPrefix("ja") == true ? Self.japanese : Self.english
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Read this aloud in your normal voice until the recording ends. If you finish early, start again from the top.")
            Text(text)
                .font(.title3)
                .lineSpacing(6)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: .rect(cornerRadius: 8))
            if model.isRegistering {
                TimelineView(.periodic(from: started, by: 0.2)) { context in
                    ProgressView(
                        value: min(context.date.timeIntervalSince(started), VoiceFilter.registrationSeconds),
                        total: VoiceFilter.registrationSeconds)
                }
            } else if let result = model.registrationResult {
                Text(result)
            } else if model.hasVoice {
                Text("A voice is already registered. Recording again replaces it.")
            }
            HStack {
                if model.hasVoice, !model.isRegistering {
                    Button("Delete Voice", role: .destructive) { model.deleteVoice() }
                }
                Spacer()
                if model.isRegistering {
                    Button("Cancel") { model.cancelRegistration() }
                } else {
                    Button("Record 30 Seconds") {
                        started = .now
                        model.registerVoice()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.problem != nil)
                }
            }
            Text("The recording is not saved. Only a numeric description of your voice is kept, on this Mac.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 520)
        .preferredColorScheme(.light)
        .onDisappear { if model.isRegistering { model.cancelRegistration() } }
    }

    private static let japanese = """
        今日は朝から天気がよくて、駅まで少し遠回りをして歩きました。途中のパン屋で焼きたての食パンを買って、川沿いのベンチで半分だけ食べました。犬を連れた人が何人も通り過ぎて、そのうちの一匹がずっとこちらを見ていました。午後は机の上を片付けて、古いケーブルを箱にまとめました。夕方になったら、冷蔵庫にある野菜でスープを作るつもりです。
        """
    private static let english = """
        The weather was good this morning, so I took the long way to the station. I bought a loaf of fresh bread on the way and ate half of it on a bench by the river. Several people walked past with their dogs, and one of the dogs kept looking at me. In the afternoon I cleaned my desk and put the old cables in a box. This evening I am going to make soup with the vegetables in the fridge.
        """
}
