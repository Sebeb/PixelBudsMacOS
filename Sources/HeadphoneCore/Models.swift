import Foundation

public enum Verification: String, Codable, Sendable, CaseIterable {
    case verified, experimental, untested, unsupported
}

public enum FeatureEditor: String, Codable, Sendable, CaseIterable {
    case toggle, number, choice, multipleChoice, equalizer, assignments, action, text
}

public enum FeatureAccess: String, Codable, Sendable, CaseIterable {
    case readOnly, writeOnly, readWrite
}

public enum ComponentRole: String, Codable, Sendable, CaseIterable {
    case left, right, caseUnit, headset, other
}

public enum Placement: String, Codable, Sendable, CaseIterable {
    case docked, undocked, unknown
}

public enum StateSource: String, Codable, Sendable, CaseIterable {
    case device, command, cache
}

public enum InputPhase: String, Codable, Sendable, CaseIterable {
    case preparation, activation, release, cancel
}

public enum HostActionKind: String, Codable, Sendable, CaseIterable {
    case disabled, launchApplication, startListening, keyboardShortcut
}

public struct DeviceIdentity: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var manufacturerID: String?
    public var productID: String?
    public var serviceIDs: [String]
    public init(id: String, name: String, manufacturerID: String? = nil, productID: String? = nil, serviceIDs: [String] = []) {
        self.id = id
        self.name = name
        self.manufacturerID = manufacturerID
        self.productID = productID
        self.serviceIDs = serviceIDs
    }
}

public struct ArtworkReference: Codable, Equatable, Sendable {
    public var path: String
    public var isTemplate: Bool
    public var accessibilityLabel: String
    public init(path: String, isTemplate: Bool = false, accessibilityLabel: String) {
        self.path = path
        self.isTemplate = isTemplate
        self.accessibilityLabel = accessibilityLabel
    }
}

public struct ComponentDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var role: ComponentRole
    public var name: String
    public var menuBarArtwork: ArtworkReference?
    public var popupArtwork: ArtworkReference?
    public init(id: String, role: ComponentRole, name: String, menuBarArtwork: ArtworkReference? = nil, popupArtwork: ArtworkReference? = nil) {
        self.id = id
        self.role = role
        self.name = name
        self.menuBarArtwork = menuBarArtwork
        self.popupArtwork = popupArtwork
    }
}

public struct ComponentState: Codable, Equatable, Sendable {
    public var id: String
    public var batteryPercent: Int?
    public var charging: Bool?
    public var wearing: Bool?
    public var placement: Placement
    public var firmware: String?
    public var serial: String?
    public init(id: String, batteryPercent: Int? = nil, charging: Bool? = nil, wearing: Bool? = nil, placement: Placement = .unknown, firmware: String? = nil, serial: String? = nil) {
        self.id = id
        self.batteryPercent = batteryPercent
        self.charging = charging
        self.wearing = wearing
        self.placement = placement
        self.firmware = firmware
        self.serial = serial
    }
}

public struct ChoiceDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct NumericRange: Codable, Equatable, Sendable {
    public var minimum: Double
    public var maximum: Double
    public var step: Double
    public var unit: String?
    public init(minimum: Double, maximum: Double, step: Double, unit: String? = nil) {
        self.minimum = minimum
        self.maximum = maximum
        self.step = step
        self.unit = unit
    }
}

public struct NoiseModeDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var level: NumericRange?
    public init(id: String, name: String, category: String, level: NumericRange? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.level = level
    }
}

public struct EQBandDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var frequencyHz: Double?
    public var gain: NumericRange
    public var summary: String?
    public init(id: String, name: String, frequencyHz: Double? = nil, gain: NumericRange, summary: String? = nil) {
        self.id = id
        self.name = name
        self.frequencyHz = frequencyHz
        self.gain = gain
        self.summary = summary
    }
}

public struct GestureDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var componentID: String?
    public var actions: [ChoiceDescriptor]
    public init(id: String, name: String, componentID: String? = nil, actions: [ChoiceDescriptor] = []) {
        self.id = id
        self.name = name
        self.componentID = componentID
        self.actions = actions
    }
}

public struct InputDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var phases: [InputPhase]
    public var verification: Verification
    public var prerequisites: [String]
    public init(id: String, name: String, phases: [InputPhase], verification: Verification, prerequisites: [String] = []) {
        self.id = id
        self.name = name
        self.phases = phases
        self.verification = verification
        self.prerequisites = prerequisites
    }
}

/// Optional presentation hints do not change device capabilities or command semantics.
public enum FeatureSection: String, Codable, Sendable {
    case controls, audio
}

