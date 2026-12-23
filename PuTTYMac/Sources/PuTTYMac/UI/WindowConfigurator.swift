import AppKit
import SwiftUI

/// Gives the SwiftUI window a sane minimum size and opens large enough for the
/// session list and the detail pane to be visible together.
struct WindowConfigurator: NSViewRepresentable {
    final class Coordinator {
        var configured = false
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        configure(view: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configure(view: nsView, coordinator: context.coordinator)
    }

    private func configure(view: NSView, coordinator: Coordinator) {
        guard !coordinator.configured else { return }
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            coordinator.configured = true
            window.contentMinSize = NSSize(width: 1180, height: 700)
            if window.contentView?.bounds.width ?? 0 < 1180 {
                window.setContentSize(NSSize(width: 1320, height: 800))
                window.center()
            }
        }
    }
}
