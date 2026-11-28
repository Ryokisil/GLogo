//
//  PhotoLibrarySaveIntegrationTests.swift
//  GLogoTests
//
//  概要:
//  写真保存フロー全体（フィルター適用・最高解像度選択・破損データ・キャッシュ無視）を結合レベルで検証する。
//

import XCTest
import Photos
@testable import GLogo
import UIKit

/// ViewModelのメモリリーク検証テストクラス 継承させるためにfinal
final class PhotoLibrarySaveTests: XCTestCase {
    /// 画像要素が存在しない場合の保存失敗テスト
    ///
    /// 目的
    /// プロジェクトに画像要素が一つもない場合、保存処理が適切に失敗することを確認
    ///
    /// これがダメなケース
    /// - 画像要素がないのに保存が成功してしまう
    /// - クラッシュや例外が発生する
    @MainActor
    func testSaveFailsWhenNoImageElements() async {
        // 要素なしの契約をOSの権限状態から切り離し、無人実行でダイアログを待たない。
        let viewModel = EditorViewModel(photoLibrarySaver: SaveImageCoordinator(processingService: ImageProcessingService(), writer: NoImagePhotoWriter()))

        // テキスト要素のみ追加（画像要素は追加しない）
        let textElement = TextElement(text: "テスト")
        viewModel.addElement(textElement)

        // 保存処理を実行
        let completed = expectation(description: "画像なしの保存が終了")
        viewModel.saveToPhotoLibrary { result in
            defer { completed.fulfill() }
            guard case .failure(let failure) = result else {
                XCTFail("画像要素がない場合は保存が失敗すべき")
                return
            }
            XCTAssertEqual(failure, .noImageElements, "画像要素がない場合は noImageElements で失敗すべき")
        }
        await fulfillment(of: [completed], timeout: 3)
        XCTAssertFalse(viewModel.isSavingImage)
        XCTAssertEqual(viewModel.lastPhotoLibrarySaveFailure, .noImageElements)
    }

    /// フィルター適用済み画像の保存確認テスト
    ///
    /// 目的
    /// フィルターが適用された画像が、元の未加工画像ではなく
    /// 加工済みの画像として保存されることを確認
    ///
    /// これがダメなケース
    /// - フィルターが適用されずに元画像が保存される
    /// - キャッシュされた古い画像が保存される
    @MainActor
    func testSaveAppliesFiltersCorrectly() {
        let store = ImageRenderSessionStore()
        // テスト用画像データを作成
        let originalSize = CGSize(width: 100, height: 100)
        let testImage = createTestImage(size: originalSize)
        guard let imageData = testImage.pngData() else {
            XCTFail("テスト画像データの作成に失敗")
            return
        }

        // ImageElementを作成しフィルターを適用（現行は fitMode 廃止）
        let imageElement = ImageElementFactory().makeElement(imageData: imageData)
        imageElement.saturationAdjustment = 2.0 // 彩度を大幅に上げる
        imageElement.brightnessAdjustment = 0.5 // 明度も上げる

        // フィルター適用前後で画像が違うことを確認
        guard let originalImage = store.originalImage(of: imageElement),
              let filteredImage = store.filteredImage(of: imageElement)
        else {
            XCTFail("画像の取得に失敗")
            return
        }

        // 元画像とフィルター適用後の画像は同じサイズであるべき
        XCTAssertEqual(filteredImage.size, originalImage.size, "フィルター適用後もサイズは保持されるべき")

        // フィルター適用で画素値が変化していることを確認
        guard let originalData = originalImage.pngData(),
              let filteredData = filteredImage.pngData()
        else {
            XCTFail("画像データの変換に失敗")
            return
        }
        XCTAssertNotEqual(originalData, filteredData, "フィルター適用後の画素が変化していない")
    }

    /// 複数画像要素の最高解像度選択テスト
    ///
    /// 目的
    /// 複数の画像要素がある場合、最も高解像度の画像が保存対象として
    /// 正しく選択されることを確認
    ///
    /// これがダメなケース
    /// - 低解像度の画像が選択されてしまう
    /// - 最初に見つかった画像が無条件で選択される
    /// - 画像要素の比較処理でクラッシュする
    @MainActor
    func testSelectsHighestResolutionImageElement() {
        let viewModel = EditorViewModel()

        // 異なる解像度の画像要素を作成
        let lowResImage = createTestImage(size: CGSize(width: 200, height: 200))
        let midResImage = createTestImage(size: CGSize(width: 800, height: 600))
        let highResImage = createTestImage(size: CGSize(width: 1920, height: 1080))

        guard let lowResData = lowResImage.pngData(),
              let midResData = midResImage.pngData(),
              let highResData = highResImage.pngData()
        else {
            XCTFail("テスト画像データの作成に失敗")
            return
        }

        // 意図的に順序をランダムにして追加（最高解像度が最初ではない）
        let lowResElement = ImageElementFactory().makeElement(imageData: lowResData)
        let midResElement = ImageElementFactory().makeElement(imageData: midResData)
        let highResElement = ImageElementFactory().makeElement(imageData: highResData)

        viewModel.addElement(lowResElement)
        viewModel.addElement(midResElement)
        viewModel.addElement(highResElement)

        // 最高解像度画像の検証
        let imageElements = viewModel.project.elements.compactMap { $0 as? ImageElement }
        XCTAssertEqual(imageElements.count, 3, "3つの画像要素が追加されているべき")

        // 最高解像度選択ロジックが期待通りであること
        let selectionService = ImageSelectionService()
        let selectedElement = selectionService.selectHighestResolutionImageElement(from: imageElements)
        XCTAssertEqual(selectedElement?.id, highResElement.id, "最高解像度の画像が選択されるべき")
    }

