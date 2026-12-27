; Third-party notice: CotEditor / Syntax (358569c2), Apache-2.0. See THIRDPARTYNOTICES.md.
;
;  outline.scm
;  for Python
;
;  CotEditor
;  https://coteditor.com
;
;  © 2026 1024jp
;

; Containers
(class_definition
  name: (identifier) @outline.container)

; Values
(assignment
  left: (identifier) @outline.value)

; Functions
(function_definition
  name: (identifier) @outline.function
  parameters: (parameters) @outline.signature.parameters)
