import Foundation
import SwiftTreeSitter
import TreeSitterSwift
import TreeSitterPython
import TreeSitterJavaScript
import TreeSitterTypeScript
import TreeSitterTSX
import TreeSitterC
import TreeSitterCPP
import TreeSitterCSharp
import TreeSitterGo
import TreeSitterRust
import TreeSitterJava
import TreeSitterKotlin
import TreeSitterRuby
import TreeSitterPHP
import TreeSitterLua
import TreeSitterBash
import TreeSitterHTML
import TreeSitterCSS
import TreeSitterJSON
import TreeSitterYAML
import TreeSitterTOML
import TreeSitterXML
import TreeSitterSql
import TreeSitterMarkdown
import TreeSitterDockerfile
import TreeSitterObjc
import TreeSitterDart
import TreeSitterHCL
import TreeSitterMake
import TreeSitterCmake
import TreeSitterScala

/// Every required query is explicit: missing resources fail that grammar rather than silently
/// publishing partial colours. Base queries precede language-specific overrides.
struct SyntaxGrammar {
    struct QueryFile {
        let bundle: String
        let path: String
        init(_ module: String, _ path: String = "highlights.scm") {
            bundle = "\(module)_\(module)"
            self.path = path
        }
    }
    let language: Language
    let highlights: [QueryFile]
    var injections: QueryFile? = nil
}

extension SyntaxLanguage {
    var grammar: SyntaxGrammar {
        typealias File = SyntaxGrammar.QueryFile
        let js = File("TreeSitterJavaScript")
        let params = File("TreeSitterJavaScript", "highlights-params.scm")
        let jsx = File("TreeSitterJavaScript", "highlights-jsx.scm")
        switch self {
        case .swift: return SyntaxGrammar(language: Language(tree_sitter_swift()), highlights: [File("TreeSitterSwift")])
        case .python: return SyntaxGrammar(language: Language(tree_sitter_python()), highlights: [File("TreeSitterPython")])
        case .javascript: return SyntaxGrammar(language: Language(tree_sitter_javascript()), highlights: [js, params, jsx])
        case .typescript: return SyntaxGrammar(language: Language(tree_sitter_typescript()), highlights: [js, File("TreeSitterTypeScript")])
        case .tsx: return SyntaxGrammar(language: Language(tree_sitter_tsx()), highlights: [js, File("TreeSitterTypeScript"), jsx])
        case .c: return SyntaxGrammar(language: Language(tree_sitter_c()), highlights: [File("TreeSitterC")])
        case .cpp: return SyntaxGrammar(language: Language(tree_sitter_cpp()), highlights: [File("TreeSitterC"), File("TreeSitterCPP")])
        case .csharp: return SyntaxGrammar(language: Language(tree_sitter_c_sharp()), highlights: [File("TreeSitterCSharp")])
        case .go: return SyntaxGrammar(language: Language(tree_sitter_go()), highlights: [File("TreeSitterGo")])
        case .rust: return SyntaxGrammar(language: Language(tree_sitter_rust()), highlights: [File("TreeSitterRust")])
        case .java: return SyntaxGrammar(language: Language(tree_sitter_java()), highlights: [File("TreeSitterJava")])
        case .kotlin: return SyntaxGrammar(language: Language(tree_sitter_kotlin()), highlights: [File("TreeSitterKotlin")])
        case .ruby: return SyntaxGrammar(language: Language(tree_sitter_ruby()), highlights: [File("TreeSitterRuby")])
        case .php: return SyntaxGrammar(language: Language(tree_sitter_php()), highlights: [File("TreeSitterPHP")])
        case .lua: return SyntaxGrammar(language: Language(tree_sitter_lua()), highlights: [File("TreeSitterLua")])
        case .bash: return SyntaxGrammar(language: Language(tree_sitter_bash()), highlights: [File("TreeSitterBash")])
        case .html: return SyntaxGrammar(language: Language(tree_sitter_html()), highlights: [File("TreeSitterHTML")], injections: File("TreeSitterHTML", "injections.scm"))
        case .css: return SyntaxGrammar(language: Language(tree_sitter_css()), highlights: [File("TreeSitterCSS")])
        case .json: return SyntaxGrammar(language: Language(tree_sitter_json()), highlights: [File("TreeSitterJSON")])
        case .yaml: return SyntaxGrammar(language: Language(tree_sitter_yaml()), highlights: [File("TreeSitterYAML")])
        case .toml: return SyntaxGrammar(language: Language(tree_sitter_toml()), highlights: [File("TreeSitterTOML")])
        case .xml: return SyntaxGrammar(language: Language(tree_sitter_xml()), highlights: [File("TreeSitterXML")])
        case .sql: return SyntaxGrammar(language: Language(tree_sitter_sql()), highlights: [File("TreeSitterSql")])
        case .markdown: return SyntaxGrammar(language: Language(tree_sitter_markdown()), highlights: [File("TreeSitterMarkdown", "block/highlights.scm")], injections: File("TreeSitterMarkdown", "block/injections.scm"))
        case .dockerfile: return SyntaxGrammar(language: Language(tree_sitter_dockerfile()), highlights: [File("TreeSitterDockerfile")], injections: File("TreeSitterDockerfile", "injections.scm"))
        case .objectiveC: return SyntaxGrammar(language: Language(tree_sitter_objc()), highlights: [File("TreeSitterC"), File("TreeSitterObjc")])
        case .dart: return SyntaxGrammar(language: Language(tree_sitter_dart()), highlights: [File("TreeSitterDart")])
        case .hcl: return SyntaxGrammar(language: Language(tree_sitter_hcl()), highlights: [File("TreeSitterHCL")])
        case .make: return SyntaxGrammar(language: Language(tree_sitter_make()), highlights: [File("TreeSitterMake")], injections: File("TreeSitterMake", "injections.scm"))
        case .cmake: return SyntaxGrammar(language: Language(tree_sitter_cmake()), highlights: [File("TreeSitterCmake")])
        case .scala: return SyntaxGrammar(language: Language(tree_sitter_scala()), highlights: [File("TreeSitterScala")])
        case .markdownInline:
            return SyntaxGrammar(language: Language(tree_sitter_markdown_inline()), highlights: [File("TreeSitterMarkdown", "inline/highlights.scm")])
        }
    }
}
