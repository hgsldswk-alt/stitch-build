import SwiftUI
import UIKit
import Photos

struct SettingsPanel: View {
    @ObservedObject var model: StitchModel
    @ObservedObject var purchases: Purchases
    let openCode: () -> Void
    let importFiles: () -> Void
    let upgrade: () -> Void
    let demo: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 11) {
                SheetTitle(title: L.t("settings.title"), id: "settings.close")
                row("settings.code", detail: "ST1", icon: "text.badge.plus", action: openCode)
                row("settings.demo", detail: "", icon: "rectangle.on.rectangle", action: demo)
                row("settings.import", detail: L.t("settings.import.detail"), icon: "folder", action: importFiles)
                if !Launch.freePeriod {
                    if !purchases.entitlement.hasPro {
                        row("paywall.title", id: "settings.upgrade", detail: L.t("paywall.promise"), icon: "lock.open", action: upgrade)
                    }
                    row("purchase.restore", id: "settings.restore", detail: "", icon: "arrow.clockwise") {
                        Task { await purchases.restore() }
                    }.disabled(purchases.busy)
                }
                row("settings.photos", detail: L.t("home.enable"), icon: "photo.on.rectangle") {
                    if model.authorization == .notDetermined { model.requestRead() } else { PhotoAccess.manage(model.authorization) }
                }
                ItemRow(title: L.t("settings.privacy"), detail: L.t("settings.privacy.detail"), icon: "hand.raised")
                    .padding(10).card()
                if let message = purchases.message { Notice(text: message) }
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                let feedbackAddress: URLComponents? = {
                    var components = URLComponents(string: "mailto:2522855586@qq.com")
                    components?.queryItems = [URLQueryItem(name: "subject", value: "Screenshot Stitch \(version) Feedback")]
                    return components
                }()
                if let feedbackAddress, let feedbackURL = feedbackAddress.url {
                    let email = feedbackAddress.path
                    Link(destination: feedbackURL) {
                        ItemRow(title: L.t("settings.feedback"), detail: email, icon: "envelope", arrow: true)
                            .padding(.horizontal, 10).card()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.feedback")
                }
            }.padding(16)
        }
    }

    private func row(_ key: String, id: String? = nil, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ItemRow(title: L.t(key), detail: detail, icon: icon, arrow: true)
                .padding(.horizontal, 10).card()
        }.buttonStyle(.plain).accessibilityIdentifier(id ?? key)
    }
}

struct OrderPanel: View {
    @ObservedObject var model: StitchModel

    var body: some View {
        ScrollView {
            VStack(spacing: 7) {
                SheetTitle(title: L.t("order.title"), id: "order.close")
                if Set(model.selected.map(\.fingerprint)).count < model.selected.count {
                    Notice(text: L.t("order.duplicate"))
                }
                ForEach(Array(model.selected.enumerated()), id: \.offset) { index, source in
                    HStack(spacing: 5) {
                        if let image = model.grid[source.id] {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                                .frame(width: 32, height: 42).clipped().accessibilityHidden(true)
                        }
                        Text(L.f("home.image", index + 1)).font(.subheadline.bold())
                        Spacer()
                        IconButton(icon: "arrow.up", title: L.t("order.up"), id: "order.up.\(index)") { model.move(index, by: -1) }
                            .disabled(index == 0)
                        IconButton(icon: "arrow.down", title: L.t("order.down"), id: "order.down.\(index)") { model.move(index, by: 1) }
                            .disabled(index == model.selected.count - 1)
                        IconButton(icon: "minus.circle", title: L.t("order.remove"), id: "order.remove.\(index)") {
                            var next = model.selected
                            next.remove(at: index)
                            model.assign(next, manual: true)
                        }
                    }.padding(.horizontal, 7).card()
                }
            }.padding(16)
        }
    }
}

struct WidthPanel: View {
    let sources: [Source]
    let select: (WidthMode) -> Void

