// 復元の依存の受け渡しを確かめるテストで使う、状態を持たない取得先と描画サービス。
// どちらも不変の値だけを持ち、Sendable を検査付きで満たすため、並行に読み込むテストでも使える。

import UIKit
@testable import GLogo

/// 固定の取得先と描画サービスの組。届いた依存と見比べられるよう、両方を保持する。
struct FixedDecodingDependencies: Sendable {
    let resolver: FixedImageSourceResolver
    let preview: FixedPreviewService

    /// 組ごとに別の画像インスタンスを返す（別の組の依存と取り違えると、同一性の確認で分かる）。
    init(color: UIColor) {
        resolver = FixedImageSourceResolver(image: snapshotImage(color))
        preview = FixedPreviewService(output: snapshotImage(color))
    }

    var dependencies: ProjectDecodingDependencies {
        ProjectDecodingDependencies(sourceResolver: resolver, previewService: preview)
    }

    /// 画像要素がこの組の依存を使っているか。取得先は振る舞い（返した画像）で、描画サービスは同一性で確かめる。
    /// 要素はセッションを持たないため（第21回）、要素の依存で使い捨てのセッションを作り、アプリと同じ経路で取得する。
    func isUsed(by image: ImageElement) -> Bool {
        let session = ImageRenderSession(sourceResolver: image.sourceResolver, previewService: image.previewService)
        return image.previewService === preview && session.originalImage(of: image) === resolver.image
    }
}

/// どの参照に対しても、固定した画像を元画像・編集用画像として返す取得先。
struct FixedImageSourceResolver: ImageSourceResolving {
    let image: UIImage

    func resolveOriginalImage(imageData _: Data?, fileName _: String?, url _: URL?, path _: String?) -> UIImage? {
        image
    }

    func resolveEditingImage(
        identifier _: String?,
        fileName _: String?,
        originalPath _: String?,
        originalImageProvider _: () -> UIImage?,
        proxyTargetLongSide _: CGFloat,
        highResThresholdMP _: CGFloat
    ) -> UIImage? {
        image
    }
}

/// 固定した画像を描画結果として返す描画サービス。キャッシュを持たない。
final class FixedPreviewService: ImagePreviewing {
    let output: UIImage

    init(output: UIImage) {
        self.output = output
    }

    func generatePreviewImage(editingImage _: UIImage?, originalImage _: UIImage?, mode _: ImageRenderMode) -> UIImage? {
        output
    }

    func instantPreview(
        baseImage _: UIImage?,
        params _: ImageFilterParams,
        quality _: RenderQuality,
        mode _: ImageRenderMode
    ) -> UIImage? {
        output
    }

    func applyFilters(
        to _: UIImage,
        params _: ImageFilterParams,
        quality _: RenderQuality,
        mode _: ImageRenderMode
    ) -> UIImage? {
        output
    }

    func applyFiltersAsync(
        to _: UIImage,
        params _: ImageFilterParams,
        quality _: RenderQuality,
        mode _: ImageRenderMode
    ) async -> UIImage? {
        output
    }

    func resetCache() {}
}
