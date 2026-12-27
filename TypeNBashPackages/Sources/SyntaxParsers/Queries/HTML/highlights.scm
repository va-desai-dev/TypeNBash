; Third-party notice: CotEditor / Syntax (358569c2), Apache-2.0. See THIRDPARTYNOTICES.md.
;
;  highlights.scm
;  for HTML
;
;  CotEditor
;  https://coteditor.com
;
;  © 2026 1024jp
;

; MARK: Keywords
; ----------------------------
(tag_name) @keywords
(erroneous_end_tag_name) @keywords.error


; MARK: Commands
; ----------------------------

(doctype) @commands


; MARK: Attributes
; ----------------------------

(attribute_name) @attributes


; MARK: Strings
; ----------------------------

(attribute
  (attribute_value) @strings)

(attribute
  (quoted_attribute_value) @strings)


; MARK: Characters
; ----------------------------

(entity) @characters


; MARK: Comments
; ----------------------------

(comment) @comments
