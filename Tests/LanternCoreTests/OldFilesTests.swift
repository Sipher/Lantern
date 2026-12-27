import XCTest
@testable import HighballKit
@testable import LanternCore

/// Files a player already has must keep opening, whatever is removed from the code. All data here is made up.
final class OldFilesTests: TempFolderTests {

    private let bottle = #"""
    {
      "advertiseAVX": true, "commandIsControl": true, "commandIsControlSynced": true, "created": "2026-01-02T03:04:05Z",
      "dllOverrides": "winhttp=n,b", "dlssEnabled": false, "dpiScale": 144,
      "dxvkAppConfig": { "csgo.exe": { "d3d9.customDeviceId": "1234", "dxvk.enableAsync": "True" } },
      "dxvkAsync": true, "engineAppDefaultsSynced": "x64-sikarugir10.0_6-r30:", "engineID": "x64-sikarugir10.0_6-r30",
      "environment": { "EXAMPLE": "1" }, "gameEnvironment": { "steam:10": { "WINEMSYNC": "0" } },
      "externalDrives": [ { "letter": "d", "id": "MADE-UP-ID", "path": "/Volumes/Example" } ],
      "formatVersion": 3, "fpsCap": 60, "frameGen": 2, "frameGenAdaptive": true, "frameGenFlowScale": 75,
      "frameGenForceVsync": false, "frameGenPerformance": true, "keepFilesInside": true, "metalHUD": true, "name": "Games",
      "pins": [ { "id": "00000000-0000-4000-8000-000000000001", "name": "Steam", "path": "Program Files (x86)/Steam/steam.exe",
                  "arguments": ["-silent"], "environment": { "WINEESYNC": "0", "WINEMSYNC": "1" }, "renderer": "wined3d" } ],
      "recipes": ["steam", "corefonts"], "renderer": "dxvk", "rendererExplicit": true, "retinaAt100": true,
      "sync": "esync", "windowsVersion": "win11", "aKeyFromElsewhere": { "kept": true }
    }
    """#

    func testABottleFromTheCurrentVersionOpensAndSavesWhole() throws {
        let file = temp.appending(path: "bottle.json")
        try Data(bottle.utf8).write(to: file)
        let b = try Bottle.load(temp), s = b.settings
        XCTAssertEqual(s.name, "Games"); XCTAssertEqual(s.engineID, "x64-sikarugir10.0_6-r30"); XCTAssertEqual(s.formatVersion, 3)
        XCTAssertEqual(s.renderer, .dxvk); XCTAssertTrue(s.rendererExplicit)
        XCTAssertEqual(s.windowsVersion, .win11); XCTAssertEqual(s.sync, .esync)
        XCTAssertEqual(s.dpiScale, 144); XCTAssertEqual(s.fpsCap, 60); XCTAssertEqual(s.frameGen, 2); XCTAssertEqual(s.frameGenFlowScale, 75)
        XCTAssertTrue(s.advertiseAVX && s.dxvkAsync && s.metalHUD && s.keepFilesInside && s.retinaAt100 && s.commandIsControl)
        XCTAssertEqual(s.dxvkAppConfig["csgo.exe"]?["dxvk.enableAsync"], "True")
        XCTAssertEqual(s.environment, ["EXAMPLE": "1"]); XCTAssertEqual(s.environment(forGame: "steam:10"), ["WINEMSYNC": "0"])
        XCTAssertEqual(s.externalDrives, [.init(letter: "d", id: "MADE-UP-ID", path: "/Volumes/Example")])
        XCTAssertEqual(s.recipes, ["steam", "corefonts"])
        XCTAssertEqual(s.pins.first?.path, "Program Files (x86)/Steam/steam.exe"); XCTAssertEqual(s.pins.first?.renderer, .wined3d)

        try b.save()
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bottle.utf8)) as? NSDictionary)
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
        XCTAssertEqual(after, before, "saving loses nothing, not even a key this version doesn't know")
    }

    func testEveryStoredChoiceStillOpens() throws {
        func open(_ key: String, _ value: String) throws -> BottleSettings {
            try JSONDecoder.highball.decode(BottleSettings.self, from: Data(#"{"name":"G","engineID":"e","\#(key)":"\#(value)"}"#.utf8))
        }
        for v in ["wined3d", "dxmt", "d3dmetal", "dxvk", "vkd3d"] { XCTAssertEqual(try open("renderer", v).renderer.rawValue, v) }
        for v in ["win7", "win8", "win81", "win10", "win11"] { XCTAssertEqual(try open("windowsVersion", v).windowsVersion.rawValue, v) }
        for v in ["none", "esync", "msync"] { XCTAssertEqual(try open("sync", v).sync.rawValue, v) }
    }

    func testAnEngineManifestAsInstalledOpens() throws {
        let hash = String(repeating: "a", count: 64)
        let json = #"""
        { "id": "x64-example-r1", "displayName": "Example", "arch": "x86_64", "minMacOS": "14.0", "requires": ["rosetta2"], "notes": ["n"],
          "acceptedLicenses": [], "baseEnv": { "WINEDEBUG": "-all" },
          "components": {
            "wine": { "kind": "wine", "url": "https://example.com/w.tar.xz", "sha256": "\#(hash)", "size": 5, "license": "LGPL-2.1", "version": "10.0",
                      "extract": { "into": "engine", "strip": "wswine.bundle" } },
            "moltenvk": { "kind": "runtime", "url": "https://example.com/m.tar.xz", "sha256": "\#(hash)", "order": 10, "note": "n",
                          "extract": { "into": "frameworks", "subpath": "lib" } } } }
        """#
        let m = try JSONDecoder.highball.decode(EngineManifest.self, from: Data(json.utf8))
        XCTAssertEqual(m.id, "x64-example-r1"); XCTAssertFalse(m.isNativeARM64); XCTAssertEqual(m.components.count, 2)
        XCTAssertEqual(m.components["wine"]?.sha256, hash); XCTAssertEqual(m.components["moltenvk"]?.order, 10)
    }

    func testSettingsAndDatabaseRowsOpen() throws {
        let file = temp.appending(path: "settings.json")
        try Data(#"{"graphics":"dxvk","recordFrameTimes":true,"retina":true,"showPerformanceHUD":true,"warnsAboutOtherApps":false,"fpsCap":60}"#.utf8).write(to: file)
        let s = PlaySettings.load(from: file)
        XCTAssertEqual(s.graphics, .dxvk); XCTAssertEqual(s.fpsCap, 60)
        XCTAssertTrue(s.recordFrameTimes && s.retina && s.showPerformanceHUD); XCTAssertFalse(s.warnsAboutOtherApps)

        let row = #"{"id":"g","title":"G","status":"community","steam_appid":10,"nativeMac":{"available":true,"where":"Steam"}}"#
        XCTAssertEqual(try JSONDecoder().decode(GameDBEntry.self, from: Data(row.utf8)).steam_appid, 10, "a key we no longer read is skipped")
    }

    func testOldSettingsKeepTheirValues() throws {
        let old = #"{"fpsCap":60,"graphics":"dxvk","retina":true,"showPerformanceHUD":true}"#
        let s = try JSONDecoder().decode(PlaySettings.self, from: Data(old.utf8))
        XCTAssertTrue(s.fpsCap == 60 && s.graphics == .dxvk && s.retina && s.showPerformanceHUD)
        XCTAssertFalse(s.recordFrameTimes); XCTAssertTrue(s.warnsAboutOtherApps); XCTAssertTrue(s.gameNames)
        var new = s; new.recordFrameTimes = true; new.warnsAboutOtherApps = false; new.gameNames = false
        XCTAssertEqual(try JSONDecoder().decode(PlaySettings.self, from: JSONEncoder().encode(new)), new)
        XCTAssertFalse(PlaySettings().recordFrameTimes)
    }

    func testOneBrokenValueLeavesTheOthersAlone() throws {
        let url = temp.appending(path: "settings.json")
        func load(_ text: String) throws -> PlaySettings { try text.write(to: url, atomically: true, encoding: .utf8); return PlaySettings.load(from: url) }
        var s = try load(#"{"fpsCap":60,"graphics":"from the future","retina":true,"showPerformanceHUD":"yes","recordFrameTimes":1,"warnsAboutOtherApps":false,"later":{"x":1}}"#)
        XCTAssertTrue(s.fpsCap == 60 && s.graphics == .automatic && s.retina && !s.showPerformanceHUD && !s.recordFrameTimes && !s.warnsAboutOtherApps)
        s = try load(#"{"fpsCap":"sixty","graphics":"dxvk","retina":null}"#)
        XCTAssertTrue(s.fpsCap == nil && s.graphics == .dxvk && !s.retina && s.warnsAboutOtherApps)
        XCTAssertEqual(try load(#"{"fpsCap":5}"#), PlaySettings()); XCTAssertEqual(try load("not json"), PlaySettings()); XCTAssertEqual(try load("{}"), PlaySettings())
    }
}
