import SwiftUI
import AppKit

/// Compact native slider row for the macOS 26/27 `MenuBarExtra(.window)` panel.
/// Strictly adheres to the shared `20pt` leading icon column and `8pt` icon-to-content gap.
struct NativeMenuSliderRow: View {
    let title: String
    let readout: String
    var readoutIsWarning: Bool = false
    let symbolName: String
    var onSymbolTap: (() -> Void)? = nil
    let value: Int
    let range: ClosedRange<Int>
    var isDisabled: Bool = false
    let onChange: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(readout)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(readoutIsWarning ? Color(nsColor: .systemRed) : .secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                if let onSymbolTap {
                    Button(action: onSymbolTap) {
                        Image(systemName: symbolName)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(readoutIsWarning ? Color(nsColor: .systemRed) : .secondary)
                            .frame(width: 20, height: 20, alignment: .center)
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20, alignment: .center)
                }

                Slider(
                    value: Binding(
                        get: { Double(value) },
                        set: { newValue in
                            let rounded = Int(newValue.rounded())
                            if rounded != value {
                                onChange(rounded)
                            }
                        }
                    ),
                    in: Double(range.lowerBound)...Double(range.upperBound)
                )
                .controlSize(.regular)
                .disabled(isDisabled)
            }
        }
        .opacity(isDisabled ? 0.55 : 1.0)
    }
}

/// Crisp macOS System Settings-style `28x28pt` (`7pt` continuous squircle) solid-color gradient badge with white glyph.
struct SettingsRowIconBadge: View {
    let symbolName: String
    let color: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(color.gradient)
                .frame(width: 28, height: 28)
            Image(systemName: symbolName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 28, height: 28)
    }
}

/// Native bordered AppKit `NSPopUpButton` so dropdown menus inside `Form(.grouped)` share the exact same
/// macOS bordered button bezel, corner radius, and height as adjacent `.bordered` action buttons.
struct NativeBorderedPopUp<SelectionValue: Hashable>: NSViewRepresentable {
    struct Option: Identifiable, Equatable {
        let value: SelectionValue
        let title: String
        let symbolName: String?

        var id: SelectionValue { value }

        init(value: SelectionValue, title: String, symbolName: String? = nil) {
            self.value = value
            self.title = title
            self.symbolName = symbolName
        }
    }

    let options: [Option]
    @Binding var selection: SelectionValue
    var isDisabled: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.isBordered = true
        button.alignment = .center
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        syncItems(on: button, coordinator: context.coordinator)
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        nsView.isEnabled = !isDisabled
        syncItems(on: nsView, coordinator: context.coordinator)
    }

    private func syncItems(on button: NSPopUpButton, coordinator: Coordinator) {
        if coordinator.renderedOptions != options {
            button.removeAllItems()
            for opt in options {
                // Use NSMenuItem directly so duplicate titles (e.g. two presets with the same name)
                // are preserved as distinct rows instead of silently deduplicated by `addItem(withTitle:)`.
                let item = NSMenuItem(title: opt.title, action: nil, keyEquivalent: "")
                if let sym = opt.symbolName,
                   let img = NSImage(systemSymbolName: sym, accessibilityDescription: opt.title) {
                    img.isTemplate = true
                    item.image = img
                }
                button.menu?.addItem(item)
            }
            coordinator.renderedOptions = options
        }
        let idx = options.firstIndex(where: { $0.value == selection }) ?? -1
        if button.indexOfSelectedItem != idx { button.selectItem(at: idx) }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: NativeBorderedPopUp
        var renderedOptions: [Option] = []

        init(_ parent: NativeBorderedPopUp) {
            self.parent = parent
        }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            let idx = sender.indexOfSelectedItem
            guard idx >= 0 && idx < parent.options.count else { return }
            let picked = parent.options[idx].value
            if parent.selection != picked {
                parent.selection = picked
                // A confirmation dialog or failed system change can reject the new selection.
                if parent.selection != picked {
                    sender.selectItem(at: parent.options.firstIndex { $0.value == parent.selection } ?? -1)
                }
            }
        }
    }
}

/// Single unified row layout template for ALL Settings `Form(.grouped)` rows.
struct SettingsRowLayout<Trailing: View>: View {
    let symbol: String
    let color: Color
    let title: String
    var caption: String? = nil
    var showCaption: Bool = true
    @ViewBuilder let trailing: () -> Trailing

    private var showsCaption: Bool {
        showCaption && !(caption?.isEmpty ?? true)
    }

    var body: some View {
        HStack(alignment: showsCaption ? .top : .center, spacing: 12) {
            SettingsRowIconBadge(symbolName: symbol, color: color)
                .padding(.top, showsCaption ? 1 : 0)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 12) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 12)
                    trailing()
                }
                .frame(minHeight: 28)

                if let caption, showsCaption {
                    Text(caption)
                        .font(.system(size: 12))
                        .lineSpacing(2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
