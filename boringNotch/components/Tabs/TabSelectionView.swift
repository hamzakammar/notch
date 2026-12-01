//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    let id = UUID()
    let label: String
    let icon: String
    let view: NotchViews
}

let tabs = [
    TabModel(label: "Home", icon: "house.fill", view: .home),
    TabModel(label: "Today", icon: "sun.max.fill", view: .today),
    TabModel(label: "HQ", icon: "checklist", view: .hq),
    TabModel(label: "Shelf", icon: "tray.fill", view: .shelf),
    TabModel(label: "Mixer", icon: "slider.horizontal.3", view: .mixer)
]

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.boringShelf) var boringShelf
    @Default(.showTodayTab) var showTodayTab
    @Default(.showHQTab) var showHQTab
    @Namespace var animation

    private var visibleTabs: [TabModel] {
        tabs.filter { tab in
            if tab.view == .shelf && !boringShelf { return false }
            if tab.view == .today && !showTodayTab { return false }
            if tab.view == .hq && !showHQTab { return false }
            return true
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(visibleTabs) { tab in
                    TabButton(label: tab.label, icon: tab.icon, selected: coordinator.currentView == tab.view) {
                        withAnimation(.smooth) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .frame(height: 26)
                    .foregroundStyle(tab.view == coordinator.currentView ? .white : .gray)
                    .background {
                        if tab.view == coordinator.currentView {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                        } else {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                                .hidden()
                        }
                    }
            }
        }
        .clipShape(Capsule())
        .onChange(of: showTodayTab) {
            if !showTodayTab && coordinator.currentView == .today {
                coordinator.currentView = .home
            }
        }
        .onChange(of: showHQTab) {
            if !showHQTab && coordinator.currentView == .hq {
                coordinator.currentView = .home
            }
        }
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
