enum BotAppearance {
    struct ShapeChoice { let id: String, name: String }
    static let shapes: [ShapeChoice] = [
        .init(id: "none", name: "经典"),
        .init(id: "band", name: "头带"),
        .init(id: "beanie", name: "针织帽"),
        .init(id: "bow", name: "蝴蝶结"),
        .init(id: "cat", name: "猫耳"),
        .init(id: "crown", name: "皇冠"),
        .init(id: "fedora", name: "礼帽"),
        .init(id: "flower", name: "小花"),
        .init(id: "halo", name: "光环"),
        .init(id: "hard", name: "安全帽"),
        .init(id: "headphones", name: "耳机"),
        .init(id: "party", name: "派对帽"),
        .init(id: "top", name: "高礼帽"),
        .init(id: "wizard", name: "巫师帽")
    ]
}
