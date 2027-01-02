import Foundation
import PDFKit

/// Reads the words of a score report on the device. Nothing is kept of the file.
public enum ReportPDF {
    public enum Failure: Error, Equatable {
        /// Not a PDF, or damaged.
        case notAPDF
        case locked
        /// Pictures of pages, as from a scanner.
        case noText
        /// A PDF with text that isn't a score report this can read.
        case otherKind
        case tooLarge
    }
    /// A report has about 8 pages. Anything far longer is something else, and would take long to go through.
    public static let maximumPages = 60, maximumBytes = 50 << 20
    private static let maximumCharacters = 200_000

    public static func read(_ data: Data) throws(Failure) -> ReportReading {
        guard data.count <= maximumBytes else { throw .tooLarge }
        guard let document = PDFDocument(data: data) else { throw .notAPDF }
        guard !document.isLocked else { throw .locked }
        guard document.pageCount > 0 else { throw .notAPDF }
        guard document.pageCount <= maximumPages else { throw .otherKind }
        var pages: [[ReportWord]] = [], length = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            length += page.string?.utf16.count ?? 0
            guard length <= maximumCharacters else { throw .otherKind }
            pages.append(autoreleasepool { words(page) })
        }
        // A scan can still have a printed line on top of each page.
        guard pages.contains(where: { $0.count > 20 }) else { throw .noText }
        guard let reading = ReportReading(pages: pages) else { throw .otherKind }
        return reading
    }

    /// Each word with its own place, since one line of a PDF's text can jump across the page.
    static func words(_ page: PDFPage) -> [ReportWord] {
        guard let text = page.string as NSString? else { return [] }
        var words: [ReportWord] = [], start = 0
        func box(_ range: NSRange) -> CGRect? { page.selection(for: range)?.bounds(for: page).standardized }
        func add(_ range: NSRange) {
            guard range.length > 0, let place = box(range), !place.isEmpty, !place.isInfinite else { return }
            // Two columns can run together without a space, as in "1Review". The letters on both sides then count as wide as the gap.
            if range.length > 1, place.width > place.height * Double(range.length) * 0.7 {
                let letters = (0..<range.length).map { box(NSRange(location: range.location + $0, length: 1)) ?? .zero }
                let usual = letters.map(\.width).sorted()[(range.length - 1) / 2]
                func gap(_ index: Int) -> Double { letters[index].maxX - letters[index - 1].minX - 2 * usual }
                if let index = letters.indices.dropFirst().max(by: { gap($0) < gap($1) }), gap(index) > place.height * 1.2 {
                    words.append(ReportWord(text.substring(with: NSRange(location: range.location, length: index)), x: place.minX, y: place.minY, width: letters[index - 1].minX + usual - place.minX, height: place.height))
                    let right = letters[index].maxX - usual
                    words.append(ReportWord(text.substring(with: NSRange(location: range.location + index, length: range.length - index)), x: right, y: place.minY, width: place.maxX - right, height: place.height))
                    return
                }
            }
            words.append(ReportWord(text.substring(with: range), x: place.minX, y: place.minY, width: place.width, height: place.height))
        }
        for index in 0..<text.length {
            guard let scalar = Unicode.Scalar(text.character(at: index)), CharacterSet.whitespacesAndNewlines.contains(scalar) else { continue }
            add(NSRange(location: start, length: index - start))
            start = index + 1
        }
        add(NSRange(location: start, length: text.length - start))
        return words
    }
}
