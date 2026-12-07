import XCTest
@testable import DisplayDomain

final class DisplayActivityTests: XCTestCase {
    func testAnAwakeDisplayIsAnActiveSurface() {
        XCTAssertTrue(DisplayActivity.isActiveSurface(cgIsActive: true, cgIsAsleep: false))
    }

    /// The regression that mattered: `CGDisplayIsActive` reads false while a display sleeps. Taken
    /// literally, an idle Mac looks like a Mac with zero displays — the always-one-active safety net
    /// then "recovers" a display the user deliberately turned off and clears the ledger remembering
    /// it, so the next real disconnect has nothing to restore and the user is left with no screen.
    func testASleepingDisplayStillCountsAsAnActiveSurface() {
        XCTAssertTrue(DisplayActivity.isActiveSurface(cgIsActive: false, cgIsAsleep: true))
    }

    func testASleepingDisplayThatAlsoReportsActiveIsActive() {
        XCTAssertTrue(DisplayActivity.isActiveSurface(cgIsActive: true, cgIsAsleep: true))
    }

    /// Neither active nor asleep: an online display that is not a usable surface (e.g. a mirrored
    /// secondary). The safety net may legitimately treat this as "not a surface of its own".
    func testAnInactiveAwakeDisplayIsNotAnActiveSurface() {
        XCTAssertFalse(DisplayActivity.isActiveSurface(cgIsActive: false, cgIsAsleep: false))
    }

    // MARK: - macOS's phantom display

    /// Captured from real hardware the moment the last external was unplugged while the built-in
    /// was disabled: macOS substitutes a placeholder rather than reporting zero displays, so the
    /// safety net's "nothing is active" condition could never become true and the user was left
    /// staring at a dark screen.
    func testTheMacOSPlaceholderIsRecognised() {
        XCTAssertTrue(DisplayActivity.isVirtualPlaceholder(
            vendorNumber: 1_970_170_734,   // "unkn"
            modelNumber: 1_986_622_068,    // "virt"
            modeCount: 1))
    }

    func testTheVendorAndModelTagsSpellUnknownAndVirtual() {
        XCTAssertEqual(DisplayActivity.placeholderVendor, 1_970_170_734)
        XCTAssertEqual(DisplayActivity.placeholderModel, 1_986_622_068)
    }

    /// A single reported mode is the corroborating signal — real panels report dozens.
    func testASingleModeDisplayIsTreatedAsAPlaceholder() {
        XCTAssertTrue(DisplayActivity.isVirtualPlaceholder(
            vendorNumber: 19_501, modelNumber: 3_383, modeCount: 1))
    }

    /// The real external captured alongside the phantom: 48 modes, genuine vendor/model.
    func testARealExternalIsNotAPlaceholder() {
        XCTAssertFalse(DisplayActivity.isVirtualPlaceholder(
            vendorNumber: 19_501, modelNumber: 3_383, modeCount: 48))
    }

    /// The real built-in captured in the same run: 60 modes.
    func testARealBuiltInIsNotAPlaceholder() {
        XCTAssertFalse(DisplayActivity.isVirtualPlaceholder(
            vendorNumber: 1_552, modelNumber: 41_054, modeCount: 60))
    }

    // MARK: - Screen Sharing Virtual Display

    /// Captured live on an M4 Mac mini under High Performance Screen Sharing: vendor "aapl"
    /// (`0x6161706c`), model `0x1234`, 18 HiDPI/scaled modes. It is a virtual display with no DDC
    /// bus, yet unlike the headless phantom it IS a visible remote screen.
    func testScreenSharingVirtualDisplayIsVirtualButNotAHeadlessPlaceholder() {
        XCTAssertEqual(DisplayActivity.screenSharingVendor, 1_633_775_724)
        XCTAssertEqual(DisplayActivity.screenSharingModel, 4_660)
        XCTAssertTrue(DisplayActivity.isScreenSharingVirtualDisplay(
            vendorNumber: 1_633_775_724, modelNumber: 4_660))
        XCTAssertTrue(DisplayActivity.isVirtualDisplay(
            vendorNumber: 1_633_775_724, modelNumber: 4_660, modeCount: 18))
        XCTAssertFalse(DisplayActivity.isVirtualPlaceholder(
            vendorNumber: 1_633_775_724, modelNumber: 4_660, modeCount: 18))
    }

    func testPhysicalDisplaysAreNotScreenSharingVirtualDisplays() {
        // Lenovo Y34wz-30 (LEN / 0x67B0, 90 modes) and real Apple hardware ("APP" = 0x0610).
        XCTAssertFalse(DisplayActivity.isVirtualDisplay(
            vendorNumber: 0x30AE, modelNumber: 0x67B0, modeCount: 90))
        XCTAssertFalse(DisplayActivity.isVirtualDisplay(
            vendorNumber: 0x0610, modelNumber: 0x1234, modeCount: 40))
    }

    func testObservationPhysicalExternalAndVirtualPredicates() {
        let builtIn = DisplayObservation(
            recordID: .init(rawValue: "builtin"), isActive: true,
            transport: .internalPanel, displayClass: .builtIn, generation: .initial)
        let physicalExternal = DisplayObservation(
            recordID: .init(rawValue: "lenovo"), isActive: true,
            transport: .unknown, displayClass: .external, generation: .initial)
        let phantom = DisplayObservation(
            recordID: .init(rawValue: "phantom"), isActive: true,
            transport: .virtual, displayClass: .virtual, generation: .initial)
        let screenSharing = DisplayObservation(
            recordID: .init(rawValue: "ssvd"), isActive: true,
            transport: .virtual, displayClass: .external, generation: .initial)

        XCTAssertFalse(builtIn.isVirtual)
        XCTAssertFalse(builtIn.isPhysicalExternal)

        XCTAssertFalse(physicalExternal.isVirtual)
        XCTAssertTrue(physicalExternal.isPhysicalExternal)

        XCTAssertTrue(phantom.isVirtual)
        XCTAssertFalse(phantom.isPhysicalExternal)

        XCTAssertTrue(screenSharing.isVirtual)
        XCTAssertFalse(screenSharing.isPhysicalExternal)
    }
}
