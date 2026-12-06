import Foundation
import ImageIO
import PDFKit
import RepublicCore
import Vision

enum LocalAttachments {
    nonisolated static func process(_ url: URL, mode: String) throws -> String {
        let size = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard size.isRegularFile == true, let count = size.fileSize, (1...32 * 1024 * 1024).contains(count) else {
            throw RepublicError.agentRuntime("Choose a regular file of up to 32 MiB.")
        }
        let result: String
        switch mode {
        case "files":
            if url.pathExtension.lowercased() == "pdf", let pdf = PDFDocument(url: url) {
                result = (0..<min(30, pdf.pageCount)).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n\n")
            } else {
                result = try String(contentsOf: url, encoding: .utf8)
            }
        case "ocr", "vision":
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400
                  ] as CFDictionary) else {
                throw RepublicError.agentRuntime("Choose a supported image format.")
            }
            let handler = VNImageRequestHandler(cgImage: image)
            if mode == "ocr" {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                try handler.perform([request])
                result = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            } else {
                let request = VNClassifyImageRequest()
                try handler.perform([request])
                result = (request.results ?? []).filter { $0.confidence >= 0.1 }.prefix(8)
                    .map { $0.identifier }.joined(separator: ", ")
            }
        default:
            throw RepublicError.agentRuntime("Unknown attachment mode.")
        }
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw RepublicError.agentRuntime("The attachment yielded no text or labels.") }
        return String(text.prefix(16_000))
    }
}
