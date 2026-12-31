import Foundation
import Testing
@testable import FlClashRuleManagerCore

@Suite("RuleSerializationTests")
struct RuleSerializationTests {
    private static func resolvedNodePath() -> String? {
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        which.arguments = ["which", "node"]
        let pipe = Pipe()
        which.standardOutput = pipe
        which.standardError = Pipe()
        guard (try? which.run()) != nil else { return nil }
        which.waitUntilExit()
        guard which.terminationStatus == 0,
              let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return nil
        }
        return path
    }

    @Test func appRuleSimpleSerialization() {
        let rule = AppRule(
            displayName: "Telegram",
            appBundlePath: "/Applications/Telegram.app",
            matchMode: .processPathWildcard,
            content: "/Applications/Telegram.app/*",
            target: "DIRECT"
        )
        #expect(
            ProviderNaming.classicalRuleLine(for: rule) == "PROCESS-PATH-WILDCARD,/Applications/Telegram.app/*"
        )
    }

    @Test func appRuleWithAndNotAndIPv6Conditions() {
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
        #expect(
            ProviderNaming.classicalRuleLine(for: rule) ==
                "AND,((PROCESS-PATH-WILDCARD,/Applications/WeChat.app/*),(IP-CIDR6,::/0,no-resolve),(NOT,((IP-CIDR,100.64.0.0/10,no-resolve))))"
        )
    }

    @Test func ruleValidator() {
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
        #expect(RuleValidator.validate(appRule: validApp).isEmpty)

        let badRegex = AppRule(displayName: "bad", matchMode: .processNameRegex, content: "[unclosed", target: "DIRECT")
        #expect(!RuleValidator.validate(appRule: badRegex).isEmpty)

        let badComma = AppRule(displayName: "bad", matchMode: .processName, content: "foo,bar", target: "DIRECT")
        #expect(!RuleValidator.validate(appRule: badComma).isEmpty)

        let badAnd = GeneralRule(action: .and, content: "((NETWORK,UDP)", target: "REJECT-DROP")
        #expect(!RuleValidator.validate(generalRule: badAnd).isEmpty)

        let badCidr = GeneralRule(action: .ipCidr, content: "10.0.0.1", target: "DIRECT")
        #expect(!RuleValidator.validate(generalRule: badCidr).isEmpty)

        let validAnd = GeneralRule(action: .and, content: "((NETWORK,UDP),(DST-PORT,443))", target: "REJECT-DROP")
        #expect(RuleValidator.validate(generalRule: validAnd).isEmpty)
    }

    @Test func generalRuleSerialization() {
        let ipRule = GeneralRule(action: .ipCidr, content: "100.64.0.0/10", target: "DIRECT", noResolve: true, src: false)
        #expect(ProviderNaming.classicalRuleLine(for: ipRule) == "IP-CIDR,100.64.0.0/10,no-resolve")

        let srcIpRule = GeneralRule(action: .ipCidr, content: "192.168.1.0/24", target: "DIRECT", noResolve: true, src: true)
        #expect(ProviderNaming.classicalRuleLine(for: srcIpRule) == "IP-CIDR,192.168.1.0/24,src,no-resolve")

        let domainRule = GeneralRule(action: .domainSuffix, content: "github.com", target: "Proxy", noResolve: true)
        #expect(ProviderNaming.classicalRuleLine(for: domainRule) == "DOMAIN-SUFFIX,github.com")
    }

    @Test func yamlEscapingAndEmptyPayload() {
        #expect(ProviderNaming.generateRulesetYAML(lines: []) == "payload: []\n")
        let yaml = ProviderNaming.generateRulesetYAML(lines: [
            "PROCESS-PATH-WILDCARD,/Applications/Bob's App.app/*"
        ])
        #expect(yaml == "payload:\n  - 'PROCESS-PATH-WILDCARD,/Applications/Bob''s App.app/*'\n")
    }

    @Test func matchesConnectionAndExtractAppBundleRoot() {
        let helper = "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Versions/159.0/Helpers/Microsoft Edge Helper (Aperitif).app/Contents/MacOS/Microsoft Edge Helper (Aperitif)"
        #expect(AppScanner.extractAppBundleRoot(from: helper) == "/Applications/Microsoft Edge.app")
        #expect(AppScanner.extractAppBundleRoot(from: "/opt/homebrew/bin/curl") == nil)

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
        #expect(ProviderNaming.matchesConnection(conn, rule: rule))
    }

    @Test func cleanPastedPathAndMakeRuleFromPath() {
        #expect(AppScanner.cleanPastedPath("  \"/Applications/My App.app\"  ") == "/Applications/My App.app")
        #expect(AppScanner.cleanPastedPath("/Applications/My\\ App.app/Contents/MacOS/App") == "/Applications/My App.app/Contents/MacOS/App")

        let appRule = AppScanner.makeRuleFromPath("\"/Applications/Telegram.app\"", target: "DIRECT")
        #expect(appRule?.matchMode == .processPathWildcard)
        #expect(appRule?.content == "/Applications/Telegram.app/*")
        #expect(appRule?.displayName == "Telegram")

        let dirRule = AppScanner.makeRuleFromPath("/opt/my-tools/", target: "DIRECT")
        #expect(dirRule?.matchMode == .processPathWildcard)
        #expect(dirRule?.content == "/opt/my-tools/*")
        #expect(dirRule?.displayName == "my-tools")

        let binRule = AppScanner.makeRuleFromPath("/usr/local/bin/mycli", target: "Proxy")
        #expect(binRule?.matchMode == .processPath)
        #expect(binRule?.content == "/usr/local/bin/mycli")
        #expect(binRule?.displayName == "mycli")

        let winRule = AppScanner.makeRuleFromPath("\"C:\\Program Files\\Foo\\bar.exe\"", target: "DIRECT")
        #expect(winRule?.matchMode == .processPath)
        #expect(winRule?.content == "C:\\Program Files\\Foo\\bar.exe")
        #expect(winRule?.displayName == "bar")
    }

    @Test func persistedConfigBackwardCompatibility() throws {
        let legacyJSON = #"{"controllerURL":"http://127.0.0.1:9090","controllerSecret":"","bucketOrder":["DIRECT"],"appRules":[],"generalRules":[]}"#
        let decoded = try JSONDecoder().decode(PersistedConfig.self, from: legacyJSON.data(using: .utf8)!)
        #expect(decoded.closeAffectedConnectionsOnApply)
    }

    @Test func autoBinderHelpers() throws {
        #expect(FlClashAutoBinder.normalizeControllerURL(":9090") == "http://127.0.0.1:9090")
        #expect(FlClashAutoBinder.normalizeControllerURL("0.0.0.0:9090") == "http://127.0.0.1:9090")

        let emptyRaw = #"{"patchClashConfig":{"external-controller":"","secret":""},"appSettingProps":{"autoRun":false}}"#
        let (patched, s1) = try FlClashAutoBinder.patchFlutterConfigJSON(emptyRaw)
        #expect(s1.wasModified)
        #expect(s1.secret.count == 32)
        #expect(patched.contains("127.0.0.1:9090"))
        #expect(patched.contains(#""autoRun":false"#))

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
        #expect(parsed == ["frm-direct": "/tmp/a42b"])
    }

    @MainActor
    @Test func exportStripsSecretByDefault() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)
        store.config.controllerSecret = "super-secret-value"
        let exported = try store.exportConfigData(includeSecret: false)
        let decoded = try JSONDecoder().decode(PersistedConfig.self, from: exported)
        #expect(decoded.controllerSecret == "")
    }

    @MainActor
    @Test func importPreservesLocalSecretWhenBlank() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)
        store.config.controllerURL = "http://127.0.0.1:9090"
        store.config.controllerSecret = "existing-secret"
        store.addAppRule(AppRule(displayName: "Edge", matchMode: .processName, content: "Edge", target: "DIRECT"))
        let exported = try store.exportConfigData(includeSecret: false)

        try store.importConfig(from: exported)
        #expect(store.config.controllerSecret == "existing-secret")
        #expect(store.config.controllerURL == "http://127.0.0.1:9090")
        #expect(store.hasUnsavedChanges)
    }

    @MainActor
    @Test func conflictDetectionAndUndoLastDelete() {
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

        #expect(store.conflictingAppRuleIds == Set([r1.id, r3.id, r4.id, r6.id]))

        store.deleteAppRule(id: r2.id)
        #expect(store.canUndoDelete)
        #expect(store.config.appRules.count == 5)

        store.undoLastDelete()
        #expect(!store.canUndoDelete)
        #expect(store.config.appRules.count == 6)
        #expect(store.config.appRules[1].id == r2.id)
    }

    @MainActor
    @Test func separateTailscaleAndEasyTierPresets() {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-presets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)

        #expect(store.addPresetTailscaleDirect() == 2)
        #expect(store.addPresetTailscaleDirect() == 0)
        #expect(store.config.generalRules.count == 2)
        #expect(store.config.generalRules.contains { $0.action == .ipCidr && $0.content == "100.64.0.0/10" })
        #expect(store.config.generalRules.contains { $0.action == .ipCidr6 && $0.content == "fd7a:115c:a1e0::/48" })

        #expect(store.addPresetEasyTierDirect() == 1)
        #expect(store.addPresetEasyTierDirect() == 0)
        #expect(store.config.generalRules.count == 3)
        #expect(store.config.generalRules.contains { $0.action == .ipCidr && $0.content == "10.126.126.0/24" })
    }

    @Test func ruleValidatorStrictIPv6MultiPortWhitespaceAndParens() {
        // Invalid IPv6 / IPv4 CIDRs
        #expect(!RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: "foo:bar/64", target: "DIRECT")).isEmpty)
        #expect(!RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: ":::/64", target: "DIRECT")).isEmpty)
        #expect(!RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr, content: "01.02.03.04/24", target: "DIRECT")).isEmpty)
        // Valid IPv6 CIDRs
        #expect(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: "2409::/16", target: "DIRECT")).isEmpty)
        #expect(RuleValidator.validate(generalRule: GeneralRule(action: .ipCidr6, content: "::/0", target: "DIRECT")).isEmpty)
        // Domain whitespace
        #expect(!RuleValidator.validate(generalRule: GeneralRule(action: .domain, content: "example .com", target: "DIRECT")).isEmpty)
        // Port lists and ranges
        #expect(!RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "9000-8000", target: "DIRECT")).isEmpty)
        #expect(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "80/443/8080", target: "DIRECT")).isEmpty)
        #expect(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "443/80", target: "DIRECT")).isEmpty)
        #expect(RuleValidator.validate(generalRule: GeneralRule(action: .dstPort, content: "80/443/8000-8100", target: "DIRECT")).isEmpty)
        // Parentheses with sub-conditions
        let unbalancedApp = AppRule(
            displayName: "Bad",
            matchMode: .processPathWildcard,
            content: "/Applications/App (Beta/*",
            target: "DIRECT",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "openai.com")]
        )
        #expect(!RuleValidator.validate(appRule: unbalancedApp).isEmpty)

        let balancedApp = AppRule(
            displayName: "Edge Helper",
            matchMode: .processPathWildcard,
            content: "/Applications/Edge Helper (Renderer).app/*",
            target: "DIRECT",
            subConditions: [AppSubCondition(kind: .domainSuffix, value: "openai.com")]
        )
        #expect(RuleValidator.validate(appRule: balancedApp).isEmpty)
    }

    @Test func sqliteSchemaProbingWithTempDatabase() throws {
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
        #expect(proc.terminationStatus == 0)

        let profileCols = try FlClashAutoBinder.profilesTableColumns(databasePath: tmpDB.path)
        #expect(profileCols.contains("script_id"))
        #expect(profileCols.contains("extend_type"))

        let scriptCols = try FlClashAutoBinder.scriptsTableColumns(databasePath: tmpDB.path)
        #expect(Set(["id", "label", "last_update_time", "url", "order"]).isSubset(of: scriptCols))
    }

    @Test(.enabled(if: RuleSerializationTests.resolvedNodePath() != nil))
    func hiddenNodeSlotBridgeScriptParityWithNodeJS() throws {
        let nodePath = try #require(Self.resolvedNodePath())
        let nodeA = "L1|台湾01|中转|流媒体|4x"
        let nodeB = "L1|新加坡01|unused"
        let groups = ["Proxy", "节点选择"]
        let nodes = [nodeA, nodeB]
        let slotCount = 4
        let script = ProviderNaming.generateBridgeScript(
            rulesetsDir: "/tmp/frm-test",
            bucketOrder: ["REJECT-DROP", "REJECT", "DIRECT", "节点选择", "Proxy"],
            nodeSlotCount: slotCount,
            probeSlotCount: 4
        )
        let tmpScript = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-parity-\(UUID().uuidString).js")
        defer { try? FileManager.default.removeItem(at: tmpScript) }

        let groupsJSON = String(data: try JSONEncoder().encode(groups.map { ["name": $0] }), encoding: .utf8)!
        let proxiesJSON = String(data: try JSONEncoder().encode(nodes.map { ["name": $0] }), encoding: .utf8)!
        let harness = script + """

        const cfg = {
          'proxy-groups': \(groupsJSON),
          proxies: \(proxiesJSON),
          listeners: [{ name: 'user-custom', type: 'http', port: 19999, listen: '127.0.0.1' }],
          rules: ['MATCH,DIRECT']
        };
        const out1 = main(cfg);
        const out2 = main(out1);
        console.log(JSON.stringify({
          groups1: out1['proxy-groups'],
          groups2: out2['proxy-groups'],
          listeners1: out1.listeners,
          listeners2: out2.listeners,
          rules1: out1.rules,
          rules2: out2.rules,
          providers: Object.keys(out2['rule-providers'])
        }));
        """
        try harness.write(to: tmpScript, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = [tmpScript.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let obj = try JSONSerialization.jsonObject(with: outPipe.fileHandleForReading.readDataToEndOfFile()) as! [String: Any]
        let rules1 = obj["rules1"] as! [String]
        let rules2 = obj["rules2"] as! [String]
        let groups1 = obj["groups1"] as! [[String: Any]]
        let groups2 = obj["groups2"] as! [[String: Any]]
        let listeners1 = obj["listeners1"] as! [[String: Any]]
        let listeners2 = obj["listeners2"] as! [[String: Any]]
        let providers = Set(obj["providers"] as! [String])

        let expectedRules = [
            "RULE-SET,frm-reject-drop,REJECT-DROP",
            "RULE-SET,frm-reject,REJECT",
            "RULE-SET,frm-direct,DIRECT",
            "RULE-SET,frm-slot-1,FRM-Slot-1",
            "RULE-SET,frm-slot-2,FRM-Slot-2",
            "RULE-SET,frm-slot-3,FRM-Slot-3",
            "RULE-SET,frm-slot-4,FRM-Slot-4",
            "RULE-SET,\(ProviderNaming.providerId(for: "节点选择")),节点选择",
            "RULE-SET,\(ProviderNaming.providerId(for: "Proxy")),Proxy",
            "MATCH,DIRECT"
        ]
        #expect(rules1 == expectedRules)
        #expect(rules2 == expectedRules) // Idempotent
        #expect(groups1.count == groups.count + slotCount + 4)
        #expect(groups2.count == groups.count + slotCount + 4) // No duplicate slot/probe groups
        #expect(listeners1.count == 5) // 1 user listener + 4 probe listeners
        #expect(listeners2.count == 5)

        let slot1 = groups1.first { ($0["name"] as? String) == "FRM-Slot-1" }
        #expect(slot1?["type"] as? String == "select")
        #expect(slot1?["hidden"] as? Bool == true)
        #expect(slot1?["proxies"] as? [String] == ["DIRECT", nodeA, nodeB])

        let probe1 = groups1.first { ($0["name"] as? String) == "FRM-Probe-1" }
        #expect(probe1?["type"] as? String == "select")
        #expect(probe1?["hidden"] as? Bool == true)
        #expect(probe1?["proxies"] as? [String] == ["DIRECT", "Proxy", "节点选择", nodeA, nodeB])

        let listener1 = listeners1.first { ($0["name"] as? String) == "frm-probe-1" }
        #expect(listener1?["listen"] as? String == "127.0.0.1")
        #expect(listener1?["port"] as? Int == 17901)
        #expect(listener1?["proxy"] as? String == "FRM-Probe-1")

        #expect(providers.contains("frm-slot-1"))
        #expect(providers.contains("frm-slot-4"))
        #expect(!providers.contains("frm-probe-1"))
    }

    @MainActor
    @Test func nodeSlotAllocationSharingReclaimAndOverflow() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-slots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)
        store.config.nodeSlotCount = 2
        store.mountedSlotCount = 2
        store.availableProxyGroups = ["Proxy"]
        store.availableNodes = ["Node-A", "Node-B", "Node-C"]

        // Multiple rules targeting Node-A share slot 1
        store.addAppRule(AppRule(displayName: "App1", content: "/Applications/A.app/*", target: "Node-A"))
        store.addAppRule(AppRule(displayName: "App2", content: "/Applications/B.app/*", target: "Node-A"))
        store.addGeneralRule(GeneralRule(action: .domainSuffix, content: "openai.com", target: "Node-A"))
        store.recomputeUnmountedTargets()
        #expect(store.config.nodeSlotAssignments["Node-A"] == 1)
        #expect(store.config.nodeSlotAssignments.count == 1)
        #expect(store.overflowSingleNodeTargets.isEmpty)

        // Second distinct node grabs slot 2
        store.addAppRule(AppRule(displayName: "App3", content: "/Applications/C.app/*", target: "Node-B"))
        store.recomputeUnmountedTargets()
        #expect(store.config.nodeSlotAssignments["Node-B"] == 2)
        #expect(store.overflowSingleNodeTargets.isEmpty)

        // Third distinct node exceeds mountedSlotCount = 2 -> overflow
        store.addAppRule(AppRule(displayName: "App4", content: "/Applications/D.app/*", target: "Node-C"))
        store.recomputeUnmountedTargets()
        #expect(store.overflowSingleNodeTargets == ["Node-C"])

        // Disabling Node-A rules reclaims slot 1 and clears frm-slot-1.yaml
        for idx in store.config.appRules.indices where store.config.appRules[idx].target == "Node-A" {
            store.config.appRules[idx].enabled = false
        }
        for idx in store.config.generalRules.indices where store.config.generalRules[idx].target == "Node-A" {
            store.config.generalRules[idx].enabled = false
        }
        store.recomputeUnmountedTargets()
        #expect(store.config.nodeSlotAssignments["Node-A"] == nil)
        #expect(store.config.nodeSlotAssignments["Node-C"] == 1)
        #expect(store.overflowSingleNodeTargets.isEmpty)

        // Removing Node-B writes empty payload to slot 2
        store.config.appRules.removeAll { $0.target == "Node-B" }
        _ = try store.writeLocalArtifacts()
        let slot2YAML = try String(contentsOf: store.rulesetsDirectory.appendingPathComponent("frm-slot-2.yaml"), encoding: .utf8)
        #expect(slot2YAML == "payload: []\n")
    }

    @Test func legacyPersistedConfigDefaultsNodeSlots() throws {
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
        #expect(decoded.nodeSlotCount == ProviderNaming.defaultNodeSlotCount)
        #expect(decoded.nodeSlotAssignments == [:])
    }

    @MainActor
    @Test func corruptRulesJSONIsBackedUpNotOverwritten() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("frm-corrupt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let rulesURL = tmp.appendingPathComponent("rules.json")
        let badContent = "{not-valid-json".data(using: .utf8)!
        try badContent.write(to: rulesURL)

        let store = RuleStore(dataDirectory: tmp, enableFlClashIntegration: false)
        #expect(store.statusIsError)

        let files = try FileManager.default.contentsOfDirectory(atPath: tmp.path)
        let hasBackup = files.contains { $0.hasPrefix("rules.json.corrupt.") }
        #expect(hasBackup)

        let untouched = try Data(contentsOf: rulesURL)
        #expect(untouched == badContent)
    }
}
