import XCTest
@testable import DSConfig
@testable import DSTesting

private extension Configuration {
    /// What `slot` does while `bundleID` is in front: its app layer over Global.
    func action(group:String,slot:String,bundleID:String?) -> Action? {
        let layer=effective(for:bundleID);return group == "base" ? layer.base[slot]:layer.macro[slot]
    }
}

final class ConfigurationTests: XCTestCase {
    func testInlineTextActionRoundTripsAcrossGlobalAndAppScene() throws {
        let action=Configuration.Action.text("你好，Mac")
        let id=action.rawValue
        XCTAssertEqual(Configuration.Action(rawValue:id),action)
        let input:[String:Any]=["schemaVersion":1,"base":["cross":id],
                                "scenes":["macro":["cross":["com.apple.Safari":id]]]]
        let value=try Configuration.validated(JSONSerialization.data(withJSONObject:input))
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:nil),action)
        XCTAssertEqual(value.action(group:"macro",slot:"cross",bundleID:"com.apple.Safari"),action)
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
    }
    func testInlineTextActionRejectsMalformedAndUnsafePayloads() {
        for raw in ["text:","text:%%%","text:AA","text:SGVsbG8=",Configuration.Action.text("a\n").rawValue,
                    Configuration.Action.text(String(repeating:"a",count:513)).rawValue] {
            XCTAssertNil(Configuration.Action(rawValue:raw),raw)
        }
    }
    func testOpenActionRoundTripsOnTheWheelAndRejectsBadTargets() throws {
        let action=Configuration.Action.open("com.apple.Safari")
        XCTAssertEqual(Configuration.Action(rawValue:action.rawValue),action)
        XCTAssertTrue(action.rawValue.hasPrefix("open:"))
        let input:[String:Any]=["schemaVersion":1,"wheel":["up":["emoji":"🧭","name":"Safari","action":action.rawValue]]]
        let value=try Configuration.validated(JSONSerialization.data(withJSONObject:input))
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        for raw in ["open:","open:%%%",Configuration.Action.open("has space").rawValue,Configuration.Action.open("").rawValue] {
            XCTAssertNil(Configuration.Action(rawValue:raw),raw)
        }
    }
    func testPrivateKeyboardPlansStayIndependentAcrossGlobalAndScene() throws {
        let value=ConfigFixture.value(#""base":{"cross":"binding:1"},"scenes":{"base":{"cross":{"com.apple.Safari":"binding:2"}}},"macros":{"binding:1":{"keyCodes":[55,8],"mode":"tap"},"binding:2":{"keyCodes":[49],"mode":"hold"}}"#)
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:"com.apple.Safari"),.binding(2))
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:"com.apple.Terminal"),.binding(1))
        XCTAssertEqual(value.macros["binding:1"]?.keys,[55,8])
        XCTAssertEqual(value.macros["binding:2"]?.mode,.hold)
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertFalse((value.catalogIncludingMacros["macroIDs"] as! [String]).contains("binding:1"))
    }
    func testLegacyUserMacroWithBindingLikeNameRemainsVisible() {
        let value=ConfigFixture.value(#""base":{"cross":"user:_bind_notes"},"macros":{"user:_bind_notes":{"keyCodes":[55,8]}}"#)
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:nil),.user("_bind_notes"))
        XCTAssertTrue((value.catalogIncludingMacros["macroIDs"] as! [String]).contains("user:_bind_notes"))
    }
    func testExplicitSceneInheritanceTracksGlobalMapping() throws {
        let value=ConfigFixture.value(#""base":{"cross":"return"},"scenes":{"base":{"cross":{"com.apple.Safari":"inherit"}}}"#)
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:"com.apple.Safari"),.return)
        XCTAssertNil(value.apps["com.apple.Safari"])   // older files' "inherit" just means no override
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"cross":"inherit"}}"#).diagnostics.isEmpty)
    }
    func testApplicationScenesRoundTripAndOverrideOnlyMatchingSlot() throws {
        let value=ConfigFixture.value(#""scenes":{"base":{"cross":{"com.apple.Safari":"return","com.apple.Terminal":"escape"}},"macro":{"cross":{"com.apple.Safari":"copy"}}}"#)
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:"com.apple.Safari"),.return)
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:"com.apple.Terminal"),.escape)
        XCTAssertEqual(value.action(group:"base",slot:"cross",bundleID:"com.example.Other"),.mouse_left)
        XCTAssertEqual(value.action(group:"base",slot:"circle",bundleID:"com.apple.Safari"),.mouse_right)
        XCTAssertEqual(value.action(group:"macro",slot:"cross",bundleID:"com.apple.Safari"),.copy)
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        XCTAssertEqual(ConfigFixture.value(#""scenes":{"base":{"cross":{"com.apple.Image_Capture":"escape"}}}"#)
            .action(group:"base",slot:"cross",bundleID:"com.apple.Image_Capture"),.escape)
        XCTAssertEqual(ConfigFixture.value(#""scenes":{"base":{"cross":{"TeXShop":"escape"}}}"#)
            .action(group:"base",slot:"cross",bundleID:"TeXShop"),.escape)
    }
    func testApplicationScenesRejectInvalidIdentifiersAndActions() {
        for body in [
            #""scenes":{"base":{"cross":{"not a bundle":"return"}}}"#,
            #""scenes":{"base":{"unknown":{"com.apple.Safari":"return"}}}"#,
            #""scenes":{"base":{"cross":{"com.apple.Safari":"not-an-action"}}}"#,
            #""scenes":{"base":{"l1":{"com.apple.Safari":"dictation"}}}"#,
            #""scenes":{"base":{"cross":{"com.apple.Safari":"user:missing"}}}"#,
            #""scenes":{"base":{"cross":{"com.apple.Safari":"custom_key"}}}"#,
            #""scenes":{"base":{"l1":{"com.apple.Safari":"binding:1"}}},"macros":{"binding:1":{"keyCodes":[56],"mode":"hold"}}"#,
            #""triggers":{"hold:cross":"binding:1"},"macros":{"binding:1":{"keyCodes":[56],"mode":"hold"}}"#
        ] { XCTAssertFalse(ConfigFixture.resolve("{\"schemaVersion\":1,"+body+"}").diagnostics.isEmpty,body) }
    }
    func testMacroKeyCodesAcceptAnyDistinctPhysicalKeysAndRoundTrip() throws {
        let value=ConfigFixture.value(#""macros":{"copy":{"keyCodes":[55,0,1,2,3],"mode":"tap"}}"#)
        XCTAssertEqual(value.macros["copy"]?.keys,[55,0,1,2,3])
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        for bad in [#""keyCodes":[]"#, #""keyCodes":[0,0]"#, #""keyCodes":[999]"#,
                    #""keyCodes":[55,0],"mode":"hold""#, #""keyCode":999,"modifiers":["command"]"#] {
            XCTAssertFalse(ConfigFixture.resolve("{\"schemaVersion\":1,\"macros\":{\"copy\":{\(bad)}}}").diagnostics.isEmpty)
        }
    }
    func testDictationDefaultsToHoldingFnAndStaysEditable() throws {
        let defaults=Configuration.builtIn
        XCTAssertEqual(defaults.macros["dictation"],.init(keys:[63],mode:.hold))
        XCTAssertTrue((Configuration.catalog["macroIDs"] as! [String]).contains("dictation"))
        let old=ConfigFixture.value(#""base":{"touchpadHold":"dictation"}"#)
        XCTAssertEqual(old.macros["dictation"],defaults.macros["dictation"])
        let explicitFn=ConfigFixture.value(#""macros":{"dictation":{"mode":"hold","keyCodes":[63]}}"#)
        XCTAssertEqual(explicitFn.macros["dictation"]?.code,63)
        let changed=ConfigFixture.value(#""macros":{"dictation":{"keyCodes":[55,0],"mode":"tap"}}"#)
        XCTAssertEqual(changed.macros["dictation"]?.code,0)
        XCTAssertEqual(changed.macros["dictation"]?.flags,.primary)
        XCTAssertEqual(changed.macros["dictation"]?.mode,.tap)
        XCTAssertEqual(try Configuration.validated(changed.encoded(),complete:true),changed)
        XCTAssertEqual(try Configuration.validated(changed.encoded(differencesOnly:true)),changed)
        XCTAssertEqual(try Configuration.validated(defaults.encoded(),complete:true),defaults)
        XCTAssertEqual(try Configuration.validated(defaults.encoded(differencesOnly:true)),defaults)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"macros":{"copy":{"keyCodes":[]}}}"#).diagnostics.isEmpty)
    }
    func testMacroModesRoundTrip() throws {
        let tapPlans=ConfigFixture.value(#""macros":{"copy":{"keyCodes":[55,8]},"dictation":{"keyCodes":[55,0],"mode":"tap"}}"#)
        XCTAssertEqual(tapPlans.macros["copy"]?.mode,.tap)
        XCTAssertEqual(tapPlans.macros["dictation"]?.mode,.tap)
        XCTAssertEqual(try Configuration.validated(tapPlans.encoded(),complete:true),tapPlans)
        let hold=ConfigFixture.value(#""base":{"cross":"user:保持"},"macros":{"user:保持":{"mode":"hold","keyCodes":[55]}}"#)
        XCTAssertEqual(hold.macros["user:保持"]?.mode,.hold)
        XCTAssertEqual(hold.macros["user:保持"]?.code,55)
        XCTAssertEqual(try Configuration.validated(hold.encoded(),complete:true),hold)
        XCTAssertEqual(try Configuration.validated(hold.encoded(differencesOnly:true)),hold)
        let tap=ConfigFixture.value(#""macros":{"dictation":{"mode":"tap","keyCodes":[49]}}"#)
        XCTAssertEqual(tap.macros["dictation"]?.mode,.tap)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"macros":{"copy":{"mode":"hold","keyCodes":[55,8]}}}"#).diagnostics.isEmpty)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"macros":{"copy":{"mode":"tap","keyCodes":[]}}}"#).diagnostics.isEmpty)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"macros":{"cmd_grave":{"mode":"hold","keyCodes":[55]}}}"#).diagnostics.isEmpty)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"touchpad":"copy"},"macros":{"copy":{"mode":"hold","keyCodes":[0]}}}"#).diagnostics.isEmpty)
    }
    func testNamedMacroCanBeSavedAndAssignedToBothLayers() throws {
        let value=ConfigFixture.value(#""base":{"cross":"user:打开终端"},"macro":{"circle":"user:打开终端"},"macros":{"user:打开终端":{"keyCodes":[55,0]}}"#)
        XCTAssertEqual(value.base["cross"]?.rawValue,"user:打开终端")
        XCTAssertEqual(value.macro["circle"]?.rawValue,"user:打开终端")
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"cross":"user:missing"}}"#).diagnostics.isEmpty)
        let catalog=value.catalogIncludingMacros
        XCTAssertTrue((catalog["macroIDs"] as! [String]).contains("user:打开终端"))
        XCTAssertTrue((catalog["actions"] as! [[String:String]]).contains {$0["id"] == "user:打开终端" && $0["label"] == "打开终端"})
        let slots=(catalog["baseSlots"] as! [[String:Any]])+(catalog["macroSlots"] as! [[String:Any]])
        for slot in slots { XCTAssertTrue((slot["allowedActions"] as! [String]).contains("user:打开终端")) }
    }
    func testEverySlotOffersTheUnifiedActionSet() throws {
        let catalog=Configuration.catalog
        let slots=(catalog["baseSlots"] as! [[String:Any]]).map {("base",$0)}+(catalog["macroSlots"] as! [[String:Any]]).map {("macro",$0)}
        let expected=Set((catalog["actions"] as! [[String:String]]).map {$0["id"]!}.filter {!$0.hasPrefix("pad_")}).subtracting(["computers"])   // HOP-WHEEL: only in a loadout
        for (group,slot) in slots {
            let actions=slot["allowedActions"] as! [String]
            let restricted:Set<String> = Configuration.holdsDictation(group,slot["id"] as! String) ? [] : ["dictation"]
            XCTAssertEqual(Set(actions),expected.subtracting(restricted),slot["id"] as! String)
            XCTAssertEqual(actions.count,Set(actions).count,slot["id"] as! String)
        }
        let value=ConfigFixture.value(#""base":{"cross":"escape","triangle":"mouse_right","l2":"mouse_middle","home":"space","touchpad":"mouse_left","optionsHold":"mouse_left"}"#)
        XCTAssertEqual(value.base["home"],.space)
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertTrue(ConfigFixture.resolve(#"{"schemaVersion":1,"macro":{"cross":"mouse_left"}}"#).diagnostics.isEmpty)
    }
    func testAdditionalPhysicalButtonsHaveSafeDefaultsAndRecordedPlans() throws {
        let defaults=Configuration.builtIn
        for slot in ["l2","r2","r3","home"] {XCTAssertEqual(defaults.base[slot],Configuration.Action.none,slot)}  // 停用, not missing
        XCTAssertEqual(defaults.base["touchpad"],.space)
        let slots=Configuration.catalog["baseSlots"] as! [[String:Any]]
        for slot in ["l2","r2","r3","home","touchpad"] {
            let row=try XCTUnwrap(slots.first {$0["id"] as? String == slot})
            XCTAssertTrue((row["allowedActions"] as! [String]).contains("copy"),slot)
        }
        let value=ConfigFixture.value(#""base":{"l2":"binding:1","r3":"binding:2","touchpad":"none"},"macros":{"binding:1":{"keyCodes":[53]},"binding:2":{"keyCodes":[56,48]}}"#)
        XCTAssertEqual(value.macros["binding:2"]?.keys,[56,48])
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        XCTAssertEqual(ConfigFixture.value(#""base":{"square":"tab"}"#).base["touchpad"],.space)
        XCTAssertTrue(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"home":"copy"}}"#).diagnostics.isEmpty)
    }
    func testTouchpadHoldIsEditableAndOldFilesKeepDictationDefault() throws {
        let defaults=Configuration.builtIn
        XCTAssertEqual(defaults.base["touchpad"],.space)
        XCTAssertEqual(defaults.base["touchpadHold"],.dictation)
        let slots=Configuration.catalog["baseSlots"] as! [[String:Any]]
        let hold=try XCTUnwrap(slots.first {$0["id"] as? String == "touchpadHold"})
        XCTAssertEqual(hold["label"] as? String,"触控板长按")
        XCTAssertTrue(Set(hold["allowedActions"] as! [String]).isSuperset(of:["dictation","none","copy"]))
        let old=ConfigFixture.value(#""base":{"touchpad":"none"},"parameters":{"touchpadHoldThreshold":0.5}"#)
        XCTAssertEqual(old.base["touchpad"],Configuration.Action.none)
        XCTAssertEqual(old.base["touchpadHold"],.dictation)
        XCTAssertEqual(old.parameters.touchpadHoldThreshold,0.5)
        var oldFull=defaults.object(),oldBase=oldFull["base"] as! [String:Any]
        oldBase.removeValue(forKey:"touchpadHold");oldFull["base"]=oldBase
        let migrated=try Configuration.validated(JSONSerialization.data(withJSONObject:oldFull))
        XCTAssertEqual(migrated.base["touchpadHold"],.dictation)
        let edited=ConfigFixture.value(#""base":{"touchpadHold":"copy"}"#)
        XCTAssertEqual(try Configuration.validated(edited.encoded(),complete:true),edited)
        XCTAssertEqual(try Configuration.validated(edited.encoded(differencesOnly:true)),edited)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"l1":"dictation"}}"#).diagnostics.isEmpty)  // R12: only where its release is seen
    }
    func testCompleteAndDifferenceRepresentationsRoundTrip() throws {
        let values:[Configuration] = [.builtIn,ConfigFixture.value(#""base":{"square":"tab"},"macro":{"cross":"cut"},"macros":{"copy":{"keyCodes":[59,58,12]}},"parameters":{"cursorSpeed":2100,"invertScroll":true},"atText":"@""#)]
        for value in values {
            XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
            XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        }
        let difference=values[1].object(differencesOnly:true)
        XCTAssertNil(difference["slashText"])
        XCTAssertEqual(Set((difference["parameters"] as! [String:Any]).keys),["cursorSpeed","invertScroll"])
        XCTAssertEqual(Set((difference["macros"] as! [String:Any]).keys),["copy"])
        let inherited=ConfigFixture.value(#""macros":{"copy":{"keyCodes":[55,12]}}"#).object(differencesOnly:true)
        XCTAssertEqual(Set(((inherited["macros"] as! [String:Any])["copy"] as! [String:Any]).keys),["keyCodes"])
    }
    func testEditorRequiresCompleteFieldsButFileOverridesRemainCompatible() throws {
        XCTAssertNoThrow(try Configuration.validated(Data(#"{"schemaVersion":1}"#.utf8)))
        XCTAssertThrowsError(try Configuration.validated(Data(#"{"schemaVersion":1}"#.utf8),complete:true))
        for group in ["base","macro","macros","parameters"] {
            var object=Configuration.builtIn.object()
            var fields=object[group] as! [String:Any]
            fields.removeValue(forKey:fields.keys.sorted().first!);object[group]=fields
            XCTAssertThrowsError(try Configuration.validated(JSONSerialization.data(withJSONObject:object),complete:true),group)
        }
        var object=Configuration.builtIn.object(),macros=object["macros"] as! [String:Any]
        macros["copy"]=["mode":"tap"];object["macros"]=macros
        XCTAssertThrowsError(try Configuration.validated(JSONSerialization.data(withJSONObject:object),complete:true))
    }
    func testCatalogExactlyDescribesValidatedSlotsAndAllParameters() throws {
        let catalog=Configuration.catalog
        let triangle=(catalog["baseSlots"] as! [[String:Any]]).first {$0["id"] as? String == "triangle"}!
        XCTAssertTrue((triangle["allowedActions"] as! [String]).contains("escape"))
        XCTAssertEqual(ConfigFixture.value(#""base":{"triangle":"escape"}"#).base["triangle"],.escape)
        for (group,field) in [("base","baseSlots"),("macro","macroSlots")] {
            let slots=catalog[field] as! [[String:Any]]
            XCTAssertEqual(Set(slots.map {$0["id"] as! String}),Set((Configuration.builtIn.object()[group] as! [String:Any]).keys).subtracting(["leftStick","rightStick"]),
                           "the sticks' interface slots are DS Control's only and not on the page yet")
            for slot in slots {
                for action in Configuration.Action.allCases {
                    let id=slot["id"] as! String
                    let input:[String:Any]=["schemaVersion":1,group:[id:action.rawValue]]
                    let data=try JSONSerialization.data(withJSONObject:input)
                    XCTAssertEqual((slot["allowedActions"] as! [String]).contains(action.rawValue),(try? Configuration.validated(data)) != nil)
                }
            }
        }
        let parameters=catalog["parameters"] as! [[String:Any]]
        XCTAssertEqual(Set(parameters.map {$0["path"] as! String}),Set((Configuration.builtIn.object()["parameters"] as! [String:Any]).keys))
        XCTAssertEqual((catalog["keyCodes"] as! [[String:Any]]).count,120)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject:catalog))
    }
    func testOlderRecordedKeysAndScenesLoadAsBindingsAndAppLayers() throws {
        let value=ConfigFixture.value(#""base":{"triangle":"custom_key"},"recordedKeys":{"base":{"triangle":{"keyCode":53,"modifiers":[]}}},"macros":{"copy":{"keyCode":8,"modifiers":["command","shift"]}},"scenes":{"macro":{"cross":{"com.apple.Safari":"copy","com.apple.Terminal":"inherit"}}}"#)
        XCTAssertEqual(value.base["triangle"],.binding(1))
        XCTAssertEqual(value.macros["binding:1"]?.keys,[53])
        XCTAssertEqual(value.macros["copy"]?.keys,[55,56,8])
        XCTAssertEqual(value.apps["com.apple.Safari"]?.macro["cross"],.copy)
        XCTAssertNil(value.apps["com.apple.Terminal"])
        let written=value.object()
        XCTAssertNil(written["recordedKeys"]);XCTAssertNil(written["scenes"])
        XCTAssertEqual(try Configuration.validated(value.encoded(),complete:true),value)
        XCTAssertEqual(try Configuration.validated(value.encoded(differencesOnly:true)),value)
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"triangle":"custom_key"}}"#).diagnostics.isEmpty)
    }
    func testMenuTextAndTouchpadThresholdStrictAtomicConfiguration() {
        XCTAssertEqual(Configuration.builtIn.slashText," /")
        XCTAssertEqual(Configuration.builtIn.atText," @")
        XCTAssertEqual(Configuration.builtIn.parameters.touchpadHoldThreshold,0.3)
        for text in ["/"," "," @ab","~!09"] {
            let raw=String(data:try! JSONSerialization.data(withJSONObject:text,options:.fragmentsAllowed),encoding:.utf8)!
            let c=ConfigFixture.value("\"slashText\":\(raw),\"atText\":\(raw)")
            XCTAssertEqual(c.slashText,text);XCTAssertEqual(c.atText,text)
        }
        for field in ["slashText","atText"] { for raw in [#""""#,#""abcde""#,#""\n""#,#""\t""#,#""\u007f""#,#""中文""#,#""😀""#,"null","1","true","[]"] {
            let r=ConfigFixture.resolve("{\"schemaVersion\":1,\"\(field)\":\(raw),\"parameters\":{\"cursorSpeed\":2000}}")
            XCTAssertFalse(r.diagnostics.isEmpty,raw);XCTAssertEqual(r.configuration,.builtIn,raw)
        }}
        for n in [0.15,0.3,0.5,1.5] {
            let c=ConfigFixture.value("\"parameters\":{\"touchpadHoldThreshold\":\(n)}")
            XCTAssertEqual(c.parameters.touchpadHoldThreshold,n)
            let cli=ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"touchpadHoldThreshold":0.5}}"#,["--touchpad-hold-threshold",String(n)])
            XCTAssertTrue(cli.diagnostics.isEmpty);XCTAssertEqual(cli.configuration.parameters.touchpadHoldThreshold,n)
        }
        for args in [["--touchpad-hold-threshold"],["--touchpad-hold-threshold","nan"],["--touchpad-hold-threshold","inf"],["--touchpad-hold-threshold","0.149999"],["--touchpad-hold-threshold","1.500001"],["--touchpad-hold-threshold","0.3","--touchpad-hold-threshold","0.4"]] {
            let r=ConfigFixture.resolve(#"{"schemaVersion":1,"slashText":"/","parameters":{"cursorSpeed":2000}}"#,args)
            XCTAssertFalse(r.diagnostics.isEmpty);XCTAssertEqual(r.configuration,.builtIn)
        }
        for fields in [#""atText":"@","atText":" @""#,#""slashText":"/","slashTex":"!""#,#""parameters":{"touchpadHoldThreshold":true}"#,#""parameters":{"touchpadHoldThreshold":1e999}"#,#""parameters":{"touchpadHoldThreshold":0.1}"#] {
            let r=ConfigFixture.resolve("{\"schemaVersion\":1,"+fields+"}",["--scroll-speed","2300"])
            XCTAssertFalse(r.diagnostics.isEmpty);XCTAssertEqual(r.configuration,.builtIn)
        }
    }
    func testOptionsActionsThresholdAndStrictAtomicFallback() {
        let defaults=Configuration.builtIn
        XCTAssertEqual(defaults.base["options"],.tab);XCTAssertEqual(defaults.base["optionsHold"],.escape)
        XCTAssertEqual(defaults.parameters.optionsHoldThreshold,0.4)
        XCTAssertEqual(ConfigFixture.resolve(#"{"schemaVersion":1,"base":{"options":"tab"}}"#).configuration,defaults)
        for slot in ["options","optionsHold"] {
            for name in ["none","tab","escape","return","shift_return","backspace","cmd_grave","cmd_tab","shift_tab","space","arrow_up","arrow_down","arrow_left","arrow_right","mouse_left","mouse_right","mouse_middle"] {
                XCTAssertTrue(ConfigFixture.resolve("{\"schemaVersion\":1,\"base\":{\"\(slot)\":\"\(name)\"}}").diagnostics.isEmpty)
            }
            for name in ["not-an-action"] {
                let r=ConfigFixture.resolve("{\"schemaVersion\":1,\"base\":{\"\(slot)\":\"\(name)\"},\"parameters\":{\"scrollSpeed\":2000}}")
                XCTAssertFalse(r.diagnostics.isEmpty);XCTAssertEqual(r.configuration,defaults)
            }
        }
        for raw in ["0.2","1.5"] {
            let c=ConfigFixture.value("\"parameters\":{\"optionsHoldThreshold\":\(raw)}")
            XCTAssertEqual(c.parameters.optionsHoldThreshold,Double(raw))
        }
        for raw in ["0.199999","1.500001","1e999","true","null","\"0.4\"","{}","[]"] {
            let r=ConfigFixture.resolve("{\"schemaVersion\":1,\"base\":{\"square\":\"tab\"},\"parameters\":{\"optionsHoldThreshold\":\(raw)}}")
            XCTAssertFalse(r.diagnostics.isEmpty);XCTAssertEqual(r.configuration,defaults)
        }
        for extra in [#""optionsHoldThreshold":0.3,"optionsHoldThreshold":0.4"#,#""optionsHoldThresholdd":0.4"#] {
            XCTAssertFalse(ConfigFixture.resolve("{\"schemaVersion\":1,\"parameters\":{\(extra)}}").diagnostics.isEmpty)
        }
    }
    func testShiftReturnDefaultAndExplicitReturnKeepStrictAtomicFallback() {
        XCTAssertEqual(Configuration.builtIn.base["square"],.shift_return)
        XCTAssertEqual(ConfigFixture.value(#""base":{"square":"return"}"#).base["square"],.return)
        let c=ConfigFixture.value(#""base":{"square":"shift_return"},"parameters":{"scrollSpeed":2000,"invertScroll":true}"#)
        XCTAssertEqual(c.base["square"],.shift_return);XCTAssertEqual(c.parameters.scrollSpeed,2000)
        XCTAssertTrue(c.parameters.invertScroll)
        let invalid=[(#""pressureScroll":true,"parameters":{"scrollSpeed":2000}"#,"pressureScroll"),
                     (#""parameters":{"scrollSpeed":2000,"pressureScrollSpeed":120}"#,"pressureScrollSpeed"),
                     (#""base":{"square":"not-an-action"},"parameters":{"scrollSpeed":2000}"#,"base.square"),
                     (#""macro":{"square":"user:missing"},"parameters":{"scrollSpeed":2000}"#,"macro.square")]
        for (extra,field) in invalid {
            let r=ConfigFixture.resolve("{\"schemaVersion\":1,"+extra+"}")
            XCTAssertFalse(r.diagnostics.isEmpty);XCTAssertEqual(r.configuration,.builtIn)
            XCTAssertTrue(r.diagnostics.joined().contains(field))
        }
    }
    // MARK: TSK-PAD-NATIVE: DS Control's own Profile (maintainer 2026-11-23: like any app; unset slots follow Global)

    func testDSControlHasItsOwnProfileThatFollowsGlobalElsewhere() throws {
        let c = ConfigFixture.value(#""base":{"square":"tab"},"apps":{"com.lunar13737.ds-control":{"base":{"triangle":"pad_home"}}}"#)
        let own = c.effective(for: Configuration.selfApp)
        XCTAssertEqual(own.base["cross"], .pad_confirm, "the shipped interface keys stay")
        XCTAssertEqual(own.base["triangle"], .pad_home, "the user's change wins")
        XCTAssertEqual(own.base["square"], .tab, "a slot the Profile leaves alone follows Global")
        XCTAssertEqual(own.base["touchpad"], .space)
        XCTAssertEqual(own.triggers, c.triggers, "combos follow Global too")
        XCTAssertEqual(Configuration.builtIn.effective(for: Configuration.selfApp), Configuration.builtIn.selfDefaults)
        XCTAssertEqual(ConfigFixture.value("\"base\":{}").effective(for: Configuration.selfApp).base["leftStick"], .pad_move)
    }
    func testDSControlsProfileSavesOnlyWhatTheUserChanged() throws {
        let untouched = try JSONSerialization.jsonObject(with: Configuration.builtIn.encoded(differencesOnly: true)) as! [String: Any]
        XCTAssertNil(untouched["apps"], "the shipped Profile is not written")
        let c = ConfigFixture.value(#""apps":{"com.lunar13737.ds-control":{"base":{"triangle":"pad_home"}}}"#)
        let saved = try JSONSerialization.jsonObject(with: c.encoded(differencesOnly: true)) as! [String: Any]
        let own = (saved["apps"] as? [String: Any])?[Configuration.selfApp] as? [String: Any]
        XCTAssertEqual(own?["base"] as? [String: String], ["triangle": "pad_home"])
        XCTAssertEqual(try Configuration.validated(c.encoded(differencesOnly: true)), c)
        XCTAssertEqual(try Configuration.validated(c.encoded()), c)
    }
    func testInterfaceKeysStayInDSControlsProfile() {
        for body in [#""base":{"cross":"pad_confirm"}"#, #""base":{"leftStick":"pad_move"}"#,
                     #""apps":{"com.apple.Safari":{"base":{"cross":"pad_confirm"}}}"#,
                     #""apps":{"com.lunar13737.ds-control":{"macro":{"cross":"pad_confirm"}}}"#,
                     #""apps":{"com.lunar13737.ds-control":{"base":{"leftStick":"pad_scroll"}}}"#,
                     #""apps":{"com.lunar13737.ds-control":{"base":{"cross":"pad_move"}}}"#,
                     #""apps":{"com.lunar13737.ds-control":{"base":{"leftStick":"tab"}}}"#] {
            XCTAssertFalse(ConfigFixture.resolve("{\"schemaVersion\":1," + body + "}").diagnostics.isEmpty, body)
        }
        XCTAssertTrue(ConfigFixture.resolve(#"{"schemaVersion":1,"apps":{"com.lunar13737.ds-control":{"base":{"leftStick":"none","cross":"mouse_left"}}}}"#).diagnostics.isEmpty,
                      "DS Control's Profile may turn the stick off or give ✕ back its click")
        for slot in (Configuration.catalog["baseSlots"] as! [[String: Any]]) + (Configuration.catalog["macroSlots"] as! [[String: Any]]) {
            XCTAssertFalse((slot["allowedActions"] as! [String]).contains { $0.hasPrefix("pad_") }, "Global and other apps never offer interface keys")
        }
    }
    /// Step 2: the 键位 page edits DS Control's Profile from what the catalog describes.
    func testTheCatalogDescribesDSControlsProfile() throws {
        let catalog = ConfigFixture.value(#""macros":{"user:终端":{"keyCodes":[17]}}"#).catalogIncludingMacros
        let own = catalog["selfProfile"] as! [String: Any]
        XCTAssertEqual(own["id"] as? String, Configuration.selfApp)
        let defaults = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "apps": [Configuration.selfApp: own["defaults"]!]])
        XCTAssertEqual(try Configuration.validated(defaults), .builtIn, "the defaults are exactly the shipped Profile")
        let slots = Dictionary(uniqueKeysWithValues: (own["baseSlots"] as! [[String: Any]]).map { ($0["id"] as! String, Set($0["allowedActions"] as! [String])) })
        XCTAssertEqual(slots["leftStick"], ["none", "pad_move"])
        XCTAssertEqual(slots["rightStick"], ["none", "pad_scroll"])
        XCTAssertTrue(slots["cross"]!.isSuperset(of: ["pad_confirm", "pad_home", "mouse_left", "user:终端"]))
        XCTAssertFalse(slots["cross"]!.contains("pad_move"), "the stick keys stay on the sticks")
        XCTAssertEqual(Set((catalog["actions"] as! [[String: String]]).filter { $0["id"]!.hasPrefix("pad_") }.map { $0["label"]! }).count, 15)
        for (id, allowed) in slots { for action in allowed {
            let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "apps": [Configuration.selfApp: ["base": [id: action]]],
                                                                   "macros": ["user:终端": ["keyCodes": [17]]]])
            XCTAssertNoThrow(try Configuration.validated(data), "\(id):\(action)")
        } }
    }
    func testCompleteSlotTablesAcceptActionsAcrossLayers() {
        let keySlots=Configuration.builtIn.base.keys.filter {$0 != "leftStick" && $0 != "rightStick"}
        let keys=["return","shift_return","backspace","cmd_grave","cmd_tab","tab","shift_tab","escape","space","arrow_up","arrow_down","arrow_left","arrow_right","none","mouse_left","mouse_right","mouse_middle"]
        for slot in keySlots {
            for action in keys {
                XCTAssertTrue(ConfigFixture.resolve("{\"schemaVersion\":1,\"base\":{\"\(slot)\":\"\(action)\"}}").diagnostics.isEmpty,"\(slot):\(action)")
            }
        }
        for slot in ["cross","circle","square","triangle","create","options","l3","up","down","left","r1","r2","r3","rightStickUp","rightStickDown"] {
            for action in ["paste","copy","cut","undo","selectAll","redo","save","interrupt","zoomIn","zoomOut","reset","slash","at","none"] {
                XCTAssertTrue(ConfigFixture.resolve("{\"schemaVersion\":1,\"macro\":{\"\(slot)\":\"\(action)\"}}").diagnostics.isEmpty,"\(slot):\(action)")
            }
        }
        XCTAssertTrue(ConfigFixture.resolve(#"{"schemaVersion":1,"macro":{"cross":"mouse_middle"}}"#).diagnostics.isEmpty)
        XCTAssertTrue(ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"scrollDeadzone":0.35,"zoomDeadzone":0.3500000001}}"#).diagnostics.isEmpty)
    }
    func testMinimalInheritanceAndAtomicFailure() {
        XCTAssertEqual(ConfigFixture.resolve("{\"schemaVersion\":1}").configuration, .builtIn)
        let good = #""base":{"square":"tab","circle":"mouse_left"},"macros":{"copy":{"keyCodes":[12]}},"parameters":{"cursorSpeed":2000}"#
        let c = ConfigFixture.value(good)
        XCTAssertEqual(c.base["square"], .tab)
        XCTAssertEqual(c.parameters.cursorSpeed, 2000)
        XCTAssertEqual(c.macros["copy"]?.code, 12)
        XCTAssertEqual(c.macros["copy"]?.flags, [])
        for bad in [#""unknown":1"#, #""macro":{"bogus":"none"}"#, #""parameters":{"scrollSpeed":0}"#, #""macros":{"paste":{"keyCodes":[999]}}"#] {
            let r = ConfigFixture.resolve("{\"schemaVersion\":1," + good + "," + bad + "}", ["--scroll-speed","2100"])
            XCTAssertEqual(r.configuration, .builtIn, bad)
            XCTAssertFalse(r.diagnostics.isEmpty)
            // What the text says after the error itself: the whole file fell back to the defaults.
            let fellBack = L10n.t("app.config.core.fallback.error", ["path": "\u{0}", "error": "\u{0}"]).components(separatedBy: "\u{0}").last ?? ""
            XCTAssertFalse(fellBack.isEmpty)
            XCTAssertTrue(r.diagnostics.joined().hasSuffix(fellBack))
        }
    }
    func testStrictJSONAndDecodedDuplicateMembers() {
        let bad = ["", "[]", "{}", #"{"schemaVersion":1.0}"#, #"{"schemaVersion":1e0}"#,
                   #"{"schemaVersion":true}"#, #"{"schemaVersion":3}"#, #"{"schemaVersion":null}"#,
                   #"{"schemaVersion":1,}"#, #"{"schemaVersion":1}x"#, #"{"schemaVersion":01}"#,
                   #"{"schemaVersion":1,"base":{"square":"tab","squ\u0061re":"return"}}"#,
                   #"{"schemaVersion":1,"schema\u0056ersion":1}"#,
                   #"{"schemaVersion":1,"macro":{"cross":"copy","cr\u006fss":"paste"}}"#,
                   #"{"schemaVersion":1,"macros":{"copy":{"keyCodes":[8],"key\u0043odes":[9]}}}"#,
                   #"{"schemaVersion":1,"parameters":{"cursorSpeed":2,"cursor\u0053peed":3}}"#,
                   #"{"schemaVersion":1,"parameters":{"cursorSpeed":NaN}}"#,
                   #"{"schemaVersion":1,"parameters":{"cursorSpeed":1e9999}}"#,
                   #"{"schemaVersion":1,"base":null}"#, #"{"schemaVersion":1,"base":{"square":null}}"#,
                   #"{"schemaVersion":1,"base":{"cross":"user:missing"}}"#,
                   #"{"schemaVersion":1,"macros":{"copy":{"keyCodes":[55,55]}}}"#,
                   #"{"schemaVersion":1,"macros":{"copy":{"keyCodes":["cmd"]}}}"#,
                   #"{"schemaVersion":1,"macros":{"copy":{"keyCodes":[8.0]}}}"#,
                   #"{"schemaVersion":1,"parameters":{"invertScroll":1}}"#,
                   #"{"schemaVersion":1,"parameters":{"cursorSpeed":true}}"#,
                   #"{"schemaVersion":1,"x":"\q"}"#, "{\"schemaVersion\":1,\"x\":\"\u{0001}\"}"]
        for json in bad {
            let r = ConfigFixture.resolve(json)
            XCTAssertFalse(r.diagnostics.isEmpty, json)
            XCTAssertEqual(r.configuration, .builtIn, json)
        }
        XCTAssertFalse(Configuration.resolve(data: Data([0xff]), arguments: []).diagnostics.isEmpty)
        XCTAssertTrue(ConfigFixture.resolve(#" {"schemaVersion":1,"parameters":{"cursorSpeed":2e3},"macros":{"copy":{"keyCodes":[8]},"paste":{"keyCodes":[9]}}} "#).diagnostics.isEmpty)
    }
    func testWhitelistAndMacroFieldInheritance() {
        let allowed = Set(Array(0...51) + [53] + Array(54...65) + [67,69] + Array(71...76) + Array(78...107) + Array(109...111) + Array(113...126))
        XCTAssertEqual(allowed.count, 120)
        for code in -1...128 {
            let r = ConfigFixture.resolve("{\"schemaVersion\":1,\"macros\":{\"copy\":{\"keyCodes\":[\(code)]}}}")
            XCTAssertEqual(r.diagnostics.isEmpty, allowed.contains(code), "code \(code)")
        }
        let c = ConfigFixture.value(#""macros":{"copy":{"keyCodes":[58,59,56,8]},"paste":{"keyCodes":[55,12]}}"#)
        XCTAssertEqual(c.macros["copy"]?.keys,[58,59,56,8])
        XCTAssertEqual(c.macros["paste"]?.keys,[55,12])
    }
    func testEveryParameterBoundaryAndRelations() {
        let ranges: [(String,Double,Double)] = [("cursorSpeed",1,10000),("scrollSpeed",1,10000),
            ("cursorDeadzone",0,0.9),("scrollDeadzone",0,0.9),("slowReduction",0,0.95),
            ("fastIncrease",0,5),("zoomDeadzone",0.13,0.95),("zoomInterval",0.05,2),
            ("repeatDelay",0.1,2),("repeatInterval",0.02,1),("touchpadSensitivity",0.01,5),
            ("touchpadDeadzone",0,20),("touchpadAcceleration",0,3),("gyroSpeed",1,60),("gyroSideways",0.5,3),("gyroSmoothing",0,0.1)]
        for (name,lo,hi) in ranges {
            for v in [lo,hi,lo-0.001,hi+0.001] {
                let extra = name == "scrollDeadzone" ? ",\"zoomDeadzone\":0.95" : name == "repeatInterval" ? ",\"repeatDelay\":2" : ""
                let r = ConfigFixture.resolve("{\"schemaVersion\":1,\"parameters\":{\"\(name)\":\(v)\(extra)}}")
                XCTAssertEqual(r.diagnostics.isEmpty, v >= lo && v <= hi, "\(name)=\(v)")
            }
        }
        for p in [#""scrollDeadzone":0.35,"zoomDeadzone":0.35"#, #""repeatDelay":0.1,"repeatInterval":0.2"#] {
            XCTAssertFalse(ConfigFixture.resolve("{\"schemaVersion\":1,\"parameters\":{\(p)}}").diagnostics.isEmpty)
        }
    }
    func testCLIWholeFallbackPrecedenceAndUnrelatedArguments() {
        let json = #"{"schemaVersion":1,"base":{"square":"tab"},"parameters":{"cursorSpeed":2000}}"#
        let valid = ConfigFixture.resolve(json,["--cursor-speed","3000","--safe-threshold","oops"])
        XCTAssertTrue(valid.diagnostics.isEmpty)
        XCTAssertEqual(valid.configuration.parameters.cursorSpeed,3000)
        XCTAssertEqual(valid.configuration.base["square"], .tab)
        for args in [["--cursor-speed"],["--cursor-speed","nan"],["--scroll-speed","0"],
                     ["--cursor-speed","2","--cursor-speed","3"],["--invert-scroll","--invert-scroll"],
                     ["--touchpad-sensitivity","inf"],["--config"],["--config",""],["--config","a","--config","b"]] {
            let r = ConfigFixture.resolve(json,args)
            XCTAssertEqual(r.configuration,.builtIn,"\(args)"); XCTAssertFalse(r.diagnostics.isEmpty)
        }
        XCTAssertFalse(ConfigFixture.resolve(#"{"schemaVersion":1,"parameters":{"cursorSpeed":0}}"#,["--cursor-speed","100"]).diagnostics.isEmpty)
    }
    func testResourceBounds() {
        let prefix = #"{"schemaVersion":1}"#
        XCTAssertTrue(ConfigFixture.resolve(prefix + String(repeating:" ",count:1024*1024-prefix.utf8.count)).diagnostics.isEmpty)
        XCTAssertFalse(ConfigFixture.resolve(prefix + String(repeating:" ",count:1024*1024-prefix.utf8.count+1)).diagnostics.isEmpty)
        let deep = String(repeating:"[",count:17) + "0" + String(repeating:"]",count:17)
        XCTAssertTrue(ConfigFixture.resolve(deep).diagnostics.joined().contains("16"))
    }
}
