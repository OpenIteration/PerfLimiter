// The links into macOS and the one value read for them. Nothing is opened.
import Testing
import Foundation
import CoreGraphics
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
    @Test func theHighestRateIsThatOfTheSameScreen() {
        let screens: [(id: CGDirectDisplayID?, most: Int)] = [(id: 1, most: 120), (id: nil, most: 75), (id: 2, most: 60)]
        #expect(RefreshRate.most(of: 2, in: screens) == 60 && RefreshRate.most(of: 1, in: screens) == 120 && RefreshRate.most(of: 9, in: screens) == 0)
    }
}
