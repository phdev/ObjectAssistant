import Foundation
import UIKit
import Vision

struct ClassificationResult {
    let primaryLabel: String
    let confidence: Float
    let secondaryLabels: [String]
    let recognizedText: String?
}

@MainActor
class VisionManager: ObservableObject {

    func classifyImage(_ image: UIImage) async -> ClassificationResult {
        guard let cgImage = image.cgImage else {
            return ClassificationResult(primaryLabel: "Unknown object", confidence: 0, secondaryLabels: [], recognizedText: nil)
        }

        // Try classification first
        if let result = await performClassification(cgImage) {
            return result
        }

        // Fall back to text recognition if classification yields nothing useful
        if let text = await performTextRecognition(cgImage), !text.isEmpty {
            return ClassificationResult(primaryLabel: "Text: \(text)", confidence: 1.0, secondaryLabels: [], recognizedText: text)
        }

        return ClassificationResult(primaryLabel: "Unknown object", confidence: 0, secondaryLabels: [], recognizedText: nil)
    }

    // MARK: - Private

    private func performClassification(_ cgImage: CGImage) async -> ClassificationResult? {
        await withCheckedContinuation { continuation in
            let request = VNClassifyImageRequest { request, error in
                guard error == nil,
                      let results = request.results as? [VNClassificationObservation],
                      let top = results.first,
                      top.confidence > 0.1 else {
                    continuation.resume(returning: nil)
                    return
                }

                let label = top.identifier.replacingOccurrences(of: "_", with: " ")

                let secondary = results
                    .dropFirst()
                    .prefix(2)
                    .filter { $0.confidence > 0.05 }
                    .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }

                let result = ClassificationResult(
                    primaryLabel: label,
                    confidence: top.confidence,
                    secondaryLabels: Array(secondary),
                    recognizedText: nil
                )
                continuation.resume(returning: result)
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    private func performTextRecognition(_ cgImage: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                guard error == nil,
                      let results = request.results as? [VNRecognizedTextObservation] else {
                    continuation.resume(returning: nil)
                    return
                }

                let text = results
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: " ")

                continuation.resume(returning: text.isEmpty ? nil : text)
            }
            request.recognitionLevel = .accurate

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }
}
