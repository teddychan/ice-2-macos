import DragonKit
import SwiftUI

struct VisibilityPicker: View {
    @Binding var visibility: ItemVisibility

    private enum Position {
        case first
        case middle
        case last
    }

    var body: some View {
        HStack(spacing: 0) {
            segment(.show, title: L("app.general.items.show"), position: .first)
            segment(.hide, title: L("app.general.items.hide"), position: .middle)
            segment(.invisible, title: L("app.general.items.invisible"), position: .last)
        }
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .frame(width: 240)
    }

    private func segment(_ value: ItemVisibility, title: String, position: Position) -> some View {
        Button {
            visibility = value
        } label: {
            Text(title)
                .font(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            if visibility == value {
                UnevenRoundedRectangle(
                    topLeadingRadius: position == .first ? 0 : 5,
                    bottomLeadingRadius: position == .first ? 0 : 5,
                    bottomTrailingRadius: position == .last ? 0 : 5,
                    topTrailingRadius: position == .last ? 0 : 5
                )
                .fill(Color.accentColor)
            }
        }
        .foregroundStyle(visibility == value ? Color.white : Color.primary)
        .accessibilityLabel(title)
        .accessibilityAddTraits(visibility == value ? .isSelected : [])
    }
}
