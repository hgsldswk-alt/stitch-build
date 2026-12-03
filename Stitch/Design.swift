import SwiftUI

enum Theme {
    static let base = Color(red: 0.98, green: 0.965, blue: 0.943)
    static let coral = Color(red: 1, green: 107 / 255, blue: 107 / 255)
    static let action = Color(red: 229 / 255, green: 72 / 255, blue: 77 / 255)
    static let navy = Color(red: 36 / 255, green: 54 / 255, blue: 90 / 255)
    static let lemon = Color(red: 1, green: 209 / 255, blue: 102 / 255)
    static let ink = Color(red: 0.17, green: 0.13, blue: 0.15)
    static let muted = Color(red: 0.39, green: 0.33, blue: 0.35)
    static let pink = Color(red: 1, green: 0.91, blue: 0.88)
    static let blue = Color(red: 0.91, green: 0.94, blue: 0.98)
    static let yellow = Color(red: 1, green: 0.95, blue: 0.81)
}

extension View {
    func card(_ color: Color = .white) -> some View {
        background(color, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}

struct ActionButton: View {
    let title: String
    let icon: String
    let id: String
    var secondary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 5)
                .foregroundStyle(secondary ? Theme.navy : .white)
                .background(secondary ? Theme.pink : Theme.action, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct IconButton: View {
    let icon: String
    let title: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.navy)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

struct IconTile: View {
    let icon: String
    var color = Theme.blue
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(Theme.navy)
            .background(color, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct ItemRow: View {
    let title: String
    let detail: String
    let icon: String
    var color = Theme.blue
    var arrow = false

    var body: some View {
        HStack(spacing: 9) {
            IconTile(icon: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Theme.muted) }
            }
            Spacer(minLength: 0)
            if arrow {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct Notice: View {
    let text: String
    var icon = "info.circle"

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("status.notice")
    }
}

struct SheetTitle: View {
    let title: String
    let id: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            IconButton(icon: "xmark", title: L.t("common.close"), id: id) { dismiss() }
        }
    }
}
