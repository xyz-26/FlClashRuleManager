import Foundation
import Testing
@testable import FlClashRuleManagerCore

@Suite("NodeProbeTests")
struct NodeProbeTests {
    @Test func parseCloudflareTrace() {
        let trace = """
        fl=1279f68
        h=www.cloudflare.com
        ip=104.218.233.77
        colo=SEA
        loc=us
        warp=off
        """
        let parsed = DriftProbeRunner.parseCloudflareTrace(trace)
        #expect(parsed.ip == "104.218.233.77")
        #expect(parsed.colo == "SEA")
        #expect(parsed.loc == "US")
        #expect(parsed.warp == "off")
    }

    @Test func parseGoogleTermsCountry() {
        let html = """
        <div>Country version:</span><span>China</span><span>What’s covered in these terms</span></div>
        """
        let parsed = DriftProbeRunner.parseGoogleTermsCountry(html)
        #expect(parsed.rawLabel == "China")
        #expect(parsed.countryCode == "CN")

        let usHtml = """
        <a data-name="country-version">Country version:</a><p>United States</p>
        """
        let usParsed = DriftProbeRunner.parseGoogleTermsCountry(usHtml)
        #expect(usParsed.rawLabel == "United States")
        #expect(usParsed.countryCode == "US")
    }

    @Test func parseGeminiRegion() {
        let escaped = #"window.WIZ_global_data = {"vXmutd":"%.@.\"FR\",\"ZZ\",\"D8w7IQ\u003d\u003d\"]"};"#
        #expect(DriftProbeRunner.parseGeminiRegion(escaped) == "FR")

        let fallback = #"[1,2,1,200,"USA",0]"#
        #expect(DriftProbeRunner.parseGeminiRegion(fallback) == "US")
    }

    @Test func evaluateDiagnosisSplitAndDrift() {
        let items: [DriftProbeItemResult] = [
            DriftProbeItemResult(
                id: "cf-main", name: "主出口", url: "https://www.cloudflare.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 800,
                egressIP: "104.218.233.77", countryCode: "US", rawCountryLabel: "US", colo: "SEA", isBaseline: true
            ),
            DriftProbeItemResult(
                id: "chatgpt-trace", name: "ChatGPT", url: "https://chatgpt.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 900,
                egressIP: "15.204.59.33", countryCode: "US", rawCountryLabel: "US", colo: "SEA"
            ),
            DriftProbeItemResult(
                id: "google-terms", name: "Google 归属国", url: "https://policies.google.com/terms",
                kind: .googleTermsCountry, succeeded: true, httpStatus: 200, latencyMs: 1200,
                countryCode: "CN", rawCountryLabel: "China"
            ),
            DriftProbeItemResult(
                id: "gemini-app", name: "Gemini", url: "https://gemini.google.com/app",
                kind: .geminiRegion, succeeded: true, httpStatus: 200, latencyMs: 1300,
                countryCode: "FR", rawCountryLabel: "FR"
            )
        ]

        let summary = DriftProbeRunner.evaluateDiagnosis(
            items: items,
            proxyURL: "http://127.0.0.1:7890",
            activeNodeName: "L2|美国专线01",
            activeMode: "global"
        )
        #expect(summary.hasSplitRouting)
        #expect(!summary.hasCrossRegionSplitRouting)
        #expect(summary.splitEgressIPs == ["15.204.59.33"])
        #expect(summary.isGoogleRestrictedToCN)
        #expect(summary.hasRegionDrift)
        #expect(summary.distinctCountries == ["CN", "FR", "US"])
        #expect(!summary.isHealthy)

        // Same-region split only -> orange (.warn / .drifted), not red
        let sameRegionItems: [DriftProbeItemResult] = [
            DriftProbeItemResult(
                id: "cf-main", name: "主出口", url: "https://www.cloudflare.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 400,
                egressIP: "1.1.1.1", countryCode: "US", isBaseline: true
            ),
            DriftProbeItemResult(
                id: "chatgpt-trace", name: "ChatGPT", url: "https://chatgpt.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 420,
                egressIP: "2.2.2.2", countryCode: "US"
            )
        ]
        let sameSummary = DriftProbeRunner.evaluateDiagnosis(
            items: sameRegionItems, proxyURL: "http://127.0.0.1:7890", activeNodeName: "Node", activeMode: "probe"
        )
        #expect(sameSummary.hasSplitRouting)
        #expect(!sameSummary.hasCrossRegionSplitRouting)
        let sameEntry = NodeBucketEntryState(nodeName: "Node", driftReport: sameSummary)
        #expect(sameEntry.splitState == .warn)
        #expect(sameEntry.overallHealth == .drifted)

        // Cross-region split -> red (.bad / .issue)
        let crossRegionItems: [DriftProbeItemResult] = [
            DriftProbeItemResult(
                id: "cf-main", name: "主出口", url: "https://www.cloudflare.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 400,
                egressIP: "1.1.1.1", countryCode: "US", isBaseline: true
            ),
            DriftProbeItemResult(
                id: "chatgpt-trace", name: "ChatGPT", url: "https://chatgpt.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 420,
                egressIP: "3.3.3.3", countryCode: "JP"
            )
        ]
        let crossSummary = DriftProbeRunner.evaluateDiagnosis(
            items: crossRegionItems, proxyURL: "http://127.0.0.1:7890", activeNodeName: "Node", activeMode: "probe"
        )
        #expect(crossSummary.hasCrossRegionSplitRouting)
        let crossEntry = NodeBucketEntryState(nodeName: "Node", driftReport: crossSummary)
        #expect(crossEntry.splitState == .bad)
        #expect(crossEntry.overallHealth == .issue)
    }