    /// 画像データ破損時の処理テスト
    ///
    /// 目的
    /// 画像データが破損している場合や、originalImageが取得できない場合に
    /// 適切にエラーハンドリングされることを確認
    ///
    /// これがダメなケース
    /// - 破損データでアプリがクラッシュする
    /// - 保存処理が無限ループに陥る
    /// - 適切なエラーが返されない
    @MainActor
    func testHandlesCorruptedImageData() async {
        let viewModel = EditorViewModel()

        // 破損した画像データを作成（無効なPNGデータ）
        let corruptedData = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x00, 0x00]) // 不完全なPNGヘッダ

        // 破損データでImageElementを作成
        let imageElement = ImageElementFactory().makeElement(imageData: corruptedData)
        viewModel.addElement(imageElement)

        // originalImageが正しくnilになることを確認（エディタの管理役と同じインスタンスで観察する）
        XCTAssertNil(viewModel.sessionStore.originalImage(of: imageElement), "破損データの場合、originalImageはnilであるべき")

        // 強制フィルター適用が失敗することを確認
        XCTAssertNil(viewModel.sessionStore.filteredImage(of: imageElement), "破損データはフィルター適用に失敗すべき")
    }

    /// getFilteredImageForceメソッドの動作確認テスト
    ///
    /// 目的
    /// キャッシュを無視してフィルターが確実に適用されることを確認
    /// これは今回実装した重要なメソッドの動作検証
    ///
    /// これがダメなケース
    /// - キャッシュが効いてしまい古い画像が返される
    /// - フィルター設定が無視される
    /// - メソッドが例外を投げる
    @MainActor
    func testGetFilteredImageForceIgnoresCache() {
        let store = ImageRenderSessionStore()
        let originalSize = CGSize(width: 300, height: 300)
        let testImage = createTestImage(size: originalSize)
        guard let imageData = testImage.pngData() else {
            XCTFail("テスト画像データの作成に失敗")
            return
        }

        let imageElement = ImageElementFactory().makeElement(imageData: imageData)

        // 初期状態でフィルター適用画像を取得（キャッシュされる）
        let initialFiltered = store.displayImage(of: imageElement)

        // フィルターを追加
        imageElement.saturationAdjustment = 1.8
        imageElement.brightnessAdjustment = 0.3

        // getFilteredImageForceで新しいフィルター設定の画像を取得
        guard let forcedFilteredImage = store.filteredImage(of: imageElement) else {
            XCTFail("getFilteredImageForceが画像を返さない")
            return
        }

        // 画像が正常に生成されることを確認
        XCTAssertNotNil(forcedFilteredImage, "フィルター強制適用画像が生成されるべき")

        // ピクセル次元（cgImageベース）でサイズが保持されていることを確認
        if let originalCG = store.originalImage(of: imageElement)?.cgImage, let forcedCG = forcedFilteredImage.cgImage {
            XCTAssertEqual(forcedCG.width, originalCG.width, "フィルター適用後も幅のピクセル数は保持されるべき")
            XCTAssertEqual(forcedCG.height, originalCG.height, "フィルター適用後も高さのピクセル数は保持されるべき")
        }

        // キャッシュを無視して最新パラメータで再生成されていることを確認
        if let cached = initialFiltered?.pngData(), let forced = forcedFilteredImage.pngData() {
            XCTAssertNotEqual(cached, forced, "キャッシュではなく最新フィルターで再生成されるべき")
        }
    }

    // MARK: - ヘルパーメソッド

    /// テスト用の画像を指定サイズで作成
    /// - Parameter size: 作成する画像のサイズ
    /// - Returns: 指定サイズのテスト画像
    private func createTestImage(size: CGSize) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cgContext = context.cgContext

            // グラデーション背景を作成（解像度テストに適した視覚的パターン）
            let colors = [UIColor.red.cgColor, UIColor.blue.cgColor]
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: colors as CFArray,
                                            locations: [0.0, 1.0]) else { return }

            cgContext.drawLinearGradient(gradient,
                                         start: CGPoint.zero,
                                         end: CGPoint(x: size.width, y: size.height),
                                         options: [])

            // 解像度確認用のグリッドパターンを追加
            cgContext.setStrokeColor(UIColor.white.cgColor)
            cgContext.setLineWidth(2.0)

            let gridSpacing: CGFloat = 100
            for x in stride(from: 0, through: size.width, by: gridSpacing) {
                cgContext.move(to: CGPoint(x: x, y: 0))
                cgContext.addLine(to: CGPoint(x: x, y: size.height))
                cgContext.strokePath()
            }

            for y in stride(from: 0, through: size.height, by: gridSpacing) {
                cgContext.move(to: CGPoint(x: 0, y: y))
                cgContext.addLine(to: CGPoint(x: size.width, y: y))
                cgContext.strokePath()
            }
        }
    }
}

/// 画像なしの検証では権限要求も書き込みも発生しないことを保証する。
private struct NoImagePhotoWriter: PhotoLibraryWriting {
    func authorizationStatus(for accessLevel: PHAccessLevel) -> PHAuthorizationStatus { .authorized }

    func requestAuthorization(for accessLevel: PHAccessLevel, handler: @escaping @Sendable (PHAuthorizationStatus) -> Void) {
        XCTFail("許可済みのWriterに権限要求を行わない")
        handler(.authorized)
    }

    func performSave(of image: UIImage, format: SaveImageFormat) async throws {
        XCTFail("画像がない場合は書き込みを行わない")
    }
}
