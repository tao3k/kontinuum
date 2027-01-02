;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `gerbil-parser` Structured Language Pack for C11 / Apple Metal MSL /
;;; NVIDIA CUDA C++ (`compiler/abi/c/grammar.ss`).
;;;
;;;   Single canonical C grammar for the entire Kontinuum codebase — covers C11
;;;   headers (`typedef struct`, `_Static_assert`, `#define`/`#include`/`#if`),
;;;   Apple Metal MSL kernels, AND NVIDIA CUDA C++ kernels under ONE declarative
;;;   `deflanguage c` specification:
;;;     - `grammar.ss`     : pure declarative syntax (`deflanguage`, `deftext-profile`,
;;;                          `defgrammar-syntax`), zero loader or runtime logic.
;;;     - `parser.ss`      : production POO `LanguageLoader.` (`deflanguage-parser-loader`).
;;;     - `parser-test.ss` : `deflanguage-development-loader` + `defsyntax-corpus`.
;;;     - `tree.ss`        : lightweight AOT-safe 3-struct CST + generic unparser.
;;;     - `audit.ss`       : unified structural verifier (SRAM + Audit0ULP dataflow).

(import (only-in :gerbil-parser/language-support/grammar
                 deflanguage deftext-profile defgrammar-syntax))

(export c-syntax
        c-grammar
        c-parser-ir
        c-parser
        +c-grammar-schema+
        +c-parser-ir-schema+
        +c-grammar-recovery-tag+
        c-grammar-has-keyword?
        c-grammar-has-rule?
        c-grammar-ir-valid?
        c-parser-ir-valid?
        c-grammar-spec-valid?)

;;; =========================================================================
;;; 1. Reusable Closed Lexical Profiles (`deftext-profile`)
;;; =========================================================================

