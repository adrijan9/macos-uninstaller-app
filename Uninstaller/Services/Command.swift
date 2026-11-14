import Foundation

enum Command {
    struct Result {
        let status: Int32
        let output: String
    }

    static func run(_ executable: String, arguments: [String], timeout: Duration = .seconds(8)) async throws -> Result {
        try Task.checkCancellation()
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let reader = Task.detached {
            (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        }
        let deadline = ContinuousClock.now + timeout
        while process.isRunning && ContinuousClock.now < deadline && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
        if process.isRunning {
            process.terminate()
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            try Task.checkCancellation()
            throw UninstallerError.message("\(URL(fileURLWithPath: executable).lastPathComponent) timed out.")
        }
        let output = await reader.value
        return Result(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
    }
}
