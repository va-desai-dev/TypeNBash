//
//  ImagePreviewView.swift
//  TypeNBash
//
//  Created by Vedant A. Desai on 10/24/26.
//
import AVFoundation
import PDFKit
import SwiftUI
import Foundation

struct ImagePreviewView: View {
    /// Raw image bytes — works for both local and SSH previews.
    let data: Data

    var body: some View {
        if let nsImage = NSImage(data: data) {
            FittedImagePreview(image: nsImage)
                .background(AppTheme.shared.card.ignoresSafeArea(edges: .top))
        } else {
            ContentUnavailableView("Unable to load image",
                                   systemImage: "photo.badge.exclamationmark")
        }
    }
}

private struct FittedImagePreview: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> ImageScrollView {
        let scroll = ImageScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // Only the extension paints beyond the document into the toolbar inset.
        let canvas = NSView()
        canvas.clipsToBounds = false
        scroll.documentView = canvas
        let view = NSImageView(image: image)
        view.imageScaling = .scaleProportionallyUpOrDown
        scroll.backdrop.automaticallyPlacesContentView = false
        scroll.backdrop.contentView = view
        scroll.backdrop.wantsLayer = true
        canvas.addSubview(scroll.backdrop)
        return scroll
    }

    func updateNSView(_ scroll: ImageScrollView, context: Context) {}

    final class ImageScrollView: NSScrollView {
        let backdrop = NSBackgroundExtensionView()

        override func layout() {
            super.layout()
            guard let canvas = documentView, let view = backdrop.contentView as? NSImageView,
                  let image = view.image else { return }
            let size = safeAreaRect.size
            let top = contentView.contentInsets.top
            let extent = NSSize(width: size.width, height: size.height + top)
            guard canvas.frame.size != size || backdrop.frame.size != extent || backdrop.layer?.mask == nil else { return }
            canvas.setFrameSize(size)
            backdrop.setFrameSize(extent)
            let area = canvas.bounds.insetBy(dx: 16, dy: 16)
            view.frame = area.isEmpty ? .zero : AVMakeRect(aspectRatio: image.size, insideRect: area)

            // Preserve the card margins so the reflected edges never look like
            // part of the file. The scroll view supplies the native edge effect.
            let path = CGMutablePath()
            path.addRect(view.frame)
            path.addRect(NSRect(x: 0, y: size.height, width: size.width, height: top))
            let mask = CAShapeLayer()
            mask.path = path
            backdrop.layer?.mask = mask
        }
    }
}

struct DocumentPreviewView: NSViewRepresentable {
    /// Raw PDF bytes — works for both local and SSH previews.
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.document = PDFDocument(data: data)
        pdfView.autoScales = true
        return pdfView
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        // The call site keys this view by file (`.id`), so a new file rebuilds the
        // view instead of mutating an existing document here.
    }
}
