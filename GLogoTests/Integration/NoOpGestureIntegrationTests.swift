//
//  NoOpGestureIntegrationTests.swift
//  GLogoTests
//
//  概要:
//  実質ゼロ移動のジェスチャー入力（タップ誤検知）が
//  編集状態や変更フラグに副作用を与えないことを検証する。
//

import UIKit
import XCTest
@testable import GLogo

/// ゼロ移動ジェスチャーの副作用を検証する結合テスト
final class NoOpGestureIntegrationTests: XCTestCase {
    /// 実質ゼロ移動の開始/終了イベントでは project modified が立たないことを検証
    /// - Parameters: なし
    /// - Returns: なし
    @MainActor
    func testNoOpMoveGesture_DoesNotMarkProjectModified() throws {
        let project = LogoProject(name: "noop-gesture", canvasSize: CGSize(width: 1080, height: 1920))
        let imageData = try XCTUnwrap(makeSolidImage(color: .systemTeal, size: CGSize(width: 64, height: 64)).pngData())
        let imageElement = ImageElementFactory().makeElement(imageData: imageData, importOrder: 0)
        project.addElement(imageElement)

        let editorViewModel = EditorViewModel(project: project)
        let elementViewModel = ElementViewModel(editorViewModel: editorViewModel)

        editorViewModel.selectElement(imageElement)
        // @Published伝播を1ターン待機
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))

        XCTAssertFalse(editorViewModel.isProjectModified, "初期状態では未変更であるべき")

        // タップ誤検知相当（translationがゼロ）
        elementViewModel.transform.applyGestureTransform(
            kind: .move,
            translation: .zero,
            scale: nil,
            rotation: nil,
            ended: false
        )
        elementViewModel.transform.applyGestureTransform(
            kind: .move,
            translation: nil,
            scale: nil,
            rotation: nil,
            ended: true
        )

        XCTAssertFalse(
            editorViewModel.isProjectModified,
            "ゼロ移動ジェスチャーで変更フラグが立つべきではない"
        )
    }

    /// 画像調整キーごとの編集中プレビュー方針が想定どおりであることを検証
    /// - Parameters: なし
    /// - Returns: なし
    func testImageAdjustmentPreviewPolicy_ColorAndBlur_AreRealtimePreview() throws {
        let saturation = try XCTUnwrap(ImageAdjustmentDescriptor.all[.saturation])
        let temperature = try XCTUnwrap(ImageAdjustmentDescriptor.all[.temperature])
        let gaussianBlur = try XCTUnwrap(ImageAdjustmentDescriptor.all[.gaussianBlur])
        let backgroundBlur = try XCTUnwrap(ImageAdjustmentDescriptor.all[.backgroundBlurRadius])

        XCTAssertTrue(saturation.usesInstantPreviewWhileEditing, "彩度はリアルタイムプレビューを維持するべき")
        XCTAssertTrue(temperature.usesInstantPreviewWhileEditing, "色温度はリアルタイムプレビューを維持するべき")
        XCTAssertTrue(gaussianBlur.usesInstantPreviewWhileEditing, "ガウシアンぼかしは編集中プレビューを許可するべき")
        XCTAssertTrue(backgroundBlur.usesInstantPreviewWhileEditing, "背景ぼかしは編集中プレビューを許可するべき")
    }

    /// 回転中に別ジェスチャーの終了イベントが割り込んでも、累積角度の基準が再アンカーされないことを検証
    /// - Parameters: なし
    /// - Returns: なし
    @MainActor
    func testRotationGesture_DoesNotReanchorAfterInterleavedEndedEvent() throws {
        let project = LogoProject(name: "rotation-ended-interleave", canvasSize: CGSize(width: 1080, height: 1920))
        let imageData = try XCTUnwrap(makeSolidImage(color: .systemOrange, size: CGSize(width: 64, height: 64)).pngData())
        let imageElement = ImageElementFactory().makeElement(imageData: imageData, importOrder: 0)
        project.addElement(imageElement)

        let editorViewModel = EditorViewModel(project: project)
        let elementViewModel = ElementViewModel(editorViewModel: editorViewModel)

        editorViewModel.selectElement(imageElement)
        waitForSelectionPropagation()

        // 認識器が操作の最初に届ける値（起点）。続く値は、ここからの差として反映される
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0,
            ended: false
        )
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0.25,
            ended: false
        )

        XCTAssertEqual(imageElement.rotation, 0.25, accuracy: 0.0001, "起点（角度 0）からの回転差分が反映されるべき")

        elementViewModel.transform.applyGestureTransform(
            kind: .magnify,
            translation: nil,
            scale: 1.05,
            rotation: nil,
            ended: false
        )

        // ピンチ終了など、回転以外のジェスチャー終了イベントが先に飛ぶケースを模擬する。
        elementViewModel.transform.applyGestureTransform(
            kind: .magnify,
            translation: nil,
            scale: nil,
            rotation: nil,
            ended: true
        )

        // RotationGesture が累積角度を返し続ける前提では、次の onChanged でも 0.5rad のまま反映されるべき。
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0.5,
            ended: false
        )

        XCTAssertEqual(
            imageElement.rotation,
            0.5,
            accuracy: 0.0001,
            "別ジェスチャーの ended により回転基準が再アンカーされると角度が飛ぶ"
        )
    }

    /// 選択要素を切り替えた際に、前要素の回転ジェスチャー基準が次要素へ漏れないことを検証。
    /// 切り替え前の回転は前要素の履歴1件として確定し、続きの通知は終了まで次要素へ適用しない（第11回で変更）。
    /// - Parameters: なし
    /// - Returns: なし
    @MainActor
    func testRotationGesture_ClearsBaseStateWhenSelectionChanges() throws {
        let project = LogoProject(name: "rotation-selection-switch", canvasSize: CGSize(width: 1080, height: 1920))
        let firstImageData = try XCTUnwrap(makeSolidImage(color: .systemPink, size: CGSize(width: 64, height: 64)).pngData())
        let secondImageData = try XCTUnwrap(makeSolidImage(color: .systemIndigo, size: CGSize(width: 64, height: 64)).pngData())
        let firstElement = ImageElementFactory().makeElement(imageData: firstImageData, importOrder: 0)
        let secondElement = ImageElementFactory().makeElement(imageData: secondImageData, importOrder: 1)
        secondElement.rotation = 1.0
        project.addElement(firstElement)
        project.addElement(secondElement)

        let editorViewModel = EditorViewModel(project: project)
        let elementViewModel = ElementViewModel(editorViewModel: editorViewModel)

        editorViewModel.selectElement(firstElement)
        waitForSelectionPropagation()

        // 認識器が操作の最初に届ける値（起点）。続く値は、ここからの差として反映される
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0,
            ended: false
        )
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0.3,
            ended: false
        )

        XCTAssertEqual(firstElement.rotation, 0.3, accuracy: 0.0001, "最初の要素の回転差分は反映されるべき")

        editorViewModel.selectElement(secondElement)
        waitForSelectionPropagation()

        XCTAssertEqual(editorViewModel.getHistoryDescriptions().count, 1, "切り替え前の回転は前要素の履歴1件になるべき")

        // 切り替え前から続く回転の通知（終了通知の前）は、次要素へ適用しない。
        // 最初の値は起点として扱われ要素を動かさないため、無視の仕組みを確かめるには2回送る
        for rotation in [0.2, 0.4] as [CGFloat] {
            elementViewModel.transform.applyGestureTransform(
                kind: .rotate,
                translation: nil,
                scale: nil,
                rotation: rotation,
                ended: false
            )
        }
        XCTAssertEqual(secondElement.rotation, 1.0, accuracy: 0.0001, "古い操作の続きは次要素へ適用されるべきではない")

        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: nil,
            ended: true
        )
        // 認識器が操作の最初に届ける値（起点）。続く値は、ここからの差として反映される
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0,
            ended: false
        )
        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: 0.2,
            ended: false
        )

        XCTAssertEqual(
            secondElement.rotation,
            1.2,
            accuracy: 0.0001,
            "選択切り替え後は次要素の回転値を基準にジェスチャーを開始するべき"
        )

        elementViewModel.transform.applyGestureTransform(
            kind: .rotate,
            translation: nil,
            scale: nil,
            rotation: nil,
            ended: true
        )
        editorViewModel.undo()
        editorViewModel.undo()
        XCTAssertEqual(firstElement.rotation, 0, accuracy: 0.0001, "前要素の回転は、確定した1件で戻るべき")
    }

    /// ダブルタップで回転だけが0度に戻り、Undo/Redo で往復できることを検証
    /// - Parameters: なし
    /// - Returns: なし
    @MainActor
    func testResetRotation_UsesHistoryAndKeepsLayout() throws {
        let project = LogoProject(name: "reset-rotation", canvasSize: CGSize(width: 1080, height: 1920))
        let imageData = try XCTUnwrap(makeSolidImage(color: .systemGreen, size: CGSize(width: 64, height: 64)).pngData())
        let imageElement = ImageElementFactory().makeElement(imageData: imageData, importOrder: 0)
        imageElement.position = CGPoint(x: 240, y: 360)
        imageElement.size = CGSize(width: 180, height: 120)
        imageElement.rotation = 0.75
        imageElement.saturationAdjustment = 1.4
        project.addElement(imageElement)

        let editorViewModel = EditorViewModel(project: project)
        let elementViewModel = ElementViewModel(editorViewModel: editorViewModel)

        editorViewModel.selectElement(imageElement)
        waitForSelectionPropagation()

        elementViewModel.transform.resetRotation()

        XCTAssertEqual(imageElement.rotation, 0, accuracy: 0.0001, "rotation だけが 0 度に戻るべき")
        XCTAssertEqual(imageElement.position, CGPoint(x: 240, y: 360), "position は維持されるべき")
        XCTAssertEqual(imageElement.size, CGSize(width: 180, height: 120), "size は維持されるべき")
        XCTAssertEqual(imageElement.saturationAdjustment, 1.4, accuracy: 0.0001, "画像調整値は維持されるべき")
        XCTAssertFalse(editorViewModel.canRedo, "新規イベント後は redo は空であるべき")

        editorViewModel.undo()
        XCTAssertEqual(imageElement.rotation, 0.75, accuracy: 0.0001, "Undo で元の角度に戻るべき")

        editorViewModel.redo()
        XCTAssertEqual(imageElement.rotation, 0, accuracy: 0.0001, "Redo で 0 度に戻るべき")
    }

    /// rotation がほぼ0なら履歴を追加せず、ロック中の要素も変更しないことを検証
    /// - Parameters: なし
    /// - Returns: なし
    @MainActor
    func testResetRotation_IgnoresZeroAndLockedElement() throws {
        let project = LogoProject(name: "reset-rotation-noop", canvasSize: CGSize(width: 1080, height: 1920))
        let imageData = try XCTUnwrap(makeSolidImage(color: .systemRed, size: CGSize(width: 64, height: 64)).pngData())
        let unlockedElement = ImageElementFactory().makeElement(imageData: imageData, importOrder: 0)
        let lockedElement = ImageElementFactory().makeElement(imageData: imageData, importOrder: 1)
        lockedElement.rotation = 0.4
        lockedElement.isLocked = true
        project.addElement(unlockedElement)
        project.addElement(lockedElement)

        let editorViewModel = EditorViewModel(project: project)
        let elementViewModel = ElementViewModel(editorViewModel: editorViewModel)

        editorViewModel.selectElement(unlockedElement)
        waitForSelectionPropagation()

        elementViewModel.transform.resetRotation()
        XCTAssertEqual(unlockedElement.rotation, 0, accuracy: 0.0001, "rotation が 0 なら何も起きないべき")
        XCTAssertFalse(editorViewModel.canUndo, "履歴は追加されないべき")

        editorViewModel.selectElement(lockedElement)
        waitForSelectionPropagation()

        elementViewModel.transform.resetRotation()

        XCTAssertEqual(lockedElement.rotation, 0.4, accuracy: 0.0001, "ロック要素は変更されるべきではない")
        XCTAssertFalse(editorViewModel.canUndo, "ロック要素でも履歴は追加されないべき")
    }

    // MARK: - Helpers

    /// @Published による選択要素伝播を1ターン待機
    /// - Parameters: なし
    /// - Returns: なし
    @MainActor
    private func waitForSelectionPropagation() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }

    /// 単色画像を生成
    /// - Parameters:
    ///   - color: 塗りつぶし色
    ///   - size: 画像サイズ
    /// - Returns: 生成したUIImage
    private func makeSolidImage(color: UIColor, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
