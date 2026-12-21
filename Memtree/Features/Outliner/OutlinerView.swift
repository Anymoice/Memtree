import SwiftUI

struct OutlinerView: View {
    var body: some View {
        MilestonePlaceholder(title: "大纲", systemImage: "list.bullet.indent", milestone: 2,
                             summary: "幕布式无限层级大纲：聚焦面包屑、全键盘操作、行内挖空与一键设卡。")
    }
}
