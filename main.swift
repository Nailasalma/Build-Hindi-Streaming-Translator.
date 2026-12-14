import AppKit
import SwiftUI
import ScreenCaptureKit
import Speech
import AVFoundation

@main
struct HindiOverlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: NSPanel!
    private let translator = LiveTranslator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let view = OverlayView(translator: translator)
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 80, width: 760, height: 150),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.78)
        panel.isOpaque = false
        panel.hasShadow = true
        panel.title = "Hindi Streaming Translator"
        panel.contentView = NSHostingView(rootView: view)
        panel.center()
        panel.orderFrontRegardless()
        translator.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class LiveTranslator: ObservableObject {
    @Published var original = "Menunggu audio Hindi…"
    @Published var translated = "Terjemahan akan muncul di sini."
    @Published var target = "id"
    @Published var running = false
    @Published var status = "Meminta izin…"

    private var stream: SCStream?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var lastTranslation = ""
    private var translationTask: Task<Void, Never>?

    func toggleLanguage() {
        target = target == "id" ? "en" : "id"
        if !original.isEmpty { translate(original) }
    }

    func start() {
        guard !running else { return }
        running = true
        status = "Memeriksa izin…"
        SFSpeechRecognizer.requestAuthorization { [weak self] auth in
            DispatchQueue.main.async {
                guard let self else { return }
                guard auth == .authorized else {
                    self.status = "Izin Speech Recognition belum diberikan."
                    self.running = false
                    return
                }
                Task { await self.startCapture() }
            }
        }
    }

    func stop() {
        running = false
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if let stream {
            Task { try? await stream.stopCapture() }
        }
        stream = nil
        status = "Dihentikan"
    }

    private func startCapture() async {
        do {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "hi-IN")),
                  recognizer.isAvailable else {
                status = "Pengenal Hindi tidak tersedia di Mac ini."
                running = false
                return
            }
            self.recognizer = recognizer

            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else {
                status = "Layar tidak ditemukan."
                running = false
                return
            }

            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.sampleRate = 16000
            config.channelCount = 1
            config.width = max(2, display.width)
            config.height = max(2, display.height)
            config.queueDepth = 5

            let audioRequest = SFSpeechAudioBufferRecognitionRequest()
            audioRequest.shouldReportPartialResults = true
            audioRequest.taskHint = .dictation
            request = audioRequest
            task = recognizer.recognitionTask(with: audioRequest) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    Task { @MainActor in
                        self.original = text
                        self.translate(text)
                    }
                }
                if let error {
                    Task { @MainActor in
                        self.status = "Pengenalan berhenti: \(error.localizedDescription)"
                    }
                }
            }

            let newStream = SCStream(filter: filter, configuration: config, delegate: nil)
            try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "HindiAudioQueue"))
            try await newStream.startCapture()
            stream = newStream
            status = "Mendengarkan audio sistem • Hindi"
        } catch {
            status = "Gagal menangkap audio: \(error.localizedDescription)"
            running = false
        }
    }

    private func translate(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != lastTranslation else { return }
        translationTask?.cancel()
        translationTask = Task {
            // Brief debounce prevents a request for every tiny partial transcript.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            do {
                var components = URLComponents(string: "https://api.mymemory.translated.net/get")!
                components.queryItems = [
                    URLQueryItem(name: "q", value: cleaned),
                    URLQueryItem(name: "langpair", value: "hi|\(target)")
                ]
                let (data, _) = try await URLSession.shared.data(from: components.url!)
                let decoded = try JSONDecoder().decode(TranslationResponse.self, from: data)
                guard !Task.isCancelled else { return }
                translated = decoded.responseData.translatedText
                lastTranslation = cleaned
            } catch {
                translated = "Terjemahan gagal. Periksa koneksi internet."
            }
        }
    }
}

extension LiveTranslator: SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        Task { @MainActor [weak self] in
            guard let self, self.running, let request = self.request else { return }
            request.appendAudioSampleBuffer(sampleBuffer)
        }
    }
}

private struct TranslationResponse: Decodable {
    struct Data: Decodable { let translatedText: String }
    let responseData: Data
}

struct OverlayView: View {
    @ObservedObject var translator: LiveTranslator

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text("HINDI STREAMING TRANSLATOR")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(translator.status)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                Button(translator.target == "id" ? "Indonesia ▾" : "English ▾") {
                    translator.toggleLanguage()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(translator.running ? "Stop" : "Mulai") {
                    translator.running ? translator.stop() : translator.start()
                }
                .buttonStyle(.borderedProminent)
                .tint(translator.running ? .red : .green)
                .controlSize(.small)
            }
            Text(translator.original)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .center)
            Text(translator.translated)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(14)
        .background(Color.black.opacity(0.78))
    }
}
