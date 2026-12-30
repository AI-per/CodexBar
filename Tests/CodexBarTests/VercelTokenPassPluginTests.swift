import Foundation
import Testing
@testable import CodexBarCore

struct VercelTokenPassPluginTests {
    /// Vercel's GET /v1/credits example, with the optional object varied below.
    static let active = """
    {"remaining":"12.34","resets_at":"2026-12-01T00:00:00.000Z",
     "window":{"limit":"4.00","used":"1.25","started_at":"2026-11-15T12:00:00.000Z",
               "resets_at":"2026-11-15T17:00:00.000Z"}}
    """

    static func fetch(_ pass: String, engine: ProviderPluginEngineKind) async throws -> UsageSnapshot {
        try await APIBalancePluginTests.fetch(
            "vercel",
            engine: engine,
            body: #"{"balance":"95.50","total_used":"4.50","token_pass":\#(pass)}"#)
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `active pass reports a separate five-hour quota without changing team credits`(
        engine: ProviderPluginEngineKind) async throws
    {
        let snapshot = try await Self.fetch(Self.active, engine: engine)
        #expect(snapshot.details.map(\.title) == ["Team credits", "Token Pass"])
        #expect(snapshot.details.first?.rows.map(\.value) == ["$95.50", "$4.50"])
        #expect(snapshot.detailRow(label: "Remaining credit")?.value == "$12.34")
        #expect(snapshot.detailRow(label: "Monthly usage") == nil)
        #expect(snapshot.secondary == nil)
        #expect(snapshot.extraRateWindows == nil)
        let nullGrant = try await Self.fetch(
            Self.active.replacingOccurrences(
                of: #"{"remaining":"12.34""#,
                with: #"{"granted":null,"remaining":"12.34""#),
            engine: engine)
        #expect(nullGrant.detailRow(label: "Monthly usage") == nil)
        #expect(nullGrant.detailRow(label: "Remaining credit")?.value == "$12.34")
        #expect(nullGrant.extraRateWindows == nil)
        #expect(snapshot.detailRow(label: "5-hour window")?.value == "$1.25 / $4.00")
        let reset = try #require(ISO8601DateParser.parse("2026-12-01T00:00:00Z"))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        #expect(snapshot.detailRow(label: "Monthly reset")?.value == formatter.string(from: reset))
        let primary = try #require(snapshot.primary)
        #expect(primary.usedPercent == 31.25)
        #expect(primary.windowMinutes == 300)
        #expect(primary.resetsAt == ISO8601DateParser.parse("2026-11-15T17:00:00Z"))
        let descriptor = ProviderDescriptorRegistry.descriptor(for: .vercel)
        #expect(descriptor.presentation.rateWindowLabels(
            metadata: descriptor.metadata,
            snapshot: snapshot,
            now: snapshot.updatedAt).primary == "Token Pass 5-hour")
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `granted credit reports monthly usage and a named monthly quota`(
        engine: ProviderPluginEngineKind) async throws
    {
        let pass = Self.active.replacingOccurrences(
            of: #"{"remaining":"12.34""#,
            with: #"{"granted":"20.00","remaining":"12.34""#)
        let snapshot = try await Self.fetch(pass, engine: engine)
        #expect(snapshot.detailRow(label: "Monthly usage")?.value == "$7.66 / $20.00")
        let monthlyReset = try #require(ISO8601DateParser.parse("2026-12-01T00:00:00Z"))
        #expect(snapshot.secondary == nil)
        let monthly = try #require(snapshot.extraRateWindows?.first)
        #expect(monthly.id == "token-pass-monthly")
        #expect(monthly.title == "Token Pass monthly")
        #expect(abs(monthly.window.usedPercent - 38.3) < 0.001)
        #expect(monthly.window.windowMinutes == ProviderPaceCapability.monthlyWindowSentinelMinutes)
        #expect(monthly.window.resetsAt == monthlyReset)
        #expect(monthly.window.resetDescription == "$7.66 / $20.00")
        let extras = ProviderDescriptorRegistry.descriptor(for: .vercel)
            .presentation.extraRateWindows(snapshot: snapshot)
        #expect(extras.map(\.id) == ["token-pass-monthly"])
        #expect(extras.first?.title == "Token Pass monthly")
    }

    @Test
    func `monthly window declares calendar-month pace for its sentinel and budget month lengths`() throws {
        let capability = ProviderDescriptorRegistry.descriptor(for: .vercel).pace
        let now = try #require(ISO8601DateParser.parse("2027-01-15T00:00:00Z"))
        let januaryReset = try #require(ISO8601DateParser.parse("2027-01-28T08:00:00Z"))
        let sentinel = RateWindow(
            usedPercent: 20,
            windowMinutes: ProviderPaceCapability.monthlyWindowSentinelMinutes,
            resetsAt: januaryReset,
            resetDescription: "$1.00 / $5.00")
        #expect(capability.supportsResetWindowPace(window: sentinel, now: now))
        #expect(capability.usesInferredMonthlyDuration(window: sentinel))
        #expect(capability.resolvedResetWindowForPace(sentinel).windowMinutes == 31 * 24 * 60)
        // Personal-budget monthly windows report the real month length; the 28-31 day rule must cover them too.
        for minutes in [28, 29, 30, 31].map({ $0 * 24 * 60 }) {
            let budgetMonth = RateWindow(
                usedPercent: 20,
                windowMinutes: minutes,
                resetsAt: januaryReset,
                resetDescription: "$1.00 / $5.00")
            #expect(capability.supportsResetWindowPace(window: budgetMonth, now: now))
        }
        let weekly = RateWindow(usedPercent: 20, windowMinutes: 10080, resetsAt: januaryReset, resetDescription: nil)
        #expect(!capability.supportsResetWindowPace(window: weekly, now: now))
        // Non-sentinel real month lengths pass the range rule unchanged; 30-day months equal the sentinel.
        let februaryReset = try #require(ISO8601DateParser.parse("2027-03-01T00:00:00Z"))
        let february = RateWindow(
            usedPercent: 20,
            windowMinutes: 28 * 24 * 60,
            resetsAt: februaryReset,
            resetDescription: "$1.00 / $5.00")
        #expect(capability.supportsResetWindowPace(window: february, now: now))
        #expect(!capability.usesInferredMonthlyDuration(window: february))
        #expect(capability.resolvedResetWindowForPace(february).windowMinutes == 28 * 24 * 60)
        let aprilReset = try #require(ISO8601DateParser.parse("2027-05-01T00:00:00Z"))
        let april = RateWindow(
            usedPercent: 20,
            windowMinutes: 30 * 24 * 60,
            resetsAt: aprilReset,
            resetDescription: "$1.00 / $5.00")
        #expect(capability.usesInferredMonthlyDuration(window: april))
        #expect(capability.resolvedResetWindowForPace(april).windowMinutes == 30 * 24 * 60)
        let tooShort = RateWindow(
            usedPercent: 20,
            windowMinutes: 27 * 24 * 60,
            resetsAt: januaryReset,
            resetDescription: nil)
        let tooLong = RateWindow(
            usedPercent: 20,
            windowMinutes: 32 * 24 * 60,
            resetsAt: januaryReset,
            resetDescription: nil)
        #expect(!capability.supportsResetWindowPace(window: tooShort, now: now))
        #expect(!capability.supportsResetWindowPace(window: tooLong, now: now))
    }

    @Test
    func `monthly quota is offered as a named menu bar layout extra`() {
        let descriptor = ProviderDescriptorRegistry.descriptor(for: .vercel)
        #expect(descriptor.menuBarMetrics.namedExtras["token-pass-monthly"] == "Token Pass monthly")
        #expect(descriptor.menuBarMetrics.namedExtraShortLabels["token-pass-monthly"] == "M")
        #expect(descriptor.menuBarMetrics.supported == [.automatic])
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `monthly quota reports when the five-hour window is absent`(
        engine: ProviderPluginEngineKind) async throws
    {
        let snapshot = try await Self.fetch(
            #"{"granted":"20.00","remaining":"12.34","resets_at":"2026-12-01T00:00:00Z","window":null}"#,
            engine: engine)
        #expect(snapshot.primary == nil)
        #expect(snapshot.secondary == nil)
        #expect(snapshot.extraRateWindows?.first?.title == "Token Pass monthly")
        #expect(snapshot.extraRateWindows?.first?.window.resetDescription == "$7.66 / $20.00")
        #expect(snapshot.detailRow(label: "Monthly usage")?.value == "$7.66 / $20.00")
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `five-hour availability cannot exceed monthly credit`(engine: ProviderPluginEngineKind) async throws {
        let monthlyReset = try #require(ISO8601DateParser.parse("2026-12-01T00:00:00Z"))
        let partial = try await Self.fetch(Self.active.replacingOccurrences(of: "12.34", with: "1.00"), engine: engine)
        #expect(partial.primary?.usedPercent == 75)
        #expect(partial.primary?.resetsAt == monthlyReset)
        #expect(partial.detailRow(label: "5-hour window")?.value == "$1.25 / $4.00")
        let spent = try await Self.fetch(Self.active.replacingOccurrences(of: "12.34", with: "0"), engine: engine)
        #expect(spent.primary?.usedPercent == 100)
        #expect(spent.primary?.resetsAt == monthlyReset)
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `missing pass or window does not create a quota`(engine: ProviderPluginEngineKind) async throws {
        let absent = try await Self.fetch("null", engine: engine)
        #expect(absent.primary == nil)
        #expect(absent.details.count == 1)
        let plus = try await Self.fetch(
            #"{"remaining":"7.00","resets_at":"2026-12-01T00:00:00Z","window":null}"#,
            engine: engine)
        #expect(plus.primary == nil)
        #expect(plus.detailRow(label: "Remaining credit")?.value == "$7.00")
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `unreadable credit and idle window keep unknown values distinct from zero`(
        engine: ProviderPluginEngineKind) async throws
    {
        let snapshot = try await Self.fetch("""
        {"remaining":null,"resets_at":"2026-12-01T00:00:00Z",
         "window":{"limit":"4.00","used":"0","started_at":null,"resets_at":null}}
        """, engine: engine)
        #expect(snapshot.detailRow(label: "Remaining credit")?.value == "Unavailable")
        #expect(snapshot.primary?.usedPercent == 0)
        #expect(snapshot.primary?.resetsAt == nil)
        #expect(snapshot.primary?.resetDescription == nil)
        #expect(snapshot.extraRateWindows == nil)
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `monthly percentage requires a positive grant and known remaining credit`(
        engine: ProviderPluginEngineKind) async throws
    {
        let unknownRemaining = try await Self.fetch(
            #"{"granted":"20.00","remaining":null,"resets_at":"2026-12-01T00:00:00Z","window":null}"#,
            engine: engine)
        #expect(unknownRemaining.detailRow(label: "Monthly usage") == nil)
        #expect(unknownRemaining.secondary == nil)
        #expect(unknownRemaining.extraRateWindows == nil)

        let zeroGrant = try await Self.fetch(
            #"{"granted":"0","remaining":"0","resets_at":"2026-12-01T00:00:00Z","window":null}"#,
            engine: engine)
        #expect(zeroGrant.detailRow(label: "Monthly usage") == nil)
        #expect(zeroGrant.secondary == nil)
        #expect(zeroGrant.extraRateWindows == nil)
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `invalid grant keeps remaining credit and the five-hour quota`(
        engine: ProviderPluginEngineKind) async throws
    {
        let overflowGrant = #""\#(String(repeating: "9", count: 400))""#
        for granted in [#""-1""#, #""private-response""#, #"["20.00"]"#, "1e999", overflowGrant] {
            let snapshot = try await Self.fetch(
                Self.active.replacingOccurrences(
                    of: #"{"remaining":"12.34""#,
                    with: #"{"granted":\#(granted),"remaining":"12.34""#),
                engine: engine)
            #expect(snapshot.details.map(\.title) == ["Team credits", "Token Pass"])
            #expect(snapshot.detailRow(label: "Available balance")?.value == "$95.50")
            #expect(snapshot.detailRow(label: "Remaining credit")?.value == "$12.34")
            #expect(snapshot.detailRow(label: "Monthly usage") == nil)
            #expect(snapshot.secondary == nil)
            #expect(snapshot.extraRateWindows == nil)
            #expect(snapshot.primary?.usedPercent == 31.25)
            #expect(snapshot.detailRow(label: "5-hour window")?.value == "$1.25 / $4.00")
        }
    }

    @Test(arguments: BundledPluginTestSupport.engines)
    func `malformed amounts and impossible dates fail without echoing the payload`(
        engine: ProviderPluginEngineKind) async throws
    {
        for pass in [
            "[]", "{}",
            Self.active.replacingOccurrences(of: "12.34", with: "-1"),
            Self.active.replacingOccurrences(of: "4.00", with: "private-response"),
            Self.active.replacingOccurrences(of: "2026-12-01", with: "2026-02-30"),
            Self.active.replacingOccurrences(of: "2026-11-15T17", with: "2026-11-31T17"),
            Self.active.replacingOccurrences(of: "2026-11-15T12:00:00.000Z", with: "private-response"),
        ] {
            do {
                _ = try await Self.fetch(pass, engine: engine)
                Issue.record("Expected a malformed pass to fail")
            } catch let error as ProviderFetchClassifiedError {
                #expect(error.kind == .parseFailure)
                #expect(!error.message.contains("private-response"))
            }
        }
    }
}
