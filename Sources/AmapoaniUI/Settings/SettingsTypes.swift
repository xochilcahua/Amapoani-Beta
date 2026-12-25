import AmapoaniCore
import Foundation

public enum SettingsPage: String, CaseIterable, Equatable, Sendable {
    case capsule
    case shortcuts
    case speech
    case models
    case access

    public var title: String {
        switch self {
        case .capsule: return "Capsule"
        case .shortcuts: return "Shortcuts"
        case .speech: return "Speech"
        case .models: return "Models"
        case .access: return "Access"
        }
    }
}

public enum SettingsModelID: String, CaseIterable, Equatable, Hashable, Sendable {
    case reading
    case dictation

    public var displayName: String {
        switch self {
        case .reading: return "Kokoro v3"
        case .dictation: return "Parakeet Ultra"
        }
    }

    public var capabilityLabel: String {
        switch self {
        case .reading: return "Reading · EN / ES"
        case .dictation: return "Dictation · Multilingual"
        }
    }

    public var folderName: String {
        switch self {
        case .reading: return "ahampo-kokoro-v3"
        case .dictation: return "ahampo-parakeet-ultra"
        }
    }
}

public enum SettingsModelStatus: Equatable, Sendable {
    case missing
    case downloading(received: Int64, expected: Int64)
    case verifying
    case preparing
    case ready
    case failed(reason: String, canResume: Bool)

    public var isWorking: Bool {
        switch self {
        case .downloading, .verifying, .preparing: return true
        case .missing, .ready, .failed: return false
        }
    }
}

public struct SettingsModelRowState: Equatable, Sendable {
    public var id: SettingsModelID
    public var status: SettingsModelStatus
    public var diskUsageBytes: Int64
    public var expectedBytes: Int64
    public var folderPath: String
    public var notice: String?

    public init(
        id: SettingsModelID,
        status: SettingsModelStatus = .missing,
        diskUsageBytes: Int64 = 0,
        expectedBytes: Int64 = 0,
        folderPath: String = "",
        notice: String? = nil
    ) {
        self.id = id
        self.status = status
        self.diskUsageBytes = max(0, diskUsageBytes)
        self.expectedBytes = max(0, expectedBytes)
        self.folderPath = folderPath
        self.notice = notice
    }

    public var canRemove: Bool {
        guard !status.isWorking else { return false }
        if case .ready = status { return true }
        return diskUsageBytes > 0
    }
}

public struct SettingsModelsState: Equatable, Sendable {
    public var sharedFolderPath: String
    public var searchPaths: [String]
    public var rows: [SettingsModelRowState]
    public var statusMessage: String
    public var isRefreshing: Bool

    public init(
        sharedFolderPath: String = "",
        searchPaths: [String] = [],
        rows: [SettingsModelRowState] = SettingsModelID.allCases.map { SettingsModelRowState(id: $0) },
        statusMessage: String = "",
        isRefreshing: Bool = false
    ) {
        self.sharedFolderPath = sharedFolderPath
        self.searchPaths = searchPaths
        self.rows = rows
        self.statusMessage = statusMessage
        self.isRefreshing = isRefreshing
    }

    public func row(for id: SettingsModelID) -> SettingsModelRowState {
        rows.first { $0.id == id } ?? SettingsModelRowState(id: id)
    }
}

public enum SettingsMicrophoneKeyState: Equatable, Sendable {
    case off
    case checking
    case active
    case conflict(String)
    case problem(String)

    public var showsActions: Bool {
        switch self {
        case .conflict, .problem: return true
        case .off, .checking, .active: return false
        }
    }
}

public struct SettingsVoicePreviewState: Equatable, Sendable {
    public var playingVoice: ReadingVoice?
    public var message: String

    public init(playingVoice: ReadingVoice? = nil, message: String = "") {
        self.playingVoice = playingVoice
        self.message = message
    }
}

