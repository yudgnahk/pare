import Darwin
import XCTest
@testable import PareCore

/// Records are packed here as the kernel packs them, because no local volume leaves out a date or a size.
final class BulkDirectoryReaderTests: XCTestCase {

    private static let date = timespec(tv_sec: 1_700_000_000, tv_nsec: 5)

    func testRegularFileNeedsBothDateAndSize() {
        let cases: [(name: String, date: timespec?, size: Int64?, isEntry: Bool)] = [
            ("both", Self.date, 4096, true),
            ("empty file", Self.date, 0, true),
            ("no date", nil, 4096, false),
            ("no size", Self.date, nil, false),
            ("neither", nil, nil, false),
        ]
        for testCase in cases {
            let record = packed(type: VREG, date: testCase.date, size: testCase.size)
            XCTAssertEqual(parse(record) != nil, testCase.isEntry, testCase.name)
        }
    }

    func testAttributesAreReadFromTheirPlaces() throws {
        let entry = try XCTUnwrap(parse(packed(type: VREG, date: Self.date, size: 8192)))

        XCTAssertEqual(entry.name, "child")
        XCTAssertEqual(entry.bytes, 8192)
        XCTAssertEqual(entry.seconds, Self.date.tv_sec)
    }

    func testFolderWithoutADateIsStillWalked() {
        XCTAssertNotNil(parse(packed(type: VDIR, date: nil, size: nil)))
    }

    func testEntryErrorGivesNoEntry() {
        XCTAssertNil(parse(packed(type: VREG, date: Self.date, size: 4096, error: UInt32(EACCES))))
    }

    func testRealMountPointIsFlaggedAndAPlainFolderIsNot() {
        var mountPoints: [String: Bool] = [:]
        _ = BulkDirectoryReader().read(path: "/") { entry in
            mountPoints[entry.nameString] = entry.isMountPoint
            return true
        }

        XCTAssertEqual(mountPoints["dev"], true)
        XCTAssertEqual(mountPoints["usr"], false)
    }

    // MARK: - Helpers

    /// The entry's name points into the record, so it is copied out before the record goes away.
    private func parse(_ record: Data) -> (name: String, bytes: Int64, seconds: Int)? {
        record.withUnsafeBytes { buffer in
            BulkDirectoryReader.parse(buffer.baseAddress!).map { ($0.nameString, $0.allocatedBytes, $0.modified.tv_sec) }
        }
    }

    private func packed(type: vtype, date: timespec?, size: Int64?, error: UInt32 = 0) -> Data {
        let name = Array("child".utf8) + [0]
        var returned = attribute_set_t()
        returned.commonattr = attrgroup_t(bitPattern: ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE)
        if date != nil { returned.commonattr |= attrgroup_t(ATTR_CMN_MODTIME) }
        if size != nil { returned.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE) }

        var tail = Data()
        append(type.rawValue, to: &tail)
        if let date { append(date, to: &tail) }
        if let size { append(size, to: &tail) }
        let nameOffset = MemoryLayout<attrreference_t>.size + tail.count

        var body = Data()
        append(returned, to: &body)
        append(error, to: &body)
        append(attrreference_t(attr_dataoffset: Int32(nameOffset), attr_length: UInt32(name.count)), to: &body)
        body.append(tail)
        body.append(contentsOf: name)

        var record = Data()
        append(UInt32(body.count + MemoryLayout<UInt32>.size), to: &record)
        record.append(body)
        return record
    }

    private func append<T>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }
}