    var body: some View {
        VStack(spacing: 11) {
            SheetTitle(title: L.t("width.title"), id: "width.close")
            let narrow = sources.map(\.width).min() ?? 0
            let wide = sources.map(\.width).max() ?? 1
            Text(L.f("width.detail", narrow, wide)).font(.subheadline)
            ActionButton(title: L.f("width.fitValue", narrow, 100 * narrow / max(wide, 1)), icon: "arrow.left.and.right",
                         id: "width.fit") { select(.fit) }
            ActionButton(title: L.f("width.paddedValue", wide), icon: "rectangle.center.inset.filled",
                         id: "width.padded", secondary: true) { select(.padded) }
            Spacer()
        }.padding(16)
    }
}

struct LimitPanel: View {
    let count: Int
    let available: Bool
    let useFirst: () -> Void
    let sample: () -> Void
    let upgrade: () -> Void

    var body: some View {
        VStack(spacing: 11) {
            SheetTitle(title: L.t("limit.title"), id: "limit.close")
            Text(L.f("limit.detail", count)).font(.subheadline)
            ActionButton(title: L.t("limit.first"), icon: "rectangle.on.rectangle", id: "limit.first", action: useFirst)
            if available {
                ActionButton(title: L.t("limit.sample"), icon: "sparkles", id: "limit.sample", secondary: true, action: sample)
            }
            ActionButton(title: L.t("paywall.title"), icon: "lock.open", id: "limit.upgrade", secondary: true, action: upgrade)
            Spacer()
        }.padding(16)
    }
}

struct DeliveryPanel: View {
    let draft: Draft
    let showSamples: Bool
    let deliver: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            SheetTitle(title: L.t("delivery.title"), id: "delivery.close")
            let layout = ExportLayout(draft, watermark: showSamples && !draft.clean)
            if layout.scale < 1 {
                Notice(text: L.f("delivery.resize", layout.fullWidth, layout.fullHeight, layout.width, layout.height))
            }
            if showSamples, !draft.features.isEmpty {
                Text(L.t("paywall.samples")).font(.subheadline)
                ForEach(Feature.allCases.filter { draft.features.contains($0) }, id: \.self) { feature in
                    ItemRow(title: feature.title, detail: "", icon: feature.icon)
                }
            }
            ActionButton(title: L.t("delivery.confirm"), icon: "checkmark", id: "delivery.confirm", action: deliver)
            Spacer()
        }.padding(16)
    }
}

