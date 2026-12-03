import SwiftUI
import PhotosUI
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

struct HomeScreen: View {
    @ObservedObject var model: StitchModel
    @Binding var picked: [PhotosPickerItem]
    let open: (Panel) -> Void
    let stitch: () -> Void
    let grid: () -> Void
    let recording: () -> Void
    let history: (HistoryEntry) -> Void
    let manage: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showLongPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(L.t("app.name"))
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("home.title")
                    Spacer()
                    IconButton(icon: "slider.horizontal.3", title: L.t("settings.title"), id: "home.settings") { open(.settings) }
                }
                hero
                primaryActions
                recent
                if model.draft != nil || model.gridDraft != nil {
                    Button { model.reopen() } label: {
                        ItemRow(title: L.t("home.draft"), detail: L.t("home.draft.detail"), icon: "pencil.and.outline", arrow: true)
                            .padding(.horizontal, 10).card()
                    }.buttonStyle(.plain).accessibilityIdentifier("home.draft")
                }
                if let milestone = model.milestone { MilestoneCard(model: model, milestone: milestone) }
                if !model.history.isEmpty { historyList }
            }
            .padding(.horizontal, 17).padding(.vertical, 7)
        }
        .disabled(model.busy)
        .photosPicker(isPresented: $showLongPicker, selection: $picked, selectionBehavior: .ordered,
                      matching: .images, preferredItemEncoding: .current)
    }

    private var hero: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 9) {
                if !model.selected.isEmpty {
                    Text(L.f("home.selected", model.selected.count))
                        .font(.caption.weight(.bold)).foregroundStyle(Theme.navy)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Theme.yellow, in: Capsule())
                        .accessibilityIdentifier("home.selected")
                }
                Text(L.t("home.hero")).font(.system(.title2, design: .rounded, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(L.t("home.hero.detail")).font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.selected.isEmpty {
                ZStack {
                    Image(systemName: "photo").offset(x: -13, y: -19).foregroundStyle(Theme.navy)
                    Image(systemName: "rectangle.portrait.on.rectangle.portrait").offset(x: 12, y: 15).foregroundStyle(Theme.action)
                    Image(systemName: "sparkle").font(.title3).offset(x: 21, y: -28).foregroundStyle(Theme.navy)
                }
                .font(.system(size: 37, weight: .semibold))
                .frame(width: 106, height: 124)
                .accessibilityHidden(true)
            } else {
                Image("HomeArt").resizable().scaledToFit().frame(width: 92, height: 151).accessibilityHidden(true)
            }
        }
        .padding(16)
        .background(LinearGradient(colors: [Theme.pink, .white, Theme.yellow.opacity(0.7)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20))
    }

    private var recent: some View {
        VStack(spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L.t("home.recent")).font(.headline).accessibilityAddTraits(.isHeader)
                    if let date = model.selected.last?.date, date != .distantFuture, date != .distantPast {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 4)
                picker(primary: model.selected.count < 2)
            }
            if !model.selected.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.selected.enumerated()), id: \.offset) { index, source in
                            Button { open(.order) } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    Group {
                                        if let thumb = model.grid[source.id] {
                                            Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                                        } else { Rectangle().fill(Theme.blue) }
                                    }
                                    .frame(width: 67, height: 92).clipped()
                                    Text("\(index + 1)").font(.caption2.bold())
                                        .foregroundStyle(.white).padding(5)
                                        .background(Theme.navy, in: Circle()).padding(3)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            }.buttonStyle(.plain)
                            .accessibilityLabel(L.f("home.image", index + 1))
                            .accessibilityIdentifier("home.image.\(index)")
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            if model.authorization == .notDetermined && !Launch.seed {
                Button { model.requestRead() } label: {
                    Label(L.t("home.enable"), systemImage: "photo.on.rectangle.angled").font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("home.enable")
            } else if model.authorization == .limited {
                Button(action: manage) {
                    Label(L.t("home.limited"), systemImage: "photo.on.rectangle.angled").font(.footnote)
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("home.limited")
            }
            if model.libraryChanged {
                Button { model.refresh(force: true) } label: {
                    Label(L.t("home.new"), systemImage: "arrow.clockwise").font(.footnote)
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("home.refresh")
            }
            Text(L.t("home.private")).font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(11).card()
    }

    private var primaryActions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 8) {
            layout {
                actionTile(L.t("home.long"), icon: "rectangle.on.rectangle", color: Theme.pink, id: "home.stitch") {
                    if model.selected.count >= 2 { stitch() }
                    else { showLongPicker = true }
                }
                actionTile(L.t("grid.title"), icon: "square.grid.3x3", color: Theme.yellow, id: "home.grid", action: grid)
            }
            actionTile(L.t("recording.title"), icon: "video", color: Theme.blue, id: "home.recording", action: recording)
        }
    }

    private func actionTile(_ title: String, icon: String, color: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconTile(icon: icon, color: color, size: 32)
                Text(title).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .card()
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }

    private func picker(primary: Bool) -> some View {
        PhotosPicker(selection: $picked, selectionBehavior: .ordered,
                     matching: .images, preferredItemEncoding: .current) {
            Label(L.t("home.pick"), systemImage: "photo.on.rectangle")
                .font(.subheadline.bold()).padding(.horizontal, 9).frame(minHeight: 44)
                .foregroundStyle(primary ? Color.white : Theme.navy)
                .background(primary ? Theme.action : Theme.blue, in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.pick")
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("home.history")).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 4) {
                ForEach(model.history) { entry in
                    Button { history(entry) } label: {
                        ItemRow(title: L.f("history.row", entry.count, entry.format.title),
                                detail: entry.date.formatted(date: .abbreviated, time: .shortened),
                                icon: entry.format == .pdf ? "doc.richtext" : "photo",
                                color: entry.format == .pdf ? Theme.yellow : Theme.blue, arrow: true)
                    }.buttonStyle(.plain).accessibilityIdentifier("history.\(entry.id)")
                }
            }.padding(9).card()
        }
    }
}

