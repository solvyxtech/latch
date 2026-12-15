/// LayoutsSettingsView.swift
///
/// Latch: the Layouts settings tab.

import AppKit
import SwiftUI

class LayoutsSettingsViewController: NSViewController {
    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        embed(NSHostingController(rootView: LayoutsSettingsView()), in: self)
    }
}

/// Pins a SwiftUI host to the controller's view, the way upstream's tabs do.
func embed<Content: View>(_ hostingController: NSHostingController<Content>, in parent: NSViewController) {
    parent.addChild(hostingController)
    hostingController.view.translatesAutoresizingMaskIntoConstraints = false
    parent.view.addSubview(hostingController.view)
    NSLayoutConstraint.activate([
        hostingController.view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
        hostingController.view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor),
        hostingController.view.topAnchor.constraint(equalTo: parent.view.topAnchor),
        hostingController.view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor)
    ])
}

@Observable
final class LayoutsSettingsModel {
    var layouts: [WindowLayout] = []
    /// The last restore's outcome, shown under the list.
    var status: String?
    let shortcutRecordingObserver = ShortcutRecordingObserver()

    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        layouts = LayoutManager.shared.layouts
        observer = NotificationCenter.default.addObserver(forName: .windowLayoutsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.layouts = LayoutManager.shared.layouts
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func saveCurrent() {
        let layout = LayoutManager.shared.saveCurrent(name: LayoutManager.shared.nextDefaultName())
        status = "Saved \"\(layout.name)\": \(layout.windows.count) windows."
    }

    func restore(_ layout: WindowLayout) {
        status = LayoutManager.shared.restore(id: layout.id)?.summary
    }

    func update(_ layout: WindowLayout) {
        LayoutManager.shared.updateToCurrent(id: layout.id)
        let count = LayoutManager.shared.layout(id: layout.id)?.windows.count ?? 0
        status = "Updated \"\(layout.name)\" to the current \(count) windows."
    }

    func rename(_ layout: WindowLayout, to name: String) {
        LayoutManager.shared.rename(id: layout.id, to: name)
    }

    func delete(_ layout: WindowLayout) {
        LayoutManager.shared.delete(id: layout.id)
        status = "Deleted \"\(layout.name)\"."
    }

    func setAutoRestore(_ layout: WindowLayout, _ enabled: Bool) {
        LayoutManager.shared.setAutoRestore(id: layout.id, enabled)
    }

    func setOpenMissingApps(_ layout: WindowLayout, _ enabled: Bool) {
        LayoutManager.shared.setOpenMissingApps(id: layout.id, enabled)
    }

    /// The layout that auto-restores first for this one's displays, when it is another one.
    func autoRestoreShadow(of layout: WindowLayout) -> WindowLayout? {
        guard layout.autoRestore, let setup = layout.displaySetup,
              let first = LayoutManager.autoRestoreLayout(for: setup, in: layouts),
              first.id != layout.id
        else { return nil }
        return first
    }

    /// Puts `layout` just before `other`, so it wins auto-restore for their displays.
    func moveAhead(_ layout: WindowLayout, of other: WindowLayout) {
        guard let from = layouts.firstIndex(where: { $0.id == layout.id }),
              let to = layouts.firstIndex(where: { $0.id == other.id }), from > to
        else { return }
        LayoutManager.shared.move(fromOffsets: [from], toOffset: to)
    }

    func move(from source: IndexSet, to destination: Int) {
        LayoutManager.shared.move(fromOffsets: source, toOffset: destination)
    }
}

struct LayoutsSettingsView: View {
    @State private var model = LayoutsSettingsModel()

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top) {
                    Text("A layout remembers where every open window is. Restoring it puts each window back, matching windows by title, then by order; if a display is gone or changed size, windows keep their proportions on the closest match.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Save Current Layout") { model.saveCurrent() }
                }
            }

            Section("Saved layouts") {
                if model.layouts.isEmpty {
                    Text("No layouts yet. Arrange your windows, then Save Current Layout.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.layouts) { layout in
                    LayoutRow(layout: layout, model: model)
                }
                .onMove { model.move(from: $0, to: $1) }
            }

            if let status = model.status {
                Section {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct LayoutRow: View {
    let layout: WindowLayout
    let model: LayoutsSettingsModel
    @State private var name: String = ""
    @State private var confirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Layout name", text: $name)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.headline)
                    .frame(maxWidth: 260)
                    .help("Rename the layout")
                    .onChange(of: name) { _, newValue in model.rename(layout, to: newValue) }
                Spacer()
                MASShortcutViewRepresentable(defaultsKey: layout.shortcutDefaultsKey,
                                             validator: AppShortcutValidator(defaultsKey: layout.shortcutDefaultsKey),
                                             recordingObserver: model.shortcutRecordingObserver)
                    .frame(width: 160, height: 24)
            }
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Toggle(isOn: Binding(get: { layout.autoRestore }, set: { model.setAutoRestore(layout, $0) })) {
                Text(autoRestoreLabel)
            }
            .disabled(layout.displays.isEmpty)
            .help("Plugging in or unplugging a monitor so that exactly these displays are connected restores this layout")
            if let shadow = model.autoRestoreShadow(of: layout) {
                HStack {
                    Text("\"\(shadow.name)\" is earlier in the list for the same displays, so it restores instead.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Use This One") { model.moveAhead(layout, of: shadow) }
                        .controlSize(.small)
                }
            }
            Toggle("Open apps that aren't running", isOn: Binding(get: { layout.openMissingApps },
                                                                   set: { model.setOpenMissingApps(layout, $0) }))
                .help("Restoring opens missing apps in the background and places their windows as they appear")
            HStack {
                Button("Restore") { model.restore(layout) }
                Button("Update to Current") { model.update(layout) }
                    .help("Replace this layout's windows with where they are now")
                Spacer()
                Button("Delete", role: .destructive) { confirmingDelete = true }
            }
        }
        .padding(.vertical, 4)
        .onAppear { name = layout.name }
        .onChange(of: layout.name) { _, newValue in name = newValue }
        .confirmationDialog("Delete \"\(layout.name)\"?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { model.delete(layout) }
        }
    }

    private var autoRestoreLabel: String {
        layout.displays.isEmpty
            ? "Auto-restore (update the layout to record its displays)"
            : "Auto-restore on \(LayoutDisplay.setupDescription(layout.displays))"
    }

    private var summary: String {
        let date = layout.savedAt.formatted(date: .abbreviated, time: .shortened)
        let apps = layout.appNames.joined(separator: ", ")
        return "\(layout.windows.count) window\(layout.windows.count == 1 ? "" : "s") · saved \(date) · \(apps)"
    }
}
