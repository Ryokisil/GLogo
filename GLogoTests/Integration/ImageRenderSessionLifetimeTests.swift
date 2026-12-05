// エディタでの画像要素と描画のキャッシュの寿命（削除・Undo・履歴の上限・Redo の履歴の破棄・メモリ警告）の振る舞いを固定する。
// 第21回で所有を管理役へ移したあとも同じ期待値で成り立つ。第22回で、メモリ警告のときに削除した要素のキャッシュも消す形に変えた
// （変わったのはメモリ警告のテストの期待値だけ。そのあとの Undo の表示が変わらないことも、ここで確かめる）。
// 2026-12-05 に、削除・追加の Undo・削除の Redo でプロジェクトから外れた要素の、作り直せるキャッシュを、その操作で手放す形に変えた。
// キャッシュは、エディタが持つ管理役（同じインスタンス）で観察する（第20回で、要素の API から移した）。

import UIKit
import XCTest
@testable import GLogo

@MainActor
final class ImageRenderSessionLifetimeTests: XCTestCase {
    /// 削除した要素は削除のイベントが持つ。作り直せるキャッシュは削除の操作で手放し（2026-12-05）、Undo では同じインスタンスが戻って、
    /// 表示画像を作り直す。データを持ち元画像がキャッシュにある要素なので、4種類とも手放す。セッションは表に残る（要素が生きているため）。
    func test_delete_releasesCacheKeepsElement() throws {
        let editor = EditorViewModel(project: LogoProject())
        weak var weakImage: ImageElement?
        do {
            let image = try makeImage(in: editor)
            weakImage = image
            editor.addElement(image)
            warmAll(image, editor.sessionStore)
            assertWarm(image, editor.sessionStore, "削除の前")
            editor.selectElement(image)
            editor.deleteSelectedElement()
        }
        let deleted = try XCTUnwrap(weakImage, "削除のイベントが要素を持つ")
        assertReleasedCache(deleted, editor.sessionStore, "削除の直後")

        editor.undo()

        XCTAssertTrue(editor.project.elements.contains { $0 === deleted }, "削除の Undo は同じインスタンスを戻す")
        XCTAssertNotNil(editor.renderSessions.displayImage(of: deleted), "戻した要素は表示画像を作り直す")
        XCTAssertNotNil(editor.sessionStore.cachedRenderedImage(of: deleted), "作り直した表示画像をキャッシュする")
    }

    /// メモリ警告では、プロジェクトにある要素に加えて、削除した要素（履歴が持つ）のキャッシュも消す（第22回で変えた）。
    /// 削除した要素は、データを持ち元画像がキャッシュにあるため、元画像を含めて消す。セッションは表に残る（要素が生きているため）。
    func test_memoryWarning_releasesDeletedElementCache() async throws {
        let released = expectation(description: "メモリ警告の処理の終了")
        let defaultService = ReleaseSignalingPreviewService { released.fulfill() }
        let editor = EditorViewModel(project: LogoProject(), dependencies: .live(previewService: defaultService))
        let kept = try makeImage(in: editor)
        let deleted = try makeImage(in: editor)
        editor.addElement(kept)
        editor.addElement(deleted)
        XCTAssertNotNil(editor.renderSessions.displayImage(of: kept))
        XCTAssertNotNil(editor.renderSessions.displayImage(of: deleted))
        XCTAssertNotNil(editor.sessionStore.instantPreview(of: deleted), "プロキシとプレビュー元画像もキャッシュに載せる")
        editor.selectElement(deleted)
        editor.deleteSelectedElement()
        // 削除で外れた要素のキャッシュは手放す（2026-12-05）。警告での解放を見分けられるよう、削除のあとに4種類を載せ直す。
        warmAll(deleted, editor.sessionStore)
        let warmed = try XCTUnwrap(editor.sessionStore.cachedImages(of: deleted))
        XCTAssertTrue(
            warmed.renderedImage != nil && warmed.originalImage != nil && warmed.proxyImage != nil && warmed.previewBaseImage != nil,
            "警告の前は、削除した要素の4種類がキャッシュにある"
        )

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        // 既定の描画サービスは、要素のキャッシュをすべて消したあとで解放される。
        await fulfillment(of: [released], timeout: 2)

        XCTAssertNil(editor.sessionStore.cachedRenderedImage(of: kept), "プロジェクトにある要素のキャッシュは消える")
        let deletedCache = try XCTUnwrap(editor.sessionStore.cachedImages(of: deleted), "削除した要素のセッションは表に残る")
        XCTAssertNil(deletedCache.renderedImage, "削除した要素の表示画像も消える")
        XCTAssertNil(deletedCache.originalImage, "削除した要素の元画像も消える")
        XCTAssertNil(deletedCache.proxyImage)
        XCTAssertNil(deletedCache.previewBaseImage)
    }

