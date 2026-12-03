;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Reverse Parser & Bidirectional Structural Verifier for Metal MSL / CUDA C++
;;; (`kernel/tile-pipeline/gpu-ast-parser.ss`):
;;;   Closes the bidirectional loop:
;;;     Typed Structural AST (`compiler/abi/gpu-ast.ss`)
;;;       -> Sole Textual Boundary (`compiler/abi/c-ast.ss`)
;;;       -> Declarative LALR(1) `gerbil-parser` Grammar (`gpu-kernel`)
;;;       -> Lossless `ParseArtifact v1` CST (`parse-artifact-roundtrip`)
;;;       -> Contract-Checked POO `ParsedGpuUnit` (`ParsedGpuUnitContract`)
;;;       -> Bidirectional Equivalence Proof (`verify-gpu-ast-bidirectional`).
;;;
;;;   Host / POO / Verification plane module: keeps `:gerbil-parser` and
;;;   `:clan/poo/*` completely out of the AOT True-SMP `kontinuum-serve` closure.

(import :clan/poo/object
        (only-in :clan/poo/type define-type Type. Bool Symbol String List element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        :gerbil-parser/language-support/grammar
        (only-in :gerbil-parser/src/runtime/parser parse-source)
        (only-in :gerbil-parser/src/runtime/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?
                 parse-artifact-roundtrip
                 parse-artifact-events
                 event-kind
                 token-event?
                 token-event-token-kind
                 token-event-lexeme)
        :tao3k/kontinuum/compiler/abi/gpu-ast
        "./msl-staging.ss"
        "./cross-backend-ast.ss")

(export gpu-kernel-syntax
        gpu-kernel-grammar
        gpu-kernel-parser-ir
        gpu-kernel-parser
        ParsedGpuUnitContract
        parse-gpu-kernel-source
        project-parsed-gpu-unit
        verify-gpu-ast-bidirectional
        verify-msl-staged-kernel-parsed
        audit-shader-file)

;;; =========================================================================
;;; 1. Declarative LALR(1) Grammar for Apple Metal MSL & NVIDIA CUDA C++
;;; =========================================================================

(deflanguage gpu-kernel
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
                   (literals "::" "<<" ">>" "<<=" "+=" "==" "!=" "<=" ">=" "&&" "||" "++"
                             "{" "}" "[" "]" "(" ")" ";" "," "." "?" ":"
                             "+" "-" "*" "/" "%" "&" "|" "=" "<" ">"))
      (unknown Unknown (fallback)))
     (extras whitespace line-cmt block-cmt)
     (keywords "using" "namespace" "struct" "static" "inline"
               "__device__" "__forceinline__" "kernel" "__global__" "void"
               "device" "constant" "threadgroup" "thread" "__shared__"
               "const" "volatile" "constexpr" "__restrict__"
               "if" "else" "for" "return" "continue")
     (recoveries)
     (conflicts reject)
     (case-insensitive #f)))
  (rules
    (translation-unit
     (node TranslationUnit (repeat1 top-item)))
    (top-item
     (choice directive-item using-decl struct-decl kernel-decl inline-fn-decl))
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
                (field base identifier)
                (optional (choice (literal "*") (literal "&")))
                (optional (literal "__restrict__")))))
    (struct-field
     (node StructField (seq (field type type-spec) (field name identifier) (literal ";"))))
    (struct-decl
     (node StructDecl
           (seq (literal "struct") (field name identifier)
                (literal "{") (repeat struct-field) (literal "}") (literal ";"))))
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
                               (seq (literal "__device__") (literal "__forceinline__"))))
                (field ret-type type-spec)
                (field name identifier)
                (literal "(") (optional param-list) (literal ")")
                (field body block))))
    (block
     (node Block (seq (literal "{") (repeat stmt) (literal "}"))))
    (stmt
     (choice directive-item
             shared-decl
             if-stmt
             for-stmt
             return-stmt
             continue-stmt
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
                (field then-body block)
                (optional (seq (literal "else") (field else-body block))))))
    (for-stmt
     (node ForStmt
           (seq (literal "for") (literal "(")
                (optional expr-seq) (literal ";")
                (optional expr-seq) (literal ";")
                (optional expr-seq) (literal ")")
                (field body block))))
    (return-stmt
     (node ReturnStmt (seq (literal "return") (optional expr-seq) (literal ";"))))
    (continue-stmt
     (node ContinueStmt (seq (literal "continue") (literal ";"))))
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
     (choice stmt-head-kw (literal "threadgroup") (literal "__shared__")))
    (expr-op
     (choice (literal "+") (literal "-") (literal "*") (literal "/") (literal "%")
             (literal "&") (literal "|") (literal "=") (literal "+=") (literal "<<=")
             (literal "<<") (literal ">>") (literal "++")
             (literal "==") (literal "!=") (literal "<") (literal "<=")
             (literal ">") (literal ">=") (literal "&&") (literal "||")
             (literal "?") (literal ":") (literal ",") (literal ".")))))