public struct SettingsAccessState: Equatable, Sendable {
    public var accessibilityAllowed: Bool
    public var clipboardAllowed: Bool
    public var clipboardSupported: Bool
    public var appBundlePath: String
    public var microphoneMessage: String
    public var isMicrophoneCheckRunning: Bool

    public init(
        accessibilityAllowed: Bool = false,
        clipboardAllowed: Bool = false,
        clipboardSupported: Bool = true,
        appBundlePath: String = "",
        microphoneMessage: String = "",
        isMicrophoneCheckRunning: Bool = false
    ) {
        self.accessibilityAllowed = accessibilityAllowed
        self.clipboardAllowed = clipboardAllowed
        self.clipboardSupported = clipboardSupported
        self.appBundlePath = appBundlePath
        self.microphoneMessage = microphoneMessage
        self.isMicrophoneCheckRunning = isMicrophoneCheckRunning
    }
}

public struct SettingsViewState: Equatable, Sendable {
    public var models: SettingsModelsState
    public var access: SettingsAccessState
    public var microphoneKey: SettingsMicrophoneKeyState
    public var voicePreview: SettingsVoicePreviewState
    public var subtitle: String?
    public var allowModelChanges: Bool

    public init(
        models: SettingsModelsState = SettingsModelsState(),
        access: SettingsAccessState = SettingsAccessState(),
        microphoneKey: SettingsMicrophoneKeyState = .off,
        voicePreview: SettingsVoicePreviewState = SettingsVoicePreviewState(),
        subtitle: String? = nil,
        allowModelChanges: Bool = true
    ) {
        self.models = models
        self.access = access
        self.microphoneKey = microphoneKey
        self.voicePreview = voicePreview
        self.subtitle = subtitle
        self.allowModelChanges = allowModelChanges
    }
}

public enum SettingsChange: Equatable, Sendable {
    case preferences
    case position
    case shortcuts
    case skipList
    case modelFolder
    case searchLocations
}

public enum SettingsModelAction: Equatable, Sendable {
    case setUp(SettingsModelID)
    case pause(SettingsModelID)
    case cancel(SettingsModelID)
    case resume(SettingsModelID)
    case remove(SettingsModelID)
}

public struct SettingsRemovalPrompt: Equatable, Sendable {
    public let title: String
    public let message: String
    public let confirmTitle: String
    public let cancelTitle: String

    public init(title: String, message: String, confirmTitle: String, cancelTitle: String) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.cancelTitle = cancelTitle
    }

    public static func make(for row: SettingsModelRowState) -> SettingsRemovalPrompt {
        let sizeText = row.diskUsageBytes > 0
            ? " (\(SettingsFormatting.bytes(row.diskUsageBytes)))"
            : ""
        let target = row.folderPath.isEmpty
            ? row.id.folderName
            : SettingsFormatting.abbreviatedPath(row.folderPath)
        return SettingsRemovalPrompt(
            title: "Remove \(row.id.displayName)?",
            message: "This deletes \(row.id.displayName)\(sizeText) from \(target). Other models in the shared folder, including Whisper and Kokoro v1.0, are not touched.",
            confirmTitle: "Remove",
            cancelTitle: "Cancel"
        )
    }
}

public struct SettingsCallbacks {
    public var onChange: ((SettingsChange) -> Void)?
    public var onMicrophoneKeyRequested: (() -> Void)?
    public var onOpenMicrophoneKeyHelp: (() -> Void)?
    public var onPreviewVoice: ((ReadingVoice) -> String?)?
    public var onStopVoicePreview: (() -> Void)?
    public var onModelAction: ((SettingsModelAction) -> Void)?
    public var onChooseModelFolder: (() -> Void)?
    public var onAddSearchLocation: (() -> Void)?
    public var onRemoveSearchLocation: ((String) -> Void)?
    public var onRequestAccessibility: (() -> Void)?
    public var onRequestClipboardAccess: (() -> Void)?
    public var onRevealApp: (() -> Void)?
    public var onRunMicrophoneCheck: (() -> Void)?
    public var onCancelMicrophoneCheck: (() -> Void)?
    public var onShortcutChoice: ((Bool) -> Void)?

