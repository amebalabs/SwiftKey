import BobukCore
import SwiftUI
import SwiftKeyCore

struct ScheduleRSVPBadge: View {
    let response: ScheduleRSVP
    var compact = false

    var body: some View {
        Label(response.title, systemImage: response == .accepted ? "checkmark.circle.fill" : "questionmark.circle")
            .labelStyle(ScheduleRSVPLabelStyle(compact: compact))
            .foregroundStyle(Color.secondary)
            .fixedSize()
            .help(response.title)
            .accessibilityLabel(response.title)
    }
}

private struct ScheduleRSVPLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}
