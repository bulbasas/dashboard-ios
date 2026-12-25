import SwiftUI

@main
struct DashApp: App {
    @State private var model = AppModel()
    @AppStorage(Look.key) private var look = Look.system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.accent)
                .preferredColorScheme(look.scheme)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        #if DEBUG
        if let screen = Demo.screen { DemoStage(screen: screen) } else { content($model.tab) }
        #else
        content($model.tab)
        #endif
    }

    @ViewBuilder private func content(_ tab: Binding<AppTab>) -> some View {
        if model.api == nil {
            LoginScreen()
        } else {
            TabView(selection: tab) {
                Tab("Šiandien", systemImage: "sun.max.fill", value: AppTab.today) { TodayScreen() }
                Tab("Užduotys", systemImage: "checklist", value: AppTab.tasks) { TasksScreen() }
                Tab("Dienoraštis", systemImage: "book.closed.fill", value: AppTab.diary) { DiaryScreen() }
                Tab("Sveikata", systemImage: "heart.fill", value: AppTab.health) { HealthScreen() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
    }
}
