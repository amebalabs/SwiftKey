import BobukCore
// Settings › Emojja: the hotkey and the skin tone of the emoji and symbols picker.
import SwiftUI
import SwiftKeyCore

struct EmojjaSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                LabeledContent("Hotkey") { EmojjaHotkeyField() }
                Picker(selection: model.binding(\.emojja.skinTone)) {
                    ForEach(EmojjaSkinTone.allCases, id: \.self) { tone in
                        Text("\(tone.sample)  \(tone.title)").tag(tone)
                    }
                } label: {
                    Text("Skin tone")
                    Text("For emoji of people and hands.")
                }
            } header: { SettingsSectionTitle("Emoji & Symbols") }
            .id("emojja")
        }
        .toolSettingsForm()
    }
}
