import XCTest
@testable import GoFlows

/// Android DriveApiTest karşılığı.
final class DriveApiTests: XCTestCase {
    func testYedekListesiYenidenEskiyeSiralanir() {
        let body = """
        {"files":[
          {"id":"a","name":"GoFlows-2026-12-01_10-00.json","modifiedTime":"2026-12-01T10:00:00.000Z","size":"1200"},
          {"id":"b","name":"GoFlows-2026-12-14_09-30.json","modifiedTime":"2026-12-14T09:30:00.000Z","size":"1500"},
          {"name":"no id is skipped"}
        ]}
        """
        let files = DriveApi.parseBackupList(body)
        XCTAssertEqual(files.map(\.id), ["b", "a"])
        XCTAssertEqual(files.first?.sizeBytes, 1500)
        XCTAssertEqual(files.first?.modifiedAtMillis, 1_797_240_600_000)
    }

    func testSonrakiSayfaBelirteciOkunur() {
        XCTAssertEqual(DriveApi.parseNextPageToken(#"{"nextPageToken":"tok-2","files":[]}"#), "tok-2")
        XCTAssertNil(DriveApi.parseNextPageToken(#"{"files":[]}"#))
        XCTAssertNil(DriveApi.parseNextPageToken("not json"))
    }

    func testBosVeyaBozukYanitlar() {
        XCTAssertTrue(DriveApi.parseBackupList("{}").isEmpty)
        XCTAssertTrue(DriveApi.parseBackupList("not json").isEmpty)
        XCTAssertNil(DriveApi.parseFirstId(#"{"files":[]}"#))
        XCTAssertEqual(DriveApi.parseFirstId(#"{"files":[{"id":"f1"}]}"#), "f1")
    }

    func testEpostaVeHataMesajiOkunur() {
        XCTAssertEqual(DriveApi.parseUserEmail(#"{"user":{"emailAddress":"me@example.com"}}"#), "me@example.com")
        XCTAssertEqual(DriveApi.parseErrorMessage(#"{"error":{"code":403,"message":"Google Drive API has not been used"}}"#),
                       "Google Drive API has not been used")
        XCTAssertNil(DriveApi.parseErrorMessage("<html>"))
    }

    func testUstVeriAdiKacirirVeUstKlasoruIcerir() {
        XCTAssertEqual(DriveApi.fileMetadata(name: "a \"b\".json", parentId: "p1", mime: "application/json"),
                       #"{"name":"a \"b\".json","mimeType":"application/json","parents":["p1"]}"#)
        XCTAssertEqual(DriveApi.fileMetadata(name: "GoFlows", parentId: nil, mime: "application/vnd.google-apps.folder"),
                       #"{"name":"GoFlows","mimeType":"application/vnd.google-apps.folder"}"#)
    }

    func testKlasorAdiVeYenidenAdlandirma() {
        XCTAssertEqual(DriveApi.folderName, "Flows")
        XCTAssertTrue(DriveApi.folderQuery().hasPrefix("name = 'Flows'"))
        XCTAssertTrue(DriveApi.folderQuery(DriveApi.legacyFolderName).hasPrefix("name = 'GoFlows'"))
        XCTAssertEqual(DriveApi.renameMetadata(name: "Flows"), #"{"name":"Flows"}"#)
    }

    func testMultipartGovdesi() {
        let text = String(decoding: DriveApi.multipartBody(boundary: "B", metadataJson: #"{"name":"x"}"#, content: #"{"v":1}"#,
                                                          contentMime: "application/json"), as: UTF8.self)
        let expected = "--B\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n{\"name\":\"x\"}\r\n"
            + "--B\r\nContent-Type: application/json\r\n\r\n{\"v\":1}\r\n--B--\r\n"
        XCTAssertEqual(text, expected)
    }

    func testSorguDegerleriKacirilir() {
        XCTAssertEqual(DriveApi.escapeQuery("it's"), "it\\'s")
        XCTAssertTrue(DriveApi.backupsQuery("id'1").hasPrefix("'id\\'1' in parents"))
    }

    func testDosyaAdi() {
        let date = Date(timeIntervalSince1970: 1_797_240_600) // 2026-12-14 09:30 UTC
        XCTAssertEqual(DriveApi.backupFileName(now: date, timeZone: TimeZone(identifier: "UTC")!), "Flows-2026-12-14_09-30.json")
    }

    func testOtomatikYedekDosyaAdi() {
        let date = Date(timeIntervalSince1970: 1_797_240_600)
        XCTAssertEqual(DriveApi.backupFileName(now: date, timeZone: TimeZone(identifier: "UTC")!, automatic: true),
                       "Flows-auto-2026-12-14_09-30.json")
    }

    func testYalnizcaEskiOtomatikYedeklerBudanir() {
        let files = (1...9).map { DriveBackupFile(id: "a\($0)", name: "Flows-auto-\($0).json", modifiedAtMillis: Int64($0), sizeBytes: 1) }
            + [DriveBackupFile(id: "eski", name: "GoFlows-auto-x.json", modifiedAtMillis: 0, sizeBytes: 1),
               DriveBackupFile(id: "elle", name: "Flows-2026.json", modifiedAtMillis: -5, sizeBytes: 1)]
        let pruned = DriveApi.autoBackupsToPrune(files, keep: 7).map(\.id)
        XCTAssertEqual(Set(pruned), ["a1", "a2", "eski"])
        XCTAssertFalse(pruned.contains("elle"))
    }
}
