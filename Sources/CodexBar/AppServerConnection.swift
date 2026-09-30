import CodexBarCore
import Foundation

final class AppServerConnection: @unchecked Sendable {
    enum Event: Sendable {
        case started
        case message(AppServerMessage)
        case failed(userMessage: String, details: String)
        case exited(status: Int32, stderr: String)
    }

    private let eventReceiver: @MainActor @Sendable (Event) -> Void
    private let executableURL: URL
    private let arguments: [String]
    private let shutdownGracePeriod: TimeInterval
    private let ioQueue = DispatchQueue(label: "com.codexbar.app-server-io")
    private let messageDecoder = AppServerMessageDecoder()
    private var lineBuffer = JSONLineBuffer()
    private var process: Process?
    private var inputPipe: Pipe?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var recentErrorOutput = Data()
    private var isStopping = false

    init(
        executableURL: URL = URL(fileURLWithPath: "/usr/bin/env"),
        arguments: [String] = ["codex", "app-server", "--stdio"],
        shutdownGracePeriod: TimeInterval = 1,
        eventReceiver: @escaping @MainActor @Sendable (Event) -> Void
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.shutdownGracePeriod = shutdownGracePeriod
        self.eventReceiver = eventReceiver
    }

    func start() {
        ioQueue.async { [weak self] in
            self?.startOnIOQueue()
        }
    }

    func sendInitialize(id: Int) {
        send(#"{"method":"initialize","id":\#(id),"params":{"clientInfo":{"name":"codex_bar","title":"Codex Bar","version":"0.1.0"}}}"#)
    }

    func sendInitialized() {
        send(#"{"method":"initialized"}"#)
    }

    func readRateLimits(id: Int) {
        send(#"{"method":"account/rateLimits/read","id":\#(id),"params":null}"#)
    }

    func readTokenUsage(id: Int) {
        send(#"{"method":"account/usage/read","id":\#(id),"params":null}"#)
    }

    func stop() {
        ioQueue.async { [weak self] in
            self?.stopOnIOQueue()
        }
    }

    func stopAndWait() {
        let runningProcess: Process? = ioQueue.sync {
            isStopping = true
            detachReadHandlers()
            return process
        }

        guard let runningProcess else { return }
        terminateAndWait(runningProcess)
    }

    private func startOnIOQueue() {
        guard process == nil else { return }

        let process = Process()
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        // Without this, writing after the app-server exits raises SIGPIPE and kills Codex Bar.
        _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] fileHandle in
            let data = fileHandle.availableData
            self?.ioQueue.async { [weak self] in
                self?.receiveOutput(data)
            }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] fileHandle in
            let data = fileHandle.availableData
            self?.ioQueue.async { [weak self] in
                self?.receiveErrorOutput(data)
            }
        }
        process.terminationHandler = { [weak self] process in
            self?.ioQueue.async { [weak self] in
                self?.processDidExit(process)
            }
        }

        do {
            try process.run()
            self.process = process
            self.inputPipe = inputPipe
            self.outputPipe = outputPipe
            self.errorPipe = errorPipe
            emit(.started)
        } catch {
            detachReadHandlers(outputPipe: outputPipe, errorPipe: errorPipe)
            emit(.failed(
                userMessage: "Codex Bar could not start the Codex CLI.",
                details: String(describing: error)
            ))
        }
    }

    private func send(_ json: String) {
        ioQueue.async { [weak self] in
            guard let self, let inputPipe else { return }

            do {
                try inputPipe.fileHandleForWriting.write(contentsOf: Data("\(json)\n".utf8))
            } catch {
                emit(.failed(
                    userMessage: "Codex Bar lost its connection to the Codex CLI.",
                    details: String(describing: error)
                ))
            }
        }
    }

    private func receiveOutput(_ data: Data) {
        guard !data.isEmpty else { return }

        let lines: [Data]
        do {
            lines = try lineBuffer.append(data)
        } catch {
            emit(.failed(
                userMessage: "Codex Bar received an oversized response.",
                details: String(describing: error)
            ))
            return
        }

        for line in lines {
            do {
                emit(.message(try messageDecoder.decode(line)))
            } catch {
                emit(.failed(
                    userMessage: "Codex Bar received an unreadable response.",
                    details: String(describing: error)
                ))
            }
        }
    }

    private func receiveErrorOutput(_ data: Data) {
        guard !data.isEmpty else { return }
        recentErrorOutput.append(data)
        if recentErrorOutput.count > 4_096 {
            recentErrorOutput = recentErrorOutput.suffix(4_096)
        }
    }

    private func processDidExit(_ exitedProcess: Process) {
        let stderr = String(decoding: recentErrorOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldNotify = !isStopping
        detachReadHandlers()
        process = nil
        inputPipe = nil
        outputPipe = nil
        errorPipe = nil

        if shouldNotify {
            emit(.exited(status: exitedProcess.terminationStatus, stderr: stderr))
        }
    }

    private func stopOnIOQueue() {
        isStopping = true
        detachReadHandlers()
        guard let runningProcess = process else { return }
        terminateAndWait(runningProcess)
    }

    private func terminateAndWait(_ runningProcess: Process) {
        guard runningProcess.isRunning else { return }
        runningProcess.terminate()

        let deadline = Date().addingTimeInterval(shutdownGracePeriod)
        while runningProcess.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }

        if runningProcess.isRunning {
            kill(runningProcess.processIdentifier, SIGKILL)
        }
        runningProcess.waitUntilExit()
    }

    private func detachReadHandlers() {
        if let outputPipe, let errorPipe {
            detachReadHandlers(outputPipe: outputPipe, errorPipe: errorPipe)
        }
    }

    private func detachReadHandlers(outputPipe: Pipe, errorPipe: Pipe) {
        outputPipe.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
    }

    private func emit(_ event: Event) {
        Task { @MainActor [eventReceiver] in
            eventReceiver(event)
        }
    }
}
