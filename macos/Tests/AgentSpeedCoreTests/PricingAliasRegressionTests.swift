import Foundation
import Testing
@testable import AgentSpeedCore

@Suite("Pricing alias regressions")
struct PricingAliasRegressionTests {
    static let datedFlash = "deepseek-v4.1-flash-1017"
    static let endMs: Int64 = 1_792_849_200_000
    static let usage = TokenUsage(input: 1000, cachedInput: 900, output: 100)

    @Test func datedDeepSeekFlashUsesTheExistingPriceAndCacheClasses() {
        let table = PriceBook.bundled
        for model in [Self.datedFlash, "deepseek-v4.1-flash", "deepseek-flash"] {
            #expect(table.reportModelId(model: model, provider: "deepseek") == "deepseek-flash")
            #expect(table.cost(model: model, provider: "deepseek", usage: Self.usage, endMs: Self.endMs, fast: false) == 78)
        }
        #expect(table.cost(model: Self.datedFlash, provider: "deepseek", usage: TokenUsage(input: 1000, output: 100),
                           endMs: Self.endMs, fast: false) == 210)
    }

    @Test func datedDeepSeekFlashKeepsHistoricalAndOffPeakPrices() throws {
        let table = PriceBook.bundled
        let cases: [(String, Int64)] = [
            ("2026-04-26T12:14Z", 67),
            ("2026-04-26T12:15Z", 45),
            ("2026-08-17T02:00Z", 189),
            ("2026-08-17T04:00Z", 94),
            ("2026-09-10T04:00Z", 78),
            ("2026-10-19T02:00Z", 155),
            ("2026-10-19T04:00Z", 78),
            ("2026-10-01T02:00Z", 78),
            ("2026-10-18T02:00Z", 78),
        ]
        for (instant, expected) in cases {
            let end = try #require(UTCDay.instantMs(instant))
            for model in [Self.datedFlash, "deepseek-v4.1-flash", "deepseek-v4.1-flash-1214", "deepseek-flash-1210",
                          "deepseek-v4.1-flash-1018", "deepseek/deepseek-v4.2-flash-sg-1214-volc"] {
                #expect(table.cost(model: model, provider: "deepseek", usage: Self.usage, endMs: end, fast: false) == expected,
                        "\(model) at \(instant)")
            }
        }
    }

    @Test func unrelatedSuffixesAndPrivateModelsRemainUnpriced() {
        let table = PriceBook.bundled
        for model in ["deepseek-v4.1-flash-lite-1214", "deepseek-v4-flash-pro", "deepseek-v4.2-pro-mini-sg",
                      "deepseek-unrecognized-model", "Gemini private router", "codex-internal", "gemini-4-neon-lite-h",
                      "gpt-5.5-mini-20261214", "gpt-5.5-highspeed-1214", "gpt-5.9", "claude-opus-5-9-control",
                      "gemini-4-neonx-control", "gpt-5.5-canary-plus", "gpt-5.5-nano-n", "gpt-5.5-flash"] {
            #expect(table.reportModelId(model: model, provider: nil) == "unknown")
            #expect(table.cost(model: model, provider: nil, usage: Self.usage, endMs: Self.endMs, fast: false) == nil)
            #expect(table.resolver.diagnose(model: model, provider: nil, fast: false)?.reason == .notInTable)
        }
    }

    @Test func arbitrarySuffixesUseTheLongestKnownBillingPrefix() throws {
        let table = PriceBook.bundled
        #expect(table.reportModelId(model: "gpt-5.6", provider: nil) == "gpt-5.6-sol")
        for (id, base) in [("gpt-5.5-h", "gpt-5.5"), ("gpt5.5-canary-r7", "gpt-5.5"), ("gpt-5.6-n", "gpt-5.6-sol"),
                           ("gemini-4-helium-canary-r7", "gemini-helium"), ("gemini-3.5-flash-lite-control", "gemini-3.5-flash-lite"),
                           ("gemini-3.1-flash-lite-n", "gemini-3.1-flash-lite"), ("deepseek-v4.2-flash-n", "deepseek-flash"),
                           ("deepseek-v5-pro-control", "deepseek-v4-pro"), ("gpt-6.2-sol-fast-n", "gpt-6.2-sol-fast"),
                           ("gpt-6.2-sol-canary-ultrafast-r7", "gpt-6.2-sol-ultrafast"), ("gpt-4o-mini-test", "gpt-4o-mini")] {
            let expected = try #require(table.cost(model: base, provider: nil, usage: Self.usage, endMs: Self.endMs, fast: false))
            #expect(table.cost(model: id, provider: nil, usage: Self.usage, endMs: Self.endMs, fast: false) == expected, "\(id)")
            #expect(table.resolver.diagnose(model: id, provider: nil, fast: false) == nil, "\(id)")
        }
    }

    @Test func billingPreservesExplicitRulesAndSpeedModes() {
        let table = PriceBook.bundled
        func cost(_ id: String, fast: Bool = false) -> Int64? {
            table.cost(model: id, provider: nil, usage: Self.usage, endMs: Self.endMs, fast: fast)
        }
        for id in ["deepseek-v4-pro-0813", "deepseek-v4.1-pro-0813-sg", "deepseek-v5-pro-taiji-20261214"] {
            #expect(cost(id) == cost("deepseek-v4-pro"))
            #expect(cost(id) != cost("deepseek-flash"))
        }
        for id in ["deepseek-pro", "deepseek-pro-1214", "gemini-3.1-flash-b", "neko-model-gpt-5.5-high"] {
            #expect(cost(id) == nil)
            #expect(table.resolver.diagnose(model: id, provider: nil, fast: false)?.reason == .unpriceable)
        }
        #expect(cost("deepseek-flash-1214:free") == 0)
        #expect(table.cost(model: "deepseek-flash-1214", provider: "ollama", usage: Self.usage, endMs: nil, fast: false) == 0)
        #expect(cost("gpt-6.2-sol-fast-1214-high") == cost("gpt-6.2-sol-fast"))
        #expect(cost("gpt-6.2-sol-1214-ultrafast") == cost("gpt-6.2-sol-ultrafast"))
        for (id, fast) in [("deepseek-flash-1214-fast", false), ("deepseek-flash-1214", true), ("gpt-5.5-ultrafast-1214", false)] {
            #expect(cost(id, fast: fast) == nil)
            #expect(table.resolver.diagnose(model: id, provider: nil, fast: fast)?.reason == .noFastPrice)
        }
        #expect(cost("gpt-4o-2024-05-13-high-us-east-1") == cost("gpt-4o-2024-05-13"))
        #expect(cost("gpt-4o-2024-05-13-high-us-east-1") != cost("gpt-4o"))
        #expect(cost("openai/gpt-4o-mini-2026-12-14-thinking") == cost("gpt-4o-mini"))
    }

    @Test func billingAliasesLeaveAntigravityIdentityAlone() throws {
        let table = PriceBook.bundled
        for (id, canonical, expected) in [
            ("gemini-4-neon-h", "unknown", Int64(1935)),
            ("gemini-4-neon-b", "gemini-4-neon", 1935),
            ("gemini-4-helium", "gemini-helium", 968),
            ("gemini-4-neon-control", "unknown", 1935),
            ("gemini-3.8-flash-n", "unknown", 518),
        ] {
            let record = try Self.antigravityResponse(responseModel: id, display: "Gemini 4 Argon")
            #expect(record.model == id)
            #expect(table.reportModelId(model: id, provider: record.provider) == canonical)
            #expect(table.cost(of: record) == expected)
            #expect(table.resolver.diagnose(model: id, provider: record.provider, fast: false) == nil)
        }
    }

    @Test func antigravityDisplayFallbackUsesItsExactPublishedAlias() throws {
        let table = PriceBook.bundled
        for (display, canonical, expected) in [
            ("Gemini 3.8 Flash", "gemini-3.8-flash", Int64(518)),
            ("Gemini 4 Argon", "gemini-4-argon", Int64(1290)),
        ] {
            let record = try Self.antigravityResponse(display: display)
            #expect(record.model == display)
            #expect(record.usage == Self.usage)
            #expect(table.reportModelId(model: record.model, provider: record.provider) == canonical)
            #expect(table.cost(of: record) == expected)
        }
    }

    @Test func antigravityResponseModelStillPrecedesItsDisplayLabel() throws {
        let table = PriceBook.bundled
        let canonical = try Self.antigravityResponse(responseModel: "gemini-4-argon", display: "Gemini 3.8 Flash")
        #expect(canonical.model == "gemini-4-argon")
        #expect(table.reportModelId(model: canonical.model, provider: canonical.provider) == "gemini-4-argon")
        #expect(table.cost(of: canonical) == 1290)
        let privateModel = try Self.antigravityResponse(responseModel: "private-gemini-route", display: "Gemini 4 Argon")
        #expect(privateModel.model == "private-gemini-route")
        #expect(table.reportModelId(model: privateModel.model, provider: privateModel.provider) == "unknown")
        #expect(table.cost(of: privateModel) == nil)
    }

    @Test func antigravityServingVariantsUseTheirPublishedAliases() throws {
        let table = PriceBook.bundled
        for (responseModel, display, expected, cost) in [
            ("gemini-4-neon-b", "Gemini 4 Neon (High)", "gemini-4-neon", Int64(1935)),
            ("gemini-4-helium", "Gemini Helium (High)", "gemini-helium", Int64(968)),
        ] {
            let record = try Self.antigravityResponse(responseModel: responseModel, display: display)
            #expect(record.model == responseModel)
            #expect(table.reportModelId(model: record.model, provider: record.provider) == expected)
            #expect(table.cost(of: record) == cost)
        }
    }

    @Test func aNewAliasPricesRetainedResponsesAndReportsTheCostOnlyOnce() throws {
        let current = PriceBook.bundled
        // Use a non-date alias: missing dates now receive a billing estimate even on the older table.
        let alias = "deepseek-v4-flash-vision-exp"
        let old = try Self.withoutFlashAlias(alias, in: current)
        var labeler = DayLabeler(timeZone: .current)
        let day = labeler.label(forMs: Self.endMs)
        let book = PriceBook(tables: [old], bindings: [day: old.version])
        var engine = SpeedEngine(pricing: book)
        let date = Date(timeIntervalSince1970: TimeInterval(Self.endMs) / 1000)
        let today = Int64(Calendar.current.startOfDay(for: date).timeIntervalSince1970 * 1000)
        let records = [
            Self.record("alias", model: alias),
            Self.record("known", model: "deepseek-v4.1-flash"),
            Self.record("unknown", model: "deepseek-unrecognized-model"),
        ]
        for record in records {
            engine.upsert(record, project: "synthetic", isCompletion: true, emitsEvents: true, nowMs: Self.endMs)
        }
        let before = engine.advance(nowMs: Self.endMs, todayStartMs: today, emitsEvents: true)
        #expect(before.todayCost == CostTally(costMicroUsd: 78, unpricedRequests: 2))
        #expect(before.report.counters.total.requests == 3)
        #expect(before.report.counters.total.costMicroUsd == 78)
        #expect(book.add(current))
        let after = engine.advance(nowMs: Self.endMs + 1000, todayStartMs: today, emitsEvents: true)
        #expect(book.boundVersion(forDay: day) == old.version)
        #expect(after.todayCost == CostTally(costMicroUsd: 156, unpricedRequests: 1))
        let delta = after.report.counters.since(before.report.counters).total
        #expect(delta.costMicroUsd == 78)
        #expect(delta.requests == 0 && delta.output == 0 && delta.input == 0 && delta.cachedInput == 0)
        #expect(engine.advance(nowMs: Self.endMs + 1500, todayStartMs: today, emitsEvents: true).report.counters == after.report.counters)

        let fresh = Self.record("fresh", model: alias)
        engine.upsert(fresh, project: "synthetic", isCompletion: true, emitsEvents: true, nowMs: Self.endMs + 2000)
        let first = engine.advance(nowMs: Self.endMs + 2000, todayStartMs: today, emitsEvents: true).report.counters
        #expect(first.total.requests == 4)
        #expect(first.total.costMicroUsd == 234)
        let freshDelta = first.since(after.report.counters).total
        #expect(freshDelta.requests == 1 && freshDelta.costMicroUsd == 78)
        #expect(freshDelta.input == 1000 && freshDelta.cachedInput == 900 && freshDelta.output == 100)
        engine.upsert(fresh, project: "synthetic", isCompletion: true, emitsEvents: true, nowMs: Self.endMs + 2500)
        #expect(engine.advance(nowMs: Self.endMs + 2500, todayStartMs: today, emitsEvents: true).report.counters == first)
    }

    static func record(_ key: String, model: String) -> ResponseRecord {
        ResponseRecord(key: key, source: .deepseek, agentId: "/synthetic/dsh", model: model,
                       startMs: endMs - 2000, endMs: endMs, usage: usage, isFinal: true, provider: "deepseek")
    }

    static func antigravityResponse(responseModel: String = "", display: String) throws -> ResponseRecord {
        let generation = AntigravityBlobEncoder.generation([1], responseModel: responseModel, display: display)
        let metadata = AntigravityBlobEncoder.step(
            created: endMs - 2000, finished: endMs,
            usage: AntigravityBlobEncoder.usage(input: 100, output: 100, cache: 900, responseId: "synthetic-response")
        )
        let batch = AntigravityBatch(
            generations: [AntigravityIndexedRow(idx: 0, value: generation.withUnsafeBytes { AntigravityBlobs.generation($0) })],
            steps: [AntigravityStepRow(idx: 1, stepType: AntigravityStep.plannerResponse, status: AntigravityStep.done,
                                      metadata: metadata.withUnsafeBytes { AntigravityBlobs.stepMetadata($0) })]
        )
        var parser = AntigravityParser(agentId: "/synthetic/antigravity.db", fileID: 0)
        var deduper = Deduper()
        var records: [ResponseRecord] = []
        parser.consume(batch, deduper: &deduper) { records.append($0.record) }
        #expect(records.count == 1)
        return try #require(records.first)
    }

    static func withoutFlashAlias(_ alias: String, in table: PriceTable) throws -> PriceTable {
        var object = try #require(try JSONSerialization.jsonObject(with: table.data) as? [String: Any])
        var models = try #require(object["models"] as? [[String: Any]])
        let index = try #require(models.firstIndex { $0["id"] as? String == "deepseek-flash" })
        models[index]["aliases"] = (models[index]["aliases"] as? [String])?.filter { $0 != alias }
        object["models"] = models
        let tests = try #require(object["tests"] as? [[String: Any]])
        object["tests"] = tests.filter { $0["model"] as? String != alias }
        object["version"] = table.version - 1
        return try PriceTable.load(JSONSerialization.data(withJSONObject: object)).get()
    }
}
