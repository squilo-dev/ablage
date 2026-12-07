import AblageCore
import SwiftUI

/// The pinboard colour of a pinned card as a small dot (compact cards; regular cards show it in the footer).
/// A ring in the card colour keeps it visible on images and colour swatches.
struct PinboardDot: View {
    var item: ClipItem
    var store: ItemStore

    var body: some View {
        if let boardID = item.pinboardID, let board = store.pinboard(boardID) {
            Circle()
                .fill(board.color.color)
                .frame(width: 8, height: 8)
                .padding(2)
                .background(CardColors.background, in: .circle)
                .help(board.name)
                .allowsHitTesting(false)
        }
    }
}
