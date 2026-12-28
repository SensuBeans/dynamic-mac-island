import AppKit

let app = NSApplication.shared
// `-TabPictures <folder>`: draw some tabs with made-up data and quit. No window.
if let i = CommandLine.arguments.firstIndex(of: "-TabPictures"), i + 1 < CommandLine.arguments.count {
    app.setActivationPolicy(.prohibited)
    TabPictures.write(to: CommandLine.arguments[i + 1])
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