    @Test func evaluateDiagnosisCleanNode() {
        let items: [DriftProbeItemResult] = [
            DriftProbeItemResult(
                id: "cf-main", name: "主出口", url: "https://www.cloudflare.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 400,
                egressIP: "1.2.3.4", countryCode: "US", isBaseline: true
            ),
            DriftProbeItemResult(
                id: "chatgpt-trace", name: "ChatGPT", url: "https://chatgpt.com/cdn-cgi/trace",
                kind: .cloudflareTrace, succeeded: true, httpStatus: 200, latencyMs: 450,
                egressIP: "1.2.3.4", countryCode: "US"
            ),
            DriftProbeItemResult(
                id: "google-terms", name: "Google 归属地区", url: "https://policies.google.com/terms",
                kind: .googleTermsCountry, succeeded: true, httpStatus: 200, latencyMs: 500,
                countryCode: "US", rawCountryLabel: "United States"
            ),
            DriftProbeItemResult(
                id: "gemini-app", name: "Gemini", url: "https://gemini.google.com/app",
                kind: .geminiRegion, succeeded: true, httpStatus: 200, latencyMs: 520,
                countryCode: "US"
            )
        ]

        let summary = DriftProbeRunner.evaluateDiagnosis(
            items: items,
            proxyURL: "http://127.0.0.1:7890",
            activeNodeName: "Clean-US",
            activeMode: "rule"
        )
        #expect(!summary.hasSplitRouting)
        #expect(!summary.hasCrossRegionSplitRouting)
        #expect(!summary.isGoogleRestrictedToCN)
        #expect(!summary.hasRegionDrift)
        #expect(summary.isHealthy)
    }

    @Test func unlockTestsAdapterParsesEnvelopeWithPartialError() throws {
        let raw = """
        {"schema_version":"goecs.unlocktests/v1","results":[{"name":"ChatGPT","status":"Timeout","error":"timeout","ip_version":"ipv4"},{"name":"Claude","status":"Banned","error":"blocked","ip_version":"ipv4"},{"name":"Perplexity AI","status":"Yes","region":"us","ip_version":"ipv4"},{"name":"Grok","status":"Yes","region":"us","unlock_type":"Via DNS","ip_version":"ipv4"}],"error":"context deadline exceeded"}
        """
        let parsed = try UnlockTestsAdapter.parseStructuredJSON(raw)
        #expect(parsed.results.count == 4)
        #expect(parsed.envelopeError == "context deadline exceeded")
        let byName = Dictionary(uniqueKeysWithValues: parsed.results.map { ($0.name, $0) })
        #expect(byName["ChatGPT"]?.status == .networkError)
        #expect(byName["Claude"]?.status == .banned)
        #expect(byName["Perplexity AI"]?.status == .yes)
        #expect(byName["Perplexity AI"]?.region == "US")
        #expect(byName["Grok"]?.unlockType == "Via DNS")
    }

