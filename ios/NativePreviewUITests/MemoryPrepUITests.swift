import XCTest

final class MemoryPrepUITests: XCTestCase {
    @discardableResult
    private func createTrip(in app: XCUIApplication, namePrefix: String) -> String {
        app.tabBars.buttons["내 여행"].tap()
        let createButton = app.buttons["newTripButton"]
        for _ in 0..<12 {
            if createButton.exists && createButton.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(createButton.waitForExistence(timeout: 5))
        XCTAssertTrue(createButton.isHittable)
        createButton.tap()
        let name = "\(namePrefix)-\(UUID().uuidString.prefix(6))"
        let nameField = app.textFields["tripNameField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap(); nameField.typeText(name)
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 8))
        return name
    }

    private func tapWhenVisible(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 {
            if element.exists && element.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable)
        element.tap()
    }

    func testRootTabsUseJournalInsteadOfMapTab() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let tabs = app.tabBars.buttons
        for title in ["내 여행", "저장", "예산·지출", "추억", "더보기"] {
            XCTAssertTrue(tabs[title].waitForExistence(timeout: 5), "Missing root tab: \(title)")
        }
        XCTAssertEqual(tabs.count, 5)
        XCTAssertFalse(tabs["지도"].exists)

        createTrip(in: app, namePrefix: "Tab Header QA")

        tabs["예산·지출"].tap()
        XCTAssertTrue(app.staticTexts["예산·지출"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.count, 0)
        for (buttonID, title) in [("expenseStatistics", "지출 통계"), ("openSettlement", "함께 정산")] {
            tapWhenVisible(app.buttons[buttonID], in: app)
            let navigation = app.navigationBars[title]
            XCTAssertTrue(navigation.waitForExistence(timeout: 5))
            navigation.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons[buttonID].waitForExistence(timeout: 5))
            XCTAssertEqual(app.navigationBars.count, 0)
        }

