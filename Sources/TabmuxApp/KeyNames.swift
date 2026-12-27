import Carbon.HIToolbox
import TabmuxCore

/// The key caps for a shortcut, such as ⇧ ⌘ 2.
func keyCaps(_ shortcut: Shortcut, for command: Command) -> [String] {
    if command.usesNumbers { return shortcut.modifiers.symbols + ["1–9"] }
    let name = keyName(shortcut.code)
    // People think of this key as plus, not Shift and equals.
    let isPlus = name == "=" && shortcut.modifiers.contains(.shift)
    return shortcut.modifiers.symbols + [isPlus ? "+" : name]
}

private let specialKeys: [Int: String] = [
    kVK_Tab: "Tab", kVK_Space: "Space", kVK_Return: "Return", kVK_ANSI_KeypadEnter: "Enter",
    kVK_Escape: "Esc", kVK_Delete: "Delete", kVK_ForwardDelete: "Fwd Delete",
    kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
    kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
    kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
    kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    kVK_F20: "F20",
]

/// What is printed on the key in the current keyboard layout.
private func keyName(_ code: Int64) -> String {
    if let name = specialKeys[Int(code)] { return name }
    let fallback = "Key \(code)"
    guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
          let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return fallback }
    let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    var dead: UInt32 = 0
    var length = 0
    var characters = [UniChar](repeating: 0, count: 4)
    let status = data.withUnsafeBytes { bytes in
        UCKeyTranslate(
            bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters
        )
    }
    let name = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
    return status == noErr && !name.isEmpty ? name.uppercased() : fallback
}
