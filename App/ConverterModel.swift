import AVFoundation
import AppKit
import Combine
import os
import UniformTypeIdentifiers

private let exportLog = Logger(subsystem: "com.mackmozilla.mp4tomp3", category: "export")

enum ExportMode: String, CaseIterable, Identifiable {
    case whole
    case clip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .whole: return "Whole video"
        case .clip: return "Clip"
        }
    }
}

enum MP3Quality: Int, CaseIterable, Identifiable {
    case kbps128 = 128
    case kbps192 = 192
    case kbps320 = 320

    var id: Int { rawValue }

    var title: String { "\(rawValue) kbps" }

    var detail: String {
        switch self {
        case .kbps128: return "Smaller file. Fine for speech."
        case .kbps192: return "Recommended. A good balance of size and sound."
        case .kbps320: return "Highest quality. The file will be larger."
        }
    }
}

final class ConverterModel: ObservableObject {
    @Published var videoURL: URL?
    @Published var player: AVPlayer?
    @Published var duration: Double = 0
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var hasAudio = false
    @Published var hasVideo = false
    @Published var isLoading = false
    @Published var mode: ExportMode = .whole {
        didSet { refreshAutomaticName() }
    }
    @Published var clipStart: Double = 0
    @Published var clipEnd: Double = 0
    @Published var outputBaseName = ""
    @Published var saveDirectory: URL
    @Published var quality: MP3Quality = .kbps192
    @Published var isExporting = false
    @Published var progress: Double = 0
    @Published var errorMessage: String?
    @Published var noticeMessage: String?
    @Published var exportedURL: URL?
    @Published var pendingReplace: URL?

    private var nameEdited = false
    private var sourceBase = "Audio"
    private var saveLocationChosen = false
    private var timeObserver: Any?
    private var playingSelection = false
    private var loadToken = 0
    private var accessedURL: URL?
    private var activeTemp: URL?
    private var activeFinal: URL?
    private let runner = FFmpegRunner()
    private let allowedExtensions = ["mp4", "mov", "m4v"]

    init() {
        saveDirectory = Self.defaultSaveDirectory()
        runner.onProgress = { [weak self] fraction in
            self?.progress = fraction
        }
        runner.onFinish = { [weak self] result in
            self?.exportFinished(result)
        }
    }

    deinit {
        runner.onFinish = nil
        runner.onProgress = nil
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        accessedURL?.stopAccessingSecurityScopedResource()
        runner.cancel()
    }

    var exportSeconds: Double {
        switch mode {
        case .whole:
            return max(0, duration)
        case .clip:
            return max(0, clipEnd - clipStart)
        }
    }

    var estimatedSizeLabel: String {
        let bytes = exportSeconds * Double(quality.rawValue) * 1000 / 8
        if bytes < 1024 * 1024 {
            return String(format: "About %.0f KB", max(1, bytes / 1024))
        }
        return String(format: "About %.1f MB", bytes / (1024 * 1024))
    }

    func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    func openPanel() {
        guard !isExporting else {
            noticeMessage = "Wait until this conversion finishes, or cancel it, before opening another video."
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Open Video"
        panel.message = "Choose an MP4, MOV, or M4V video."
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.videoTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadVideo(url)
    }

    func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.title = "Save MP3 to"
        panel.message = "Choose the folder where the MP3 should be saved."
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = saveDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveDirectory = url
        saveLocationChosen = true
    }

    func useSourceFolder() {
        guard let videoURL else { return }
        saveDirectory = videoURL.deletingLastPathComponent()
        saveLocationChosen = true
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !isExporting else {
            noticeMessage = "Wait until this conversion finishes, or cancel it, before opening another video."
            return false
        }
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard let provider = fileProviders.first else { return false }
        if fileProviders.count > 1 {
            noticeMessage = "Only one video can be converted at a time. The first file was opened."
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
            let url = Self.url(from: item)
            DispatchQueue.main.async {
                guard let self, let url else { return }
                self.loadVideo(url)
            }
        }
        return true
    }

    func loadVideo(_ url: URL) {
        let url = url.resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            errorMessage = "That isn't a video file. Choose an MP4, MOV, or M4V file."
            return
        }
        let ext = url.pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else {
            errorMessage = "That file isn't a video this app can convert. Choose an MP4, MOV, or M4V file."
            return
        }

        loadToken += 1
        let token = loadToken
        isLoading = true
        errorMessage = nil
        noticeMessage = nil

