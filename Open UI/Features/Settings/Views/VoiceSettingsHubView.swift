import SwiftUI
import AVFoundation

/// Settings → Voice. One place for everything voice-related:
///
/// - **Assistant's Voice** — how the assistant speaks (Read Aloud *and* calls).
/// - **Your Voice** — the language you speak, dictation, audio files.
/// - **Voice Calls** — listening engine and turn-taking for live calls.
/// - **Models & Storage** — every downloaded voice model in one list.
///
/// Also opened from the in-call settings button (`presentedInCall`).
struct VoiceSettingsHubView: View {
    @Environment(AppDependencyContainer.self) private var dependencies
    @Environment(\.dismiss) private var dismiss
    var presentedInCall = false

    /// Row summaries are resolved once when the page appears. Reading
    /// `@AppStorage`/UserDefaults inside `body` made the whole page re-evaluate
    /// on every defaults change, and the summaries themselves are expensive
    /// (AVFoundation + Locale lookups), which could lock the main thread.
    @State private var assistantVoiceSummary = ""
    @State private var yourVoiceSummary = ""
    @State private var callsSummary = ""

    var body: some View {
        List {
            Section {
                NavigationLink(value: SettingsDestination.ttsSettings) {
                    row("Assistant's Voice", icon: "waveform", detail: assistantVoiceSummary)
                }
            } footer: {
                Text("How the assistant speaks when reading messages aloud and during voice calls.")
            }

            Section {
                NavigationLink(value: SettingsDestination.sttSettings) {
                    row("Your Voice", icon: "mic", detail: yourVoiceSummary)
                }
            } footer: {
                Text("The language you speak, dictation in the message box, and transcription of attached audio.")
            }

            Section {
                NavigationLink(value: SettingsDestination.voiceCallSettings) {
                    row("Voice Calls", icon: "phone.connection", detail: callsSummary)
                }
            } footer: {
                Text("Listening engine, pauses, sensitivity and interruptions for live voice calls.")
            }

            Section {
                NavigationLink(value: SettingsDestination.voiceModelsStorage) {
                    row("Models & Storage", icon: "externaldrive", detail: String(localized: "Downloaded voice models"))
                }
            }
        }
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedInCall {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .tint(.secondary)
                }
            }
        }
        .onAppear(perform: refreshSummaries)
    }

    private func row(_ title: LocalizedStringKey, icon: String, detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } icon: {
            Image(systemName: icon)
        }
    }

    // MARK: Summaries

    private func refreshSummaries() {
        let defaults = UserDefaults.standard
        assistantVoiceSummary = makeAssistantVoiceSummary(defaults: defaults)
        yourVoiceSummary = makeYourVoiceSummary(defaults: defaults)
        callsSummary = makeCallSummary(dependencies.voiceCallSettings)
    }

    private func makeAssistantVoiceSummary(defaults: UserDefaults) -> String {
        let engine = defaults.string(forKey: "ttsEngine") ?? "system"
        let onDeviceModel = defaults.string(forKey: "ttsOnDeviceModel") ?? "kokoro"
        let kokoroVoice = defaults.string(forKey: "ttsKokoroVoice") ?? "af_heart"
        let qwen3Voice = defaults.string(forKey: "ttsQwen3Voice") ?? "Aiden"
        let systemVoice = defaults.string(forKey: "ttsVoiceIdentifier") ?? ""

        switch engine {
        case "ondevice", "kokoro", "qwen3", "marvis", "mlx":
            let qwen = engine == "qwen3" || (engine == "ondevice" && onDeviceModel == "qwen3")
            return qwen ? "Qwen3 · \(qwen3Voice)" : "Kokoro · \(kokoroVoiceName(kokoroVoice))"
        case "server":
            return String(localized: "Server voice")
        case "auto":
            return String(localized: "Auto (best available)")
        default:
            let name = systemVoice.isEmpty ? "Auto" : (AVSpeechSynthesisVoice(identifier: systemVoice)?.name ?? "Custom")
            return "System · \(name)"
        }
    }

    private func kokoroVoiceName(_ id: String) -> String {
        KokoroVoiceCatalog.groups.flatMap(\.voices).first { $0.id == id }?.name ?? id
    }

    private func makeYourVoiceSummary(defaults: UserDefaults) -> String {
        let sttLocale = defaults.string(forKey: "sttLocale") ?? ""
        let dictationEngine = defaults.string(forKey: "sttEngine") ?? "device"
        let language = sttLocale.isEmpty
            ? String(localized: "Device Language")
            : (Locale.current.localizedString(forIdentifier: sttLocale) ?? sttLocale)
        let dictation = dictationEngine == "server" ? String(localized: "Server") : String(localized: "On-Device")
        return "\(language) · \(String(localized: "Dictation")): \(dictation)"
    }

    private func makeCallSummary(_ s: VoiceCallSettings) -> String {
        if s.useRealtimeBridge { return String(localized: "Realtime · Server voice and turn-taking") }
        let listening: String
        switch s.sttEngine {
        case "parakeet": listening = "Parakeet"
        case "qwen3":    listening = "Qwen3"
        case "server":   listening = String(localized: "Server")
        default:         listening = "Apple Speech"
        }
        let pace: String
        if s.customPauseEnabled {
            pace = String(localized: "Custom pause")
        } else {
            switch s.turnPace {
            case .quick:    pace = String(localized: "Quick")
            case .balanced: pace = String(localized: "Balanced")
            case .relaxed:  pace = String(localized: "Relaxed")
            }
        }
        var parts = [listening, pace]
        if s.hasAdvancedChanges { parts.append(String(localized: "Advanced changed")) }
        return parts.joined(separator: " · ")
    }
}