public struct FeatureDescriptor: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var verification: Verification
    public var access: FeatureAccess
    public var editor: FeatureEditor
    public var choices: [ChoiceDescriptor]
    public var range: NumericRange?
    public var noiseModes: [NoiseModeDescriptor]
    public var eqBands: [EQBandDescriptor]
    public var gestures: [GestureDescriptor]
    public var componentIDs: [String]
    public var minimumSelections: Int?
    public var requiresFeatures: [String]
    public var section: FeatureSection?
    public var groupID: String?
    public var summary: String?
    public init(id: String, name: String, verification: Verification, access: FeatureAccess, editor: FeatureEditor, choices: [ChoiceDescriptor] = [], range: NumericRange? = nil, noiseModes: [NoiseModeDescriptor] = [], eqBands: [EQBandDescriptor] = [], gestures: [GestureDescriptor] = [], componentIDs: [String] = [], minimumSelections: Int? = nil, requiresFeatures: [String] = [], section: FeatureSection? = nil, groupID: String? = nil, summary: String? = nil) {
        self.id = id
        self.name = name
        self.verification = verification
        self.access = access
        self.editor = editor
        self.choices = choices
        self.range = range
        self.noiseModes = noiseModes
        self.eqBands = eqBands
        self.gestures = gestures
        self.componentIDs = componentIDs
        self.minimumSelections = minimumSelections
        self.requiresFeatures = requiresFeatures
        self.section = section
        self.groupID = groupID
        self.summary = summary
    }
    private enum CodingKeys: String, CodingKey { case id, name, verification, access, editor, choices, range, noiseModes, eqBands, gestures, componentIDs, minimumSelections, requiresFeatures, section, groupID, summary }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        verification = try fields.decode(Verification.self, forKey: .verification)
        access = try fields.decode(FeatureAccess.self, forKey: .access)
        editor = try fields.decode(FeatureEditor.self, forKey: .editor)
        choices = try fields.decodeIfPresent([ChoiceDescriptor].self, forKey: .choices) ?? []
        range = try fields.decodeIfPresent(NumericRange.self, forKey: .range)
        noiseModes = try fields.decodeIfPresent([NoiseModeDescriptor].self, forKey: .noiseModes) ?? []
        eqBands = try fields.decodeIfPresent([EQBandDescriptor].self, forKey: .eqBands) ?? []
        gestures = try fields.decodeIfPresent([GestureDescriptor].self, forKey: .gestures) ?? []
        componentIDs = try fields.decodeIfPresent([String].self, forKey: .componentIDs) ?? []
        minimumSelections = try fields.decodeIfPresent(Int.self, forKey: .minimumSelections)
        requiresFeatures = try fields.decodeIfPresent([String].self, forKey: .requiresFeatures) ?? []
        // A newer optional section must not make an otherwise supported feature unusable.
        section = (try fields.decodeIfPresent(String.self, forKey: .section)).flatMap(FeatureSection.init(rawValue:))
        groupID = try fields.decodeIfPresent(String.self, forKey: .groupID)
        summary = try fields.decodeIfPresent(String.self, forKey: .summary)
    }
}

public struct ComponentArtwork: Codable, Equatable, Sendable {
    public var id: String
    public var menuBarArtwork: ArtworkReference?
    public var popupArtwork: ArtworkReference?
    public init(id: String, menuBarArtwork: ArtworkReference? = nil, popupArtwork: ArtworkReference? = nil) {
        self.id = id; self.menuBarArtwork = menuBarArtwork; self.popupArtwork = popupArtwork
    }
}

/// Visual alternatives cannot change topology, identity, or feature support.
public struct ArtworkVariant: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var menuBarArtwork: ArtworkReference?
    public var popupArtwork: ArtworkReference?
    public var components: [ComponentArtwork]
    public init(id: String, name: String, menuBarArtwork: ArtworkReference? = nil,
                popupArtwork: ArtworkReference? = nil, components: [ComponentArtwork] = []) {
        self.id = id; self.name = name; self.menuBarArtwork = menuBarArtwork
        self.popupArtwork = popupArtwork; self.components = components
    }
}