struct StylePanel: View {
    @ObservedObject var model: StitchModel
    let pro: Bool
    let gate: (Feature) -> Bool
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetTitle(title: L.t("result.style"), id: "style.close")
                if let draft = model.draft {
                    FrameSample(style: draft.style)
                    ViewThatFits(in: .horizontal) {
                        HStack { formats(draft) }
                        VStack(alignment: .leading) { formats(draft) }
                    }
                    ForEach(FramePalette.allCases) { palette in
                        Button {
                            var style = draft.style
                            style.palette = palette
                            if palette != .paper, !style.styled { style.border = 4 }
                            set(style)
                        } label: {
                            ItemRow(title: palette.title, detail: "", icon: "paintpalette",
                                    color: Color(cgColor: palette.color).opacity(0.45))
                        }.buttonStyle(.plain)
                         .accessibilityAddTraits(draft.style.palette == palette ? .isSelected : [])
                         .accessibilityIdentifier("style.palette." + palette.rawValue)
                    }
                    Stepper(L.f("style.border", draft.style.border), onIncrement: {
                        shift(draft.style, key: \.border, options: FrameStyle.widths, offset: 1)
                    }, onDecrement: {
                        shift(draft.style, key: \.border, options: FrameStyle.widths, offset: -1)
                    }).frame(minHeight: 44).accessibilityIdentifier("style.border")
                    Stepper(L.f("style.radius", draft.style.radius), onIncrement: {
                        shift(draft.style, key: \.radius, options: FrameStyle.radii, offset: 1)
                    }, onDecrement: {
                        shift(draft.style, key: \.radius, options: FrameStyle.radii, offset: -1)
                    }).frame(minHeight: 44).accessibilityIdentifier("style.radius")
                    if !pro {
                        Toggle(L.t("feature.watermark"), isOn: Binding(get: { draft.clean }, set: { value in
                            if !value || gate(.watermark) { model.update { $0.clean = value } }
                        })).frame(minHeight: 44).accessibilityIdentifier("style.clean")
                    }
                    if draft.detectedTop > 0 || draft.detectedBottom > 0 {
                        Toggle(L.t("style.cropChrome"), isOn: Binding(
                            get: { draft.slices.first?.top != 0 || draft.slices.last?.bottom != 0 },
                            set: { crop in
                                model.update {
                                    $0.slices[0].top = crop ? $0.detectedTop : 0
                                    $0.slices[$0.slices.count - 1].bottom = crop ? $0.detectedBottom : 0
                                    $0.masks = []
                                }
                                if !draft.masks.isEmpty { model.status = L.t("seam.remask") }
                            }))
                            .frame(minHeight: 44).accessibilityIdentifier("style.cropChrome")
                    }
                    if draft.style.styled {
                        Button(L.t("style.reset")) { model.update { $0.style = .plain } }
                            .frame(minHeight: 44).accessibilityIdentifier("style.reset")
                    }
                    ActionButton(title: L.t("style.copy"), icon: "doc.on.doc", id: "style.copy", secondary: true) {
                        UIPasteboard.general.string = StyleCode.encode(draft.style)
                        copied = true
                    }
                    if copied { Notice(text: L.t("style.copied")) }
                }
            }.padding(16)
        }
    }

    private func formats(_ draft: Draft) -> some View {
        ForEach(ExportFormat.longFormats) { format in
            Button(format.title) {
                if format != .pdf || gate(.pdf) { model.update { $0.format = format } }
            }.buttonStyle(.borderedProminent)
             .tint(draft.format == format ? Theme.navy : Theme.muted)
             .frame(minHeight: 44)
             .accessibilityAddTraits(draft.format == format ? .isSelected : [])
             .accessibilityIdentifier("style.format." + format.rawValue)
        }
    }

    private func set(_ style: FrameStyle) {
        if !style.styled || gate(.frame) { model.update { $0.style = style } }
    }

    private func shift(_ old: FrameStyle, key: WritableKeyPath<FrameStyle, Int>, options: [Int], offset: Int) {
        guard let index = options.firstIndex(of: old[keyPath: key]), options.indices.contains(index + offset) else { return }
        var style = old
        style[keyPath: key] = options[index + offset]
        set(style)
    }
}

struct FrameSample: View {
    let style: FrameStyle

    var body: some View {
        HStack(spacing: 12) {
            Image("HomeArt").resizable().scaledToFit().frame(height: 59).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(style.palette.title).font(.headline)
                Text(L.f("style.border", style.border) + " · " + L.f("style.radius", style.radius)).font(.caption)
            }
            Spacer()
        }.padding(10)
         .background(.white, in: RoundedRectangle(cornerRadius: CGFloat(style.radius) * 1.6))
         .padding(CGFloat(style.border) * 1.7)
         .background(Color(cgColor: style.palette.color), in: RoundedRectangle(cornerRadius: 14))
         .card().accessibilityElement(children: .combine).accessibilityIdentifier("style.preview")
    }
}

struct CodePanel: View {
    @ObservedObject var model: StitchModel
    @State private var code = ""
    @State private var preview: FrameStyle?
    @State private var invalid = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 11) {
                SheetTitle(title: L.t("settings.code"), id: "code.close")
                TextField(L.t("code.placeholder"), text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).card().accessibilityIdentifier("code.input")
                    .onChange(of: code) { _, _ in preview = nil; invalid = false }
                Button(L.t("code.paste")) {
                    code = (Launch.seed ? ProcessInfo.processInfo.environment["STITCH_STYLE_CODE"] : nil)
                        ?? UIPasteboard.general.string ?? ""
                }.frame(minHeight: 44).accessibilityIdentifier("code.paste")
                ActionButton(title: L.t("code.preview"), icon: "eye", id: "code.preview") {
                    preview = try? StyleCode.decode(code)
                    invalid = preview == nil
                }
                if invalid { Notice(text: L.t("error.code")) }
                if let preview {
                    FrameSample(style: preview)
                    ActionButton(title: L.t("code.apply"), icon: "checkmark", id: "code.apply") {
                        model.preferredStyle = preview
                        model.update { $0.style = preview }
                        model.persist()
                        dismiss()
                    }
                }
            }.padding(16)
        }
    }
}

