import SkaldCore

/// What the panel offers when it opens: the engines both the frontmost app and the captured field's app allow.
struct PanelPolicy: Equatable {
    let apps: PanelApps
    let picker: [EngineKind]
    let defaultEngine: EngineKind
    let keptApp: String?

    static func make(frontmost: String?, capture: SelectionCapture?, router: EngineRouter) -> PanelPolicy {
        let apps = PanelApps(frontmost: frontmost, captured: capture?.field.app)
        let governing = router.panelApp(apps)
        return PanelPolicy(
            apps: apps,
            picker: router.pickerEngines(app: governing),
            defaultEngine: router.panelDefault(app: governing),
            keptApp: router.isKeptOnThisMac(governing) ? governing : nil
        )
    }
}
