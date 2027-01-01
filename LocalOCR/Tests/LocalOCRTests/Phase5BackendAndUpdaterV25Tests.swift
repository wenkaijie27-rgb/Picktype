import Foundation
import Testing
@testable import LocalOCRCore

@Suite("v2.5.0 Phase 5 · MCP Async Providers, Glossary Formatting, Updater & ProcessRunner")
struct Phase5BackendAndUpdaterV25Tests {
    // MARK: - 1. PicktypeLocalMCPServer Async Providers Off MainActor

    @Test("PicktypeLocalMCPServer invokes MainActor providers safely from detached background tasks")
    func mcpAsyncProvidersOffMainActor() async throws {
        let suite = "localocr.test.phase5.mcp.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let settings = await MainActor.run { AppSettings(defaults: UserDefaults(suiteName: suite)!) }
        let store = DiagnosticSessionStore(
            rootURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("picktype_p5_mcp_\(UUID().uuidString)", isDirectory: true)
        )
        defer { try? FileManager.default.removeItem(at: store.rootURL) }

        final class ProposalBox: @unchecked Sendable {
            private let lock = NSLock()
            var value: PicktypeFixPatchPreview?
            func set(_ v: PicktypeFixPatchPreview) { lock.withLock { value = v } }
            func get() -> PicktypeFixPatchPreview? { lock.withLock { value } }
        }
        let proposalBox = ProposalBox()

        let server = PicktypeLocalMCPServer(
            appVersion: "2.5.0",
            isLite: false,
            diagnosticsStore: store,
            settingsSnapshotProvider: {
                await MainActor.run { settings.makeSnapshot() }
            },
            modelsSummaryProvider: {
                await MainActor.run {
                    [["role": "fineOCR", "id": "mock-vlm", "runtime": "mlx"]]
                }
            },
            runtimeDiagnosticsProvider: {
                await MainActor.run { nil }
            },
            onProposalReceived: { preview in
                proposalBox.set(preview)
            }
        )

        let token = server.authToken
        let methods: [(String, String)] = [
            ("get_diagnostics", #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_diagnostics","arguments":{}}}"#),
            ("inspect_settings", #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"inspect_settings","arguments":{}}}"#),
            ("inspect_models", #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"inspect_models","arguments":{}}}"#),
            ("propose_fix_patch", #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"propose_fix_patch","arguments":{"patch_json":"{\"schemaVersion\":1,\"summary\":\"Adjust idle timeout\",\"settingsChanges\":{\"mlxIdleTimeoutMinutes\":15}}"}}}"#),
        ]

        // Invoke from a detached non-MainActor task to guarantee MainActor.assumeIsolated would have trapped.
        for (tool, body) in methods {
            let result = await Task.detached(priority: .userInitiated) {
                await server.routeHTTPRequest(
                    headerText: "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:47832\r\nAuthorization: Bearer \(token)",
                    body: Data(body.utf8)
                )
            }.value
            #expect(result.0 == "200 OK", "Expected 200 OK for \(tool)")
            let json = try JSONSerialization.jsonObject(with: result.1) as? [String: Any]
            let resObj = json?["result"] as? [String: Any]
            let respText = String(decoding: result.1, as: UTF8.self)
            #expect((resObj?["isError"] as? Bool) != true, "Unexpected tool error for \(tool): \(respText)")
        }

        #expect(proposalBox.get()?.diffs.contains(where: { $0.fieldKey == "mlxIdleTimeoutMinutes" }) == true)
    }

    // MARK: - 2. Glossary Formatting Without Mid-JSON Truncation

    @Test("TranslationService.formatGlossaryForPrompt packs complete JSON entries within maxChars")
    func glossaryFormattingNoMidJSONTruncation() {
        var dict: [String: String] = [:]
        for i in 0..<80 {
            dict[String(format: "Term%02d", i)] = String(format: "术语%02d_长解释文本内容", i)
        }
        let dictData = try! JSONSerialization.data(withJSONObject: dict)
        let dictJSON = String(decoding: dictData, as: UTF8.self)

        let formattedDict = TranslationService.formatGlossaryForPrompt(dictJSON, maxChars: 240)
        #expect(!formattedDict.isEmpty)
        #expect(formattedDict.count <= 240)
        #expect(!formattedDict.hasPrefix("{"))
        for line in formattedDict.components(separatedBy: .newlines) {
            #expect(line.contains(" -> "))
        }

        let arrObj: [[String: String]] = (0..<30).map {
            ["term": "Entity\($0)", "translation": "实体\($0)"]
        }
        let arrData = try! JSONSerialization.data(withJSONObject: arrObj)
        let arrJSON = String(decoding: arrData, as: UTF8.self)
        let formattedArr = TranslationService.formatGlossaryForPrompt(arrJSON, maxChars: 160)
        #expect(!formattedArr.isEmpty)
        #expect(formattedArr.count <= 160)
        for line in formattedArr.components(separatedBy: .newlines) {
            #expect(line.contains(" -> "))
        }
    }

    // MARK: - 3. AppUpdateManager Helpers & Pipe Deadlock Safety

    @Test("AppUpdateManager parses Content-Range totals and generates safe admin swap script")
    func updaterHelpersAndAdminScript() {
        #expect(AppUpdateManager.parseContentRangeTotal("bytes 0-0/12345678") == 12_345_678)
        #expect(AppUpdateManager.parseContentRangeTotal("bytes 0-0/*") == nil)
        #expect(AppUpdateManager.parseContentRangeTotal(nil) == nil)
        #expect(AppUpdateManager.parseContentRangeTotal("invalid") == nil)

        let script = AppUpdateManager.makeAtomicSwapAndRelaunchScript(
            oldPID: 4242,
            stagedAppPath: "/tmp/stage/Picktype.app",
            targetAppPath: "/Applications/Picktype.app",
            stagingDirPath: "/tmp/stage",
            needsAdmin: true,
            relaunchUser: "tester"
        )
        let waitRange = script.range(of: "kill -0 4242")
        let dittoRange = script.range(of: "/usr/bin/ditto '/tmp/stage/Picktype.app' '/Applications/Picktype.app'")
        #expect(waitRange != nil)
        #expect(dittoRange != nil)
        if let waitRange, let dittoRange {
            #expect(waitRange.lowerBound < dittoRange.lowerBound)
        }
        #expect(script.contains("/usr/bin/sudo -u 'tester' /usr/bin/open -n '/Applications/Picktype.app'"))
    }

    @Test("AppUpdateManager.runTool handles >128KB output without pipe deadlock")
    func updaterRunToolLargeOutput() async throws {
        let res = try await AppUpdateManager.runTool(
            executable: "/usr/bin/python3",
            arguments: ["-c", "print('A' * 200000)"]
        )
        #expect(res.code == 0)
        #expect(res.output.count == 200_000)
    }

    // MARK: - 4. ProcessRunner Timeout SIGKILL Escalation

    @Test("ProcessRunner terminates SIGTERM-ignoring child via SIGKILL escalation")
    func processRunnerSigkillEscalation() async {
        let start = CFAbsoluteTimeGetCurrent()
        let result = await ProcessRunner.run(
            executable: "/bin/bash",
            arguments: ["-c", "trap '' TERM; sleep 30"],
            timeout: 0.4
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        #expect(result.timedOut)
        #expect(elapsed < 6.0)
    }
}
