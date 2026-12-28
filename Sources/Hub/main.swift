import AppKit

// Точка входа вспомогательного приложения «GameModeHub».
// Запускается агентом как helper внутри GameMode.app/Contents/Helpers.

let arguments = Array(CommandLine.arguments.dropFirst())
let hubOptions = HubLaunchOptions.parse(arguments)

let application = NSApplication.shared
let hubDelegate = HubAppDelegate(options: hubOptions)
application.delegate = hubDelegate
application.setActivationPolicy(.accessory)
application.run()