    public init(
        onChange: ((SettingsChange) -> Void)? = nil,
        onMicrophoneKeyRequested: (() -> Void)? = nil,
        onOpenMicrophoneKeyHelp: (() -> Void)? = nil,
        onPreviewVoice: ((ReadingVoice) -> String?)? = nil,
        onStopVoicePreview: (() -> Void)? = nil,
        onModelAction: ((SettingsModelAction) -> Void)? = nil,
        onChooseModelFolder: (() -> Void)? = nil,
        onAddSearchLocation: (() -> Void)? = nil,
        onRemoveSearchLocation: ((String) -> Void)? = nil,
        onRequestAccessibility: (() -> Void)? = nil,
        onRequestClipboardAccess: (() -> Void)? = nil,
        onRevealApp: (() -> Void)? = nil,
        onRunMicrophoneCheck: (() -> Void)? = nil,
        onCancelMicrophoneCheck: (() -> Void)? = nil,
        onShortcutChoice: ((Bool) -> Void)? = nil
    ) {
        self.onChange = onChange
        self.onMicrophoneKeyRequested = onMicrophoneKeyRequested
        self.onOpenMicrophoneKeyHelp = onOpenMicrophoneKeyHelp
        self.onPreviewVoice = onPreviewVoice
        self.onStopVoicePreview = onStopVoicePreview
        self.onModelAction = onModelAction
        self.onChooseModelFolder = onChooseModelFolder
        self.onAddSearchLocation = onAddSearchLocation
        self.onRemoveSearchLocation = onRemoveSearchLocation
        self.onRequestAccessibility = onRequestAccessibility
        self.onRequestClipboardAccess = onRequestClipboardAccess
        self.onRevealApp = onRevealApp
        self.onRunMicrophoneCheck = onRunMicrophoneCheck
        self.onCancelMicrophoneCheck = onCancelMicrophoneCheck
        self.onShortcutChoice = onShortcutChoice
    }
}

