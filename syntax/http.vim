" Vim syntax file for .http and .rest files
" Language: HTTP Request (super-rest-master.nvim)

if exists("b:current_syntax")
  finish
endif

syn sync fromstart

" 1. Regular Comments (greyed out)
syn match httpComment "^\s*#\s*\([^@].*\|$\)" contains=@Spell
syn match httpComment "^\s*//.*$" contains=@Spell

" 2. Request Delimiters (### request-name)
syn match httpDelimiter "^###.*$"

" 3. Variable Declarations (@var = value)
syn match httpVarDecl "^@[a-zA-Z0-9_]\+" nextgroup=httpVarAssign skipwhite
syn match httpVarAssign "=" contained nextgroup=httpVarValue skipwhite
syn match httpVarValue ".*$" contained contains=httpVariable,httpEnvVar,httpShellVar

syn match httpVariable "@[a-zA-Z0-9_]\+"
syn match httpEnvVar "{{[a-zA-Z0-9_.-]\+}}"
syn match httpShellVar "\${[a-zA-Z0-9_.:-]\+}"

" 4. Directives (# @name, # @needs, # @timeout, # @no-inherit, # @loop, # @loop-max, # @loop-count)
syn match httpDirectiveTag "#\s*@\(name\|needs\|timeout\|no-inherit\|loop\|loop-max\|loop-count\)\>"
syn match httpDirectiveVal "#\s*@\(name\|needs\|timeout\|no-inherit\|loop\|loop-max\|loop-count\)\>\s\+\zs.*$"

" 5. @expect Assertion Directives (Clean & balanced)
syn match httpExpectTag "#\s*@expect\>" nextgroup=httpExpectExpr skipwhite
syn match httpExpectExpr ".*$" contained contains=httpExpectString,httpExpectNumber,httpExpectOp
syn match httpExpectOp "\(==\|!=\|<=\|>=\|<\|>\|contains\|exists\|empty\)" contained
syn match httpExpectString "\"[^\"]*\"" contained
syn match httpExpectNumber "\<\d\+\(ms\)\?\>" contained

" 6. Embedded Lua Scripting for # @pre-script and # @post-script
unlet! b:current_syntax
silent! syn include @httpLua syntax/lua.vim
unlet! b:current_syntax

syn match httpScriptTag "^#\s*@\(pre-script\|end-pre-script\|post-script\|end-post-script\)"

syn region httpPreScriptRegion
      \ start="^#\s*@pre-script"
      \ end="^#\s*@end-pre-script"
      \ contains=@httpLua,httpScriptTag
      \ keepend

syn region httpPostScriptRegion
      \ start="^#\s*@post-script"
      \ end="^#\s*@end-post-script"
      \ contains=@httpLua,httpScriptTag
      \ keepend

" 7. External file body import (< ./path.json)
syn match httpFileImport "^\s*<\s*.\+$"

" 8. HTTP Methods
syn keyword httpMethod GET POST PUT PATCH DELETE HEAD OPTIONS TRACE CONNECT nextgroup=httpURL skipwhite

" 9. URLs & Target Path
syn match httpURL "\%(https\?:\/\/\|\/\|@[a-zA-Z0-9_]\+\|\${[a-zA-Z0-9_.:-]\+}\)\S*" contains=httpVariable,httpEnvVar,httpShellVar

" 10. Headers
syn match httpHeaderName "^[A-Za-z0-9_-]\+\ze\s*:" nextgroup=httpHeaderColon
syn match httpHeaderColon ":" contained nextgroup=httpHeaderValue skipwhite
syn match httpHeaderValue ".*$" contained contains=httpVariable,httpEnvVar,httpShellVar

" 11. Embedded JSON syntax highlighting for request body blocks
unlet! b:current_syntax
silent! syn include @httpJson syntax/json.vim
unlet! b:current_syntax

syn region httpBodyJson
      \ start="^\s*{"
      \ start="^\s*\["
      \ end="^\ze###"
      \ end="\%$"
      \ contains=@httpJson,httpJsonKey,httpJsonString,httpJsonNumber,httpJsonBool,httpJsonNull,httpJsonBraces,httpJsonColon,httpJsonComma,httpVariable,httpEnvVar,httpShellVar
      \ keepend

" Dedicated direct JSON token matchers (ensures crisp JSON highlighting in all themes)
syn match httpJsonKey contained '"[^"]\+"\ze\s*:' contains=httpVariable,httpEnvVar,httpShellVar
syn match httpJsonString contained ':\s*\zs"[^"]*"' contains=httpVariable,httpEnvVar,httpShellVar
syn match httpJsonString contained ',\s*\zs"[^"]*"' contains=httpVariable,httpEnvVar,httpShellVar
syn match httpJsonString contained '\[\s*\zs"[^"]*"' contains=httpVariable,httpEnvVar,httpShellVar
syn match httpJsonNumber contained ':\s*\zs-\?\d\+\(\.\d\+\)\?\([eE][+-]\?\d\+\)\?'
syn match httpJsonNumber contained ',\s*\zs-\?\d\+\(\.\d\+\)\?\([eE][+-]\?\d\+\)\?'
syn match httpJsonNumber contained '\[\s*\zs-\?\d\+\(\.\d\+\)\?\([eE][+-]\?\d\+\)\?'
syn keyword httpJsonBool contained true false
syn keyword httpJsonNull contained null
syn match httpJsonBraces contained "[{}[\]]"
syn match httpJsonColon contained ":"
syn match httpJsonComma contained ","

" Highlight links (Clean, balanced, non-distracting)
hi def link httpComment         Comment
hi def link httpDelimiter       Title
hi def link httpVarDecl         Identifier
hi def link httpVarAssign       Delimiter
hi def link httpVarValue        String
hi def link httpVariable        Identifier
hi def link httpEnvVar          Special
hi def link httpShellVar        Special

hi def link httpDirectiveTag    PreProc
hi def link httpDirectiveVal    String
hi def link httpScriptTag       PreProc

hi def link httpExpectTag       PreProc
hi def link httpExpectExpr      Normal
hi def link httpExpectOp        Operator
hi def link httpExpectString    String
hi def link httpExpectNumber    Number

hi def link httpFileImport      Include
hi def link httpMethod          Keyword
hi def link httpURL             Underlined
hi def link httpHeaderName      Type
hi def link httpHeaderColon     Delimiter
hi def link httpHeaderValue     String

" JSON body highlight links
hi def link httpJsonKey         Identifier
hi def link httpJsonString      String
hi def link httpJsonNumber      Number
hi def link httpJsonBool        Boolean
hi def link httpJsonNull        Constant
hi def link httpJsonBraces      Delimiter
hi def link httpJsonColon       Delimiter
hi def link httpJsonComma       Delimiter

let b:current_syntax = "http"
