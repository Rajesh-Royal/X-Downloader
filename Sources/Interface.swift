import AppKit
import SwiftUI

let accent = Color(red: 0.025, green: 0.53, blue: 0.53)
private let formatBytes = ByteCountFormatter()
func bytes(_ n: Int64) -> String {
    n == 0 ? "0 B" : formatBytes.string(fromByteCount: n)
}
private func speed(_ rate: Double) -> String { bytes(Int64(rate)) + "/s" }

final class Dashboard: ObservableObject {
    let manager: Manager
    @Published var list: [Snapshot] = []
    @Published var link = ""
    @Published var name = ""
    @Published var history = false
    @Published var error = ""
    @Published var saveError = ""
    @Published var review: ReviewModel?
    @Published var limits =
        UserDefaults.standard.dictionary(forKey: "queueLimits") as? [String: Int] ?? ["Main": 2]
    {
        didSet {
            UserDefaults.standard.set(limits, forKey: "queueLimits")
            manager.setLimits(limits)
        }
    }
    @Published var queue = UserDefaults.standard.string(forKey: "selectedQueue") ?? "Main" {
        didSet { UserDefaults.standard.set(queue, forKey: "selectedQueue") }
    }
    var current: [Snapshot] { active.filter { $0.item.queueName == queue } }
    var queueNames: [String] {
        let names = Set(limits.keys).union(active.map { $0.item.queueName }).subtracting(["Main"])
        return ["Main"] + names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    var maximum: Int {
        get { limits[queue] ?? 2 }
        set { limits[queue] = newValue }
    }
    @Published var sorted: Bool
    var includesPost: Bool {
        link.split(whereSeparator: { $0.isNewline }).contains {
            Item.parse(String($0)).map(PostLookup.isX) ?? false
        }
    }
    @Published var folder: URL {
        didSet { UserDefaults.standard.set(folder, forKey: "folder") }
    }
    @Published var connections: Int {
        didSet { UserDefaults.standard.set(connections, forKey: "connections") }
    }
    var active: [Snapshot] { list.filter { $0.item.phase != .done } }
    var completed: [Snapshot] {
        list.filter { $0.item.phase == .done }.sorted {
            ($0.item.finished ?? .distantPast) > ($1.item.finished ?? .distantPast)
        }
    }
    var visible: [Snapshot] { history ? completed : current }
    var totalSpeed: Double { list.reduce(0) { $0 + $1.speed } }

    init(_ manager: Manager) {
        self.manager = manager
        let custom = UserDefaults.standard.url(forKey: "folder")
        folder = custom ?? SavePlan.defaultFolder
        sorted = UserDefaults.standard.object(forKey: "sortByType") as? Bool ?? (custom == nil)
        let value = UserDefaults.standard.integer(forKey: "connections")
        connections = (1...16).contains(value) ? value : 12
        manager.setLimits(limits)
        manager.start { [weak self] rows, warning in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let didFinish =
                    !self.current.isEmpty && rows.contains { $0.item.queueName == self.queue }
                    && rows.allSatisfy { $0.item.queueName != self.queue || $0.item.phase == .done }
                self.list = rows
                self.saveError = warning
                if didFinish { self.history = true }
            }
        }
    }
    static func pick(_ folder: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL =
            FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        panel.prompt = "Save here"
        return panel.runModal() == .OK ? panel.url : nil
    }
    func chooseFolder() {
        guard let url = Self.pick(folder) else { return }
        folder = url
        sorted = false
        UserDefaults.standard.set(false, forKey: "sortByType")
    }
    func paste() {
        guard review == nil else { return }
        guard
            let text = NSPasteboard.general.string(forType: .string) ?? NSPasteboard.general.string(forType: .URL)
        else {
            error = "The clipboard has no link. Copy an X post or a direct file URL, then paste again."
            return
        }
        link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        enqueue(preview: true)
    }
    func enqueue(preview: Bool = false) {
        let urls: [URL]
        do { urls = try PostLookup.validate(link) } catch {
            self.error = error.localizedDescription
            return
        }
        guard urls.count == 1 || name.isEmpty else {
            error = "Clear the filename to add multiple links."
            return
        }
        error = ""
        if preview || urls.contains(where: PostLookup.isX) {
            review = ReviewModel(urls, customName: name, root: folder, sorted: sorted)
            return
        }
        let plans = SavePlan.make(
            urls.map { Attachment.direct($0, name: name) }, root: folder, sorted: sorted,
            queued: active.map { $0.item.file })
        commit(plans, root: folder, sorted: sorted)
    }

