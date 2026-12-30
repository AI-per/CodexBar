import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct VercelMenuBarPaceTests {
    @Test
    func `Token Pass monthly extra paces the menu bar token against the calendar month`() throws {
        let store = Self.store()
        let now = try Self.date("2026-07-16T12:00:00Z")
        let reset = try Self.date("2026-08-01T00:00:00Z")
        let monthly = NamedRateWindow(
            id: VercelProviderDescriptor.tokenPassMonthlyWindowID,
            title: "Token Pass monthly",
            window: RateWindow(
                usedPercent: 70,
                windowMinutes: ProviderPaceCapability.monthlyWindowSentinelMinutes,
                resetsAt: reset,
                resetDescription: "$3.50 / $5.00"))
        let snapshot = UsageSnapshot(
            primary: RateWindow(
                usedPercent: 5,
                windowMinutes: 300,
                resetsAt: now.addingTimeInterval(2 * 60 * 60),
                resetDescription: "$0.05 / $1.00",
                title: "Token Pass 5-hour"),
            secondary: nil,
            extraRateWindows: [monthly],
            updatedAt: now)

        // July has 31 days, so noon on the 16th is half the cycle: 70% used runs 20 points ahead.
        #expect(store.paceWindowForElapsedEligibility(provider: .vercel, window: monthly.window).windowMinutes
            == 31 * 24 * 60)
        #expect(store.weeklyPace(
            provider: .vercel,
            window: monthly.window,
            dataConfidence: .exact,
            now: now)?.deltaPercent.rounded() == 20)

        let data = store.menuBarLayoutRenderData(
            provider: .vercel,
            snapshot: snapshot,
            iconKey: "vercel",
            accountLabel: nil,
            costs: MenuBarLayoutCostValues(today: nil, last30Days: nil, todayUSD: nil, last30DaysUSD: nil),
            now: now)
        let extra = try #require(data.extraRateWindows.first {
            $0.id == VercelProviderDescriptor.tokenPassMonthlyWindowID
        })
        #expect(extra.pace == "+20%")
        #expect(extra.paceDelta == 20)
        let output = MenuBarLayoutRenderer().render(
            layout: MenuBarLayout(lines: [[.extraPace(id: VercelProviderDescriptor.tokenPassMonthlyWindowID)]]),
            data: data,
            icon: nil,
            options: MenuBarLayoutRenderOptions(
                size: .regular,
                highContrast: false,
                showUsed: true,
                conditionals: [],
                appearanceName: "aqua",
                isDebugApp: false,
                now: now,
                colorPace: false))
        #expect(output.attributedTitle.string.hasSuffix("+20%"))
        #expect(output.accessibilityLabel.contains("Token Pass monthly pace"))
    }

    private static func store() -> UsageStore {
        let settings = testSettingsStore(
            suiteName: "vercel-menu-bar-pace",
            userDefaults: InMemoryUserDefaults(),
            config: testConfigWithAllProvidersDisabled())
        settings.statusChecksEnabled = false
        settings.refreshFrequency = .manual
        return UsageStore(fetcher: UsageFetcher(), browserDetection: BrowserDetection(cacheTTL: 0), settings: settings)
    }

    private static func date(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }
}
