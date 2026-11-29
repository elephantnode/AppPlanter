import XCTest
@testable import AppPlanter

final class AppLinksTests: XCTestCase {
    private let japanese = URL(string: "https://example.com/ja/support")!

    /// 言語別の URL が無ければ、どの言語でも共通の正式な URL。
    func testSupportFallsBackToTheCommonURL() {
        XCTAssertEqual(AppLinks.support(forLanguage: "en", overrides: [:]), AppLinks.support)
        XCTAssertEqual(AppLinks.support(forLanguage: "ja", overrides: [:]), AppLinks.support)
    }

    /// 言語別の URL があれば、表示言語で選ぶ。地域付きの値（`ja-JP`）も同じ言語として扱う。
    func testSupportUsesTheLanguageSpecificURL() {
        let overrides = ["ja": japanese]
        XCTAssertEqual(AppLinks.support(forLanguage: "ja", overrides: overrides), japanese)
        XCTAssertEqual(AppLinks.support(forLanguage: "ja-JP", overrides: overrides), japanese)
        XCTAssertEqual(AppLinks.support(forLanguage: "en", overrides: overrides), AppLinks.support)
    }

    /// 正式な URL は GitHub Sponsors の https のページ。
    func testCommonSupportURL() {
        XCTAssertEqual(AppLinks.support.scheme, "https")
        XCTAssertEqual(AppLinks.support.host, "github.com")
    }
}
