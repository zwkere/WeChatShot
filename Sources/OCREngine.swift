import Cocoa
import Vision

struct OCRLine {
    let text: String
    // Vision coordinates are normalized with a bottom-left origin.
    let rect: CGRect

    static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        var rows = [[OCRLine]]()
        for line in lines.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if let first = rows.last?.first,
               abs(first.rect.midY - line.rect.midY) < min(first.rect.height, line.rect.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.rect.minX < $1.rect.minX } }
    }
}

// MARK: - Shared Offline OCR Engine (Vision)
/// 从截图中识别文字的共享引擎，OCR 结果窗口与截图翻译共用。
enum OCREngine {
    /// 识别语言列表：简繁中文、英、日、韩（与翻译功能支持的语言一致）
    static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

    /// NSImage -> CGImage 便捷转换（Vision OCR 只能基于 CGImage 工作）
    static func cgImage(from image: NSImage) -> CGImage? {
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    static func text(in cgImage: CGImage) async throws -> String {
        try await lines(in: cgImage).map(\.text).joined(separator: "\n")
    }

    static func lines(in cgImage: CGImage) async throws -> [OCRLine] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = recognitionLanguages
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        try Task.checkCancellation()
        return OCRLine.readingOrder((request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return OCRLine(text: candidate.string, rect: observation.boundingBox)
        })
    }
}
