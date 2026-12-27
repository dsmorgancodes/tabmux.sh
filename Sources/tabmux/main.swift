import Foundation
import TabmuxCore

switch Array(CommandLine.arguments.dropFirst()) {
case ["list"]:
    for window in Window.onScreen() {
        let f = window.frame
        print("\(window.id)\t\(window.app)\t\(Int(f.width))x\(Int(f.height)) at \(Int(f.minX)),\(Int(f.minY))")
    }
case [], ["help"], ["--help"], ["-h"]:
    print("""
    usage: tabmux <command>

      list    show on-screen windows, front to back
    """)
default:
    FileHandle.standardError.write(Data("tabmux: unknown command. Try 'tabmux help'.\n".utf8))
    exit(2)
}
