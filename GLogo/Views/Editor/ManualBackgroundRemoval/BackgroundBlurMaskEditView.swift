//
//  BackgroundBlurMaskEditView.swift
//  背景ぼかし用マスクの編集画面を提供するビュー。
//

import SwiftUI

struct BackgroundBlurMaskEditView: View {
    /// 背景ぼかしマスク編集の状態と処理を管理するViewModel
    @StateObject private var viewModel: BackgroundBlurMaskEditViewModel
    /// 画面の戻り操作に使用するプレゼンテーション環境
    @Environment(\.presentationMode) var presentationMode
    /// 現在のズーム倍率
    @State private var zoomScale: CGFloat = 1.0
    /// 現在のパンオフセット
    @State private var panOffset: CGSize = .zero
    /// ガイド表示フラグ
    @State private var isShowingGuide = false
    /// ガイドの現在ステップ
    @State private var guideStepIndex = 0

    /// 背景ぼかしマスク編集用イニシャライザ
    /// 依存は画面を開くたびに作る。作る関数は StateObject が ViewModel を作るときにだけ呼ばれ、再描画では呼ばれない。
    /// 画像も同じく、StateObject が ViewModel を作るときにだけ管理役から受け取る（画面の値を作るだけでは受け取らない）。
    /// - Parameters:
    ///   - imageElement: 編集対象の画像要素
    ///   - renderSessions: 元画像の受け取り先（エディタの管理役）
    ///   - initialMaskData: 初期マスクデータ（既存のマスクがある場合）
    ///   - blurRadius: 背景ぼかし半径（プレビュー用）
    ///   - makeManualBackgroundBlurUseCase: 手動の背景ぼかしを作る
    ///   - makeBackgroundRemover: AI背景除去を作る
    ///   - makeImageSourceResolver: 編集用画像の取得を作る
    ///   - onComplete: 編集完了時の処理（マスクデータを返す）
    init(
        imageElement: ImageElement,
        renderSessions: any ImageRenderSessionReading,
        initialMaskData: Data?,
        blurRadius: CGFloat,
        makeManualBackgroundBlurUseCase: @escaping @MainActor () -> ManualBackgroundBlurUseCase,
        makeBackgroundRemover: @escaping @MainActor () -> any BackgroundRemovalProcessing,
        makeImageSourceResolver: @escaping @MainActor () -> any ImageSourceResolving,
        onComplete: @escaping (Data?) -> Void
    ) {
        self._viewModel = StateObject(wrappedValue: BackgroundBlurMaskEditViewModel(
            imageElement: imageElement,
            renderSessions: renderSessions,
            initialMaskData: initialMaskData,
            blurRadius: blurRadius,
            completion: onComplete,
            manualBackgroundBlurUseCase: makeManualBackgroundBlurUseCase(),
            backgroundRemovalUseCase: makeBackgroundRemover(),
            imageSourceResolver: makeImageSourceResolver()
        ))
    }

