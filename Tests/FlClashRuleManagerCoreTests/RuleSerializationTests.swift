import XCTest
@testable import FlClashRuleManagerCore

final class RuleSerializationTests: XCTestCase {
    func testAppRuleSimpleSerialization() {
        let rule = AppRule(
            displayName: "Telegram",
            appBundlePath: "/Applications/Telegram.app",
            matchMode: .processPathWildcard,
            content: "/Applications/Telegram.app/*",
            target: "DIRECT"
        )
        XCTAssertEqual(
            ProviderNaming.classicalRuleLine(for: rule),
            "PROCESS-PATH-WILDCARD,/Applications/Telegram.app/*"
        )
    }

    func testAppRuleWithAndNotAndIPv6Conditions() {
        let rule = AppRule(
            displayName: "WeChat",
            appBundlePath: "/Applications/WeChat.app",
            matchMode: .processPathWildcard,
            content: "/Applications/WeChat.app/*",
            target: "REJECT",
            subConditions: [
                AppSubCondition(kind: .ipCidr6, value: "::/0", negated: false, noResolve: true),
                AppSubCondition(kind: .ipCidr, value: "100.64.0.0/10", negated: true, noResolve: true)
            ]
        )
        XCTAssertEqual(
            ProviderNaming.classicalRuleLine(for: rule),
            "AND,((PROCESS-PATH-WILDCARD,/Applications/WeChat.app/*),(IP-CIDR6,::/0,no-resolve),(NOT,((IP-CIDR,100.64.0.0/10,no-resolve))))"
        )
    }

    func testRuleValidator() {
        let validApp = AppRule(
            displayName: "Edge",
            matchMode: .processPathWildcard,
            content: "/Applications/Microsoft Edge.app/*",
            target: "DIRECT",
            subConditions: [
                AppSubCondition(kind: .ipCidr6, value: "::/0", negated: false, noResolve: true),
                AppSubCondition(kind: .dstPort, value: "443", negated: false)
            ]
        )
        XCTAssertTrue(RuleValidator.validate(appRule: validApp).isEmpty)

        let badRegex = AppRule(displayName: "bad", matchMode: .processNameRegex, content: "[unclosed", target: "DIRECT")
        XCTAssertFalse(RuleValidator.validate(appRule: badRegex).isEmpty)

        let badComma = AppRule(displayName: "bad", matchMode: .processName, content: "foo,bar", target: "DIRECT")
        XCTAssertFalse(RuleValidator.validate(appRule: badComma).isEmpty)

        let badAnd = GeneralRule(action: .and, content: "((NETWORK,UDP)", target: "REJECT-DROP")
        XCTAssertFalse(RuleValidator.validate(generalRule: badAnd).isEmpty)

        let badCidr = GeneralRule(action: .ipCidr, content: "10.0.0.1", target: "DIRECT")
        XCTAssertFalse(RuleValidator.validate(generalRule: badCidr).isEmpty)

        let validAnd = GeneralRule(action: .and, content: "((NETWORK,UDP),(DST-PORT,443))", target: "REJECT-DROP")
        XCTAssertTrue(RuleValidator.validate(generalRule: validAnd).isEmpty)
    }

    func testGeneralRuleSerialization() {
        let ipRule = GeneralRule(action: .ipCidr, content: "100.64.0.0/10", target: "DIRECT", noResolve: true, src: false)
        XCTAssertEqual(ProviderNaming.classicalRuleLine(for: ipRule), "IP-CIDR,100.64.0.0/10,no-resolve")

        let srcIpRule = GeneralRule(action: .ipCidr, content: "192.168.1.0/24", target: "DIRECT", noResolve: true, src: true)
        XCTAssertEqual(ProviderNaming.classicalRuleLine(for: srcIpRule), "IP-CIDR,192.168.1.0/24,src,no-resolve")

        let domainRule = GeneralRule(action: .domainSuffix, content: "github.com", target: "Proxy", noResolve: true)
        XCTAssertEqual(ProviderNaming.classicalRuleLine(for: domainRule), "DOMAIN-SUFFIX,github.com")
    }

