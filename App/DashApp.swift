import SwiftUI

@main
struct DashApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.api == nil {
            LoginScreen()
        } else {
            TabView {
                Tab("Šiandien", systemImage: "sun.max.fill") { TodayScreen() }
                Tab("Užduotys", systemImage: "checklist") { TasksScreen() }
                Tab("Dienoraštis", systemImage: "book.closed.fill") { DiaryScreen() }
                Tab("Sveikata", systemImage: "heart.fill") { HealthScreen() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        }
    }
}