        tabs["추억"].tap()
        XCTAssertTrue(app.staticTexts["여행일기"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.count, 0)
        tapWhenVisible(app.buttons["memory-open-composer"], in: app)
        XCTAssertTrue(app.navigationBars["추억 남기기"].waitForExistence(timeout: 5))
        app.buttons["memory-edit-cancel"].tap()
        XCTAssertTrue(app.navigationBars["추억 남기기"].waitForNonExistence(timeout: 5))

        tabs["저장"].tap()
        XCTAssertTrue(app.staticTexts["저장"].firstMatch.exists)
        XCTAssertEqual(app.navigationBars.count, 0)
        tapWhenVisible(app.buttons["savedPlaceAddManual"], in: app)
        XCTAssertTrue(app.navigationBars["장소 저장"].waitForExistence(timeout: 5))
        let place = "Header QA-\(UUID().uuidString.prefix(6))"
        let name = app.textFields["savedPlaceName"]
        name.tap()
        name.typeText(place)
        app.buttons["savedPlaceSave"].tap()
        let search = app.textFields["savedPlaceSearch"]
        search.tap()
        search.typeText(place)
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "saved-row-")).firstMatch.tap()
        let detail = app.navigationBars["장소 상세"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        detail.buttons.firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.count, 0)
    }

    func testLodgingEditorAndDailyItinerary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let tripName = createTrip(in: app, namePrefix: "Stay QA")
        app.tabBars.buttons["더보기"].tap()
        tapWhenVisible(app.buttons["native-more-features-toggle"], in: app)
        tapWhenVisible(app.buttons["항공·숙소 정보"], in: app)
        func tapLodgingAction(_ title: String) {
            let action = app.buttons[title]
            let top = app.navigationBars.firstMatch.frame.maxY
            let bottom = app.buttons["saveTravelDetails"].frame.minY - 10
            for _ in 0..<8 {
                let frame = action.frame
                if action.isHittable && frame.minY > top && frame.maxY < bottom { break }
                if frame.midY < top { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(action.isHittable)
            action.tap()
        }
        let editor = app.navigationBars["숙소 편집"]
        func saveEditor() {
            editor.buttons["숙소 저장"].tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        }
        for name in ["Harbor Inn", "Airport Inn"] {
            tapLodgingAction("숙소 추가")
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            let field = app.textFields["숙소 이름"]
            XCTAssertTrue(field.isHittable)
            field.tap()
            field.typeText(name)
            saveEditor()
        }
        tapLodgingAction("Airport Inn 수정")
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let address = app.textFields["주소 (선택)"]
        address.tap()
        address.typeText("42 Airport Road")
        saveEditor()
        tapLodgingAction("Harbor Inn 삭제")
        app.alerts.buttons["삭제"].tap()
        XCTAssertFalse(app.buttons["Harbor Inn 수정"].exists)

        app.tabBars.buttons["내 여행"].tap()
        if !app.buttons["section-day-1"].waitForExistence(timeout: 3) {
            let trip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "trip-", tripName)).firstMatch
            tapWhenVisible(trip, in: app)
        }
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "dayLodging-1-")).firstMatch
        for tab in ["section-day-1", "section-all"] {
            app.buttons[tab].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            for value in ["Airport Inn", "체크아웃", "체크인", "42 Airport Road"] {
                XCTAssertTrue(row.label.contains(value), row.label)
            }
            XCTAssertFalse(row.label.contains("숙박"))
        }
    }

    func testMoreUtilitiesWithManualFlightDetails() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let tripName = createTrip(in: app, namePrefix: "Memory QA")

        app.tabBars.buttons["더보기"].tap()
        tapWhenVisible(app.buttons["native-more-features-toggle"], in: app)
        attachScreen("more-app-features", app: app)

        tapWhenVisible(app.buttons["여행 준비 체크리스트"], in: app)
        XCTAssertTrue(app.navigationBars["여행 준비"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[tripName].exists)
        let itemField = app.textFields["checklistNewItem"]
        itemField.tap()
        itemField.typeText("Travel adapter QA\n")
        let row = app.buttons.matching(NSPredicate(format: "label == %@", "Travel adapter QA")).firstMatch
        tapWhenVisible(row, in: app)
        XCTAssertEqual(row.value as? String, "완료")
        let progress = app.staticTexts["checklistProgress"]
        for _ in 0..<5 where !progress.isHittable { app.swipeDown() }
        XCTAssertTrue(progress.label.contains("1개 완료"))
        attachScreen("travel-preparation", app: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapWhenVisible(app.buttons["항공·숙소 정보"], in: app)
        XCTAssertTrue(app.navigationBars["항공·숙소 정보"].waitForExistence(timeout: 5))
        let save = app.buttons["saveTravelDetails"]
        let details = app.navigationBars["항공·숙소 정보"]
        func openPicker(_ field: XCUIElement, _ title: String) -> XCUIElement {
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            for _ in 0..<6 {
                if field.isHittable && field.frame.maxY < save.frame.minY && field.frame.minY > details.frame.maxY {
                    break
                }
                let direction = field.frame.minY <= details.frame.maxY ? 1.0 : -1.0
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52 + 0.20 * direction))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
            }
            XCTAssertTrue(field.isHittable)
            XCTAssertGreaterThan(field.frame.minY, details.frame.maxY)
            XCTAssertLessThan(field.frame.maxY, save.frame.minY)
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.12)
            let picker = app.navigationBars[title]
            XCTAssertTrue(picker.waitForExistence(timeout: 8))
            return picker
        }
        func confirmPicker(_ field: XCUIElement, _ title: String) {
            let picker = openPicker(field, title)
            picker.buttons["완료"].tap()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        }
        let date = app.buttons["flightDepartureDate"]
        XCTAssertEqual(date.value as? String, "날짜 미정")
        confirmPicker(date, "현지 출발일 선택")
        let departureDate = selectedDateLabel(date)
        let flight = app.textFields["travelDetails-flightNumber"]
        flight.tap()
        flight.typeText("KE765")
        app.buttons["dismissKeyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["importFlightDetails"].exists)

        let departure = app.buttons["flightDepartureTime"]
        confirmPicker(departure, "출발 시각 선택")
        XCTAssertEqual(departure.value as? String, "09:00")
        let arrivalDay = app.buttons["flightArrivalDate"]
        confirmPicker(arrivalDay, "현지 도착일 선택")
        let arrivalDate = selectedDateLabel(arrivalDay)
        let arrival = app.buttons["flightArrivalTime"]
        confirmPicker(arrival, "도착 시각 선택")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertFalse(save.isEnabled)
        attachScreen("flight-and-lodging", app: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapWhenVisible(app.buttons["항공·숙소 정보"], in: app)
        XCTAssertTrue(flight.waitForExistence(timeout: 5))
        XCTAssertEqual(flight.value as? String, "KE765")
        XCTAssertEqual(date.value as? String, departureDate)
        XCTAssertEqual(arrivalDay.value as? String, arrivalDate)
        XCTAssertEqual(departure.value as? String, "09:00")
        XCTAssertEqual(arrival.value as? String, "09:00")

        let arrivalPicker = openPicker(arrival, "도착 시각 선택")
        app.buttons["시간 미정"].tap()
        XCTAssertTrue(arrivalPicker.waitForNonExistence(timeout: 5))
        save.tap()
        XCTAssertEqual(arrival.value as? String, "시간 미정")
        XCTAssertEqual(departure.value as? String, "09:00")
        let alerts = app.switches["항공편 변경 알림"]
        for _ in 0..<5 where !alerts.isHittable { app.swipeUp() }
        XCTAssertTrue(alerts.isHittable)
        XCTAssertFalse(alerts.isEnabled)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(app.navigationBars["항공·숙소 정보"].waitForNonExistence(timeout: 5))
        tapWhenVisible(app.buttons["여행 백업 가져오기·내보내기"], in: app)
        XCTAssertTrue(app.navigationBars["여행 백업"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["backupExport"].isEnabled)
        attachScreen("trip-backup", app: app)
        tapWhenVisible(app.buttons["backupImport"], in: app)
        let browser = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        XCTAssertTrue(browser.waitForExistence(timeout: 15))
        let cancel = browser.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "취소", "Close", "닫기"])).firstMatch
        if !cancel.waitForExistence(timeout: 3), browser.buttons["BackButton"].exists {
            browser.buttons["BackButton"].tap()
        }
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(browser.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["backupImport"].isHittable)
    }

    private func selectedDateLabel(_ date: XCUIElement) -> String {
        let value = date.value as? String
        XCTAssertNotNil(value)
        XCTAssertNotEqual(value, "날짜 미정")
        return value ?? ""
    }

    private func attachScreen(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testMemoryRecordCanEditAndConfirmDelete() {
        let app = XCUIApplication()
        app.launch()
        createTrip(in: app, namePrefix: "Memory Edit QA")

        app.tabBars.buttons["추억"].tap()
        app.buttons["memory-open-composer"].tap()
        let title = app.textFields["memory-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let originalTitle = "Original Memory-\(UUID().uuidString.prefix(6))"
        title.tap(); title.typeText(originalTitle)
        XCTAssertTrue(app.buttons["memory-save-toolbar"].isEnabled)
        app.buttons["memory-save-toolbar"].tap()
        XCTAssertTrue(app.staticTexts[originalTitle].waitForExistence(timeout: 5))

        app.buttons["추억 관리"].firstMatch.tap()
        app.buttons["memory-edit"].tap()
        let editTitle = app.textFields["memory-title"]
        XCTAssertTrue(editTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(editTitle.value as? String, originalTitle)
        app.buttons["memory-title-clear"].tap()
        editTitle.tap()
        editTitle.typeText("Edited Memory")
        XCTAssertEqual(editTitle.value as? String, "Edited Memory")
        app.buttons["memory-edit-save-toolbar"].tap()
        XCTAssertTrue(app.staticTexts["Edited Memory"].waitForExistence(timeout: 5))

        // Cancelling a switch to another entry must keep the unfinished draft.
        app.buttons["memory-open-composer"].tap()
        title.tap()
        title.typeText("Unsaved draft")
        app.buttons["memory-edit-cancel"].tap()
        app.buttons["추억 관리"].firstMatch.tap()
        app.buttons["memory-edit"].tap()
        app.alerts["작성 중인 추억을 버릴까요?"].buttons["취소"].tap()
        XCTAssertTrue(app.buttons["memory-resume-draft"].waitForExistence(timeout: 5))

        XCTAssertTrue(app.alerts["작성 중인 추억을 버릴까요?"].waitForNonExistence(timeout: 5))
        tapWhenVisible(app.buttons["추억 관리"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["memory-delete"].waitForExistence(timeout: 5))
        app.buttons["memory-delete"].tap()
        app.buttons.matching(identifier: "memory-delete-confirm").firstMatch.tap()
        XCTAssertFalse(app.staticTexts["Edited Memory"].waitForExistence(timeout: 2))
        app.tabBars.buttons["내 여행"].tap()
        app.tabBars.buttons["추억"].tap()
        app.buttons["memory-resume-draft"].tap()
        XCTAssertEqual(title.value as? String, "Unsaved draft")
    }

    func testMemoryDraftRestoresAfterLeavingAndReentering() {
        let app = XCUIApplication()
        app.launch()
        createTrip(in: app, namePrefix: "Memory Draft QA")

        app.tabBars.buttons["추억"].tap()
        app.buttons["memory-open-composer"].tap()
        let title = app.textFields["memory-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap(); title.typeText("Restored Memory Draft")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.buttons["memory-edit-cancel"].tap()
        app.tabBars.buttons["내 여행"].tap()
        app.tabBars.buttons["추억"].tap()
        app.buttons["memory-resume-draft"].tap()
        let restoredTitle = app.textFields["memory-title"]
        XCTAssertTrue(restoredTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(restoredTitle.value as? String, "Restored Memory Draft")
    }
}
