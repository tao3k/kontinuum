;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Reusable C11 / Apple Metal MSL / NVIDIA CUDA C++ Grammar Library
;;; (`compiler/abi/c-gpu-grammar.ss`):
;;;   Authored strictly on `gerbil-parser`'s official public facades:
;;;     - `:gerbil-parser/language-support/grammar` (`deflanguage`)
;;;     - `:gerbil-parser/language-support/entry`   (`deflanguage-parser-loader`,
;;;       `language-parser-entry-ref`, `language-metadata-ref`)
;;;   Zero internal `:gerbil-parser/src/*` imports.
;;;
;;;   Publishes a contract-admitted `LanguageLoader.` (`c-gpu-language`,
;;;   `LanguageLoaderContract`) and lossless `ParseArtifact v1` entry point
;;;   (`parse-c-gpu`) covering C11 structs/typedefs/inline functions, Apple
;;;   Metal MSL kernels/attributes/threadgroup arrays, and NVIDIA CUDA C++
;;;   `__global__`/`__device__`/`__shared__` kernels with zero LALR(1) conflicts.

(import :gerbil-parser/language-support/grammar
        (only-in :gerbil-parser/language-support/entry
                 deflanguage-parser-loader
                 language-parser-entry-ref
                 language-metadata-ref))

(export c-gpu-syntax
        c-gpu-grammar
        c-gpu-parser-ir
        c-gpu-parser
        c-gpu-language
        c-gpu-language-grammar
        +c-gpu-language-version+
        +c-gpu-syntax-contract+
        parse-c-gpu)

;;; =========================================================================
;;; 1. Declarative Zero-Conflict LALR(1) Grammar for C11 / Metal MSL / CUDA
;;; =========================================================================

