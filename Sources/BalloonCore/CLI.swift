import Foundation

public enum BalloonColor: String, CaseIterable, Sendable, Equatable {
    case red
    case blue
    case yellow
    case green
    case purple

    public static func randomColor() -> BalloonColor {
        allCases.randomElement() ?? .red
    }

    public struct Palette: Sendable {
        public let highlight: (CGFloat, CGFloat, CGFloat)
        public let base: (CGFloat, CGFloat, CGFloat)
        public let shadow: (CGFloat, CGFloat, CGFloat)
        public let rim: (CGFloat, CGFloat, CGFloat)
        public let shard: (CGFloat, CGFloat, CGFloat)
    }

    public var palette: Palette {
        switch self {
        case .red:
            return Palette(
                highlight: (1.00, 0.52, 0.48),
                base: (0.95, 0.25, 0.27),
                shadow: (0.64, 0.10, 0.16),
                rim: (1.00, 0.65, 0.58),
                shard: (0.97, 0.30, 0.32)
            )
        case .blue:
            return Palette(
                highlight: (0.48, 0.82, 1.00),
                base: (0.18, 0.56, 0.96),
                shadow: (0.09, 0.30, 0.66),
                rim: (0.60, 0.88, 1.00),
                shard: (0.24, 0.62, 0.98)
            )
        case .yellow:
            return Palette(
                highlight: (1.00, 0.94, 0.52),
                base: (0.99, 0.77, 0.14),
                shadow: (0.76, 0.48, 0.05),
                rim: (1.00, 0.96, 0.68),
                shard: (1.00, 0.80, 0.18)
            )
        case .green:
            return Palette(
                highlight: (0.50, 0.93, 0.68),
                base: (0.18, 0.76, 0.46),
                shadow: (0.08, 0.46, 0.26),
                rim: (0.64, 0.96, 0.76),
                shard: (0.22, 0.80, 0.50)
            )
        case .purple:
            return Palette(
                highlight: (0.80, 0.62, 1.00),
                base: (0.58, 0.34, 0.94),
                shadow: (0.34, 0.16, 0.64),
                rim: (0.86, 0.72, 1.00),
                shard: (0.64, 0.40, 0.96)
            )
        }
    }
}

public struct CLIOptions: Sendable, Equatable {
    public let message: String
    public let color: BalloonColor
    public let wait: Bool
    public let timeout: Double?
    public let isDetachedRun: Bool

    public init(message: String, color: BalloonColor, wait: Bool, timeout: Double? = nil, isDetachedRun: Bool) {
        self.message = message
        self.color = color
        self.wait = wait
        self.timeout = timeout
        self.isDetachedRun = isDetachedRun
    }
}

public enum CLIParseResult: Sendable, Equatable {
    case options(CLIOptions)
    case clear
    case help
    case error(String)
}

public enum CLIParser {
    public static let usage = """
    Usage: balloon-notifier [options] "Notification content"
           balloon-notifier --clear

    Options:
      --color <red|blue|yellow|green|purple|random>  Balloon color (default: random)
      --timeout <seconds>                            Auto-pop after N seconds
      --wait                                         Keep CLI attached until balloon is popped
      --clear                                        Dismiss all running balloons
      -h, --help                                     Show this help message
    """

    public static func parse(arguments: [String]) -> CLIParseResult {
        var wait = false
        var isDetachedRun = false
        var chosenColor: BalloonColor? = nil
        var timeout: Double? = nil
        var positional: [String] = []

        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "-h", "--help":
                return .help
            case "--clear":
                return .clear
            case "--wait":
                wait = true
            case "--run":
                isDetachedRun = true
            case "--timeout":
                i += 1
                guard i < arguments.count, let secs = Double(arguments[i]), secs > 0, secs.isFinite else {
                    return .error("Invalid value for --timeout. Provide a positive number of seconds.")
                }
                timeout = secs
            case "--color":
                i += 1
                guard i < arguments.count else {
                    return .error("Missing value for --color")
                }
                let raw = arguments[i].lowercased()
                if raw == "random" {
                    chosenColor = nil
                } else if let c = BalloonColor(rawValue: raw) {
                    chosenColor = c
                } else {
                    return .error("Invalid color '\(arguments[i])'. Choose red, blue, yellow, green, purple, or random.")
                }
            case "--":
                positional.append(contentsOf: arguments[(i + 1)...])
                i = arguments.count
                continue
            default:
                if arg.hasPrefix("-") && positional.isEmpty {
                    return .error("Unknown option '\(arg)'")
                }
                positional.append(arg)
            }
            i += 1
        }

        let sanitized = positional
            .joined(separator: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !sanitized.isEmpty else {
            return .error("Notification content is required.")
        }

        return .options(CLIOptions(
            message: sanitized,
            color: chosenColor ?? BalloonColor.randomColor(),
            wait: wait,
            timeout: timeout,
            isDetachedRun: isDetachedRun
        ))
    }
}
