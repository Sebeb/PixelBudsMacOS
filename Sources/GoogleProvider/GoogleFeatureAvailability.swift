import HeadphoneCore

enum GoogleFeatureAvailability {
    static func blockingReason(for id: String, features: [FeatureState]) -> String? {
        guard id == CommonFeature.gestures || id == CommonFeature.noiseCycle else { return nil }
        guard features.first(where: { $0.id == CommonFeature.touchControls })?.value == .boolean(true) else {
            return "Enable touch controls to configure hold gestures."
        }
        if id == CommonFeature.noiseCycle {
            guard case .assignments(let actions) = features.first(where: { $0.id == CommonFeature.gestures })?.value,
                  actions.values.contains("noiseControl") else {
                return "Assign Noise Control to a hold gesture to configure its cycle."
            }
        }
        return nil
    }
    static func apply(to snapshot: inout DeviceSnapshot) {
        for index in snapshot.features.indices where [CommonFeature.gestures, CommonFeature.noiseCycle].contains(snapshot.features[index].id) {
            let reason = blockingReason(for: snapshot.features[index].id, features: snapshot.features)
            snapshot.features[index].availability = reason.map { .blocked(reason: $0) }
                ?? (snapshot.features[index].value == nil ? .loading : .ready)
        }
    }
}
