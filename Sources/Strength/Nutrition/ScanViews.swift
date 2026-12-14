import AVFoundation
import PhotosUI
import StrengthCore
import SwiftUI
import Vision
import VisionKit

// MARK: - Label scan

/// Scan a nutrition label, check the values, save it as a food, then log an amount.
/// Live text scanning (VisionKit) when the device supports it; otherwise a still photo read by
/// Vision. Pushed inside LogSheet's NavigationStack, so the EntryEditor's save closes the sheet.
struct LabelScanView: View {
    /// Set when a barcode scan missed: the saved food carries it, so the next scan hits.
    var barcode: String? = nil
    /// The log entry draft for a saved food.
    let makeDraft: (Food) -> FoodLogEntry
    let onSave: (FoodLogEntry) -> Bool

    @Environment(AppModel.self) private var model
    @State private var lines: [String]?
    @State private var reading = false
    @State private var readFailed = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var scanner = ScannerFeed()
    /// nil until checked (and, on first use, asked) in `.task`.
    @State private var camera: AVAuthorizationStatus?
    @State private var liveScanAvailable = false

    private var cameraBlocked: Bool { camera == .denied || camera == .restricted }
    private static let readFailedText = "Couldn't read any text in that photo. Try again closer, flat and well lit."

    var body: some View {
        Group {
            if let lines {
                LabelConfirmForm(parsed: LabelParser.parse(lines), lines: lines, barcode: barcode,
                                 makeDraft: makeDraft, onSave: onSave, onRescan: {
                                    scanner.pieces = []
                                    self.lines = nil
                                })
            } else if camera == nil {
                ProgressView()
            } else if liveScanAvailable {
                liveScan
            } else {
                stillFallback
            }
        }
        .task {
            camera = await CameraAccess.request()
            liveScanAvailable = CameraAccess.liveScanAvailable(camera)
        }
        .navigationTitle("Scan label")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if lines == nil {
                ToolbarItem(placement: .primaryAction) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Choose photo", systemImage: "photo")
                    }
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                reading = true
                let data = try? await item.loadTransferable(type: Data.self)
                await read(data.flatMap(UIImage.init(data:)))
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                if let image { Task { await read(image) } }
            }
            .ignoresSafeArea()
        }
        .overlay {
            if reading { ProgressView("Reading label…").padding().background(.regularMaterial, in: .rect(cornerRadius: 12)) }
        }
    }

    private var liveScan: some View {
        ZStack(alignment: .bottom) {
            DataScannerView(dataTypes: [.text()]) { [scanner] items in
                scanner.pieces = ScannerFeed.pieces(items)
            }
            .ignoresSafeArea(edges: .bottom)
            VStack(spacing: 10) {
                if readFailed {
                    Text(Self.readFailedText)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: .rect(cornerRadius: 10))
                }
                Text(scanner.pieces.isEmpty ? "Fill the frame with the nutrition table"
                     : "\(scanner.pieces.count) text blocks found")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                Button {
                    lines = LabelParser.rows(scanner.pieces)
                } label: {
                    Label("Capture", systemImage: "camera.shutter.button")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(scanner.pieces.isEmpty)
            }
            .padding()
        }
    }

    private var stillFallback: some View {
        List {
            Section {
                if UIImagePickerController.isSourceTypeAvailable(.camera), !cameraBlocked {
                    Button { showCamera = true } label: { Label("Take photo of label", systemImage: "camera") }
                }
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Choose photo", systemImage: "photo.on.rectangle")
                }
                Button { lines = [] } label: { Label("Enter values by hand", systemImage: "square.and.pencil") }
            } footer: {
                Text(readFailed
                     ? Self.readFailedText
                     : DataScannerViewController.isSupported
                        ? "Live scanning needs camera access. You can allow it in Settings, or use a photo."
                        : "Live scanning isn't available on this device. Use a photo of the label.")
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
    }

    private func read(_ image: UIImage?) async {
        reading = true
        defer { reading = false }
        guard let image else { readFailed = true; return }
        let pieces = await TextReader.pieces(in: image)
        let rows = LabelParser.rows(pieces)
        if rows.isEmpty { readFailed = true } else { readFailed = false; lines = rows }
    }
}

// MARK: - Barcode scan

/// Scan a packaged food's barcode. Saved foods (custom, label, logged before) match first, then
/// the downloaded Open Food Facts data. A hit opens the EntryEditor; logging an OFF product saves
/// it as a food. A miss offers the label scan, which saves the food with this barcode.
struct BarcodeScanView: View {
    let makeDraft: (Food) -> FoodLogEntry
    /// Saves the entry, first storing `food` if it isn't saved yet. True on success.
    let onSave: (FoodLogEntry, Food) -> Bool
    /// The label-scan fallback's draft and save.
    let makeLabelDraft: (Food) -> FoodLogEntry
    let onLabelSave: (FoodLogEntry) -> Bool

