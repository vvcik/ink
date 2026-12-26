import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            BookshelfView()
                .tabItem {
                    Label("书架", systemImage: "books.vertical")
                }
            SearchView()
                .tabItem {
                    Label("搜索", systemImage: "magnifyingglass")
                }
            SourcesView()
                .tabItem {
                    Label("书源", systemImage: "globe")
                }
            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
        }
    }
}
