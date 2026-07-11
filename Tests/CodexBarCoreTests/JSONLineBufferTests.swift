import Foundation
import Testing
@testable import CodexBarCore

@Test func fragmentedJSONLineIsEmittedOnlyWhenComplete() {
    var buffer = JSONLineBuffer()

    #expect(buffer.append(Data(#"{"id":1"#.utf8)).isEmpty)
    #expect(buffer.append(Data("}\n".utf8)) == [Data(#"{"id":1}"#.utf8)])
}

@Test func multipleJSONLinesInOneChunkAreEmittedInOrder() {
    var buffer = JSONLineBuffer()

    let lines = buffer.append(Data("{\"id\":1}\n{\"id\":2}\n\n".utf8))

    #expect(lines == [Data("{\"id\":1}".utf8), Data("{\"id\":2}".utf8)])
}
