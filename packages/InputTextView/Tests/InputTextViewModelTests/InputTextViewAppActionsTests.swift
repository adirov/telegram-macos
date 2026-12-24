import XCTest
import AppAnalytics
import InputView
import PlatformServices
import TelegramContext
import TelegramCore
@testable import InputTextView

final class InputTextViewAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.inputTextViewShowTranslate)
        AppActions.unregister(.inputTextViewShowPremiumBoarding)
        AppActions.unregister(.inputTextViewSelectDate)
        super.tearDown()
    }

    func testInputTextViewAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PlatformWindow, String?, ChatTextInputState, AnalyticsContext, (ChatTextInputState) -> Void), Void>.inputTextViewShowTranslate.name, "inputTextView.showTranslate")
        AppActions.register(.inputTextViewShowTranslate) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowTranslate))
    }

    func testPremiumBoardingAndDateActionsHaveTheirOwnKeys() {
        XCTAssertEqual(AppAction<(PlatformWindow, AnalyticsContext), Void>.inputTextViewShowPremiumBoarding.name, "inputTextView.showPremiumBoarding")
        XCTAssertEqual(AppAction<(window: PlatformWindow, date: Date, title: String, doneTitle: String, selected: (Date) -> Void), Void>.inputTextViewSelectDate.name, "inputTextView.selectDate")
        AppActions.register(.inputTextViewShowPremiumBoarding) { _, _ in }
        AppActions.register(.inputTextViewSelectDate) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowPremiumBoarding))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewSelectDate))
    }
}