    /// 削除のイベントが履歴の上限（100件）で押し出されると、削除した要素はキャッシュごと解放される。
    func test_historyOverflow_releasesDeletedElement() throws {
        let editor = EditorViewModel(project: LogoProject())
        weak var weakImage: ImageElement?
        do {
            let image = try makeImage(in: editor)
            weakImage = image
            editor.addElement(image)
            XCTAssertNotNil(editor.renderSessions.displayImage(of: image))
            editor.selectElement(image)
            editor.deleteSelectedElement()
        }

        for index in 0 ..< 99 {
            editor.updateProjectName("name\(index)")
        }
        XCTAssertNotNil(weakImage, "上限に達するまでは、削除のイベントが持つ")

        editor.updateProjectName("name99")
        XCTAssertNil(weakImage, "削除のイベントが押し出されると解放される")
    }

    /// 追加を Undo した要素は Redo の履歴が持ち、新しい操作で Redo の履歴が消えると解放される。
    func test_newEventAfterUndoAdd_releasesElement() throws {
        let editor = EditorViewModel(project: LogoProject())
        weak var weakImage: ImageElement?
        do {
            let image = try makeImage(in: editor)
            weakImage = image
            editor.addElement(image)
            XCTAssertNotNil(editor.renderSessions.displayImage(of: image))
        }

        editor.undo()
        XCTAssertNotNil(weakImage, "追加の Undo のあとは、Redo の履歴が持つ")
        XCTAssertNil(weakImage.flatMap { editor.sessionStore.cachedRenderedImage(of: $0) }, "外れた要素の表示画像は手放す（2026-12-05）")

        editor.updateProjectName("other")
        XCTAssertNil(weakImage, "新しい操作で Redo の履歴が消えると解放される")
    }

    /// 削除そのものは編集中の状態を終えない（画面では、選択の解除を受けた編集パネルが終える）。
    func test_delete_keepsEditingState() throws {
        let editor = EditorViewModel(project: LogoProject())
        let image = try makeImage(in: editor)
        editor.addElement(image)
        editor.sessionStore.startEditing(image)
        editor.selectElement(image)
        editor.deleteSelectedElement()
        editor.undo()

        XCTAssertNotNil(editor.renderSessions.displayImage(of: image))
        XCTAssertNil(editor.sessionStore.cachedRenderedImage(of: image), "戻した要素は編集中のままで、表示画像をキャッシュしない（即時プレビューを返す）")
    }

    // MARK: - メモリ警告のあとの削除の Undo

    // 第22回で、メモリ警告のときにプロジェクトにない要素のキャッシュも消す。消したあとの Undo で表示が変わらないことを、
    // 削除した要素のキャッシュを残す今のコードで先に固定する（取り直して同じ画像に戻らない元画像・プロキシは、消さない範囲にする）。

