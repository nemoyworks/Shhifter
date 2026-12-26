import AppIntents
import AppKit
import SwiftUI
import WidgetKit

@main
struct LiquidMixerControlBundle: WidgetBundle {
    var body: some Widget {
        OpenMixerControl()
        MuteSoundControl()
    }
}

struct OpenMixerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.liquidmixer.app.open-mixer") {
            ControlWidgetButton(action: OpenLiquidMixerIntent()) {
                Label("Shhifter", systemImage: "slider.horizontal.3")
            }
        }
        .displayName("Shhifter")
        .description("Open Shhifter per-app volume controls.")
    }
}

struct MuteSoundControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.liquidmixer.app.toggle-mute") {
            ControlWidgetButton(action: ToggleMasterMuteIntent()) {
                Label("Mute Sound", systemImage: "speaker.slash.fill")
            }
        }
        .displayName("Mute Sound")
        .description("Mute or unmute system output audio.")
    }
}

struct OpenLiquidMixerIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Shhifter"
    static let description = IntentDescription("Opens the Shhifter volume panel.")

    func perform() async throws -> some IntentResult {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.liquidmixer.openMixer"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        if let url = URL(string: "shhifter://open") {
            NSWorkspace.shared.open(url)
        }
        return .result()
    }
}

struct ToggleMasterMuteIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Mute"
    static let description = IntentDescription("Mutes or unmutes the default audio output.")

    func perform() async throws -> some IntentResult {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.liquidmixer.toggleMute"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        return .result()
    }
}
