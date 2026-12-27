; Third-party notice: CotEditor / Syntax (358569c2), Apache-2.0. See THIRDPARTYNOTICES.md.
;
;  outline.scm
;  for Bash
;
;  CotEditor
;  https://coteditor.com
;
;  © 2026 1024jp
;

; Functions
(function_definition
  name: (word) @outline.function)

; Values
(variable_assignment
  name: (variable_name) @outline.value)
