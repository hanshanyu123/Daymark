import SwiftUI

enum RoseInkTheme {
    static let surface = color(0xFAF8F7)
    static let surfaceRaised = color(0xFFFFFF)
    static let surfaceSubtle = color(0xF1EEED)
    static let heroNumber = color(0x000000)
    static let textPrimary = color(0x1C1C1E)
    static let textSecondary = color(0x69676A)
    static let accent = color(0xFF2D55)
    static let accentSoft = color(0xFFEBEE)
    static let onAccent = color(0xFFFFFF)
    static let barMuted = color(0xFFB4BF)
    static let separator = color(0xEEEAE9)
    static let focusPaper = color(0xFFFEFC)

    static func color(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct RoseInkTabs<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let selected = selection == value
                Button {
                    selection = value
                } label: {
                    Text(title(value))
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? RoseInkTheme.accent : RoseInkTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected {
                                Capsule().fill(RoseInkTheme.accent).frame(width: 26, height: 2.5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(RoseInkTheme.separator).frame(height: 0.5).offset(y: 1)
        }
    }
}

extension View {
    func roseInkCard() -> some View {
        self.background(RoseInkTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 3)
    }

    func roseInkRow(separator: Bool = false, vertical: CGFloat = 8, horizontal: CGFloat = 24) -> some View {
        self.listRowInsets(EdgeInsets(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal))
            .listRowBackground(Color.clear)
            .listRowSeparator(separator ? .visible : .hidden, edges: .bottom)
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparatorTint(RoseInkTheme.separator)
    }
}
