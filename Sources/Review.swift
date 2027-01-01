import AVKit
import AppKit
import SwiftUI

final class ReviewModel: ObservableObject, Identifiable {
    let id = UUID()
    let links: [URL]
    let customName: String
    @Published var rows: [Attachment] = []
    @Published var warnings: [String] = []
    @Published var loading = true
    @Published var root: URL
    @Published var sorted: Bool
    @Published var expanded: UUID?
    @Published var saveError = ""
    var images: [UUID: NSImage] = [:]

    init(_ links: [URL], customName: String, root: URL, sorted: Bool) {
        self.links = links
        self.customName = customName
        self.root = root
        self.sorted = sorted
    }

    @MainActor func load() async {
        var items: [Attachment] = []
        var seen = Set<String>()
        var problems: [String] = []
        for url in links {
            if Task.isCancelled { return }
            if PostLookup.isX(url) {
                if let id = PostLookup.postID(url), !seen.insert(id).inserted { continue }
                do { items.append(contentsOf: try await PostLookup.fetch(url)) } catch {
                    let prefix = links.count > 1 ? "Post \(PostLookup.postID(url) ?? "X") • " : ""
                    problems.append(prefix + error.localizedDescription)
                }
            } else {
                items.append(.direct(url, name: customName))
            }
        }
        if Task.isCancelled { return }
        if !customName.isEmpty && links.count == 1 && PostLookup.isX(links[0]) {
            for i in items.indices {
                let stem = (Item.filename(customName) as NSString).deletingPathExtension
                let ext = (items[i].name as NSString).pathExtension
                items[i].name = Item.filename(stem + (items.count > 1 ? "-\(i+1)" : "") + ".\(ext)")
            }
        }
        let details = await PostLookup.details(items)
        if Task.isCancelled { return }
        var available: [Attachment] = []
        for var item in details {
            let errors = item.choices.compactMap(\.problem)
            item.choices.removeAll { $0.problem != nil }
            if let issue = errors.first {
                let prefix = details.count > 1 ? item.name + " • " : ""
                problems.append(
                    prefix + (item.choices.isEmpty ? "" : "Some video qualities are unavailable. ") + issue)
            }
            guard !item.choices.isEmpty else { continue }
            if let data = item.thumbnail, let image = NSImage(data: data) {
                images[item.id] = image
            } else if item.poster != nil {
                problems.append("Preview unavailable for \(item.name). The file is still available.")
            }
            available.append(item)
        }
        warnings = problems
        rows = available
        loading = false
    }

    func select(_ value: Bool) {
        var next = rows
        for i in next.indices { next[i].selected = value }
        rows = next
    }

    func chooseFolder() {
        if let folder = Dashboard.pick(root) {
            root = folder
            sorted = false
        }
    }
}

struct ReviewSheet: View {
    @ObservedObject var review: ReviewModel
    @ObservedObject var model: Dashboard

