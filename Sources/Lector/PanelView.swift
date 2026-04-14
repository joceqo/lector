import AppKit
import AVFoundation
import SwiftUI

enum ReadingState: Equatable {
    case idle, extracting, reading, paused
    case error(String)
}

enum HighlightStyle: String, CaseIterable {
    case underline, background
}

struct PanelView: View {
    @ObservedObject var readingSession: ReadingSession
    @ObservedObject var speechEngine: SpeechEngine
    @ObservedObject var permissionManager: PermissionManager

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader
            Divider()
                .background(DS.Colors.borderSubtle)
            if !permissionManager.allPermissionsGranted {
                permissionsSection
            }
            if permissionManager.allPermissionsGranted {
                controlsSection
                settingsSection
            }
            Divider()
                .background(DS.Colors.borderSubtle)
            footerSection
        }
        .frame(width: 320)
        .background(panelBackground)
        .onAppear {
            permissionManager.checkPermissions()
            if readingSession.selectedVoiceIdentifier.isEmpty,
               let first = AVSpeechSynthesisVoice.speechVoices().first {
                readingSession.selectedVoiceIdentifier = first.identifier
            }
            if !KokoroTTSProvider.bundledVoiceList.contains(readingSession.selectedKokoroVoice) {
                readingSession.selectedKokoroVoice = KokoroTTSProvider.bundledVoiceList.first ?? "af_heart"
            }
        }
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: DS.CornerRadius.extraLarge, style: .continuous)
            .fill(DS.Colors.background)
            .overlay(
                RoundedRectangle(cornerRadius: DS.CornerRadius.extraLarge, style: .continuous)
                    .stroke(DS.Colors.borderSubtle, lineWidth: 1)
            )
    }

    private var panelHeader: some View {
        HStack(spacing: 10) {
            Text("Lector")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            statusDot
            Spacer(minLength: 0)
            Button {
                NotificationCenter.default.post(name: .lectorDismissPanel, object: nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var statusDot: some View {
        Circle()
            .fill(headerStatusColor)
            .frame(width: 8, height: 8)
    }

    private var headerStatusColor: Color {
        switch readingSession.state {
        case .idle, .extracting:
            return DS.Colors.textTertiary
        case .reading:
            return DS.Colors.highlightColor
        case .paused:
            return DS.Colors.accentText
        case .error:
            return DS.Colors.destructive
        }
    }

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PERMISSIONS")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
                .tracking(0.6)
                .padding(.horizontal, 14)
                .padding(.top, 12)

            permissionRow(
                granted: permissionManager.hasAccessibilityPermission,
                icon: "hand.raised.fill",
                title: "Accessibility",
                action: { permissionManager.requestAccessibilityPermission() }
            )
            permissionRow(
                granted: permissionManager.hasScreenRecordingPermission,
                icon: "camera.fill",
                title: "Screen Recording",
                action: { permissionManager.requestScreenRecordingPermission() }
            )
            .padding(.bottom, 12)
        }
    }

    private func permissionRow(
        granted: Bool,
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(granted ? DS.Colors.textTertiary : DS.Colors.warning)
                .frame(width: 22, alignment: .center)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer(minLength: 0)
            if granted {
                HStack(spacing: 6) {
                    Circle()
                        .fill(DS.Colors.success)
                        .frame(width: 6, height: 6)
                    Text("Granted")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            } else {
                Button("Grant", action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Color(nsColor: .controlAccentColor))
                    .controlSize(.small)
                    .pointerCursor()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                pauseResumeButton
                Button {
                    readingSession.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Text("\u{2318}\u{2325}R anywhere to start reading")
                .font(.system(size: 11))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
        }
    }

    private var pauseResumeButton: some View {
        Group {
            switch readingSession.state {
            case .reading:
                Button {
                    readingSession.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
            case .paused:
                Button {
                    readingSession.resume()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
            default:
                Button {
                    readingSession.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
                .disabled(true)
                .opacity(0.45)
            }
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Speed")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer()
                Text(String(format: "%.1f×", readingSession.speechRate))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Slider(value: Binding(
                get: { Double(readingSession.speechRate) },
                set: { readingSession.speechRate = Float($0) }
            ), in: 0.3 ... 1.0, step: 0.1)
            .tint(DS.Colors.accent)

            VStack(alignment: .leading, spacing: 8) {
                Text("Highlight")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                HStack(spacing: 4) {
                    ForEach(HighlightStyle.allCases, id: \.self) { style in
                        let selected = readingSession.highlightStyle == style
                        Button {
                            readingSession.highlightStyle = style
                        } label: {
                            Text(style == .underline ? "Underline" : "Background")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(selected ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: DS.CornerRadius.small, style: .continuous)
                                        .fill(selected ? DS.Colors.accent : DS.Colors.surface2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Engine")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                VStack(spacing: 4) {
                    ForEach(TTSEngine.allCases, id: \.self) { engine in
                        Button {
                            speechEngine.selectedEngine = engine
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: speechEngine.selectedEngine == engine ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(speechEngine.selectedEngine == engine ? DS.Colors.accent : DS.Colors.textTertiary)
                                Text(engine.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(speechEngine.selectedEngine == engine ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                                Spacer()
                                if engine == .kokoro || engine == .supertonic {
                                    Text("Neural")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(DS.Colors.textTertiary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule().fill(DS.Colors.surface3)
                                        )
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: DS.CornerRadius.small, style: .continuous)
                                    .fill(speechEngine.selectedEngine == engine ? DS.Colors.surface2 : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                if speechEngine.selectedEngine == .supertonic {
                if !speechEngine.supertonicModelsReady {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            speechEngine.downloadSupertonicModels()
                        } label: {
                            HStack(spacing: 8) {
                                if speechEngine.supertonicDownloading {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Downloading models\u{2026}")
                                        .font(.system(size: 12, weight: .medium))
                                } else {
                                    Image(systemName: "arrow.down.circle")
                                        .font(.system(size: 13))
                                    Text("Download ONNX Models")
                                        .font(.system(size: 12, weight: .medium))
                                }
                            }
                        }
                        .buttonStyle(DSSecondaryButtonStyle())
                        .disabled(speechEngine.supertonicDownloading)
                        Text("~200 MB from HuggingFace.")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Colors.textTertiary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Supertonic voice")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.Colors.textSecondary)
                        Picker("Supertonic voice", selection: $speechEngine.selectedSupertonicVoice) {
                            ForEach(SupertonicTTSProvider.bundledVoiceList, id: \.self) { id in
                                Text(id).tag(id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            }

            if speechEngine.selectedEngine == .system {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Voice")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Picker("Voice", selection: $readingSession.selectedVoiceIdentifier) {
                        ForEach(AVSpeechSynthesisVoice.speechVoices(), id: \.identifier) { voice in
                            Text(voiceDisplayName(voice)).tag(voice.identifier)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
            }

            if speechEngine.selectedEngine == .kokoro {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Kokoro voice")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Picker("Kokoro voice", selection: $readingSession.selectedKokoroVoice) {
                        ForEach(KokoroTTSProvider.bundledVoiceList, id: \.self) { id in
                            Text(id).tag(id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    Text("First run downloads the model (~160 MB).")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func voiceDisplayName(_ voice: AVSpeechSynthesisVoice) -> String {
        let name = voice.name
        return name.isEmpty ? voice.identifier : name
    }

    private var footerSection: some View {
        HStack {
            Text("v\(appVersion)")
                .font(.system(size: 11))
                .foregroundStyle(DS.Colors.textTertiary)
            Spacer()
            Button("Quit Lector") {
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DS.Colors.accentText)
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