    /// データを持つ要素は、メモリ警告のあとに削除を Undo しても、削除の前と同じ色で表示する。
    func test_memoryWarningUndo_dataSource_keepsPixels() async throws {
        let (editor, signal) = makeSignalingEditor()
        let image = try makeImage(in: editor)
        editor.addElement(image)
        let before = try XCTUnwrap(editor.renderSessions.displayImage(of: image))
        editor.selectElement(image)
        editor.deleteSelectedElement()

        await signal.postWarningAndWait(in: self)
        editor.undo()

        let after = try XCTUnwrap(editor.renderSessions.displayImage(of: image))
        XCTAssertEqual(after.size, before.size)
        XCTAssertEqual(centerColor(of: after), centerColor(of: before))
        assertRed(after, "削除の前と同じ色")
    }

    /// ファイルを参照する要素（パス・ファイル URL・絶対パスのファイル名）は、メモリ警告のあとにファイルが変わったり消えたりしても、
    /// 削除の Undo では、削除の前の元画像で表示する（ファイルを読み直さない）。データも持つ要素（保存データの復元では両方の
    /// キーが入りうる）も同じ。取得先は、ファイルの参照をデータより先に使う。
    /// ファイル名の組み合わせは、`UIImage(named:)` がシステムのキャッシュから前の画像を返すことがあり、元画像まで消しても
    /// ここでは違いが出ないことがある（第22回の変異確認）。ファイル名を残す範囲に入れる判定は、ImageCacheReleaseUseCaseTests で守る。
    func test_memoryWarningUndo_externalSources_keepOriginal() async throws {
        let redData = try XCTUnwrap(snapshotImage(.red).pngData())
        for source in ExternalSource.allCases {
            for change in FileChange.allCases {
                for hasData in [false, true] {
                    try await assertUndoKeepsOriginal(source, change, data: hasData ? redData : nil)
                }
            }
        }
    }

    /// 1つの組み合わせで、表示 → 削除 → メモリ警告 → ファイルの変化 → Undo のあとも、削除の前の元画像で表示することを確かめる。
    /// 表示できなかった場合も失敗を記録して戻るだけにし、ほかの組み合わせを止めない（投げるのはファイルの準備の失敗だけ）。
    private func assertUndoKeepsOriginal(_ source: ExternalSource, _ change: FileChange, data: Data?) async throws {
        let label = "\(source)・\(change)・データ\(data == nil ? "なし" : "あり")"
        let fileURL = try writeTemporaryImage(.red)
        let (editor, signal) = makeSignalingEditor()
        let image = ImageElement(
            source: source.imageSource(fileURL), size: CGSize(width: 32, height: 24),
            sourceResolver: ImageSourceResolver(), previewService: ImagePreviewService.shared
        )
        image.imageData = data
        editor.addElement(image)
        guard let before = editor.renderSessions.displayImage(of: image) else {
            return XCTFail("\(label)：削除の前に表示できない")
        }
        assertRed(before, "\(label)：削除の前")
        editor.selectElement(image)
        editor.deleteSelectedElement()

        await signal.postWarningAndWait(in: self)
        switch change {
        case .modified: try XCTUnwrap(snapshotImage(.green).pngData()).write(to: fileURL)
        case .removed: try FileManager.default.removeItem(at: fileURL)
        }
        editor.undo()

        guard let after = editor.renderSessions.displayImage(of: image) else {
            return XCTFail("\(label)：Undo のあとに表示できない（ファイルを読み直した）")
        }
        assertRed(after, "\(label)：削除の前の元画像で表示する")
    }

    /// 元画像が取れず、プロキシだけを外部（プロキシのファイル）から取れた要素は、メモリ警告のあとに削除を Undo しても、
    /// プロキシを取り直さない（プロキシのファイルが変わっていても、削除の前と同じプロキシで表示する）。
    func test_memoryWarningUndo_proxyOnly_keepsProxy() async throws {
        let (editor, signal) = makeSignalingEditor()
        let source = ProxyOnlySource(proxy: snapshotImage(.red))
        let image = ImageElement(
            source: .data(Data([1])), size: CGSize(width: 32, height: 24),
            sourceResolver: source, previewService: ImagePreviewService.shared
        )
        editor.addElement(image)
        editor.sessionStore.startEditing(image)
        XCTAssertNotNil(editor.renderSessions.displayImage(of: image), "編集中は、プロキシから即時プレビューを作る")
        XCTAssertEqual(source.editingCalls, 1)
        editor.selectElement(image)
        editor.deleteSelectedElement()

        await signal.postWarningAndWait(in: self)
        source.proxy = snapshotImage(.green)
        editor.undo()

        let after = try XCTUnwrap(editor.renderSessions.displayImage(of: image))
        XCTAssertEqual(source.editingCalls, 1, "プロキシは取り直さない")
        assertRed(after, "削除の前のプロキシで表示する")
    }

