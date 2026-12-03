import SwiftUI

struct ResultScreen: View {
    enum Layout {
        case long(Draft, watermark: Bool, mosaicLocked: Bool)
        case grid(GridDraft)
    }

    @ObservedObject var model: StitchModel
    let layout: Layout
    let open: (Panel) -> Void
    let deliver: (ExportTarget) -> Void

    var body: some View {
        switch layout {
        case .long(let draft, let watermark, let mosaicLocked):
            LongResultEditor(model: model, draft: draft, watermark: watermark, mosaicLocked: mosaicLocked,
                             open: open, deliver: deliver)
        case .grid(let draft):
            GridResultEditor(model: model, draft: draft, deliver: deliver)
        }
    }
}

struct ResultHeader<Trailing: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack {
            IconButton(icon: "chevron.left", title: L.t("common.back"), id: "result.back", action: back)
            Spacer(minLength: 4)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            trailing()
        }
    }
}

struct ResultActions: View {
    var saveTitle = L.t("result.save")
    var needsReview = false
    var locked = false
    let deliver: (ExportTarget) -> Void

    var body: some View {
        VStack(spacing: 4) {
            if needsReview {
                Text(L.t("result.confirmFirst")).font(.caption).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 7) {
                ActionButton(title: saveTitle, icon: "arrow.down.to.line", id: "result.save") { deliver(.photos) }
                ActionButton(title: L.t("result.share"), icon: "square.and.arrow.up",
                             id: "result.share", secondary: true) { deliver(.share) }
            }.disabled(locked).opacity(locked ? 0.58 : 1)
        }.padding(.horizontal, 16).padding(.vertical, 7).background(Theme.base)
    }
}

private struct LongResultEditor: View {
    private enum PreviewPosition: Hashable { case slice(Int), seam(Int) }
    private enum EditorSheet: Identifiable {
        case crop(Int), recording(Int)

        var id: String {
            switch self {
            case .crop(let index): return "crop.\(index)"
            case .recording(let index): return "recording.\(index)"
            }
        }
    }

    @ObservedObject var model: StitchModel
    let draft: Draft
    let watermark: Bool
    let mosaicLocked: Bool
    let open: (Panel) -> Void
    let deliver: (ExportTarget) -> Void
    @State private var current: Int?
    @State private var zoom = 1.0
    @State private var startOverlap: Int?
    @State private var undo: [Int: Seam] = [:]
    @State private var editorSheet: EditorSheet?
    @ScaledMetric(relativeTo: .body) private var controls = 44.0

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(preview.frame(minHeight: 150, maxHeight: .infinity))
            ScrollView { content(preview.frame(height: 150)) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .disabled(model.busy)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("long-result-screen")
        .sheet(item: $editorSheet) { target in
            Group {
                switch target {
                case .crop(let index):
                    CropSheet(model: model, index: index)
                case .recording(let index):
                    RecordingFrameOptions(draft: draft, index: index) { source in
                        editorSheet = nil
                        undo.removeValue(forKey: index)
                        undo.removeValue(forKey: index + 1)
                        model.replaceRecordingFrame(at: index, with: source)
                    }
                }
            }.presentationDetents([.large])
        }
    }

