import WidgetKit
import SwiftUI

// Target membership: XtraWidget (extension) ONLY.

@main
struct XtraWidgetBundle: WidgetBundle {
    var body: some Widget {
        XtraPro.widgets
    }
}