    func testYAMLEscapingAndEmptyPayload() {
        XCTAssertEqual(ProviderNaming.generateRulesetYAML(lines: []), "payload: []\n")
        let yaml = ProviderNaming.generateRulesetYAML(lines: [
            "PROCESS-PATH-WILDCARD,/Applications/Bob's App.app/*"
        ])
        XCTAssertEqual(yaml, "payload:\n  - 'PROCESS-PATH-WILDCARD,/Applications/Bob''s App.app/*'\n")
    }

    func testMatchesConnectionAndExtractAppBundleRoot() {
        let helper = "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Versions/159.0/Helpers/Microsoft Edge Helper (Aperitif).app/Contents/MacOS/Microsoft Edge Helper (Aperitif)"
        XCTAssertEqual(AppScanner.extractAppBundleRoot(from: helper), "/Applications/Microsoft Edge.app")
        XCTAssertNil(AppScanner.extractAppBundleRoot(from: "/opt/homebrew/bin/curl"))

        let conn = ClashConnection(
            id: "c1",
            process: "Microsoft Edge Helper (Aperitif)",
            processPath: helper,
            network: "TCP",
            host: "example.com",
            destinationIP: "",
            destinationPort: "443",
            rule: "RuleSet",
            rulePayload: "frm-direct",
            chains: ["DIRECT"],
            uploadBytes: 0,
            downloadBytes: 0
        )
        let rule = AppRule(displayName: "Edge", matchMode: .processPathWildcard, content: "/Applications/Microsoft Edge.app/*", target: "DIRECT")
        XCTAssertTrue(ProviderNaming.matchesConnection(conn, rule: rule))
    }

    func testPersistedConfigBackwardCompatibility() throws {
        let legacyJSON = #"{"controllerURL":"http://127.0.0.1:9090","controllerSecret":"","bucketOrder":["DIRECT"],"appRules":[],"generalRules":[]}"#
        let decoded = try JSONDecoder().decode(PersistedConfig.self, from: legacyJSON.data(using: .utf8)!)
        XCTAssertTrue(decoded.closeAffectedConnectionsOnApply)
    }

    func testAutoBinderHelpers() throws {
        XCTAssertEqual(FlClashAutoBinder.normalizeControllerURL(":9090"), "http://127.0.0.1:9090")
        XCTAssertEqual(FlClashAutoBinder.normalizeControllerURL("0.0.0.0:9090"), "http://127.0.0.1:9090")

        let emptyRaw = #"{"patchClashConfig":{"external-controller":"","secret":""},"appSettingProps":{"autoRun":false}}"#
        let (patched, s1) = try FlClashAutoBinder.patchFlutterConfigJSON(emptyRaw)
        XCTAssertTrue(s1.wasModified)
        XCTAssertEqual(s1.secret.count, 32)
        XCTAssertTrue(patched.contains("127.0.0.1:9090"))
        XCTAssertTrue(patched.contains(#""autoRun":false"#))

        let yaml = """
        rule-providers:
          frm-direct:
            type: "file"
            path: "/tmp/a42b"
          other-provider:
            type: "file"
            path: "/tmp/ignore"
        rules:
          - "MATCH,DIRECT"
        """
        let parsed = FlClashAutoBinder.parseFrmProviderPaths(fromYAML: yaml)
        XCTAssertEqual(parsed, ["frm-direct": "/tmp/a42b"])
    }

    @MainActor
    func testExportStripsSecretByDefault() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)
        store.config.controllerSecret = "super-secret-value"
        let exported = try store.exportConfigData(includeSecret: false)
        let decoded = try JSONDecoder().decode(PersistedConfig.self, from: exported)
        XCTAssertEqual(decoded.controllerSecret, "")
    }

