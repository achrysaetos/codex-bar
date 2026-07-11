import Foundation

public struct JSONLineBuffer: Sendable {
    private var bufferedData = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        bufferedData.append(data)
        var lines: [Data] = []

        while let newlineIndex = bufferedData.firstIndex(of: 0x0A) {
            let line = bufferedData[..<newlineIndex]
            bufferedData.removeSubrange(...newlineIndex)
            if !line.isEmpty {
                lines.append(Data(line))
            }
        }

        return lines
    }
}
