import Foundation
import XCTest
@testable import Kotatsu

final class AddSiteTests: XCTestCase {
    func testNormalizesAddresses() {
        XCTAssertEqual(SiteDetector.normalizedURL("mangasite.com")?.absoluteString, "https://mangasite.com")
        XCTAssertEqual(SiteDetector.normalizedURL(" https://www.MangaSite.com/manga/x/ ")?.absoluteString, "https://www.mangasite.com")
        XCTAssertNil(SiteDetector.normalizedURL("not a site"))
        XCTAssertNil(SiteDetector.normalizedURL("localhost"))
        XCTAssertEqual(SiteDetector.bareHost("www.Example.com"), "example.com")
    }

    func testDetectsMadaraWithListFolder() throws {
        let html = """
        <html lang="es"><head><meta property="og:site_name" content="Lector Manga"><link rel="stylesheet" href="https://lector.com/wp-content/themes/madara/style.css"></head>
        <body><a href="https://lector.com/series/one/">One</a><a href="https://lector.com/series/two/">Two</a><a href="https://lector.com/manga/three/">Three</a></body></html>
        """
        let guess = try XCTUnwrap(SiteDetector.guessEngine(html: html, host: "lector.com"))
        XCTAssertEqual(guess.engine, .madara)
        XCTAssertEqual(guess.options["listUrl"], "series/")
        XCTAssertEqual(SiteDetector.language(html: html), "es")
        XCTAssertEqual(SiteDetector.siteName(html: html, host: "lector.com"), "Lector Manga")
    }

    func testDetectsMangaReader() throws {
        let html = #"<html><head><title>Komik Site – Baca</title></head><body><div class="listupd"><div class="bs"><div class="bsx"><a href="https://www.komik.id/komik/a/">A</a></div></div></div></body></html>"#
        let guess = try XCTUnwrap(SiteDetector.guessEngine(html: html, host: "www.komik.id"))
        XCTAssertEqual(guess.engine, .mangareader)
        XCTAssertEqual(guess.options["listUrl"], "/komik")
        XCTAssertEqual(SiteDetector.siteName(html: html, host: "www.komik.id"), "Komik Site")
        XCTAssertEqual(SiteDetector.language(html: html), "en")
    }

    func testUnknownSiteHasNoEngine() {
        XCTAssertNil(SiteDetector.guessEngine(html: "<html><body><div id=\"__next\"></div></body></html>", host: "next.site"))
    }

    func testSiteRequestLink() throws {
        let request = SiteRequest(url: URL(string: "https://custom.site")!, name: "Custom", engineHint: nil, reason: "It doesn't use any engine.")
        let url = try XCTUnwrap(request.issueURL)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/tdm26/KotatsuApp-P/issues/new?"))
        XCTAssertEqual(items.first { $0.name == "title" }?.value, "Site request: Custom (custom.site)")
        XCTAssertEqual(items.first { $0.name == "labels" }?.value, "site-request")
        XCTAssertTrue(items.first { $0.name == "body" }?.value?.contains("https://custom.site") == true)
    }

    @MainActor
    func testRegistryAddsAndRemovesUserSites() {
        let defaults = UserDefaults(suiteName: "AddSiteTests-\(UUID().uuidString)")!
        let registry = SourceRegistry(repositories: [], defaults: defaults)
        let site = WordPressSite(id: UserSites.sourceID(for: "lector.com"), name: "Lector", language: "es", domain: "lector.com", engine: .madara)
        XCTAssertEqual(site.id, "USER_LECTOR_COM")
        registry.addUserSite(site)
        XCTAssertNotNil(registry.repository(for: site.id))
        XCTAssertTrue(registry.isEnabled(site.id))
        XCTAssertEqual(UserSites.load(defaults: defaults).map(\.id), [site.id])
        registry.removeUserSite(site.id)
        XCTAssertNil(registry.repository(for: site.id))
        XCTAssertTrue(UserSites.load(defaults: defaults).isEmpty)
    }
}
