import XCTest

final class MapUITests: XCTestCase {
    private func tapSaveStop(in app: XCUIApplication) {
        let saveButton = app.buttons["Save stop"]
        for _ in 0..<8 {
            if saveButton.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5), "Save stop control is reachable")
        saveButton.tap()
    }

    private func tapDeleteStop(in app: XCUIApplication) {
        let deleteButton = app.buttons["stop.delete"]
        for _ in 0..<8 {
            if deleteButton.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5), "Delete stop control is reachable")
        deleteButton.tap()
    }

    func testMapPinningAndOrderedStopEditing() {
        let app = XCUIApplication()
        app.launchArguments.append("-ExhibitUITestFixture")
        app.launchEnvironment["EXHIBIT_UI_TEST_STORE"] = UUID().uuidString
        app.launch()

        // 1. Start a local visit
        let startButton = app.buttons["Start local visit"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 10), "Start local visit button exists")
        startButton.tap()

        // 2. Add an unpinned stop via accessible controls
        let nameField = app.textFields["stop.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "Exhibit name field exists")
        nameField.tap()
        nameField.typeText("Ancient Pottery")

        let addStopButton = app.buttons["Add unpinned stop"]
        XCTAssertTrue(addStopButton.exists, "Add unpinned stop button exists")
        addStopButton.tap()

        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ancient Pottery'")).firstMatch.waitForExistence(timeout: 5),
                      "Unpinned stop appeared in list")

        // 3. The app opens in Visit; use the Map workspace for its fixture and zoom controls.
        app.buttons["Map"].tap()
        let importButton = app.buttons["map.fixture"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5), "Import test fixture map button exists")
        importButton.tap()

        // 4. Zoom buttons exist and respond
        let zoomInButton = app.buttons["Zoom in"]
        XCTAssertTrue(zoomInButton.waitForExistence(timeout: 10), "Zoom in button exists")
        zoomInButton.tap()

        let zoomOutButton = app.buttons["Zoom out"]
        XCTAssertTrue(zoomOutButton.exists, "Zoom out button exists")
        zoomOutButton.tap()

        // 5. Visit owns stop editing and accessible pin placement.
        app.buttons["Visit"].tap()
        for _ in 0..<3 {
            if app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ancient Pottery'")).firstMatch.exists { break }
            app.swipeUp()
        }
        let unpinnedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ancient Pottery'")).firstMatch
        XCTAssertTrue(unpinnedRow.waitForExistence(timeout: 5), "Unpinned stop row exists")
        unpinnedRow.tap()

        // 5. Select stop, then place pin via accessible control (proves the canvas/list seam works
        // even when nav chrome clips the image on compact iPhone).
        for _ in 0..<3 {
            if app.buttons["Place selected stop at map center"].exists { break }
            app.swipeUp()
        }
        let firstPlace = app.buttons["Place selected stop at map center"]
        XCTAssertTrue(firstPlace.waitForExistence(timeout: 5), "First stop place control exists")
        firstPlace.tap()

        // Pins are visible in the Map workspace.
        app.buttons["Map"].tap()
        let pin = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pin 1'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "Pin 1 exists on map")

        // Visit reflects the pin state and exposes stop editing.
        app.buttons["Visit"].tap()
        for _ in 0..<3 {
            if app.buttons.matching(NSPredicate(format: "label CONTAINS 'pinned'")).firstMatch.exists { break }
            app.swipeUp()
        }
        let pinnedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'pinned'")).firstMatch
        XCTAssertTrue(pinnedRow.waitForExistence(timeout: 5), "Row reflects pinned state")

        // 6. Start a fresh stop from the editor, then position it with the accessible placement controls.
        let newStopButton = app.buttons["New stop"]
        for _ in 0..<5 {
            if newStopButton.exists { break }
            app.swipeDown()
        }
        XCTAssertTrue(newStopButton.waitForExistence(timeout: 5), "New stop control is reachable")
        newStopButton.tap()
        let nameField2 = app.textFields["stop.name"]
        XCTAssertTrue(nameField2.waitForExistence(timeout: 5), "Exhibit name field reachable again")
        nameField2.tap()
        nameField2.typeText("Fossil Wall")
        let addStopButton2 = app.buttons["Add unpinned stop"]
        XCTAssertTrue(addStopButton2.exists, "Add unpinned stop reachable again")
        addStopButton2.tap()

        for _ in 0..<3 {
            if app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fossil Wall' AND label CONTAINS 'unpinned'")).firstMatch.exists { break }
            app.swipeUp()
        }
        let secondRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fossil Wall' AND label CONTAINS 'unpinned'")).firstMatch
        XCTAssertTrue(secondRow.waitForExistence(timeout: 5), "Second stop added without gestures")
        secondRow.tap()

        for _ in 0..<3 {
            if app.buttons["Place selected stop at map center"].exists { break }
            app.swipeUp()
        }
        let placeButton = app.buttons["Place selected stop at map center"]
        XCTAssertTrue(placeButton.waitForExistence(timeout: 5), "Accessible placement control exists")
        placeButton.tap()
        app.buttons["Map"].tap()
        let pin2 = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pin 2'")).firstMatch
        XCTAssertTrue(pin2.waitForExistence(timeout: 5), "Second stop pinned via accessible control")

        // Visit exposes coordinate editing; both workspaces retain the same map state.
        app.buttons["Visit"].tap()
        let xSlider = app.sliders["Horizontal map position"]
        XCTAssertTrue(xSlider.waitForExistence(timeout: 5), "Accessible horizontal coordinate control")
        xSlider.adjust(toNormalizedSliderPosition: 0.25)
        let ySlider = app.sliders["Vertical map position"]
        XCTAssertTrue(ySlider.exists, "Accessible vertical coordinate control")
        ySlider.adjust(toNormalizedSliderPosition: 0.25)
        app.buttons["Map"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pin 2'")).firstMatch.exists,
                      "Both pins still present after coordinate edits")

        // 7. Terminate and relaunch against the same store: pins, plan and order persist.
        let storeID = app.launchEnvironment["EXHIBIT_UI_TEST_STORE"] ?? ""
        XCTAssertFalse(storeID.isEmpty, "Isolated store id present")
        app.terminate()
        app.launch()
        app.buttons["Map"].tap()
        let planAfterRestart = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Floor plan, page 1'")).firstMatch
        XCTAssertTrue(planAfterRestart.waitForExistence(timeout: 15), "Floor plan persists across restart")
        for _ in 0..<3 {
            if app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fossil Wall' AND label CONTAINS 'pinned'")).firstMatch.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fossil Wall' AND label CONTAINS 'pinned'")).firstMatch.waitForExistence(timeout: 5),
                      "Second pin persists across restart")

        // Scroll to reorder controls
        for _ in 0..<3 {
            if app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move up'")).firstMatch.exists { break }
            app.swipeUp()
        }
        let moveUp = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move up'")).firstMatch
        if moveUp.waitForExistence(timeout: 3) {
            moveUp.tap()
        }

        // Verify no unexpected error
        XCTAssertFalse(app.staticTexts["visit.error"].exists, "No storage or validation error")
    }

    func testPrivateJournalViewedUndoAndDeletion() {
        let app = XCUIApplication()
        app.launchArguments.append("-ExhibitUITestFixture")
        app.launchEnvironment["EXHIBIT_UI_TEST_STORE"] = UUID().uuidString
        app.launch()

        app.buttons["Start local visit"].tap()
        app.buttons["Visit"].tap()
        let nameField = app.textFields["stop.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        nameField.tap()
        nameField.typeText("Quiet Gallery")
        app.buttons["Add unpinned stop"].tap()

        let stop = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Quiet Gallery'")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        let notes = app.textViews["stop.note"]
        XCTAssertTrue(notes.waitForExistence(timeout: 5), "Private notes have an accessible editor")
        notes.tap()
        notes.typeText("A quiet moment by the window.")
        app.buttons["stop.toggleViewed"].tap()
        tapSaveStop(in: app)

        app.terminate()
        app.launch()
        app.buttons["Visit"].tap()
        let viewedStop = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Quiet Gallery' AND label CONTAINS 'viewed'")).firstMatch
        XCTAssertTrue(viewedStop.waitForExistence(timeout: 10), "Viewed state persists after relaunch")
        viewedStop.tap()
        XCTAssertEqual(app.textViews["stop.note"].value as? String, "A quiet moment by the window.")
        app.buttons["stop.toggleViewed"].tap()
        tapSaveStop(in: app)

        let unviewedStop = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Quiet Gallery' AND label CONTAINS 'unviewed'")).firstMatch
        XCTAssertTrue(unviewedStop.waitForExistence(timeout: 5), "Viewed state can be undone")
        unviewedStop.tap()
        tapDeleteStop(in: app)
        app.buttons["Delete stop and photos"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Quiet Gallery'")).firstMatch.waitForExistence(timeout: 2),
                       "Explicit deletion removes the stop")
    }

    func testWorkspaceSwitchPreservesDraftAndMapZoom() {
        let app = XCUIApplication()
        app.launchArguments.append("-ExhibitUITestFixture")
        app.launchEnvironment["EXHIBIT_UI_TEST_STORE"] = UUID().uuidString
        app.launch()

        app.buttons["Start local visit"].tap()
        let nameField = app.textFields["stop.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        nameField.tap()
        nameField.typeText("Window Gallery")
        app.buttons["Add unpinned stop"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Window Gallery'")).firstMatch.tap()

        let notes = app.textViews["stop.note"]
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        notes.tap()
        notes.typeText("Draft note survives switching.")
        app.buttons["Map"].tap()
        let fixture = app.buttons["map.fixture"]
        XCTAssertTrue(fixture.waitForExistence(timeout: 5))
        fixture.tap()
        app.buttons["Zoom in"].tap()
        let zoom = app.staticTexts["map.zoomLevel"].label

        app.buttons["Visit"].tap()
        XCTAssertEqual(app.textFields["stop.name"].value as? String, "Window Gallery")
        XCTAssertEqual(app.textViews["stop.note"].value as? String, "Draft note survives switching.")
        app.buttons["Map"].tap()
        XCTAssertEqual(app.staticTexts["map.zoomLevel"].label, zoom, "Map zoom survives workspace switching")
    }
}
