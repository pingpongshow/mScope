import SwiftUI

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
#endif

@main
struct MScopeApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    #endif
    @StateObject private var state = AppState()

    var body: some Scene {
        #if os(macOS)
        Window("mScope", id: "main") {
            ContentView().environmentObject(state)
        }
        .defaultSize(width: 1280, height: 800)
        .commands { menus }
        #else
        WindowGroup {
            ContentView().environmentObject(state)
        }
        .commands { menus }
        #endif
    }

    @CommandsBuilder private var menus: some Commands {
        Group {
            CommandGroup(replacing: .newItem) {
                Button("Open Image…") { state.openImage() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Still") { state.captureStill() }.keyboardShortcut("s")
                Button("Copy Still") { state.copyStill() }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button(state.isRecording ? "Stop Recording" : "Record Video") { state.toggleRecording() }
                    .keyboardShortcut("r").disabled(state.isTimelapse)
                Button(state.isTimelapse ? "Stop Time-lapse" : "Start Time-lapse") { state.toggleTimelapse() }
                    .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(state.isRecording)
                Divider()
                Button("Open Save Folder") { state.openSaveFolder() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Export Measurements…") { state.exportCSV() }.keyboardShortcut("e")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Measurement") { state.undoAnnotation() }.keyboardShortcut("z")
            }
            CommandMenu("Image") {
                Button(state.frozen ? "Unfreeze" : "Freeze") { state.frozen.toggle() }.keyboardShortcut("f")
                Divider()
                Button("Flip Horizontally") { state.settings.flipH.toggle() }.keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Flip Vertically") { state.settings.flipV.toggle() }.keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Rotate Left") { state.rotate(by: -1) }.keyboardShortcut("[")
                Button("Rotate Right") { state.rotate(by: 1) }.keyboardShortcut("]")
                Divider()
                Button("Zoom In") { state.zoom(by: 1.5) }.keyboardShortcut("=")
                Button("Zoom Out") { state.zoom(by: 1 / 1.5) }.keyboardShortcut("-")
                Button("Fit to Window") { state.zoomToFit() }.keyboardShortcut("0")
                Button("Actual Pixels") { state.zoomActualPixels() }.keyboardShortcut("1")
                Divider()
                Button("Focus Peaking") { state.focusPeaking.toggle() }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Auto White Balance") { state.autoWhiteBalance() }.keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Reset Adjustments") { state.resetLook() }
                Divider()
                Menu("Subject Mode") {
                    ForEach(ScopeMode.all) { m in Button(m.name) { state.applyMode(m) } }
                }
            }
            CommandMenu("Camera") {
                Button("Release Camera") { state.selectCamera(nil) }.disabled(state.selectedCamera == nil)
                Button("Refresh Device List") { state.refreshCameras() }
                Divider()
                ForEach(state.cameras) { c in Button(c.name) { state.selectCamera(c.id) } }
            }
        }
    }
}
