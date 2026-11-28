// 手動背景除去と背景ぼかしマスクの画面が、依存と画像を画面を開くたびに1回だけ作り・受け取り、再描画では作り直さないことを確かめる。
// 作る関数と管理役への問い合わせは、StateObject が ViewModel を作る式の中でだけ呼ばれる、という前提を実際の表示で確認する。

import SwiftUI
import XCTest
@testable import GLogo

final class MaskEditingScreenDependencyTests: XCTestCase {
    @MainActor
    func test_manualRemovalScreen_createsDependenciesPerOpen() throws {
        let counter = ScreenFactoryCounter()
        let element = try makeElement()

        // 元画像が取れるので、表示画像は求めない（元画像 ?? 表示画像 の順序）。
        let perOpen = Counts(removers: 1, resolvers: 1, blurUseCases: 0, originalImages: 1, displayImages: 0)
        try assertCreatesPerOpen(counter: counter, perOpen: perOpen) {
            ManualBackgroundRemovalView(
                imageElement: element,
                renderSessions: counter.renderSessions,
                makeBackgroundRemover: counter.makeBackgroundRemover,
                makeImageSourceResolver: counter.makeImageSourceResolver
            )
        }
    }

    @MainActor
    func test_blurMaskScreen_createsDependenciesPerOpen() throws {
        let counter = ScreenFactoryCounter()
        let element = try makeElement()

        let perOpen = Counts(removers: 1, resolvers: 1, blurUseCases: 1, originalImages: 1, displayImages: 0)
        try assertCreatesPerOpen(counter: counter, perOpen: perOpen) {
            BackgroundBlurMaskEditView(
                imageElement: element,
                renderSessions: counter.renderSessions,
                initialMaskData: nil,
                blurRadius: 6,
                makeManualBackgroundBlurUseCase: counter.makeManualBackgroundBlurUseCase,
                makeBackgroundRemover: counter.makeBackgroundRemover,
                makeImageSourceResolver: counter.makeImageSourceResolver,
                onComplete: { _ in }
            )
        }
    }

    // MARK: - 検証

    @MainActor
    private func assertCreatesPerOpen(
        counter: ScreenFactoryCounter,
        perOpen: Counts,
        makeScreen: () -> some View,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var windows: [UIWindow] = []
        defer { windows.forEach { $0.isHidden = true } }

        _ = makeScreen()
        XCTAssertEqual(counter.counts, Counts(), "画面の値を作るだけでは、作らず受け取らない", file: file, line: line)

        let host = show(makeScreen(), in: &windows)
        XCTAssertEqual(counter.counts, perOpen, "開いたときに1回だけ作り、受け取る", file: file, line: line)

        // 親の再描画で画面の値が作り直されても、保持中の ViewModel の依存と画像は作り直さない。
        host.rootView = makeScreen()
        settle(host.view)
        XCTAssertEqual(counter.counts, perOpen, "再描画では作り直さず、受け取り直さない", file: file, line: line)

        // 閉じて開き直すと、新しい画面の分を作り、受け取る。
        _ = show(makeScreen(), in: &windows)
        XCTAssertEqual(counter.counts, perOpen.doubled, "開き直すと新しく作り、受け取る", file: file, line: line)
    }

    @MainActor
    private func show<Screen: View>(_ screen: Screen, in windows: inout [UIWindow]) -> UIHostingController<Screen> {
        let host = UIHostingController(rootView: screen)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        windows.append(window)
        settle(host.view)
        return host
    }

    /// 表示の更新を反映させる。
    @MainActor
    private func settle(_ view: UIView) {
        view.setNeedsLayout()
        view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private func makeElement() throws -> ImageElement {
        try ImageElementFactory().makeElement(imageData: XCTUnwrap(snapshotImage(.red).pngData()))
    }
}

// MARK: - 記録用

private struct Counts: Equatable {
    var removers = 0
    var resolvers = 0
    var blurUseCases = 0
    /// 管理役に元画像を問い合わせた回数
    var originalImages = 0
    /// 管理役に表示画像を問い合わせた回数
    var displayImages = 0

    var doubled: Counts {
        Counts(removers: removers * 2, resolvers: resolvers * 2, blurUseCases: blurUseCases * 2,
               originalImages: originalImages * 2, displayImages: displayImages * 2)
    }
}

/// 画面用の「作る関数」が呼ばれた回数と、管理役への画像の問い合わせの回数を数える。
@MainActor
private final class ScreenFactoryCounter {
    /// 画面に渡す管理役。元画像を返すので、手動背景除去は表示画像を求めない。
    let renderSessions = RenderSessionSpy(original: snapshotImage(.red))
    private var factoryCounts = Counts()

    var counts: Counts {
        var counts = factoryCounts
        counts.originalImages = renderSessions.count(of: .originalImage)
        counts.displayImages = renderSessions.count(of: .displayImage)
        return counts
    }

    func makeBackgroundRemover() -> any BackgroundRemovalProcessing {
        factoryCounts.removers += 1
        return AppComposition.makeBackgroundRemover()
    }

    func makeImageSourceResolver() -> any ImageSourceResolving {
        factoryCounts.resolvers += 1
        return OriginalImageResolver()
    }

    func makeManualBackgroundBlurUseCase() -> ManualBackgroundBlurUseCase {
        factoryCounts.blurUseCases += 1
        return AppComposition.makeManualBackgroundBlurUseCase()
    }
}

/// 編集用画像として元画像をそのまま返す。アセットの読み込みやキャッシュに触れない。
private struct OriginalImageResolver: ImageSourceResolving {
    func resolveOriginalImage(imageData: Data?, fileName _: String?, url _: URL?, path _: String?) -> UIImage? {
        imageData.flatMap(UIImage.init(data:))
    }

    func resolveEditingImage(identifier _: String?, fileName _: String?, originalPath _: String?,
                             originalImageProvider: () -> UIImage?, proxyTargetLongSide _: CGFloat,
                             highResThresholdMP _: CGFloat) -> UIImage?
    {
        originalImageProvider()
    }
}
