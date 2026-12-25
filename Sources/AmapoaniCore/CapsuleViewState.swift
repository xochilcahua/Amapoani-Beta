import Foundation

public enum CapsuleControl: String, CaseIterable, Hashable, Sendable {
    case microphone
    case paste
    case speaker
    case playPause
    case stop
    case expandCollapse
    case copy
    case clear
    case textEditor
    case seek
    case retry
    case discard
    case cancel
}

public struct CapsuleViewState: Equatable, Sendable {
    public let state: CapsuleState
    public let phase: CapsulePhase
    public let expandedTextMode: ExpandedTextMode?
    public let isVisible: Bool
    public let elapsedMilliseconds: UInt64
    public let totalMilliseconds: UInt64
    public let text: String
    public let spokenWordRange: TextRange?
    public let cursor: Int?
    public let selection: TextRange?
    public let message: String
    public let enabledControls: Set<CapsuleControl>
    public let canUndo: Bool
    public let canRedo: Bool
    public let destinationLabel: String?
    public let previewText: String
    public let previewLocation: Int?
    public let readingSource: ReadingSource?

    public init(
        state: CapsuleState = .idle,
        phase: CapsulePhase = .idle,
        expandedTextMode: ExpandedTextMode? = nil,
        isVisible: Bool = false,
        elapsedMilliseconds: UInt64 = 0,
        totalMilliseconds: UInt64 = 0,
        text: String = "",
        spokenWordRange: TextRange? = nil,
        cursor: Int? = nil,
        selection: TextRange? = nil,
        message: String = "",
        enabledControls: Set<CapsuleControl> = [],
        canUndo: Bool = false,
        canRedo: Bool = false,
        destinationLabel: String? = nil,
        previewText: String = "",
        previewLocation: Int? = nil,
        readingSource: ReadingSource? = nil
    ) {
        self.state = state
        self.phase = phase
        self.expandedTextMode = expandedTextMode
        self.isVisible = isVisible
        self.elapsedMilliseconds = elapsedMilliseconds
        self.totalMilliseconds = totalMilliseconds
        self.text = text
        self.spokenWordRange = spokenWordRange
        self.cursor = cursor
        self.selection = selection
        self.message = message
        self.enabledControls = enabledControls
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.destinationLabel = destinationLabel
        self.previewText = previewText
        self.previewLocation = previewLocation
        self.readingSource = readingSource
    }

    public var progress: Double {
        guard totalMilliseconds > 0 else { return 0 }
        return min(1, max(0, Double(elapsedMilliseconds) / Double(totalMilliseconds)))
    }

    public func isEnabled(_ control: CapsuleControl) -> Bool {
        enabledControls.contains(control)
    }
}
