import AppKit
import SwiftUI
import Testing
@testable import Wallplayer

@MainActor
struct SystemSwitchTests {
    @Test func usesAppKitSwitchAndWritesThroughOnlyWhenTheValueChanges() {
        var value = false
        var changes = 0
        let coordinator = SystemSwitch.Coordinator(Binding(
            get: { value }, set: { value = $0; changes += 1 }
        ))
        let control = SystemSwitch.NSViewType()
        #expect(type(of: control) == NSSwitch.self)
        control.state = .on
        coordinator.changed(control)
        coordinator.changed(control)
        #expect(value && changes == 1)
        control.state = .off
        coordinator.changed(control)
        #expect(!value && changes == 2)
    }

    @Test func disabledOrRejectedChangesKeepTheSystemState() {
        var writes = 0
        let coordinator = SystemSwitch.Coordinator(Binding(
            get: { false }, set: { _ in writes += 1 }
        ))
        let control = NSSwitch()
        control.isEnabled = false
        control.state = .on
        coordinator.changed(control)
        #expect(writes == 0)
        #expect(control.state == .off)
        control.isEnabled = true
        control.state = .on
        coordinator.changed(control)
        #expect(writes == 1)
        #expect(control.state == .off)
    }
}
