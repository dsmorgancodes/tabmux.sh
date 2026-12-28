import CoreGraphics
import Testing
@testable import TabmuxCore

// A laptop with a wide monitor above it and a smaller one to the right of that.
private let laptop = Screen(
    id: 1, desktop: "laptop", whole: CGRect(x: 0, y: 0, width: 1728, height: 1117),
    area: CGRect(x: 0, y: 33, width: 1728, height: 1084)
)
private let wide = Screen(
    id: 2, desktop: "wide", whole: CGRect(x: -132, y: -1080, width: 2560, height: 1080),
    area: CGRect(x: -132, y: -1050, width: 2560, height: 1050)
)
private let side = Screen(
    id: 3, desktop: "side", whole: CGRect(x: 2428, y: -1080, width: 1920, height: 1080),
    area: CGRect(x: 2428, y: -1050, width: 1920, height: 1050)
)
private let screens = [laptop, side, wide]

private func win(_ id: CGWindowID, on screen: Screen, x: CGFloat = 100) -> Window {
    let frame = CGRect(x: screen.area.minX + x, y: screen.area.minY + 50, width: 800, height: 600)
    return Window(id: id, pid: pid_t(id), app: "App", frame: frame)
}

/// Windows opened in turn on different monitors: 1 and 4 laptop, 2, 5 and 6 wide, 3 side.
private func mixedOrder() -> WindowOrder {
    var order = WindowOrder()
    let shown = [
        win(1, on: laptop), win(2, on: wide), win(3, on: side), win(4, on: laptop), win(5, on: wide), win(6, on: wide),
    ]
    order.update(shown: shown, existing: Set(shown.map(\.id)))
    return order
}

@Test func splittingOneMonitorLeavesTheOthersAlone() {
    var cycle = SplitCycle()
    let ids = cycle.next(2, order: mixedOrder().visible(on: wide, of: screens), focused: 5)
    #expect(ids == [2, 5])
    let frames = Arrangement(columns: ids.map { [$0] }).frames(in: wide.area).map(\.frame)
    #expect(frames.allSatisfy(wide.area.contains))
}

@Test func repeatingASplitStaysOnTheMonitor() {
    var cycle = SplitCycle()
    let ids = mixedOrder().visible(on: wide, of: screens)
    #expect(cycle.next(2, order: ids, focused: 2) == [2, 5])
    #expect(cycle.next(2, order: ids, focused: 2) == [6, 2])
}

@Test func eachWindowBelongsToOneMonitor() {
    let order = mixedOrder()
    #expect(order.visible(on: laptop, of: screens) == [1, 4])
    #expect(order.visible(on: wide, of: screens) == [2, 5, 6])
    #expect(order.visible(on: side, of: screens) == [3])
}

@Test func aWindowAcrossTwoMonitorsBelongsToTheOneShowingMostOfIt() {
    #expect(screens.holding(CGRect(x: 2000, y: -900, width: 1000, height: 500))?.id == 3)
    #expect(screens.holding(CGRect(x: 1800, y: -900, width: 1000, height: 500))?.id == 2)
    #expect(screens.holding(CGRect(x: 9000, y: 9000, width: 100, height: 100)) == nil)
}

@Test func reorderingOneMonitorKeepsTheOrderOfTheOthers() {
    var order = mixedOrder()
    order.swapWithFirst(6, among: order.visible(on: wide, of: screens))
    #expect(order.visible(on: wide, of: screens) == [6, 5, 2])
    #expect(order.visible(on: laptop, of: screens) == [1, 4])
    order.move(4, toSlot: 1)
    #expect(order.visible(on: laptop, of: screens) == [4, 1])
    #expect(order.visible(on: wide, of: screens) == [6, 5, 2])
}

@Test func aLayoutIsTurnedOnForOneDesktop() {
    var layouts = LayoutChoices()
    layouts.toggle(.even, on: "wide")
    #expect(layouts["wide"] == .even)
    #expect(layouts["laptop"] == .off)
    layouts.toggle(.halfAndStack, on: "wide")
    #expect(layouts["wide"] == .halfAndStack)
    layouts.toggle(.halfAndStack, on: "wide")
    #expect(layouts["wide"] == .off)
}

@Test func aDesktopCanOptOutUntilEveryDesktopIsSet() {
    var layouts = LayoutChoices(everywhere: .even)
    layouts.toggle(.even, on: "side")
    #expect(layouts["side"] == .off)
    #expect(layouts["wide"] == .even)
    layouts.setEverywhere(.halfAndStack)
    #expect(layouts["side"] == .halfAndStack)
}