;;; =========================================================================
;;; 2. Strict Gerbil-POO Contract for Reverse-Parsed GPU Kernel Units
;;; =========================================================================

(define-type (NonNegInt @ Integer)
  .element?: (lambda (v) (and (exact-integer? v) (>= v 0))))

(define-type (ParsedBackendId @ Symbol)
  .element?: (lambda (v) (and (memq v '(apple-metal cuda unknown)) #t)))

(def SymbolList (List Symbol))

(define-type (RoundtripValidConstraint @ Type.)
  .element?: (lambda (self) (and (object? self) (eq? (.@ self roundtrip-ok?) #t))))

(def ParsedGpuUnitContract
  (.cc ObjectContract.
       identity: 'kontinuum.kernel.parsed-gpu-unit
       extra-fields: 'delegate
       constraints: (list RoundtripValidConstraint)
       responsibilities:
       (.o backend:           ParsedBackendId
           struct-names:      SymbolList
           inline-fn-names:   SymbolList
           kernel-names:      SymbolList
           shared-sram-bytes: NonNegInt
           forbidden-calls:   SymbolList
           roundtrip-ok?:     Bool
           audit-0ulp-ok?:    Bool)))

;;; =========================================================================
;;; 3. Lossless CST Event Projection -> POO Object & Bidirectional Equivalence
;;; =========================================================================

(def +cst-forbidden-fastmath+
  '(__expf __fdividef __frsqrt_rn __fsqrt_rn __fadd_rz __fmul_rz __fmaf_rz __logf __sinf __cosf __powf))

(def (%parse-positive-int-lexeme (lex : :string)) => :fixnum
  (let ((n (string-length lex)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (let ((c (string-ref lex i)))
          (if (and (char>=? c #\0) (char<=? c #\9))
            (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- (char->integer c) (char->integer #\0))))
            acc))))))

(def (parse-gpu-kernel-source (source : :string))
  (parse-source gpu-kernel-parser source))

(def (project-parsed-gpu-unit artifact (source : :string))
  (unless (and (parse-artifact-success? artifact)
               (parse-artifact-valid-for-source? artifact source))
    (error "gerbil-parser rejected GPU kernel source" (assq 'diagnostics artifact)))
  (let* ((rt-ok? (string=? (parse-artifact-roundtrip artifact) source))
         (events (parse-artifact-events artifact))
         (node-stack '())
         (field-stack '())
         (backend 'unknown)
         (structs '())
         (inlines '())
         (kernels '())
         (forbidden '())
         (sram-bytes 0)
         ;; Transient per-SharedArrayDecl state
         (sh-type #f) (sh-dim0 0) (sh-dim1 #f)
         ;; Transient per-IdentExpr state (detects `fast::*` and forbidden calls)
         (id-ns #f) (id-mem #f))
    (for-each
      (lambda (ev)
        (case (event-kind ev)
          ((start-node)
           (let ((nk (vector-ref ev 2)))
             (set! node-stack (cons nk node-stack))
             (when (eq? nk 'SharedDecl)
               (set! sh-type #f) (set! sh-dim0 0) (set! sh-dim1 #f))
             (when (eq? nk 'IdentExpr)
               (set! id-ns #f) (set! id-mem #f))))
          ((finish-node)
           (let ((nk (vector-ref ev 2)))
             (when (and (eq? nk 'SharedArrayTail) sh-type (> sh-dim0 0))
               (let ((elem-b (gpu-type-scalar-bytes (gpu-type sh-type))))
                 (set! sram-bytes (fx+ sram-bytes (fx* sh-dim0 (or sh-dim1 1) elem-b)))))
             (when (eq? nk 'IdentExpr)
               (when (and id-ns (string=? id-ns "fast") id-mem)
                 (set! forbidden (cons (string->symbol (string-append "fast::" id-mem)) forbidden))))
             (when (pair? node-stack) (set! node-stack (cdr node-stack)))))
          ((start-field)
           (set! field-stack (cons (vector-ref ev 1) field-stack)))
          ((finish-field)
           (when (pair? field-stack) (set! field-stack (cdr field-stack))))
          ((token)
           (let ((cur-node  (and (pair? node-stack) (car node-stack)))
                 (cur-field (and (pair? field-stack) (car field-stack)))
                 (tk        (token-event-token-kind ev))
                 (lex       (token-event-lexeme ev)))
             (cond
               ((and (eq? cur-node 'StructDecl) (eq? cur-field 'name) (eq? tk 'identifier))
                (set! structs (cons (string->symbol lex) structs)))
               ((and (eq? cur-node 'InlineFnDecl) (eq? cur-field 'name) (eq? tk 'identifier))
                (set! inlines (cons (string->symbol lex) inlines)))
               ((and (eq? cur-node 'KernelDecl) (eq? cur-field 'qualifier))
                (cond ((string=? lex "kernel")     (set! backend 'apple-metal))
                      ((string=? lex "__global__") (set! backend 'cuda))))
               ((and (eq? cur-node 'KernelDecl) (eq? cur-field 'name) (eq? tk 'identifier))
                (set! kernels (cons (string->symbol lex) kernels)))
               ((and (eq? cur-node 'SharedDecl) (eq? cur-field 'elem-type) (eq? tk 'identifier))
                (set! sh-type (string->symbol lex)))
               ((and (eq? cur-node 'SharedArrayTail) (eq? cur-field 'dim0) (eq? tk 'number))
                (set! sh-dim0 (%parse-positive-int-lexeme lex)))
               ((and (eq? cur-node 'SharedArrayTail) (eq? cur-field 'dim1) (eq? tk 'number))
                (set! sh-dim1 (%parse-positive-int-lexeme lex)))
               ((and (eq? cur-node 'IdentExpr) (eq? cur-field 'name) (eq? tk 'identifier))
                (let ((sym (string->symbol lex)))
                  (set! id-ns lex)
                  (when (memq sym +cst-forbidden-fastmath+)
                    (set! forbidden (cons sym forbidden)))))
               ((and (eq? cur-node 'IdentExpr) (eq? cur-field 'member) (eq? tk 'identifier))
                (set! id-mem lex)))))))
      events)
    (let* ((p-backend   backend)
           (p-structs   (reverse structs))
           (p-inlines   (reverse inlines))
           (p-kernels   (reverse kernels))
           (p-sram      sram-bytes)
           (p-forbidden (reverse forbidden))
           (p-rt?       rt-ok?)
           (p-audit?    (null? forbidden))
           (obj (.o backend:           p-backend
                    struct-names:      p-structs
                    inline-fn-names:   p-inlines
                    kernel-names:      p-kernels
                    shared-sram-bytes: p-sram
                    forbidden-calls:   p-forbidden
                    roundtrip-ok?:     p-rt?
                    audit-0ulp-ok?:    p-audit?)))
      (unless (element? ParsedGpuUnitContract obj)
        (error "Projected GPU CST violated ParsedGpuUnitContract"
               (diagnose ParsedGpuUnitContract obj)))
      obj)))

;;; Bidirectional structural proof: Forward Typed AST == Reverse Parsed CST!
(def (verify-gpu-ast-bidirectional (gk : staged-gpu-kernel))
  (let* ((ast     (staged-gpu-kernel-ast gk))
         (src     (staged-gpu-kernel-source gk))
         (art     (parse-gpu-kernel-source src))
         (parsed  (project-parsed-gpu-unit art src))
         (exp-b   (if (gpu-target-is-cuda? (staged-gpu-kernel-target gk)) 'cuda 'apple-metal))
         (items   (gpu-unit-form-items ast))
         (ast-structs (map gpu-struct-form-name (filter gpu-struct-form? items)))
         (ast-inlines (map gpu-fn-form-name
                           (filter (lambda (x) (and (gpu-fn-form? x) (gpu-fn-form-inline? x))) items)))
         (ast-kernels (map gpu-fn-form-name
                           (filter (lambda (x) (and (gpu-fn-form? x) (not (gpu-fn-form-inline? x)))) items))))
    (unless (eq? (.@ parsed backend) exp-b)
      (error "Bidirectional backend mismatch" exp-b (.@ parsed backend)))
    (unless (equal? (.@ parsed struct-names) ast-structs)
      (error "Bidirectional struct-names mismatch" ast-structs (.@ parsed struct-names)))
    (unless (equal? (.@ parsed inline-fn-names) ast-inlines)
      (error "Bidirectional inline-fn-names mismatch" ast-inlines (.@ parsed inline-fn-names)))
    (unless (equal? (.@ parsed kernel-names) ast-kernels)
      (error "Bidirectional kernel-names mismatch" ast-kernels (.@ parsed kernel-names)))
    (unless (= (.@ parsed shared-sram-bytes) (staged-gpu-kernel-sram-bytes gk))
      (error "Bidirectional SRAM accounting mismatch"
             (staged-gpu-kernel-sram-bytes gk) (.@ parsed shared-sram-bytes)))
    (unless (eq? (.@ parsed audit-0ulp-ok?) (staged-gpu-kernel-audit-0ulp? gk))
      (error "Bidirectional Audit0ULP mismatch"
             (staged-gpu-kernel-audit-0ulp? gk) (.@ parsed audit-0ulp-ok?)))
    parsed))

;;; Reverse-parse & contract-verify any `staged-msl-kernel` (including all 12
;;; 27B `ssm-ast.ss` kernels) against `ParsedGpuUnitContract` and SRAM ceiling.
(def (verify-msl-staged-kernel-parsed (sk : staged-msl-kernel)
                                      (max-sram-bytes : :fixnum := 32768))
  (using (k sk :- staged-msl-kernel)
    (let* ((art    (parse-gpu-kernel-source k.msl-source))
           (parsed (project-parsed-gpu-unit art k.msl-source))
           (fn-sym (string->symbol k.fn-name)))
      (unless (eq? (.@ parsed backend) 'apple-metal)
        (error "Staged MSL reverse parse backend mismatch" k.fn-name (.@ parsed backend)))
      (unless (memq fn-sym (.@ parsed kernel-names))
        (error "Staged MSL kernel entry missing in parsed CST" fn-sym (.@ parsed kernel-names)))
      (unless (<= (.@ parsed shared-sram-bytes) max-sram-bytes)
        (error "Staged MSL parsed SRAM exceeds target ceiling"
               k.fn-name (.@ parsed shared-sram-bytes) max-sram-bytes))
      (unless (.@ parsed audit-0ulp-ok?)
        (error "Staged MSL failed gerbil-parser Audit0ULP custody gate"
               k.fn-name (.@ parsed forbidden-calls)))
      parsed)))

;;; =========================================================================
;;; 4. Repo-Wide Static Shader File Audit (`.h` Metal `@R"(...)"` & `.cuh` CUDA)
;;; =========================================================================

(def (%string-find-sub (hay : :string) (needle : :string) (start : :fixnum))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (or (fx= nn 0) (fx> (fx+ start nn) hn))
      #f
      (let lp ((i start))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (cond
               ((fx>= j nn) #t)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (chk (fx+ j 1)))
               (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

(def (%read-file-text (path : :string)) => :string
  (call-with-input-file path
    (lambda (p)
      (let ((out (open-output-string)))
        (let lp ((c (read-char p)))
          (if (eof-object? c)
            (get-output-string out)
            (begin (write-char c out) (lp (read-char p)))))))))

(def (%extract-msl-raw-blocks (src : :string)) => :list
  (let ((open-pfx "@R\""))
    (let lp ((pos 0) (acc '()))
      (let ((i (%string-find-sub src open-pfx pos)))
        (if (not i)
          (reverse acc)
          (let* ((delim-start (fx+ i (string-length open-pfx)))
                 (paren (%string-find-sub src "(" delim-start)))
            (if (not paren)
              (reverse acc)
              (let* ((delim (substring src delim-start paren))
                     (close-tok (string-append ")" delim "\""))
                     (body-start (fx+ paren 1))
                     (j (%string-find-sub src close-tok body-start)))
                (if (not j)
                  (reverse acc)
                  (lp (fx+ j (string-length close-tok))
                      (cons (substring src body-start j) acc)))))))))))

(def (%scan-forbidden-patterns (text : :string)) => :list
  (let ((patterns '("fast::" "__expf(" "__fdividef(" "__frsqrt_rn(" "__fsqrt_rn("
                    "__fadd_rz(" "__fmul_rz(" "__fmaf_rz(" "__logf(" "__sinf(" "__cosf(" "__powf(")))
    (let lp ((ps patterns) (hits '()))
      (if (null? ps)
        (reverse hits)
        (lp (cdr ps)
            (if (%string-find-sub text (car ps) 0)
              (cons (string->symbol (car ps)) hits)
              hits))))))

(def (%count-kernel-entries (text : :string) (marker : :string)) => :fixnum
  (let ((mlen (string-length marker)))
    (let lp ((pos 0) (cnt 0))
      (let ((i (%string-find-sub text marker pos)))
        (if (not i)
          cnt
          (lp (fx+ i mlen) (fx+ cnt 1)))))))

;;; Static custody audit over any hand-written Metal `.h` or CUDA `.cuh` shader file.
;;; Extracts embedded MSL `@R"(...)"` blocks (or full CUDA `.cuh` source), counts kernel
;;; entries, scans forbidden fast-math primitives, and returns a structured audit report.
(def (audit-shader-file (path : :string)) => :list
  (let* ((raw       (%read-file-text path))
         (blocks    (%extract-msl-raw-blocks raw))
         (is-msl?   (pair? blocks))
         (body      (if is-msl? (apply string-append blocks) raw))
         (marker    (if is-msl? "kernel void " "__global__ void "))
         (kcount    (%count-kernel-entries body marker))
         (forb      (%scan-forbidden-patterns body))
         (fast-opt? (if (%string-find-sub raw "fastMathEnabled = YES" 0) #t #f)))
    `((path . ,path)
      (backend . ,(if is-msl? 'apple-metal 'cuda))
      (msl-raw-blocks . ,(length blocks))
      (kernel-entries . ,kcount)
      (fastmath-library-flag? . ,fast-opt?)
      (forbidden-fastmath . ,forb)
      (audit-0ulp-clean? . ,(and (null? forb) (not fast-opt?))))))
