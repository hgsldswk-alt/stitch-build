import SwiftUI

struct GridResultEditor: View {
    @ObservedObject var model: StitchModel
    let draft: GridDraft
    let deliver: (ExportTarget) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ResultHeader(title: L.t("grid.title"), back: model.closeResult) {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
                let layout = GridLayout(draft)
                Text(L.f("grid.dimensions", draft.sources.count, layout.width, layout.height))
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("result.dimensions")
                controls
                Text(L.t("grid.reorder")).font(.caption).foregroundStyle(Theme.muted)
                preview(layout)
            }.padding(.horizontal, 16).padding(.vertical, 6)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ResultActions(deliver: deliver) }
        .disabled(model.busy)
    }

    private var controls: some View {
        VStack(spacing: 4) {
            optionRow(L.t("grid.mode")) {
                option(L.t("grid.mode.square"), selected: !draft.isFull, id: "grid.mode.square") {
                    model.updateGrid { $0.setFull(false) }
                }
                option(L.t("grid.mode.full"), selected: draft.isFull, id: "grid.mode.full") {
                    model.updateGrid { $0.setFull(true) }
                }
            }
            HStack(spacing: 8) {
                Text(L.f("grid.columns", draft.columns)).font(.subheadline.bold())
                    .accessibilityIdentifier("grid.columns.value")
                Spacer()
                IconButton(icon: "minus", title: L.t("grid.columns.less"), id: "grid.columns.less") {
                    model.updateGrid { $0.columns -= 1 }
                }.disabled(draft.columns <= draft.range.lowerBound)
                IconButton(icon: "plus", title: L.t("grid.columns.more"), id: "grid.columns.more") {
                    model.updateGrid { $0.columns += 1 }
                }.disabled(draft.columns >= draft.range.upperBound)
            }
            optionRow(L.t("grid.spacing")) {
                ForEach(GridDraft.spacings, id: \.self) { spacing in
                    option(L.f("grid.spacing.value", spacing), selected: draft.spacing == spacing,
                           id: "grid.spacing.\(spacing)") { model.updateGrid { $0.spacing = spacing } }
                }
            }
            optionRow(L.t("grid.format")) {
                ForEach(ExportFormat.gridFormats) { format in
                    option(format == .jpg ? "JPEG" : format.title, selected: draft.format == format,
                           id: "grid.format.\(format.id)") { model.updateGrid { $0.format = format } }
                }
            }
        }.padding(9).card()
    }

    private func optionRow<Options: View>(_ title: String, @ViewBuilder options: () -> Options) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.bold()).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                options()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                HStack(spacing: 6, content: options)
            }
        }
    }

    private func option(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(selected ? .bold : .regular))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
                .background(selected ? Theme.yellow : Theme.blue, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
         .accessibilityIdentifier(id)
    }

    private func preview(_ layout: GridLayout) -> some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / CGFloat(layout.width)
            let cellWidth = CGFloat(layout.tileWidth) * scale
            let cellHeight = CGFloat(layout.tileHeight) * scale
            let gap = CGFloat(layout.spacing) * scale
            let columns = Array(repeating: GridItem(.fixed(cellWidth), spacing: gap), count: layout.columns)
            LazyVGrid(columns: columns, alignment: .leading, spacing: gap) {
                ForEach(draft.sources) { source in
                    photo(source, width: cellWidth, height: cellHeight, fit: layout.full)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .aspectRatio(CGFloat(layout.width) / CGFloat(layout.height), contentMode: .fit)
        .background(.white)
        .accessibilityIdentifier("grid.preview")
    }

    private func photo(_ source: Source, width: CGFloat, height: CGFloat, fit: Bool) -> some View {
        ZStack {
            if let image = model.gridPreviews[source.id] {
                if fit {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                }
            } else {
                Rectangle().fill(Theme.blue)
            }
        }
        .frame(width: width, height: height)
        .clipped().contentShape(Rectangle())
        .draggable(source.id)
        .dropDestination(for: String.self, action: { items, _ in
            guard items.count == 1, let first = items.first else { return false }
            return model.moveGrid(first, to: source.id)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.f("home.image", (draft.sources.firstIndex(of: source) ?? 0) + 1))
        .accessibilityIdentifier("grid.photo.\(source.id)")
        .accessibilityAction(named: Text(L.t("grid.moveEarlier"))) { move(source, by: -1) }
        .accessibilityAction(named: Text(L.t("grid.moveLater"))) { move(source, by: 1) }
    }

    private func move(_ source: Source, by offset: Int) {
        guard let index = draft.sources.firstIndex(of: source), draft.sources.indices.contains(index + offset) else { return }
        _ = model.moveGrid(source.id, to: draft.sources[index + offset].id)
    }
}
