; Highlights query for tree-sitter-http
((comment) @keyword.directive
  (#match? @keyword.directive "^#\\s*@(expect|name|needs|timeout|no-inherit|pre-script|post-script)"))

(comment) @comment
(request_separator) @keyword.directive
(method) @keyword.function
(target_url) @string.special.url
(header_name) @type.qualifier
(header_value) @string
(variable_declaration) @variable.builtin
(variable_reference) @variable
