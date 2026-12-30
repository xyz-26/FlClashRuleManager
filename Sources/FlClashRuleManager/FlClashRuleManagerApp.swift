import SwiftUI
import AppKit
import FlClashRuleManagerCore

@main
struct FlClashRuleManagerApp: App {
    @StateObject private var store = RuleStore()
    @StateObject private var probeStore = NodeProbeStore()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("FlClash 规则管理器") {
            MainView(store: store, probeStore: probeStore)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear {
                    appDelegate.store = store
                }
                .task {
                    await store.refreshControllerState(showStatus: false)
                    await probeStore.refreshContext(ruleStore: store)
                }
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("规则") {
                Button("应用并热更新") {
                    Task { await store.applyAndHotReload() }
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("撤销上次删除") {
                    store.undoLastDelete()
                }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(!store.canUndoDelete)

                Divider()

                Button("刷新 FlClash 状态") {
                    Task {
                        await store.refreshControllerState(showStatus: true)
                        await probeStore.refreshContext(ruleStore: store)
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: RuleStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.hasUnsavedChanges else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.messageText = "有尚未应用的规则修改"
        alert.informativeText = "是否在退出前保存并热更新到 FlClash？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "应用并退出")
        alert.addButton(withTitle: "直接退出")
        alert.addButton(withTitle: "取消")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task { @MainActor in
                await store.applyAndHotReload()
                sender.reply(toApplicationShouldTerminate: !store.hasUnsavedChanges)
            }
            return .terminateLater
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}
