import AppKit
import AVFoundation
import Speech
import SwiftUI

/// What the voice shortcut should do, kept apart from the microphone so it can be tested.
struct VoiceState {
    enum Phase: Equatable {
        case idle
        /// A permission prompt is up.
        case asking
        case recording(since: Date)
        /// Saved at the length limit while the keys were still down.
        case held
    }
    enum Access { case granted, denied, undecided }
    enum Action: Equatable { case none, ask, start, finish, discard, denied }

    static let minimum: TimeInterval = 0.5
    static let maximum: TimeInterval = 600

    var phase = Phase.idle

    /// Key repeat calls this again and again; only the first press does anything.
    mutating func press(microphone: Access, speech: Access, now: Date) -> Action {
        guard phase == .idle else { return .none }
        if microphone == .denied { return .denied }
        if microphone == .undecided || speech == .undecided {
            phase = .asking
            return .ask
        }
        phase = .recording(since: now)
        return .start
    }

    mutating func release(now: Date) -> Action {
        switch phase {
        case .recording(let since):
            phase = .idle
            return now.timeIntervalSince(since) < Self.minimum ? .discard : .finish
        case .held:
            phase = .idle
            return .none
        case .idle, .asking:
            return .none
        }
    }

    /// Never starts recording: the keys may have come up while the prompt had the screen.
    mutating func answered(microphone granted: Bool) -> Action {
        guard phase == .asking else { return .none }
        phase = .idle
        return granted ? .none : .denied
    }

    mutating func tick(now: Date) -> Action {
        guard case .recording(let since) = phase, now.timeIntervalSince(since) >= Self.maximum else { return .none }
        phase = .held
        return .finish
    }
}

enum VoiceNote {
    static let pending = "Not transcribed yet."
    static let failed = "Couldn't transcribe this recording."

    static func body(link: String) -> String { "\(pending)\n\n\(link)" }

    /// Puts the transcript where the placeholder was, or after whatever the user has typed since.
    static func apply(_ transcript: String?, to note: inout Note) {
        let text = transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let items = note.items { // turned into a checklist while we were busy
            if !text.isEmpty { note.items = items + [ChecklistItem(text: text)] }
        } else if let place = note.body.range(of: pending) {
            note.body.replaceSubrange(place, with: text.isEmpty ? failed : text)
        } else if !text.isEmpty {
            note.body += note.body.isEmpty ? text : "\n\n" + text
        }
    }
}

/// Hold the shortcut, talk, let go: the recording becomes a note.
/// Speech is turned into text on this Mac only.
final class VoiceController {
    unowned let app: AppDelegate
    private var state = VoiceState()
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private let meter = VoiceMeter()
    private var panel: NSPanel?
    private var alerting = false
    private var mentionedSpeech = false

