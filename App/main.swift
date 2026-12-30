import AppKit

#if !DEBUG
if Updater.yieldsToInstalledApp() { exit(0) }
#endif
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