public enum SettingsFormatting {
    public static func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return -1 }
        return min(max(index, 0), count - 1)
    }

    public static func speedLabel(percent: Int) -> String {
        let clamped = min(max(percent, Preferences.readingSpeedRange.lowerBound), Preferences.readingSpeedRange.upperBound)
        return String(format: "%.2f×", Double(clamped) / 100.0)
    }

    public static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, value))
    }

    public static func abbreviatedPath(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    public static func modelStatusText(_ status: SettingsModelStatus) -> String {
        switch status {
        case .missing:
            return "Not set up"
        case .downloading(let received, let expected):
            if expected > 0 {
                let fraction = Double(min(max(received, 0), expected)) / Double(expected)
                let percent = Int((fraction * 100).rounded())
                return "Downloading… \(percent)%"
            }
            return "Downloading…"
        case .verifying:
            return "Verifying files…"
        case .preparing:
            return "Preparing for this Mac…"
        case .ready:
            return "Ready"
        case .failed:
            return "Needs attention"
        }
    }

    public static func modelPreparationExplanation(for id: SettingsModelID) -> String {
        "The first time, macOS optimizes \(id.displayName) for this Mac, which can take a few minutes. It happens again only after a macOS update. You can keep using the other model while this finishes."
    }

    public static func appearanceLabel(_ value: AppearancePreference) -> String {
        switch value {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public static func iconStyleLabel(_ value: IconStyle) -> String {
        switch value {
        case .automatic: return "Automatic"
        case .rosa: return "Red"
        case .azul: return "Blue"
        }
    }

    public static func expansionLabel(_ value: CapsuleExpansion) -> String {
        switch value {
        case .automatic: return "Automatic"
        case .upward: return "Upward"
        case .downward: return "Downward"
        }
    }

    public static func pauseStyleLabel(_ value: ReadingPauseStyle) -> String {
        switch value {
        case .natural: return "Natural"
        case .compressed: return "Compressed"
        }
    }
}

public struct SettingsLabels: Equatable, Sendable {
    public var windowTitle: String
    public var pageTitles: [SettingsPage: String]
    public var sectionAppearance: String
    public var theme: String
    public var appIcon: String
    public var capsuleSize: String
    public var sectionPlacement: String
    public var startingPosition: String
    public var preferredExpansion: String
    public var sectionMemory: String
    public var keepModelsLoaded: String
    public var unloadAfter: String
    public var minutes: String
    public var sectionShowCapsule: String
    public var globalShortcut: String
    public var microphoneKeyTitle: String
    public var tryAgain: String
    public var setupHelp: String
    public var sectionCapsuleFocus: String
    public var modifierForActions: String
    public var restoreDefaults: String
    public var sectionLanguage: String
    public var speechLanguage: String
    public var sectionReading: String
    public var englishVoice: String
    public var spanishVoice: String
    public var voiceLibrary: String
    public var preview: String
    public var stopPreview: String
    public var pauses: String
    public var speed: String
    public var sectionWords: String
    public var replaceWords: String
    public var editReplacements: String
    public var skipText: String
    public var editSkipList: String
    public var sectionSessionLimits: String
    public var maximumReading: String
    public var maximumDictation: String
    public var sectionSpeechSetup: String
    public var sectionManageModels: String
    public var sharedFolder: String
    public var chooseFolder: String
    public var searchLocations: String
    public var addSearchLocation: String
    public var removePath: String
    public var setUp: String
    public var pause: String
    public var cancel: String
    public var resume: String
    public var remove: String
    public var sectionBrowserAccess: String
    public var accessibility: String
    public var allowAccess: String
    public var clipboard: String
    public var setUpClipboard: String
    public var clipboardAllowed: String
    public var showInFinder: String
    public var sectionMicrophone: String
    public var runMicrophoneCheck: String
    public var cancelMicrophoneCheck: String

    public static let english = SettingsLabels(
        windowTitle: "Amapoani Settings",
        pageTitles: [
            .capsule: "Capsule",
            .shortcuts: "Shortcuts",
            .speech: "Speech",
            .models: "Models",
            .access: "Access",
        ],
        sectionAppearance: "Appearance",
        theme: "Theme",
        appIcon: "App icon",
        capsuleSize: "Capsule size",
        sectionPlacement: "Placement",
        startingPosition: "Starting position",
        preferredExpansion: "Preferred expansion",
        sectionMemory: "Memory",
        keepModelsLoaded: "Keep models loaded when the capsule closes",
        unloadAfter: "Unload after",
        minutes: "minutes",
        sectionShowCapsule: "Show Capsule",
        globalShortcut: "Global shortcut",
        microphoneKeyTitle: "Show or hide with the microphone key",
        tryAgain: "Try Again",
        setupHelp: "Setup Help",
        sectionCapsuleFocus: "While the capsule has focus",
        modifierForActions: "Modifier for all actions",
        restoreDefaults: "Restore Defaults",
        sectionLanguage: "Language",
        speechLanguage: "Speech language",
        sectionReading: "Reading",
        englishVoice: "English voice",
        spanishVoice: "Spanish voice",
        voiceLibrary: "Voice samples",
        preview: "Preview",
        stopPreview: "Stop",
        pauses: "Pauses",
        speed: "Speed",
        sectionWords: "Words and symbols",
        replaceWords: "Words to replace when dictating",
        editReplacements: "Edit Replacements…",
        skipText: "Symbols and words to skip when reading",
        editSkipList: "Edit Skip List…",
        sectionSessionLimits: "Session limits",
        maximumReading: "Maximum reading",
        maximumDictation: "Maximum dictation",
        sectionSpeechSetup: "Speech models",
        sectionManageModels: "Folders",
        sharedFolder: "Shared folder",
        chooseFolder: "Choose Folder…",
        searchLocations: "Search locations",
        addSearchLocation: "Add Search Location…",
        removePath: "Remove",
        setUp: "Set Up",
        pause: "Pause",
        cancel: "Cancel",
        resume: "Resume",
        remove: "Remove…",
        sectionBrowserAccess: "Browser access",
        accessibility: "Accessibility",
        allowAccess: "Allow Access…",
        clipboard: "Clipboard",
        setUpClipboard: "Set Up Clipboard Access…",
        clipboardAllowed: "Clipboard access allowed",
        showInFinder: "Show Amapoani in Finder",
        sectionMicrophone: "Microphone",
        runMicrophoneCheck: "Run Microphone Check",
        cancelMicrophoneCheck: "Cancel Check"
    )

    public static let spanishStress = SettingsLabels(
        windowTitle: "Configuración de Amapoani",
        pageTitles: [
            .capsule: "Cápsula",
            .shortcuts: "Atajos",
            .speech: "Voz",
            .models: "Modelos",
            .access: "Permisos",
        ],
        sectionAppearance: "Apariencia general",
        theme: "Tema de la interfaz",
        appIcon: "Icono de la aplicación",
        capsuleSize: "Tamaño de la cápsula",
        sectionPlacement: "Ubicación y expansión",
        startingPosition: "Posición inicial en pantalla",
        preferredExpansion: "Dirección de expansión preferida",
        sectionMemory: "Memoria y descarga automática",
        keepModelsLoaded: "Mantener los modelos cargados al cerrar la cápsula",
        unloadAfter: "Descargar después de",
        minutes: "minutos",
        sectionShowCapsule: "Mostrar la cápsula",
        globalShortcut: "Atajo global del sistema",
        microphoneKeyTitle: "Mostrar u ocultar con la tecla del micrófono",
        tryAgain: "Intentar de nuevo",
        setupHelp: "Ayuda de configuración",
        sectionCapsuleFocus: "Mientras la cápsula tiene el foco",
        modifierForActions: "Tecla modificadora compartida",
        restoreDefaults: "Restaurar valores predeterminados",
        sectionLanguage: "Idioma de voz",
        speechLanguage: "Idioma de lectura y dictado",
        sectionReading: "Lectura en voz alta",
        englishVoice: "Voz en inglés",
        spanishVoice: "Voz en español",
        voiceLibrary: "Muestras de voz",
        preview: "Escuchar",
        stopPreview: "Detener",
        pauses: "Estilo de pausas",
        speed: "Velocidad de lectura",
        sectionWords: "Palabras y símbolos",
        replaceWords: "Palabras que reemplazar al dictar",
        editReplacements: "Editar reemplazos…",
        skipText: "Símbolos y palabras que omitir al leer",
        editSkipList: "Editar lista de omisión…",
        sectionSessionLimits: "Límites de cada sesión",
        maximumReading: "Tiempo máximo de lectura",
        maximumDictation: "Tiempo máximo de dictado",
        sectionSpeechSetup: "Modelos de voz locales",
        sectionManageModels: "Carpetas de modelos compartidos",
        sharedFolder: "Carpeta compartida principal",
        chooseFolder: "Elegir carpeta…",
        searchLocations: "Ubicaciones adicionales de búsqueda",
        addSearchLocation: "Añadir ubicación de búsqueda…",
        removePath: "Quitar",
        setUp: "Configurar",
        pause: "Pausar",
        cancel: "Cancelar",
        resume: "Reanudar",
        remove: "Eliminar…",
        sectionBrowserAccess: "Acceso para navegadores",
        accessibility: "Accesibilidad del sistema",
        allowAccess: "Permitir acceso…",
        clipboard: "Acceso al portapapeles",
        setUpClipboard: "Configurar acceso al portapapeles…",
        clipboardAllowed: "Acceso al portapapeles permitido",
        showInFinder: "Mostrar Amapoani en el Finder",
        sectionMicrophone: "Comprobación del micrófono",
        runMicrophoneCheck: "Probar micrófono ahora",
        cancelMicrophoneCheck: "Cancelar prueba"
    )
}
