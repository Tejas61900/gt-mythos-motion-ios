import SwiftUI

@main
struct GTMythosMotionApp: App {
    @StateObject private var vm = DirectorStudioViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vm)
                .onOpenURL { url in
                    vm.openDirectorBundle(url: url)
                }
        }
    }
}
