import AppKit
import SwiftUI

/// Sets the window title and a comfortable first size without resizing later.
struct WindowSizer: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            self.configure(view, context.coordinator, attempt: 0)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        configure(view, context.coordinator, attempt: 0)
    }

    private func configure(_ view: NSView, _ coordinator: Coordinator, attempt: Int) {
        guard !coordinator.didConfigure else { return }
        guard let window = view.window else {
            guard attempt < 8 else { return }
            DispatchQueue.main.async {
                self.configure(view, coordinator, attempt: attempt + 1)
            }
            return
        }
        coordinator.didConfigure = true
        window.title = "MP4 to MP3"
        window.minSize = NSSize(width: 680, height: 580)
        window.setContentSize(NSSize(width: 800, height: 680))
        window.center()
    }

    final class Coordinator {
        var didConfigure = false
    }
}
