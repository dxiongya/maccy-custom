import AppKit.NSImage
import ImageIO
import Vision

enum HistoryImageSource: Sendable {
  case data(Data)
  case file(URL)
}

// CGImage is immutable; AppKit image objects are created only on the main actor.
struct RenderedHistoryImage: @unchecked Sendable {
  let image: CGImage
  let pointSize: NSSize
  let pixelSize: NSSize
}

// Serialize decoding away from the UI thread, without keeping full-size decoded originals alive.
actor HistoryImageRenderer {
  static let shared = HistoryImageRenderer()

  func render(_ input: HistoryImageSource, fitting limit: NSSize, scale: CGFloat) -> RenderedHistoryImage? {
    autoreleasepool { renderBitmap(input, fitting: limit, scale: scale) }
  }

  // Serial, bounded OCR avoids retaining full-resolution decoded originals and
  // makes cancellation effective before a queued recognition starts.
  func recognizeText(_ input: HistoryImageSource) -> String? {
    autoreleasepool {
      guard !Task.isCancelled,
            let bitmap = renderBitmap(input, fitting: NSSize(width: 2560, height: 2560), scale: 1) else { return nil }
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .fast
      do {
        try VNImageRequestHandler(cgImage: bitmap.image).perform([request])
        guard !Task.isCancelled else { return nil }
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
      } catch { return nil }
    }
  }

  private func renderBitmap(_ input: HistoryImageSource, fitting limit: NSSize, scale: CGFloat) -> RenderedHistoryImage? {
    guard !Task.isCancelled else { return nil }
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    let source: CGImageSource?
    switch input {
    case .data(let data): source = CGImageSourceCreateWithData(data as CFData, options)
    case .file(let url): source = CGImageSourceCreateWithURL(url as CFURL, options)
    }
    guard let source,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Double,
          let height = properties[kCGImagePropertyPixelHeight] as? Double,
          width > 0, height > 0 else { return nil }
    let rotated = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
    let pixels = NSSize(width: rotated ? height : width, height: rotated ? width : height)
    let dpiX = max(1, properties[kCGImagePropertyDPIWidth] as? Double ?? 72)
    let dpiY = max(1, properties[kCGImagePropertyDPIHeight] as? Double ?? 72)
    let natural = NSSize(width: pixels.width * 72 / (rotated ? dpiY : dpiX),
                         height: pixels.height * 72 / (rotated ? dpiX : dpiY))
    let ratio = min(1, limit.width / natural.width, limit.height / natural.height)
    let points = NSSize(width: natural.width * ratio, height: natural.height * ratio)
    let maxPixels = max(1, ceil(min(max(pixels.width, pixels.height), max(points.width, points.height) * scale)))
    guard !Task.isCancelled,
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
          ] as CFDictionary) else { return nil }
    return RenderedHistoryImage(image: image, pointSize: points, pixelSize: pixels)
  }
}

// Based on https://stackoverflow.com/questions/73062803/resizing-nsimage-keeping-aspect-ratio-reducing-the-image-size-while-trying-to-sc.
extension NSImage {
  /// Returns the pixel dimensions of the image.
  /// On Retina displays, this differs from `size` which returns logical points.
  var pixelSize: NSSize {
    if let bitmapRep = representations.first(where: { $0 is NSBitmapImageRep }) as? NSBitmapImageRep {
      return NSSize(width: CGFloat(bitmapRep.pixelsWide), height: CGFloat(bitmapRep.pixelsHigh))
    }
    // Fallback to logical size if no bitmap representation is available
    return size
  }
  func resized(to newSize: NSSize) -> NSImage {
    let ratioX = newSize.width / size.width
    let ratioY = newSize.height / size.height
    let ratio = ratioX < ratioY ? ratioX : ratioY
    let newHeight = size.height * ratio
    let newWidth = size.width * ratio
    let newSize = NSSize(width: newWidth, height: newHeight)

    // Don't attempt to size up.
    if newSize.height >= size.height {
      return self
    }

    return NSImage(size: newSize, flipped: false) { destRect in
      if let context = NSGraphicsContext.current {
        context.imageInterpolation = .high
        self.draw(in: destRect, from: NSRect.zero, operation: .copy, fraction: 1)
      }

      return true
    }
  }
}
