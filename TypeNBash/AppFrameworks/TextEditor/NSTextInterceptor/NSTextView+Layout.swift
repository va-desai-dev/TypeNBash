//
//  NSTextView+Layout.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2016-05-31.
//
//  ---------------------------------------------------------------------------
//
//  © 2016-2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit

// MARK: Range

extension NSTextView {
    
    /// The range of visible characters.
    final var visibleRange: NSRange? {
        
        // fallback to TextKit 1
        guard let textLayoutManager else {
            return self.range(for: self.visibleRect, withoutAdditionalLayout: true)
        }
        
        guard let visibleTextRange = textLayoutManager.textViewportLayoutController.viewportRange else { return nil }
        
        return self.textContentStorage?.range(for: visibleTextRange)
    }
    
    
    /// Returns the range of characters in the given rect.
    ///
    /// - Parameters:
    ///   - rect: The rectangle in text view coordinates.
    ///   - withoutAdditionalLayout: Whether to avoid additional layout.
    /// - Returns: The character range in the given rectangle.
    /// - Note: This API requires TextKit 1.
    final func range(for rect: NSRect, withoutAdditionalLayout: Bool = false) -> NSRange? {
        
        guard
            let layoutManager = self.layoutManager,
            let textContainer = self.textContainer
        else { return nil }
        
        let visibleRect = rect.offset(by: -self.textContainerOrigin)
        let glyphRange = withoutAdditionalLayout
            ? layoutManager.glyphRange(forBoundingRectWithoutAdditionalLayout: visibleRect, in: textContainer)
            : layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        
        return layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
    }
    
    
    /// Returns bounding rectangle (in text view coordinates) enclosing all the given character range.
    ///
    /// - Parameter range: The character range to enclose.
    /// - Returns: The bounding rectangle in text view coordinates.
    /// - Note: This API requires TextKit 1.
    final func boundingRect(for range: NSRange) -> NSRect? {
        
        guard
            let layoutManager = self.layoutManager,
            let textContainer = self.textContainer
        else { return nil }
        
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let boundingRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        
        return boundingRect.offset(by: self.textContainerOrigin)
    }
    
    
    /// Returns bounding rectangles (in text view coordinates) enclosing all the given character range.
    ///
    /// - Parameter range: The character range to enclose.
    /// - Returns: The bounding rectangles in text view coordinates.
    /// - Note: This API requires TextKit 1.
    final func boundingRects(for range: NSRange) -> [NSRect] {
        
        var count = 0
        guard
            let layoutManager = self.layoutManager,
            let textContainer = self.textContainer,
            let rectArray = layoutManager.rectArray(forCharacterRange: range, withinSelectedCharacterRange: range,
                                                    in: textContainer, rectCount: &count)
        else { return [] }
        
        return (0..<count).map { rectArray[$0].offset(by: self.textContainerOrigin) }
    }
}


// MARK: - Layout

extension NSTextView {
    final var scale: CGFloat { enclosingScrollView?.magnification ?? 1 }

    final var wrapsLines: Bool { !isHorizontallyResizable }

    /// Returns the infinite size for textContainer considering writing orientation state.
    final var infiniteSize: CGSize {
        
        // infinite size doesn't work with RTL (2018-01, macOS 10.13).
        (self.baseWritingDirection == .rightToLeft)
            ? CGSize(width: 9_999_999, height: CGSize.infinite.height)
            : .infinite
    }
}