    private func content<Preview: View>(_ preview: Preview) -> some View {
        VStack(spacing: 9) {
            title
            let layout = ExportLayout(draft, watermark: watermark)
            HStack {
                Text(L.f("result.dimensions", draft.slices.count, layout.width, layout.height))
                    .accessibilityIdentifier("result.dimensions")
                Spacer()
                Text(draft.format.title)
            }.font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            preview
            if let current, let seam = draft.seams.first(where: { $0.id == current }) { seamControls(seam) }
            HStack(spacing: 6) {
                tool(.mosaic, title: L.t("feature.mosaic"), detail: L.f("result.maskCount", draft.masks.count),
                     icon: "square.grid.3x3.fill", color: Theme.blue)
                tool(.style, title: L.t("result.style"), detail: draft.format.title + " · " + draft.style.palette.title,
                     icon: "rectangle.inset.filled", color: Theme.yellow)
            }
            if mosaicLocked, !draft.masks.isEmpty {
                Button(L.t("result.clearMasks")) { model.update { $0.masks = [] } }
                    .frame(minHeight: 44).accessibilityIdentifier("result.clearMasks")
            }
        }.padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var title: some View {
        ResultHeader(title: L.t("result.title"), back: model.closeResult) {
            IconButton(icon: zoom == 1 ? "plus.magnifyingglass" : "minus.magnifyingglass",
                       title: L.t("result.zoom"), id: "result.zoom") { zoom = zoom == 1 ? 1.65 : 1 }
        }
    }

    private var preview: some View {
        ScrollViewReader { reader in
            HStack(alignment: .top, spacing: 7) {
                ScrollView {
                    VStack(spacing: 3) {
                        Button {
                            current = nil
                            reader.scrollTo(PreviewPosition.slice(0), anchor: .top)
                        } label: { Image(systemName: "arrow.up.to.line").frame(width: 42, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel(L.t("result.top")).accessibilityIdentifier("result.top")
                        ForEach(draft.seams) { seam in
                            Button {
                                openSeam(seam)
                                reader.scrollTo(PreviewPosition.seam(seam.id), anchor: .center)
                            } label: {
                                Text("\(seam.id)")
                                    .font(.caption.bold().monospacedDigit())
                                    .frame(width: 42, height: 44)
                                    .background(!seam.confirmed ? Theme.lemon : Theme.blue,
                                                in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain)
                            .accessibilityLabel(L.f("seam.title", seam.id))
                            .accessibilityHint(L.t(!seam.confirmed ? "seam.review" : "seam.adjust"))
                            .accessibilityIdentifier("seam.jump.\(seam.id)")
                        }
                    }
                }.frame(width: 44)
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(spacing: 0) {
                            ForEach(draft.slices.indices, id: \.self) { index in
                                if index > 0 {
                                    let seam = draft.seams[index - 1]
                                    Button { openSeam(seam) } label: {
                                        Label(L.f("seam.title", seam.id) + " · " +
                                              L.t(!seam.confirmed ? "seam.review" : "seam.adjust"),
                                              systemImage: "slider.horizontal.3")
                                            .font(.caption2.bold())
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(!seam.confirmed ? Theme.lemon : Theme.blue)
                                    }.buttonStyle(.plain)
                                    .accessibilityIdentifier("seam.inline.\(index)")
                                    .id(PreviewPosition.seam(index))
                                }
                                PreviewSlice(draft: draft, index: index, images: model.previews,
                                             width: geometry.size.width * zoom)
                                    .overlay(alignment: .topTrailing) {
                                        Button { editorSheet = .crop(index) } label: {
                                            Image(systemName: "scissors").font(.footnote.bold())
                                                .foregroundStyle(Theme.navy)
                                                .frame(width: 36, height: 36)
                                                .background(.white.opacity(0.92), in: Circle())
                                                .frame(width: 44, height: 44)
                                        }.buttonStyle(.plain)
                                        .accessibilityLabel(L.f("crop.title", index + 1))
                                        .accessibilityIdentifier("slice.crop.\(index)")
                                    }
                                    .id(PreviewPosition.slice(index))
                            }
                        }
                        .frame(width: geometry.size.width * zoom)
                        .clipShape(RoundedRectangle(cornerRadius: geometry.size.width * CGFloat(draft.style.radius) / 100))
                        .padding(geometry.size.width * CGFloat(draft.style.border) / 100)
                        .background(Color(cgColor: draft.style.palette.color))
                    }
                    .scrollIndicators(.visible)
                }.clipShape(RoundedRectangle(cornerRadius: 9))
            }.padding(8).card(Theme.blue.opacity(0.65))
        }
    }

    private func openSeam(_ seam: Seam) {
        current = seam.id
        if draft.isRecording, !seam.confirmed { editorSheet = .recording(seam.id) }
    }

    private func seamControls(_ seam: Seam) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.f("seam.title", seam.id)).font(.headline).accessibilityIdentifier("seam.editing")
            HStack(spacing: 4) {
                compared(seam.id - 1, seam: seam, label: L.t("seam.previous"))
                compared(seam.id, seam: seam, label: L.t("seam.next"))
            }.frame(height: 64)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4).onChanged { value in
                if startOverlap == nil { startOverlap = seam.overlap; undo[seam.id] = seam }
                if let original = startOverlap { change(seam, overlap: original - Int(value.translation.height), record: false) }
            }.onEnded { _ in startOverlap = nil })
            .accessibilityHint(L.t("seam.drag"))
            Text(L.f("seam.offset", seam.overlap)).font(.caption.monospacedDigit())
                .accessibilityIdentifier("seam.offset")
            HStack(spacing: 5) {
                Button("−1 px") { change(seam, overlap: seam.overlap - 1) }
                    .accessibilityIdentifier("seam.minus")
                Button("+1 px") { change(seam, overlap: seam.overlap + 1) }
                    .accessibilityIdentifier("seam.plus")
                Spacer(minLength: 2)
                Button(L.t("seam.done")) {
                    model.update { $0.seams[seam.id - 1].confirmed = true }
                    current = nil
                }
                .accessibilityIdentifier("seam.done")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            ViewThatFits(in: .horizontal) {
                HStack { seamUtilities(seam) }
                VStack(alignment: .leading, spacing: 0) { seamUtilities(seam) }
            }.font(.caption.weight(.semibold))
            if draft.isRecording {
                Button { editorSheet = .recording(seam.id) } label: {
                    Label(L.t("recording.repick"), systemImage: "film")
                        .font(.footnote.bold()).frame(minHeight: 44)
                }.accessibilityIdentifier("recording.repick")
            }
        }
        .padding(8).card()
    }

    @ViewBuilder private func seamUtilities(_ seam: Seam) -> some View {
        if let candidate = seam.alternate {
            Button(L.f("seam.candidate", candidate)) { change(seam, overlap: candidate) }
                .frame(minHeight: controls).accessibilityIdentifier("seam.candidate")
        }
        if let candidate = seam.secondCandidate {
            Button(L.f("seam.candidate", candidate)) { change(seam, overlap: candidate) }
                .frame(minHeight: controls).accessibilityIdentifier("seam.candidate2")
        }
        Button(L.t("seam.undo")) {
            if let old = undo.removeValue(forKey: seam.id) {
                model.update { $0.seams[seam.id - 1] = old; $0.masks = [] }
            }
        }.disabled(undo[seam.id] == nil).frame(minHeight: controls).accessibilityIdentifier("seam.undo")
        Button(L.t("seam.auto")) { change(seam, overlap: seam.automatic) }
            .frame(minHeight: controls).accessibilityIdentifier("seam.auto")
    }

    private func compared(_ index: Int, seam: Seam, label: String) -> some View {
        Color.clear.overlay {
            if let image = seamStrip(at: index, seam: seam) {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            }
        }.background(Theme.base).clipped()
         .overlay(alignment: .topLeading) { Text(label).font(.caption2.bold()).padding(3).background(.white) }
         .accessibilityLabel(label)
    }

    private func seamStrip(at index: Int, seam: Seam) -> CGImage? {
        guard model.previews.indices.contains(index) else { return nil }
        let image = model.previews[index]
        let slice = draft.slices[index]
        let visibleStart = slice.top + draft.removed(at: index)
        let visibleEnd = slice.height - slice.bottom
        let first = index == seam.id ? visibleStart : max(visibleStart, visibleEnd - 120)
        let end = index == seam.id ? min(visibleEnd, visibleStart + 120) : visibleEnd
        let scale = CGFloat(image.height) / CGFloat(slice.height)
        let y = (CGFloat(first) * scale).rounded(.down)
        let last = min(CGFloat(image.height), (CGFloat(end) * scale).rounded(.up))
        return image.cropping(to: CGRect(x: 0, y: y, width: CGFloat(image.width), height: last - y))
    }

    private func change(_ seam: Seam, overlap: Int, record: Bool = true) {
        let index = seam.id
        let downstream = draft.isRecording ? 0 : draft.seams.first(where: { $0.id == index + 1 })?.overlap ?? 0
        let allowed = max(0, min(draft.limit(index), draft.slices[index].visibleHeight - downstream - 1))
        let value = min(max(0, overlap), allowed)
        guard value != seam.overlap else { return }
        if record { undo[index] = seam }
        model.update {
            $0.seams[index - 1].overlap = value
            $0.seams[index - 1].confirmed = false
            $0.masks = []
        }
        if !draft.masks.isEmpty { model.status = L.t("seam.remask") }
    }

    private func tool(_ panel: Panel, title: String, detail: String, icon: String, color: Color) -> some View {
        Button { open(panel) } label: {
            ItemRow(title: title, detail: detail, icon: icon, color: color)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading).card()
        }.buttonStyle(.plain).accessibilityIdentifier("result." + panel.rawValue)
    }

    private var buttons: some View {
        ResultActions(saveTitle: L.t(draft.format == .pdf ? "result.savePNG" : "result.save"),
                      needsReview: draft.needsReview, locked: draft.needsReview, deliver: deliver)
    }
}

