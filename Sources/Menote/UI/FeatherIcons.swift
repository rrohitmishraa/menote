import AppKit

enum FeatherIcon: String {
    case trash = "trash"
    case folder = "folder_on"
    case export = "export"
    case numberedList = "box_list"
    case search = "search"
    case contexts = "view_list"
    case pin = "map_pin"
    case note = "sticky_note"
    case close = "circle_remove"
    case moveUp = "square_chev_up"
    case moveDown = "square_chev_down"
    case toTop = "chevrons-up"
    case toBottom = "chevrons-down"
    case copy = "copy"
    case check = "check"

    func image(size: CGFloat = 16, template: Bool = true) -> NSImage {
        if let url = Bundle.main.url(forResource: rawValue, withExtension: "png", subdirectory: "icons"),
           let img = NSImage(contentsOf: url) {
            img.size = NSSize(width: size, height: size)
            img.isTemplate = template
            return img
        }
        // Fallback: empty image (should not happen when packaged)
        let img = NSImage(size: NSSize(width: size, height: size))
        img.isTemplate = template
        return img
    }
}
