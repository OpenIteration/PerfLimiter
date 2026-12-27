// The links into macOS and the one value read for them. Nothing is opened.
import Testing
import Foundation
@testable import PerfLimiter

@Suite struct SystemLinks {
    @Test func everyPageIsASystemSettingsAddress() {
        for page in SystemPage.allCases { #expect(page.url.scheme == "x-apple.systempreferences", "\(page)") }
        #expect(Set(SystemPage.allCases.map(\.url)).count == SystemPage.allCases.count)
    }
    @Test func theRefreshRateClaimsOnlyWhatIsReported() {
        #expect(RefreshRate.text(current: 60, most: 120) == "60 Hz now, up to 120 Hz")
        #expect(RefreshRate.text(current: 59.94, most: 60) == "60 Hz")
        #expect(RefreshRate.text(current: 0, most: 120) == "Up to 120 Hz")
        #expect(RefreshRate.text(current: 0, most: 0) == "Not reported")
    }
}
