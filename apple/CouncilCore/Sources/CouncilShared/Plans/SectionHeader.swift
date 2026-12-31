/// One entry in a work's running order: enough to list it and open it.
public struct SectionHeader: Sendable, Hashable, Identifiable {
    public let id: Int
    public let title: String?
    public let unitNumber: Int?

    public init(id: Int, title: String?, unitNumber: Int?) {
        self.id = id
        self.title = title
        self.unitNumber = unitNumber
    }
}
