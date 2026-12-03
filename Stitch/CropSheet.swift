import SwiftUI

struct CropSheet: View {
    @ObservedObject var model: StitchModel
    let index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var top = 0
    @State private var bottom = 0
    @State private var startTop: Int?
    @State private var startBottom: Int?

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(L.f("crop.title", index + 1)).font(.headline).accessibilityIdentifier("crop.title")
                Spacer()
                Text(L.f("crop.size", visible)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            Text(L.t("crop.hint")).font(.footnote).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let slice, model.previews.indices.contains(index) {
                GeometryReader { geo in
                    let scale = min(geo.size.width / CGFloat(slice.width), geo.size.height / CGFloat(slice.height))
                    let w = CGFloat(slice.width) * scale
                    let h = CGFloat(slice.height) * scale
                    ZStack(alignment: .top) {
                        Image(decorative: model.previews[index], scale: 1).resizable().frame(width: w, height: h)
                        Rectangle().fill(.black.opacity(0.5)).frame(width: w, height: CGFloat(top) * scale)
                        Rectangle().fill(.black.opacity(0.5)).frame(width: w, height: CGFloat(bottom) * scale)
                            .offset(y: h - CGFloat(bottom) * scale)
                        handle(id: "crop.top").offset(y: CGFloat(top) * scale - 22)
                            .gesture(DragGesture().onChanged { value in
                                if startTop == nil { startTop = top }
                                set(top: (startTop ?? 0) + Int(value.translation.height / scale), bottom: bottom)
                            }.onEnded { _ in startTop = nil })
                        handle(id: "crop.bottom").offset(y: h - CGFloat(bottom) * scale - 22)
                            .gesture(DragGesture().onChanged { value in
                                if startBottom == nil { startBottom = bottom }
                                set(top: top, bottom: (startBottom ?? 0) - Int(value.translation.height / scale))
                            }.onEnded { _ in startBottom = nil })
                    }
                    .frame(width: w, height: h)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            HStack(spacing: 10) {
                Button(L.t("crop.reset")) { set(top: 0, bottom: 0) }
                    .frame(maxWidth: .infinity, minHeight: 48).card()
                    .accessibilityIdentifier("crop.reset")
                Button {
                    model.update { $0.crop(index, top: top, bottom: bottom) }
                    dismiss()
                } label: {
                    Text(L.t("crop.done")).bold().frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(.white).background(Theme.blue, in: RoundedRectangle(cornerRadius: 12))
                }.accessibilityIdentifier("crop.done")
            }.buttonStyle(.plain)
        }
        .padding(16)
        .onAppear {
            top = slice?.top ?? 0
            bottom = slice?.bottom ?? 0
        }
    }

    private var slice: Slice? {
        guard let draft = model.draft, draft.slices.indices.contains(index) else { return nil }
        return draft.slices[index]
    }

    private var visible: Int { (slice?.height ?? 0) - top - bottom }

    private func set(top newTop: Int, bottom newBottom: Int) {
        guard let slice else { return }
        let t = min(max(0, newTop), slice.height - Draft.minimumSliceHeight)
        top = t
        bottom = min(max(0, newBottom), slice.height - t - Draft.minimumSliceHeight)
    }

    private func handle(id: String) -> some View {
        ZStack {
            Rectangle().fill(Theme.lemon).frame(height: 3)
            Capsule().fill(Theme.lemon).frame(width: 56, height: 14)
                .overlay(Image(systemName: "line.3.horizontal").font(.caption2.bold()).foregroundStyle(Theme.navy))
        }
        .frame(height: 44).contentShape(Rectangle())
        .accessibilityElement().accessibilityLabel(L.t(id)).accessibilityIdentifier(id)
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 20 : -20
            if id == "crop.top" { set(top: top + step, bottom: bottom) } else { set(top: top, bottom: bottom + step) }
        }
    }
}