    var body: some View {
        let total = SelectionSummary(review.rows)
        let plans = SavePlan.make(
            review.rows, root: review.root, sorted: review.sorted, queued: model.active.map { $0.item.file })
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Review downloads").font(.system(size: 19, weight: .semibold, design: .rounded))
                    Text(subtitle).foregroundStyle(.secondary).font(.callout).lineLimit(1)
                }
                Spacer()
                if !review.rows.isEmpty {
                    Button("Select all") { review.select(true) }.disabled(total.count == review.rows.count)
                    Button("Deselect all") { review.select(false) }.disabled(total.count == 0)
                }
            }.padding(18)
            Divider()
            if review.loading {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text("Checking files and loading previews…").font(.headline)
                    Text("Nothing will be saved until you confirm.").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 170)
            } else if review.rows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(.orange)
                    Text("Couldn’t load files").font(.headline)
                    Text(review.warnings.joined(separator: "\n")).foregroundStyle(.secondary).textSelection(
                        .enabled
                    ).lineLimit(5)
                }.multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, minHeight: 170)
            } else {
                if !review.warnings.isEmpty {
                    Text(review.warnings.joined(separator: "\n")).foregroundStyle(.orange).lineLimit(2)
                        .help(review.warnings.joined(separator: "\n")).padding(.horizontal, 18).padding(
                            .vertical, 6)
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(review.rows.indices, id: \.self) { i in
                            ReviewRow(review: review, row: $review.rows[i], plan: plans[i])
                            if i + 1 < review.rows.count { Divider().padding(.leading, 50) }
                        }
                    }.padding(.horizontal, 18)
                }.frame(height: min(355, CGFloat(review.rows.count) * 96))
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    QueueControls(model: model, allowRemoval: false)
                    HStack {
                        Image(systemName: "folder").foregroundStyle(accent)
                        Text((review.root.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle).help(review.root.path)
                        Spacer()
                        Button("Change…") { review.chooseFolder() }
                        Button("Default") {
                            review.root = SavePlan.defaultFolder
                            review.sorted = true
                        }
                    }
                    Toggle("Sort into videos, images and other subfolders", isOn: $review.sorted)
                        .toggleStyle(.checkbox).font(.callout)
                    if !review.saveError.isEmpty {
                        Text(review.saveError).foregroundStyle(.red).lineLimit(2).help(review.saveError)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }
            Divider()
            HStack(spacing: 12) {
                if !review.rows.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(total.count) of \(review.rows.count) selected").font(.callout).foregroundStyle(
                            .secondary)
                        Text(total.label).font(.headline).monospacedDigit()
                            .help("\(total.total.formatted()) known bytes")
                    }
                }
                Spacer()
                Button("Cancel") { model.review = nil }.keyboardShortcut(.cancelAction)
                if !review.loading && review.rows.isEmpty {
                    Button("Try again") { model.enqueue(preview: true) }.buttonStyle(.borderedProminent)
                } else {
                    let selected = plans.indices.filter { review.rows[$0].selected }.map { plans[$0] }
                    if !review.loading {
                        Button("Queue for later") {
                            model.commit(selected, root: review.root, sorted: review.sorted, held: true)
                        }.disabled(total.count == 0).help(
                            "Add paused files to the selected queue. Resume when ready.")
                    }
                    Button {
                        model.commit(selected, root: review.root, sorted: review.sorted)
                    } label: {
                        Label("Download \(total.count)", systemImage: "arrow.down.to.line").fontWeight(.semibold)
                    }.buttonStyle(.borderedProminent).disabled(total.count == 0 || review.loading)
                }
            }.controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 610).tint(accent)
        .task(id: review.id) { await review.load() }
    }

    private var subtitle: String {
        if review.loading {
            return review.links.contains(where: PostLookup.isX)
                ? "Public post lookup via FxTwitter" : "Reading file headers"
        }
        if review.links.count == 1, let author = review.rows.first?.author { return "@\(author)  ·  X post" }
        return review.rows.isEmpty ? "Check the link or try again" : "Choose what to save"
    }
}

private struct ReviewRow: View {
    @ObservedObject var review: ReviewModel
    @Binding var row: Attachment
    let plan: PlannedFile
    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: $row.selected) { Text(row.name) }.labelsHidden().toggleStyle(.checkbox)
                .accessibilityLabel("Select \(row.name)")
            if let preview = review.images[row.id] {
                Button {
                    review.expanded = row.id
                } label: {
                    Image(nsImage: preview).resizable().scaledToFit().frame(width: 104, height: 64)
                        .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: row.kind == .videos ? "play.fill" : "plus.magnifyingglass").font(
                                .caption2.weight(.semibold)
                            )
                            .padding(4).foregroundStyle(.white).background(.black.opacity(0.65), in: Circle())
                            .padding(3)
                        }
                }.buttonStyle(.plain).help(row.kind == .videos ? "Stream a video preview" : "Enlarge preview")
                    .accessibilityLabel("Preview \(row.name)")
                    .popover(
                        isPresented: Binding(
                            get: { review.expanded == row.id }, set: { if !$0 { review.expanded = nil } })
                    ) {
                        if row.kind == .videos {
                            VideoPreview(url: row.current.url).frame(width: 480, height: 270)
                        } else {
                            Image(nsImage: preview).resizable().scaledToFit().frame(width: 440, height: 278)
                                .padding(8)
                        }
                    }
            } else {
                Image(systemName: row.kind == .videos ? "film" : row.kind == .images ? "photo" : "doc")
                    .font(.title).foregroundStyle(.secondary).frame(width: 104, height: 64)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.name).font(.headline).lineLimit(1).truncationMode(.middle).help(plan.path.path)
                Text(row.metadata).foregroundStyle(.secondary).font(.callout).monospacedDigit().lineLimit(1)
                if row.choices.count > 1 {
                    Picker("Quality", selection: $row.index) {
                        ForEach(row.choices.indices, id: \.self) { i in
                            let choice = row.choices[i]
                            Text("\(choice.resolution) · \(choice.length.map(bytes) ?? "Unknown size")").tag(i)
                        }
                    }.labelsHidden().controlSize(.small).frame(maxWidth: 215)
                } else {
                    Text((plan.folder.path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            Text(row.current.length.map(bytes) ?? "Unknown size").font(.system(size: 13, weight: .semibold))
                .monospacedDigit().fixedSize().help(
                    row.current.length.map { "\($0.formatted()) bytes" } ?? "Server did not report the file size")
        }.frame(height: 95)
    }
}

// The player is constructed only when someone explicitly opens the video preview.
private struct VideoPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 5
        view.player = AVPlayer(playerItem: item)
        view.player?.isMuted = true
        view.player?.play()
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
