// 背景画像を、アセットの背景のディレクトリ（なければアプリのバンドル）から読み込む。

import UIKit

/// 背景画像の取得の実装。AssetManager のキャッシュ・背景のディレクトリのファイル・バンドルの順に探す。
///
/// 第26回で Model（`BackgroundSettings`）から移した。
/// バンドルは `AssetManager.loadImage` が同じ名前の `UIImage(named:)` で探すため、ここで重ねて探さない。
struct BackgroundImageLoader: BackgroundImageLoading {
    func loadBackgroundImage(named name: String) -> UIImage? {
        AssetManager.shared.loadImage(named: name, type: .background)
    }
}
