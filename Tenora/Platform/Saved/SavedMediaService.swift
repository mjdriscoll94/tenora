import AVFoundation
import Foundation
import ImageIO
import Speech
import UIKit
import Vision

enum SavedMediaService {
    static func imageText(at url: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(url: url).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    static func thumbnail(at url: URL, maxPixels: Int = 900) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }
}

@MainActor
final class SavedVoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var isRecording = false
    @Published var errorMessage: String?
    private var recorder: AVAudioRecorder?
    private var file: URL?

    func start(in directory: URL) async {
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard !Task.isCancelled else { return }
        guard allowed else { errorMessage = "Allow microphone access in iOS Settings to record. You can still type a thought."; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = directory.appendingPathComponent(UUID().uuidString + ".m4a")
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 22_050,
                AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ])
            recorder.delegate = self
            guard recorder.record(forDuration: 300) else { throw SavedError.unsupportedMedia }
            self.recorder = recorder
            file = url
            isRecording = true
            errorMessage = nil
        } catch { errorMessage = "Recording couldn't start. Your typed thought is still here." }
    }

    func stop() -> (URL, TimeInterval)? {
        guard let recorder, let file else { return nil }
        let currentTime = recorder.currentTime
        recorder.stop()
        let duration = currentTime > 0 ? currentTime : ((try? AVAudioPlayer(contentsOf: file).duration) ?? 0)
        self.recorder = nil
        self.file = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return (file, duration)
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isRecording = false
            if !flag { self?.errorMessage = "Recording was interrupted. Check the audio before saving." }
        }
    }
}

@MainActor
final class SavedAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing: String?
    @Published var errorMessage: String?
    private var player: AVAudioPlayer?
    func toggle(_ url: URL) {
        if playing == url.lastPathComponent { stop(); return }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            player = try AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            guard player?.play() == true else { throw SavedError.unsupportedMedia }
            playing = url.lastPathComponent
        } catch { errorMessage = "The recording couldn't be played. The original file is still saved." }
    }
    func stop() {
        player?.stop(); player = nil; playing = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.stop() }
    }
}

@MainActor
final class SavedTranscriber: ObservableObject {
    @Published private(set) var working = false
    private var task: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<String, Error>?
    private var timeout: Task<Void, Never>?

    func transcribe(_ url: URL) async throws -> String {
        guard !working else { throw SavedError.unavailable }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else { throw TranscriptionError.unavailable }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw TranscriptionError.permission }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        working = true
        defer { working = false; task?.cancel(); task = nil; timeout?.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    Task { @MainActor in
                        if let result, result.isFinal { self?.finish(.success(result.bestTranscription.formattedString)) }
                        else if error != nil { self?.finish(.failure(TranscriptionError.unavailable)) }
                    }
                }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    self?.finish(.failure(TranscriptionError.unavailable))
                }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) } }
    }

    private func finish(_ result: Result<String, Error>) {
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }

    enum TranscriptionError: LocalizedError {
        case unavailable, permission
        var errorDescription: String? {
            switch self {
            case .unavailable: "On-device transcription isn't available for this recording or language. Your audio is saved and was not sent to a server."
            case .permission: "Allow Speech Recognition in iOS Settings to transcribe on this device. Your recording is still saved."
            }
        }
    }
}
