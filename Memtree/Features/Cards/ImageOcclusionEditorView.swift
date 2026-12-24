import MindAnkiCore
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

/// Interactive editor for drawing, selecting, and deleting rectangular occlusion masks over an image.
struct ImageOcclusionEditorView: View {
    @Binding var payload: ImageOcclusionPayload
    @State private var selectedMaskID: String?
    @State private var draftStart: CGPoint?
    @State private var draftCurrent: CGPoint?
    @State private var showFileImporter = false
    #if os(iOS)
    @State private var photoPickerItem: PhotosPickerItem?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                #if os(iOS)
                let pickerTitle = payload.imageFilename.isEmpty ? "从相册选择图片" : "更换图片"
                PhotosPicker(selection: $photoPickerItem, matching: .images) {
                    Label(pickerTitle, systemImage: "photo")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                #endif

                Button {
                    showFileImporter = true
                } label: {
                    Label(payload.imageFilename.isEmpty ? "导入图片文件" : "更换文件", systemImage: "folder")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Picker("模式", selection: $payload.mode) {
                    ForEach(ImageOcclusionMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 168)
            }

            if let image = MediaImageCache.shared.image(named: payload.imageFilename) {
                occlusionDrawingSurface(image: image)

                HStack(spacing: 8) {
                    Text("已框选 \(payload.masks.count) 处遮挡（拖动图片绘制新遮挡框）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let selID = selectedMaskID, payload.masks.contains(where: { $0.id == selID }) {
                        Button(role: .destructive) {
                            payload.masks.removeAll { $0.id == selID }
                            selectedMaskID = nil
                            reindexGroups()
                        } label: {
                            Label("删除选中框", systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    if !payload.masks.isEmpty {
                        Button(role: .destructive) {
                            payload.masks.removeAll()
                            selectedMaskID = nil
                        } label: {
                            Text("清空")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.plus")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("请选择一张需要挖空记忆的图片（如解剖图、电路图、历史地图、公式推导图）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    importImageData(data, ext: url.pathExtension)
                }
            }
        }
        #if os(iOS)
        .onChange(of: photoPickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        importImageData(data, ext: "jpg")
                    }
                }
            }
        }
        #endif
    }

    private func occlusionDrawingSurface(image: Image) -> some View {
        image
            .resizable()
            .scaledToFit()
            .overlay {
                GeometryReader { geo in
                    let size = geo.size
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 4)
                                    .onChanged { value in
                                        if draftStart == nil {
                                            draftStart = value.startLocation
                                        }
                                        draftCurrent = value.location
                                    }
                                    .onEnded { value in
                                        defer {
                                            draftStart = nil
                                            draftCurrent = nil
                                        }
                                        guard size.width > 10, size.height > 10 else { return }
                                        let minX = min(value.startLocation.x, value.location.x)
                                        let minY = min(value.startLocation.y, value.location.y)
                                        let w = abs(value.location.x - value.startLocation.x)
                                        let h = abs(value.location.y - value.startLocation.y)
                                        guard w >= 12, h >= 12 else { return }
                                        let nextGroup = (payload.masks.map(\.groupIndex).max() ?? 0) + 1
                                        let rect = OcclusionRect(
                                            x: Double(minX / size.width),
                                            y: Double(minY / size.height),
                                            width: Double(w / size.width),
                                            height: Double(h / size.height),
                                            groupIndex: nextGroup
                                        )
                                        payload.masks.append(rect)
                                        selectedMaskID = rect.id
                                    }
                            )

                        ForEach(payload.masks) { mask in
                            let isSelected = (selectedMaskID == mask.id)
                            let frameW = max(12, CGFloat(mask.width) * size.width)
                            let frameH = max(12, CGFloat(mask.height) * size.height)
                            let posX = CGFloat(mask.x) * size.width + frameW / 2
                            let posY = CGFloat(mask.y) * size.height + frameH / 2
                            ZStack {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isSelected ? Color.orange.opacity(0.85) : Color.accentColor.opacity(0.75))
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .stroke(isSelected ? Color.white : Color.primary.opacity(0.35), lineWidth: isSelected ? 2 : 1)
                                Text("\(mask.groupIndex)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: frameW, height: frameH)
                            .position(x: posX, y: posY)
                            .onTapGesture {
                                selectedMaskID = (selectedMaskID == mask.id) ? nil : mask.id
                            }
                        }

                        if let start = draftStart, let current = draftCurrent {
                            let minX = min(start.x, current.x)
                            let minY = min(start.y, current.y)
                            let w = abs(current.x - start.x)
                            let h = abs(current.y - start.y)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.orange.opacity(0.35))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                )
                                .frame(width: w, height: h)
                                .position(x: minX + w / 2, y: minY + h / 2)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.quaternary, lineWidth: 1)
            )
    }