public struct ModelProfile: Codable, Equatable, Sendable {
    public var id: String
    public var manufacturer: String
    public var name: String
    public var firmwareRange: String?
    public var verification: Verification
    public var components: [ComponentDescriptor]
    public var features: [FeatureDescriptor]
    public var inputs: [InputDescriptor]
    public var menuBarArtwork: ArtworkReference?
    public var popupArtwork: ArtworkReference?
    public var artworkVariants: [ArtworkVariant]
    public init(id: String, manufacturer: String, name: String, firmwareRange: String? = nil, verification: Verification, components: [ComponentDescriptor], features: [FeatureDescriptor], inputs: [InputDescriptor] = [], menuBarArtwork: ArtworkReference? = nil, popupArtwork: ArtworkReference? = nil, artworkVariants: [ArtworkVariant] = []) {
        self.id = id
        self.manufacturer = manufacturer
        self.name = name
        self.firmwareRange = firmwareRange
        self.verification = verification
        self.components = components
        self.features = features
        self.inputs = inputs
        self.menuBarArtwork = menuBarArtwork
        self.popupArtwork = popupArtwork
        self.artworkVariants = artworkVariants
    }
    private enum CodingKeys: String, CodingKey { case id, manufacturer, name, firmwareRange, verification, components, features, inputs, menuBarArtwork, popupArtwork, artworkVariants }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        manufacturer = try fields.decode(String.self, forKey: .manufacturer)
        name = try fields.decode(String.self, forKey: .name)
        firmwareRange = try fields.decodeIfPresent(String.self, forKey: .firmwareRange)
        verification = try fields.decode(Verification.self, forKey: .verification)
        components = try fields.decode([ComponentDescriptor].self, forKey: .components)
        features = try fields.decode([FeatureDescriptor].self, forKey: .features)
        inputs = try fields.decodeIfPresent([InputDescriptor].self, forKey: .inputs) ?? []
        menuBarArtwork = try fields.decodeIfPresent(ArtworkReference.self, forKey: .menuBarArtwork)
        popupArtwork = try fields.decodeIfPresent(ArtworkReference.self, forKey: .popupArtwork)
        artworkVariants = try fields.decodeIfPresent([ArtworkVariant].self, forKey: .artworkVariants) ?? []
    }
}

public struct SessionContext: Codable, Equatable, Sendable {
    public var instanceID: UUID
    public var sessionID: UUID
    public var deviceID: String
    public init(instanceID: UUID, sessionID: UUID, deviceID: String) {
        self.instanceID = instanceID
        self.sessionID = sessionID
        self.deviceID = deviceID
    }
}

public enum Availability: Codable, Equatable, Sendable {
    case loading, ready, blocked(reason: String), failed(reason: String)
}

/// Common semantic values, not a mirror of any manufacturer's wire fields.
public enum FeatureValue: Codable, Equatable, Sendable {
    case boolean(Bool), number(Double), choice(String), choices([String])
    case equalizer([String: Double]), assignments([String: String]), text(String)
}

public enum CommonFeature {
    public static let noiseControl = "common.noiseControl"
    public static let noiseCycle = "common.noiseCycle"
    public static let equalizer = "common.equalizer"
    public static let balance = "common.balance"
    public static let mono = "common.mono"
    public static let conversationDetection = "common.conversationDetection"
    public static let wearingDetection = "common.wearingDetection"
    public static let multipoint = "common.multipoint"
    public static let gestures = "common.gestures"
    public static let find = "common.find"
    public static let touchControls = "common.touchControls"
    public static let volumeEQ = "common.volumeEQ"
    public static let hearingNotifications = "common.hearingNotifications"
}

public struct FeatureState: Codable, Equatable, Sendable {
    public var id: String
    public var value: FeatureValue?
    public var availability: Availability
    public var source: StateSource
    public var revision: UInt64
    public var observedAt: Date?
    public init(id: String, value: FeatureValue? = nil, availability: Availability = .loading, source: StateSource = .device, revision: UInt64 = 0, observedAt: Date? = nil) {
        self.id = id
        self.value = value
        self.availability = availability
        self.source = source
        self.revision = revision
        self.observedAt = observedAt
    }
}

public struct DeviceSnapshot: Codable, Equatable, Sendable {
    public var context: SessionContext
    public var profile: ModelProfile
    public var revision: UInt64
    public var components: [ComponentState]
    public var artworkVariantID: String?
    public var features: [FeatureState]
    public init(context: SessionContext, profile: ModelProfile, revision: UInt64, components: [ComponentState] = [], features: [FeatureState] = [], artworkVariantID: String? = nil) {
        self.context = context
        self.profile = profile
        self.revision = revision
        self.components = components
        self.features = features
        self.artworkVariantID = artworkVariantID
    }
}

public struct AssistantInput: Codable, Equatable, Sendable {
    public var context: SessionContext
    public var inputID: String
    public var interactionID: String
    public var phase: InputPhase
    public var sequence: UInt64
    public var timestamp: Date
    public init(context: SessionContext, inputID: String, interactionID: String, phase: InputPhase, sequence: UInt64, timestamp: Date) {
        self.context = context
        self.inputID = inputID
        self.interactionID = interactionID
        self.phase = phase
        self.sequence = sequence
        self.timestamp = timestamp
    }
}

public struct HostActionMapping: Codable, Equatable, Sendable {
    public var deviceID: String
    public var inputID: String
    public var action: HostActionKind
    public var targetID: String?
    public init(deviceID: String, inputID: String, action: HostActionKind, targetID: String? = nil) {
        self.deviceID = deviceID
        self.inputID = inputID
        self.action = action
        self.targetID = targetID
    }
}

