import SwiftUI
import SwiftData
import AVKit
import UniformTypeIdentifiers

/// The full-studio **multi-clip editor** in an edits/CapCut-style layout: a custom top bar (title ·
/// export quality · Export), a preview canvas with the WYSIWYG overlay layer + a custom transport
/// (play/pause + live timecode), a horizontal clip timeline (select · trim · split · reorder), and a
/// **contextual bottom action bar** (Split · Speed · Filter · Transition · Delete, plus project-level
/// Text/Aspect). Editing is model-driven (works on the simulator); preview/export render through
/// PHAsset → AVFoundation and are device-only (the canvas shows a device-only placeholder on the sim).
struct StudioEditorView: View {
    @State private var vm: StudioEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// The ONE sheet / dialog open over the editor (prompt 301) — a tool sheet, the text-style
    /// sheet, a text alert, the music importer, the PiP chooser, the destructive-bake confirm
    /// (prompt 117) or the share sheet. They exclude each other, so they are one value, not a Bool
    /// each. The result alerts (bake saved / failed, export failed) read the view model's state.
    @State private var presented: StudioEditorSheet?
    @State private var textDraft = ""
    @State private var titleDraft = ""
    @State private var overlayTextDraft = ""
    @State private var overlayTextTarget: UUID?

    /// `SessionMedia.id` of a clip to pre-select when the studio opens (e.g. tapping one clip in a
    /// gallery jumps straight to editing it). `nil` keeps the default (no/first selection).
    private let focusClipMediaID: UUID?

    init(project: StudioProject, context: ModelContext, focusClipMediaID: UUID? = nil,
         visibleClipMediaIDs: Set<UUID>? = nil, suggestedClimbCaption: String? = nil,
         suggestedAttemptNumber: Int? = nil) {
        _vm = State(initialValue: StudioEditorViewModel(project: project, context: context,
                                                        visibleClipMediaIDs: visibleClipMediaIDs,
                                                        suggestedClimbCaption: suggestedClimbCaption,
                                                        suggestedAttemptNumber: suggestedAttemptNumber))
        self.focusClipMediaID = focusClipMediaID
    }

    var body: some View {
        // Three pieces, each type-checked on its own: one long modifier chain could not be
        // type-checked in reasonable time on CI (prompt 326).
        withResultAlerts(withEditorSheets(editorLayout))
    }

