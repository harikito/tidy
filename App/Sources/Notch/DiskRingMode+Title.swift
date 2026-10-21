import AppCore

extension DiskRingMode {
    /// Menu bar picker title.
    var title: String {
        switch self {
        case .hoverOrLowSpace: "При наведении и при нехватке места"
        case .always: "Всегда"
        case .never: "Никогда"
        }
    }
}