    @MainActor
    func testImportPreservesLocalSecretWhenBlank() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)
        store.config.controllerURL = "http://127.0.0.1:9090"
        store.config.controllerSecret = "existing-secret"
        store.addAppRule(AppRule(displayName: "Edge", matchMode: .processName, content: "Edge", target: "DIRECT"))
        let exported = try store.exportConfigData(includeSecret: false)

        try store.importConfig(from: exported)
        XCTAssertEqual(store.config.controllerSecret, "existing-secret")
        XCTAssertEqual(store.config.controllerURL, "http://127.0.0.1:9090")
        XCTAssertTrue(store.hasUnsavedChanges)
    }

    @MainActor
    func testConflictDetectionAndUndoLastDelete() {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-undo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)

        let r1 = AppRule(displayName: "Edge 1", matchMode: .processName, content: "Microsoft Edge", target: "DIRECT")
        let r2 = AppRule(displayName: "Curl", matchMode: .processName, content: "curl", target: "DIRECT")
        let r3 = AppRule(displayName: "Edge 2", matchMode: .processName, content: "microsoft edge", target: "REJECT")
        let r4 = AppRule(
            displayName: "Edge OpenAI",
            matchMode: .processName,
            content: "Microsoft Edge",
            target: "Proxy",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "openai.com")]
        )
        let r5 = AppRule(
            displayName: "Edge GitHub",
            matchMode: .processName,
            content: "Microsoft Edge",
            target: "DIRECT",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "github.com")]
        )
        let r6 = AppRule(
            displayName: "Edge OpenAI Dup",
            matchMode: .processName,
            content: "microsoft edge",
            target: "DIRECT",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "OPENAI.COM")]
        )
        store.addAppRules([r1, r2, r3, r4, r5, r6])

        XCTAssertEqual(store.conflictingAppRuleIds, Set([r1.id, r3.id, r4.id, r6.id]))

        store.deleteAppRule(id: r2.id)
        XCTAssertTrue(store.canUndoDelete)
        XCTAssertEqual(store.config.appRules.count, 5)

        store.undoLastDelete()
        XCTAssertFalse(store.canUndoDelete)
        XCTAssertEqual(store.config.appRules.count, 6)
        XCTAssertEqual(store.config.appRules[1].id, r2.id)
    }

    @MainActor
    func testSeparateTailscaleAndEasyTierPresets() {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-presets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)

        XCTAssertEqual(store.addPresetTailscaleDirect(), 2)
        XCTAssertEqual(store.addPresetTailscaleDirect(), 0)
        XCTAssertEqual(store.config.generalRules.count, 2)
        XCTAssertTrue(store.config.generalRules.contains { $0.action == .ipCidr && $0.content == "100.64.0.0/10" })
        XCTAssertTrue(store.config.generalRules.contains { $0.action == .ipCidr6 && $0.content == "fd7a:115c:a1e0::/48" })

        XCTAssertEqual(store.addPresetEasyTierDirect(), 1)
        XCTAssertEqual(store.addPresetEasyTierDirect(), 0)
        XCTAssertEqual(store.config.generalRules.count, 3)
        XCTAssertTrue(store.config.generalRules.contains { $0.action == .ipCidr && $0.content == "10.126.126.0/24" })
    }

    func testRuleValidatorStrictIPv6MultiPortWhitespaceAndParens() {
        // Invalid IPv6 / IPv4 CIDRs
        XCTAssertFalse(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: "foo:bar/64", target: "DIRECT")).isEmpty)
        XCTAssertFalse(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: ":::/64", target: "DIRECT")).isEmpty)
        XCTAssertFalse(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr, content: "01.02.03.04/24", target: "DIRECT")).isEmpty)
        // Valid IPv6 CIDRs
        XCTAssertTrue(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: "2409::/16", target: "DIRECT")).isEmpty)
        XCTAssertTrue(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: "::/0", target: "DIRECT")).isEmpty)
        // Domain whitespace
        XCTAssertFalse(RuleValidator.validate(generalRule: GeneralRule(action: .domain, content: "example .com", target: "DIRECT")).isEmpty)
        // Port lists and ranges
        XCTAssertFalse(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "9000-8000", target: "DIRECT")).isEmpty)
        XCTAssertTrue(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "80/443/8080", target: "DIRECT")).isEmpty)
        XCTAssertTrue(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "443/80", target: "DIRECT")).isEmpty)
        XCTAssertTrue(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "80/443/8000-8100", target: "DIRECT")).isEmpty)
        // Parentheses with sub-conditions
        let unbalancedApp = AppRule(
            displayName: "Bad",
            matchMode: .processPathWildcard,
            content: "/Applications/App (Beta/*",
            target: "DIRECT",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "openai.com")]
        )
        XCTAssertFalse(RuleValidator.validate(appRule: unbalancedApp).isEmpty)

        let balancedApp = AppRule(
            displayName: "Edge Helper",
            matchMode: .processPathWildcard,
            content: "/Applications/Edge Helper (Renderer).app/*",
            target: "DIRECT",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "openai.com")]
        )
        XCTAssertTrue(RuleValidator.validate(appRule: balancedApp).isEmpty)
    }

    func testSQLiteSchemaProbingWithTempDatabase() throws {
        let tmpDB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-schema-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmpDB) }

        let sql = """
        CREATE TABLE profiles (id INTEGER PRIMARY KEY, script_id INTEGER, extend_type TEXT);
        CREATE TABLE scripts (id INTEGER PRIMARY KEY, label TEXT, last_update_time INTEGER, url TEXT, "order" INTEGER);
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        proc.arguments = [tmpDB.path, sql]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)

        let profileCols = try FlClashAutoBinder.profilesTableColumns(databasePath: tmpDB.path)
        XCTAssertTrue(profileCols.contains("script_id"))
        XCTAssertTrue(profileCols.contains("extend_type"))

        let scriptCols = try FlClashAutoBinder.scriptsTableColumns(databasePath: tmpDB.path)
        XCTAssertTrue(Set(["id", "label", "last_update_time", "url", "order"]).isSubset(of: scriptCols))
    }

    func testDemandMountedNodeParityWithNodeJS() throws {
        let selectedNode = "L1|台湾01|中转|流媒体|4x"
        let groups = ["Proxy", "节点选择"]
        let nodes = [selectedNode, "L1|新加坡01|unused"]
        let script = ProviderNaming.generateBridgeScript(
            rulesetsDir: "/tmp/frm-test",
            bucketOrder: ["REJECT-DROP", "REJECT", "DIRECT", selectedNode]
        )
        let tmpScript = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-parity-\(UUID().uuidString).js")
        defer { try? FileManager.default.removeItem(at: tmpScript) }

        let groupsJSON = String(data: try JSONEncoder().encode(groups.map { ["name": $0] }), encoding: .utf8)!
        let proxiesJSON = String(data: try JSONEncoder().encode(nodes.map { ["name": $0] }), encoding: .utf8)!
        let harness = script + "\nconst out = main({ 'proxy-groups': \(groupsJSON), proxies: \(proxiesJSON), rules: ['MATCH,DIRECT'] });\nconsole.log(JSON.stringify(out.rules));\n"
        try harness.write(to: tmpScript, atomically: true, encoding: .utf8)

        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        which.arguments = ["which", "node"]
        let wp = Pipe()
        which.standardOutput = wp
        try which.run()
        which.waitUntilExit()
        guard which.terminationStatus == 0,
              let nodePath = String(data: wp.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !nodePath.isEmpty else {
            throw XCTSkip("node not available")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = [tmpScript.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)

        let jsRules = try JSONSerialization.jsonObject(with: outPipe.fileHandleForReading.readDataToEndOfFile()) as! [String]
        let expectedTargets = ["REJECT-DROP", "REJECT", "DIRECT", selectedNode, "Proxy", "节点选择"]
        let expectedRules = expectedTargets.map { "RULE-SET,\(ProviderNaming.providerId(for: $0)),\($0)" } + ["MATCH,DIRECT"]
        XCTAssertEqual(jsRules, expectedRules)
    }
}
