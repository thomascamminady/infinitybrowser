import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct ConfigLoadingTests {
    @Test func emptyFileGivesDefaults() {
        let result = ConfigLoader.load("")
        #expect(result.config == .default)
        #expect(result.issues.isEmpty)
        #expect(ConfigLoader.load("  // nothing here\n").config == .default)
        #expect(ConfigLoader.load("{}").config == .default)
    }

    @Test func partialFilesOverrideOnlyWhatTheySay() {
        let result = ConfigLoader.load(#"{ "grid": { "size": 32 }, "edges": { "style": "elbow" } }"#)
        #expect(result.issues.isEmpty)
        var expected = AppConfig.default
        expected.grid.size = 32
        expected.edges.style = .elbow
        #expect(result.config == expected)
    }

    @Test func keyboardMapsMergeKeyByKey() {
        let result = ConfigLoader.load(#"{ "keyboard": { "menu": { "tidyUp": "cmd+shift+l" } } }"#)
        #expect(result.config.keyboard.menu["tidyUp"] == "cmd+shift+l")
        #expect(result.config.keyboard.menu["newTab"] == "cmd+t")
    }

    @Test func commentsAndTrailingCommasAreAllowed() {
        let text = """
        {
          // a line comment
          "grid": { "size": 30, /* inline */ "style": "lines", },
          "browser": { "searchEngine": "https://example.com/?q=%s" }, // url with // inside a string
        }
        """
        let result = ConfigLoader.load(text)
        #expect(result.issues.isEmpty, "\(result.issues)")
        #expect(result.config.grid.size == 30)
        #expect(result.config.grid.style == .lines)
        #expect(result.config.browser.searchEngine == "https://example.com/?q=%s")
    }

    @Test func stringsWithCommentMarkersAndEscapesSurvive() {
        let stripped = JSONC.strip(#"{"a": "x // y /* z */ \"q\", }", "b": [1, 2,],}"#)
        let object = try? JSONSerialization.jsonObject(with: Data(stripped.utf8)) as? [String: Any]
        #expect(object?["a"] as? String == #"x // y /* z */ "q", }"#)
        #expect((object?["b"] as? [Int]) == [1, 2])
    }

    @Test func invalidJSONKeepsDefaultsAndPointsAtTheLine() {
        let result = ConfigLoader.load("{\n  \"grid\": {\n    \"size\": 30\n    \"style\": \"lines\"\n  }\n}")
        #expect(result.hasErrors)
        #expect(result.config == .default)
        #expect(result.issues.first?.message.contains("line") == true)
    }

    @Test func removingAKeyRestoresItsDefault() {
        let edited = ConfigLoader.load(#"{ "grid": { "size": 40 } }"#)
        #expect(edited.config.grid.size == 40)
        let removed = ConfigLoader.load("{ }", fallback: edited.config)
        #expect(removed.config.grid.size == AppConfig.default.grid.size)
        #expect(ConfigLoader.load("  // nothing here\n", fallback: edited.config).config == .default)
    }

    @Test func invalidJSONKeepsTheLastGoodConfig() {
        var good = AppConfig.default
        good.grid.size = 50
        let result = ConfigLoader.load("{ nope", fallback: good)
        #expect(result.config.grid.size == 50)
    }

    @Test func wrongTypesAreReportedWithTheirPath() {
        let result = ConfigLoader.load(#"{ "grid": { "size": "big" } }"#)
        #expect(result.hasErrors)
        #expect(result.issues.first?.message.contains("grid.size") == true)
    }

    @Test func unknownEnumValuesAreErrors() {
        let result = ConfigLoader.load(#"{ "edges": { "style": "wiggly" } }"#)
        #expect(result.hasErrors)
        #expect(result.issues.first?.message.contains("edges.style") == true)
    }

    @Test func unknownKeysWarnWithSuggestions() {
        let result = ConfigLoader.load(#"{ "grid": { "szie": 30 }, "minimapp": {} }"#)
        #expect(!result.hasErrors)
        let messages = result.issues.map(\.message)
        #expect(messages.contains { $0.contains("grid.szie") && $0.contains("\"size\"") })
        #expect(messages.contains { $0.contains("minimapp") && $0.contains("\"minimap\"") })
    }

    @Test func outOfRangeValuesAreClamped() {
        let result = ConfigLoader.load(#"{ "camera": { "maxZoom": 1000, "minZoom": -1 }, "tabs": { "minWidth": 1 } }"#)
        #expect(!result.hasErrors)
        #expect(result.config.camera.maxZoom == Camera.maxZoom)
        #expect(result.config.camera.minZoom == Camera.minZoom)
        #expect(result.config.tabs.minWidth == 120)
        #expect(result.issues.count == 3)
    }

    @Test func badColorsAndShortcutsWarn() {
        let result = ConfigLoader.load(#"""
        { "snapping": { "guideColor": "pink" },
          "keyboard": { "menu": { "tidyUp": "hyper+l", "newTab": "cmd+k" } },
          "browser": { "searchEngine": "https://example.com" } }
        """#)
        let messages = result.issues.map(\.message).joined(separator: "\n")
        #expect(messages.contains("snapping.guideColor"))
        #expect(messages.contains("keyboard.menu.tidyUp"))
        #expect(messages.contains("⌘K is bound to several menu commands"))
        #expect(messages.contains("%s"))
    }

    @Test func themedColorsAcceptOneOrTwoValues() {
        let result = ConfigLoader.load(##"{ "appearance": { "canvasBackground": "#101010" }, "grid": { "color": { "light": "#000", "dark": "#fff" } } }"##)
        #expect(result.issues.isEmpty, "\(result.issues)")
        #expect(result.config.appearance.canvasBackground == ThemedColor("#101010"))
        #expect(result.config.grid.color == ThemedColor(light: "#000", dark: "#fff"))
    }

    @Test func defaultsAreValid() {
        let (validated, issues) = AppConfig.default.validated()
        #expect(issues.isEmpty, "\(issues)")
        #expect(validated == .default)
    }
}

@Suite struct ConfigTemplateTests {
    @Test func templateParsesBackToTheDefaults() {
        let text = ConfigTemplate.render()
        let result = ConfigLoader.load(text)
        #expect(result.issues.isEmpty, "\(result.issues)")
        #expect(result.config == .default)
    }

    @Test func everySettingIsDocumented() throws {
        let object = try ConfigLoader.jsonObject(of: .default)
        var missing: [String] = []
        for (section, value) in object {
            #expect(ConfigTemplate.sectionDocs[section] != nil, "section \(section) has no description")
            for key in (value as? [String: Any] ?? [:]).keys where ConfigTemplate.docs["\(section).\(key)"] == nil {
                missing.append("\(section).\(key)")
            }
        }
        #expect(missing.isEmpty, "undocumented: \(missing.sorted())")
    }

    @Test func templateMentionsEverySetting() throws {
        let text = ConfigTemplate.render()
        let object = try ConfigLoader.jsonObject(of: .default)
        for (section, value) in object {
            #expect(text.contains("\"\(section)\": {"))
            for key in (value as? [String: Any] ?? [:]).keys { #expect(text.contains("\"\(key)\":"), "\(section).\(key)") }
        }
    }

    @Test func templateRoundTripsCustomValues() {
        var config = AppConfig.default
        config.layout.mode = .radial
        config.edges.treePalette = ["#000000"]
        config.keyboard.tools["pen"] = "b"
        #expect(ConfigLoader.load(ConfigTemplate.render(config)).config == config)
    }
}

@Suite struct KeyStrokeTests {
    @Test(arguments: [
        ("cmd+t", "⌘T"), ("cmd+shift+]", "⇧⌘]"), ("opt+left", "⌥←"), ("ctrl+alt+cmd+k", "⌃⌥⌘K"),
        ("cmd+return", "⌘↩"), ("q", "Q"), ("cmd++", "⌘+"), ("Command+Shift+K", "⇧⌘K"), ("cmd+esc", "⌘⎋"),
    ])
    func parses(text: String, display: String) {
        #expect(KeyStroke(text)?.description == display)
    }

    @Test(arguments: ["", "hyper+k", "cmd+", "cmd+foo", "cmd+shift"])
    func rejects(text: String) {
        #expect(KeyStroke(text) == nil)
    }

    @Test func matchesEvents() {
        let stroke = KeyStroke("shift+/")!
        #expect(stroke.matches(characters: "?", namedKey: nil, modifiers: .shift))
        #expect(stroke.matches(characters: "/", namedKey: nil, modifiers: .shift))
        #expect(!stroke.matches(characters: "/", namedKey: nil, modifiers: []))
        let arrow = KeyStroke("opt+left")!
        #expect(arrow.matches(characters: "", namedKey: "left", modifiers: .option))
        #expect(!arrow.matches(characters: "", namedKey: "left", modifiers: []))
        #expect(KeyStroke("v")!.matches(characters: "V", namedKey: nil, modifiers: []))
    }

    @Test(arguments: [("#FF0000", 1.0, 0.0, 1.0), ("#00ff0080", 0.0, 1.0, 128.0 / 255), ("#fff", 1.0, 1.0, 1.0)])
    func parsesColors(hex: String, red: Double, green: Double, alpha: Double) {
        let color = RGBA(hex: hex)
        #expect(color?.red == red && color?.green == green && color?.alpha == alpha)
    }

    @Test(arguments: ["red", "#12345", "FF0000", "#GG0000"])
    func rejectsBadColors(hex: String) {
        #expect(RGBA(hex: hex) == nil)
    }
}
