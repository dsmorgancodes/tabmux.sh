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

// Recorded on a real Mac while the monitor on the right went from desktop 1257 to 1277. The laptop
// shows 8 and the wide monitor 1269 throughout. macOS changes a monitor's desktop when the slide ends.
private func recorded(_ sideShows: Int) -> [Screen] {
    [(laptop, 8), (wide, 1269), (side, sideShows)].map {
        Screen(id: $0.id, desktop: $0.desktop, spaces: [$1], whole: $0.whole, area: $0.area)
    }
}

private func brave(at x: CGFloat) -> Window {
    Window(id: 31323, pid: 1, app: "Brave Browser", frame: CGRect(x: x, y: -1050, width: 1920, height: 1050), spaces: [1257])
}

private func claude(at x: CGFloat) -> Window {
    Window(id: 16393, pid: 2, app: "Claude", frame: CGRect(x: x, y: -1050, width: 1920, height: 1050), spaces: [1277])
}

private let staying = Window(
    id: 22285, pid: 1, app: "Brave Browser", frame: CGRect(x: 508, y: -1050, width: 1920, height: 1050), spaces: [1269]
)

@Test func windowsSlidingPastAMonitorAreNotPartOfIt() {
    var order = WindowOrder()
    let slide: [(CGFloat, CGFloat)] = [(2302, 4286), (1647, 3631), (1207, 3191), (810, 2794), (540, 2524), (457, 2441)]
    for (leaving, arriving) in slide {
        let screens = recorded(1257), listed = [brave(at: leaving), claude(at: arriving), staying]
        #expect(screens.isPassing(listed[1]))
        let shown = listed.filter { !screens.isPassing($0) }
        order.update(shown: shown, existing: [31323, 16393, 22285])
        #expect(order.visible(on: screens[1], of: screens) == [22285])
        #expect(order.visible(on: screens[2], of: screens) == [31323])
        #expect(order.visible(on: screens[0], of: screens).isEmpty)
    }
    let screens = recorded(1277)
    order.update(shown: [claude(at: 2428), staying].filter { !screens.isPassing($0) }, existing: [31323, 16393, 22285])
    #expect(order.visible(on: screens[1], of: screens) == [22285])
    #expect(order.visible(on: screens[2], of: screens) == [16393])
}

@Test func aWindowDraggedToAnotherMonitorBelongsToItsNewDesktop() {
    let screens = recorded(1257)
    let across = CGRect(x: 1800, y: -900, width: 1000, height: 500)
    #expect(screens.holding(Window(id: 1, pid: 1, app: "App", frame: across, spaces: [1257]))?.id == 3)
    #expect(screens.holding(Window(id: 1, pid: 1, app: "App", frame: across, spaces: [1269]))?.id == 2)
}

@Test func aWindowOnEveryDesktopBelongsToTheMonitorShowingMostOfIt() {
    let screens = recorded(1257)
    let everywhere = Window(
        id: 1, pid: 1, app: "App", frame: CGRect(x: 2600, y: -900, width: 500, height: 500), spaces: [8, 1156, 1257, 1269, 1277]
    )
    #expect(!screens.isPassing(everywhere))
    #expect(screens.holding(everywhere)?.id == 3)
}

@Test func oneDesktopAcrossEveryMonitorGoesByPlace() {
    let screens = [laptop, wide, side].map {
        Screen(id: $0.id, desktop: $0.desktop, spaces: [8], whole: $0.whole, area: $0.area)
    }
    let window = Window(id: 1, pid: 1, app: "App", frame: CGRect(x: 2600, y: -900, width: 500, height: 500), spaces: [8])
    #expect(screens.holding(window)?.id == 3)
}

@Test func withoutDesktopNumbersWindowsGoByPlace() {
    #expect(screens.holding(brave(at: 2428))?.id == 3)
    #expect(!screens.isPassing(brave(at: 2428)))
    let unknown = brave(at: 2428).on([])
    #expect(recorded(1277).holding(unknown)?.id == 3)
    #expect(!recorded(1277).isPassing(unknown))
}

@Test func oneMonitorWithoutANumberDoesNotAffectTheOthers() {
    let screens = [laptop] + recorded(1257).dropFirst()
    #expect(screens.holding(brave(at: 457))?.id == 3)
    let onLaptop = Window(id: 1, pid: 1, app: "App", frame: CGRect(x: 100, y: 100, width: 500, height: 500), spaces: [8])
    #expect(screens.holding(onLaptop)?.id == 1)
    // It could be on the laptop's desktop, so it cannot be called passing.
    #expect(!screens.isPassing(claude(at: 3000)))
    #expect(screens.holding(claude(at: 3000)) == nil)
}

@Test func appsSideBySideInFullScreenBelongToTheirMonitor() {
    let screens = [laptop, wide].map { Screen(id: $0.id, desktop: $0.desktop, spaces: $0.id == 1 ? [1213, 1215, 1216] : [1269], whole: $0.whole, area: $0.area) }
    let tile = Window(id: 1, pid: 1, app: "App", frame: CGRect(x: 0, y: 0, width: 860, height: 1117), spaces: [1216])
    #expect(!screens.isPassing(tile))
    #expect(screens.holding(tile)?.id == 1)
}

@Test func aWindowOfTheSameSizeOnAnotherDesktopIsNotANativeTab() {
    var order = WindowOrder()
    let frame = side.area
    func win(_ id: CGWindowID, _ pid: pid_t, _ space: Int) -> Window { Window(id: id, pid: pid, app: "App", frame: frame, spaces: [space]) }
    order.update(shown: [win(2, 1, 1257)], existing: [2, 3, 4])
    order.update(shown: [win(3, 2, 1277), win(4, 1, 1277)], existing: [2, 3, 4])
    #expect(order.visible == [3, 4])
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
