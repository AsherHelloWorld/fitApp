import SwiftUI
import UIKit

struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// Wraps the system share sheet: save the export to Files / iCloud Drive, AirDrop it, etc.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
