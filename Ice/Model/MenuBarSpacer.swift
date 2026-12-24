import Foundation

struct MenuBarSpacer: Codable, Hashable, Identifiable, Sendable {
    static let autosaveNamePrefix = "Ice.Spacer."
    static let itemIDPrefix = "spacer:"

    var id: UUID
    var name: String
    var width: Double
    var visibility: ItemVisibility = .show

    init(id: UUID = UUID(), name: String, width: Double = 24, visibility: ItemVisibility = .show) {
        self.id = id
        self.name = name
        self.width = width
        self.visibility = visibility
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case width
        case visibility
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Spacer"
        width = try container.decodeIfPresent(Double.self, forKey: .width) ?? 24
        visibility = try container.decodeIfPresent(ItemVisibility.self, forKey: .visibility) ?? .show
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(width, forKey: .width)
        try container.encode(visibility, forKey: .visibility)
    }

    var autosaveName: String {
        Self.autosaveNamePrefix + id.uuidString
    }

    var itemID: String {
        Self.itemIDPrefix + id.uuidString
    }
}