    /// 編集画面の本体ビュー
    /// - Parameters: なし
    /// - Returns: 背景ぼかしマスク編集のUI
    var body: some View {
        ZStack {
            // 明るい背景
            Color.white
                .edgesIgnoringSafeArea(.all)

            VStack(spacing: 0) {
                // 編集エリア
                GeometryReader { geometry in
                    let imageSize = viewModel.originalImage.size
                    let displayFrame = ManualRemovalTargetOverlay<BackgroundBlurMaskEditViewModel>.calculateDisplayFrame(
                        imageSize: imageSize,
                        containerSize: geometry.size
                    )
                    ZStack {
                        // チェッカーボード背景（透明パターン）
                        CheckerboardPattern()

                        // 背景ぼかしプレビュー
                        ZStack {
                            if let previewImage = viewModel.getBackgroundBlurPreview() {
                                Image(uiImage: previewImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: geometry.size.width, maxHeight: geometry.size.height)
                                    .id(viewModel.state.maskUpdateId)
                            } else {
                                Image(uiImage: viewModel.originalImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: geometry.size.width, maxHeight: geometry.size.height)
                            }

                            // マスクの可視化オーバーレイ（青）
                            if let maskImage = viewModel.state.maskImage {
                                Image(uiImage: maskImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: geometry.size.width, maxHeight: geometry.size.height)
                                    .colorInvert()
                                    .colorMultiply(.blue)
                                    .blendMode(.screen)
                                    .opacity(0.35)
                                    .id(viewModel.state.maskUpdateId)
                            }
                        }
                        .scaleEffect(zoomScale, anchor: .center)
                        .offset(panOffset)

                        // ターゲット操作用オーバーレイ
                        ManualRemovalTargetOverlay(
                            viewModel: viewModel,
                            zoomScale: zoomScale,
                            panOffset: panOffset
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        // 2本指ズーム/パン用の透明レイヤー
                        ZoomPanGestureView(
                            zoomScale: $zoomScale,
                            panOffset: $panOffset,
                            displayFrame: displayFrame,
                            maxScale: 4.0
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if viewModel.state.isProcessingAI {
                            Color.black.opacity(0.2)
                                .ignoresSafeArea()
                            ProgressView("manualRemoval.processing")
                                .padding(12)
                                .background(Color.white.opacity(0.9))
                                .cornerRadius(8)
                        }

                        if !viewModel.state.isSourceImageAvailable {
                            VStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.title2)
                                    .foregroundColor(.orange)
                                Text(viewModel.state.sourceImageErrorMessage ?? String(localized: "manualRemoval.imageLoadFailed"))
                                    .font(.subheadline)
                                    .multilineTextAlignment(.center)
                                    .foregroundColor(.primary)
                            }
                            .padding(16)
                            .background(Color.white.opacity(0.9))
                            .cornerRadius(12)
                        }

                        if let aiError = viewModel.state.aiMaskErrorMessage, !aiError.isEmpty,
                           viewModel.state.isSourceImageAvailable, !viewModel.state.isProcessingAI
                        {
                            VStack(spacing: 8) {
                                Image(systemName: "exclamationmark.circle")
                                    .font(.title3)
                                    .foregroundColor(.red)
                                Text(aiError)
                                    .font(.footnote)
                                    .multilineTextAlignment(.center)
                                    .foregroundColor(.primary)
                            }
                            .padding(12)
                            .background(Color.white.opacity(0.9))
                            .cornerRadius(10)
                        }
                    }
                    .allowsHitTesting(viewModel.state.isSourceImageAvailable)
                }
                .frame(maxHeight: .infinity)

                // ツールバー
                VStack(spacing: 16) {
                    Divider()

                    // モード切り替え
                    HStack(spacing: 12) {
                        Text("manualRemoval.mode")
                            .font(.headline)

                        Picker("manualRemoval.mode", selection: $viewModel.state.mode) {
                            ForEach(RemovalMode.allCases, id: \.self) { mode in
                                Text(LocalizedStringKey(mode.localizationKey)).tag(mode)
                            }
                        }
                        .pickerStyle(SegmentedPickerStyle())

                        Spacer()
                    }

                    // ブラシサイズ
                    HStack {
                        Text("manualRemoval.brushSize")
                            .font(.subheadline)

                        Slider(value: Binding(
                            get: { viewModel.state.brushSize },
                            set: { viewModel.setBrushSize($0) }
                        ), in: 5 ... 50, step: 1)
                    }

                    // 操作ボタン
                    HStack(spacing: 20) {
                        // Undo
                        Button(action: viewModel.undo) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.title2)
                        }
                        .disabled(!viewModel.state.canUndo)

                        // Redo
                        Button(action: viewModel.redo) {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.title2)
                        }
                        .disabled(!viewModel.state.canRedo)

                        // AIマスク生成
                        Button("manualRemoval.generateAIMask") {
                            Task {
                                await viewModel.applyAIMask()
                            }
                        }
                        .disabled(!viewModel.state.isSourceImageAvailable || viewModel.state.isProcessingAI)

                        Spacer()

                        // リセット
                        Button("common.reset") {
                            viewModel.reset()
                        }
                        .foregroundColor(.red)
                        .disabled(!viewModel.state.isSourceImageAvailable)

                        // 完了
                        Button("common.done") {
                            viewModel.complete()
                            presentationMode.wrappedValue.dismiss()
                        }
                        .foregroundColor(.blue)
                        .fontWeight(.semibold)
                        .disabled(!viewModel.state.isSourceImageAvailable)
                    }
                }
                .padding()
                .background(Color(.systemBackground))
            }
        }
        .overlay {
            if isShowingGuide {
                EditorIntroOverlay(
                    isPresented: $isShowingGuide,
                    stepIndex: $guideStepIndex,
                    steps: Self.blurGuideSteps
                ) {}
                    .transition(.opacity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("common.cancel") {
                    viewModel.cancel()
                    presentationMode.wrappedValue.dismiss()
                }
                .accessibilityIdentifier("editor.blurMaskEdit.cancelButton")
            }

            ToolbarItem(placement: .principal) {
                Text("manualRemoval.backgroundBlur.title")
                    .font(.headline)
                    .foregroundStyle(Color(uiColor: .label))
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    guideStepIndex = 0
                    withAnimation(.easeInOut(duration: 0.3)) {
                        isShowingGuide = true
                    }
                } label: {
                    Image(systemName: "questionmark.circle")
                        .foregroundColor(.primary)
                }
            }
        }
        .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onReceive(NotificationCenter.default.publisher(for: .manualRemovalResetZoom)) { _ in
            withAnimation(.easeOut(duration: 0.2)) {
                zoomScale = 1.0
                panOffset = .zero
            }
        }
    }

    // MARK: - ガイドステップ定義

    private static let blurGuideSteps: [EditorIntroStep] = [
        EditorIntroStep(
            titleKey: "guide.blur.paint.title",
            messageKey: "guide.blur.paint.message",
            systemImageName: "paintbrush.pointed"
        ),
        EditorIntroStep(
            titleKey: "guide.blur.switchModes.title",
            messageKey: "guide.blur.switchModes.message",
            systemImageName: "arrow.left.arrow.right"
        ),
        EditorIntroStep(
            titleKey: "guide.common.zoomPan.title",
            messageKey: "guide.common.zoomPan.message",
            systemImageName: "hand.pinch"
        ),
        EditorIntroStep(
            titleKey: "guide.blur.undoReset.title",
            messageKey: "guide.blur.undoReset.message",
            systemImageName: "arrow.uturn.backward"
        ),
    ]
}