(deftext-profile c-hex-digits
  (run (union (numeric) (characters "abcdefABCDEF")) 1 #f))

(deftext-profile c-num-suffix
  (optional (run (characters "uUlLfFhH") 1 3)))

(deftext-profile c-float-exp
  (optional
    (seq (run (characters "eE") 1 1)
         (optional (run (characters "+-") 1 1))
         (run (numeric) 1 #f))))

(deftext-profile c-hex-literal
  (seq (literal "0") (run (characters "xX") 1 1) (ref c-hex-digits) (ref c-num-suffix)))

(deftext-profile c-dec-literal
  (seq (run (numeric) 1 #f)
       (optional (seq (literal ".") (run (numeric) 0 #f)))
       (ref c-float-exp)
       (ref c-num-suffix)))

(deftext-profile c-dot-float-literal
  (seq (literal ".") (run (numeric) 1 #f) (ref c-float-exp) (ref c-num-suffix)))

;;; =========================================================================
;;; 2. Hygienic Grammar Combinators (`defgrammar-syntax`)
;;; =========================================================================

(defgrammar-syntax (comma-sep item)
  (seq item (repeat (seq (literal ",") item))))

(defgrammar-syntax (bin-prec level ops)
  (prec left level
        (node BinaryExpr
              (seq (field left expr)
                   (field operator ops)
                   (field right expr)))))

;;; =========================================================================
;;; 3. Canonical Structured C11 / Metal MSL / CUDA C++ Grammar (`deflanguage c`)
;;; =========================================================================

(deflanguage c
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
              (choice (text-profile (ref c-hex-literal))
                      (text-profile (ref c-dec-literal))
                      (text-profile (ref c-dot-float-literal))))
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
               "if" "else" "for" "while" "return" "continue" "break"
               "sizeof" "_Static_assert" "true" "false"
               "bool" "char" "uchar" "short" "ushort" "int" "uint" "long" "ulong"
               "float" "double" "half" "__half" "dim3"
               "int8_t" "uint8_t" "int16_t" "uint16_t" "int32_t" "uint32_t"
               "int64_t" "uint64_t"
               "float2" "float4" "half2" "half4" "half8"
               "short4" "ushort4" "int2" "int4" "uint2" "uint4"
               "char4" "uchar4" "long2" "ulong2"
               "simdgroup_half8x8" "simdgroup_float8x8")
     (recoveries
      (translation-unit "KONTINUUM-C-V1" preserve-source))
     (conflicts selective-glr)
     (case-insensitive #f)))
  (rules
    ;; ----- Top-Level Translation Unit -----
    (translation-unit
     (node TranslationUnit (repeat1 top-item)))
    (top-item
     (choice directive-item
             using-decl
             typedef-struct-decl
             struct-decl
             static-assert-decl
             template-fn-decl
             kernel-decl
             inline-fn-decl))
    (static-assert-decl
     (node StaticAssertDecl
           (seq (literal "_Static_assert") (literal "(")
                (field cond expr) (literal ",") (field message (token string))
                (literal ")") (literal ";"))))
    (directive-item
     (node DirectiveItem (field raw (token directive))))
    (using-decl
     (node UsingDecl
           (seq (literal "using") (literal "namespace") (field ns identifier) (literal ";"))))

    ;; ----- Types & Structs -----
    (non-shared-addr-space
     (choice (literal "device") (literal "constant") (literal "thread")))
    (addr-space
     (choice non-shared-addr-space (literal "threadgroup")))
    (cv-qual
     (choice (literal "const") (literal "volatile")))
    (type-qual
     (choice addr-space cv-qual))
    (var-type-qual
     (choice non-shared-addr-space cv-qual))
    (builtin-type
     (choice (literal "bool") (literal "char") (literal "uchar")
             (literal "short") (literal "ushort") (literal "int") (literal "uint")
             (literal "long") (literal "ulong") (literal "float") (literal "double")
             (literal "half") (literal "__half") (literal "dim3")
             (literal "int8_t") (literal "uint8_t") (literal "int16_t") (literal "uint16_t")
             (literal "int32_t") (literal "uint32_t") (literal "int64_t") (literal "uint64_t")
             (literal "float2") (literal "float4") (literal "half2") (literal "half4") (literal "half8")
             (literal "short4") (literal "ushort4") (literal "int2") (literal "int4")
             (literal "uint2") (literal "uint4") (literal "char4") (literal "uchar4")
             (literal "long2") (literal "ulong2")
             (literal "simdgroup_half8x8") (literal "simdgroup_float8x8")))
    (type-base
     (choice builtin-type identifier (literal "void")))
    (type-spec
     (node TypeSpec
           (seq (repeat type-qual)
                (field base type-base)
                (optional (choice (literal "*") (literal "&")))
                (optional (literal "__restrict__")))))
    (qualified-type-spec
     (node TypeSpec
           (seq (repeat1 type-qual)
                (field base type-base)
                (optional (choice (literal "*") (literal "&")))
                (optional (literal "__restrict__")))))
    (var-qualified-type-spec
     (node TypeSpec
           (seq (repeat1 var-type-qual)
                (field base type-base)
                (optional (choice (literal "*") (literal "&")))
                (optional (literal "__restrict__")))))
    (builtin-type-spec
     (node TypeSpec
           (seq (field base builtin-type)
                (optional (choice (literal "*") (literal "&")))
                (optional (literal "__restrict__")))))
    (cast-type-spec
     (choice qualified-type-spec builtin-type-spec))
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

    ;; ----- Kernels, Functions & Metal Attributes -----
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
     (comma-sep param-decl))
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
    (template-fn-decl
     (node TemplateFnDecl
           (seq (literal "template") (literal "<") (field tparams (comma-sep template-param)) (literal ">")
                (field target inline-fn-decl))))

    ;; ----- Structured Statements -----
    (block
     (node Block (seq (literal "{") (repeat stmt) (literal "}"))))
    (stmt
     (choice directive-item
             shared-decl
             const-static-array-stmt
             var-decl-stmt
             if-stmt
             for-stmt
             while-stmt
             return-stmt
             continue-stmt
             break-stmt
             block
             expr-stmt))
    (shared-decl
     (node SharedDecl
           (seq (field space (choice (literal "threadgroup") (literal "__shared__")))
                (repeat cv-qual)
                (field elem-type (choice builtin-type identifier))
                (choice
                  (node SharedArrayTail
                        (seq (field name identifier)
                             (literal "[") (field dim0 number) (literal "]")
                             (optional (seq (literal "[") (field dim1 number) (literal "]")))
                             (literal ";")))
                  (node SharedPtrTail
                        (seq (literal "*")
                             (field name identifier)
                             (optional (seq (literal "=") (field init expr)))
                             (literal ";")))))))
    (const-static-array-stmt
     (node ConstStaticArrayStmt
           (seq (optional (literal "static")) (literal "constexpr")
                (field type builtin-type-spec)
                (field name identifier)
                (literal "[") (field dim0 number) (literal "]")
                (literal "=") (field init init-list-expr) (literal ";"))))
    (decl-head-type
     (choice var-qualified-type-spec
             builtin-type-spec
             (node TypeSpec (field base identifier))))
    (declarator
     (node Declarator
           (seq (field name identifier)
                (optional (seq (literal "[") (field dim0 number) (literal "]")))
                (optional (seq (literal "=") (field init (choice expr init-list-expr)))))))
    (var-decl-stmt
     (node VarDeclStmt
           (seq (field type decl-head-type)
                (comma-sep declarator)
                (literal ";"))))
    (for-init
     (choice
       (node VarDeclInit
             (seq (field type decl-head-type)
                  (field name identifier)
                  (literal "=")
                  (field init expr)))
       expr))
    (if-stmt
     (choice
       (prec right 1
             (node IfStmt
                   (seq (literal "if") (literal "(") (field cond expr) (literal ")")
                        (field then-body stmt))))
       (prec right 2
             (node IfStmt
                   (seq (literal "if") (literal "(") (field cond expr) (literal ")")
                        (field then-body stmt)
                        (literal "else")
                        (field else-body stmt))))))
    (for-stmt
     (node ForStmt
           (seq (literal "for") (literal "(")
                (optional (field init for-init)) (literal ";")
                (optional (field cond expr)) (literal ";")
                (optional (field step expr)) (literal ")")
                (field body stmt))))
    (while-stmt
     (node WhileStmt
           (seq (literal "while") (literal "(") (field cond expr) (literal ")")
                (field body block))))
    (return-stmt
     (node ReturnStmt (seq (literal "return") (optional (field value expr)) (literal ";"))))
    (continue-stmt
     (node ContinueStmt (seq (literal "continue") (literal ";"))))
    (break-stmt
     (node BreakStmt (seq (literal "break") (literal ";"))))
    (expr-stmt
     (node ExprStmt (seq (field expr expr) (literal ";"))))

    ;; ----- Structured ISO C11 / MSL / CUDA Expression Precedence Ladder -----
    (assign-op
     (choice (literal "=") (literal "+=") (literal "-=") (literal "*=") (literal "/=")
             (literal "&=") (literal "|=") (literal "<<=") (literal ">>=")))
    (expr
     (choice
       (prec right 10
             (node AssignExpr
                   (seq (field left expr) (field operator assign-op) (field right expr))))
       (prec right 20
             (node ConditionalExpr
                   (seq (field cond expr) (literal "?")
                        (field consequent expr) (literal ":")
                        (field alternative expr))))
       (bin-prec 30  (literal "||"))
       (bin-prec 40  (literal "&&"))
       (bin-prec 50  (literal "|"))
       (bin-prec 60  (literal "^"))
       (bin-prec 70  (literal "&"))
       (bin-prec 80  (choice (literal "==") (literal "!=")))
       (bin-prec 90  (choice (literal "<") (literal "<=") (literal ">") (literal ">=")))
       (bin-prec 100 (choice (literal "<<") (literal ">>")))
       (bin-prec 110 (choice (literal "+") (literal "-")))
       (bin-prec 120 (choice (literal "*") (literal "/") (literal "%")))
       unary-expr))
    (unary-op
     (choice (literal "-") (literal "+") (literal "!") (literal "~")
             (literal "&") (literal "*") (literal "++") (literal "--")))
    (unary-expr
     (choice
       (node UnaryExpr
             (seq (field operator unary-op) (field operand unary-expr)))
       (node CastExpr
             (seq (literal "(") (field type cast-type-spec) (literal ")")
                  (field operand unary-expr)))
       (node SizeofExpr
             (seq (literal "sizeof") (literal "(")
                  (field target (choice cast-type-spec expr))
                  (literal ")")))
       postfix-expr))
    (template-arg
     (choice builtin-type (token number)))
    (arg-list
     (comma-sep (field argument expr)))
    (postfix-expr
     (choice
       (node CallExpr
             (seq (field callee (choice postfix-expr builtin-type))
                  (literal "(") (optional arg-list) (literal ")")))
       (node TemplateCallExpr
             (seq (field callee identifier)
                  (literal "<") (field targs (comma-sep template-arg)) (literal ">")
                  (literal "(") (optional arg-list) (literal ")")))
       (node IndexExpr
             (seq (field object postfix-expr)
                  (literal "[") (field index expr) (literal "]")))
       (node MemberExpr
             (seq (field object postfix-expr)
                  (choice (literal ".") (literal "->"))
                  (field member identifier)))
       primary-expr))
    (init-list-expr
     (node InitListExpr
           (seq (literal "{") (optional (comma-sep (field element expr))) (literal "}"))))
    (primary-expr
     (choice
       (node IdentExpr
             (seq (field name identifier)
                  (optional (seq (literal "::") (field member identifier)))))
       (node NumberExpr (field value (token number)))
       (node StringExpr (field value (token string)))
       (node BoolExpr   (field value (choice (literal "true") (literal "false"))))
       (node GroupedExpr (seq (literal "(") (field expr expr) (literal ")"))))))
  )

;;; =========================================================================
;;; 4. Declarative Grammar-IR & Parser-IR Self-Verification Contracts
;;; =========================================================================

(def +c-grammar-schema+ "gerbil-parser.grammar-ir.v1")
(def +c-parser-ir-schema+ "gerbil-parser.parser-ir.v1")
(def +c-grammar-recovery-tag+ "KONTINUUM-C-V1")

(def (%c-alist-ref alist key)
  (and (pair? alist)
       (let ((p (assq key alist)))
         (and p (cdr p)))))

(def +c-grammar-keyword-set+
  (let ((ht (make-hash-table))
        (kws (%c-alist-ref c-grammar 'keywords)))
    (when (pair? kws)
      (for-each (lambda (k) (when (string? k) (hash-put! ht k #t))) kws))
    ht))

(def +c-grammar-rule-set+
  (let ((ht (make-hash-table-eq))
        (rules (%c-alist-ref c-grammar 'rules)))
    (when (pair? rules)
      (for-each (lambda (r) (when (and (pair? r) (symbol? (car r))) (hash-put! ht (car r) #t)))
                rules))
    ht))

(def +c-grammar-keyword-count+ (hash-length +c-grammar-keyword-set+))
(def +c-grammar-rule-count+ (hash-length +c-grammar-rule-set+))

(def (c-grammar-has-keyword? kw (grammar-ir c-grammar)) => :boolean
  (if (and (string? kw) (fx> (string-length kw) 0))
    (if (eq? grammar-ir c-grammar)
      (if (hash-key? +c-grammar-keyword-set+ kw) #t #f)
      (if (pair? grammar-ir)
        (let ((kws (%c-alist-ref grammar-ir 'keywords)))
          (if (and (pair? kws) (member kw kws)) #t #f))
        #f))
    #f))

(def (c-grammar-has-rule? rule-sym (grammar-ir c-grammar)) => :boolean
  (if (symbol? rule-sym)
    (if (eq? grammar-ir c-grammar)
      (if (hash-key? +c-grammar-rule-set+ rule-sym) #t #f)
      (if (pair? grammar-ir)
        (let ((rules (%c-alist-ref grammar-ir 'rules)))
          (if (and (pair? rules) (assq rule-sym rules)) #t #f))
        #f))
    #f))

(def (c-grammar-ir-valid? grammar-ir) => :boolean
  (if (and (pair? grammar-ir)
           (let ((s (%c-alist-ref grammar-ir 'schema)))
             (and (string? s) (string=? s +c-grammar-schema+)))
           (eq? (%c-alist-ref grammar-ir 'conflict-policy) 'selective-glr)
           (let ((ci (assq 'case-insensitive? grammar-ir)))
             (and ci (eq? (cdr ci) #f))))
    (let ((kws (%c-alist-ref grammar-ir 'keywords))
          (rules (%c-alist-ref grammar-ir 'rules))
          (recs (%c-alist-ref grammar-ir 'recoveries)))
      (if (and (pair? kws)
               (if (eq? grammar-ir c-grammar)
                 (fx> +c-grammar-keyword-count+ 0)
                 (fx> (length kws) 0))
               (pair? rules)
               (if (eq? grammar-ir c-grammar)
                 (fx> +c-grammar-rule-count+ 0)
                 (fx> (length rules) 0))
               (pair? recs)
               (let ((rec0 (car recs)))
                 (and (pair? rec0)
                      (eq? (car rec0) 'translation-unit)
                      (pair? (cdr rec0))
                      (string? (cadr rec0))
                      (string=? (cadr rec0) +c-grammar-recovery-tag+)
                      (pair? (cddr rec0))
                      (eq? (caddr rec0) 'preserve-source))))
        #t
        #f))
    #f))

(def (c-parser-ir-valid? parser-ir (grammar-ir c-grammar)) => :boolean
  (if (and (pair? parser-ir)
           (c-grammar-ir-valid? grammar-ir)
           (let ((s (%c-alist-ref parser-ir 'schema)))
             (and (string? s) (string=? s +c-parser-ir-schema+)))
           (eq? (%c-alist-ref parser-ir 'root-rule) 'translation-unit)
           (eq? (%c-alist-ref parser-ir 'root-kind) 'TranslationUnit)
           (eq? (%c-alist-ref parser-ir 'conflict-policy) 'selective-glr)
           (let ((ci (assq 'case-insensitive? parser-ir)))
             (and ci (eq? (cdr ci) #f))))
    (let ((g-kw-n (if (eq? grammar-ir c-grammar)
                    +c-grammar-keyword-count+
                    (length (%c-alist-ref grammar-ir 'keywords))))
          (g-rule-n (if (eq? grammar-ir c-grammar)
                      +c-grammar-rule-count+
                      (length (%c-alist-ref grammar-ir 'rules))))
          (p-kws (%c-alist-ref parser-ir 'keywords))
          (p-rules (%c-alist-ref parser-ir 'rules)))
      (if (and (pair? p-kws)
               (pair? p-rules)
               (fx= g-kw-n (length p-kws))
               (fx= g-rule-n (length p-rules)))
        #t
        #f))
    #f))

(def +c-required-keywords+
  '("typedef" "struct" "kernel" "__global__" "threadgroup" "__shared__"
    "_Static_assert" "simdgroup_half8x8" "simdgroup_float8x8"))

(def +c-required-rules+
  '(translation-unit typedef-struct-decl struct-decl static-assert-decl
    kernel-decl inline-fn-decl shared-decl expr))

(def (c-grammar-spec-valid?) => :boolean
  (if (and (c-grammar-ir-valid? c-grammar)
           (c-parser-ir-valid? c-parser-ir c-grammar)
           (let lp ((ks +c-required-keywords+))
             (cond
               ((null? ks) #t)
               ((c-grammar-has-keyword? (car ks) c-grammar) (lp (cdr ks)))
               (else #f)))
           (let lp ((rs +c-required-rules+))
             (cond
               ((null? rs) #t)
               ((c-grammar-has-rule? (car rs) c-grammar) (lp (cdr rs)))
               (else #f))))
    #t
    #f))

(unless (c-grammar-spec-valid?)
  (error "compiler/abi/c/grammar: C11/MSL/CUDA grammar IR contract violation"))
