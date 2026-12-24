import SwiftUI
#if os(iOS)
import UIKit
#endif

extension View {
    /// The heights of Theo's sheets (Details, Plan For, Move, Tags, a Matrix cluster). On iPhone
    /// half the screen first, pulled up to the whole. On iPad the standard form sheet: at half
    /// height a sheet was a strip over an empty screen, with the Details' Plan row cut in two.
    /// Decided by the device, not the size class: inside a form sheet an iPad reports a compact
    /// width too.
    @MainActor @ViewBuilder
    func theoSheetDetents() -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            presentationDetents([.large])
                .presentationSizing(.form)
        } else {
            presentationDetents([.medium, .large])
        }
        #else
        presentationDetents([.medium, .large])
        #endif
    }
}
