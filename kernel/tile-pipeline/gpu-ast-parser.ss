;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Reverse Parser & Bidirectional Structural Verifier for C11 / Metal MSL / CUDA
;;; (`kernel/tile-pipeline/gpu-ast-parser.ss`):
;;;   Consumes our standalone `gerbil-parser` language library
;;;   (`:tao3k/kontinuum/compiler/abi/c-gpu-grammar`) and public ParseArtifact
;;;   facade (`:gerbil-parser/execution/artifact`) — strictly zero internal
;;;   `:gerbil-parser/src/*` imports — closing the bidirectional loop:
;;;     Compile-Time Hygienic GPU DSL (`compiler/abi/gpu-dsl.ss`)
;;;       -> Closed Typed Structural AST (`compiler/abi/gpu-ast.ss`)
;;;       -> Declarative `defrules` Renderer (`compiler/abi/c-ast.ss`)
;;;       -> Standalone C11/MSL/CUDA `LanguageLoader.` (`c-gpu-language`)
;;;       -> Lossless `ParseArtifact v1` CST (`parse-artifact-roundtrip`)
;;;       -> Contract-Checked `ParsedGpuUnit` (`ParsedGpuUnitContract`)
;;;       -> Bidirectional Equivalence Proof (`verify-gpu-ast-bidirectional`).
;;;
;;;   Host / Verification plane module: keeps `:gerbil-parser` and `:clan/poo/*`
;;;   completely out of the AOT True-SMP `kontinuum-serve` closure.

(import :clan/poo/object
        (only-in :clan/poo/type define-type Type. Bool Symbol String List element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        :tao3k/kontinuum/compiler/abi/c-gpu-grammar
        (only-in :gerbil-parser/execution/artifact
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

(export c-gpu-language
        c-gpu-language-grammar
        +c-gpu-language-version+
        +c-gpu-syntax-contract+
        parse-c-gpu
        gpu-kernel-syntax
        gpu-kernel-grammar
        gpu-kernel-parser-ir
        gpu-kernel-parser
        ParsedGpuUnitContract
        parse-gpu-kernel-source
        project-parsed-gpu-unit
        verify-gpu-ast-bidirectional
        verify-msl-staged-kernel-parsed
        audit-shader-file)

(def gpu-kernel-syntax    c-gpu-syntax)
(def gpu-kernel-grammar   c-gpu-grammar)
(def gpu-kernel-parser-ir c-gpu-parser-ir)
(def gpu-kernel-parser    c-gpu-parser)

;;; =========================================================================
;;; 1. Strict Object Contract for Reverse-Parsed C / GPU Kernel Units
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
;;; 2. Lossless CST Event Projection -> Object Contract & Bidirectional Proof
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
  (parse-c-gpu source))

(def (project-parsed-gpu-unit artifact (source : :string))
  (unless (and (parse-artifact-success? artifact)
               (parse-artifact-valid-for-source? artifact source))
    (error "gerbil-parser c-gpu-language rejected GPU kernel source" (assq 'diagnostics artifact)))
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
         (sh-type #f) (sh-dim0 0) (sh-dim1 #f)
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
               ((and (memq cur-node '(StructDecl TypedefStructDecl))
                     (eq? cur-field 'name) (eq? tk 'identifier))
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
;;; 3. Repo-Wide Static Shader File Audit (`.h` Metal `@R"(...)"` & `.cuh` CUDA)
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
