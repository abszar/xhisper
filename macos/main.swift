import Foundation

// Xhisper.app: the macOS side of xhisper. One binary, one subcommand per job,
// the way xhispertool dispatches on its name on Linux.
//   hotkey   Option then Control toggles dictation (LaunchAgent)
//   notify   the overlay pill            (xhisper-notify on Linux)
//   history  the dictation history window (xhisper-history on Linux)
//   ax       focused text field as JSON, for xhisper-learn
//   front    frontmost app: bundle id, name, window title
//   focus    does a text field have the focus: field, nofield or unknown
//   paste    Cmd+V into the focused app
//   key      Return into the focused app (xhisper --send)
//   menubar  the menu bar button (LaunchAgent)
//   media    pause / resume the Now Playing app (pause-media)
//   appicon  an app's name and pill bar colours, from its icon (check)

// macOS otherwise quits the window/pill on its own (automatic termination).
ProcessInfo.processInfo.disableAutomaticTermination("xhisper")
ProcessInfo.processInfo.disableSuddenTermination()

let arguments = Array(CommandLine.arguments.dropFirst())
let subcommand = arguments.first ?? "history"  // double-clicking the app opens the history
let rest = Array(arguments.dropFirst())

func notBuiltYet() -> Int32 {
    FileHandle.standardError.write(Data("Xhisper: \(subcommand) not built yet\n".utf8))
    return 1
}

switch subcommand {
case "notify": exit(Overlay.main(rest))
case "history": exit(HistoryApp.main(rest))
case "hotkey": exit(Hotkey.main(rest))
case "ax": exit(AXCommand.main(rest))
case "front": exit(AXCommand.front())
case "focus": exit(AXCommand.focus(rest))
case "paste": exit(Paste.main(rest))
case "key": exit(Paste.key(rest))
case "menubar": exit(MenuBar.main(rest))
case "media": exit(Media.main(rest))
case "appicon": exit(AppIconCommand.main(rest))
case "--version", "-V": print("Xhisper \(xhisperVersion)"); exit(0)
default:
    FileHandle.standardError.write(Data("usage: Xhisper hotkey|notify|history|ax|front|focus|paste|key|menubar|media|appicon|--version\n".utf8))
    exit(1)
}
