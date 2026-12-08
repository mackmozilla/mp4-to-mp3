import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: ConverterModel
    @State private var dropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.videoURL == nil {
                    emptyPage
                } else {
                    loadedState
                }
            }
            .padding(24)
            .frame(maxWidth: 840)
            .frame(maxWidth: .infinity)
        }
        .background(WindowSizer())
        .tint(.accentColor)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            model.handleDrop(providers)
        }
        .overlay(dropOverlay)
        .alert(
            "Replace the existing MP3?",
            isPresented: Binding(
                get: { model.pendingReplace != nil },
                set: { if !$0 { model.pendingReplace = nil } }
            )
        ) {
            Button("Replace", role: .destructive) { model.confirmReplace() }
            Button("Cancel", role: .cancel) { model.pendingReplace = nil }
        } message: {
            Text("\(model.pendingReplace?.lastPathComponent ?? "This file") is already in that folder. Replacing it overwrites the old MP3.")
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: dropTargeted ? 3 : 0)
            .padding(8)
            .allowsHitTesting(false)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text("Drop a video here")
                .font(.title2.weight(.semibold))
            Text("MP4, MOV, or M4V. One video at a time.")
                .foregroundStyle(.secondary)
            Button("Open Video…") { model.openPanel() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if model.isLoading {
                ProgressView("Opening video…")
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    Color.accentColor.opacity(dropTargeted ? 0.95 : 0.4),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                )
        )
    }

    private var emptyPage: some View {
        VStack(spacing: 16) {
            emptyState
            if let message = model.errorMessage {
                banner(message, systemImage: "exclamationmark.triangle.fill", tint: .red)
            } else if let notice = model.noticeMessage {
                banner(notice, systemImage: "info.circle.fill", tint: .secondary)
            }
        }
        .padding(.top, 28)
    }

    private var loadedState: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            preview
            transport
            Picker("What to convert", selection: $model.mode) {
                ForEach(ExportMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(model.isExporting)
            .accessibilityLabel("What to convert")

            timeline
            if model.mode == .clip {
                clipControls
            }
            exportCard
            if let errorMessage = model.errorMessage {
                banner(errorMessage, systemImage: "exclamationmark.triangle.fill", tint: .red)
            } else if let notice = model.noticeMessage {
                banner(notice, systemImage: "info.circle.fill", tint: .secondary)
            }
            if let exported = model.exportedURL {
                successBanner(exported)
            }
            if model.isExporting {
                progressRow
            }
            Button(action: model.convertTapped) {
                Text(model.mode == .clip ? "Convert clip to MP3" : "Convert to MP3")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isExporting || !model.hasAudio || model.isLoading)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.videoURL?.lastPathComponent ?? "")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(model.hasAudio ? "Ready to convert" : "No audio in this file")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open…") { model.openPanel() }
                .disabled(model.isExporting)
        }
    }

    private var preview: some View {
        ZStack {
            Color.black
            if model.isLoading {
                    ProgressView("Opening video…")
                    .tint(.white)
                    .foregroundStyle(.white)
            } else if model.hasVideo, let player = model.player {
                PlayerView(player: player)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 42))
                    Text(model.hasAudio ? "This file has audio and no picture" : "No picture in this file")
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video preview")
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button(action: model.togglePlay) {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 20)
            }
            .buttonStyle(.bordered)
            .disabled(model.player == nil || model.isExporting)
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            .help(model.isPlaying ? "Pause" : "Play")

            Text("\(TimeCode.format(model.currentTime))  /  \(TimeCode.format(model.duration))")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
                .accessibilityLabel("Playback time \(TimeCode.format(model.currentTime)) of \(TimeCode.format(model.duration))")
            Spacer()
        }
    }

    private var timeline: some View {
        VStack(spacing: 4) {
            TrimTimeline(
                duration: model.duration,
                current: model.currentTime,
                start: Binding(get: { model.clipStart }, set: { model.setClipStart($0) }),
                end: Binding(get: { model.clipEnd }, set: { model.setClipEnd($0) }),
                showsHandles: model.mode == .clip,
                onScrub: { model.scrub(to: $0) }
            )
            .disabled(model.isExporting || model.duration <= 0)
            HStack {
                Text(TimeCode.format(0))
                Spacer()
                if model.mode == .clip {
                    Text("Selection \(TimeCode.format(model.exportSeconds))")
                }
                Spacer()
                Text(TimeCode.format(model.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var clipControls: some View {
        HStack(alignment: .bottom, spacing: 16) {
            TimeField(
                title: "Start",
                seconds: Binding(get: { model.clipStart }, set: { model.setClipStart($0) }),
                minimum: 0,
                maximum: max(0, model.clipEnd - modelMinimumGap),
                onInvalid: { model.noticeMessage = "Use a time like 01:23.4" }
            )
            TimeField(
                title: "End",
                seconds: Binding(get: { model.clipEnd }, set: { model.setClipEnd($0) }),
                minimum: min(model.duration, model.clipStart + modelMinimumGap),
                maximum: model.duration,
                onInvalid: { model.noticeMessage = "Use a time like 01:23.4" }
            )
            Spacer()
            Button("Play selection") { model.playSelection() }
                .buttonStyle(.bordered)
                .disabled(model.isExporting || model.player == nil)
                .help("Plays from the start handle to the end handle")
        }
        .disabled(model.isExporting)
    }

    private var modelMinimumGap: Double {
        guard model.duration > 0 else { return 0.1 }
        return min(0.1, model.duration)
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("File name")
                    .frame(width: 78, alignment: .leading)
                    .foregroundStyle(.secondary)
                TextField("File name", text: Binding(
                    get: { model.outputBaseName },
                    set: { model.userEditedName($0) }
                ))
                .textFieldStyle(.roundedBorder)
                Text(".mp3")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Text("Save to")
                    .frame(width: 78, alignment: .leading)
                    .foregroundStyle(.secondary)
                Text(model.displayPath(model.saveDirectory))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                Button("Choose…") { model.chooseSaveFolder() }
                Button("Next to Video") { model.useSourceFolder() }
                    .disabled(model.videoURL == nil)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("Quality")
                        .frame(width: 78, alignment: .leading)
                        .foregroundStyle(.secondary)
                    Picker("Quality", selection: $model.quality) {
                        ForEach(MP3Quality.allCases) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("MP3 quality")
                }
                Text("\(model.estimatedSizeLabel). \(model.quality.detail)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 88)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .disabled(model.isExporting)
    }

    private var progressRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.progress < 0.01 ? "Preparing…" : "Converting… \(Int(model.progress * 100))%")
                    .font(.headline)
                Spacer()
                Button("Cancel") { model.cancelExport() }
                    .keyboardShortcut(.cancelAction)
            }
            ProgressView(value: model.progress)
                .progressViewStyle(.linear)
                .accessibilityLabel("Conversion progress")
                .accessibilityValue("\(Int(model.progress * 100)) percent")
        }
    }

    private func successBanner(_ url: URL) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your MP3 is ready")
                    .font(.headline)
                Text(url.lastPathComponent)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("Show in Finder") { model.showInFinder() }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func banner(_ text: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct TimeField: View {
    let title: String
    @Binding var seconds: Double
    let minimum: Double
    let maximum: Double
    var onInvalid: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(title, text: $text)
                .focused($focused)
                .font(.system(.body, design: .monospaced))
                .multilineTextAlignment(.center)
                .frame(width: 118)
                .textFieldStyle(.roundedBorder)
                .onSubmit(commit)
                .accessibilityLabel(title)
        }
        .onAppear { text = TimeCode.format(seconds) }
        .onValueChange(of: seconds) { newValue in
            if !focused {
                text = TimeCode.format(newValue)
            }
        }
        .onValueChange(of: focused) { isFocused in
            if !isFocused {
                commit()
            }
        }
    }

    private func commit() {
        let formatted = TimeCode.format(seconds)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == formatted {
            text = formatted
            return
        }
        guard let parsed = TimeCode.parse(trimmed) else {
            text = formatted
            onInvalid()
            return
        }
        let clamped = min(max(parsed, minimum), maximum)
        seconds = clamped
        text = TimeCode.format(seconds)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(ConverterModel())
    }
}
