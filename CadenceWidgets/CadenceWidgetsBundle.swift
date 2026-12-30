//
//  CadenceWidgetsBundle.swift
//  CadenceWidgets
//

import SwiftUI
import WidgetKit

@main
struct CadenceWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TurntableWidget()
        QuickPicksWidget()
        StatsWidget()
    }
}
