import SwiftUI

struct StatusPill: View {
    let text: String
    var dot: Color?
    let tint: Color
    let bg: Color
    var bordered: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if let dot {
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(bg, in: Capsule())
        .overlay(Capsule().strokeBorder(bordered ? Color.tsumigeyaBorder : Color.clear))
    }
}
