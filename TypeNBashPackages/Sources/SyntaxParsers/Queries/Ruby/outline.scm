; Third-party notice: CotEditor / Syntax (358569c2), Apache-2.0. See THIRDPARTYNOTICES.md.
;
;  outline.scm
;  for Ruby
;
;  CotEditor
;  https://coteditor.com
;
;  © 2026 1024jp
;

; Containers
(class
  name: (constant) @outline.container)

(module
  name: (constant) @outline.container)

; Functions
(method
  name: (identifier) @outline.function)

(singleton_method
  name: (identifier) @outline.function)
