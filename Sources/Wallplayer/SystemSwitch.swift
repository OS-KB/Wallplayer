import AppKit
import SwiftUI

/// AppKit owns the switch, including its focus ring, drag, click and Liquid Glass
/// interaction. A row supplies only the localized label and the binding.
struct SystemSwitch: NSViewRepresentable {
    let title: String
    @Binding var isOn: Bool

    @MainActor
    final class Coordinator: NSObject {
        var value: Binding<Bool>

        init(_ binding: Binding<Bool>) { value = binding }

        @objc func changed(_ sender: NSSwitch) {
            let requested = sender.state == .on
            if sender.isEnabled && value.wrappedValue != requested {
                value.wrappedValue = requested
            }
            // A system setting such as Open at Login can refuse the change.
            let accepted: NSControl.StateValue = value.wrappedValue ? .on : .off
            if sender.state != accepted { sender.state = accepted }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($isOn) }

    func makeNSView(context: Context) -> NSSwitch {
        let control = NSSwitch()
        control.controlSize = .regular
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        control.state = isOn ? .on : .off
        return control
    }

    func updateNSView(_ control: NSSwitch, context: Context) {
        context.coordinator.value = $isOn
        control.setAccessibilityLabel(title)
        control.isEnabled = context.environment.isEnabled
        let next: NSControl.StateValue = isOn ? .on : .off
        guard control.state != next else { return }
        if control.window?.isKeyWindow == true, !context.environment.accessibilityReduceMotion {
            control.animator().state = next
        } else {
            control.state = next
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSwitch, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: title)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            SystemSwitch(title: title, isOn: $isOn)
                .fixedSize()
        }
    }
}