struct PreviewSlice: View {
    let draft: Draft
    let index: Int
    let images: [CGImage]
    let width: CGFloat

    var body: some View {
        let slice = draft.slices[index]
        let scale = width / CGFloat(draft.canvasWidth)
        let skip = slice.top + draft.removed(at: index)
        let height = CGFloat(slice.visibleHeight - draft.removed(at: index)) * scale
        let content = CGRect(x: 0, y: 0, width: CGFloat(draft.canvasWidth), height: CGFloat(draft.contentHeight))
        let top = content.maxY - CGFloat(draft.seamY(index))
        let visible = CGRect(x: 0, y: top - CGFloat(slice.height - skip - slice.bottom),
                             width: content.width, height: CGFloat(slice.height - skip - slice.bottom))
        let imageRect = CGRect(x: CGFloat(draft.canvasWidth - slice.width) / 2, y: top + CGFloat(skip - slice.height),
                               width: CGFloat(slice.width), height: CGFloat(slice.height))
        let regions = MosaicRenderer.regions(draft.masks, content: content).filter { $0.rect.intersects(visible) }
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color(cgColor: draft.style.palette.color))
            if images.indices.contains(index) {
                let image = images[index]
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: imageRect.width * scale, height: imageRect.height * scale)
                    .offset(x: imageRect.minX * scale, y: -CGFloat(skip) * scale)
                if !regions.isEmpty {
                    Canvas { graphics, size in
                        graphics.withCGContext { context in
                            context.translateBy(x: 0, y: size.height)
                            context.scaleBy(x: scale, y: -scale)
                            context.translateBy(x: 0, y: -visible.minY)
                            let rasterScale = CGFloat(image.width) / imageRect.width
                            MosaicRenderer.drawEffects(regions, image: image, imageRect: imageRect, visible: visible,
                                                       rasterScale: rasterScale, minimumBlock: 8 * rasterScale,
                                                       background: draft.style.palette.color, in: context)
                            MosaicRenderer.drawCovers(regions, visible: visible, in: context)
                        }
                    }.frame(width: width, height: height)
                }
            }
        }.frame(width: width, height: height, alignment: .topLeading).clipped()
         .accessibilityHidden(true)
    }
}
