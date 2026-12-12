import Foundation
import Testing
import EhModels
@testable import EhAPI

/// The image search upload must be the request Android's EhEngine.imageSearch sends.
struct ImageSearchRequestTests {
    private let image = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])

    private func body(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    }

    @Test func allOptionsOnE() throws {
        let request = try EhRequestBuilder.imageSearch(
            imageData: image, filename: "picked.jpg", useSimilarity: true, onlyCovers: true,
            searchExpunged: true, site: .eHentai, boundary: "B")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://upld.e-hentai.org/image_lookup.php")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=B")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://e-hentai.org/")
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://e-hentai.org")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == EhRequestBuilder.userAgent)

        let imageText = String(decoding: image, as: UTF8.self)
        let expected = "--B\r\n"
            + "Content-Disposition: form-data; name=\"sfile\"; filename=\"picked.jpg\"; size=\"40\"\r\n"
            + "Content-Length: 6\r\n\r\n" + imageText + "\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"fs_similar\"\r\nContent-Length: 2\r\n\r\non\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"fs_covers\"\r\nContent-Length: 2\r\n\r\non\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"fs_exp\"\r\nContent-Length: 2\r\n\r\non\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"f_sfile\"\r\nContent-Length: 11\r\n\r\nFile Search\r\n"
            + "--B--\r\n"
        #expect(body(request) == expected)
    }

    @Test func uncheckedOptionsAreOmittedAndExUsesItsUploadHost() throws {
        let request = try EhRequestBuilder.imageSearch(
            imageData: image, filename: "picked", useSimilarity: false, onlyCovers: false,
            searchExpunged: false, site: .exHentai, boundary: "B")
        #expect(request.url?.absoluteString == "https://upld.exhentai.org/upld/image_lookup.php")
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://exhentai.org/")
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://exhentai.org")
        let text = body(request)
        // A name without an extension is sent as .jpg (EhEngine.imageSearch).
        #expect(text.contains("filename=\"picked.jpg\"; size=\"40\""))
        #expect(!text.contains("fs_similar") && !text.contains("fs_covers") && !text.contains("fs_exp"))
        #expect(!text.contains("Content-Type"))
        #expect(text.hasSuffix("File Search\r\n--B--\r\n"))
    }

    @Test func defaultBoundaryIsAUUID() throws {
        let request = try EhRequestBuilder.imageSearch(
            imageData: image, filename: "a.png", useSimilarity: true, onlyCovers: false,
            searchExpunged: false, site: .eHentai)
        let header = try #require(request.value(forHTTPHeaderField: "Content-Type"))
        let boundary = String(header.dropFirst("multipart/form-data; boundary=".count))
        #expect(UUID(uuidString: boundary) != nil)
        #expect(body(request).hasPrefix("--\(boundary)\r\n"))
    }
}
