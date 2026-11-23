import AVFoundation
import AVKit
import SwiftUI

/// System AirPlay picker bound to a single `AVPlayer`, so only RadioBar's audio is routed
/// and the rest of the Mac keeps playing locally.
struct AirPlayButton: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.player = player
        picker.isRoutePickerButtonBordered = false
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {
        picker.player = player
    }
}