        let asset = AVURLAsset(url: url)
        asset.loadValuesAsynchronously(forKeys: ["duration", "tracks", "playable"]) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.loadToken == token else { return }
                self.finishLoading(url: url, asset: asset)
            }
        }
    }

    func togglePlay() {
        guard let player else { return }
        playingSelection = false
        if player.rate > 0 {
            player.pause()
            isPlaying = false
            return
        }
        let now = player.currentTime().seconds
        if duration > 0, now.isFinite, now >= duration - 0.05 {
            player.seek(to: .zero)
            currentTime = 0
        }
        player.play()
        isPlaying = true
    }

    func playSelection() {
        guard let player, mode == .clip else { return }
        playingSelection = true
        let start = CMTime(seconds: clipStart, preferredTimescale: 600)
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, finished, self.playingSelection else { return }
                self.player?.play()
                self.isPlaying = true
            }
        }
    }

    func scrub(to seconds: Double) {
        guard let player, duration > 0 else { return }
        playingSelection = false
        let clamped = min(max(0, seconds), duration)
        currentTime = clamped
        let time = CMTime(seconds: clamped, preferredTimescale: 600)
        let tolerance = CMTime(seconds: 0.05, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    func setClipStart(_ value: Double) {
        let gap = minimumGap
        let upper = max(0, clipEnd - gap)
        clipStart = min(max(0, value), upper)
    }

    func setClipEnd(_ value: Double) {
        let gap = minimumGap
        let lower = min(duration, clipStart + gap)
        clipEnd = min(max(lower, value), duration)
    }

    func userEditedName(_ value: String) {
        nameEdited = true
        outputBaseName = value
    }

    func convertTapped() {
        guard !isExporting else { return }
        errorMessage = nil
        guard videoURL != nil else { return }
        guard hasAudio else {
            errorMessage = "This file doesn't have an audio track, so it can't be converted to MP3."
            return
        }
        if mode == .clip, clipEnd - clipStart < 0.1 {
            errorMessage = "The clip is too short. Leave at least a tenth of a second between the handles."
            return
        }
        guard let output = makeOutputURL() else {
            errorMessage = "Type a file name for the MP3."
            return
        }
        let folder = output.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            errorMessage = "The MP3 can't be saved there. Choose a folder you can write to, such as Music."
            return
        }
        if FileManager.default.fileExists(atPath: output.path) {
            pendingReplace = output
            return
        }
        startExport(to: output)
    }

    func confirmReplace() {
        guard let output = pendingReplace else { return }
        pendingReplace = nil
        startExport(to: output)
    }

    func cancelExport() {
        guard isExporting else { return }
        runner.cancel()
    }

    func showInFinder() {
        guard let exportedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
    }

    private var minimumGap: Double {
        guard duration > 0 else { return 0.1 }
        return min(0.1, duration)
    }

    private func finishLoading(url: URL, asset: AVURLAsset) {
        isLoading = false
        var durationError: NSError?
        let durationStatus = asset.statusOfValue(forKey: "duration", error: &durationError)
        guard durationStatus == .loaded else {
            errorMessage = "Couldn't open \"\(url.lastPathComponent)\". It may be damaged, or it may not be a video this app can read."
            return
        }
        let seconds = asset.duration.seconds
        guard seconds.isFinite, seconds > 0 else {
            errorMessage = "This video has no length, so it can't be converted."
            return
        }

        let audioTracks = asset.tracks(withMediaType: .audio)
        let videoTracks = asset.tracks(withMediaType: .video)
        beginAccess(url)

        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        player?.pause()

        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.handleTick(time)
        }

        videoURL = url
        player = newPlayer
        duration = seconds
        currentTime = 0
        isPlaying = false
        playingSelection = false
        hasAudio = !audioTracks.isEmpty
        hasVideo = !videoTracks.isEmpty
        mode = .whole
        clipStart = 0
        clipEnd = seconds
        sourceBase = Self.baseName(from: url)
        nameEdited = false
        outputBaseName = sourceBase
        exportedURL = nil
        progress = 0
        if !saveLocationChosen, !FileManager.default.isWritableFile(atPath: saveDirectory.path) {
            saveDirectory = url.deletingLastPathComponent()
        }
        if audioTracks.isEmpty {
            errorMessage = "This file doesn't have an audio track, so it can't be converted to MP3."
        } else {
            errorMessage = nil
        }
    }

    private func handleTick(_ time: CMTime) {
        let seconds = time.seconds
        guard seconds.isFinite else { return }
        currentTime = min(max(0, seconds), max(duration, 0))
        isPlaying = (player?.rate ?? 0) > 0
        guard playingSelection, currentTime >= clipEnd - 0.04 else { return }
        playingSelection = false
        player?.pause()
        isPlaying = false
        let end = CMTime(seconds: clipEnd, preferredTimescale: 600)
        player?.seek(to: end, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clipEnd
    }

    private func refreshAutomaticName() {
        guard !nameEdited else { return }
        outputBaseName = mode == .clip ? "\(sourceBase)_clip" : sourceBase
    }

    private func startExport(to output: URL) {
        guard let input = videoURL else { return }
        guard let ffmpegURL = Self.ffmpegURL() else {
            errorMessage = "MP4 to MP3 is missing a piece it needs to convert audio. Download it again and drag it into Applications."
            return
        }
        if let activeTemp {
            try? FileManager.default.removeItem(at: activeTemp)
        }
        let temp = Self.partialOutputURL(for: output)
        try? FileManager.default.removeItem(at: temp)
        activeTemp = temp
        activeFinal = output

        player?.pause()
        isPlaying = false
        playingSelection = false
        errorMessage = nil
        noticeMessage = nil
        exportedURL = nil
        progress = 0
        isExporting = true

        let clip: ClosedRange<Double>?
        let expected: Double
        if mode == .clip {
            clip = clipStart...clipEnd
            expected = max(0.1, clipEnd - clipStart)
        } else {
            clip = nil
            expected = max(0.1, duration)
        }
        let arguments = FFmpegArguments.make(
            input: input,
            output: temp,
            bitrate: quality.rawValue,
            clip: clip
        )
        exportLog.info("Export started at \(self.quality.rawValue, privacy: .public) kbps")
        runner.start(ffmpegURL: ffmpegURL, arguments: arguments, expectedSeconds: expected)
    }

    private func exportFinished(_ result: Result<Void, FFmpegError>) {
        isExporting = false
        let temp = activeTemp
        let output = activeFinal
        activeTemp = nil
        activeFinal = nil
        switch result {
        case .success:
            guard let temp, let output else {
                errorMessage = "The conversion finished, but the MP3 could not be saved."
                return
            }
            let bytes: Int64
            if let attributes = try? FileManager.default.attributesOfItem(atPath: temp.path),
               let number = attributes[.size] as? NSNumber {
                bytes = number.int64Value
            } else {
                bytes = 0
            }
            guard bytes > 0 else {
                try? FileManager.default.removeItem(at: temp)
                errorMessage = "The conversion didn't produce an MP3. This file may not have any sound."
                return
            }
            do {
                try moveIntoPlace(temp: temp, final: output)
                progress = 1
                exportedURL = output
                errorMessage = nil
                exportLog.info("Saved MP3")
            } catch {
                try? FileManager.default.removeItem(at: temp)
                errorMessage = "The MP3 was created, but it couldn't be saved into the folder you chose."
            }
        case .failure(.cancelled):
            if let temp { try? FileManager.default.removeItem(at: temp) }
            progress = 0
            noticeMessage = "Conversion cancelled. Nothing was saved."
        case .failure(.failed(let message)):
            if let temp { try? FileManager.default.removeItem(at: temp) }
            progress = 0
            errorMessage = message
            exportLog.error("\(message, privacy: .public)")
        }
    }

    /// Hidden in-progress file next to the real MP3. It does not end in `.mp3`.
    static func partialOutputURL(for final: URL) -> URL {
        final
            .deletingLastPathComponent()
            .appendingPathComponent(".\(final.lastPathComponent).partial")
    }

    private func moveIntoPlace(temp: URL, final: URL) throws {
        if FileManager.default.fileExists(atPath: final.path) {
            _ = try FileManager.default.replaceItemAt(final, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: final)
        }
    }

    private func makeOutputURL() -> URL? {
        guard let name = sanitizedBaseName(outputBaseName) else { return nil }
        return saveDirectory.appendingPathComponent(name).appendingPathExtension("mp3")
    }

    private func sanitizedBaseName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".mp3") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        name = name.replacingOccurrences(of: "/", with: "-")
        name = name.replacingOccurrences(of: ":", with: "-")
        name = name.unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) }
            .map { String($0) }
            .joined()
        while name.hasPrefix(".") {
            name.removeFirst()
        }
        if name.count > 180 {
            name = String(name.prefix(180))
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == "." || name == ".." { return nil }
        return name
    }

    private func beginAccess(_ url: URL) {
        if accessedURL?.path != url.path {
            accessedURL?.stopAccessingSecurityScopedResource()
            accessedURL = nil
        }
        if url.startAccessingSecurityScopedResource() {
            accessedURL = url
        }
    }

    private static func baseName(from url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Audio" : name
    }

    private static func defaultSaveDirectory() -> URL {
        if let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first,
           FileManager.default.isWritableFile(atPath: music.path) {
            return music
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func ffmpegURL() -> URL? {
        if let url = Bundle.main.url(forResource: "ffmpeg", withExtension: nil),
           FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
        if let resources = Bundle.main.resourceURL {
            let url = resources.appendingPathComponent("ffmpeg")
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private static var videoTypes: [UTType] {
        ["mp4", "mov", "m4v"].compactMap { UTType(filenameExtension: $0) }
    }

    private static func url(from item: Any?) -> URL? {
        if let url = item as? URL { return url }
        if let url = item as? NSURL { return url as URL }
        if let data = item as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil) { return url }
            if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let url = URL(string: text) {
                return url
            }
        }
        if let text = item as? String {
            return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}
