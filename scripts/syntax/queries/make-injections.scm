; Recipes use the shell grammar while Make's targets and assignments retain their own query.
((shell_text) @injection.content
 (#set! injection.language "bash"))

((shell_command) @injection.content
 (#set! injection.language "bash"))
