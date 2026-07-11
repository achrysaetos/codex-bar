import Foundation
import Testing
@testable import CodexBarCore

@Test func fragmentedJSONLineIsEmittedOnlyWhenComplete() throws {
    var buffer = JSONLineBuffer()

    #expect(try buffer.append(Data(#"{"id":1"#.utf8)).isEmpty)
    #expect(try buffer.append(Data("}\n".utf8)) == [Data(#"{"id":1}"#.utf8)])
}

@Test func multipleJSONLinesInOneChunkAreEmittedInOrder() throws {
    var buffer = JSONLineBuffer()

    let lines = try buffer.append(Data("{\"id\":1}\n{\"id\":2}\n\n".utf8))

    #expect(lines == [Data("{\"id\":1}".utf8), Data("{\"id\":2}".utf8)])
}

@Test func oversizedUnterminatedLineIsRejected() {
    var buffer = JSONLineBuffer(maxLineBytes: 8)

    #expect(throws: JSONLineBufferError.lineTooLong(maxBytes: 8)) {
        try buffer.append(Data(repeating: 0x41, count: 9))
    }
}

@Test func oversizedCompleteLineIsRejected() {
    var buffer = JSONLineBuffer(maxLineBytes: 8)

    #expect(throws: JSONLineBufferError.lineTooLong(maxBytes: 8)) {
        try buffer.append(Data("123456789\n".utf8))
    }
}
