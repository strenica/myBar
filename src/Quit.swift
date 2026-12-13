import AppKit

/// Quitting has to be louder than exiting.
///
/// The login agent keeps the bar alive unconditionally — a bar that is gone is a bar you cannot use,
/// and after a sleep or a stray SIGTERM the old rule (restart only on an unsuccessful exit) left the
/// screen bare until the next login. That rule is gone, so Quit cannot simply exit any more: it
/// unloads the job first, and only then stops. Without an agent — a build started by hand — there is
/// nothing to unload and the app just exits.
enum Quit {
    static let label = "dev.mybar.app"

    static func theBar() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["bootout", "gui/\(getuid())/\(label)"]
        task.standardError = Pipe()
        task.standardOutput = Pipe()
        // Not waited for: the bootout is what sends this process its own termination, so waiting here
        // would be waiting for a signal that is already on its way.
        try? task.run()
        NSApp.terminate(nil)
    }
}
