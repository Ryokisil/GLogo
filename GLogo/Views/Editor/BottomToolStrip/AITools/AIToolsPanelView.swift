//
//  AIToolsPanelView.swift
//  GLogo
//
//  概要:
//  エディタ下部のAI Toolsカードを提供します。
//  背景除去・背景ぼかし・AI高画質化を1つのカードに集約し、画像編集まわりのAI導線をまとめます。
//

import SwiftUI

/// AI Toolsパネルで扱うタブ種別です。
private enum AIToolsTab: String, CaseIterable, Identifiable {
    case backgroundRemoval
    case backgroundBlur
    case upscale

    /// Identifiable 準拠用の安定 ID（言語に依存しない）
    var id: String { rawValue }

    /// タブに表示するローカライズ済みタイトルを返します。
    var title: LocalizedStringKey {
        switch self {
        case .backgroundRemoval:
            return "aiTools.tab.backgroundRemove"
        case .backgroundBlur:
            return "aiTools.tab.backgroundBlur"
        case .upscale:
            return "aiTools.tab.enhance"
        }
    }
}

/// エディタ下部のAI Toolsパネルを表示するビューです。
struct AIToolsPanelView: View {
    @ObservedObject var viewModel: ElementViewModel
    @ObservedObject private var imageAdjustment: ImageAdjustmentViewModel
    let onClose: () -> Void
    let onOpenManualBackgroundRemoval: () -> Void

    @State private var selectedTab: AIToolsTab = .backgroundRemoval

    init(viewModel: ElementViewModel, onClose: @escaping () -> Void, onOpenManualBackgroundRemoval: @escaping () -> Void) {
        self.viewModel = viewModel
        imageAdjustment = viewModel.imageAdjustment
        self.onClose = onClose
        self.onOpenManualBackgroundRemoval = onOpenManualBackgroundRemoval
    }

    private var hasSelectedImage: Bool {
        imageAdjustment.imageElement != nil
    }

    private var hasBlurMask: Bool {
        imageAdjustment.imageElement?.backgroundBlurMaskData != nil
    }

    private var isProcessingAnyAITask: Bool {
        viewModel.isProcessingAI || viewModel.isProcessingUpscale
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if hasSelectedImage {
                tabSelector
                tabContent
            } else {
                Text("aiTools.selectImage")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(UIColor.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.black.opacity(0.10), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack {
            Button("aiTools.reset") {
                resetCurrentTab()
            }
            .font(.subheadline.weight(.semibold))
            .disabled(!canResetCurrentTab())

            Spacer()

            Text("aiTools.title")
                .font(.headline)

            Spacer()

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundColor(.secondary)
            }
            .accessibilityIdentifier("editor.aiToolsPanel.closeButton")
        }
    }

    private var tabSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AIToolsTab.allCases) { tab in
                    let isSelected = tab == selectedTab
                    Button {
                        selectedTab = tab
                    } label: {
                        Text(tab.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(isSelected ? .blue : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.blue.opacity(0.16) : Color.gray.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editor.aiToolsTab.\(tab.rawValue)")
                }
            }
            .padding(.horizontal, 1)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .backgroundRemoval:
            backgroundRemovalContent
        case .backgroundBlur:
            backgroundBlurContent
        case .upscale:
            upscaleContent
        }
    }

    private var backgroundRemovalContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("aiTools.backgroundRemove.description")
                .font(.subheadline)
                .foregroundColor(.secondary)

            if let errorMessage = viewModel.lastBackgroundRemovalErrorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                Button {
                    viewModel.requestAIBackgroundRemoval()
                } label: {
                    if viewModel.isProcessingAI {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    } else {
                        Label("aiTools.aiRemove", systemImage: "sparkles")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .disabled(!hasSelectedImage || isProcessingAnyAITask)

                Button {
                    onOpenManualBackgroundRemoval()
                } label: {
                    Label("aiTools.manualEdit", systemImage: "paintbrush.pointed")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .disabled(!hasSelectedImage || isProcessingAnyAITask)
                .accessibilityIdentifier("editor.aiTools.manualEditButton")
            }
        }
    }

