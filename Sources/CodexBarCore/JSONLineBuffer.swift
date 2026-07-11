import Foundation

public enum JSONLineBufferError: Error, Equatable, Sendable {
    case lineTooLong(maxBytes: Int)
}

public struct JSONLineBuffer: Sendable {
    private let maxLineBytes: Int
    private var bufferedData = Data()

    public init(maxLineBytes: Int = 1_048_576) {
        self.maxLineBytes = maxLineBytes
    }

    public mutating func append(_ data: Data) throws -> [Data] {
        bufferedData.append(data)
        var lines: [Data] = []
        var lineStart = bufferedData.startIndex

        while let newlineIndex = bufferedData[lineStart...].firstIndex(of: 0x0A) {
            let lineLength = bufferedData.distance(from: lineStart, to: newlineIndex)
            guard lineLength <= maxLineBytes else {
                throw JSONLineBufferError.lineTooLong(maxBytes: maxLineBytes)
            }

            if lineLength > 0 {
                lines.append(Data(bufferedData[lineStart..<newlineIndex]))
            }
            lineStart = bufferedData.index(after: newlineIndex)
        }

        if lineStart != bufferedData.startIndex {
            bufferedData.removeSubrange(bufferedData.startIndex..<lineStart)
        }

        guard bufferedData.count <= maxLineBytes else {
            throw JSONLineBufferError.lineTooLong(maxBytes: maxLineBytes)
        }

        return lines
    }
}