struct MosaicPanel: View {
    private enum Effect: Hashable { case pixelate, blur, solid }

    @ObservedObject var model: StitchModel
    let draft: Draft
    @State private var segment = 0
    @State private var start: CGPoint?
    @State private var end: CGPoint?
    @State private var ellipse = false
    @State private var effect = Effect.pixelate

    var body: some View {
        ScrollView {
            VStack(spacing: 9) {
                Text(L.t("mosaic.instructions")).font(.footnote)
                HStack {
                    IconButton(icon: "chevron.left", title: L.t("seam.previous"), id: "mosaic.previous") {
                        segment -= 1; start = nil; end = nil
                    }.disabled(segment == 0)
                    Spacer()
                    Text(L.f("home.image", segment + 1)).font(.footnote.bold())
                    Spacer()
                    IconButton(icon: "chevron.right", title: L.t("seam.next"), id: "mosaic.next") {
                        segment += 1; start = nil; end = nil
                    }.disabled(segment + 1 == draft.slices.count)
                }
                canvas
                Toggle(L.t("mosaic.ellipse"), isOn: $ellipse).frame(minHeight: 44).accessibilityIdentifier("mosaic.ellipse")
                Picker(L.t("feature.mosaic"), selection: $effect) {
                    Text(L.t("mosaic.pixelate")).tag(Effect.pixelate)
                    Text(L.t("mosaic.blur")).tag(Effect.blur)
                    Text(L.t("mosaic.solid")).tag(Effect.solid)
                }.pickerStyle(.segmented).frame(minHeight: 44).accessibilityIdentifier("mosaic.effect")
                if let mask = selection {
                    ActionButton(title: L.t("mosaic.add"), icon: "plus", id: "mosaic.add") {
                        model.update { $0.masks.append(mask) }
                        start = nil
                        end = nil
                    }
                }
                if !(model.draft?.masks.isEmpty ?? true) {
                    ActionButton(title: L.t("mosaic.remove"), icon: "arrow.uturn.backward", id: "mosaic.remove", secondary: true) {
                        model.update { _ = $0.masks.popLast() }
                    }
                }
                if !Launch.freePeriod { Text(L.t("paywall.samples")).font(.caption).foregroundStyle(Theme.muted) }
            }.padding(16)
        }
        .safeAreaInset(edge: .top) {
            SheetTitle(title: L.t("feature.mosaic"), id: "mosaic.close").padding(.horizontal, 16)
                .padding(.vertical, 4).background(Theme.base)
        }
    }

    private var visible: CGFloat { CGFloat(draft.slices[segment].visibleHeight - draft.removed(at: segment)) }
    private var selection: Mosaic? {
        guard let start, let end else { return nil }
        let height = CGFloat(draft.contentHeight)
        let top = CGFloat(draft.seamY(segment))
        let rect = CGRect(x: min(start.x, end.x), y: (top + min(start.y, end.y) * visible) / height,
                          width: abs(start.x - end.x), height: abs(start.y - end.y) * visible / height)
        guard rect.width >= 0.015, abs(start.y - end.y) >= 0.015 else { return nil }
        return Mosaic(rect: rect, ellipse: ellipse, solid: effect == .solid, blur: effect == .blur ? true : nil)
    }

    private var canvas: some View {
        GeometryReader { geo in
            let width = min(geo.size.width, geo.size.height * CGFloat(draft.canvasWidth) / visible)
            let height = width * visible / CGFloat(draft.canvasWidth)
            ZStack(alignment: .topLeading) {
                var value = model.draft ?? draft
                let _ = value.masks.append(contentsOf: selection.map { [$0] } ?? [])
                PreviewSlice(draft: value, index: segment, images: model.previews, width: width)
            }
            .frame(width: width, height: height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 5).onChanged { drag in
                start = percent(drag.startLocation, width: width, height: height)
                end = percent(drag.location, width: width, height: height)
            })
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage)
            .accessibilityLabel(L.t("mosaic.instructions")).accessibilityIdentifier("mosaic.canvas")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: 255).background(Theme.blue).clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func percent(_ point: CGPoint, width: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x / width)), y: min(1, max(0, point.y / height)))
    }
}
