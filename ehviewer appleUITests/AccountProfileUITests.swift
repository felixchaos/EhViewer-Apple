import XCTest

final class AccountProfileUITests: XCTestCase {
    @MainActor func testGuestProfileOffersLoginWithoutImplyingSignedIn() {
        // A guest has no account page: the drawer's account header shows no name
        // (MainActivity never sets it) and its avatar opens login instead.
        let app = launch(signedIn: false)
        app.openNavigationDrawer()
        let avatar = app.buttons["android-drawer-account-avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["android-drawer-account-name"].exists)
        XCTAssertEqual(avatar.label, "登录")
        XCTAssertFalse(app.staticTexts["已登录"].exists)
        avatar.tap()
        XCTAssertTrue(app.textFields["account-login-username"].firstMatch.waitForExistence(timeout: 6),
                      app.debugDescription)
        XCTAssertFalse(app.buttons["账号"].firstMatch.isHittable)
    }

    @MainActor func testAccountNameAndLocalAvatarControlsAppearInProfile() {
        let app = launch(signedIn: true)
        app.openProfile()
        let name = app.staticTexts["Synthetic account"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        let account = app.buttons["账号"].firstMatch
        XCTAssertTrue(account.isHittable)
        account.tap()

        XCTAssertTrue(app.staticTexts["UID 970001"].waitForExistence(timeout: 6))
        let editor = app.buttons["account-avatar-edit"].firstMatch
        XCTAssertTrue(editor.isHittable)
        // Tap the row center, not just the text. Form previously advertised a
        // full-width action but the nested menu only responded on its label.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)).tap()
        let fromFile = app.buttons["account-avatar-file"].firstMatch
        let fromPhoto = app.buttons["account-avatar-photo"].firstMatch
        XCTAssertTrue(fromFile.waitForExistence(timeout: 5))
        XCTAssertTrue(fromPhoto.isHittable)

        fromFile.tap()
        let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
        NativeFilesPickerRegression.cancel(in: app, picker: picker)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(fromPhoto.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["UID 970001"].isHittable, app.debugDescription)
    }

    @MainActor func testAvatarFilesRoundTripRejectsBrokenImageAndRemovesOnRelaunch() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let id = UUID()
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = "1"
        app.launchEnvironment["EH_FIXTURE_AVATAR_FILES"] = id.uuidString
        print("Avatar Files fixture UUID: " + id.uuidString)
        let name = app.staticTexts["Synthetic account"].firstMatch
        let remove = app.buttons["account-avatar-remove"].firstMatch
        let edit = app.buttons["account-avatar-edit"].firstMatch
        let fromFile = app.buttons["account-avatar-file"].firstMatch

        func openEditor() {
            app.launch()
            // Settings > EH > 账号资料与配额 opens the same account page as the
            // profile's 账号 capsule (Android GetProfileScene).
            app.openSettingsPage("eh")
            let account = app.buttons["账号资料与配额"].firstMatch
            app.scrollUntilHittable(account)
            account.tap()
            XCTAssertTrue(name.waitForExistence(timeout: 6))
            XCTAssertTrue(edit.isHittable)
            edit.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)).tap()
            XCTAssertTrue(fromFile.waitForExistence(timeout: 6))
        }

        func choose(_ basename: String) {
            fromFile.tap()
            let picker = app.descendants(matching: .any)["Browse View (Picker)"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
            let file = app.cells.matching(NSPredicate(format: "identifier CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                      basename, basename)).firstMatch
            if !file.waitForExistence(timeout: 2) {
                NativeFilesPickerRegression.openLocalAppFolder(app)
                let label = "00-Avatar-QA-" + String(id.uuidString.prefix(8))
                let folder = app.cells.matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
                XCTAssertTrue(folder.waitForExistence(timeout: 6), app.debugDescription)
                NativeFilesPickerRegression.tapVisibleFile(folder, in: app)
            }
            NativeFilesPickerRegression.tapVisibleFile(file, in: app)
            XCTAssertTrue(picker.waitForNonExistence(timeout: 8), app.debugDescription)
        }

        func avatarIsPink() -> Bool {
            guard name.exists, let cg = app.screenshot().image.cgImage else { return false }
            let rect = name.frame
            // The profile's leading 52-point avatar sits 14 points before
            // the name. Sample its center, clear of the circular clip.
            let x = (rect.minX - 40 - app.frame.minX) * CGFloat(cg.width) / app.frame.width
            let y = (rect.midY + 9 - app.frame.minY) * CGFloat(cg.height) / app.frame.height
            guard let sample = cg.cropping(to: CGRect(x: x.rounded(), y: y.rounded(), width: 1, height: 1))
            else { return false }
            var pixel: [UInt8] = [0, 0, 0, 0]
            pixel.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return pixel[0] > 185 && Int(pixel[0]) > Int(pixel[1]) + 110 && Int(pixel[0]) > Int(pixel[2]) + 95
        }

        openEditor()
        XCTAssertFalse(remove.exists || avatarIsPink())
        choose("avatar-01-valid")
        XCTAssertTrue(remove.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(avatarIsPink(), "The image selected through Files must render as the account avatar.")

        choose("avatar-02-broken")
        let warning = app.buttons["account-avatar-error-ok"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.staticTexts["无法读取此图片。"].exists)
        warning.tap()
        XCTAssertTrue(remove.isHittable)
        XCTAssertTrue(avatarIsPink(), "A bad file must not clear or replace the existing avatar.")

        app.terminate()
        app.launchEnvironment["EH_FIXTURE_AVATAR_REOPEN"] = "1"
        openEditor()
        XCTAssertTrue(remove.isHittable)
        XCTAssertTrue(avatarIsPink(), "The local avatar must survive a cold launch without reseeding.")
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(avatarIsPink())

        app.terminate()
        openEditor()
        XCTAssertFalse(remove.exists || avatarIsPink(), "Removal must also survive a cold launch.")
    }

    @MainActor private func launch(signedIn: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["EH_OFFLINE_UI_FIXTURE"] = "1"
        if signedIn { app.launchEnvironment["EH_FIXTURE_ACCOUNT_PROFILE"] = "1" }
        app.launch()
        return app
    }
}
