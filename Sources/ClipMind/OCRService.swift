import Foundation
import Vision
import ClipCore

// VNRequest.cancel() is the thread-safe cancellation entry point while perform runs.
private final class OCRRequest: @unchecked Sendable {
    let value = VNRecognizeTextRequest()
    init() {
        value.recognitionLevel = .accurate
        value.usesLanguageCorrection = true
        value.recognitionLanguages = ["ru-RU", "en-US"]
    }
}

enum OCRService {
    static func recognize(_ data: Data) async throws -> String {
        let request = OCRRequest()
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            do { try VNImageRequestHandler(data: data).perform([request.value]) }
            catch { try Task.checkCancellation(); throw error }
            try Task.checkCancellation()
            let text = request.value.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
            guard !text.isEmpty else { throw ClipError.unavailable("На изображении не удалось найти текст.") }
            return text
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
            request.value.cancel()
        }
    }
}
