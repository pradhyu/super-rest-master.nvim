; Tree-sitter text objects for .http grammar
(request) @request.outer
(request
  body: (body) @body.inner)
(header) @header.outer
(variable_declaration) @variable.outer