    init(app: AppDelegate) {
        self.app = app
        // Quitting mid-sentence still saves what was said.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            if self?.recorder != nil { self?.finish(transcribe: false) }
        }
    }

    func start() {
        guard !alerting else { return }
        perform(state.press(microphone: microphoneAccess, speech: speechAccess, now: Date()))
    }

    func stop() { perform(state.release(now: Date())) }

    private func perform(_ action: VoiceState.Action) {
        switch action {
        case .none: break
        case .ask: ask()
        case .start: record()
        case .finish: finish(transcribe: true)
        case .discard: discard()
        case .denied:
            alert("EdgeNotes can't use the microphone", "Turn it on in System Settings to record voice notes.",
                  pane: "Privacy_Microphone")
        }
    }

    // MARK: Permission

    private var microphoneAccess: VoiceState.Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .undecided
        default: .denied
        }
    }

    private var speechAccess: VoiceState.Access {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .undecided
        default: .denied
        }
    }

    private func ask() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            let done = {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.perform(self.state.answered(microphone: granted))
                }
            }
            if granted { SFSpeechRecognizer.requestAuthorization { _ in done() } } else { done() }
        }
    }

    private func alert(_ title: String, _ message: String, pane: String? = nil) {
        alerting = true
        DispatchQueue.main.async { [self] in
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            if pane != nil { alert.addButton(withTitle: "Open System Settings") }
            alert.addButton(withTitle: pane == nil ? "OK" : "Not Now")
            if alert.runModal() == .alertFirstButtonReturn, let pane,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                NSWorkspace.shared.open(url)
            }
            alerting = false
        }
    }

    // MARK: Recording

    private func record() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("edgenotes-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                                       AVNumberOfChannelsKey: 1,
                                       AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        guard let recorder = try? AVAudioRecorder(url: file, settings: settings) else { return cannotRecord() }
        recorder.isMeteringEnabled = true
        guard recorder.record() else { return cannotRecord() }
        self.recorder = recorder
        meter.seconds = 0
        meter.level = 0
        showIndicator()
        announce("Recording a voice note")
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common) // keeps counting while a menu is open
        self.timer = timer
    }

    private func cannotRecord() {
        state.phase = .idle
        alert("Couldn't start recording", "Check that a microphone is connected.")
    }

    private func tick() {
        guard let recorder else { return }
        recorder.updateMeters()
        meter.seconds = Int(recorder.currentTime)
        meter.level = max(0, min(1, Double(recorder.averagePower(forChannel: 0) + 50) / 50))
        perform(state.tick(now: Date()))
    }

    private func end() -> URL? {
        timer?.invalidate()
        panel?.orderOut(nil)
        let file = recorder?.url
        recorder?.stop()
        recorder = nil
        return file
    }

    private func discard() {
        if let file = end() { try? FileManager.default.removeItem(at: file) }
    }

    /// The note and its audio are saved first, so nothing is lost while the text is worked out.
    private func finish(transcribe: Bool) {
        guard let file = end() else { return }
        let store = app.store
        let id = UUID()
        let saved: URL
        do {
            let path = try Attachments.save(Data(contentsOf: file), named: "voice.m4a", for: id, in: store.folder)
            saved = store.folder.appendingPathComponent(path)
            store.insert(Note(id: id, body: VoiceNote.body(link: AttachmentLink.markdown("Recording", path)),
                              color: store.notes.count % palette.count,
                              fontSize: prefs.object(forKey: "defaultFontSize") as? Double))
        } catch {
            NSLog("EdgeNotes: could not save a recording: \(error)")
            return alert("Couldn't save the voice note", "The recording is still here:\n\(file.path)")
        }
        try? FileManager.default.removeItem(at: file)
        announce("Voice note saved")
        guard transcribe else { return }

        if speechAccess == .denied, !mentionedSpeech {
            mentionedSpeech = true
            alert("Saved without text", "Turn on Speech Recognition in System Settings to have voice notes written out.",
                  pane: "Privacy_SpeechRecognition")
        }
        Task.detached(priority: .userInitiated) {
            let text = await Transcriber.text(of: saved)
            await MainActor.run { store.update(id) { VoiceNote.apply(text, to: &$0) } }
        }
    }

    // MARK: Indicator

    private func showIndicator() {
        let panel = self.panel ?? makeIndicator()
        self.panel = panel
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 32))
        }
        panel.orderFrontRegardless()
    }

    /// Never takes the keyboard or clicks from the app being used.
    private func makeIndicator() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: VoiceIndicator(meter: meter))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        return panel
    }

    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

final class VoiceMeter: ObservableObject {
    @Published var seconds = 0
    @Published var level = 0.0
}

struct VoiceIndicator: View {
    @ObservedObject var meter: VoiceMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var time: String { String(format: "%d:%02d", meter.seconds / 60, meter.seconds % 60) }

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(.red).frame(width: 10, height: 10)
            Text(time).monospacedDigit()
            if !reduceMotion {
                Capsule().fill(.quaternary).frame(width: 80, height: 6)
                    .overlay(alignment: .leading) { Capsule().fill(.red).frame(width: 80 * meter.level, height: 6) }
            }
            Text("Release to save").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(.regularMaterial, in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recording, \(time). Release the keys to save.")
    }
}

/// Speech to text that never leaves the Mac.
enum Transcriber {
    /// Nil when it can't be done on this Mac.
    static func text(of file: URL) async -> String? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return nil }
        #if compiler(>=6.2)
        if #available(macOS 26, *), let text = try? await analyzed(file), !text.isEmpty { return text }
        #endif
        return await recognized(file)
    }

    #if compiler(>=6.2)
    /// The newer engine runs only on the device and copes with long recordings and pauses.
    /// It may first download a language model from Apple; audio is never sent.
    @available(macOS 26, *)
    private static func analyzed(_ file: URL) async throws -> String? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file)) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await text
    }
    #endif

    private static func recognized(_ file: URL) async -> String? {
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        return await withCheckedContinuation { done in
            // On-device results can start over after a pause, so keep each finished stretch.
            var stretches: [String] = []
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let result, result.speechRecognitionMetadata != nil || result.isFinal {
                    let text = result.bestTranscription.formattedString
                    if !text.isEmpty, stretches.last != text { stretches.append(text) }
                }
                guard error != nil || result?.isFinal == true else { return }
                finished = true
                done.resume(returning: stretches.isEmpty ? nil : stretches.joined(separator: " "))
            }
        }
    }
}
