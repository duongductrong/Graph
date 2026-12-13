import AppKit
import SwiftUI

/// Interactive shortcut recorder pill for configuring the global Quick Commit hotkey.
struct ShortcutRecorderView: View {
    @Binding var shortcut: GlobalShortcut
    var onChange: (GlobalShortcut) -> Void

    @State private var isRecording = false
    @State private var hostWindow: NSWindow?
    @State private var keyMonitor: Any?
    @State private var mouseMonitor: Any?
    @State private var resignObserver: NSObjectProtocol?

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
            .accessibilityLabel("Quick Commit global shortcut")
            .accessibilityValue(isRecording ? "Recording shortcut" : shortcut.displayString)
            .background(ShortcutHostWindowReader(window: $hostWindow))

            if shortcut != .defaultQuickCommit {
                Button("Reset") {
                    stopRecording()
                    shortcut = .defaultQuickCommit
                    onChange(.defaultQuickCommit)
                }
                .glassButtonStyle()
                .controlSize(.small)
                .pointingHandCursor()
                .accessibilityLabel("Reset Quick Commit shortcut to default")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        let activeWindow = hostWindow ?? NSApp.keyWindow
        isRecording = true

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only intercept key presses directed at the Settings window hosting this recorder.
            if let activeWindow, event.window !== activeWindow {
                stopRecording()
                return event
            }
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

        // Clicking elsewhere cancels recording after a short grace window for the activation click itself.
        let startedAt = ProcessInfo.processInfo.systemUptime
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if ProcessInfo.processInfo.systemUptime - startedAt > 0.15 {
                stopRecording()
            }
            return event
        }

        if let activeWindow {
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: activeWindow,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    stopRecording()
                }
            }
        }
    }

    private func stopRecording() {
        isRecording = false
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }
}

private struct ShortcutHostWindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindowChange = { next in
            if window !== next {
                window = next
            }
        }
        return view
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}
