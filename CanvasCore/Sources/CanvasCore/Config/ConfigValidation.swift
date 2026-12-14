import CoreGraphics
import Foundation

extension AppConfig {
    /// Clamps values into workable ranges and reports anything that had to be fixed.
    public func validated() -> (AppConfig, [ConfigIssue]) {
        var c = self
        var issues: [ConfigIssue] = []

        func clampValue<T: Comparable>(_ value: inout T, _ range: ClosedRange<T>, _ name: String) {
            if value < range.lowerBound || value > range.upperBound {
                issues.append(ConfigIssue(severity: .warning,
                                          message: "\(name) = \(value) is out of range \(range.lowerBound)…\(range.upperBound); using \(Swift.min(Swift.max(value, range.lowerBound), range.upperBound))"))
                value = Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
            }
        }
        func checkColor(_ value: String, _ name: String, allow: Set<String> = []) {
            if !allow.contains(value), RGBA(hex: value) == nil {
                issues.append(ConfigIssue(severity: .warning, message: "\(name) = \"\(value)\" is not a color like \"#RRGGBB\" or \"#RRGGBBAA\""))
            }
        }
        func checkThemed(_ value: ThemedColor, _ name: String) {
            checkColor(value.light, "\(name).light")
            checkColor(value.dark, "\(name).dark")
        }

        checkColor(c.appearance.accentColor, "appearance.accentColor", allow: ["system"])
        checkThemed(c.appearance.canvasBackground, "appearance.canvasBackground")
        clampValue(&c.appearance.floatingPanelCornerRadius, 0 ... 40, "appearance.floatingPanelCornerRadius")

        clampValue(&c.grid.size, 4 ... 400, "grid.size")
        clampValue(&c.browser.pageTextLimit, 1000 ... 200_000, "browser.pageTextLimit")
        clampValue(&c.browser.historyLimit, 100 ... 100_000, "browser.historyLimit")
        clampValue(&c.passwords.stayUnlockedSeconds, 0 ... 3600, "passwords.stayUnlockedSeconds")
        clampValue(&c.grid.minScreenSpacing, 4 ... 200, "grid.minScreenSpacing")
        clampValue(&c.grid.dotSize, 0.5 ... 10, "grid.dotSize")
        checkThemed(c.grid.color, "grid.color")

        clampValue(&c.tabs.minWidth, 120 ... 4000, "tabs.minWidth")
        clampValue(&c.tabs.minHeight, 80 ... 4000, "tabs.minHeight")
        clampValue(&c.tabs.defaultWidth, c.tabs.minWidth ... 8000, "tabs.defaultWidth")
        clampValue(&c.tabs.defaultHeight, c.tabs.minHeight ... 8000, "tabs.defaultHeight")
        clampValue(&c.tabs.cornerRadius, 0 ... 64, "tabs.cornerRadius")
        clampValue(&c.tabs.headerHeight, 24 ... 80, "tabs.headerHeight")
        clampValue(&c.tabs.shadowOpacity, 0 ... 1, "tabs.shadowOpacity")
        clampValue(&c.tabs.titleFontSize, 8 ... 32, "tabs.titleFontSize")
        clampValue(&c.focusMode.peekSeconds, 0 ... 10, "focusMode.peekSeconds")
        clampValue(&c.focusMode.animationDuration, 0 ... 3, "focusMode.animationDuration")
        clampValue(&c.groups.padding, 0 ... 1000, "groups.padding")
        clampValue(&c.groups.cornerRadius, 0 ... 500, "groups.cornerRadius")
        clampValue(&c.groups.fillOpacity, 0 ... 1, "groups.fillOpacity")
        clampValue(&c.groups.borderOpacity, 0 ... 1, "groups.borderOpacity")
        clampValue(&c.groups.borderWidth, 0 ... 20, "groups.borderWidth")
        clampValue(&c.groups.titleFontSize, 6 ... 48, "groups.titleFontSize")
        if c.groups.defaultColor != "auto", c.groups.defaultColor != "none" { checkColor(c.groups.defaultColor, "groups.defaultColor") }
        clampValue(&c.tabs.lazyLoadMargin, 0 ... 10000, "tabs.lazyLoadMargin")
        clampValue(&c.tabs.lazyLoadMinZoom, 0 ... 2, "tabs.lazyLoadMinZoom")
        clampValue(&c.tabs.loadsPerFrame, 1 ... 100, "tabs.loadsPerFrame")
        clampValue(&c.tabs.maxLiveTabs, 0 ... 10000, "tabs.maxLiveTabs")
        clampValue(&c.tabs.hibernateAfterSeconds, 0 ... 86400, "tabs.hibernateAfterSeconds")
        clampValue(&c.tabs.defaultPageZoom, 0.25 ... 5, "tabs.defaultPageZoom")
        clampValue(&c.tabs.snapshotBelowZoom, 0 ... 2, "tabs.snapshotBelowZoom")

        clampValue(&c.edges.width, 0 ... 40, "edges.width")
        clampValue(&c.edges.minScreenWidth, 0 ... 10, "edges.minScreenWidth")
        clampValue(&c.edges.treeColorOpacity, 0 ... 1, "edges.treeColorOpacity")
        clampValue(&c.edges.cornerRadius, 0 ... 400, "edges.cornerRadius")
        checkThemed(c.edges.color, "edges.color")
        for (i, color) in c.edges.treePalette.enumerated() { checkColor(color, "edges.treePalette[\(i)]") }
        if c.edges.treePalette.isEmpty { c.edges.treePalette = AppConfig.default.edges.treePalette }

        clampValue(&c.layout.siblingGap, 0 ... 5000, "layout.siblingGap")
        clampValue(&c.layout.levelGap, 0 ... 5000, "layout.levelGap")
        clampValue(&c.layout.treeGap, 0 ... 10000, "layout.treeGap")
        clampValue(&c.layout.animationDuration, 0 ... 5, "layout.animationDuration")
        clampValue(&c.spawn.animationDuration, 0 ... 5, "spawn.animationDuration")

        clampValue(&c.camera.minZoom, Camera.minZoom ... 1, "camera.minZoom")
        clampValue(&c.camera.maxZoom, 1 ... Camera.maxZoom, "camera.maxZoom")
        clampValue(&c.camera.zoomStep, 1.01 ... 4, "camera.zoomStep")
        clampValue(&c.camera.pinchSensitivity, 0.1 ... 5, "camera.pinchSensitivity")
        clampValue(&c.camera.scrollZoomSensitivity, 0.1 ... 5, "camera.scrollZoomSensitivity")
        clampValue(&c.camera.panCanvasBelowZoom, 0 ... Camera.maxZoom, "camera.panCanvasBelowZoom")
        clampValue(&c.camera.flyDuration, 0 ... 5, "camera.flyDuration")
        clampValue(&c.camera.focusPadding, 0 ... 500, "camera.focusPadding")
        clampValue(&c.camera.focusMaxZoom, c.camera.minZoom ... c.camera.maxZoom, "camera.focusMaxZoom")
        clampValue(&c.camera.fitPadding, 0 ... 1000, "camera.fitPadding")

        clampValue(&c.snapping.threshold, 0 ... 50, "snapping.threshold")
        checkColor(c.snapping.guideColor, "snapping.guideColor")

        clampValue(&c.minimap.width, 80 ... 800, "minimap.width")
        clampValue(&c.minimap.height, 60 ... 800, "minimap.height")
        clampValue(&c.minimap.opacity, 0.1 ... 1, "minimap.opacity")

        clampValue(&c.drawing.strokeWidth, 0.25 ... 40, "drawing.strokeWidth")
        clampValue(&c.drawing.sloppiness, 0 ... 2, "drawing.sloppiness")
        clampValue(&c.drawing.fontSize, 6 ... 400, "drawing.fontSize")
        clampValue(&c.drawing.opacity, 0.05 ... 1, "drawing.opacity")
        clampValue(&c.drawing.attachDistance, 0 ... 2000, "drawing.attachDistance")
        checkColor(c.drawing.strokeColor, "drawing.strokeColor", allow: ["ink"])
        checkColor(c.drawing.fillColor, "drawing.fillColor", allow: ["none"])
        checkThemed(c.drawing.ink, "drawing.ink")
        for (i, color) in c.drawing.strokePalette.enumerated() { checkColor(color, "drawing.strokePalette[\(i)]", allow: ["ink"]) }
        for (i, color) in c.drawing.fillPalette.enumerated() { checkColor(color, "drawing.fillPalette[\(i)]", allow: ["none"]) }

        clampValue(&c.persistence.autosaveDelay, 0.05 ... 30, "persistence.autosaveDelay")
        clampValue(&c.persistence.backupInterval, 10 ... 86400, "persistence.backupInterval")
        clampValue(&c.persistence.keepRecentBackups, 1 ... 500, "persistence.keepRecentBackups")
        clampValue(&c.persistence.keepDailyBackups, 0 ... 365, "persistence.keepDailyBackups")
        clampValue(&c.persistence.rememberClosedTabs, 0 ... 1000, "persistence.rememberClosedTabs")

        if !c.browser.searchEngine.contains("%s") {
            issues.append(ConfigIssue(severity: .warning, message: "browser.searchEngine has no %s placeholder; searches will not include your terms"))
        }
        if !c.browser.newTabURL.isEmpty, URL(string: c.browser.newTabURL)?.scheme == nil {
            issues.append(ConfigIssue(severity: .warning, message: "browser.newTabURL \"\(c.browser.newTabURL)\" is not a full URL (e.g. https://…)"))
        }

        for (group, bindings) in [("tools", c.keyboard.tools), ("canvas", c.keyboard.canvas), ("menu", c.keyboard.menu)] {
            for (name, value) in bindings.sorted(by: { $0.key < $1.key })
            where KeyStroke.list(value).count != value.split(separator: " ").count {
                issues.append(ConfigIssue(severity: .warning, message: "keyboard.\(group).\(name) = \"\(value)\" is not a shortcut like \"cmd+shift+k\""))
            }
        }
        let menuStrokes = c.keyboard.menu.compactMap { name, value in KeyStroke.list(value).first.map { ($0, name) } }
        // Find Next / Previous may share a key with Group / Ungroup: they only take it while the
        // find bar is open (⌘G groups otherwise).
        let findCommands: Set<String> = ["findNext", "findPrevious"], sharesWithFind: Set<String> = ["group", "ungroup"]
        let duplicates = Dictionary(grouping: menuStrokes, by: \.0).filter { entry in
            let names = entry.value.map(\.1)
            let finds = names.filter(findCommands.contains), others = names.filter { !findCommands.contains($0) }
            let allowed = finds.count == 1 && others.count == 1 && sharesWithFind.contains(others[0])
            return names.count > 1 && !allowed
        }
        for (stroke, entries) in duplicates.sorted(by: { $0.key.description < $1.key.description }) {
            issues.append(ConfigIssue(severity: .warning,
                                      message: "\(stroke) is bound to several menu commands: \(entries.map(\.1).sorted().joined(separator: ", "))"))
        }

        return (c, issues)
    }
}