    func commit(_ plans: [PlannedFile], root: URL, sorted: Bool, held: Bool = false) {
        guard !plans.isEmpty else { return }
        do {
            for directory in Set(plans.map(\.folder)) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
        } catch {
            let message = "Cannot create the download folder. " + error.localizedDescription
            if let review { review.saveError = message } else { self.error = message }
            return
        }
        self.folder = root
        self.sorted = sorted
        UserDefaults.standard.set(sorted, forKey: "sortByType")
        for plan in plans {
            manager.add(
                plan.source, name: plan.name, folder: plan.folder, connections: connections, queue: queue,
                held: held)
        }
        review = nil
        history = false
        link = ""
        name = ""
        error = ""
    }
    func remove(_ row: Snapshot) {
        let done = row.item.phase == .done
        let alert = NSAlert()
        alert.messageText = done ? "Remove this history entry?" : "Remove this download?"
        alert.informativeText =
            done
            ? "The saved file will stay in place. Its log will be deleted."
            : "This deletes the partial data and log for “\(row.item.name)”."
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        alert.addButton(withTitle: "Keep")
        if alert.runModal() == .alertFirstButtonReturn { manager.remove(row.id) }
    }
}

struct Home: View {
    @ObservedObject var model: Dashboard
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 13) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                    Text(appName).font(.system(size: 20, weight: .bold, design: .rounded))
                    Spacer()
                    if model.totalSpeed > 0 {
                        Label(speed(model.totalSpeed), systemImage: "arrow.down").monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        requirements()
                    } label: {
                        Image(systemName: "questionmark.circle").font(.title3)
                    }
                    .buttonStyle(.plain).help("Requirements and help")
                }
                VStack(spacing: 10) {
                    HStack {
                        Image(systemName: "link").foregroundStyle(.secondary)
                        LinkField(model: model).frame(height: 19)
                        Button("Paste") { model.paste() }.buttonStyle(.borderless)
                    }.padding(10).background(
                        Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                    HStack {
                        TextField("Filename (optional)", text: $model.name).textFieldStyle(.roundedBorder).onSubmit
                        { model.enqueue() }
                        Stepper(value: $model.connections, in: 1...16) {
                            Text("\(model.connections) connections").font(.callout).monospacedDigit()
                        }.fixedSize().help("Maximum parallel requests per new download")
                    }
                    HStack {
                        Button {
                            model.chooseFolder()
                        } label: {
                            Label(
                                model.folder.lastPathComponent.isEmpty ? "/" : model.folder.lastPathComponent,
                                systemImage: "folder"
                            )
                            .lineLimit(1).truncationMode(.middle)
                        }.buttonStyle(.plain).help(model.folder.path)
                        Spacer()
                        if !model.includesPost && !model.link.isEmpty {
                            Button("Review…") { model.enqueue(preview: true) }
                        }
                        Button {
                            model.enqueue()
                        } label: {
                            Label(
                                model.includesPost
                                    ? "Review files" : model.link.contains("\n") ? "Download all" : "Download",
                                systemImage: model.includesPost ? "rectangle.stack" : "arrow.down.to.line"
                            )
                            .fontWeight(.semibold).frame(minWidth: 99)
                        }.controlSize(.large).buttonStyle(.borderedProminent)
                            .disabled(model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if model.includesPost && model.error.isEmpty {
                        Text(
                            "Review sends the public post ID to FxTwitter. Files are saved only after confirmation."
                        )
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !model.error.isEmpty || !model.saveError.isEmpty {
                        Text(model.error.isEmpty ? model.saveError : model.error).font(.callout).foregroundStyle(
                            .red
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
            Divider()
            QueueControls(model: model, allowRemoval: true).padding(.horizontal, 20).padding(.top, 12)
            HStack {
                Picker("Downloads", selection: $model.history) {
                    Text("Queue  \(model.current.count)").tag(false)
                    Text("History  \(model.completed.count)").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 225)
                Spacer()
                if !model.history && !model.current.isEmpty {
                    let canPause = model.current.contains {
                        [.queued, .probing, .downloading].contains($0.item.phase)
                    }
                    Button(canPause ? "Pause queue" : "Resume queue") {
                        model.manager.setPaused(canPause, inQueue: model.queue)
                    }.buttonStyle(.borderless).disabled(
                        !canPause && !model.current.contains { $0.item.phase == .paused })
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            if model.visible.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: model.history ? "clock.arrow.circlepath" : "arrow.down.to.line.circle")
                        .font(.system(size: 39, weight: .light)).foregroundStyle(accent)
                    Text(model.history ? "No completed files yet" : "Ready to download").font(.headline)
                    Text(
                        model.history
                            ? "Completed downloads will appear here."
                            : "Paste a link to review files before saving.\nPublic X post IDs are looked up via FxTwitter."
                    )
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(3)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(model.visible) { row in DownloadCard(row: row, model: model) }
                    }.padding(.horizontal, 18).padding(.bottom, 16)
                }
            }
            Divider()
            HStack {
                Text(
                    "\(model.active.filter{$0.item.phase.active}.count) running  ·  \(model.active.count) unfinished across all queues"
                ).foregroundStyle(.secondary)
                Spacer()
                Button("Open folder") {
                    do {
                        try FileManager.default.createDirectory(
                            at: model.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(model.folder)
                    } catch { model.error = error.localizedDescription }
                }.buttonStyle(.borderless)
            }.font(.caption).padding(.horizontal, 20).padding(.vertical, 10)
        }.tint(accent).frame(minWidth: 495, minHeight: 535)
            .sheet(item: $model.review) { item in ReviewSheet(review: item, model: model) }
    }
}

private struct DownloadCard: View {
    let row: Snapshot
    @ObservedObject var model: Dashboard
    var item: Item { row.item }
    var done: Bool { item.phase == .done }
    var color: Color {
        done
            ? .green
            : item.phase == .failed ? .red : item.phase == .paused || !item.notice.isEmpty ? .orange : accent
    }
    var eta: String {
        guard row.speed > 0, item.length > 0 else { return "—" }
        let seconds = Int(min(1e10, ceil(Double(item.length - item.bytes) / row.speed)))
        if seconds >= 3600 { return "\(seconds/3600)h \(seconds/60%60)m" }
        return seconds >= 60 ? "\(seconds/60)m \(seconds%60)s" : "\(seconds)s"
    }
    func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: done ? "checkmark" : item.phase == .failed ? "exclamationmark" : "arrow.down")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 36, height: 36).background(
                        color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle).help(item.file.path)
                    Text(item.queueName + "  ·  " + (item.source.host ?? "")).font(.caption).foregroundStyle(
                        .secondary
                    ).lineLimit(1)
                }
                Spacer()
                if done {
                    Text(bytes(item.length)).foregroundStyle(.secondary)
                } else if item.length > 0 {
                    Text(String(format: "%.1f%%", item.fraction * 100)).font(
                        .system(size: 21, weight: .semibold, design: .rounded)
                    ).monospacedDigit()
                }
            }
            if !done {
                VStack(spacing: 6) {
                    if item.length < 0 && item.phase.active {
                        ProgressView().controlSize(.small)
                    } else {
                        ProgressView(value: item.fraction).tint(color)
                    }
                    HStack {
                        Text(item.phase.rawValue).foregroundStyle(color).fontWeight(.semibold)
                        Spacer()
                        Text(bytes(item.bytes) + (item.length >= 0 ? " / " + bytes(item.length) : ""))
                            .monospacedDigit()
                    }.font(.callout)
                }
                if !row.rates.isEmpty && item.phase == .downloading {
                    Sparkline(samples: row.rates).frame(height: 38).help("Transfer speed over the last 30 seconds")
                }
                HStack(spacing: 4) {
                    stat("Speed", speed(row.speed))
                    stat("Time left", eta)
                    stat(
                        "Connections",
                        "\(row.connections) / \(item.ranged || item.phase != .downloading ? item.limit : 1)")
                    stat("Retries", "\(item.retries)")
                }
                if !item.notice.isEmpty {
                    Text(item.notice).font(.callout).foregroundStyle(color).textSelection(.enabled)
                }
                if !item.ranged && item.phase == .downloading {
                    Text("Single stream. Resuming will restart this download.").font(.caption).foregroundStyle(
                        .secondary)
                }
            } else if let date = item.finished {
                Text("Saved \(date.formatted(date:.abbreviated,time:.shortened))  ·  \(item.retries) retries")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack(spacing: 10) {
                Button {
                    NSWorkspace.shared.open(row.log)
                } label: {
                    Label("Log", systemImage: "doc.text")
                }
                Button {
                    if done {
                        NSWorkspace.shared.activateFileViewerSelecting([item.file])
                    } else {
                        NSWorkspace.shared.open(item.folder)
                    }
                } label: {
                    Label("Finder", systemImage: "folder")
                }
                if done {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.hash, forType: .string)
                    } label: {
                        Label("SHA-256", systemImage: "doc.on.doc")
                    }.help("Copy checksum • \(item.hash)")
                }
                Spacer()
                Button {
                    model.remove(row)
                } label: {
                    Image(systemName: "trash")
                }.buttonStyle(.plain)
                    .disabled(item.phase == .checking).help(done ? "Remove history entry" : "Remove download")
                action.buttonStyle(.borderedProminent)
            }
        }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.secondary.opacity(0.17)))
    }
    @ViewBuilder var action: some View {
        switch item.phase {
        case .done:
            Button {
                if !NSWorkspace.shared.open(item.file) {
                    model.error = "Could not open the saved file. Check its location in Finder."
                }
            } label: {
                Label("Open", systemImage: "arrow.up.forward")
            }
        case .paused, .failed:
            Button {
                model.manager.resume(item.id)
            } label: {
                Label(item.phase == .failed ? "Retry" : "Resume", systemImage: "play.fill")
            }
        case .checking: ProgressView().controlSize(.small)
        default:
            Button {
                model.manager.pause(item.id)
            } label: {
                Label("Pause", systemImage: "pause.fill")
            }
        }
    }
}

private struct Sparkline: View {
    let samples: [Double]
    var body: some View {
        Canvas { ctx, size in
            let peak = max(1, samples.max() ?? 1)
            let step = size.width / 59
            let origin = Double(60 - samples.count) * step
            var line = Path()
            for (i, sample) in samples.enumerated() {
                let p = CGPoint(x: origin + Double(i) * step, y: 2 + (size.height - 4) * (1 - sample / peak))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            ctx.stroke(line, with: .color(accent), lineWidth: 1.5)
            line.addLine(to: CGPoint(x: size.width, y: size.height))
            line.addLine(to: CGPoint(x: origin, y: size.height))
            ctx.fill(
                line,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.24), accent.opacity(0.02)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
    }
}
