" Vim syntax file for super-rest-master response workbench buffers
" Language: REST Response (super-rest-master.nvim)

if exists("b:current_syntax")
  finish
endif

" Ensure syntax syncing from start to prevent flaky/delayed highlighting on scroll
syn sync fromstart

" Embedded JSON syntax
syn include @respJson syntax/json.vim

" 1. Delimiters and Box Drawings
syn match respBox "[╔╗╚╝║═─]"
syn match respSeparator "^═\+$"
syn match respDivider "^─\+$"

" 2. Section Headers
syn match respSectionTitle "^───\s*\(Request Payload\|Response Body\|Headers\|Timing\)\s*───*$"
syn match respBanner "^HTTP\/[0-9\.]\+\s\+\d\+.*$" contains=respStatusOk,respStatusWarn,respStatusError,respStatusRedirect

" 3. Status Badges & Icons
syn match respStatusOk "✔\s*2\d\d\s*[A-Za-z ]*"
syn match respStatusRedirect "➜\s*3\d\d\s*[A-Za-z ]*"
syn match respStatusWarn "✖\s*4\d\d\s*[A-Za-z ]*"
syn match respStatusError "✖\s*\(5\d\d\|0\|Error\)\s*[A-Za-z ]*"

" 4. Request Header lines in Multi-view: [1/10] ✔ 200 OK ...
syn match respItemIndex "^\[\d\+\/\d\+\]"
syn match respSlug "(###\s*[^)]\+)"

" 5. Response Headers (Key: Value)
syn match respHeaderName "^[A-Za-z0-9_-]\+\ze\s*:" nextgroup=respHeaderColon
syn match respHeaderColon ":" contained nextgroup=respHeaderValue skipwhite
syn match respHeaderValue ".*$" contained

" 6. Timing metrics lines
syn match respTimingLabel "^\(DNS Lookup\|TCP Connect\|TLS Handshake\|TTFB (Server)\|Total\):"

" 7. Guaranteed JSON Token Fallbacks (ensures vibrant JSON colors even without nested syntax sync)
syn match respJsonKey "\v\"[a-zA-Z0-9_\-\.\$]+\"\ze\s*:"
syn match respJsonString "\v:\s*\zs\"(\\.|[^\"])*\""
syn match respJsonNumber "\v:\s*\zs\-?\d+(\.\d+)?([eE][+-]?\d+)?"
syn keyword respJsonBoolean true false null

" 8. Body JSON regions
syn region respReqBodyJson
      \ start="^───\s*Request Payload\s*───*"
      \ end="^\ze───\|^\ze═\+\|^\%$"
      \ contains=@respJson,respSectionTitle,respJsonKey,respJsonString,respJsonNumber,respJsonBoolean
      \ keepend

syn region respResBodyJson
      \ start="^───\s*Response Body\s*───*"
      \ end="^\ze───\|^\ze═\+\|^\%$"
      \ contains=@respJson,respSectionTitle,respJsonKey,respJsonString,respJsonNumber,respJsonBoolean
      \ keepend

" Highlight links
hi def link respBox            Comment
hi def link respSeparator      Comment
hi def link respDivider        Delimiter
hi def link respSectionTitle   Title
hi def link respBanner         Statement

hi def link respStatusOk       DiagnosticOk
hi def link respStatusRedirect DiagnosticInfo
hi def link respStatusWarn     DiagnosticWarn
hi def link respStatusError    DiagnosticError

hi def link respItemIndex      Statement
hi def link respSlug           Identifier

hi def link respHeaderName     Type
hi def link respHeaderColon    Delimiter
hi def link respHeaderValue    String
hi def link respTimingLabel    Special

hi def link respJsonKey        Keyword
hi def link respJsonString     String
hi def link respJsonNumber     Number
hi def link respJsonBoolean    Boolean

let b:current_syntax = "super_rest_master_response"