    @Test func persistedConfigBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "controllerURL": "http://127.0.0.1:9090",
          "controllerSecret": "abc",
          "bucketOrder": ["DIRECT"],
          "appRules": [],
          "generalRules": []
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PersistedConfig.self, from: legacyJSON)
        #expect(decoded.probeProxyOverride == "")
        #expect(decoded.unlockTestsCustomPath == "")
        #expect(decoded.unlockTestsCustomDownloadURL == "")
    }

    @Test func probeTimeFormatter() {
        let now = Date(timeIntervalSince1970: 1_798_600_000)

        let justNow = now.addingTimeInterval(-15)
        #expect(ProbeTimeFormatter.relativeLabel(justNow, now: now) == "刚刚")
        #expect(!ProbeTimeFormatter.isStale(justNow, now: now))

        let fiveMinAgo = now.addingTimeInterval(-5 * 60)
        #expect(ProbeTimeFormatter.relativeLabel(fiveMinAgo, now: now) == "5 分钟前")
        #expect(!ProbeTimeFormatter.isStale(fiveMinAgo, now: now))

        let twoHoursAgo = now.addingTimeInterval(-2 * 3600)
        #expect(ProbeTimeFormatter.relativeLabel(twoHoursAgo, now: now) == "2 小时前")
        #expect(ProbeTimeFormatter.isStale(twoHoursAgo, now: now))

        let threeDaysAgo = now.addingTimeInterval(-3 * 86400)
        #expect(ProbeTimeFormatter.relativeLabel(threeDaysAgo, now: now) == "3 天前")
        #expect(ProbeTimeFormatter.isStale(threeDaysAgo, now: now))
        #expect(ProbeTimeFormatter.fullLabel(threeDaysAgo, now: now).contains("3 天前"))
    }

    @MainActor
    @Test func probeCachePersistenceAndActiveNodeIsolation() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("frm-probe-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = NodeProbeStore(dataDirectory: tempDir)
        store1.runtimeInfo = ClashRuntimeInfo(
            mode: "rule",
            mixedPort: 7890,
            httpPort: 7890,
            socksPort: 7891,
            activeExitChain: ["Proxy", "Node-A"],
            activeNodeName: "Node-A"
        )
        let reportA = DriftDiagnosisSummary(
            checkedAt: Date(timeIntervalSince1970: 1_798_600_000),
            proxyURL: "http://127.0.0.1:7890",
            activeNodeName: "Node-A",
            activeMode: "rule",
            baselineIP: "1.2.3.4",
            baselineCountry: "US",
            hasSplitRouting: false,
            splitEgressIPs: [],
            isGoogleRestrictedToCN: false,
            hasRegionDrift: false,
            distinctCountries: ["US"],
            headline: "正常一致",
            items: [
                DriftProbeItemResult(
                    id: "cf-main",
                    name: "主出口",
                    url: "https://www.cloudflare.com/cdn-cgi/trace",
                    kind: .cloudflareTrace,
                    succeeded: true,
                    httpStatus: 200,
                    latencyMs: 120,
                    egressIP: "1.2.3.4",
                    countryCode: "US",
                    isBaseline: true
                )
            ]
        )
        let aiA = [AIVendorProbeResult(id: "chatgpt", name: "ChatGPT", status: .yes, region: "US")]
        let aiChecked = Date(timeIntervalSince1970: 1_798_600_005)
        store1.upsertDriftCache(for: "Node-A", report: reportA)
        store1.upsertAICache(for: "Node-A", results: aiA, envelopeError: nil, checkedAt: aiChecked)

        #expect(FileManager.default.fileExists(atPath: store1.probeCacheFileURL.path))
        #expect(store1.cachedNodeCount == 1)

        // Reload in a brand new store instance
        let store2 = NodeProbeStore(dataDirectory: tempDir)
        #expect(store2.cachedNodeCount == 1)
        #expect(store2.bucketEntries["Node-A"]?.driftReport?.baselineIP == "1.2.3.4")
        #expect(store2.bucketEntries["Node-A"]?.aiResults.count == 1)

        // Switch to Node-B (untested) -> must clear active top-level results
        store2.runtimeInfo = ClashRuntimeInfo(
            mode: "rule",
            mixedPort: 7890,
            httpPort: 7890,
            socksPort: 7891,
            activeExitChain: ["Proxy", "Node-B"],
            activeNodeName: "Node-B"
        )
        store2.syncActiveNodeFromCache()
        #expect(store2.driftReport == nil)
        #expect(store2.aiResults.isEmpty)
        #expect(store2.aiCheckedAt == nil)

        // Switch back to Node-A -> restores cached report & AI results
        store2.runtimeInfo = ClashRuntimeInfo(
            mode: "rule",
            mixedPort: 7890,
            httpPort: 7890,
            socksPort: 7891,
            activeExitChain: ["Proxy", "Node-A"],
            activeNodeName: "Node-A"
        )
        store2.syncActiveNodeFromCache()
        #expect(store2.driftReport?.baselineIP == "1.2.3.4")
        #expect(store2.aiResults.first?.name == "ChatGPT")
        #expect(store2.aiCheckedAt == aiChecked)

        // Clear cache -> removes file and clears memory
        store2.clearProbeCache()
        #expect(store2.cachedNodeCount == 0)
        #expect(store2.bucketEntries.isEmpty)
        #expect(store2.driftReport == nil)
        #expect(store2.aiResults.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store2.probeCacheFileURL.path))
    }
}
