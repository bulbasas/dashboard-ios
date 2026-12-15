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
        if model.api == nil {
            LoginScreen()
        } else {
            TabView(selection: $model.tab) {
                Tab("Šiandien", systemImage: "sun.max.fill", value: AppTab.today) { TodayScreen() }
                Tab("Užduotys", systemImage: "checklist", value: AppTab.tasks) { TasksScreen() }
                Tab("Dienoraštis", systemImage: "book.closed.fill", value: AppTab.diary) { DiaryScreen() }
                Tab("Sveikata", systemImage: "heart.fill", value: AppTab.health) { HealthScreen() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
    }
}
