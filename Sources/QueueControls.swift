import AppKit
import SwiftUI

struct QueueControls: View {
    @ObservedObject var model: Dashboard
    let allowRemoval: Bool

    var body: some View {
        HStack(spacing: 8) {
            Picker("Queue", selection: $model.queue) {
                ForEach(model.queueNames, id: \.self) { name in
                    let count = model.active.filter { $0.item.queueName == name }.count
                    Text(count > 0 ? "\(name) (\(count))" : name).tag(name)
                }
            }.onChange(of: model.queue) { model.history = false }
            Button {
                newQueue()
            } label: {
                Image(systemName: "plus")
            }
            .help("Create a queue").accessibilityLabel("New queue")
            if allowRemoval && model.queue != "Main" && model.current.isEmpty {
                Button {
                    let previous = model.queue
                    model.queue = "Main"
                    model.limits.removeValue(forKey: previous)
                } label: {
                    Image(systemName: "minus")
                }.help("Remove empty queue").accessibilityLabel("Remove empty queue")
            }
            Picker("Run", selection: $model.maximum) {
                Text("One at a time").tag(1)
                ForEach(2...6, id: \.self) { n in Text("\(n) in parallel").tag(n) }
            }.fixedSize().help(
                "Simultaneous files in this queue. Lowering the limit lets active downloads finish.")
        }
    }

    private func newQueue() {
        let alert = NSAlert()
        alert.messageText = "New download queue"
        alert.informativeText = "Give this queue a name. You can choose how many files run together."
        let entry = NSTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 24))
        entry.placeholderString = "For example, Photos"
        entry.stringValue = "Queue \(model.queueNames.count + 1)"
        alert.accessoryView = entry
        alert.window.initialFirstResponder = entry
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        while alert.runModal() == .alertFirstButtonReturn {
            let name = entry.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 40 else {
                alert.informativeText = "Enter a name up to 40 characters long."
                continue
            }
            guard !model.queueNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
                alert.informativeText = "That name is already taken. Choose a different name."
                continue
            }
            model.limits[name] = 1
            model.queue = name
            model.history = false
            return
        }
    }
}