    // MARK: - 履歴の操作で外れた要素のキャッシュ（2026-12-05）

    // 削除・追加の Undo・削除の Redo でプロジェクトから外れた要素の、作り直せるキャッシュを、その操作の中で手放す。範囲は、メモリ警告の
    // ときのプロジェクトにない要素と同じ（ImageCacheReleaseUseCase の規則）。外れたかはインスタンスで見分け、セッションのない要素には
    // 何もしない。

    /// 削除を Undo して描き直した表示画像は、削除の前と画素まで同じ（編集値を加え、フル品質のフィルターを通す要素）。
    func test_deleteUndo_redrawsSamePixels() throws {
        let editor = EditorViewModel(project: LogoProject())
        let image = try ImageElementFactory().makeElement(imageData: twoColorImageData(), canvasSize: editor.project.canvasSize)
        image.brightnessAdjustment = 0.2
        image.saturationAdjustment = 1.3
        editor.addElement(image)
        let before = try XCTUnwrap(editor.renderSessions.displayImage(of: image))
        editor.selectElement(image)
        editor.deleteSelectedElement()
        editor.undo()

        let after = try XCTUnwrap(editor.renderSessions.displayImage(of: image))
        XCTAssertEqual(pixels(of: after), pixels(of: before), "削除の前と同じ画素")
    }

    /// 手放すのは、その操作で外れた要素だけ。プロジェクトにある要素と、前に削除した要素（キャッシュを載せ直しておく）のキャッシュは消さない。
    func test_delete_keepsOtherElementsCaches() throws {
        let editor = EditorViewModel(project: LogoProject())
        let kept = try makeImage(in: editor)
        let earlier = try makeImage(in: editor)
        let target = try makeImage(in: editor)
        for image in [kept, earlier, target] {
            editor.addElement(image)
        }
        editor.selectElement(earlier)
        editor.deleteSelectedElement()
        for image in [kept, earlier, target] {
            warmAll(image, editor.sessionStore)
        }

        editor.selectElement(target)
        editor.deleteSelectedElement()

        assertWarm(kept, editor.sessionStore, "プロジェクトにある要素")
        assertWarm(earlier, editor.sessionStore, "前に削除した要素")
    }

    /// 一度も描画していない要素は、追加の Undo・削除・削除の Redo で外れても、セッションを作らない（手放すためにセッションを作らない）。
    func test_undrawnLeaving_registersNoSession() throws {
        let project = LogoProject()
        let store = ImageRenderSessionStore()
        let history = EditorHistory(project: project, renderSessions: store)
        let image = try ImageElementFactory().makeElement(imageData: XCTUnwrap(snapshotImage(.red).pngData()))
        history.recordAndApply(ElementAddedEvent(element: image))
        history.undo()
        XCTAssertFalse(store.hasSession(for: image), "追加の Undo")
        history.redo()
        history.recordAndApply(ElementRemovedEvent(element: image, index: 0))
        XCTAssertFalse(store.hasSession(for: image), "削除")
        history.undo()
        history.redo()
        XCTAssertFalse(store.hasSession(for: image), "削除の Redo")
        XCTAssertEqual(store.registeredSessionCount, 0)
    }

