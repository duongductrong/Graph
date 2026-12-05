import AppKit
import SwiftUI

/// Interactive shortcut recorder pill for configuring the global Quick Commit hotkey.
struct ShortcutRecorderView: View {
    @Binding var shortcut: GlobalShortcut
    var onChange: (GlobalShortcut) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button {
                if isRecording { stopRecording() } else { startRecording() }
            } label: {
                Text(isRecording ? "Type shortcut…" : shortcut.displayString)
                    .appFont(.control, .medium, design: isRecording ? .default : .monospaced)
                    .foregroundStyle(isRecording ? Palette.accent : .primary)
                    .padding(.horizontal, Spacing.l)
                    .padding(.vertical, Spacing.xs)
                    .frame(minWidth: 112)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                            .fill(isRecording ? Palette.accent.opacity(0.14) : Color.secondary.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                            .strokeBorder(isRecording ? Palette.accent : Color.secondary.opacity(0.25), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .help("Click, then press a key combination with ⌘, ⌥, or ⌃. Press Esc to cancel.")

            if shortcut != .defaultQuickCommit {
                Button("Reset") {
                    stopRecording()
                    shortcut = .defaultQuickCommit
                    onChange(.defaultQuickCommit)
                }
                .buttonStyle(.borderless)
                .appFont(.caption)
                .pointingHandCursor()
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc cancels recording without modifying the current shortcut.
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                stopRecording()
                return nil
            }
            if let recorded = GlobalShortcut.from(event: event) {
                shortcut = recorded
                stopRecording()
                onChange(recorded)
                return nil
            }
            NSSound.beep()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
