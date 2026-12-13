import XCTest
@testable import QMacsEditor

@MainActor
final class LispDocumentTests: XCTestCase {
    private func workspace() throws -> WorkspaceStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qmacs-lisp-\(UUID().uuidString)", isDirectory: true)
        let service = ConfigurationService(directory: root.appendingPathComponent("config"))
        var preferences = WorkspaceConfiguration()
        preferences.vaultDirectory = root.appendingPathComponent("vault").path
        preferences.defaultFilesDirectory = root.path
        try service.save(preferences)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let suite = "qmacs-lisp-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return WorkspaceStore(configurationService: service, legacyDefaults: defaults)
    }

    func testNewLispDocumentRunsItsOwnSourceAndKeepsSettingsQueryIndependent() async throws {
        let store = try workspace()
        let markdown = store.selectedBufferID
        XCTAssertFalse(store.canRunCurrentLispDocument)
        await store.runCurrentLispDocument()?.value
        XCTAssertNil(store.lispDocumentResult)
        store.lispScript = "(+ 1 4)"
        store.runLisp()
        XCTAssertEqual(store.lispOutput, "5")

        store.createBuffer(kind: .lisp)
        let document = try XCTUnwrap(store.selectedBuffer)
        XCTAssertTrue(document.title.hasSuffix(".qlisp"))
        XCTAssertTrue(store.canRunCurrentLispDocument)
        await store.runCurrentLispDocument()?.value
        XCTAssertEqual(document.body, "(list-titles)\n(word-count)")
        let titles = store.buffers.map(\.title).joined(separator: "\n")
        XCTAssertEqual(store.lispDocumentResult, .output("Form 1 (line 1)\n\(titles)\n\nForm 2 (line 2)\n2"))
        store.updateSelectedBody("(* 6 7)")
        XCTAssertNil(store.lispDocumentResult)
        await store.runCurrentLispDocument()?.value
        XCTAssertEqual(store.lispDocumentResult, .output("42"))
        XCTAssertEqual(store.lispOutput, "5")
        XCTAssertEqual(store.lispScript, "(+ 1 4)")

        store.selectedBufferID = markdown
        XCTAssertNil(store.lispDocumentResult)
        store.selectedBufferID = document.id
        XCTAssertNil(store.lispDocumentResult)
    }

    func testOpenedLispFileShowsEvaluatorErrorsAndEmptySuccessfulOutput() async throws {
        let store = try workspace()
        let source = store.defaultFilesDirectoryURL.appendingPathComponent("query.qlisp")
        try "(unknown-query)".write(to: source, atomically: true, encoding: .utf8)
        store.openFiles(at: [source])
        XCTAssertEqual(store.selectedBuffer?.kind, .lisp)
        await store.runCurrentLispDocument()?.value
        guard case .error(let message) = store.lispDocumentResult else {
            return XCTFail("Expected an evaluator diagnostic for the opened file")
        }
        XCTAssertTrue(message.contains("unknown-query"))
        store.updateSelectedBody("(find-tag \"absent\")")
        XCTAssertNil(store.lispDocumentResult)
        await store.runCurrentLispDocument()?.value
        XCTAssertEqual(store.lispDocumentResult, .output(""))
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "(unknown-query)")
    }

    func testLockClearsOutputEvenWhenTheLispDocumentIsAnOrdinaryFile() async throws {
        let store = try workspace()
        let secret = "Vault-only title"
        let password = "Synthetic7!VaultPhrase#2026"
        try FileVaultService().save(buffers: [EditorBuffer(title: secret, body: "", location: .vault)],
                                    password: password, directory: try XCTUnwrap(store.vaultDirectoryURL))
        store.masterPassword = password
        await store.unlockVault()
        XCTAssertFalse(store.isLocked)
        store.createBuffer(kind: .lisp)
        let active = store.selectedBufferID
        await store.runCurrentLispDocument()?.value
        guard case .output(let output) = store.lispDocumentResult else { return XCTFail("Missing Lisp result") }
        XCTAssertTrue(output.contains(secret))

        await store.lockVault()
        XCTAssertTrue(store.isLocked)
        XCTAssertEqual(store.selectedBufferID, active)
        XCTAssertNil(store.lispDocumentResult)
        await store.runCurrentLispDocument()?.value
        guard case .output(let lockedOutput) = store.lispDocumentResult else { return XCTFail("Missing result for ordinary files") }
        XCTAssertFalse(lockedOutput.contains(secret))
    }

    func testMultiFormDocumentReportsPriorResultsAndTheFailingFormLine() async throws {
        let store = try workspace()
        store.createBuffer(kind: .lisp)
        let source = #"""
        ; ignored (and "ignored")
        (+ 1 ; this parenthesis ) is a comment
           (* 2 3))
        "quote: \"(A);\""
        (/ 1 0)
        """#
        store.updateSelectedBody(source.replacingOccurrences(of: "\n", with: "\r\n"))
        await store.runCurrentLispDocument()?.value
        guard case .error(let error) = store.lispDocumentResult else { return XCTFail("Expected failure for form 3") }
        XCTAssertTrue(error.contains("Form 1 (line 2)\n7\n\nForm 2 (line 4)\nquote: \"(A);\"\n\nForm 3 (line 5)"))
        XCTAssertTrue(error.contains("division by zero"))
        store.lispScript = "(list-titles)\n(word-count)"
        store.runLisp()
        XCTAssertTrue(store.lispOutput.contains("unexpected tokens after expression"))
    }

    func testSourceFormsAndCombinedOutputAreBounded() async {
        let runner = LispDocumentRunner()
        let oversized = await runner.run(String(repeating: " ", count: 256 * 1024 + 1), buffers: [])
        XCTAssertEqual(oversized, .error("Lisp document exceeds 256 KiB."))
        let tooMany = await runner.run(String(repeating: "(+ 1)\n", count: 129), buffers: [])
        XCTAssertEqual(tooMany, .error("Lisp document exceeds 128 top-level forms."))
        let largeTitle = EditorBuffer(title: String(repeating: "a", count: 600 * 1024), body: "")
        let largeOutput = await runner.run("(list-titles)(list-titles)", buffers: [largeTitle])
        XCTAssertEqual(largeOutput, .error("Form 2 (line 1) exceeds the combined output limit of 1 MiB."))
    }

    func testSelectingAnotherDocumentCancelsAPendingEvaluation() async throws {
        let store = try workspace()
        let ordinary = store.selectedBufferID
        store.createBuffer(kind: .lisp)
        let task = try XCTUnwrap(store.runCurrentLispDocument())
        XCTAssertTrue(store.isRunningLispDocument)
        store.selectedBufferID = ordinary
        await task.value
        XCTAssertNil(store.lispDocumentResult)
        XCTAssertFalse(store.isRunningLispDocument)
    }
}
