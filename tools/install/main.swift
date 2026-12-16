import AppKit

// Invoked by tools/make-app.sh with two absolute paths and a restart flag.
let arguments = CommandLine.arguments
guard arguments.count == 4, ["0", "1"].contains(arguments[3]) else { exit(2) }
let staged = URL(fileURLWithPath: arguments[1], isDirectory: true)
let destination = URL(fileURLWithPath: arguments[2], isDirectory: true)
let restart = arguments[3] == "1"
do {
    var wasRunning = false
    try BundleInstaller.install(staged, at: destination, beforeExchange: {
        let apps = BundleInstaller.running(at: destination)
        wasRunning = !apps.isEmpty
        if restart && wasRunning { try BundleInstaller.quit(apps, at: destination) }
    })
    if wasRunning { print("running") }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
