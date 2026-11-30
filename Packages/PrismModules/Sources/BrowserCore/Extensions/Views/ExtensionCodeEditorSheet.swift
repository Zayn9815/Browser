import ExtensionEngine
import PrismCore
import SwiftUI
import UIKit

/// Built-in code editor sheet for unpacked extension files (`manifest.json`, `.js`, `.css`).
/// Uses a `UITextView` representable with autocorrect/smart-quotes disabled and a quick-symbol
/// accessory bar (`{ } [ ] => ; Tab`), live validation, and Save & Hot Reload.
public struct ExtensionCodeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PrismThemeEngine.self) private var themeEngine

    @State private var extensionRecord: UnpackedExtensionRecord
    @State private var availableFiles: [String] = []
    @State private var selectedFile: String = "manifest.json"
    @State private var editorText: String = ""
    @State private var validationReport: ManifestValidationReport?
    @State private var statusBanner: String?
    @State private var isSaving: Bool = false
    @State private var isLoadingFile: Bool = true

    private let syncService: UnpackedExtensionSyncService
    private let validator: ManifestValidator
    private let onSaveAndHotReload: @MainActor (UnpackedExtensionRecord) async -> ExtensionHotReloadResult?

    public init(
        extensionRecord: UnpackedExtensionRecord,
        initialFile: String = "manifest.json",
        syncService: UnpackedExtensionSyncService = .shared,
        validator: ManifestValidator = .shared,
        onSaveAndHotReload: @escaping @MainActor (UnpackedExtensionRecord) async -> ExtensionHotReloadResult?
    ) {
        _extensionRecord = State(initialValue: extensionRecord)
        _selectedFile = State(initialValue: initialFile)
        self.syncService = syncService
        self.validator = validator
        self.onSaveAndHotReload = onSaveAndHotReload
    }

    public init(
        coordinator: ExtensionRuntimeCoordinator,
        extensionID: String,
        initialFile: String = "manifest.json",
        syncService: UnpackedExtensionSyncService = .shared,
        validator: ManifestValidator = .shared
    ) {
        let installed = coordinator.installedExtensions.first(where: { $0.id == extensionID })
        let mirrorName = installed.map { URL(fileURLWithPath: $0.rootDirectoryPath).lastPathComponent } ?? extensionID
        let record = UnpackedExtensionRecord(
            id: extensionID,
            name: installed?.name ?? extensionID,
            version: installed?.version ?? "1.0.0",
            description: installed?.description ?? "",
            isEnabled: installed?.isEnabled ?? true,
            source: installed?.isUnpackedDev == true ? .unpackedBookmark : .localArchive,
            mirrorDirectoryName: mirrorName
        )
        self.init(
            extensionRecord: record,
            initialFile: initialFile,
            syncService: syncService,
            validator: validator,
            onSaveAndHotReload: { updatedRecord in
                var mutableRecord = updatedRecord
                let result = await ExtensionHotReloader.shared.hotReload(
                    extensionRecord: &mutableRecord,
                    liveWebViews: []
                )
                await coordinator.loadExtensions()
                return result
            }
        )
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        NavigationStack {
            VStack(spacing: 0) {
                fileSelectorBar(tokens: tokens)

                if let report = validationReport, !report.issues.isEmpty {
                    validationStrip(report: report, tokens: tokens)
                }

                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(tokens.accent)
                        Text(statusBanner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.primaryText)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(tokens.elevatedSurface)
                }

                CodeTextViewRepresentable(
                    text: $editorText,
                    textColor: UIColor(tokens.primaryText),
                    tintColor: UIColor(tokens.accent)
                )
                .background(tokens.canvasEdge.opacity(0.65))
            }
            .navigationTitle(extensionRecord.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await saveAndReload() }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Label("Save & Reload", systemImage: "bolt.circle.fill")
                        }
                    }
                    .disabled(isSaving || isLoadingFile)
                }
            }
            .prismThemedScrollChrome()
        }
        .task {
            await loadFilesAndInitialContent()
        }
        .onChange(of: editorText) { _, newValue in
            if selectedFile == "manifest.json" {
                Task { await runLiveValidation(text: newValue) }
            } else {
                validationReport = nil
            }
        }
    }

    @ViewBuilder
    private func fileSelectorBar(tokens: PrismThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availableFiles, id: \.self) { file in
                    Button {
                        Task { await switchFile(to: file) }
                    } label: {
                        Text(file)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(file == selectedFile ? tokens.accentText : tokens.secondaryText)
                            .background(
                                Capsule()
                                    .fill(file == selectedFile ? tokens.accent : tokens.elevatedSurface)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(tokens.elevatedSurface.opacity(0.7))
    }

    @ViewBuilder
    private func validationStrip(report: ManifestValidationReport, tokens: PrismThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(report.issues) { issue in
                    HStack(spacing: 6) {
                        Text(issue.severity.badgeLabel)
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(badgeColor(for: issue.severity, tokens: tokens).opacity(0.25), in: Capsule())
                            .foregroundStyle(badgeColor(for: issue.severity, tokens: tokens))

                        if let loc = issue.locationLabel {
                            Text(loc)
                                .font(.caption2.monospaced())
                                .foregroundStyle(tokens.secondaryText)
                        }

                        Text(issue.message)
                            .font(.caption2)
                            .foregroundStyle(tokens.primaryText)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(tokens.cardSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .background(tokens.canvasTop.opacity(0.8))
    }

    private func badgeColor(for severity: ManifestIssueSeverity, tokens: PrismThemeTokens) -> Color {
        switch severity {
        case .error: return tokens.destructive
        case .warning: return tokens.warning
        case .hint: return tokens.secondaryAccent
        }
    }

    private func loadFilesAndInitialContent() async {
        isLoadingFile = true
        let files = await syncService.listEditableFiles(for: extensionRecord.id)
        availableFiles = files.isEmpty ? ["manifest.json"] : files
        if !availableFiles.contains(selectedFile), let first = availableFiles.first {
            selectedFile = first
        }
        await loadFile(named: selectedFile)
        isLoadingFile = false
    }

    private func switchFile(to file: String) async {
        guard file != selectedFile else { return }
        try? await syncService.writeFile(editorText, relativePath: selectedFile, extensionID: extensionRecord.id)
        selectedFile = file
        await loadFile(named: file)
    }

    private func loadFile(named file: String) async {
        if let text = try? await syncService.readFile(relativePath: file, extensionID: extensionRecord.id) {
            editorText = text
            if file == "manifest.json" {
                await runLiveValidation(text: text)
            } else {
                validationReport = nil
            }
        } else {
            editorText = ""
        }
    }

    private func runLiveValidation(text: String) async {
        let dir = syncService.mirrorDirectory(for: extensionRecord.id)
        validationReport = await validator.validate(jsonString: text, extensionDirectory: dir)
    }

    private func saveAndReload() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await syncService.writeFile(editorText, relativePath: selectedFile, extensionID: extensionRecord.id)
            if let result = await onSaveAndHotReload(extensionRecord) {
                if result.succeeded {
                    statusBanner = "Reloaded in \(result.durationMs) ms · \(result.reinjectedTabCount) tab(s)"
                } else {
                    statusBanner = result.errorMessage ?? "Hot reload failed"
                }
            } else {
                statusBanner = "Saved \(selectedFile)"
            }
        } catch {
            statusBanner = "Save failed: \(error.localizedDescription)"
        }
    }
}

private struct CodeTextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    let textColor: UIColor
    let tintColor: UIColor

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.spellCheckingType = .no
        textView.keyboardDismissMode = .interactive
        textView.backgroundColor = .clear
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textColor = textColor
        textView.tintColor = tintColor
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 24, right: 10)

        let accessory = CodeAccessoryToolbar(textView: textView)
        textView.inputAccessoryView = accessory
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        uiView.textColor = textColor
        uiView.tintColor = tintColor
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeTextViewRepresentable

        init(_ parent: CodeTextViewRepresentable) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }
    }
}

@MainActor
private final class CodeAccessoryToolbar: UIToolbar {
    private weak var targetTextView: UITextView?

    init(textView: UITextView) {
        self.targetTextView = textView
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        barStyle = .default
        let symbols: [(String, String)] = [
            ("{ }", "{}"),
            ("[ ]", "[]"),
            ("=>", " => "),
            (";", ";"),
            ("Tab", "  "),
        ]
        var items: [UIBarButtonItem] = []
        for (title, insertion) in symbols {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
            button.addAction(UIAction { [weak self] _ in
                self?.insertSnippet(insertion)
            }, for: .touchUpInside)
            items.append(UIBarButtonItem(customView: button))
            items.append(UIBarButtonItem.flexibleSpace())
        }
        items.append(UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(dismissKeyboard)))
        setItems(items, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func insertSnippet(_ snippet: String) {
        guard let tv = targetTextView else { return }
        tv.insertText(snippet)
    }

    @objc private func dismissKeyboard() {
        targetTextView?.resignFirstResponder()
    }
}
