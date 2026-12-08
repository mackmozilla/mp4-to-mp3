import Foundation

enum FFmpegError: Error {
    case cancelled
    case failed(String)
}

/// Builds the ffmpeg command the app and the CI test both rely on.
enum FFmpegArguments {
    /// Whole-file and clip exports.
    ///
    /// Clip exports put `-ss` and `-to` before `-i` (input seeking). Re-encoding
    /// keeps ffmpeg's default accurate seek, so the cut matches the handles.
    static func make(
        input: URL,
        output: URL,
        bitrate: Int,
        clip: ClosedRange<Double>?
    ) -> [String] {
        var args = ["-hide_banner", "-y", "-nostdin"]
        if let clip {
            args += ["-ss", TimeCode.ffmpeg(clip.lowerBound), "-to", TimeCode.ffmpeg(clip.upperBound)]
        }
        args += [
            "-i", input.path,
            "-vn",
            "-map", "0:a:0",
            "-c:a", "libmp3lame",
            "-b:a", "\(bitrate)k",
            "-progress", "pipe:1",
            "-nostats",
            // The in-progress file is named ".Name.mp3.partial". This ffmpeg
            // build only includes the mp3 muxer, and it will not guess that
            // from a ".partial" suffix.
            "-f", "mp3",
            output.path,
        ]
        return args
    }
}

/// Turns ffmpeg's `-progress` output into a fraction from 0 to 1.
struct FFmpegProgressParser {
    private(set) var fraction: Double = 0
    private var buffer = ""

    mutating func append(_ text: String, expectedSeconds: Double) {
        buffer += text
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newline]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[buffer.index(after: newline)...])
            consume(line, expectedSeconds: expectedSeconds)
        }
    }

    private mutating func consume(_ line: String, expectedSeconds: Double) {
        guard expectedSeconds > 0.05 else { return }
        // `out_time` is a clock. `out_time_us` is microseconds.
        // `out_time_ms` is also microseconds in current ffmpeg (the name is historical),
        // so it is ignored here to avoid treating it as milliseconds.
        let seconds: Double?
        if line.hasPrefix("out_time_us=") {
            seconds = Double(line.dropFirst("out_time_us=".count)).map { $0 / 1_000_000 }
        } else if line.hasPrefix("out_time=") {
            seconds = Self.clockSeconds(String(line.dropFirst("out_time=".count)))
        } else {
            seconds = nil
        }
        if let seconds {
            fraction = min(0.99, max(0, seconds / expectedSeconds))
        }
    }

    private static func clockSeconds(_ value: String) -> Double? {
        let parts = value.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }
}

enum FFmpegMessages {
    static func humanError(from stderr: String) -> String {
        let text = stderr.lowercased()
        if text.contains("matches no streams")
            || text.contains("does not contain any stream")
            || text.contains("output file is empty")
            || text.contains("no audio stream") {
            return "This file doesn't have an audio track, so there is nothing to convert to MP3."
        }
        if text.contains("moov atom not found") || text.contains("invalid data found") {
            return "This video looks damaged or incomplete, so it couldn't be read."
        }
        if text.contains("permission denied") {
            return "The MP3 couldn't be saved. Choose a folder you're allowed to write to, such as Music."
        }
        if text.contains("no space left") || text.contains("disk full") {
            return "The disk is full, so the MP3 couldn't be saved."
        }
        if text.contains("error while decoding") || text.contains("unknown encoder") {
            return "The audio in this video couldn't be read. It may use a format this app doesn't support."
        }
        let lines = stderr
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count < 220 }
        if let useful = lines.last(where: { $0.lowercased().contains("error") }) ?? lines.last {
            return "The conversion failed. \(useful)"
        }
        return "The conversion failed. The video may be damaged, or the save folder may not be writable."
    }
}

/// Runs the bundled ffmpeg. Call `start` and `cancel` from the main queue.
final class FFmpegRunner {
    private var process: Process?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var parser = FFmpegProgressParser()
    private var stderr = ""
    private var expectedSeconds: Double = 0
    private var finished = false
    private var cancelled = false
    private var generation = 0

    var onProgress: ((Double) -> Void)?
    var onFinish: ((Result<Void, FFmpegError>) -> Void)?

    func start(ffmpegURL: URL, arguments: [String], expectedSeconds: Double) {
        generation += 1
        let token = generation
        stopHandles()
        if process?.isRunning == true {
            process?.terminate()
        }
        finished = false
        cancelled = false
        parser = FFmpegProgressParser()
        stderr = ""
        self.expectedSeconds = expectedSeconds

        let process = Process()
        process.executableURL = ffmpegURL
        process.arguments = arguments
        process.qualityOfService = .userInitiated
        let stdout = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdout
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice
        stdoutHandle = stdout.fileHandleForReading
        stderrHandle = stderrPipe.fileHandleForReading

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async {
                guard let self, self.generation == token, !self.finished else { return }
                self.parser.append(text, expectedSeconds: self.expectedSeconds)
                self.onProgress?(self.parser.fraction)
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.stderr.append(text)
                if self.stderr.count > 16_000 {
                    self.stderr = String(self.stderr.suffix(12_000))
                }
            }
        }
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                // Let any progress and error text already queued on the main queue land first.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.complete(status: status, launchError: nil)
                }
            }
        }

        self.process = process
        do {
            try process.run()
        } catch {
            complete(status: 1, launchError: error.localizedDescription)
        }
    }

    func cancel() {
        cancelled = true
        guard let process, process.isRunning else {
            complete(status: 1, launchError: nil)
            return
        }
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak process] in
            if process?.isRunning == true {
                process?.terminate()
            }
        }
    }

    private func complete(status: Int32, launchError: String?) {
        guard !finished else { return }
        finished = true
        stopHandles()
        if status == 0, launchError == nil {
            onFinish?(.success(()))
            return
        }
        if cancelled {
            onFinish?(.failure(.cancelled))
            return
        }
        let message = launchError ?? FFmpegMessages.humanError(from: stderr)
        onFinish?(.failure(.failed(message)))
    }

    private func stopHandles() {
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        stdoutHandle = nil
        stderrHandle = nil
    }
}