    private func importImageData(_ data: Data, ext: String) {
        if let saved = try? MediaImageCache.shared.saveImportedImageData(data, preferredExtension: ext.isEmpty ? "png" : ext) {
            payload.imageFilename = saved
            payload.masks = []
            selectedMaskID = nil
        }
    }

    private func reindexGroups() {
        for idx in payload.masks.indices {
            payload.masks[idx].groupIndex = idx + 1
        }
    }
}

// MARK: - Native Review Renderer for Image Occlusion Cards

struct ImageOcclusionReviewCanvas: View {
    let occlusion: ImageOcclusionPayload
    let activeGroupIndex: Int
    let revealed: Bool
    var onRequestReveal: (() -> Void)? = nil

    @State private var manuallyPeekedMaskIDs: Set<String> = []

    var body: some View {
        Group {
            if let image = MediaImageCache.shared.image(named: occlusion.imageFilename) {
                image
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        GeometryReader { geo in
                            let size = geo.size
                            ForEach(occlusion.masks) { mask in
                                let isActive = (mask.groupIndex == activeGroupIndex)
                                let isPeeked = manuallyPeekedMaskIDs.contains(mask.id)
                                let shouldMask: Bool = {
                                    if isActive { return !revealed && !isPeeked }
                                    switch occlusion.mode {
                                    case .hideAllGuessOne: return !isPeeked
                                    case .hideOneGuessOne: return false
                                    }
                                }()

                                let frameW = max(12, CGFloat(mask.width) * size.width)
                                let frameH = max(12, CGFloat(mask.height) * size.height)
                                let posX = CGFloat(mask.x) * size.width + frameW / 2
                                let posY = CGFloat(mask.y) * size.height + frameH / 2

                                Group {
                                    if shouldMask {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(isActive ? Color.orange : Color.secondary.opacity(0.92))
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .stroke(Color.white.opacity(0.85), lineWidth: isActive ? 2 : 1)
                                            Text(isActive ? "?" : "\(mask.groupIndex)")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    } else if isActive {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .stroke(Color.green.opacity(0.9), lineWidth: 2)
                                    }
                                }
                                .frame(width: frameW, height: frameH)
                                .position(x: posX, y: posY)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if isActive && !revealed {
                                        onRequestReveal?()
                                    } else if !isActive && occlusion.mode == .hideAllGuessOne {
                                        if manuallyPeekedMaskIDs.contains(mask.id) {
                                            manuallyPeekedMaskIDs.remove(mask.id)
                                        } else {
                                            manuallyPeekedMaskIDs.insert(mask.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(.quaternary, lineWidth: 1)
                    )
            } else {
                Label("找不到图片附件（\(occlusion.imageFilename)）", systemImage: "photo.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .onChange(of: activeGroupIndex) { _, _ in
            manuallyPeekedMaskIDs.removeAll()
        }
        .onChange(of: occlusion) { _, _ in
            manuallyPeekedMaskIDs.removeAll()
        }
    }
}
