import XCTest

final class NativeTripUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
    }

    private func launchSharingFixture() throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TRIPPLOT_SHARING_FIXTURE"] == "localhost:19471",
                          "Requires the loopback HTTPS fixture and a simulator build pointed at it.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        return app
    }

    private func enterShareLink(_ value: String, in app: XCUIApplication) {
        let field = app.textFields["sharedTripInput"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        field.tap()
        // The sharing sheet may still be settling when its first field appears.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) {
            field.tap()
        }
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value)
        app.buttons["openSharedTrip"].tap()
    }

    private func openTeamFixture() throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TRIPPLOT_TEAM_FIXTURE"] == "127.0.0.1:19476",
                          "Requires a dedicated simulator and the local team database.")
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["더보기"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "계정 및 동기화")).firstMatch.tap()
        let email = app.textFields["nativeAccountEmail"]
        if email.waitForExistence(timeout: 3) {
            email.tap()
            email.typeText("test@example.invalid")
            let password = app.secureTextFields["nativeAccountPassword"]
            password.tap()
            password.typeText("fixture-only\n")
            app.buttons["nativeAccountSubmit"].tap()
            XCTAssertTrue(app.buttons["nativeAccountDelete"].waitForExistence(timeout: 8))
        }
        app.terminate()
        app.launch()
        app.tabBars.buttons["내 여행"].tap()
        app.buttons["sharedTrips"].tap()
        XCTAssertTrue(app.buttons["openTeamTrip"].waitForExistence(timeout: 8))
        app.buttons["openTeamTrip"].tap()
        return app
    }

    func testTeamFixtureEditThenReopen() throws {
        let app = try openTeamFixture()
        let team = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Osaka QA")).firstMatch
        XCTAssertTrue(team.waitForExistence(timeout: 8))
        team.tap()
        let add = app.buttons["일정 추가"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let name = app.textFields["장소 이름"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        let text = "Park" + String(UUID().uuidString.prefix(6))
        name.typeText(text)
        app.buttons["saveTeamEntry"].tap()
        let saved = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        app.buttons["teamTripList"].tap()
        XCTAssertTrue(team.waitForExistence(timeout: 8))
        team.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
    }

    func testTeamFixtureConsumedInvitationDisappears() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TRIPPLOT_TEAM_CONSUME"] == "1",
                          "Requires another fixture account to consume the invitation.")
        let app = try openTeamFixture()
        let team = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Osaka QA")).firstMatch
        XCTAssertTrue(team.waitForExistence(timeout: 8))
        team.tap()
        let members = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "참여자 관리")).firstMatch
        XCTAssertTrue(members.waitForExistence(timeout: 8))
        members.tap()
        let issue = app.buttons["열람자 초대"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        issue.tap()
        let code = app.descendants(matching: .any)["teamInviteCode"].firstMatch
        let send = app.descendants(matching: .any)["sendTeamInvite"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        if !send.isHittable { app.swipeUp() }
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(send.isHittable)
        XCTAssertTrue(code.waitForNonExistence(timeout: 16))
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
        XCTAssertTrue(issue.exists)
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "참여자 관리 · 2명"))
            .firstMatch.waitForExistence(timeout: 5))
    }

    func testTeamFixtureBeforeDatabaseRollout() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TRIPPLOT_TEAM_MISSING"] == "1",
                          "Requires a loopback fixture with the team function unavailable.")
        let app = try openTeamFixture()
        XCTAssertTrue(app.buttons["기존 공유 링크로 돌아가기"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["공동 여행 만들기"].exists)
        XCTAssertFalse(app.buttons["코드로 참여"].exists)
        app.buttons["기존 공유 링크로 돌아가기"].tap()
        XCTAssertTrue(app.textFields["sharedTripInput"].waitForExistence(timeout: 5))
    }

    func testTeamFixtureOfflineJoinAndPermissionRecovery() throws {
        let invite = ProcessInfo.processInfo.environment["TRIPPLOT_TEAM_TEST_INVITE"]
        try XCTSkipUnless(invite != nil, "Requires the local team permission fixture.")
        let app = try openTeamFixture()
        let code = app.textFields["일회용 초대 코드"]
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        code.tap()
        code.typeText(try XCTUnwrap(invite))
        app.buttons["코드로 참여"].tap()
        let add = app.buttons["일정 추가"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        app.buttons["teamTripList"].tap()
        // The fixture rejects listing after join, so this must come from the device.
        let group = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Approval QA")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 8))
        group.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let name = app.textFields["장소 이름"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("HoldPark")
        app.buttons["saveTeamEntry"].tap()
        // The first write is denied. Wait through polling after the fixture restores access.
        let approve = app.buttons["resendTeamChange"]
        XCTAssertTrue(approve.waitForExistence(timeout: 14))
        app.terminate()
        let reopened = try openTeamFixture()
        XCTAssertTrue(group.waitForExistence(timeout: 8))
        group.tap()
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        let saved = reopened.buttons.containing(NSPredicate(format: "label CONTAINS %@", "HoldPark")).firstMatch
        XCTAssertFalse(saved.waitForExistence(timeout: 6))
        XCTAssertTrue(approve.exists)
        approve.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
    }

    func testFixtureReadOnlyJoinAndReopen() throws {
        let app = try launchSharingFixture()
        app.tabBars.buttons["내 여행"].tap()
        app.buttons["sharedTrips"].tap()
        enterShareLink("https://localhost:19471/?share=6d03c68a-ba53-4ddd-85f1-742508eea755", in: app)
        XCTAssertTrue(app.staticTexts["Station"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["editTripButton"].exists)
        XCTAssertFalse(app.buttons["장소 추가"].exists)
        XCTAssertFalse(app.buttons["Station"].exists)
        app.buttons["닫기"].tap()
        app.terminate()
        app.launch()
        app.buttons["sharedTrips"].tap()
        app.buttons["Fixture itinerary"].tap()
        XCTAssertTrue(app.staticTexts["Station"].waitForExistence(timeout: 8))
    }

    func testFixtureCollaborativePlaceEditPersistsAfterReload() throws {
        let app = try launchSharingFixture()
        app.tabBars.buttons["내 여행"].tap()
        app.buttons["sharedTrips"].tap()
        enterShareLink("9c1564e8-61aa-466d-a9b0-da4b7e28b918", in: app)
        // Consecutive iterations use the same HTTPS server. Its first edit must
        // be visible on the next open, so always change the existing value.
        let station = app.buttons.matching(NSPredicate(format: "label IN %@", [
            "Station", "16:10 · Station", "18:25 · Station"
        ])).firstMatch
        XCTAssertTrue(station.waitForExistence(timeout: 10))
        let oldTime = station.label.components(separatedBy: " · ").dropLast().first
        let newTime = oldTime == "16:10" ? "18:25" : "16:10"
        station.tap()
        let time = app.textFields["도착 시간 (HH:mm)"]
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["메모"].exists)
        XCTAssertTrue(app.staticTexts["개인 메모는 내 여행에서 작성할 수 있어요. 공유 일정에는 저장되지 않아요."].exists)
        time.tap()
        if let oldTime {
            XCTAssertEqual(time.value as? String, oldTime)
            time.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: oldTime.count))
        }
        time.typeText(newTime)
        XCTAssertEqual(time.value as? String, newTime)
        app.navigationBars["공유 장소 편집"].buttons["저장"].tap()
        let changed = app.buttons["\(newTime) · Station"]
        XCTAssertTrue(changed.waitForExistence(timeout: 8))
        app.buttons["새로고침"].tap()
        app.buttons["닫기"].tap()
        let reopen = app.buttons["Editing fixture"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 8))
        reopen.tap()
        XCTAssertTrue(changed.waitForExistence(timeout: 8))
    }

    func testFixturePublishAndRevokePreservesTrip() throws {
        let app = try launchSharingFixture()
        tapNewTrip(in: app)
        app.textFields["tripNameField"].tap()
        app.textFields["tripNameField"].typeText("Share UI fixture\n")
        app.buttons["saveTripButton"].tap()
        app.buttons["tripManagementButton"].tap()
        let share = app.buttons["일정 공유"]
        for _ in 0..<5 where !share.isHittable { app.swipeUp() }
        share.tap()
        let publish = app.buttons["현재 일정 공유 링크 만들기"]
        XCTAssertTrue(publish.waitForExistence(timeout: 5))
        XCTAssertTrue(publish.isEnabled)
        publish.tap()
        XCTAssertTrue(app.buttons["공유 링크 보내기"].waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
        app.launch()
        app.tabBars.buttons["내 여행"].tap()
        app.buttons["sharedTrips"].tap()
        XCTAssertTrue(app.buttons["공유 링크 보내기"].waitForExistence(timeout: 5))
        app.buttons["공유 해제"].tap()
        app.sheets.buttons["공유 해제"].tap()
        XCTAssertTrue(app.buttons["공유 링크 보내기"].waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Share UI fixture")).firstMatch.exists
                      || app.staticTexts["Share UI fixture"].exists)
    }

    func testFixtureAccountDeletionRequiresConfirmation() throws {
        let app = try launchSharingFixture()
        app.tabBars.buttons["더보기"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "계정 및 동기화")).firstMatch.tap()
        let email = app.textFields["nativeAccountEmail"]
        let remove = app.buttons["nativeAccountDelete"]
        let signOut = app.buttons["nativeAccountSignOut"]
        if signOut.exists {
            revealExpenseControl(signOut, in: app)
            signOut.tap()
        }
        XCTAssertTrue(email.waitForExistence(timeout: 8))
        email.tap()
        email.typeText("fixture@example.invalid")
        let password = app.secureTextFields["nativeAccountPassword"]
        password.tap()
        password.typeText("fixture-only\n")
        app.buttons["nativeAccountSubmit"].tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 8))

        // The system password offer can arrive after sync finishes, and sometimes twice.
        // Dismiss only the fixture's password offer before touching the account controls.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let declineLabel = NSPredicate(format: "label IN %@", ["지금 안 함", "Not Now"])
        let systemDecline = springboard.buttons.matching(declineLabel).firstMatch
        let appDecline = app.sheets.buttons.matching(declineLabel).firstMatch
        var deadline = Date().addingTimeInterval(10)
        var dismissed = 0
        while Date() < deadline, dismissed < 4 {
            let button = systemDecline.exists ? systemDecline : appDecline
            if button.exists && button.isHittable {
                button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                _ = button.waitForNonExistence(timeout: 2)
                dismissed += 1
                deadline = Date().addingTimeInterval(3)
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            }
        }
        XCTAssertFalse(systemDecline.exists || appDecline.exists, "Password save prompt still covers account actions")
        let allowance = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "남은 도로 경로 17/20구간")).firstMatch
        XCTAssertTrue(allowance.waitForExistence(timeout: 8))
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: remove)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed)
        revealExpenseControl(remove, in: app)
        remove.tap()
        let confirmation = app.alerts["이 계정을 영구 삭제할까요?"]
        XCTAssertTrue(confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "fixture@example.invalid"))
            .firstMatch.waitForExistence(timeout: 5))
        confirmation.buttons["취소"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertTrue(remove.isHittable)
        remove.tap()
        confirmation.buttons["영구 삭제"].tap()
        XCTAssertTrue(email.waitForExistence(timeout: 8))
        XCTAssertFalse(remove.exists)
    }

    private func tapNewTrip(in app: XCUIApplication) {
        app.tabBars.buttons["내 여행"].tap()
        let createButton = app.buttons["newTripButton"]
        for _ in 0..<12 {
            if createButton.exists && createButton.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(createButton.waitForExistence(timeout: 5))
        XCTAssertTrue(createButton.isHittable)
        createButton.tap()
    }

    private func createTrip(named name: String, in app: XCUIApplication) {
        tapNewTrip(in: app)
        let title = app.textFields["tripNameField"]
        title.tap()
        title.typeText(name)
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 8))
    }

    private func openManualPlaceEditor(named name: String, in app: XCUIApplication) {
        app.tabBars.buttons["저장"].tap()
        app.buttons["savedPlaceAddManual"].tap()
        let title = app.textFields["savedPlaceName"]
        title.tap()
        title.typeText(name)
        app.buttons["savedPlaceSave"].tap()
        let search = app.textFields["savedPlaceSearch"]
        search.tap()
        search.typeText(name)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "saved-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["일정에 추가"].tap()
        XCTAssertTrue(app.buttons["savePlace"].waitForExistence(timeout: 5))
    }

    private func memoField(in app: XCUIApplication) -> XCUIElement {
        let additional = app.buttons["추가 정보 (선택)"]
        let save = app.buttons["savePlace"]
        for _ in 0..<8 {
            if additional.exists, additional.isHittable, additional.frame.maxY < save.frame.minY { break }
            scrollEditor(in: app)
        }
        XCTAssertTrue(additional.isHittable)
        additional.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let memo = app.descendants(matching: .any)["placeMemo"].firstMatch
        for _ in 0..<8 {
            if memo.exists, memo.isHittable, memo.frame.midY < save.frame.minY { break }
            scrollEditor(in: app)
        }
        XCTAssertTrue(memo.isHittable, app.debugDescription)
        return memo
    }

    private func scrollEditor(in app: XCUIApplication) {
        let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.65))
        let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.24))
        origin.press(forDuration: 0.05, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.25)
    }

    private func showTimeline(section: String, in app: XCUIApplication) {
        let trips = app.tabBars.buttons["내 여행"]
        if !trips.isSelected { trips.tap() }
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 5))
        let full = app.buttons["splitListFull"]
        if full.exists { full.tap() }
        let day = app.buttons[section]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
    }

    private func timelineRow(named name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                         "show-itinerary-place-", name)).firstMatch
    }

    func testLandscapeEditorCanScrollAndSave() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launch()
        let suffix = UUID().uuidString.prefix(6)
        let place = "Landscape place \(suffix)"
        createTrip(named: "LayoutQA-\(suffix)", in: app)
        openManualPlaceEditor(named: place, in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let memo = memoField(in: app)
        memo.tap()
        memo.typeText("large text memo")
        XCTAssertTrue(app.buttons["savePlace"].isHittable)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "landscape-editor-save"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["savePlace"].tap()
        XCTAssertTrue(app.buttons["일정에 추가"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        showTimeline(section: "section-reserve", in: app)
        let row = timelineRow(named: place, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("large text memo"))
    }

    private func openBackup(in app: XCUIApplication) {
        app.tabBars.buttons["더보기"].tap()
        let features = app.buttons["native-more-features-toggle"]
        revealExpenseControl(features, in: app)
        if features.value as? String != "펼침" { features.tap() }
        let backup = app.buttons["여행 백업 가져오기·내보내기"]
        revealExpenseControl(backup, in: app)
        backup.tap()
        XCTAssertTrue(app.navigationBars["여행 백업"].waitForExistence(timeout: 5))
    }

    func testSystemFilePickerOpensAndCancels() {
        let app = XCUIApplication()
        app.launch()
        openBackup(in: app)
        app.buttons["backupImport"].tap()

        let browser = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        XCTAssertTrue(browser.waitForExistence(timeout: 8))
        let labels = NSPredicate(format: "label IN %@", ["취소", "Cancel", "닫기", "Close"])
        let cancel = browser.buttons.matching(labels).firstMatch
        // iOS 27 can expose the Files cancel control outside the navigation bar.
        let overlayCancel = app.otherElements.matching(NSPredicate(format: "label IN %@", ["취소", "Cancel"])).firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else if overlayCancel.exists && overlayCancel.isHittable {
            overlayCancel.tap()
        } else {
            // A long folder title can hide Cancel. On iOS 27 the history buttons can
            // replace Back, and the sheet can only be dismissed by dragging it down.
            if browser.buttons["BackButton"].exists { browser.buttons["BackButton"].tap() }
            if cancel.waitForExistence(timeout: 2) {
                cancel.tap()
            } else {
                let start = browser.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
                start.press(forDuration: 0.1, thenDragTo: end)
            }
        }
        XCTAssertTrue(browser.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["여행 백업"].isHittable)
        XCTAssertTrue(app.buttons["backupImport"].isHittable)
    }

    func testSystemFileImportPreviewAndRepeat() {
        let app = XCUIApplication(); app.launch()
        openBackup(in: app)
        func select(_ name: String) {
            for _ in 0..<12 { if app.buttons["backupImport"].isHittable { break }; app.swipeDown() }
            app.buttons["backupImport"].tap()
            XCTAssertTrue(app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].waitForExistence(timeout: 8))
            let browse = app.buttons.matching(NSPredicate(format: "label IN %@", ["둘러보기", "Browse"])).firstMatch
            if browse.exists && !browse.isSelected { browse.tap() }
            let browser = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
            func folderTitle(_ name: String) -> XCUIElement {
                browser.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            }
            let fixtureName = "00-TripPlot-Backup-Fixtures"
            let fixtures = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", fixtureName)).firstMatch
            let appFolder = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "TripPlot Native")).firstMatch
            let location = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["나의 iPhone", "On My iPhone"])).firstMatch
            let fixtureFolder = folderTitle(fixtureName)
            // On first launch Files may restore directly into the app folder while indexing its contents.
            for _ in 0..<3 {
                let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    fixtureFolder.exists || fixtures.isHittable || appFolder.isHittable || location.isHittable
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed, app.debugDescription)
                if fixtureFolder.exists { break }
                if fixtures.isHittable { fixtures.tap(); break }
                if appFolder.isHittable { appFolder.tap() }
                else if location.isHittable { location.tap() }
            }
            XCTAssertTrue(fixtureFolder.waitForExistence(timeout: 8), app.debugDescription)
            let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 8))
            let icon = file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            icon.tap()
            if !browser.waitForNonExistence(timeout: 5), fixtureFolder.exists, file.isHittable {
                icon.tap()
            }
            XCTAssertTrue(browser.waitForNonExistence(timeout: 5), app.debugDescription)
        }
        select("stage2-invalid")
        XCTAssertTrue(app.staticTexts["import-error"].waitForExistence(timeout: 5))
        select("stage2-legacy")
        XCTAssertTrue(app.staticTexts["import-preview"].waitForExistence(timeout: 5))
        for _ in 0..<12 { if app.buttons["confirmImport"].isHittable { break }; app.swipeUp() }
        app.buttons["confirmImport"].tap()
        XCTAssertTrue(app.staticTexts["backup-result"].waitForExistence(timeout: 5))
        select("stage2-legacy")
        XCTAssertTrue(app.staticTexts["import-preview"].waitForExistence(timeout: 5))
        for _ in 0..<12 { if app.buttons["confirmImport"].isHittable { break }; app.swipeUp() }
        app.buttons["confirmImport"].tap()
        XCTAssertTrue(app.staticTexts["backup-result"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["backup-result"].label.contains("이미 가져온 여행"))
        for _ in 0..<12 {
            let picker = app.buttons["backupTripSelection"]
            if picker.isHittable && picker.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            app.swipeUp()
        }
        let tripSelection = app.buttons["backupTripSelection"]
        tripSelection.tap()
        XCTAssertTrue(app.navigationBars["대상 여행"].waitForExistence(timeout: 5))
        let tripSearch = app.searchFields.firstMatch
        XCTAssertTrue(tripSearch.waitForExistence(timeout: 5))
        tripSearch.tap()
        tripSearch.typeText("구형")
        let option = app.buttons["구형 여행"].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        XCTAssertTrue(app.navigationBars["여행 백업"].waitForExistence(timeout: 5))
        XCTAssertEqual(tripSelection.value as? String, "구형 여행")
        let export = app.buttons["backupExport"]
        for _ in 0..<6 {
            if export.isHittable && export.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            app.swipeUp()
        }
        XCTAssertTrue(export.isEnabled)
        export.tap()
        let exporter = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        let saveFile = exporter.buttons["저장"]
        XCTAssertTrue(saveFile.waitForExistence(timeout: 8))
        let outputName = "stage2-export-" + UUID().uuidString.prefix(8)
        let filename = app.textFields.matching(NSPredicate(format: "value BEGINSWITH %@", "구형 여행-backup")).firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 5), app.debugDescription)
        filename.tap()
        filename.typeKey("a", modifierFlags: .command)
        filename.typeText(String(outputName))
        saveFile.tap()
        XCTAssertTrue(exporter.waitForNonExistence(timeout: 15), app.debugDescription)
        // Reopen this run's saved document and verify the exported trip through the actual importer.
        select(String(outputName))
        let exportedTrip = app.staticTexts["import-preview"]
        XCTAssertTrue(exportedTrip.waitForExistence(timeout: 8))
        XCTAssertEqual(exportedTrip.label, "구형 여행")
        select("stage2-android")
        XCTAssertTrue(app.staticTexts["import-preview"].waitForExistence(timeout: 5))
        for _ in 0..<12 {
            if app.buttons["confirmImport"].isHittable || app.buttons["keepBothImport"].isHittable { break }
            app.swipeUp()
        }
        let confirmation = app.buttons["keepBothImport"].exists ? app.buttons["keepBothImport"] : app.buttons["confirmImport"]
        confirmation.tap()
        XCTAssertTrue(app.staticTexts["backup-result"].waitForExistence(timeout: 5))
    }
    func testManualPlaceEditMoveAndRelaunch() {
        let app = XCUIApplication()
        app.launch()
        let suffix = UUID().uuidString.prefix(6)
        let name = "ScheduleQA-\(suffix)"
        let place = "Tokyo place \(suffix)"
        createTrip(named: name, in: app)
        openManualPlaceEditor(named: place, in: app)
        app.buttons["1일차"].tap()
        let time = app.buttons["placeTime"]
        let save = app.buttons["savePlace"]
        for _ in 0..<8 {
            if time.isHittable, time.frame.maxY < save.frame.minY { break }
            scrollEditor(in: app)
        }
        time.tap()
        // The clock picker limits input to valid times. The default hour is 09.
        let minutes = app.pickerWheels.element(boundBy: 1)
        for _ in 0..<8 {
            if minutes.exists, minutes.isHittable, minutes.frame.midY < save.frame.minY { break }
            scrollEditor(in: app)
        }
        XCTAssertTrue(minutes.exists, app.debugDescription)
        minutes.adjust(toPickerWheelValue: "30")
        XCTAssertTrue(time.label.contains("09:30"))
        app.buttons["savePlace"].tap()
        XCTAssertTrue(app.buttons["일정에 추가"].waitForExistence(timeout: 5))
        showTimeline(section: "section-day-1", in: app)
        let row = timelineRow(named: place, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.buttons["placeActions"].firstMatch.tap()
        app.buttons["장소 편집"].tap()
        let memo = memoField(in: app)
        memo.tap()
        memo.typeText("persisted memo")
        app.buttons["savePlace"].tap()
        app.buttons["placeActions"].firstMatch.tap()
        app.buttons["다른 날짜로 이동"].tap()
        let reserve = app.buttons["itineraryMove-0"]
        revealExpenseControl(reserve, in: app)
        reserve.tap()
        app.buttons["section-reserve"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("persisted memo"))
        app.buttons["placeActions"].firstMatch.tap()
        app.buttons["itineraryDelete"].tap()
        app.buttons["itineraryDeleteCancel"].tap()
        app.buttons["itineraryActionsClose"].tap()
        XCTAssertTrue(row.exists)
        app.terminate()
        app.launch()
        app.tabBars.buttons["내 여행"].tap()
        let tripCard = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        revealExpenseControl(tripCard, in: app)
        tripCard.tap()
        showTimeline(section: "section-reserve", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("persisted memo"))
        XCTAssertTrue(row.label.contains("09:30"))
        openBackup(in: app)
        XCTAssertTrue(app.buttons["backupImport"].exists)
        XCTAssertEqual(app.webViews.count, 0)
    }

    func testKeyboardDismissButtonKeepsTextInMapAndForms() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let keyboard = app.keyboards.firstMatch
        let dismiss = app.buttons["dismissKeyboard"]

        func hideKeyboard() {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
            dismiss.tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            XCTAssertFalse(dismiss.exists)
        }

        tapNewTrip(in: app)
        let title = app.textFields["tripNameField"]
        title.tap()
        title.typeText("Keyboard QA")
        hideKeyboard()
        XCTAssertEqual(title.value as? String, "Keyboard QA")
        app.buttons["saveTripButton"].tap()

        let mapSearch = app.textFields["mapPlaceSearchField"]
        XCTAssertTrue(mapSearch.waitForExistence(timeout: 5))
        mapSearch.tap()
        mapSearch.typeText("A")
        hideKeyboard()
        XCTAssertEqual(mapSearch.value as? String, "A")

        app.tabBars.buttons["저장"].tap()
        app.buttons["savedPlaceAddManual"].tap()
        let memo = app.descendants(matching: .any)["savedPlaceMemo"].firstMatch
        memo.tap()
        memo.typeText("Keep this memo")
        hideKeyboard()
        XCTAssertEqual(memo.value as? String, "Keep this memo")
        app.navigationBars["장소 저장"].buttons["취소"].tap()

        app.tabBars.buttons["예산·지출"].tap()
        app.buttons["addExpense"].tap()
        XCTAssertTrue(app.navigationBars["지출 추가"].waitForExistence(timeout: 5), app.debugDescription)
        let amount = app.textFields["expenseAmount"]
        revealExpenseControl(amount, in: app)
        amount.tap()
        amount.typeText("1200")
        hideKeyboard()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1,200"), object: amount
        )], timeout: 4), .completed, "입력한 금액 확인: \(String(describing: amount.value))")

        app.buttons["expenseDay"].tap()
        app.buttons["expenseAddPreparationLabel"].tap()
        let labelName = app.textFields["expensePreparationLabelName"]
        XCTAssertTrue(labelName.waitForExistence(timeout: 5))
        labelName.tap()
        labelName.typeText("Travel insurance")
        hideKeyboard()
        XCTAssertEqual(labelName.value as? String, "Travel insurance")
    }

    func testItineraryPlaceActionsSheetCanEditMoveAndDelete() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        tapNewTrip(in: app)
        let trip = app.textFields["tripNameField"]
        trip.tap()
        trip.typeText("Place Actions QA \(UUID().uuidString.prefix(6))")
        app.buttons["saveTripButton"].tap()

        app.tabBars.buttons["저장"].tap()
        app.buttons["savedPlaceAddManual"].tap()
        let name = "Sapporo Station QA \(UUID().uuidString.prefix(4))"
        let nameField = app.textFields["savedPlaceName"]
        nameField.tap()
        nameField.typeText(name)
        let address = app.descendants(matching: .any).matching(identifier: "주소 (선택)").firstMatch
        address.tap()
        address.typeText(name)
        app.buttons["savedPlaceSave"].tap()
        let search = app.textFields["savedPlaceSearch"]
        search.tap()
        search.typeText(name)
        let savedRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "saved-row-")).firstMatch
        XCTAssertTrue(savedRow.waitForExistence(timeout: 5))
        savedRow.tap()
        app.buttons["savedBusinessDetails"].tap()
        XCTAssertTrue(app.staticTexts["businessDetailsUnlinked"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["businessMapsLink"].firstMatch.exists)
        app.navigationBars["장소 상세"].buttons["닫기"].tap()
        app.buttons["일정에 추가"].tap()
        let editorDetails = app.buttons["placeEditorBusinessDetails"]
        XCTAssertTrue(editorDetails.waitForExistence(timeout: 5))
        editorDetails.tap()
        XCTAssertTrue(app.staticTexts["businessDetailsUnlinked"].waitForExistence(timeout: 5))
        app.navigationBars["장소 상세"].buttons["닫기"].tap()
        app.buttons["savePlace"].tap()
        XCTAssertTrue(app.buttons["일정에 추가"].waitForExistence(timeout: 5))

        app.tabBars.buttons["내 여행"].tap()
        app.buttons["splitListFull"].tap()
        app.buttons["section-reserve"].tap()
        let detailsShortcut = app.buttons["itineraryBusinessDetailsQuick"].firstMatch
        XCTAssertTrue(detailsShortcut.waitForExistence(timeout: 5))
        XCTAssertTrue(detailsShortcut.isHittable)
        detailsShortcut.tap()
        XCTAssertTrue(app.staticTexts["businessDetailsUnlinked"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["businessMapsLink"].firstMatch.exists)
        app.navigationBars["장소 상세"].buttons["닫기"].tap()

        let actions = app.buttons["placeActions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["itinerarySectionSummary"].label.contains("예비 목록"))
        XCTAssertTrue(app.staticTexts["1곳"].exists)
        let place = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "show-itinerary-place-")).firstMatch
        let label = place.label
        let number = try XCTUnwrap(label.range(of: "1번"))
        let time = try XCTUnwrap(label.range(of: "시간 미정"))
        XCTAssertLessThan(number.lowerBound, time.lowerBound)
        XCTAssertTrue(label.contains("📍"))
        XCTAssertEqual(label.components(separatedBy: name).count - 1, 1)
        actions.tap()
        let close = app.buttons["itineraryActionsClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["지도에서 보기"].isHittable)
        XCTAssertTrue(app.buttons["저장 장소에 추가"].isHittable)
        XCTAssertTrue(app.staticTexts["장소 관리 · 예비 목록"].exists)
        XCTAssertTrue(app.staticTexts[name].firstMatch.exists)
        XCTAssertGreaterThan(close.frame.midY, app.frame.height * 0.5)
        XCTAssertFalse(app.buttons["itineraryMove-1"].exists)
        let moveMenu = app.buttons["다른 날짜로 이동"]
        let addressMenu = app.buttons["주소 보기"]
        let deleteMenu = app.buttons["itineraryDelete"]
        XCTAssertTrue(moveMenu.isHittable)
        XCTAssertTrue(addressMenu.isHittable)
        XCTAssertTrue(deleteMenu.isHittable)
        XCTAssertGreaterThanOrEqual(addressMenu.frame.height, moveMenu.frame.height - 1)
        XCTAssertLessThanOrEqual(addressMenu.frame.maxY, deleteMenu.frame.minY)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "itinerary-place-actions"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["itineraryReservationFiles"].tap()
        let reservationNavigation = app.navigationBars["예약 파일"]
        XCTAssertTrue(reservationNavigation.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["첨부한 파일이 없어요."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["addReservationFile"].isHittable)
        reservationNavigation.buttons["닫기"].tap()
        actions.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        app.buttons["itineraryBusinessDetails"].tap()
        XCTAssertTrue(app.staticTexts["businessDetailsUnlinked"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["businessMapsLink"].firstMatch.exists)
        app.navigationBars["장소 상세"].buttons["닫기"].tap()
        actions.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))

        addressMenu.tap()
        XCTAssertEqual(addressMenu.value as? String, "펼침")
        let destinationCard = app.buttons["현지어 목적지 카드"]
        XCTAssertTrue(destinationCard.waitForExistence(timeout: 5))
        destinationCard.tap()
        let cardNavigation = app.navigationBars["현지어 목적지 카드"]
        XCTAssertTrue(cardNavigation.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["destinationCardAddress"].label, name)
        cardNavigation.buttons["닫기"].tap()
        app.buttons["장소 편집"].tap()
        XCTAssertTrue(app.buttons["장소 편집 닫기"].waitForExistence(timeout: 5))
        app.buttons["✈️ 항공"].tap()
        app.buttons["savePlace"].tap()
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        XCTAssertTrue(place.label.contains("✈️"))
        let timelineCapture = XCTAttachment(screenshot: app.screenshot())
        timelineCapture.name = "itinerary-timeline-place-icon"
        timelineCapture.lifetime = .keepAlways
        add(timelineCapture)
        actions.tap()
        app.buttons["다른 날짜로 이동"].tap()
        XCTAssertFalse(app.buttons["itineraryMove-0"].exists)
        let move = app.buttons["itineraryMove-1"]
        XCTAssertTrue(move.isHittable)
        XCTAssertTrue((move.value as? String)?.contains("-") == true)
        move.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertFalse(actions.exists)
        XCTAssertTrue(app.staticTexts["0곳"].exists)

        app.buttons["section-day-1"].tap()
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["itinerarySectionSummary"].label.contains("1일차"))
        XCTAssertTrue(app.staticTexts["1곳"].exists)
        actions.tap()
        app.buttons["itineraryDelete"].tap()
        let confirm = app.buttons["itineraryDeleteConfirm"]
        XCTAssertGreaterThan(confirm.frame.midY, app.frame.height * 0.75)
        app.buttons["itineraryDeleteCancel"].tap()
        XCTAssertFalse(confirm.exists)
        XCTAssertTrue(close.exists)
        app.buttons["itineraryDelete"].tap()
        confirm.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertFalse(actions.exists)
    }

    func testCreateEditAndRelaunchWithoutWebView() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertEqual(app.webViews.count, 0)
        tapNewTrip(in: app)
        let name = "NativeQA-\(Int(Date().timeIntervalSince1970))"
        let field = app.textFields["tripNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText(name)
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["section-day-1"].exists)
        app.terminate(); app.launch()
        XCTAssertEqual(app.webViews.count, 0)

        func tripCard(containing title: String) -> XCUIElement {
            let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            for _ in 0..<12 {
                if card.exists && card.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            XCTAssertTrue(card.isHittable)
            return card
        }

        app.tabBars.buttons["내 여행"].tap()
        tripCard(containing: name).tap()
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["section-day-1"].exists)
        app.buttons["tripManagementButton"].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        app.buttons["editTripButton"].tap()
        app.buttons["clearTripName"].tap()
        app.textFields["tripNameField"].tap()
        app.textFields["tripNameField"].typeText(name + "-edited")
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.navigationBars[name + "-edited"].waitForExistence(timeout: 5))
        app.buttons["닫기"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(tripCard(containing: name + "-edited").waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        app.tabBars.buttons["내 여행"].tap()
        XCTAssertTrue(tripCard(containing: name + "-edited").waitForExistence(timeout: 5))
        for tab in ["저장", "예산·지출", "추억", "더보기", "내 여행"] {
            app.tabBars.buttons[tab].tap()
            XCTAssertEqual(app.webViews.count, 0)
        }
    }

    func testTripManagementOverview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        tapNewTrip(in: app)
        let title = "Sapporo & Hakodate"
        let name = app.textFields["tripNameField"]
        name.tap()
        name.typeText(title)
        app.buttons["tripCountryField"].tap()
        app.buttons["tripCountryOption-일본"].tap()
        app.buttons["saveTripButton"].tap()

        let management = app.buttons["tripManagementButton"]
        XCTAssertTrue(management.waitForExistence(timeout: 5))
        management.tap()
        let navigation = app.navigationBars[title]
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        let country = app.descendants(matching: .any)["tripManagementCountry"].firstMatch
        XCTAssertTrue(country.label.contains("일본"))
        XCTAssertTrue(app.staticTexts["1일 일정"].exists)
        let day = app.descendants(matching: .any)["tripManagementDay-1"].firstMatch
        XCTAssertTrue(day.label.contains("1일차"))
        XCTAssertTrue(day.label.contains("0곳"))
        XCTAssertTrue(app.descendants(matching: .any)["tripManagementReserve"].firstMatch.exists)
        let itinerary = app.buttons["openItinerary"]
        XCTAssertTrue(itinerary.isHittable)
        XCTAssertLessThan(country.frame.minY, itinerary.frame.minY)
        XCTAssertLessThan(itinerary.frame.minY, day.frame.minY)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "trip-management-overview"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        itinerary.tap()
        XCTAssertTrue(app.buttons["section-day-1"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))

        let backup = app.buttons["tripManagementBackup"]
        revealExpenseControl(backup, in: app)
        backup.tap()
        let backupNavigation = app.navigationBars["여행 백업"]
        XCTAssertTrue(backupNavigation.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["backupExport"].exists)
        // The underlying itinerary can expose a second BackButton under this sheet.
        let back = backupNavigation.buttons["BackButton"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        back.tap()
        XCTAssertTrue(backupNavigation.waitForNonExistence(timeout: 8))
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
        let edit = navigation.buttons["editTripButton"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(app.navigationBars["여행 편집"].waitForExistence(timeout: 5))
        app.navigationBars["여행 편집"].buttons["취소"].tap()
        navigation.buttons["닫기"].tap()
        XCTAssertTrue(management.waitForExistence(timeout: 5))
    }

    func testTripCountrySearchAndEditSetDefaultCurrency() {
        let app = XCUIApplication()
        app.launch()
        tapNewTrip(in: app)

        let country = app.buttons["tripCountryField"]
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        country.tap()
        let search = app.textFields["tripCountrySearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tripCountryOption-일본"].exists)
        let pickerCapture = XCTAttachment(screenshot: app.screenshot())
        pickerCapture.name = "trip-country-picker"
        pickerCapture.lifetime = .keepAlways
        add(pickerCapture)
        search.tap()
        search.typeText("JPY")
        XCTAssertFalse(app.buttons["tripCountryOption-미국"].exists)
        app.buttons["tripCountryOption-일본"].tap()

        let defaultCurrency = app.staticTexts["tripDefaultCurrency"]
        XCTAssertTrue(defaultCurrency.waitForExistence(timeout: 5))
        XCTAssertEqual(defaultCurrency.label, "JPY")
        XCTAssertEqual(country.value as? String, "일본")

        let name = app.textFields["tripNameField"]
        name.tap()
        name.typeText("Trip Country QA\n")
        let editorCapture = XCTAttachment(screenshot: app.screenshot())
        editorCapture.name = "trip-country-editor"
        editorCapture.lifetime = .keepAlways
        add(editorCapture)
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 5))

        app.tabBars.buttons["예산·지출"].tap()
        let addExpense = app.buttons["addExpense"]
        XCTAssertTrue(addExpense.waitForExistence(timeout: 5))
        addExpense.tap()
        let yen = app.buttons["expenseQuickCurrency-JPY"]
        XCTAssertTrue(yen.waitForExistence(timeout: 5))
        XCTAssertTrue(yen.isSelected)

        let addCurrency = app.buttons["expenseAddCurrency"]
        revealExpenseControl(addCurrency, in: app)
        addCurrency.tap()
        let currencySearch = app.searchFields.firstMatch
        XCTAssertTrue(currencySearch.waitForExistence(timeout: 5))
        currencySearch.tap()
        currencySearch.typeText("CAD")
        app.buttons["currency-option-CAD"].tap()

        let canadianDollar = app.buttons["expenseQuickCurrency-CAD"]
        XCTAssertTrue(canadianDollar.waitForExistence(timeout: 5))
        XCTAssertTrue(canadianDollar.isSelected)
        XCTAssertTrue(canadianDollar.isHittable)
        XCTAssertGreaterThan(addCurrency.frame.minX, canadianDollar.frame.minX)
        yen.tap()
        XCTAssertTrue(yen.isSelected)
        XCTAssertTrue(canadianDollar.exists)
        canadianDollar.tap()

        let expenseTitle = app.textFields["expenseTitle"]
        expenseTitle.tap()
        expenseTitle.typeText("Currency row QA\n")
        let amount = app.textFields["expenseAmount"]
        amount.tap()
        amount.typeText("25")
        app.buttons["dismissKeyboard"].tap()
        let manualConversion = app.buttons["직접 환산 (선택)"].firstMatch
        revealExpenseControl(manualConversion, in: app)
        manualConversion.tap()
        let manualRate = app.textFields["환율 (원/1단위)"]
        revealExpenseControl(manualRate, in: app)
        manualRate.tap()
        manualRate.typeText("1000")
        app.buttons["saveExpense"].tap()

        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Currency row QA")).firstMatch
        revealExpenseControl(saved, in: app)
        saved.tap()
        XCTAssertTrue(canadianDollar.waitForExistence(timeout: 5))
        XCTAssertTrue(canadianDollar.isSelected)
        XCTAssertTrue(canadianDollar.isHittable)
        let currencyCapture = XCTAttachment(screenshot: app.screenshot())
        currencyCapture.name = "expense-currency-row"
        currencyCapture.lifetime = .keepAlways
        add(currencyCapture)

        app.buttons["취소"].tap()
        app.tabBars.buttons["내 여행"].tap()
        app.buttons["tripManagementButton"].tap()
        app.buttons["editTripButton"].tap()
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        XCTAssertEqual(country.value as? String, "일본")
        country.tap()
        app.buttons["tripCountryOption-대만"].tap()
        XCTAssertEqual(defaultCurrency.label, "TWD")
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["editTripButton"].waitForExistence(timeout: 5))
        app.buttons["editTripButton"].tap()
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        XCTAssertEqual(country.value as? String, "대만")
        XCTAssertEqual(defaultCurrency.label, "TWD")
    }

    func testFreeNearbySearchAndTravelExpenseComparisonAreReachable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let suffix = UUID().uuidString.prefix(6)
        for (index, tripName) in ["Previous trip \(suffix)", "Current trip \(suffix)"].enumerated() {
            tapNewTrip(in: app)
            let name = app.textFields["tripNameField"]
            XCTAssertTrue(name.waitForExistence(timeout: 8))
            name.tap()
            name.typeText(tripName)
            app.buttons["saveTripButton"].tap()
            XCTAssertTrue(app.buttons["mapTools"].waitForExistence(timeout: 8))
            if index == 0 { app.navigationBars.buttons.element(boundBy: 0).tap() }
        }

        app.buttons["mapTools"].tap()
        app.buttons["지금 영업 중"].tap()
        let nearby = app.navigationBars["지금 영업 중"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["searchOpenNearby"].isHittable)
        nearby.buttons["닫기"].tap()

        app.tabBars.buttons["예산·지출"].tap()
        let add = app.buttons["addExpense"]
        for (description, amountText, category) in [
            ("Comparison QA", "10950", "기타"),
            ("Meal QA", "3650", "식비")
        ] {
            revealExpenseControl(add, in: app)
            add.tap()
            let title = app.textFields["expenseTitle"]
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            title.tap()
            title.typeText(description + "\n")
            let won = app.buttons["expenseQuickCurrency-KRW"]
            revealExpenseControl(won, in: app)
            won.tap()
            let amount = app.textFields["expenseAmount"]
            revealExpenseControl(amount, in: app)
            amount.tap()
            amount.typeText(amountText)
            app.buttons["dismissKeyboard"].tap()
            let categoryButton = app.buttons[category]
            revealExpenseControl(categoryButton, in: app)
            categoryButton.tap()
            app.buttons["saveExpense"].tap()
        }

        let stats = app.buttons["expenseStatistics"]
        revealExpenseControl(stats, in: app)
        stats.tap()
        let categoryChart = app.descendants(matching: .any)["expenseCategoryDonut"].firstMatch
        revealExpenseControl(categoryChart, in: app)
        XCTAssertTrue(categoryChart.exists)
        for (category, percentage, amount) in [("food", "25.0%", "3,650"), ("other", "75.0%", "10,950")] {
            let categoryShare = app.descendants(matching: .any)["expenseCategoryShare-\(category)"].firstMatch
            revealExpenseControl(categoryShare, in: app)
            let share = categoryShare.value as? String
            XCTAssertTrue(share?.contains(percentage) == true, "Unexpected share: \(share ?? "")")
            XCTAssertTrue(share?.contains(amount) == true, "Unexpected subtotal: \(share ?? "")")
        }
        for _ in 0..<6 {
            if app.buttons["compareTravelExpenses"].isHittable { break }
            app.swipeDown()
        }
        let compare = app.buttons["compareTravelExpenses"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.tap()
        XCTAssertTrue(app.navigationBars["여행 경비 비교"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["경비 요약"].exists)
        let converted = NSPredicate(format: "label CONTAINS %@", "₩14,600")
        XCTAssertTrue(app.descendants(matching: .any).matching(converted).firstMatch.exists)
    }

    func testBudgetSettingsStaysOpenWhenPulledDown() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        tapNewTrip(in: app)
        let name = app.textFields["tripNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Budget Gesture QA \(Int(Date().timeIntervalSince1970))")
        app.buttons["saveTripButton"].tap()
        app.tabBars.buttons["예산·지출"].tap()

        let budget = app.buttons["expenseBudgetSettings"]
        revealExpenseControl(budget, in: app)
        budget.tap()
        let navigation = app.navigationBars["예산 설정"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 8))
        let scroll = app.scrollViews.firstMatch
        let summary = app.staticTexts["예산 현황"]
        XCTAssertTrue(summary.isHittable)
        scroll.swipeUp()
        XCTAssertFalse(summary.isHittable)
        for _ in 0..<4 {
            if summary.isHittable { break }
            scroll.swipeDown()
        }
        XCTAssertTrue(summary.isHittable)
        for _ in 0..<2 {
            scroll.swipeDown()
            XCTAssertTrue(navigation.exists)
        }
        navigation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(navigation.exists)
        navigation.buttons["취소"].tap()
        XCTAssertTrue(budget.waitForExistence(timeout: 8))
    }

    func testTripAndExpenseSheetsStayOpenWhenPulledDown() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        tapNewTrip(in: app)
        assertSheetStaysOpen("새 여행", in: app)
        app.buttons["tripCountryField"].tap()
        assertSheetStaysOpen("여행 국가 선택", in: app)
        app.navigationBars["여행 국가 선택"].buttons["닫기"].tap()

        let name = app.textFields["tripNameField"]
        name.tap()
        let tripName = "Sheet Gesture QA \(Int(Date().timeIntervalSince1970))"
        name.typeText(tripName)
        app.buttons["saveTripButton"].tap()
        app.tabBars.buttons["예산·지출"].tap()
        app.buttons["addExpense"].tap()
        assertSheetStaysOpen("지출 추가", in: app)
        app.buttons["expenseDay"].tap()
        assertSheetStaysOpen("지출 날짜", in: app)
        app.navigationBars["지출 날짜"].buttons["닫기"].tap()
        app.buttons["expenseTime"].tap()
        assertSheetStaysOpen("소비 시간", in: app)
        app.navigationBars["소비 시간"].buttons["닫기"].tap()
        app.navigationBars["지출 추가"].buttons["취소"].tap()

        app.buttons["expenseCurrencySettings"].tap()
        assertSheetStaysOpen("통화 설정", in: app)
        app.buttons["addFavoriteExpenseCurrency"].tap()
        assertSheetStaysOpen("즐겨찾기 통화 추가", in: app)
        app.navigationBars["즐겨찾기 통화 추가"].buttons["닫기"].tap()
        app.navigationBars["통화 설정"].buttons["취소"].tap()
        XCTAssertTrue(app.buttons["expenseCurrencySettings"].isHittable)

        app.tabBars.buttons["저장"].tap()
        app.buttons["savedPlaceAddManual"].tap()
        assertSheetStaysOpen("장소 저장", in: app)
        app.navigationBars["장소 저장"].buttons["취소"].tap()
        app.buttons["savedPlaceSearchMap"].tap()
        let closeMap = app.buttons["지도 닫기"]
        XCTAssertTrue(closeMap.waitForExistence(timeout: 5))
        closeMap.tap()
        XCTAssertTrue(app.buttons["savedPlaceSearchMap"].waitForExistence(timeout: 5))

        XCTAssertTrue(closeMap.waitForNonExistence(timeout: 8))
        let memories = app.tabBars.buttons["추억"]
        memories.tap()
        let tripTitle = app.staticTexts[tripName]
        let firstMemory = app.buttons["첫 추억 남기기"]
        let albumReady = NSPredicate { _, _ in
            memories.isSelected && tripTitle.exists && firstMemory.exists && firstMemory.isHittable &&
                firstMemory.frame.maxY < app.tabBars.firstMatch.frame.minY
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: albumReady, object: nil)], timeout: 10), .completed)
        firstMemory.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let cancel = app.buttons["memory-edit-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), app.debugDescription)
        assertSheetStaysOpen("추억 남기기", in: app)
        app.buttons["memory-edit-cancel"].tap()
        XCTAssertTrue(app.buttons["memory-open-composer"].waitForExistence(timeout: 5))
    }

    private func assertSheetStaysOpen(_ title: String, in app: XCUIApplication,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let navigation = app.navigationBars[title]
        XCTAssertTrue(navigation.waitForExistence(timeout: 5), file: file, line: line)
        // Start inside the presented sheet, including when it opens at a smaller detent.
        navigation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)),
                   withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(navigation.exists, file: file, line: line)
    }

    func testExpenseEditorPersistsAndSettlementOpens() {
        let app = XCUIApplication()
        app.launch()
        tapNewTrip(in: app)
        let tripNameField = app.textFields["tripNameField"]
        XCTAssertTrue(tripNameField.waitForExistence(timeout: 8))
        tripNameField.tap(); tripNameField.typeText("Expense QA \(Int(Date().timeIntervalSince1970))")
        app.buttons["saveTripButton"].tap()
        XCTAssertTrue(app.buttons["tripManagementButton"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.tabBars.buttons["예산·지출"].waitForExistence(timeout: 8))
        app.tabBars.buttons["예산·지출"].tap()

        func openShortcut(_ id: String, title: String) {
            let shortcut = app.buttons[id]
            let scroll = app.scrollViews.firstMatch
            let tabBar = app.tabBars.firstMatch
            // After popping settlement, the expense list can retain its previous scroll offset.
            let add = app.buttons["addExpense"]
            for _ in 0..<6 {
                if add.exists, add.isHittable, add.frame.minY > scroll.frame.minY,
                   shortcut.exists, shortcut.isHittable, shortcut.frame.maxY < tabBar.frame.minY { break }
                if shortcut.exists, shortcut.frame.maxY >= tabBar.frame.minY {
                    scroll.swipeUp()
                } else {
                    scroll.swipeDown()
                }
            }
            XCTAssertTrue(shortcut.isHittable)
            XCTAssertGreaterThan(shortcut.frame.minY, scroll.frame.minY)
            XCTAssertLessThan(shortcut.frame.maxY, tabBar.frame.minY)
            shortcut.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), app.debugDescription)
        }

        let add = app.buttons["addExpense"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let title = app.textFields["expenseTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap(); title.typeText("Airport bus\n")
        let day = app.buttons["expenseDay"]
        revealExpenseControl(day, in: app, attempts: 4)
        day.tap()
        app.buttons["expenseDayOption-0"].tap()
        XCTAssertEqual(day.value as? String, "여행 전 준비")

        let time = app.buttons["expenseTime"]
        time.tap()
        app.buttons["expenseTimeNone"].tap()
        XCTAssertEqual(time.value as? String, "시간 없음")
        time.tap()
        app.buttons["expenseTimeNow"].tap()
        XCTAssertNotEqual(time.value as? String, "시간 없음")

        let krw = app.buttons["expenseQuickCurrency-KRW"]
        revealExpenseControl(krw, in: app)
        krw.tap()
        let payment = app.segmentedControls["expensePaymentMethod"]
        let cash = payment.buttons["현금"]
        revealExpenseControl(cash, in: app)
        XCTAssertEqual(payment.buttons.count, 3)
        XCTAssertTrue(payment.buttons["카드"].isSelected)
        cash.tap()
        XCTAssertTrue(cash.isSelected)
        let amount = app.textFields["expenseAmount"]
        revealExpenseControl(amount, in: app)
        amount.tap(); amount.typeText("1200")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1,200"), object: amount
        )], timeout: 4), .completed, "입력한 금액 확인: \(String(describing: amount.value))")
        app.buttons["expenseAmountClear"].tap()
        XCTAssertNotEqual(amount.value as? String, "1,200")
        amount.tap(); amount.typeText("1200")
        app.buttons["dismissKeyboard"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1,200"), object: amount
        )], timeout: 4), .completed, "입력한 금액 확인: \(String(describing: amount.value))")

        let participant = app.textFields["expenseParticipantName"]
        revealExpenseControl(participant, in: app, attempts: 12)
        for _ in 0..<4 {
            if participant.frame.maxY < app.buttons["saveExpense"].frame.minY { break }
            app.swipeUp()
        }
        participant.tap(); participant.typeText("Alex")
        let addParticipant = app.buttons["expenseAddParticipant"]
        revealExpenseControl(addParticipant, in: app)
        addParticipant.tap()
        let save = app.buttons["saveExpense"]
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 8))

        let heading = app.staticTexts["여행 전 준비"]
        revealExpenseControl(heading, in: app)
        XCTAssertTrue(app.staticTexts["Airport bus"].exists)
        XCTAssertTrue(app.staticTexts["소계 ₩1,200"].exists)
        let split = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "expenseSplitExpand-")).firstMatch
        revealExpenseControl(split, in: app)
        XCTAssertTrue(split.label.contains("지출자 나 · 함께 사용 나, Alex"))
        split.tap()
        let alexPayer = app.buttons["Alex 결제"]
        revealExpenseControl(alexPayer, in: app)
        alexPayer.tap()
        XCTAssertTrue(alexPayer.isSelected)
        app.buttons["Alex 함께"].tap()
        XCTAssertTrue(app.buttons["나 함께"].isSelected)
        XCTAssertFalse(app.buttons["나 함께"].isEnabled)
        XCTAssertTrue(app.staticTexts["₩1,200 부담"].exists)
        XCTAssertTrue(split.label.contains("지출자 Alex · 함께 사용 나"))
        split.tap()

        openShortcut("openSettlement", title: "함께 정산")
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "나님이 Alex님에게 ₩1,200 송금")
        ).firstMatch.exists)
        let cashUsed = app.descendants(matching: .any)["cashSpent-KRW"].firstMatch
        revealExpenseControl(app.staticTexts["현금 지갑"], in: app, attempts: 10)
        let currencyPicker = app.buttons["settlementCurrency"]
        currencyPicker.tap()
        app.buttons["currency-option-KRW"].tap()
        revealExpenseControl(cashUsed, in: app, attempts: 5)
        XCTAssertEqual(cashUsed.value as? String, "1,200 KRW")

        let settlementBar = app.navigationBars["함께 정산"]
        settlementBar.buttons["BackButton"].tap()
        XCTAssertTrue(settlementBar.waitForNonExistence(timeout: 8))
        openShortcut("expenseBudgetSettings", title: "예산 설정")
        let budgetLimit = app.textFields["totalExpenseBudget"]
        XCTAssertTrue(budgetLimit.exists)
        let foodBudget = app.textFields["expenseBudget-food"]
        revealExpenseControl(foodBudget, in: app)
        app.swipeDown()
        app.buttons["totalExpenseBudget-clear"].tap()
        budgetLimit.tap()
        budgetLimit.typeText("2000")
        XCTAssertEqual(budgetLimit.value as? String, "2,000")
        app.navigationBars["예산 설정"].buttons["저장"].firstMatch.tap()
        let remaining = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "남은 예산 ₩800")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 8))

        openShortcut("expenseCurrencySettings", title: "통화 설정")
        let usd = app.textFields["expenseManualRate-USD"]
        XCTAssertTrue(usd.waitForExistence(timeout: 8))
        usd.tap()
        usd.typeText("1350.25")
        XCTAssertEqual(usd.value as? String, "1,350.25")
        app.navigationBars["통화 설정"].buttons["저장"].firstMatch.tap()
        openShortcut("expenseCurrencySettings", title: "통화 설정")
        XCTAssertTrue(usd.waitForExistence(timeout: 8))
        XCTAssertEqual(usd.value as? String, "1,350.25")
        app.buttons["취소"].tap()

        openShortcut("expenseStatistics", title: "지출 통계")
        func exportFile(using source: XCUIElement) {
            let picker = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
            let label = NSPredicate(format: "label IN %@", ["저장", "Save"])
            let controls = [picker.buttons.matching(label).firstMatch,
                            app.navigationBars.buttons.matching(label).firstMatch,
                            app.toolbars.buttons.matching(label).firstMatch,
                            picker.descendants(matching: .other).matching(label).firstMatch]
            func saveControl() -> XCUIElement? {
                controls.first { element in
                    guard element.exists, element.isEnabled else { return false }
                    let frame = element.frame
                    return !frame.isEmpty && app.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
                }
            }
            let ready = NSPredicate { _, _ in saveControl() != nil }
            for _ in 0..<2 {
                XCTAssertTrue(source.isHittable && source.isEnabled, app.debugDescription)
                source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                let wait = XCTNSPredicateExpectation(predicate: ready, object: nil)
                if XCTWaiter.wait(for: [wait], timeout: 20) == .completed { break }
                // Retry only if the first tap left the source screen in front.
                if picker.exists || app.alerts.firstMatch.exists || !source.isHittable { break }
            }
            guard let save = saveControl() else {
                XCTFail("Files did not present an enabled Save control. " + app.debugDescription)
                return
            }
            // Files is hosted by a system process. Use the visible control's frame once it is laid out.
            let frame = save.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 8))
            XCTAssertTrue(source.waitForExistence(timeout: 8))
            XCTAssertTrue(source.isHittable)
        }

        exportFile(using: app.navigationBars["지출 통계"].buttons["exportExpensePNG"])
        app.navigationBars["지출 통계"].buttons["BackButton"].tap()
        let csv = app.buttons["exportExpenseCSV"]
        revealExpenseControl(csv, in: app)
        exportFile(using: csv)
        let undo = app.buttons["undoExpense"]
        revealExpenseControl(undo, in: app)
        undo.tap()
        XCTAssertTrue(split.label.contains("지출자 Alex · 함께 사용 나, Alex"))
        undo.tap()
        XCTAssertTrue(split.label.contains("지출자 나 · 함께 사용 나, Alex"))
        undo.tap()
        revealExpenseControl(app.staticTexts["아직 지출이 없어요"], in: app)
    }

    private func revealExpenseControl(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 8,
                                      file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<attempts {
            if element.isHittable { break }
            let start = app.keyboards.firstMatch.exists ? 0.46 : 0.70
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start - 0.28)))
        }
        XCTAssertTrue(element.isHittable, "Expected accessible element: \(element)", file: file, line: line)
    }
}