    /// 追加の Undo と削除の Redo でも、外れた要素のキャッシュを手放す（外れる操作のたびに、直前に4種類を載せておく）。
    func test_undoAddAndRedoDelete_releaseCaches() throws {
        let project = LogoProject()
        let store = ImageRenderSessionStore()
        let history = EditorHistory(project: project, renderSessions: store)
        let image = try ImageElementFactory().makeElement(imageData: XCTUnwrap(snapshotImage(.red).pngData()))
        history.recordAndApply(ElementAddedEvent(element: image))

        warmAll(image, store)
        history.undo()
        assertReleasedCache(image, store, "追加の Undo")

        history.redo()
        history.recordAndApply(ElementRemovedEvent(element: image, index: 0))
        history.undo()
        warmAll(image, store)
        assertWarm(image, store, "削除の Undo で戻ったあと")
        history.redo()
        assertReleasedCache(image, store, "削除の Redo")
    }

    /// ファイルを参照する要素は、削除で表示画像とプレビュー元画像だけを手放し、すでにある元画像とプロキシは失わない。
    /// 削除の前に元画像がキャッシュにあることを確かめる。Undo のあとは、取得先を呼び直さず、削除の前の元画像（赤）で描く
    /// （ファイルを緑に書き換えても）。初めから元画像がキャッシュにない場合までは保証しない（メモリ警告のあとの既存のテストの範囲）。
    func test_delete_fileSource_keepsCachedOriginal() throws {
        let fileURL = try writeTemporaryImage(.red)
        let resolver = CountingResolver()
        let editor = EditorViewModel(project: LogoProject())
        let image = ImageElement(
            source: .path(fileURL.path), size: CGSize(width: 32, height: 24),
            sourceResolver: resolver, previewService: ImagePreviewService.shared
        )
        editor.addElement(image)
        warmAll(image, editor.sessionStore)
        let before = try XCTUnwrap(editor.sessionStore.cachedImages(of: image))
        XCTAssertNotNil(before.originalImage, "削除の前に元画像がキャッシュにある")
        editor.selectElement(image)
        editor.deleteSelectedElement()

        let cache = try XCTUnwrap(editor.sessionStore.cachedImages(of: image))
        XCTAssertTrue(cache.originalImage === before.originalImage, "元画像は残す")
        XCTAssertTrue(cache.proxyImage === before.proxyImage, "プロキシは残す")
        XCTAssertNil(cache.renderedImage, "表示画像は手放す")
        XCTAssertNil(cache.previewBaseImage, "プレビュー元画像は手放す")

        try XCTUnwrap(snapshotImage(.green).pngData()).write(to: fileURL)
        let calls = resolver.calls
        editor.undo()
        let after = try XCTUnwrap(editor.renderSessions.displayImage(of: image))
        XCTAssertEqual(resolver.calls, calls, "取得先を呼び直さない")
        assertRed(after, "削除の前の元画像で描く")
    }

    /// 外れたかは、ID ではなくインスタンスで見分ける。同じ ID の別のインスタンスがプロジェクトに残っても、外れたインスタンスのキャッシュは
    /// 手放し、残ったインスタンスのキャッシュは消さない（ID で比べると、操作の前後に同じ ID があるため、外れていないと見なす入力）。
    func test_sameIDInstance_releasedWhenLeaving() throws {
        let project = LogoProject()
        let store = ImageRenderSessionStore()
        let history = EditorHistory(project: project, renderSessions: store)
        let original = try ImageElementFactory().makeElement(imageData: XCTUnwrap(snapshotImage(.red).pngData()))
        let replacement = try ImageElementFactory().makeElement(imageData: XCTUnwrap(snapshotImage(.blue).pngData()))
        replacement.id = original.id
        history.recordAndApply(ElementAddedEvent(element: original))
        warmAll(original, store)
        warmAll(replacement, store)

        history.recordAndApply(InstanceSwapEvent(old: original, new: replacement))

        assertReleasedCache(original, store, "外れたインスタンス")
        assertWarm(replacement, store, "残った同じ ID のインスタンス")
    }

    // MARK: - 補助

