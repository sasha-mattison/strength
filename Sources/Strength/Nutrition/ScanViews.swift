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
                LabelConfirmForm(parsed: LabelParser.parse(lines), lines: lines,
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
            // isAvailable is false until camera access is granted, so ask before choosing live or photo.
            var status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                status = AVCaptureDevice.authorizationStatus(for: .video)
            }
            camera = status
            liveScanAvailable = status == .authorized
                && DataScannerViewController.isSupported && DataScannerViewController.isAvailable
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
            DataScannerView(feed: scanner)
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

// MARK: - Confirm form

/// Parsed values, editable, with a name. "Save food & log" stores the food, then opens the
/// EntryEditor for the amount.
private struct LabelConfirmForm: View {
    let lines: [String]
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

    init(parsed: LabelNutrition, lines: [String], makeDraft: @escaping (Food) -> FoodLogEntry,
         onSave: @escaping (FoodLogEntry) -> Bool, onRescan: @escaping () -> Void) {
        self.lines = lines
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

/// The scanner's latest recognised text, as pieces with top-left-origin boxes.
@Observable final class ScannerFeed {
    var pieces: [OCRPiece] = []
}

/// VisionKit live text scanner. Updates `feed` with every change in recognised text.
struct DataScannerView: UIViewControllerRepresentable {
    let feed: ScannerFeed

    func makeUIViewController(context: Context) -> DataScannerViewController {
        DataScannerViewController(recognizedDataTypes: [.text()], qualityLevel: .accurate,
                                  recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
                                  isPinchToZoomEnabled: true, isGuidanceEnabled: true, isHighlightingEnabled: true)
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        guard !vc.isScanning else { return }
        try? vc.startScanning()
        guard context.coordinator.task == nil else { return }
        let feed = feed
        context.coordinator.task = Task { @MainActor in
            for await items in vc.recognizedItems {
                feed.pieces = items.compactMap { item in
                    guard case .text(let t) = item else { return nil }
                    let b = t.bounds
                    let xs = [b.topLeft.x, b.topRight.x, b.bottomLeft.x, b.bottomRight.x]
                    let ys = [b.topLeft.y, b.topRight.y, b.bottomLeft.y, b.bottomRight.y]
                    return OCRPiece(text: t.transcript, minX: Double(xs.min() ?? 0),
                                    minY: Double(ys.min() ?? 0), maxY: Double(ys.max() ?? 0))
                }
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
