import Foundation
import Testing
@testable import Wallplayer

struct CoverageTests {
    // A secondary monitor left of and above the primary screen.
    private let frame = CGRect(x: -1280, y: 200, width: 1280, height: 800)
    private var visible: CGRect { frame.insetBy(dx: 0, dy: 32) }

    private func status(_ windows: [CGRect]) -> DisplayCoverage {
        DisplayCoverage(frame: frame, visibleFrame: visible, windows: windows)
    }

    private func measured(_ windows: [CGRect]) -> DisplayCoverage {
        DisplayCoverage(frame: frame, visibleFrame: frame, windows: windows, measureVisibility: true)
    }

    @Test func maximizedWindowDoesNotImplyFullscreen() {
        let maximized = status([visible])
        #expect(maximized.covered)
        #expect(!maximized.fullscreen)
        let fullscreen = status([frame])
        #expect(fullscreen.covered)
        #expect(fullscreen.fullscreen)
    }

    @Test func windowsOnAnotherDisplayDoNotContribute() {
        let other = frame.offsetBy(dx: frame.width, dy: 0)
        #expect(!status([]).covered)
        #expect(!status([other, .zero]).covered)
        #expect(!status([other]).fullscreen)
        #expect(status([frame.insetBy(dx: -100, dy: -40)]).fullscreen)
    }

    @Test func adjacentWindowsCoverWithoutAnyFullscreenWindow() {
        let (left, right) = frame.divided(atDistance: 480, from: .minXEdge)
        let (bottom, top) = right.divided(atDistance: 270, from: .minYEdge)
        let complete = status([top, left, bottom])
        #expect(complete.covered)
        #expect(!complete.fullscreen)
        #expect(!status([left, top, bottom.offsetBy(dx: 0, dy: -1)]).covered)
        #expect(!status([right, left.offsetBy(dx: -0.5, dy: 0)]).covered)
    }

    @Test func overlappingWindowsCannotCompensateForAHole() {
        let left = frame.offsetBy(dx: -200, dy: 0)
        let right = frame.offsetBy(dx: 1100, dy: 0)
        let top = frame.offsetBy(dx: 0, dy: 410)
        let bottom = frame.offsetBy(dx: 0, dy: -410)
        #expect(!status([left, right, top, bottom, left]).covered)
        let patch = CGRect(x: -200, y: 590, width: 20, height: 20)
        #expect(status([left, right, top, bottom, patch]).covered)
    }

    @Test func autoplayRequiresStrictlyMoreThanHalfAndClipsWindowsAtDisplayEdges() {
        let left = frame.divided(atDistance: frame.width / 2, from: .minXEdge).slice
        #expect(!measured([left]).moreThanHalfVisible)
        #expect(measured([left.offsetBy(dx: -0.5, dy: 0)]).moreThanHalfVisible)
        #expect(!measured([left.insetBy(dx: -1, dy: 0)]).moreThanHalfVisible)
        #expect(measured([frame.offsetBy(dx: frame.width, dy: 0)]).moreThanHalfVisible)
        #expect(!measured([frame]).moreThanHalfVisible)
        #expect(measured([]).moreThanHalfVisible)
        #expect(!status([]).moreThanHalfVisible)
    }

    @Test func areaIsTheUnionOfOverlapsAndDisjointIntervals() {
        // Two overlapping 400-point windows have a 500-point union on a 1280-point screen.
        let first = frame.divided(atDistance: 400, from: .minXEdge).slice
        let second = first.offsetBy(dx: 100, dy: 0)
        #expect(measured([second, first, second]).moreThanHalfVisible)
        let bottom = frame.divided(atDistance: 180, from: .minYEdge).slice
        let top = frame.divided(atDistance: 220, from: .maxYEdge).slice
        let exact = measured([top, bottom, top])
        #expect(!exact.moreThanHalfVisible)
        #expect(!exact.covered)
        #expect(measured([top.offsetBy(dx: 0, dy: 1), bottom]).moreThanHalfVisible)
        #expect(measured([first, frame.offsetBy(dx: 400, dy: 0)]).covered)
    }

    @Test func reservedSystemRegionsAreExcludedFromTheVisiblePlayerArea() {
        let window = visible.divided(atDistance: visible.height - frame.height / 2, from: .minYEdge).slice
        let half = DisplayCoverage(frame: frame, visibleFrame: visible, windows: [window], measureVisibility: true)
        #expect(!half.moreThanHalfVisible)
        let more = DisplayCoverage(frame: frame, visibleFrame: visible,
                                   windows: [window.offsetBy(dx: 0, dy: -1)], measureVisibility: true)
        #expect(more.moreThanHalfVisible)
    }

    @Test @MainActor func autoplayWaitsForAValidWindowSample() {
        let monitor = EnergyMonitor()
        #expect(!monitor.moreThanHalfVisible(frame))
        monitor.measureVisibility = true
        #expect(!monitor.moreThanHalfVisible(frame))
        monitor.windowMonitoringEnabled = false
        #expect(!monitor.moreThanHalfVisible(frame))
    }
}
