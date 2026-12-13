import Foundation
import XCTest
@testable import QmacsMobile

final class UIStateTextFileTests: XCTestCase {
    func testReadEditAndSavePreservesUTF8BOMAndRejectsConflictingWrites() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("notes.txt")
        let bytes = MobileTextDocument.bom + Data("Labas".utf8)
        try bytes.write(to: file)
        let storage = TextFileStorage()
        let baseline = try await storage.open(file)
        var document = try MobileTextDocument(bytes: baseline)
        XCTAssertEqual(document.text, "Labas")
        document.text += " rytas"
        try await storage.save(document.bytes, to: file, replacing: baseline)
        let stored = try await storage.open(file)
        XCTAssertEqual(stored, MobileTextDocument.bom + Data("Labas rytas".utf8))
        do {
            try await storage.save(Data("another edit".utf8), to: file, replacing: baseline)
            XCTFail("Replaced a newer file")
        } catch TextFileIssue.conflict {}
        let afterConflict = try await storage.open(file)
        XCTAssertEqual(afterConflict, stored)
    }

    func testRejectsBinaryAndVaultDocuments() async throws {
        XCTAssertThrowsError(try MobileTextDocument(bytes: Data([0xff])))
        XCTAssertThrowsError(try MobileTextDocument(bytes: Data([0, 0])))
        let storage = TextFileStorage()
        do {
            _ = try await storage.open(URL(fileURLWithPath: "/vault.qmacs"))
            XCTFail("Opened an encrypted vault as plain text")
        } catch TextFileIssue.invalidText {}
    }
}