    /// 4種類（元画像・プロキシ・プレビュー元画像・表示画像）をキャッシュに載せる。
    private func warmAll(_ image: ImageElement, _ store: ImageRenderSessionStore) {
        _ = store.displayImage(of: image)
        _ = store.instantPreview(of: image)
    }

    private func assertWarm(_ image: ImageElement, _ store: ImageRenderSessionStore, _ label: String,
                            file: StaticString = #filePath, line: UInt = #line)
    {
        guard let cache = store.cachedImages(of: image) else {
            return XCTFail("\(label)：セッションがない", file: file, line: line)
        }
        XCTAssertNotNil(cache.originalImage, "\(label)：元画像", file: file, line: line)
        XCTAssertNotNil(cache.proxyImage, "\(label)：プロキシ", file: file, line: line)
        XCTAssertNotNil(cache.previewBaseImage, "\(label)：プレビュー元画像", file: file, line: line)
        XCTAssertNotNil(cache.renderedImage, "\(label)：表示画像", file: file, line: line)
    }

    /// 4種類とも空で、セッションは表に残る（要素が生きているため）。
    private func assertReleasedCache(_ image: ImageElement, _ store: ImageRenderSessionStore, _ label: String,
                                     file: StaticString = #filePath, line: UInt = #line)
    {
        guard let cache = store.cachedImages(of: image) else {
            return XCTFail("\(label)：セッションがない", file: file, line: line)
        }
        XCTAssertNil(cache.originalImage, "\(label)：元画像", file: file, line: line)
        XCTAssertNil(cache.proxyImage, "\(label)：プロキシ", file: file, line: line)
        XCTAssertNil(cache.previewBaseImage, "\(label)：プレビュー元画像", file: file, line: line)
        XCTAssertNil(cache.renderedImage, "\(label)：表示画像", file: file, line: line)
    }

    /// 左が赤・右が青の画像（単色では見分けられない取り違えを見るため）。
    private func twoColorImageData() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 24), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 24))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 16, y: 0, width: 16, height: 24))
        }
        return try XCTUnwrap(image.pngData())
    }

    /// 画素の並び（RGBA）。同じ大きさ・同じ形式に描き直して比べる。
    private func pixels(of image: UIImage) -> [UInt8] {
        guard let cgImage = image.cgImage else { return [] }
        var buffer = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        guard let context = CGContext(
            data: &buffer, width: cgImage.width, height: cgImage.height, bitsPerComponent: 8, bytesPerRow: cgImage.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return buffer
    }

    private func makeImage(in editor: EditorViewModel) throws -> ImageElement {
        try ImageElementFactory().makeElement(
            imageData: XCTUnwrap(snapshotImage(.red).pngData()),
            canvasSize: editor.project.canvasSize
        )
    }

    /// メモリ警告の処理の終わりを知らせる既定の描画サービスを持つエディタ。
    private func makeSignalingEditor() -> (EditorViewModel, MemoryWarningSignal) {
        let signal = MemoryWarningSignal()
        return (EditorViewModel(project: LogoProject(), dependencies: .live(previewService: signal)), signal)
    }

    /// 一時ファイルに単色の画像を書き、テストの終わりに消す。
    private func writeTemporaryImage(_ color: UIColor) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        try XCTUnwrap(snapshotImage(color).pngData()).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// ファイルを参照する画像ソース。ファイル名には、取得先が読める絶対パスを入れる。
    private enum ExternalSource: CaseIterable {
        case path, fileURL, absoluteFileName

        func imageSource(_ url: URL) -> ImageElement.ImageSource {
            switch self {
            case .path: .path(url.path)
            case .fileURL: .url(url)
            case .absoluteFileName: .fileName(url.path)
            }
        }
    }

    /// メモリ警告のあとの、参照先のファイルの変化
    private enum FileChange: CaseIterable {
        case modified, removed
    }

    /// 画像の中央の色（RGBA）。単色の画像の比較に使う。
    private func centerColor(of image: UIImage) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let sampled = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            image.draw(at: CGPoint(x: -image.size.width / 2, y: -image.size.height / 2))
        }
        guard let cgImage = sampled.cgImage,
              let context = CGContext(
                  data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return pixel }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel
    }

    private func assertRed(_ image: UIImage, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let color = centerColor(of: image)
        XCTAssertTrue(color[0] > 200 && color[1] < 60 && color[2] < 60, "\(label)：赤ではない \(color)", file: file, line: line)
    }
}

