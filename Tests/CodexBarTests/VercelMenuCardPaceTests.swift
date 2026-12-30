import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

struct VercelMenuCardPaceTests {
    @Test
    func `Token Pass monthly card shows calendar-month deficit pace`() throws {
        let now = try Self.date("2026-07-16T12:00:00Z")
        let reset = try Self.date("2026-08-01T00:00:00Z")
        let snapshot = UsageSnapshot(
            primary: RateWindow(
                usedPercent: 5,
                windowMinutes: 300,
                resetsAt: now.addingTimeInterval(2 * 60 * 60),
                resetDescription: "$0.05 / $1.00",
                title: "Token Pass 5-hour"),
            secondary: nil,
            extraRateWindows: [
                NamedRateWindow(
                    id: VercelProviderDescriptor.tokenPassMonthlyWindowID,
                    title: "Token Pass monthly",
                    window: RateWindow(
                        usedPercent: 70,
                        windowMinutes: ProviderPaceCapability.monthlyWindowSentinelMinutes,
                        resetsAt: reset,
                        resetDescription: "$3.50 / $5.00")),
            ],
            updatedAt: now)
        let metadata = ProviderDescriptorRegistry.descriptor(for: .vercel).metadata
        let model = ProviderMenuCardTestFixture.make(
            provider: .vercel,
            metadata: metadata,
            snapshot: snapshot,
            usageBarsShowUsed: true,
            hidePersonalInfo: false,
            now: now)

        let monthly = try #require(model.metrics.first {
            $0.id == VercelProviderDescriptor.tokenPassMonthlyWindowID
        })
        #expect(monthly.detailLeftText == "20% in deficit")
        #expect(monthly.pacePercent == 50)
        #expect(monthly.paceOnTop == false)
        #expect(monthly.resetText != nil)
        // The non-nil duration also turns on the monthly daily-target text for the extra row.
        #expect(monthly.dailyTargetText != nil)

        let primary = try #require(model.metrics.first { $0.id == "primary" })
        #expect(primary.pacePercent == nil)
    }

    private static func date(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }
}