    /// One barcode, one lookup: detections are ignored, and the camera stopped, unless `.scanning`.
    private enum Phase: Equatable {
        case scanning
        case found(Food)
        /// `code` as shown; `barcode` the canonical form saved with a label-scanned food (nil if invalid).
        case missing(code: String, barcode: String?)
        case failed(String)
    }

    private struct LabelTarget: Hashable { let barcode: String? }

    @Environment(AppModel.self) private var model
    @State private var phase = Phase.scanning
    @State private var editing: Food?
    @State private var labelScan: LabelTarget?
    @State private var camera: AVAuthorizationStatus?
    @State private var liveScanAvailable = false
    @State private var dataInstalled = false
    @State private var typed = ""

    private static let downloadText = "Download food data in Settings"

    var body: some View {
        Group {
            if camera == nil {
                ProgressView()
            } else if liveScanAvailable {
                liveScan
            } else {
                typedFallback
            }
        }
        .task {
            dataInstalled = FoodDataLocation.isInstalled
            camera = await CameraAccess.request()
            liveScanAvailable = CameraAccess.liveScanAvailable(camera)
        }
        .navigationTitle("Scan barcode")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: phase) { _, new in
            if case .found = new { return true } else { return false }
        }
        .navigationDestination(item: $editing) { food in
            EntryEditor(draft: makeDraft(food), food: food, onSave: { onSave($0, food) })
        }
        .navigationDestination(item: $labelScan) { target in
            LabelScanView(barcode: target.barcode, makeDraft: makeLabelDraft, onSave: onLabelSave)
        }
    }

    private var liveScan: some View {
        ZStack(alignment: .bottom) {
            DataScannerView(dataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])], multipleItems: false,
                            active: phase == .scanning && editing == nil && labelScan == nil) { items in
                for case .barcode(let b) in items {
                    guard let code = b.payloadStringValue else { continue }
                    lookUp(code, isUPCE: b.observation.symbology == .upce)
                    return
                }
            }
            .ignoresSafeArea(edges: .bottom)
            VStack(spacing: 10) {
                if !dataInstalled, phase == .scanning {
                    pill("\(Self.downloadText) to look up packaged foods. Foods you've saved still match.")
                }
                resultPanel
            }
            .padding()
        }
    }

    @ViewBuilder private var resultPanel: some View {
        switch phase {
        case .scanning:
            Text("Point at a barcode")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
        case .found(let food):
            VStack(alignment: .leading, spacing: 10) {
                BoardCaption("Found")
                Text(food.name).font(.headline).lineLimit(2)
                Text("\(NumberText.whole(food.kcal)) kcal · P \(NumberText.short(food.protein)) · C \(NumberText.short(food.carbs)) · F \(NumberText.short(food.fat)) per 100 g")
                    .font(.board(.caption, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack {
                    scanAgain
                    Button { editing = food } label: { Text("Log it").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
            }
            .padding()
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
        case .missing(let code, let barcode):
            missPanel(code, barcode: barcode)
                .padding()
                .background(.regularMaterial, in: .rect(cornerRadius: 14))
        case .failed(let message):
            failedPanel(message)
                .padding()
                .background(.regularMaterial, in: .rect(cornerRadius: 14))
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
    }

    private var scanAgain: some View {
        Button("Scan again", systemImage: "arrow.counterclockwise") { phase = .scanning }
            .buttonStyle(.bordered)
    }

    private func failedPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Couldn't look that up").font(.headline)
            Text(message).font(.footnote).foregroundStyle(.secondary)
            scanAgain.controlSize(.large)
        }
    }

    private func missPanel(_ code: String, barcode: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BoardCaption(code)
            Text("Not found. Scan the label instead?").font(.headline)
            if !dataInstalled {
                Text("\(Self.downloadText) to look up packaged foods.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack {
                scanAgain
                Button { labelScan = LabelTarget(barcode: barcode) } label: {
                    Label("Scan label", systemImage: "doc.text.viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
    }

    /// No live scanner (no camera access, or unsupported): type the number under the barcode.
    private var typedFallback: some View {
        List {
            Section {
                HStack {
                    TextField("Barcode number", text: $typed)
                        .keyboardType(.numberPad)
                        .font(.board(.body, weight: .semibold))
                        .onSubmit(lookUpTyped)
                    Button("Look up", action: lookUpTyped)
                        .disabled(Barcode.normalized(typed) == nil)
                }
            } header: {
                BoardCaption("Type the barcode")
            } footer: {
                Text(DataScannerViewController.isSupported
                     ? "Live scanning needs camera access. You can allow it in Settings."
                     : "Live scanning isn't available on this device.")
            }
            .themedRow(model.palette)

            if !dataInstalled, phase == .scanning {
                Section { Text("\(Self.downloadText) to look up packaged foods. Foods you've saved still match.") }
                    .themedRow(model.palette)
            }
            switch phase {
            case .scanning:
                EmptyView()
            case .found(let food):
                Section {
                    Button { editing = food } label: { Label("Log \(food.name)", systemImage: "plus.circle") }
                }
                .themedRow(model.palette)
            case .missing(let code, let barcode):
                Section { missPanel(code, barcode: barcode) }.themedRow(model.palette)
            case .failed(let message):
                Section { failedPanel(message) }.themedRow(model.palette)
            }
        }
        .themedList(model.palette)
    }

    private func lookUpTyped() {
        guard Barcode.normalized(typed) != nil else { return }
        phase = .scanning
        lookUp(typed, isUPCE: false)
    }

    private func lookUp(_ code: String, isUPCE: Bool) {
        guard phase == .scanning, editing == nil, labelScan == nil else { return }
        let barcode = (isUPCE ? Barcode.expandUPCE(code).flatMap(Barcode.normalized) : nil) ?? Barcode.normalized(code)
        dataInstalled = FoodDataLocation.isInstalled
        let products = FoodDataLocation.products()
        do {
            if let food = try model.db.lookupBarcode(code, products: products, isUPCE: isUPCE) {
                phase = .found(food)
                editing = food
            } else {
                phase = .missing(code: barcode ?? code, barcode: barcode)
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

// MARK: - Confirm form

/// Parsed values, editable, with a name. "Save food & log" stores the food, then opens the
/// EntryEditor for the amount.
private struct LabelConfirmForm: View {
    let lines: [String]
    let barcode: String?
    let makeDraft: (Food) -> FoodLogEntry
    let onSave: (FoodLogEntry) -> Bool
    let onRescan: () -> Void

    private enum Basis: Hashable { case serving, per100g }

    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var basis: Basis
    @State private var servingText: String
    @State private var servingLabel: String
    @State private var kcal: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fat: String
    @State private var fiber: String
    @State private var sugar: String
    @State private var sodium: String
    @State private var saving = false
    @State private var saved: Food?
    @State private var logging: Food?

    private static let macroRange: ClosedRange<Double> = 0...2000

    init(parsed: LabelNutrition, lines: [String], barcode: String?, makeDraft: @escaping (Food) -> FoodLogEntry,
         onSave: @escaping (FoodLogEntry) -> Bool, onRescan: @escaping () -> Void) {
        self.lines = lines
        self.barcode = barcode
        self.makeDraft = makeDraft
        self.onSave = onSave
        self.onRescan = onRescan
        func text(_ v: Double?) -> String { v.flatMap { $0.isFinite ? NumberText.short($0) : nil } ?? "" }
        let serving = parsed.validServingGrams
        _basis = State(initialValue: parsed.per100g || serving == nil ? .per100g : .serving)
        _servingText = State(initialValue: text(serving))
        _servingLabel = State(initialValue: parsed.servingLabel ?? "")
        _kcal = State(initialValue: text(parsed.kcal))
        _protein = State(initialValue: text(parsed.protein))
        _carbs = State(initialValue: text(parsed.carbs))
        _fat = State(initialValue: text(parsed.fat))
        _fiber = State(initialValue: text(parsed.fiber))
        _sugar = State(initialValue: text(parsed.sugar))
        _sodium = State(initialValue: text(parsed.sodiumMg))
    }

    private func blank(_ t: String) -> Bool { t.trimmingCharacters(in: .whitespaces).isEmpty }

    /// nil = invalid; .some(nil) = left blank.
    private func optional(_ t: String, in range: ClosedRange<Double>) -> Double?? {
        if blank(t) { return .some(nil) }
        guard let v = NumberText.parse(t, in: range) else { return nil }
        return .some(v)
    }

    private var servingGrams: Double? { NumberText.parse(servingText, in: 1...5000) }

    /// The food as typed, normalised to per 100 g, or nil while anything is invalid.
    private var food: Food? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { return nil }
        guard let k = NumberText.parse(kcal, in: 0...20000),
              let p = optional(protein, in: Self.macroRange), let c = optional(carbs, in: Self.macroRange),
              let f = optional(fat, in: Self.macroRange), let fi = optional(fiber, in: Self.macroRange),
              let su = optional(sugar, in: Self.macroRange), let so = optional(sodium, in: 0...100_000)
        else { return nil }
        var serving: Double?
        if basis == .serving {
            guard let g = servingGrams else { return nil }
            serving = g
        } else if !blank(servingText) {
            guard let g = servingGrams else { return nil }
            serving = g
        }
        let label = servingLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = LabelNutrition(servingGrams: serving, servingLabel: label.isEmpty ? nil : String(label.prefix(60)),
                               per100g: basis == .per100g,
                               kcal: k, protein: p, carbs: c, fat: f, fiber: fi, sugar: su, sodiumMg: so)
        return n.toFood(name: trimmed)
    }

    /// Why the per-100 g values can't be right, if they can't.
    private var implausible: String? {
        guard let f = food else { return nil }
        let all = [f.kcal, f.protein, f.carbs, f.fat] + [f.fiber, f.sugar, f.sodiumMg].compactMap { $0 }
        if !all.allSatisfy(\.isFinite) { return "Check the numbers." }
        if f.kcal > 950 { return "That's over 950 kcal per 100 g. Check calories and the serving size." }
        if f.protein + f.carbs + f.fat > 105 || [f.protein, f.carbs, f.fat, f.fiber ?? 0, f.sugar ?? 0].contains(where: { $0 > 100 }) {
            return "That's more than 100 g of macros per 100 g. Check the values and the serving size."
        }
        if (f.sodiumMg ?? 0) > 40_000 { return "Sodium is too high for 100 g. Is it in mg?" }
        return nil
    }

    private var canSave: Bool { food != nil && implausible == nil && !saving }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text("e.g. Granola"))
                    .textInputAutocapitalization(.words)
            } footer: {
                if blank(name) { Text("Name the food to save it.") }
            }
            .themedRow(model.palette)

            Section {
                Picker("Values are", selection: $basis) {
                    Text("Per serving").tag(Basis.serving)
                    Text("Per 100 g").tag(Basis.per100g)
                }
                .pickerStyle(.segmented)
                field("Serving", text: $servingText, suffix: "g", valid: servingGrams != nil,
                      required: basis == .serving)
                TextField("Serving label", text: $servingLabel, prompt: Text("e.g. 2/3 cup"))
            } header: {
                BoardCaption(basisCaption)
            }
            .themedRow(model.palette)

            Section {
                field("Calories", text: $kcal, suffix: "kcal", valid: NumberText.parse(kcal, in: 0...20000) != nil, required: true)
                field("Protein", text: $protein, suffix: "g", valid: optional(protein, in: Self.macroRange) != nil)
                field("Carbs", text: $carbs, suffix: "g", valid: optional(carbs, in: Self.macroRange) != nil)
                field("Fat", text: $fat, suffix: "g", valid: optional(fat, in: Self.macroRange) != nil)
                field("Fiber", text: $fiber, suffix: "g", valid: optional(fiber, in: Self.macroRange) != nil)
                field("Sugars", text: $sugar, suffix: "g", valid: optional(sugar, in: Self.macroRange) != nil)
                field("Sodium", text: $sodium, suffix: "mg", valid: optional(sodium, in: 0...100_000) != nil)
            } header: {
                BoardCaption("From the label")
            } footer: {
                if let implausible {
                    Text(implausible).foregroundStyle(.red)
                } else if let f = food {
                    Text("Per 100 g: \(NumberText.whole(f.kcal)) kcal · P \(NumberText.short(f.protein)) · C \(NumberText.short(f.carbs)) · F \(NumberText.short(f.fat))")
                } else if NumberText.parse(kcal, in: 0...20000) == nil {
                    Text("Calories are required. Type them in if the scan missed them.")
                }
            }
            .themedRow(model.palette)

            Section {
                Button("Scan again", systemImage: "arrow.counterclockwise", action: onRescan)
                if !lines.isEmpty {
                    DisclosureGroup("Scanned text") {
                        Text(lines.joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .themedRow(model.palette)
        }
        .themedList(model.palette)
        .safeAreaInset(edge: .bottom) {
            Button {
                saveAndLog()
            } label: {
                Text("Save food & log").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canSave)
            .padding()
        }
        .navigationDestination(item: $logging) { food in
            EntryEditor(draft: makeDraft(food), food: food, onSave: onSave)
        }
    }

    private var basisCaption: String {
        switch basis {
        case .per100g: return "Values per 100 g"
        case .serving: return servingGrams.map { "Values per serving (\(NumberText.short($0)) g)" } ?? "Values per serving"
        }
    }

    /// Saves (or, after going back, updates) the food, then opens the amount editor.
    private func saveAndLog() {
        guard !saving, implausible == nil, var f = food else { return }
        saving = true
        defer { saving = false }
        f.id = saved?.id
        f.barcode = barcode
        guard let stored = model.perform({ try model.db.saveFood(f) }) else { return }
        saved = stored
        logging = stored
    }

    private func field(_ title: String, text: Binding<String>, suffix: String, valid: Bool, required: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, text: text, prompt: Text(required ? "Required" : "—"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.board(.body, weight: .semibold))
                .foregroundStyle(text.wrappedValue.isEmpty || valid ? Color.primary : Color.red)
                .frame(maxWidth: 110)
            Text(suffix).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
    }
}

// MARK: - Live scanner

/// Camera permission, shared by the label and barcode scanners.
enum CameraAccess {
    /// The current status, asking first if it hasn't been decided. DataScannerViewController's
    /// isAvailable is false until access is granted, so ask before choosing live or fallback.
    static func request() async -> AVAuthorizationStatus {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        return AVCaptureDevice.authorizationStatus(for: .video)
    }

    @MainActor static func liveScanAvailable(_ status: AVAuthorizationStatus?) -> Bool {
        status == .authorized && DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }
}

/// The scanner's latest recognised text, as pieces with top-left-origin boxes.
@Observable final class ScannerFeed {
    var pieces: [OCRPiece] = []

    static func pieces(_ items: [RecognizedItem]) -> [OCRPiece] {
        items.compactMap { item in
            guard case .text(let t) = item else { return nil }
            let b = t.bounds
            let xs = [b.topLeft.x, b.topRight.x, b.bottomLeft.x, b.bottomRight.x]
            let ys = [b.topLeft.y, b.topRight.y, b.bottomLeft.y, b.bottomRight.y]
            return OCRPiece(text: t.transcript, minX: Double(xs.min() ?? 0),
                            minY: Double(ys.min() ?? 0), maxY: Double(ys.max() ?? 0))
        }
    }
}

/// VisionKit live scanner. Calls `onItems` with every change in the recognised items. Scans only
/// while `active`: turn it off when a screen is pushed over it, so two capture sessions never run.
/// Turning it back on starts a fresh session, so a code still in view is recognised again.
struct DataScannerView: UIViewControllerRepresentable {
    let dataTypes: Set<DataScannerViewController.RecognizedDataType>
    var multipleItems = true
    var active = true
    let onItems: @MainActor ([RecognizedItem]) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        DataScannerViewController(recognizedDataTypes: dataTypes, qualityLevel: multipleItems ? .accurate : .balanced,
                                  recognizesMultipleItems: multipleItems, isHighFrameRateTrackingEnabled: false,
                                  isPinchToZoomEnabled: true, isGuidanceEnabled: true, isHighlightingEnabled: true)
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        let c = context.coordinator
        if !active {
            c.task?.cancel()
            c.task = nil
            if vc.isScanning { vc.stopScanning() }
            return
        }
        // Not scanning while active (first show, re-activated, or the session was interrupted): restart.
        guard !vc.isScanning || c.task == nil else { return }
        c.task?.cancel()
        vc.stopScanning()
        do { try vc.startScanning() } catch { c.task = nil; return }
        let onItems = onItems
        c.task = Task { @MainActor in
            for await items in vc.recognizedItems {
                if Task.isCancelled { break }
                onItems(items)
            }
        }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        coordinator.task?.cancel()
        coordinator.task = nil
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var task: Task<Void, Never>?
    }
}

// MARK: - Still photo

/// Vision text recognition on a still image.
enum TextReader {
    static func pieces(in image: UIImage) async -> [OCRPiece] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
            do { try handler.perform([request]) } catch { return [] }
            // Vision boxes are normalised with a bottom-left origin (in the oriented image); flip y.
            return (request.results ?? []).compactMap { obs -> OCRPiece? in
                guard let text = obs.topCandidates(1).first?.string else { return nil }
                let r = obs.boundingBox
                return OCRPiece(text: text, minX: Double(r.minX), minY: Double(1 - r.maxY), maxY: Double(1 - r.minY))
            }
        }.value
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// Camera still capture (fallback when live scanning is unavailable).
struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPick: (UIImage?) -> Void
        init(onPick: @escaping (UIImage?) -> Void) { self.onPick = onPick }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onPick(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onPick(nil) }
    }
}
