import Testing
@testable import Memtree

@Suite("App shell")
struct AppSectionTests {
    @Test("Every section has a distinct SF Symbol")
    func symbols() {
        let symbols = AppSection.allCases.map(\.systemImage)
        #expect(Set(symbols).count == symbols.count)
    }

    @Test @MainActor
    func previewModelIsReady() {
        #expect(AppModel.preview().database != nil)
    }
}