    private var backgroundBlurContent: some View {
        let radiusBinding = Binding(
            get: { imageAdjustment.imageElement?.backgroundBlurRadius ?? 0 },
            set: { newValue in
                imageAdjustment.updateImageAdjustment(.backgroundBlurRadius, value: newValue)
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("aiTools.blurRadius")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.secondary)

            if let errorMessage = viewModel.lastBackgroundBlurErrorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Slider(
                    value: radiusBinding,
                    in: 0 ... 48,
                    step: 1,
                    onEditingChanged: { isEditing in
                        if isEditing {
                            imageAdjustment.beginImageAdjustmentEditing(.backgroundBlurRadius)
                        } else {
                            imageAdjustment.commitImageAdjustmentEditing(.backgroundBlurRadius)
                        }
                    }
                )

                Text("\(Int(radiusBinding.wrappedValue))")
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 52, alignment: .trailing)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.gray.opacity(0.12))
                    )
            }
            .disabled(!hasSelectedImage)

            HStack(spacing: 6) {
                Button {
                    viewModel.requestAIBackgroundBlur()
                } label: {
                    if viewModel.isProcessingAI {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    } else {
                        Label("aiTools.generateAIMask", systemImage: "sparkles")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .disabled(!hasSelectedImage || isProcessingAnyAITask)

                Button {
                    viewModel.requestBackgroundBlurMaskEdit()
                } label: {
                    Label("aiTools.editMask", systemImage: "pencil")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .disabled(!hasSelectedImage)
                .accessibilityIdentifier("editor.aiTools.editMaskButton")
            }

            Button {
                viewModel.removeBackgroundBlurMask()
            } label: {
                Label("aiTools.clearBlurMask", systemImage: "xmark.circle")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .buttonBorderShape(.roundedRectangle(radius: 10))
            .disabled(!hasSelectedImage || !hasBlurMask)
        }
    }

    private var upscaleContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("aiTools.enhance.description")
                .font(.subheadline)
                .foregroundColor(.secondary)

            if let errorMessage = viewModel.lastUpscaleErrorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if hasSelectedImage && !viewModel.canRequestUpscale {
                Text("aiTools.enhance.alreadyApplied")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !viewModel.isRealESRGANAvailable {
                Text("aiTools.enhance.modelNotBundled")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                viewModel.requestImageUpscale()
            } label: {
                if viewModel.isProcessingUpscale {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                } else {
                    Label("aiTools.enhanceImage", systemImage: "sparkles.tv")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .buttonBorderShape(.roundedRectangle(radius: 10))
            .accessibilityIdentifier("editor.aiTools.enhanceButton")
            .disabled(!hasSelectedImage || isProcessingAnyAITask || !viewModel.isRealESRGANAvailable || !viewModel.canRequestUpscale)
        }
    }

    /// 現在選択中のタブがリセット可能かどうかを判定します。
    /// - Parameters: なし
    /// - Returns: リセット可能な場合は`true`
    private func canResetCurrentTab() -> Bool {
        guard let imageElement = imageAdjustment.imageElement else { return false }
        switch selectedTab {
        case .backgroundRemoval:
            // 残存エラーメッセージがあるときだけリセット可能とする
            return viewModel.lastBackgroundRemovalErrorMessage != nil
        case .backgroundBlur:
            return imageElement.backgroundBlurRadius != 0
                || imageElement.backgroundBlurMaskData != nil
                || viewModel.lastBackgroundBlurErrorMessage != nil
        case .upscale:
            return viewModel.lastUpscaleErrorMessage != nil
        }
    }

    /// 現在選択中のタブ状態を既定値へ戻します。
    private func resetCurrentTab() {
        guard let imageElement = imageAdjustment.imageElement else { return }
        switch selectedTab {
        case .backgroundRemoval:
            viewModel.clearBackgroundRemovalError()
        case .backgroundBlur:
            // 履歴イベントのノイズを避けるため、変更がある場合のみ更新します。
            if imageElement.backgroundBlurRadius != 0 {
                imageAdjustment.beginImageAdjustmentEditing(.backgroundBlurRadius)
                imageAdjustment.updateImageAdjustment(.backgroundBlurRadius, value: 0)
                imageAdjustment.commitImageAdjustmentEditing(.backgroundBlurRadius)
            }
            // ぼかしマスクが存在する場合のみ削除します。
            if imageElement.backgroundBlurMaskData != nil {
                viewModel.removeBackgroundBlurMask()
            }
            viewModel.clearBackgroundBlurError()
        case .upscale:
            viewModel.clearUpscaleError()
        }
    }
}
