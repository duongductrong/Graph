; Graph's HCL query. Upstream v1.2.0 ships a parser without highlight queries.
(identifier) @variable
(string_lit) @string
(template_literal) @string
(numeric_lit) @number
(bool_lit) @constant.builtin
(null_lit) @constant.builtin
(comment) @comment
(attribute (identifier) @property)
(block (identifier) @type)
(function_call (identifier) @function)
["=" "!" "!=" "==" "+" "-" "*" "/" "%" "<" ">" "<=" ">=" "&&" "||" "?" ":"] @operator
["(" ")" "[" "]" "{" "}"] @punctuation.bracket
["for" "in" "if"] @keyword
