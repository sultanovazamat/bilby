import BilbyCore
import Synchronization
import Testing

@testable import BilbyUI

@Suite("Onboarding")
@MainActor
struct SetupModelTests {
    @Test("welcome and transition do not probe audio before the explanation is visible")
    func explainsBeforeChecking() {
        let checks = Mutex(0)
        let model = SetupModel(
            checkAudio: {
                checks.withLock { $0 += 1 }
                return .refused
            },
            openSettings: {}, startListening: {}
        )
        #expect(checks.withLock { $0 } == 0)
        model.advance()
        #expect(model.step == .permission)
        #expect(checks.withLock { $0 } == 0)
        model.stopWatching()
    }

    @Test("an existing audio grant is confirmed on the page, and continues on the next step")
    func existingGrantIsConfirmed() async {
        var openedSettings = false
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: { openedSettings = true }, startListening: {}
        )
        model.advance()
        await model.requestAudioAccess()
        #expect(model.hasAudioAccess)
        #expect(model.step == .permission)
        #expect(!openedSettings)
        model.advance()
        #expect(model.step == .language)
        model.stopWatching()
    }

    @Test("before the first probe the page is neither granted nor refused")
    func unknownBeforeProbe() {
        let model = SetupModel(checkAudio: { .granted }, openSettings: {}, startListening: {})
        model.advance()
        #expect(model.audio == .unknown)
        #expect(!model.canContinue)
        model.stopWatching()
    }

    @Test("with nothing playing, the page explains and lets the user continue without opening Settings")
    func nothingToProbe() async {
        var openedSettings = false
        let model = SetupModel(
            checkAudio: { .nothingToProbe }, openSettings: { openedSettings = true }, startListening: {}
        )
        model.advance()
        await model.requestAudioAccess()
        #expect(model.audio == .nothingToProbe)
        #expect(!model.hasAudioAccess)
        #expect(model.canContinue)
        #expect(!openedSettings)
        model.advance()
        #expect(model.step == .language)
        model.stopWatching()
    }

    @Test("permission cannot be bypassed into a listening session")
    func deniedPermissionBlocksAdvance() {
        var starts = 0
        let model = SetupModel(
            checkAudio: { .refused }, openSettings: {}, startListening: { starts += 1 }
        )
        model.advance()
        #expect(!model.canContinue)
        model.advance()
        model.advance()
        #expect(model.step == .permission)
        #expect(starts == 0)
        model.stopWatching()
    }

    @Test("a grant that exists on arrival is shown as granted, not skipped past")
    func grantOnArrivalIsConfirmed() async {
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            pollInterval: .milliseconds(1)
        )
        model.advance()
        let watching = Task { await model.watchPermission() }
        while !model.hasAudioAccess { await Task.yield() }
        #expect(model.step == .permission)
        model.stopWatching()
        await watching.value
    }

    @Test("permission granted later in Settings also advances automatically")
    func newGrantAdvances() async {
        let checks = Mutex(0)
        let model = SetupModel(
            checkAudio: {
                checks.withLock {
                    $0 += 1
                    return $0 > 1 ? .granted : .refused
                }
            },
            openSettings: {}, startListening: {},
            pollInterval: .milliseconds(1)
        )
        model.advance()
        await model.watchPermission()
        #expect(checks.withLock { $0 } == 2)
        #expect(model.step == .language)
    }

    @Test("a closed permission page cannot prompt or advance")
    func closedPermissionPage() async {
        let checks = Mutex(0)
        let model = SetupModel(
            checkAudio: {
                checks.withLock { $0 += 1 }
                return .granted
            },
            openSettings: {}, startListening: {}
        )
        model.advance()
        model.stopWatching()
        await model.watchPermission()
        await model.requestAudioAccess()
        #expect(checks.withLock { $0 } == 0)
        #expect(model.step == .permission)
    }

    @Test("an unavailable language starts a preparation request and blocks listening")
    func downloadIsRequired() async throws {
        var chosen: String?
        var starts = 0
        let model = makeModel(selectTarget: { chosen = $0 }, startListening: { starts += 1 })
        await reachLanguages(model)
        #expect(model.selectedLanguageCode == "ru")
        #expect(!model.canContinue)
        model.advance()
        #expect(starts == 0)
        model.prepareLanguage()
        let request = try #require(model.preparation)
        #expect(request.code == "ru")
        #expect(!model.canContinue)
        model.completePreparation(request, error: nil)
        #expect(model.canContinue)
        model.advance()
        #expect(model.step == .tryIt)
        #expect(chosen == "ru")
        #expect(starts == 1)
        #expect(model.canContinue)
        model.show("Hello", "Привет")
        #expect(model.caption?.translation == "Привет")
        model.show("Добрый день", nil)
        #expect(model.caption?.source == "Добрый день")
        #expect(model.caption?.translation == nil)
    }

    @Test("the last page can always be left, caption or not")
    func lastPageAlwaysContinues() async {
        let model = makeModel()
        await reachLanguages(model)
        model.selectLanguage("fr")
        model.advance()
        #expect(model.step == .tryIt)
        #expect(model.canContinue)
        #expect(model.isComplete)
    }

    @Test("reaching the language page asks for the recogniser once, and retry asks again")
    func warmsUpOnce() async {
        var warmUps = 0
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: { [.init(code: "fr", name: "French", isInstalled: true)] },
            warmUp: {
                warmUps += 1
                return .preparing(nil)
            }
        )
        model.advance()
        await model.requestAudioAccess()
        model.advance()
        #expect(warmUps == 1)
        #expect(model.readiness == .preparing(nil))
        model.advance()
        #expect(warmUps == 1)
        model.update(readiness: .failed("No network."))
        #expect(model.readiness == .failed("No network."))
        model.retryWarmUp()
        #expect(warmUps == 2)
        #expect(model.readiness == .preparing(nil))
        model.stopWatching()
    }

    @Test("a recogniser that is already warm shows as ready at once")
    func alreadyWarm() async {
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: { [.init(code: "fr", name: "French", isInstalled: true)] },
            warmUp: { .ready }
        )
        model.advance()
        await model.requestAudioAccess()
        model.advance()
        #expect(model.readiness == .ready)
        model.stopWatching()
    }

    @Test("the default language is the first one the system prefers that Apple can translate into")
    func defaultLanguageFromSystem() async {
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: {
                [
                    .init(code: "ru", name: "Russian", isInstalled: false),
                    .init(code: "de", name: "German", isInstalled: false),
                ]
            },
            preferredLanguages: ["en-US", "de-DE", "ru-RU"]
        )
        await reachLanguages(model)
        #expect(model.selectedLanguageCode == "de")
    }

    @Test("an English-only system leaves the choice to the user")
    func englishOnlySystem() async {
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: { [.init(code: "ru", name: "Russian", isInstalled: true)] },
            preferredLanguages: ["en-US", "en-GB"]
        )
        await reachLanguages(model)
        #expect(model.selectedLanguageCode == "")
        #expect(model.selectedLanguage == nil)
        #expect(!model.canContinue)
        model.selectLanguage("ru")
        #expect(model.canContinue)
    }

    @Test("a saved choice beats the system preference")
    func savedChoiceWins() async {
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: {
                [
                    .init(code: "ru", name: "Russian", isInstalled: true),
                    .init(code: "de", name: "German", isInstalled: true),
                ]
            },
            selectedLanguageCode: "ru", preferredLanguages: ["de-DE"]
        )
        await reachLanguages(model)
        #expect(model.selectedLanguageCode == "ru")
    }

    @Test("the login-item checkbox reflects what macOS actually did")
    func loginItem() {
        var recorded: Bool?
        var outcome = LoginItemOutcome.done
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            setOpensAtLogin: {
                recorded = $0
                return outcome
            }
        )
        #expect(!model.opensAtLogin)
        model.setOpensAtLogin(true)
        #expect(model.opensAtLogin)
        #expect(recorded == true)
        #expect(model.loginNote == nil)

        outcome = .needsApproval
        model.setOpensAtLogin(true)
        #expect(model.opensAtLogin)
        #expect(model.loginNote == "macOS needs you to approve this in System Settings → General → Login Items.")

        outcome = .failed
        model.setOpensAtLogin(true)
        #expect(!model.opensAtLogin)
        #expect(model.loginNote == "Bilby couldn’t be added to your login items.")

        outcome = .done
        model.setOpensAtLogin(false)
        #expect(!model.opensAtLogin)
        #expect(model.loginNote == nil)
    }

    @Test("setup opened for a language starts there, finishes there, and hands the language on")
    func startsAtLanguage() async {
        var chosen: String?
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: {
                [
                    .init(code: "fr", name: "French", isInstalled: true),
                    .init(code: "de", name: "German", isInstalled: true),
                ]
            },
            selectTarget: { chosen = $0 },
            selectedLanguageCode: "fr", startingAt: .language
        )
        #expect(model.step == .language)
        #expect(model.finishesAfterLanguage)
        #expect(!model.isComplete)
        await model.loadLanguages()
        model.selectLanguage("de")
        #expect(model.canContinue)
        model.finish()
        #expect(chosen == "de")
        #expect(!model.isComplete)
    }

    @Test("finishing at the language page with nothing installed hands nothing on")
    func finishWithoutInstalledLanguage() async {
        var chosen: String?
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {},
            loadLanguages: { [.init(code: "ru", name: "Russian", isInstalled: false)] },
            selectTarget: { chosen = $0 },
            selectedLanguageCode: "ru", startingAt: .language
        )
        await model.loadLanguages()
        model.finish()
        #expect(chosen == nil)
    }

    @Test("an installed language continues without a download")
    func installedLanguage() async {
        let model = makeModel()
        await reachLanguages(model)
        model.selectLanguage("fr")
        #expect(model.canContinue)
        model.prepareLanguage()
        #expect(model.preparation == nil)
        model.advance()
        #expect(model.step == .tryIt)
    }

    @Test("failed downloads can be retried and stale completions are ignored")
    func retryDownload() async throws {
        let model = makeModel()
        await reachLanguages(model)
        model.prepareLanguage()
        let first = try #require(model.preparation)
        model.prepareLanguage()
        #expect(model.preparation == first)
        model.completePreparation(first, error: "Download cancelled. Try again.")
        #expect(model.languageError != nil)
        #expect(!model.canContinue)
        model.prepareLanguage()
        let retry = try #require(model.preparation)
        #expect(retry != first)
        model.completePreparation(first, error: nil)
        #expect(!model.canContinue)
        model.completePreparation(retry, error: nil)
        #expect(model.canContinue)
        #expect(model.languageError == nil)
    }

    @Test("changing languages cancels preparation without accepting its late result")
    func changeDuringDownload() async throws {
        let model = makeModel()
        await reachLanguages(model)
        model.prepareLanguage()
        let request = try #require(model.preparation)
        model.selectLanguage("fr")
        model.completePreparation(request, error: nil)
        model.selectLanguage("ru")
        #expect(!model.canContinue)
        #expect(model.preparation == nil)
    }

    @Test("cancelling a download leaves the same language retryable")
    func cancelDownload() async throws {
        let model = makeModel()
        await reachLanguages(model)
        model.prepareLanguage()
        let cancelled = try #require(model.preparation)
        model.cancelPreparation()
        model.completePreparation(cancelled, error: nil)
        #expect(!model.canContinue)
        model.prepareLanguage()
        let retry = try #require(model.preparation)
        #expect(retry.code == cancelled.code)
        #expect(retry.id != cancelled.id)
    }

    @Test("closing setup cancels pending work and ignores late callbacks")
    func closeDuringDownload() async throws {
        let model = makeModel()
        await reachLanguages(model)
        model.prepareLanguage()
        let request = try #require(model.preparation)
        model.stopWatching()
        model.completePreparation(request, error: nil)
        model.advance()
        #expect(model.preparation == nil)
        #expect(model.step == .language)
        #expect(!model.canContinue)
    }

    @Test("an empty language list offers retry instead of proceeding")
    func emptyLanguages() async {
        let model = SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: {}, loadLanguages: { [] }
        )
        await reachLanguages(model)
        #expect(!model.canContinue)
        #expect(model.languageError != nil)
        #expect(!model.isLoadingLanguages)
    }

    @Test("a repeated page appearance preserves download errors and the loaded choices")
    func repeatedLanguageAppearance() async throws {
        let model = makeModel()
        await reachLanguages(model)
        model.prepareLanguage()
        let request = try #require(model.preparation)
        model.completePreparation(request, error: "Download failed. Try again.")
        await model.loadLanguages()
        #expect(model.languageError == "Download failed. Try again.")
        #expect(model.selectedLanguageCode == "ru")
        #expect(!model.canContinue)
    }

    private func makeModel(
        selectTarget: @escaping (String) -> Void = { _ in },
        startListening: @escaping () -> Void = {}
    ) -> SetupModel {
        SetupModel(
            checkAudio: { .granted }, openSettings: {}, startListening: startListening,
            loadLanguages: {
                [
                    .init(code: "ru", name: "Russian", isInstalled: false),
                    .init(code: "fr", name: "French", isInstalled: true),
                ]
            }, selectTarget: selectTarget, selectedLanguageCode: "ru"
        )
    }

    /// Permission granted before the page opened is confirmed, not skipped —
    /// that page is where Bilby says it lives in the menu bar — so reaching
    /// the language step takes an explicit step forward.
    private func reachLanguages(_ model: SetupModel) async {
        model.advance()
        await model.requestAudioAccess()
        model.advance()
        await model.loadLanguages()
    }
}
