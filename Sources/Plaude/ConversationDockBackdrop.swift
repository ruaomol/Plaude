import SwiftUI

/// Installed Claude shared-1 mj/hj/ju: a page-backed dock overlays the
/// transcript. Its ::before is 40px page-fade-b-soft, not a clipped scroll view.
struct ConversationDockBackdrop: View {
    var topInset: CGFloat = 0

    var body: some View {
        Theme.canvas
            .overlay(alignment: .top) {
                LinearGradient(stops: [
                    .init(color: Theme.canvas.opacity(0), location: 0),
                    .init(color: Theme.canvas.opacity(0.16), location: 0.25),
                    .init(color: Theme.canvas.opacity(0.5), location: 0.5),
                    .init(color: Theme.canvas.opacity(0.84), location: 0.75),
                    .init(color: Theme.canvas, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .frame(height: 40)
                .offset(y: -40)
            }
            .padding(.top, topInset)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