    /// The editor itself, its lifecycle and the checks on return from another app.
    private var editorLayout: some View {
        VStack(spacing: 0) {
            topBar
            preview
                // What a keyframe or a fade did, for a moment (prompt 330), with a tap on the phone.
                .overlay(alignment: .bottom) { editNotice }
                .animation(.easeInOut(duration: 0.2), value: vm.notice?.id)
                .sensoryFeedback(.success, trigger: vm.notice?.id) { _, new in new != nil && vm.notice?.haptic == true }
            // While a render runs (an export or a bake) editing is locked (prompts 294, 301): the
            // controls are dimmed and off, and one line says why. The view model refuses edits as
            // well. The export's progress and Cancel in the preview stay usable.
            Group {
                transportBar
                timeline
            }
            .studioLocked(!vm.canEdit)
            if let reason = vm.state.lockReason { lockedNotice(reason) }
            Divider().overlay(Color.white.opacity(0.1))
            Group {
                if vm.selectedOverlay != nil { overlayBar } else { actionBar }
            }
            .studioLocked(!vm.canEdit)
        }
        // A bake cannot be cancelled, so it also blocks closing. An export can be closed, which
        // cancels it (prompt 298).
        .interactiveDismissDisabled(!vm.state.canClose)
        #if DEBUG
        // Invisible, and only on a launch with the heart-rate timing seed (prompt 306).
        .background(alignment: .topLeading) { StudioHRTimingDebugView(vm: vm) }
        // A revert-in-Photos control, only on a launch with the device Photos seed (prompt 319).
        .overlay(alignment: .bottomLeading) { StudioDevicePhotosDebugControl(vm: vm) }
        // Its stand-in on the simulator seed (prompt 326).
        .overlay(alignment: .bottomLeading) { StudioHRTimingRevertControl(vm: vm) }
        #endif
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(SnappetColor.workout)
        .task {
            // For a still-live session whose HR isn't flushed yet, supply the live coordinator buffer
            // (both transports merged) as the fallback so mid-session clips still show HR.
            await vm.onAppear {
                WorkoutHRStats.points(from: LiveHRMerge.merge(
                    app.liveWorkout.watch.samples, app.liveWorkout.ble.samples))
            }
            vm.loadOverlayContext(profile: app.userProfile.profile)   // overlay-builder bounds (prompt 28)
            vm.reconcileBakedFlags()   // clear isBaked for assets the user Revert-to-Original'ed (117)
            // Jump straight to the tapped clip (gallery → edit-this-clip), if one was requested.
            if let mid = focusClipMediaID, let clip = vm.clips.first(where: { $0.sessionMediaID == mid }) {
                vm.select(clip.id)
            }
        }
        .onChange(of: vm.exportState) { _, state in
            if case .exported = state { presented = .share }
        }
        // Closing the share sheet deletes the exported temp file (prompt 298).
        .sheet(isPresented: isPresented(.share), onDismiss: { vm.shareSheetDismissed() }) {
            if case let .exported(url) = vm.exportState { ShareSheet(items: [url]) }
        }
        // Leaving the Studio stops a running export and deletes its files (prompt 298). A sheet
        // shown over the Studio does not fire this.
        .onDisappear { vm.studioClosed() }
        // Back from another app, which may have been Photos: ask again whether a baked video
        // was reverted there (prompt 305). Nothing is asked when the session has no baked clip.
        // Both signals are observed: inside a full-screen cover the scene phase may not be
        // delivered, and the notification is. Two calls for one return share one check.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vm.reconcileBakedFlags() }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification)) { _ in
            vm.reconcileBakedFlags()
        }
    }

    /// The tool sheets, text prompts, music importer and picture-in-picture chooser.
    private func withEditorSheets<Content: View>(_ content: Content) -> some View {
        content
        .sheet(item: toolBinding) { tool in
            StudioToolSheet(tool: tool, vm: vm)
                .presentationDetents([(tool == .adjust || tool == .hr || tool == .grid) ? .height(380) : .height(260)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: isPresented(.textStyle)) {
            StudioTextStyleControls(vm: vm)
                .presentationDetents([.height(420)])
                .presentationDragIndicator(.visible)
        }
        .alert("Add text", isPresented: isPresented(.addText)) {
            TextField("Text", text: $textDraft)
            Button("Add") { if !textDraft.isEmpty { vm.addText(textDraft) }; textDraft = "" }
            Button("Cancel", role: .cancel) { textDraft = "" }
        }
        .alert("Rename", isPresented: isPresented(.rename)) {
            TextField("Title", text: $titleDraft)
            Button("Save") { vm.rename(titleDraft) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Edit text", isPresented: isPresented(.editOverlayText)) {
            TextField("Text", text: $overlayTextDraft)
            Button("Save") { if let id = overlayTextTarget { vm.editOverlayText(id, overlayTextDraft) } }
            Button("Cancel", role: .cancel) {}
        }
        .fileImporter(isPresented: isPresented(.musicImporter), allowedContentTypes: [.audio]) { result in
            if case let .success(url) = result { vm.addMusic(from: url) }
        }
        .confirmationDialog("Add picture-in-picture", isPresented: isPresented(.pipChooser),
                            titleVisibility: .visible) {
            ForEach(vm.pipSources, id: \.id) { src in
                Button(src.label) { vm.addPiP(localIdentifier: src.localIdentifier) }
            }
        } message: { Text("Pick a clip to overlay on top of the video.") }
    }

    /// The replace confirmation and the save / export / revert result alerts.
    private func withResultAlerts<Content: View>(_ content: Content) -> some View {
        content
        // Destructive-bake confirm (prompt 117): the honest storage/undo story BEFORE committing.
        // iOS shows its own deletion dialog after this one.
        .alert("Replace the original video?", isPresented: isPresented(.confirmReplace)) {
            Button("Replace & delete original", role: .destructive) {
                Task { await vm.bake(replaceOriginal: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The edited version is saved as the video and the original is deleted — this can't be undone. iOS will ask you to confirm; the original stays in Recently Deleted for 30 days before space is freed. Your session, feed, and this project follow the new video automatically.")
        }
        .alert("Saved to original", isPresented: bakeSavedBinding) {
            Button("OK") { vm.acknowledgeBake() }
        } message: {
            if case .saved(let replaced) = vm.bakeState {
                Text(replaced
                     ? "The edited video replaced the original. The old file sits in Recently Deleted for 30 days."
                     : "The edit is baked into this video everywhere. Photos keeps the original — “Revert to Original” restores it (no space is freed).")
            }
        }
        // Photos took the video but the project could not be saved (prompt 302): not a success.
        .alert(StudioBakeState.projectNotUpdatedTitle, isPresented: bakeProjectNotUpdatedBinding) {
            Button("OK") { vm.acknowledgeBake() }
        } message: {
            if case .savedProjectNotUpdated(let replaced) = vm.bakeState {
                Text(StudioBakeState.projectNotUpdatedMessage(replaced: replaced))
            }
        }
        .alert("Couldn't save to original", isPresented: bakeFailedBinding) {
            Button("OK") { vm.acknowledgeBake() }
        } message: {
            if case .failed(let msg) = vm.bakeState { Text(msg) }
        }
        // An alert, not text in the action bar: that bar is replaced while an overlay is selected,
        // which hid the message (prompt 298).
        .alert("Couldn't export", isPresented: exportFailedBinding) {
            Button("OK") { vm.acknowledgeExportFailure() }
        } message: {
            if case .failed(let msg) = vm.exportState { Text(msg) }
        }
        // A revert in Photos cleared a trim made on the baked video (prompt 326).
        .alert(StudioEditorState.revertMovedTrimTitle, isPresented: revertNoteBinding) {
            Button("OK") { vm.dismissRevertNote() }
        } message: {
            Text(StudioEditorState.revertMovedTrimMessage)
        }
    }

    /// The "Reverted in Photos" note (prompt 326). A named binding, like the other alerts', keeps the
    /// body's modifier chain cheap enough to type-check (an inline `Binding(get:set:)` here timed out on CI).
    private var revertNoteBinding: Binding<Bool> {
        Binding(get: { vm.state.showsRevertNote },
                set: { if !$0 { vm.dismissRevertNote() } })
    }

    /// A Bool binding for one case of `presented`. Closing only clears the case it is bound to,
    /// so a sheet that is going away cannot close the one that replaced it.
    private func isPresented(_ presentation: StudioEditorSheet) -> Binding<Bool> {
        Binding(get: { presented == presentation },
                set: { if !$0, presented == presentation { presented = nil } })
    }

    /// The tool sheet's item binding over `presented`.
    private var toolBinding: Binding<StudioTool?> {
        Binding(get: { presented?.tool },
                set: { tool in
                    if let tool { presented = .tool(tool) } else if presented?.tool != nil { presented = nil }
                })
    }

    /// The one line shown while editing is locked ("Editing is locked while exporting").
    private func lockedNotice(_ reason: String) -> some View {
        HStack(spacing: 8) {
            // Photos is being asked before a render (prompt 305): show that something runs.
            if vm.state.isChecking {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .accessibilityHidden(true)
            }
            Label(reason, systemImage: "lock.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .accessibilityIdentifier("studioLockedNotice")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(white: 0.12))
    }

    private var exportFailedBinding: Binding<Bool> {
        Binding(get: { if case .failed = vm.exportState { return true } else { return false } },
                set: { if !$0 { vm.acknowledgeExportFailure() } })
    }

    /// Alert bindings over the bake state machine (SwiftUI alerts need Bool bindings).
    private var bakeSavedBinding: Binding<Bool> {
        Binding(get: { if case .saved = vm.bakeState { return true } else { return false } },
                set: { if !$0 { vm.acknowledgeBake() } })
    }
    private var bakeProjectNotUpdatedBinding: Binding<Bool> {
        Binding(get: { if case .savedProjectNotUpdated = vm.bakeState { return true } else { return false } },
                set: { if !$0 { vm.acknowledgeBake() } })
    }
    private var bakeFailedBinding: Binding<Bool> {
        Binding(get: { if case .failed = vm.bakeState { return true } else { return false } },
                set: { if !$0 { vm.acknowledgeBake() } })
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.headline) }
                .accessibilityIdentifier("studioClose")
                .accessibilityLabel("Close studio")
                .disabled(!vm.state.canClose)
            Button { titleDraft = vm.title; presented = .rename } label: {
                HStack(spacing: 4) {
                    Text(vm.title).lineLimit(1).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }
            .foregroundStyle(.white)
            .accessibilityLabel("Project name, \(vm.title)")
            .accessibilityHint("Rename the project")
            .studioLocked(!vm.canEdit)
            Spacer()
            // Why Export is off while a clip is not on this phone (prompt 302).
            if let reason = vm.state.exportBlockedReason {
                Text(reason)
                    .font(.caption2.weight(.semibold)).foregroundStyle(.yellow)
                    .lineLimit(2).multilineTextAlignment(.trailing).minimumScaleFactor(0.8)
                    .accessibilityIdentifier("studioExportBlockedReason")
            }
            Menu {
                Picker("Quality", selection: Binding(get: { vm.exportQuality }, set: { vm.exportQuality = $0 })) {
                    ForEach(StudioExportQuality.allCases) { q in Text(q.label).tag(q) }
                }
            } label: {
                Text(vm.exportQuality.label).font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.3)))
            }
            .accessibilityIdentifier("studioQuality")
            .studioLocked(!vm.canEdit)
            // Three destinations (prompt 117 — the bake lane): today's export-as-new, plus the two
            // bake variants when the composition renders into ONE tracked source asset. Copy states
            // the storage truth inline: revertible KEEPS the original (never frees space); only
            // Replace reclaims it, behind an explicit confirm.
            Menu {
                Button { vm.startExport() } label: {
                    Label("Export as new video", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("studioExportNew")
                if vm.canBakeToOriginal {
                    Button { Task { await vm.bake(replaceOriginal: false) } } label: {
                        Label("Save to original · revertible", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier("studioBakeRevertible")
                    Button(role: .destructive) { presented = .confirmReplace } label: {
                        Label("Replace original · frees space", systemImage: "trash.slash")
                    }
                    .accessibilityIdentifier("studioBakeReplace")
                }
            } label: {
                Text("Export").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(SnappetColor.workout, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.white)
            }
            .accessibilityIdentifier("studioExport")
            // Also disabled while EITHER lane renders — two concurrent full AVFoundation exports
            // (a bake + an export) would contend for the AssetCache and stack progress overlays —
            // and until the first preview has loaded.
            .disabled(vm.clips.isEmpty || !vm.state.canExport)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Preview

    @ViewBuilder private var preview: some View {
        ZStack {
            Color.black
            if let player = vm.previewPlayer {
                StudioPlayerLayerView(player: player)
            } else if missingPanel == nil {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.7))
                    // Keyed on the phase: while the Studio opens, nothing has been built yet and
                    // that is not a failure (prompt 303).
                    Text(vm.state.showsBuildingPreview ? "Building preview…" : Self.noPreviewText)
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                }
            }
            if missingPanel == nil { previewCanvas }
            if let panel = missingPanel { missingClipPanel(panel) }
            if let notice = vm.state.media.previewingWithoutNotice {
                // "Preview without it" is on: say what is left out, and offer the choices again.
                Button { vm.showMissingClipOptions() } label: {
                    Label(notice, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.65), in: Capsule())
                        .foregroundStyle(.yellow)
                }
                .padding(8)
                // under the save message when both show
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: vm.state.saveFailure == nil ? .top : .bottom)
                .accessibilityIdentifier("studioMissingClipNotice")
                .accessibilityHint("Shows the choices for the missing clip")
                .disabled(!vm.canEdit)
            }
            if let failure = vm.state.saveFailure {
                // A save that failed (prompt 302). The edit is still in memory; the next save that
                // works removes this by itself.
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(failure.message).font(.caption2).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { vm.dismissSaveFailure() } label: { Image(systemName: "xmark").font(.caption) }
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("studioSaveErrorDismiss")
                        .accessibilityLabel("Close message")
                }
                .padding(10)
                .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .accessibilityIdentifier("studioSaveError")
            }
            if let err = vm.previewError {
                Text(err)
                    .font(.caption2).foregroundStyle(.yellow)
                    .multilineTextAlignment(.center).padding(8)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .accessibilityIdentifier("studioPreviewError")
            }
            if case .exporting(let progress) = vm.exportState {
                VStack(spacing: 12) {
                    ProgressView(value: progress) {
                        Text("Exporting…").font(.subheadline.weight(.semibold))
                    } currentValueLabel: {
                        Text(vm.exportState.exportPercentLabel ?? "").monospacedDigit()
                    }
                    .tint(SnappetColor.workout)
                    .accessibilityIdentifier("studioExportProgress")
                    Text("Keep Snappet open until this finishes.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Cancel", role: .cancel) { vm.cancelExport() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("studioExportCancel")
                        .accessibilityLabel("Cancel export")
                }
                .frame(width: 220)
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            if case .baking = vm.bakeState {
                ProgressView("Saving to original…").padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityIdentifier("studioPreview")
    }

    /// The simulator has no Photos videos, so it never has a preview; a phone has none only when
    /// the preview could not be made.
    private static var noPreviewText: String {
        #if targetEnvironment(simulator)
        return "Preview renders on a device"
        #else
        return "The preview couldn't be made"
        #endif
    }

    /// The panel for a clip that is not on this phone, when the editor is in that phase.
    private var missingPanel: StudioMediaPlan.Panel? {
        if case .clipMissing(let panel) = vm.state.phase { return panel }
        return nil
    }

    /// "Clip 2 is in iCloud" (prompt 302): what is wrong, and the three things that can be done.
    /// A deleted clip has no Download. While the clip downloads the buttons give way to a
    /// progress bar with Cancel.
    private func missingClipPanel(_ panel: StudioMediaPlan.Panel) -> some View {
        VStack(spacing: 10) {
            Image(systemName: panel.canDownload ? "icloud.and.arrow.down" : "questionmark.video")
                .font(.title).foregroundStyle(.white.opacity(0.85))
            Text(panel.title).font(.headline).foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(panel.message).font(.caption).foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let progress = panel.downloadProgress {
                ProgressView(value: progress) {
                    Text("Downloading…").font(.subheadline.weight(.semibold))
                } currentValueLabel: {
                    Text(panel.downloadPercentLabel ?? "").monospacedDigit()
                }
                .tint(SnappetColor.workout)
                .accessibilityIdentifier("studioClipDownloadProgress")
                Button("Cancel", role: .cancel) { vm.cancelClipDownload() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("studioClipDownloadCancel")
                    .accessibilityLabel("Cancel download")
            } else {
                if let error = panel.error {
                    Text(error).font(.caption2).foregroundStyle(.yellow)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("studioClipDownloadError")
                }
                if panel.canDownload {
                    Button { vm.downloadMissingClip() } label: {
                        Text("Download clip").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("studioClipDownload")
                }
                if panel.canPreviewWithout {
                    Button { vm.previewWithoutMissingClips() } label: {
                        Text("Preview without it").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("studioClipPreviewWithout")
                }
                Button(role: .destructive) { vm.removeMissingClip() } label: {
                    Text(panel.removeLabel).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("studioClipRemove")
            }
        }
        .frame(maxWidth: 280)
        .padding()
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 14))
        .padding()
        .disabled(!vm.canEdit)
        .accessibilityIdentifier("studioMissingClipPanel")
    }

    /// WYSIWYG overlay editing layer: the hit boxes, selection and gestures of the text, stickers
    /// and climb tags the preview's compositor draws (prompt 310), and the picture-in-picture and
    /// base frames. Positions map to the same normalized values the export reads. The heart-rate
    /// tile's frame is drawn in it (prompt 329), so the selected item, tile or overlay, is on top.
    private var overlayCanvas: some View {
        StudioOverlayCanvas(overlays: vm.canvasOverlays, ratio: vm.previewRatio,
                            selectedID: vm.selectedOverlayID,
                            currentTime: vm.currentTime,
                            canvasPixels: vm.previewCanvasSize,
                            compositorDrawsOverlays: vm.compositorDrawsOverlays,
                            liveOverlayID: vm.liveOverlayID,
                            canvasDrawnOverlayID: vm.canvasDrawnOverlayID,
                            totalDuration: vm.totalDuration,
                            snapEnabled: vm.snapEnabled,
                            baseFrame: vm.baseFrame,
                            sourceAspects: vm.sourceAspects,
                            baseAspect: vm.baseSourceAspect,
                            onSelect: { vm.selectOverlay($0) },
                            onMove: { vm.setOverlayPosition($0, normalized: $1) },
                            onScale: { vm.setOverlayScale($0, $1) },
                            onLiveEdit: { vm.overlayGestureChanged($0) },
                            // A corner drag is one undo step, as a Size-slider drag is (prompt 329).
                            onResizeGesture: { $0 ? vm.beginGesture() : vm.endGesture() },
                            onFrame: { vm.setOverlayFrame($0, center: $1, size: $2) },
                            onBaseFrame: { vm.setBaseFrame(center: $0, size: $1) },
                            tileSelected: vm.hrTileSelected) {
            // The unified HR stat tile: drawn by the preview's compositor (prompt 311, the export's
            // pixels); this is its draggable + corner-resizable frame, which draws the tile itself
            // only during a drag or resize. Any legacy free-floating-badge overlay is folded into a
            // tile by HRTileMigration on appear.
            if let tile = vm.canvasHRTile {   // nil over a baked clip (prompt 295)
                hrTileFrame(tile)
            }
        }
    }

    /// The layers drawn over the video: the overlay canvas, with the HR tile in it.
    @ViewBuilder private var previewCanvas: some View {
            overlayCanvas
                .allowsHitTesting(vm.canEdit)   // nothing on the canvas moves while a render runs
    }

    private func hrTileFrame(_ tile: HRTile) -> some View {
        let preview = vm.previewTile
        return HRTileEditorView(tile: tile, values: preview.values,
                                fraction: preview.fraction, ratio: vm.previewRatio,
                                compositorDraws: vm.compositorDrawsHRTile,
                                canvasDraws: vm.canvasDrawsHRTile,
                                compositorText: vm.compositorHRTileText,
                                onFrame: { vm.setTileFrame(center: $0, size: $1) },
                                onGesture: { vm.hrTileGestureChanged($0) },
                                selected: vm.hrTileSelected,
                                onSelect: { vm.selectHRTile() })
            .allowsHitTesting(vm.canEdit)
    }

    // MARK: Edit notice (prompt 330)

    @ViewBuilder private var editNotice: some View {
        if let notice = vm.notice {
            Text(notice.text)
                .font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.black.opacity(0.75), in: Capsule())
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.bottom, 12)
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityIdentifier("studioNotice")
                .task(id: notice.id) {
                    AccessibilityNotification.Announcement(notice.text).post()
                    try? await Task.sleep(for: .seconds(2))
                    vm.clearNotice(notice.id)
                }
        }
    }

    // MARK: Transport (play/pause + live timecode + undo/redo)

    private var transportBar: some View {
        HStack(spacing: 16) {
            Button { vm.togglePlay() } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill").font(.title3)
            }
            .accessibilityIdentifier("studioPlayPause")
            .accessibilityLabel(vm.isPlaying ? "Pause" : "Play")
            .disabled(!vm.state.canPlay)
            // Looks disabled with nothing selected, but a tap still says why (prompt 330): a silent
            // disabled diamond read as "keyframes don't work".
            let canKeyframe = vm.selectedOverlay != nil
            Button { vm.addOverlayKeyframeAtPlayhead() } label: { Image(systemName: "diamond.fill").font(.caption) }
                .accessibilityIdentifier("studioKeyframe")
                // diamond.fill carries no default label — without this VoiceOver reads nothing (#79).
                .accessibilityLabel("Add opacity keyframe")
                .accessibilityValue(canKeyframe ? "" : "Unavailable")
                .accessibilityHint(canKeyframe
                                   ? "Keyframes the selected overlay's opacity at the playhead"
                                   : "Select a text, sticker or tag first")
                .opacity(canKeyframe ? 1 : 0.35)
                .help("Add an opacity keyframe for the selected overlay at the playhead")
            Spacer()
            Text("\(timecode(vm.currentTime)) / \(timecode(vm.totalDuration))")
                .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                .accessibilityLabel("Playhead \(timecode(vm.currentTime)) of \(timecode(vm.totalDuration))")
            Spacer()
            Button { vm.undoEdit() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!vm.canUndo).accessibilityIdentifier("studioUndo")
                .accessibilityLabel("Undo")
            Button { vm.redoEdit() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!vm.canRedo).accessibilityIdentifier("studioRedo")
                .accessibilityLabel("Redo")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func timecode(_ s: Double) -> String {
        let total = Int(s.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: Timeline (scrubbable, fixed centre playhead, trim handles)

    private var timeline: some View {
        StudioTimelineView(vm: vm)
            // A container element (prompt 324): an identifier set on the plain view was the one
            // XCUITest saw on every element inside it, hiding `timelineClip`, `timelineTrimLeading`, ….
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("studioTimeline")
    }

    // MARK: Contextual action bar

    @ViewBuilder private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                let hasClip = vm.selectedClip != nil
                barButton("Split", "scissors", enabled: hasClip || vm.previewPlayer != nil) {
                    vm.splitAtPlayhead()
                }
                .accessibilityIdentifier("studioSplit")
                barButton("Speed", "speedometer", enabled: hasClip) { presented = .tool(.speed) }
                barButton("Volume", "speaker.wave.2", enabled: hasClip) { presented = .tool(.volume) }
                barButton("Filter", "camera.filters", enabled: hasClip) { presented = .tool(.filter) }
                barButton("Adjust", "slider.horizontal.3", enabled: hasClip) { presented = .tool(.adjust) }
                barButton("Transition", "arrow.left.arrow.right", enabled: hasClip) { presented = .tool(.transition) }
                barButton("Text", "textformat") { presented = .addText }
                    .accessibilityIdentifier("studioAddText")
                barButton(vm.musicTracks.isEmpty ? "Music" : "Music ✓", "music.note", action: { presented = .musicImporter })
                    .accessibilityIdentifier("studioAddMusic")
                barButton("PiP", "rectangle.on.rectangle", enabled: !vm.pipSources.isEmpty) { presented = .pipChooser }
                    .accessibilityIdentifier("studioAddPiP")
                barButton("Grid", "square.grid.2x2") { presented = .tool(.grid) }
                    .accessibilityIdentifier("studioGridTool")
                barButton(vm.hasClimbOverlay ? "Climb ✓" : "Climb", "signpost.right",
                          enabled: vm.hasClimbInfo) { vm.addClimbNameOverlay() }
                    .accessibilityIdentifier("studioAddClimbName")
                barButton(vm.hrOverlay == nil ? "HR" : "HR ✓", "waveform.path.ecg",
                          enabled: vm.hasHRData) { presented = .tool(.hr) }
                    .accessibilityIdentifier("studioHRTool")
                barButton("Canvas", "aspectratio") { presented = .tool(.aspect) }
                barButton("Delete", "trash", enabled: hasClip, role: .destructive) { vm.deleteSelected() }
                    .accessibilityIdentifier("studioDelete")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .accessibilityIdentifier("studioActionBar")
        .background(Color(white: 0.05))
        .overlay(alignment: .top) {
            if vm.selectedClip == nil {
                Text("Tap a clip to edit it").font(.caption2).foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    // MARK: Overlay controls bar (shown when a text/sticker overlay is selected)

    @ViewBuilder private var overlayBar: some View {
        if let ov = vm.selectedOverlay {
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: overlayIcon(ov))
                        .foregroundStyle(SnappetColor.workout)
                    Text(ov.content).lineLimit(1).font(.subheadline)
                    Spacer()
                    if ov.kind == .text || ov.kind == .climbName {
                        Button {
                            overlayTextTarget = ov.id; overlayTextDraft = ov.content
                            presented = .editOverlayText
                        } label: { Image(systemName: "pencil") }
                            .accessibilityIdentifier("studioEditOverlayText")
                        Button { presented = .textStyle } label: { Image(systemName: "paintbrush") }
                            .accessibilityIdentifier("studioStyleOverlay")
                    }
                    Button(role: .destructive) { vm.deleteOverlay(ov.id) } label: { Image(systemName: "trash") }
                        .accessibilityIdentifier("studioDeleteOverlay")
                    Button { vm.selectOverlay(nil) } label: { Text("Done").font(.caption.weight(.semibold)) }
                }
                if ov.kind == .climbName {
                    // "Show setter" only for a Kilter climb (resolvedClimbUUID != nil) — hidden for
                    // freeform, where it would be a dead no-op (prompt 12 STEP 7b).
                    if vm.canShowClimbSetter {
                        Toggle("Show setter", isOn: Binding(get: { vm.selectedClimbShowsSetter },
                                                            set: { vm.setSelectedClimbShowsSetter($0) }))
                            .font(.caption)
                            .accessibilityIdentifier("studioClimbSetter")
                    }
                    // "Attempt #" (prompt 10): add/remove an "Attempt N" line on THIS climb-name tag for a
                    // clip attached to a specific attempt. Shown only when an attempt number was threaded in.
                    if vm.canShowClimbAttempt {
                        Toggle("Attempt #", isOn: Binding(get: { vm.selectedClimbShowsAttempt },
                                                          set: { vm.setSelectedClimbShowsAttempt($0) }))
                            .font(.caption)
                            .accessibilityIdentifier("studioClimbAttempt")
                    }
                }
                if ov.kind != .video {
                    HStack {
                        Image(systemName: "textformat.size").font(.caption)
                        Slider(value: Binding(get: { ov.scale },
                                              set: { vm.setOverlayScale(ov.id, $0) }), in: 0.5...3,
                               onEditingChanged: { $0 ? vm.beginGesture() : vm.endGesture() })
                            .onDisappear { vm.endGesture() }   // the panel can close mid-drag
                            .accessibilityIdentifier("overlaySize")
                        Text("\(Int(ov.scale * 100))%").font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary).frame(width: 40)
                    }
                }
                if StudioOverlayFade.supports(ov.kind) {
                    HStack(spacing: 8) {
                        fadeButton(.fadeIn, "arrow.up.right", id: "overlayFadeIn")
                        fadeButton(.fadeOut, "arrow.down.right", id: "overlayFadeOut")
                        Spacer()
                    }
                }
                HStack {
                    Image(systemName: "circle.lefthalf.filled").font(.caption)
                    Slider(value: Binding(get: { ov.opacity },
                                          set: { vm.setOverlayOpacity(ov.id, $0) }), in: 0...1,
                           onEditingChanged: { $0 ? vm.beginGesture() : vm.endGesture() })
                        .onDisappear { vm.endGesture() }
                        .accessibilityIdentifier("overlayOpacity")
                    Button { vm.addOverlayKeyframeAtPlayhead() } label: {
                        Label("Keyframe", systemImage: "diamond").font(.caption2)
                    }
                    .accessibilityIdentifier("overlayAddKeyframe")
                    .accessibilityLabel("Add opacity keyframe here")
                    .accessibilityHint("Saves this opacity at the playhead. Two keyframes with different opacity make a custom fade.")
                }
                if !ov.opacityKeyframes.isEmpty {
                    HStack {
                        Image(systemName: "diamond.fill").font(.caption2).foregroundStyle(SnappetColor.workout)
                        Text(ov.opacityKeyframes.count == 1 ? "1 keyframe (add another to animate)"
                             : "\(ov.opacityKeyframes.count) keyframes")
                            .font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear keyframes", role: .destructive) { vm.clearSelectedOverlayKeyframes() }
                            .font(.caption2)
                            .accessibilityIdentifier("overlayClearKeyframes")
                    }
                }
                Text(StudioOverlayFade.supports(ov.kind)
                     ? "Fade in / Fade out: one tap. For your own fade, move the playhead, set the opacity and tap Keyframe; do that at two times. Marks show on the overlay's timeline bar."
                     : "Drag it on the preview to position it. To fade it, move the playhead, set the opacity and tap Keyframe; do that at two times.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .foregroundStyle(.white)
            .background(Color(white: 0.05))
        }
    }

    /// A Fade in / Fade out switch for the selected overlay (prompt 330): filled when on.
    private func fadeButton(_ edge: StudioOverlayFade.Edge, _ icon: String, id: String) -> some View {
        let on = vm.selectedOverlayFade(edge)
        return Button { vm.toggleSelectedOverlayFade(edge) } label: {
            Label(edge.title, systemImage: on ? "checkmark" : icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(on ? SnappetColor.workout : Color.white.opacity(0.12)))
                .foregroundStyle(on ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? "Turns the \(edge.title.lowercased()) off"
                           : "Fades the overlay \(edge == .fadeIn ? "in from its start" : "out at its end") over half a second")
    }

    private func overlayIcon(_ ov: OverlayItem) -> String {
        switch ov.kind {
        case .sticker: return "star.square"
        case .climbName: return "signpost.right"
        case .video: return "rectangle.on.rectangle"
        case .text: return "textformat"
        }
    }

    private func barButton(_ title: String, _ icon: String, enabled: Bool = true,
                           role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.caption2)
            }
            .frame(minWidth: 60)
            .foregroundStyle(enabled ? .white : Color.white.opacity(0.3))
        }
        .disabled(!enabled)
    }
}

private extension View {
    /// The locked look while a render runs: dimmed and not tappable.
    func studioLocked(_ locked: Bool) -> some View {
        disabled(locked).opacity(locked ? 0.35 : 1)
    }
}

private struct StudioToolSheet: View {
    let tool: StudioTool
    @Bindable var vm: StudioEditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            content
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        switch tool {
        case .speed: return "Speed"
        case .volume: return "Volume"
        case .filter: return "Filter"
        case .adjust: return "Adjust"
        case .transition: return "Transition"
        case .aspect: return "Canvas aspect"
        case .hr: return "Heart-rate tile"
        case .grid: return "PiP grid"
        }
    }

    @ViewBuilder private var content: some View {
        switch tool {
        case .speed:
            if let clip = vm.selectedClip {
                Picker("Speed", selection: Binding(get: { clip.speed }, set: { vm.setSelectedSpeed($0) })) {
                    ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { Text("\($0, specifier: "%g")×").tag($0) }
                }.pickerStyle(.segmented)
            }
        case .filter:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(StudioFilter.allCases, id: \.self) { f in
                        Button { vm.setSelectedFilter(f); dismiss() } label: {
                            Text(f.display).font(.caption)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background((vm.selectedClip?.filter == f) ? SnappetColor.workout : Color(white: 0.15),
                                            in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
        case .volume:
            StudioVolumeControls(vm: vm)
        case .adjust:
            StudioAdjustControls(vm: vm)
        case .hr:
            StudioHRControls(vm: vm)
        case .grid:
            StudioGridControls(vm: vm)
        case .transition:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(StudioTransitionKind.allCases, id: \.self) { k in
                        Button { vm.setTransitionAfterSelected(k); dismiss() } label: {
                            Text(k.display).font(.caption)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color(white: 0.15), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
        case .aspect:
            HStack(spacing: 10) {
                ForEach(ClipEditGeometry.OutputAspect.allCases, id: \.self) { a in
                    Button { vm.setAspect(a); dismiss() } label: {
                        Text(a.label).font(.caption)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background((vm.aspect == a) ? SnappetColor.workout : Color(white: 0.15), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }
}

/// The HR-chart tool: enable/disable the overlay + customize colour, size, live-BPM, and zone colour.
/// Position is set by dragging the chart on the preview. Sliders/toggles commit immediately (the HR
/// overlay isn't in the playback composition, so there's no preview rebuild).
private struct StudioHRControls: View {
    @Bindable var vm: StudioEditorViewModel

    var body: some View {
        // Scrollable: the tile builder (catalog + chart toggle + a row per metric) is taller than the
        // sheet, so every metric stays reachable.
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Enable the overlay (spawns the stat tile). The barButton shows "HR ✓" once on.
                Toggle("Show heart-rate tile", isOn: Binding(
                    get: { vm.hrOverlay != nil }, set: { _ in vm.toggleHROverlay() }))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("hrTileEnable")
                if vm.hrTile != nil {
                    HRTileBuilder(vm: vm)
                } else {
                    Text("Turn on to overlay your heart rate and fitness metrics as a single resizable tile.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The HR stat tile builder: pick a design from the catalog, toggle the chart line, and turn each
/// metric on/off (all on by default). The tile itself is dragged/resized on the preview.
private struct HRTileBuilder: View {
    @Bindable var vm: StudioEditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tile design").font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(HRTileTemplate.allCases) { template in
                        let selected = vm.hrTile?.template == template
                        Button { vm.selectTileTemplate(template) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: template.systemImage).font(.title3)
                                Text(template.label).font(.caption2)
                            }
                            .frame(width: 78, height: 64)
                            .background(Color(white: selected ? 0.28 : 0.15), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(SnappetColor.workout, lineWidth: selected ? 2 : 0))
                            .foregroundStyle(.white)
                        }
                        .accessibilityIdentifier("studioTileTemplate.\(template.rawValue)")
                    }
                }
            }
            .accessibilityIdentifier("studioTileTemplatePicker")

            Toggle("Show chart line", isOn: Binding(
                get: { vm.hrTile?.showChart ?? false }, set: { vm.setTileShowChart($0) }))
                .accessibilityIdentifier("hrChartEnable")

            // Whole-tile transparency — drag left to let more of the video show through.
            HStack(spacing: 10) {
                Image(systemName: "circle.lefthalf.filled").font(.caption)
                Text("Opacity").font(.caption).frame(width: 64, alignment: .leading)
                Slider(value: Binding(get: { vm.hrTile?.opacity ?? 1 }, set: { vm.setTileOpacity($0) }),
                       in: HRTile.minOpacity...1,
                       onEditingChanged: { $0 ? vm.beginGesture() : vm.endGesture() })
                    .onDisappear { vm.endGesture() }
                    .accessibilityIdentifier("hrTileOpacity")
                Text("\(Int((vm.hrTile?.opacity ?? 1) * 100))%")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40)
            }

            // Extended HR window (prompt 115) — per-clip lead-in/tail + metrics scope. Targets the
            // clip under the playhead (the same clip the preview tile shows). The info is resolved
            // ONCE here (it rebuilds the placed timeline) and pins the target clip id for the whole
            // control group, so a moving playhead can't retarget a slider drag.
            if let info = vm.hrWindowInfo {
                Divider().overlay(Color.white.opacity(0.1))
                HRWindowControls(vm: vm, info: info)
            }

            Divider().overlay(Color.white.opacity(0.1))
            Text("Metrics").font(.subheadline.weight(.semibold))
            Text("Toggle what to show — the caption under each explains what it means.")
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(vm.tileEntries) { entry in
                HRTileMetricRow(vm: vm, entry: entry)
            }
            if vm.tileHiddenCount > 0 {
                Label("+\(vm.tileHiddenCount) more — drag a corner to enlarge the tile",
                      systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2).foregroundStyle(SnappetColor.workout)
                    .accessibilityIdentifier("studioTileEnlargeHint")
            }
            Text("Drag the tile on the preview to move it; drag a corner to resize.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The extended-HR-window controls (prompt 115): a mini-map of the window (lead | footage | tail),
/// the Lead-in / Tail sliders, the metrics-scope picker, and a Reset row. Per-clip — `info` is
/// resolved once by the parent and pins the target clip id, so a moving playhead can't retarget a
/// drag; sliders show the live value while dragging but COMMIT once on drag-end (one undo entry per
/// drag, the trim slider's house pattern). The mini-map shows the EFFECTIVE lead/tail (what the
/// chart's panes actually cover after session-start / recorded-HR clamping), with honest hints when
/// they differ from the requested values.
private struct HRWindowControls: View {
    @Bindable var vm: StudioEditorViewModel
    let info: StudioEditorViewModel.HRWindowEditorInfo
    /// In-flight slider values (nil = not dragging) — drives the label live, committed on drag-end.
    @State private var dragLead: Double?
    @State private var dragTail: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("HR window").font(.subheadline.weight(.semibold))
                Text("this clip").font(.caption2).foregroundStyle(.secondary)
            }
            // Mini-map: the window's three regions at their real (EFFECTIVE) proportions — the same
            // spans the chart's panes cover, so this strip mirrors the tile 1:1.
            GeometryReader { geo in
                let span = max(0.001, info.effectiveLead + info.footageSec + info.effectiveTail)
                HStack(spacing: 0) {
                    regionCell(seconds: info.effectiveLead, span: span, width: geo.size.width,
                               label: info.effectiveLead > 0 ? "−\(timecode(info.effectiveLead))" : nil,
                               hex: HRWindowRegionStyle.leadHex, alpha: 0.18)
                    regionCell(seconds: info.footageSec, span: span, width: geo.size.width,
                               label: "FOOTAGE \(timecode(info.footageSec))",
                               hex: HRWindowRegionStyle.footageHex, alpha: 0.22)
                    regionCell(seconds: info.effectiveTail, span: span, width: geo.size.width,
                               label: info.effectiveTail > 0 ? "+\(timecode(info.effectiveTail))" : nil,
                               hex: HRWindowRegionStyle.tailHex, alpha: 0.14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.12)))
            }
            .frame(height: 26)
            .accessibilityIdentifier("hrWindowMiniMap")

            slider(label: "Lead-in", committed: info.lead, drag: $dragLead,
                   range: 0...HRClipWindow.maxLeadSec, id: "hrWindowLead") {
                vm.setHRWindowLead($0, clipID: info.clipID)
            }
            if info.effectiveLead < info.lead - 0.5 {
                // Honest clamp hint: the session starts inside the requested lead-in.
                Text("Only \(timecode(info.effectiveLead)) of session before this clip — the lead-in clamps there.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("hrWindowLeadClampHint")
            }
            slider(label: "Tail", committed: info.tail, drag: $dragTail,
                   range: 0...HRClipWindow.maxTailSec, id: "hrWindowTail") {
                vm.setHRWindowTail($0, clipID: info.clipID)
            }
            if info.effectiveTail < info.tail - 0.5 {
                // Honest clamp hint: the session's recorded HR ends inside the requested tail.
                Text("Recorded HR covers \(timecode(info.effectiveTail)) of the \(timecode(info.tail)) tail — the chart stops at the data.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("hrWindowClampHint")
            }
            Text("The chart shows HR beyond the footage; the live dot still tracks the video.")
                .font(.caption2).foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text("Metrics over").font(.caption)
                Picker("Metrics over", selection: Binding(
                    get: { info.scope }, set: { vm.setHRWindowScope($0, clipID: info.clipID) })) {
                    ForEach(HRMetricsScope.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("hrWindowScope")
            }
            if info.isCustomized {
                HStack {
                    Text("Defaults: lead \(timecode(HRClipWindow.defaultLeadSec)) · tail \(timecode(HRClipWindow.defaultTailSec))")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") { vm.resetHRWindow(clipID: info.clipID) }
                        .font(.caption.weight(.semibold)).foregroundStyle(SnappetColor.workout)
                        .accessibilityIdentifier("hrWindowReset")
                }
            }
        }
    }

    private func regionCell(seconds: Double, span: Double, width: CGFloat,
                            label: String?, hex: String, alpha: Double) -> some View {
        ZStack {
            Color(studioHex: hex).opacity(alpha)
            if let label {
                Text(label).font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(studioHex: hex))
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 2)
            }
        }
        .frame(width: max(0, seconds / span) * width)
    }

    /// A stepped slider whose label tracks the drag LIVE but whose value commits once on drag-end —
    /// one undo entry + one save per drag, not one per 1-second step.
    private func slider(label: String, committed: Double, drag: Binding<Double?>,
                        range: ClosedRange<Double>, id: String,
                        commit: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.caption).frame(width: 64, alignment: .leading)
            Slider(value: Binding(get: { drag.wrappedValue ?? committed },
                                  set: { drag.wrappedValue = $0 }),
                   in: range, step: 1,
                   onEditingChanged: { editing in
                       guard !editing, let v = drag.wrappedValue else { return }
                       commit(v)
                       drag.wrappedValue = nil
                   })
                .accessibilityIdentifier(id)
            Text(timecode(drag.wrappedValue ?? committed))
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40)
        }
    }

    private func timecode(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// One metric row in the tile builder: the ON/OFF visibility toggle (all on by default), plus Live /
/// Animate for time-varying metrics (disabled for static aggregates, like the legacy row).
private struct HRTileMetricRow: View {
    @Bindable var vm: StudioEditorViewModel
    let entry: HRTileMetricEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { entry.on }, set: { _ in vm.toggleTileMetric(entry.id) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Label(entry.metric.label, systemImage: entry.metric.systemImage).font(.subheadline)
                    Text(entry.metric.explanation)
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("studioTileMetric.\(entry.metric.rawValue)")
            if entry.on && entry.metric.supportsLive {
                HStack(spacing: 16) {
                    Toggle("Live", isOn: Binding(get: { entry.isLive },
                                                 set: { vm.setTileMetricLive(entry.id, $0) }))
                    Toggle("Animate", isOn: Binding(get: { entry.isAnimated },
                                                    set: { vm.setTileMetricAnimated(entry.id, $0) }))
                        .disabled(!entry.isLive)
                }
                .font(.caption).toggleStyle(.button)
            }
        }
        .padding(.vertical, 2)
    }
}

/// The PiP grid tool: one-tap collage layouts that tile the picture-in-picture clips into cells, plus
/// a snap-to-grid toggle for free placement. Presets map straight onto the PiP overlays in order.
private struct StudioGridControls: View {
    @Bindable var vm: StudioEditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Resize the main video", isOn: Binding(get: { vm.baseFramed },
                                                          set: { _ in vm.toggleBaseFrame() }))
                .font(.subheadline)
                .accessibilityIdentifier("baseFrameToggle")
            Text(vm.baseFramed
                 ? "Drag the \"Main\" frame's corners on the preview to resize the main video; drag its body to move it."
                 : "Turn on to make the main video a resizable cell instead of filling the whole frame.")
                .font(.caption2).foregroundStyle(.secondary)
            Divider().overlay(Color.white.opacity(0.1))
            Text("Arrange picture-in-picture clips into a grid.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(StudioGridLayout.Preset.allCases) { preset in
                    Button { vm.applyPiPGrid(preset) } label: {
                        Text(preset.label).font(.caption.weight(.semibold))
                            .frame(minWidth: 44).padding(.vertical, 10).padding(.horizontal, 6)
                            .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(vm.hasPiP ? .white : Color.white.opacity(0.35))
                    }
                    .disabled(!vm.hasPiP)
                    .accessibilityIdentifier("grid-\(preset.rawValue)")
                }
            }
            Toggle("Snap to grid", isOn: Binding(get: { vm.snapEnabled }, set: { vm.snapEnabled = $0 }))
                .font(.subheadline)
                .accessibilityIdentifier("gridSnap")
            Text("Drag a clip's corners on the preview to resize it; drag the body to move it.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The text-styling sheet for the selected text / climb-name overlay: text colour, highlight (None +
/// colours), font preset, and bold / italic. Every control commits immediately — the compositor draws
/// overlays from the preview's live feed (prompt 310), so there's no preview rebuild.
private struct StudioTextStyleControls: View {
    @Bindable var vm: StudioEditorViewModel
    private let swatches = ["#FFFFFF", "#000000", "#FF3B30", "#FF9F0A", "#FFD60A", "#30D158", "#0A84FF", "#BF5AF2"]

    var body: some View {
        if let ov = vm.selectedOverlay {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Text style").font(.headline)

                    caption("Colour")
                    swatchRow(selected: ov.colorHex) { vm.setOverlayColor(ov.id, $0) }

                    caption("Highlight")
                    HStack(spacing: 10) {
                        noneSwatch(selected: ov.highlightHex == nil) { vm.setOverlayHighlight(ov.id, nil) }
                        ForEach(swatches, id: \.self) { hex in
                            swatch(hex, selected: ov.highlightHex == hex) { vm.setOverlayHighlight(ov.id, hex) }
                        }
                    }

                    caption("Font")
                    Picker("Font", selection: Binding(get: { ov.font }, set: { vm.setOverlayFont(ov.id, $0) })) {
                        ForEach(StudioFont.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("overlayFont")

                    HStack(spacing: 12) {
                        Toggle(isOn: Binding(get: { ov.bold }, set: { vm.setOverlayBold(ov.id, $0) })) {
                            Image(systemName: "bold")
                        }
                        .toggleStyle(.button).accessibilityIdentifier("overlayBold")
                        Toggle(isOn: Binding(get: { ov.italic }, set: { vm.setOverlayItalic(ov.id, $0) })) {
                            Image(systemName: "italic")
                        }
                        .toggleStyle(.button).accessibilityIdentifier("overlayItalic")
                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .padding()
            }
            .tint(SnappetColor.workout)
        } else {
            Text("Select a text overlay").foregroundStyle(.secondary).padding()
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(.secondary)
    }
    private func swatchRow(selected: String, _ set: @escaping (String) -> Void) -> some View {
        HStack(spacing: 10) {
            ForEach(swatches, id: \.self) { hex in swatch(hex, selected: selected == hex) { set(hex) } }
        }
    }
    private func swatch(_ hex: String, selected: Bool, _ tap: @escaping () -> Void) -> some View {
        Circle().fill(Color(studioHex: hex)).frame(width: 28, height: 28)
            .overlay(Circle().stroke(.gray.opacity(0.4), lineWidth: 1))
            .overlay(Circle().stroke(.white, lineWidth: selected ? 2.5 : 0))
            .onTapGesture { tap() }
    }
    private func noneSwatch(selected: Bool, _ tap: @escaping () -> Void) -> some View {
        Image(systemName: "slash.circle")
            .font(.system(size: 22)).foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .overlay(Circle().stroke(.white, lineWidth: selected ? 2.5 : 0))
            .onTapGesture { tap() }
    }
}

/// The Volume tool: original-audio volume slider + mute for the selected clip. Commits on release
/// (one preview rebuild per drag). Maps to `TimelineClip.volume` → an `AVAudioMix` in the composer.
private struct StudioVolumeControls: View {
    @Bindable var vm: StudioEditorViewModel
    @State private var value: Double = 1

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 28)
                Slider(value: $value, in: 0...1, onEditingChanged: { editing in
                    if !editing { vm.setSelectedVolume(value) }
                })
                .accessibilityIdentifier("volumeSlider")
                Text("\(Int(value * 100))%").font(.caption.monospacedDigit()).frame(width: 44)
            }
            Button(value == 0 ? "Unmute" : "Mute") {
                value = value == 0 ? 1 : 0
                vm.setSelectedVolume(value)
            }
            .font(.caption).foregroundStyle(SnappetColor.workout)
        }
        .onAppear { value = vm.selectedClip?.volume ?? 1 }
    }
}

/// The Adjust tool: brightness/contrast/saturation sliders for the selected clip. Each slider holds a
/// local value and **commits on release** (`onEditingChanged`) so the preview rebuilds once per drag,
/// not per tick. Maps to `ClipAdjust` → `CIColorControls` in the composer.
private struct StudioAdjustControls: View {
    @Bindable var vm: StudioEditorViewModel
    @State private var value: ClipAdjust = .neutral

    var body: some View {
        VStack(spacing: 12) {
            slider("Brightness", $value.brightness, -0.5...0.5)
            slider("Contrast", $value.contrast, 0.5...1.5)
            slider("Saturation", $value.saturation, 0...2)
            Button("Reset") { value = .neutral; vm.setSelectedAdjust(.neutral) }
                .font(.caption).foregroundStyle(SnappetColor.workout)
        }
        .onAppear { value = vm.selectedClip?.adjust ?? .neutral }
    }

    private func slider(_ label: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).font(.caption).frame(width: 80, alignment: .leading)
            Slider(value: binding, in: range, onEditingChanged: { editing in
                if !editing { vm.setSelectedAdjust(value) }
            })
            .accessibilityIdentifier("adjust-\(label)")
        }
    }
}

