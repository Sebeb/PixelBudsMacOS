import HeadphoneCore

struct FeaturePresentationGroup: Identifiable {
    let id: String
    let title: String
    var features: [FeatureDescriptor]
}

enum FeaturePresentation {
    static func groups(_ features: [FeatureDescriptor], audio: Bool) -> [FeaturePresentationGroup] {
        let audioIDs = [CommonFeature.equalizer, CommonFeature.balance, CommonFeature.volumeEQ, CommonFeature.hearingNotifications]
        var groups: [FeaturePresentationGroup] = []
        for feature in features where feature.editor != .action {
            let isAudio = feature.section.map { $0 == .audio }
                ?? (feature.editor == .equalizer || feature.groupID == CommonFeature.equalizer || audioIDs.contains(feature.id))
            guard isAudio == audio else { continue }
            guard feature.access != .readOnly || (isAudio && (feature.editor == .equalizer || feature.groupID == CommonFeature.equalizer)) else { continue }
            let id = feature.groupID ?? feature.id
            if let index = groups.firstIndex(where: { $0.id == id }) {
                groups[index].features.append(feature)
            } else {
                groups.append(.init(id: id, title: id == CommonFeature.equalizer ? "Equalizer" : feature.name, features: [feature]))
            }
        }
        for index in groups.indices {
            groups[index].features.sort { lhs, rhs in
                rank(lhs) < rank(rhs)
            }
        }
        return groups
    }
    private static func rank(_ feature: FeatureDescriptor) -> Int {
        if !feature.choices.isEmpty { return 0 }
        if feature.editor == .equalizer { return 1 }
        return 2
    }
}

enum EqualizerPresentation {
    static func preset(_ value: FeatureValue?, choices: [ChoiceDescriptor]) -> String {
        if case .choice(let id) = value, choices.contains(where: { $0.id == id }) { return id }
        return ""
    }
}
