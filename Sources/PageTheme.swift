import AppKit

/// Stable identifiers shared by preferences, menus and the HTML renderer.
/// Order is also the keyboard order of the four choices in Settings.
enum PageTheme: String, CaseIterable {
    case jade, paper, mono, ink

    var name: String {
        switch self {
        case .jade: return "青瓷"
        case .paper: return "纸笺"
        case .mono: return "石墨"
        case .ink: return "松烟"
        }
    }

    var illustration: String {
        switch self {
        case .jade: return "Celadon.png"
        case .paper: return "Plum.png"
        case .mono: return "Bamboo.png"
        case .ink: return "PineLake.png"
        }
    }

    var sample: (title: String, text: String, code: String) {
        switch self {
        case .jade: return ("一池春水", "风掠水面，鱼游过桥影。", "spring")
        case .paper: return ("寄远", "折一枝梅，夹在信里。", "letter")
        case .mono: return ("竹间札记", "檐下听雨，几笔成竹。", "rain")
        case .ink: return ("湖上小记", "湖上清风，松间明月。", "moon")
        }
    }

    /// Sizes are relative to prose. Use these values in both TextKit and WebKit.
    var heading: (first: CGFloat, second: CGFloat, tracking: CGFloat) {
        switch self {
        case .jade: return (1.88, 1.51, 0.012)
        case .paper: return (1.9, 1.56, 0.055)
        case .mono: return (1.8, 1.47, 0)
        case .ink: return (1.94, 1.57, 0.06)
        }
    }

    /// Chapters, sections and subheads use the same scale on both pages.
    func headingScale(_ level: Int) -> CGFloat {
        switch level {
        case 1: return heading.first
        case 2: return heading.second
        case 3: return literary ? 1.29 : 1.23
        case 4: return literary ? 1.065 : 1.04
        case 5: return 0.985
        default: return 0.92
        }
    }

    var radius: (block: CGFloat, field: CGFloat, tag: CGFloat, task: CGFloat) {
        switch self {
        case .jade: return (12, 11, 7, 0.45)
        case .paper: return (3, 5, 3, 0.12)
        case .mono: return (6, 6, 3, 0.17)
        case .ink: return (5, 7, 4, 0.14)
        }
    }

    var literary: Bool { self == .paper || self == .ink }
    var ruleInset: CGFloat { self == .ink ? 0.12 : self == .paper ? 0.055 : 0 }
    var outlineRow: CGFloat { literary ? 34 : self == .jade ? 33 : 32 }
    var lineKey: String { "lineSpacing." + rawValue }

    func leading(_ spacing: LineSpacing) -> Leading {
        switch spacing {
        case .compact: return Leading(1.58, 0.28, 0.25)
        case .standard: return Leading(1.82, 0.45, 0.36)
        case .open: return Leading(2.08, 0.68, 0.51)
        case .automatic:
            switch self {
            case .jade: return Leading(1.82, 0.45, 0.36)
            case .paper: return Leading(1.96, 0.56, 0.4)
            case .mono: return Leading(1.68, 0.35, 0.30)
            case .ink: return Leading(1.91, 0.52, 0.39)
            }
        }
    }
}

enum LineSpacing: String, CaseIterable {
    case automatic, compact, standard, open
    var title: String {
        switch self {
        case .automatic: return "随主题"
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .open: return "舒展"
        }
    }
}

struct Leading {
    let reader: CGFloat
    private let live, source: CGFloat
    init(_ reader: CGFloat, _ live: CGFloat, _ source: CGFloat) {
        self.reader = reader
        self.live = live
        self.source = source
    }
    func lineGap(size: CGFloat, instant: Bool) -> CGFloat {
        max(3, round(size * (instant ? live : source)))
    }
}
