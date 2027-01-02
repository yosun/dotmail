import ARKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension ImageTarget {
    /// ARKit can assign a new anchor ID to the same print in the next session.
    func reference() throws -> ReferenceImage {
        guard (0.01...10).contains(width),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw TargetError.invalid }
        let height = width * Double(image.height) / Double(image.width)
        var reference = ReferenceImage(cgimage: image, physicalSize: CGSize(width: width, height: height),
                                       orientation: .up)
        reference.name = id.uuidString
        return reference
    }

    /// Downsample, apply orientation and encode only the pixels, without the original metadata.
    static func thumbnail(from url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw TargetError.invalid }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 16 * 1024 * 1024
        guard let bytes = try file.read(upToCount: limit + 1) else { throw TargetError.invalid }
        guard bytes.count <= limit else { throw TargetError.large }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Double,
              let h = properties[kCGImagePropertyPixelHeight] as? Double
        else { throw TargetError.invalid }
        guard w * h <= 64_000_000 else { throw TargetError.large }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              min(image.width, image.height) >= 100,
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw TargetError.invalid }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw TargetError.invalid }
        return output as Data
    }
}

private enum TargetError: LocalizedError {
    case invalid, large
    var errorDescription: String? {
        switch self {
        case .invalid: "Choose a detailed photo or illustration at least 100 pixels on each side."
        case .large: "Choose an image up to 16 MB and 64 megapixels."
        }
    }
}

struct ImageTargetPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var loading = false
    @State private var photo: (data: Data, preview: UIImage)?
    @State private var name = ""
    @State private var centimeters = ""
    @State private var error: String?
    let onSelect: (ImageTarget) -> Void

    private var width: Double? {
        let value = centimeters.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let cm = Double(value), (1...1000).contains(cm) else { return nil }
        return cm / 100
    }

    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(spacing: 18) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Text("Image target").font(.title2.bold())
                Spacer()
                Button("Use image") {
                    guard let photo, let width else { return }
                    onSelect(ImageTarget(id: UUID(), name: String(title.prefix(64)), width: width, data: photo.data))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(loading || photo == nil || width == nil || title.isEmpty)
            }
            Text("Choose the artwork on a real print, poster or book cover. Match its crop exactly. Distinct details work best.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 26) {
                VStack(spacing: 12) {
                    Group {
                        if loading {
                            ProgressView()
                        } else if let photo {
                            Image(uiImage: photo.preview).resizable().scaledToFit().accessibilityLabel("Target preview")
                        } else {
                            Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 212, height: 150)
                    .background(.black.opacity(0.12), in: .rect(cornerRadius: 14))
                    Button(photo == nil ? "Choose from Files" : "Change image", systemImage: "folder") { importing = true }
                        .disabled(loading)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Name").font(.headline)
                    TextField("Studio poster", text: $name)
                    Text("Printed width").font(.headline)
                    HStack {
                        TextField("1–1000", text: $centimeters).keyboardType(.decimalPad)
                        Text("cm")
                    }
                    if !centimeters.isEmpty && width == nil {
                        Text("Enter a width from 1 to 1000 cm.").font(.callout).foregroundStyle(.yellow)
                    } else {
                        Text("Measure the visible image without its frame.").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .textFieldStyle(.roundedBorder)
            }
            if let error { Text(error).foregroundStyle(.yellow) }
            Label("Dotmail keeps a smaller copy on this device for recognition.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(30)
        .frame(width: 680)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.jpeg, .png, .heic, .heif]) { selection in
            Task { @MainActor in
                loading = true
                error = nil
                photo = nil
                defer { loading = false }
                do {
                    let url = try selection.get()
                    let data = try await Task.detached(priority: .userInitiated) {
                        try ImageTarget.thumbnail(from: url)
                    }.value
                    guard let preview = UIImage(data: data) else { throw TargetError.invalid }
                    photo = (data, preview)
                    centimeters = ""
                    name = String(url.deletingPathExtension().lastPathComponent.prefix(64))
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }
}