@MainActor
struct MilestoneCard: View {
    @ObservedObject var model: StitchModel
    let milestone: Int

    var body: some View {
        VStack {
            design
            HStack {
                ActionButton(title: L.t("result.share"), icon: "square.and.arrow.up", id: "milestone.share") { share() }
                IconButton(icon: "xmark", title: L.t("common.close"), id: "milestone.dismiss") { model.dismiss(milestone) }
            }
        }.padding(9).card()
    }

    private var design: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(L.t("app.name")).font(.headline)
                Text(L.f("milestone.count", milestone)).font(.system(.title3, design: .rounded, weight: .bold))
                Text(L.t("milestone.tag")).font(.caption)
                if let url = Launch.storeURL {
                    let qr = Self.qrFilter(url)
                    if let output = qr.outputImage,
                       let image = CIContext().createCGImage(output, from: output.extent) {
                        Image(decorative: image, scale: 1).resizable().interpolation(.none).frame(width: 54, height: 54)
                            .accessibilityLabel(L.t("milestone.qr"))
                    }
                }
            }
            Spacer(minLength: 6)
            Image("HomeArt").resizable().scaledToFit().frame(width: 64, height: 108).accessibilityHidden(true)
        }.foregroundStyle(Theme.navy).padding(13)
         .background(LinearGradient(colors: [Theme.pink, Theme.yellow], startPoint: .topLeading, endPoint: .bottomTrailing),
                     in: RoundedRectangle(cornerRadius: 15))
    }

    private static func qrFilter(_ url: URL) -> CIQRCodeGenerator {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        return filter
    }

    private func share() {
        let renderer = ImageRenderer(content: design.frame(width: 360))
        renderer.scale = 3
        guard let bytes = renderer.uiImage?.pngData() else { return }
        let url = ProjectStore.work.appendingPathComponent("Stitch-\(milestone).png")
        do {
            try bytes.write(to: url, options: .atomic)
            model.share = ShareJob(id: UUID(), url: url)
        } catch { model.status = error.localizedDescription }
    }
}