/// 元画像を返さず、プロキシだけを返す取得先（元画像が壊れていて、外部のプロキシのファイルだけが読める状態）。
private final class ProxyOnlySource: ImageSourceResolving, @unchecked Sendable {
    var proxy: UIImage
    private(set) var editingCalls = 0

    init(proxy: UIImage) {
        self.proxy = proxy
    }

    func resolveOriginalImage(imageData _: Data?, fileName _: String?, url _: URL?, path _: String?) -> UIImage? {
        nil
    }

    func resolveEditingImage(identifier _: String?, fileName _: String?, originalPath _: String?,
                             originalImageProvider _: () -> UIImage?, proxyTargetLongSide _: CGFloat,
                             highResThresholdMP _: CGFloat) -> UIImage?
    {
        editingCalls += 1
        return proxy
    }
}

/// メモリ警告で解放されたことを知らせる描画サービス。エディタの既定の描画サービスとしてだけ使い、画像は作らない。
private final class ReleaseSignalingPreviewService: ImagePreviewing {
    private let onRelease: @Sendable () -> Void

    init(onRelease: @escaping @Sendable () -> Void) {
        self.onRelease = onRelease
    }

    func generatePreviewImage(editingImage _: UIImage?, originalImage _: UIImage?, mode _: ImageRenderMode) -> UIImage? {
        nil
    }

    func instantPreview(
        baseImage _: UIImage?,
        params _: ImageFilterParams,
        quality _: RenderQuality,
        mode _: ImageRenderMode
    ) -> UIImage? {
        nil
    }

    func applyFilters(to _: UIImage, params _: ImageFilterParams, quality _: RenderQuality, mode _: ImageRenderMode) -> UIImage? {
        nil
    }

    func applyFiltersAsync(
        to _: UIImage,
        params _: ImageFilterParams,
        quality _: RenderQuality,
        mode _: ImageRenderMode
    ) async -> UIImage? {
        nil
    }

    func resetCache() {
        onRelease()
    }
}

/// 取得先の呼び出しを数え、実際の取得は ImageSourceResolver に任せる。
private final class CountingResolver: ImageSourceResolving, @unchecked Sendable {
    private let base = ImageSourceResolver()
    private(set) var calls = 0

    func resolveOriginalImage(imageData: Data?, fileName: String?, url: URL?, path: String?) -> UIImage? {
        calls += 1
        return base.resolveOriginalImage(imageData: imageData, fileName: fileName, url: url, path: path)
    }

    func resolveEditingImage(identifier: String?, fileName: String?, originalPath: String?,
                             originalImageProvider: () -> UIImage?, proxyTargetLongSide: CGFloat,
                             highResThresholdMP: CGFloat) -> UIImage?
    {
        calls += 1
        return base.resolveEditingImage(
            identifier: identifier, fileName: fileName, originalPath: originalPath,
            originalImageProvider: originalImageProvider, proxyTargetLongSide: proxyTargetLongSide,
            highResThresholdMP: highResThresholdMP
        )
    }
}

/// 同じ ID の別のインスタンスに入れ替えるテスト用のイベント（ID とインスタンスで、外れたかの判断が分かれる入力を作る）。
private struct InstanceSwapEvent: EditorEvent {
    let old: ImageElement
    let new: ImageElement

    var description: String { "同じ ID の別のインスタンスに入れ替える" }

    func apply(to project: LogoProject) {
        project.elements = project.elements.map { $0 === old ? new : $0 }
    }

    func revert(from project: LogoProject) {
        project.elements = project.elements.map { $0 === new ? old : $0 }
    }
}
