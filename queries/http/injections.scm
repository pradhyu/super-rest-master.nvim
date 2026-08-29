; Tree-sitter injections for JSON body blocks in .http files
((request
   (header
     name: (header_name) @_ct (#eq? @_ct "Content-Type")
     value: (header_value) @_cv (#match? @_cv "application/json"))
   body: (body) @injection.content)
 (#set! injection.language "json"))

((request
   body: (body) @injection.content)
 (#set! injection.language "json"))