(deflanguage c-gpu
  (syntax
    (lexical
     (root translation-unit)
     (lex
      (whitespace Whitespace (whitespace+))
      (line-cmt Comment (line-comment "//"))
      (block-cmt Comment (block-comment "/*" "*/"))
      (directive Directive (line-comment "#"))
      (string String (quoted-string "\""))
      (number Number
              (choice
                (text-profile
                  (seq (literal "0x")
                       (run (union (numeric) (characters "abcdefABCDEF")) 1 #f)
                       (optional (run (characters "uUlL") 1 3))))
                (number-literal ("0x" "0X") "_" ("ULL" "ul" "u" "U" "f" "F" "h" "H") #f #f)))
      (identifier Identifier (identifier))
      (punctuation Punctuation
                   (literals "::" "->" "<<" ">>" "<<=" ">>=" "+=" "-=" "*=" "/=" "&=" "|="
                             "==" "!=" "<=" ">=" "&&" "||" "++" "--"
                             "{" "}" "[" "]" "(" ")" ";" "," "." "?" ":"
                             "+" "-" "*" "/" "%" "&" "|" "^" "~" "!" "=" "<" ">"))
      (unknown Unknown (fallback)))
     (extras whitespace line-cmt block-cmt)
     (keywords "using" "namespace" "typedef" "struct" "template"
               "static" "inline" "__device__" "__forceinline__"
               "kernel" "__global__" "void"
               "device" "constant" "threadgroup" "thread" "__shared__"
               "const" "volatile" "constexpr" "__restrict__"
               "if" "else" "for" "while" "return" "continue" "break")
     (recoveries)
     (conflicts reject)
     (case-insensitive #f)))
  (rules
    (translation-unit
     (node TranslationUnit (repeat1 top-item)))
    (top-item
     (choice directive-item
             using-decl
             typedef-struct-decl
             struct-decl
             template-fn-decl
             kernel-decl
             inline-fn-decl))
    (directive-item
     (node DirectiveItem (field raw (token directive))))
    (using-decl
     (node UsingDecl
           (seq (literal "using") (literal "namespace") (field ns identifier) (literal ";"))))
    (type-qual
     (choice (literal "device") (literal "constant") (literal "threadgroup")
             (literal "thread") (literal "const") (literal "volatile")))
    (type-spec
     (node TypeSpec
           (seq (repeat type-qual)
                (field base (choice identifier (literal "void")))
                (optional (choice (literal "*") (literal "&")))
                (optional (literal "__restrict__")))))
    (struct-field
     (node StructField
           (seq (field type type-spec)
                (field name identifier)
                (optional (seq (literal "[") (field dim0 number) (literal "]")))
                (literal ";"))))
    (struct-decl
     (node StructDecl
           (seq (literal "struct") (field name identifier)
                (literal "{") (repeat struct-field) (literal "}") (literal ";"))))
    (typedef-struct-decl
     (node TypedefStructDecl
           (seq (literal "typedef") (literal "struct")
                (optional (field tag identifier))
                (literal "{") (repeat struct-field) (literal "}")
                (field name identifier) (literal ";"))))
    (metal-attr
     (node MetalAttr
           (seq (literal "[") (literal "[")
                (field attr-name identifier)
                (optional (seq (literal "(") (field attr-arg number) (literal ")")))
                (literal "]") (literal "]"))))
    (param-decl
     (node ParamDecl
           (seq (field type type-spec) (field name identifier) (optional metal-attr))))
    (param-list
     (seq param-decl (repeat (seq (literal ",") param-decl))))
    (kernel-decl
     (node KernelDecl
           (seq (field qualifier (choice (literal "kernel") (literal "__global__")))
                (literal "void")
                (field name identifier)
                (literal "(") (optional param-list) (literal ")")
                (field body block))))
    (inline-fn-decl
     (node InlineFnDecl
           (seq (field qualifier
                       (choice (seq (literal "static") (literal "inline"))
                               (literal "inline")
                               (seq (literal "__device__") (literal "__forceinline__"))))
                (field ret-type type-spec)
                (field name identifier)
                (literal "(") (optional param-list) (literal ")")
                (field body block))))
    (template-param
     (node TemplateParam
           (seq (field type type-spec) (field name identifier))))
    (template-param-list
     (seq template-param (repeat (seq (literal ",") template-param))))
    (template-fn-decl
     (node TemplateFnDecl
           (seq (literal "template") (literal "<") (field tparams template-param-list) (literal ">")
                (field target inline-fn-decl))))
    (block
     (node Block (seq (literal "{") (repeat stmt) (literal "}"))))
    (stmt
     (choice directive-item
             shared-decl
             if-stmt
             for-stmt
             while-stmt
             return-stmt
             continue-stmt
             break-stmt
             block
             simple-stmt))
    (shared-decl
     (node SharedDecl
           (seq (field space (choice (literal "threadgroup") (literal "__shared__")))
                (field elem-type identifier)
                (choice
                  (node SharedArrayTail
                        (seq (field name identifier)
                             (literal "[") (field dim0 number) (literal "]")
                             (optional (seq (literal "[") (field dim1 number) (literal "]")))
                             (literal ";")))
                  (node SharedPtrTail
                        (seq (literal "*") (field rest expr-seq) (literal ";")))))))
    (if-stmt
     (node IfStmt
           (seq (literal "if") (literal "(") (field cond expr-seq) (literal ")")
                (field then-body (choice block simple-stmt return-stmt continue-stmt break-stmt))
                (optional (seq (literal "else")
                               (field else-body (choice block simple-stmt return-stmt)))))))
    (for-stmt
     (node ForStmt
           (seq (literal "for") (literal "(")
                (optional expr-seq) (literal ";")
                (optional expr-seq) (literal ";")
                (optional expr-seq) (literal ")")
                (field body (choice block simple-stmt)))))
    (while-stmt
     (node WhileStmt
           (seq (literal "while") (literal "(") (field cond expr-seq) (literal ")")
                (field body block))))
    (return-stmt
     (node ReturnStmt (seq (literal "return") (optional expr-seq) (literal ";"))))
    (continue-stmt
     (node ContinueStmt (seq (literal "continue") (literal ";"))))
    (break-stmt
     (node BreakStmt (seq (literal "break") (literal ";"))))
    (simple-stmt
     (node SimpleStmt (seq (field items stmt-expr-seq) (literal ";"))))
    (stmt-expr-seq
     (seq stmt-head-item (repeat expr-item)))
    (expr-seq
     (repeat1 expr-item))
    (stmt-head-item
     (choice ident-expr
             (token number)
             (token string)
             paren-group
             bracket-group
             stmt-head-kw
             expr-op))
    (expr-item
     (choice ident-expr
             (token number)
             (token string)
             paren-group
             bracket-group
             brace-group
             expr-kw
             expr-op))
    (ident-expr
     (node IdentExpr
           (seq (field name identifier)
                (optional (seq (literal "::") (field member identifier))))))
    (paren-group
     (node ParenGroup (seq (literal "(") (optional expr-seq) (literal ")"))))
    (bracket-group
     (node BracketGroup (seq (literal "[") (optional expr-seq) (literal "]"))))
    (brace-group
     (node BraceGroup (seq (literal "{") (optional expr-seq) (literal "}"))))
    (stmt-head-kw
     (choice (literal "const") (literal "constexpr") (literal "static")
             (literal "device") (literal "constant") (literal "thread")
             (literal "volatile") (literal "__restrict__")))
    (expr-kw
     (choice stmt-head-kw (literal "threadgroup") (literal "__shared__") (literal "void")))
    (expr-op
     (choice (literal "+") (literal "-") (literal "*") (literal "/") (literal "%")
             (literal "&") (literal "|") (literal "^") (literal "~") (literal "!")
             (literal "=") (literal "+=") (literal "-=") (literal "*=") (literal "/=")
             (literal "&=") (literal "|=") (literal "<<=") (literal ">>=")
             (literal "<<") (literal ">>") (literal "++") (literal "--")
             (literal "==") (literal "!=") (literal "<") (literal "<=")
             (literal ">") (literal ">=") (literal "&&") (literal "||")
             (literal "?") (literal ":") (literal ",") (literal ".") (literal "->")))))

;;; =========================================================================
;;; 2. Official `gerbil-parser` Public LanguageLoader Library Registration
;;; =========================================================================

(deflanguage-parser-loader c-gpu-language
  (grammar c-gpu-syntax)
  (parse parse-c-gpu)
  (slots metadata: '((language . "c-gpu")
                     (version . "c11-msl-cuda-v1")
                     (contract . "c11-msl-cuda-kernel.v1")
                     (grammar-format . concise-dsl))))

(def c-gpu-language-grammar
  (language-parser-entry-ref c-gpu-language 'descriptor))

(def +c-gpu-language-version+
  (language-metadata-ref (language-parser-entry-ref c-gpu-language 'metadata) 'version))

(def +c-gpu-syntax-contract+
  (language-metadata-ref (language-parser-entry-ref c-gpu-language 'metadata) 'contract))
