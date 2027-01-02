;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Tree `compiler/abi/c/` CST Verifier & Contract Projection
;;; (`kernel/tile-pipeline/features/msl-staging/gpu-ast-parser.ss`):
;;;   Consumes the ONE canonical `compiler/abi/c/` language pack (C11 / Metal MSL /
;;;   CUDA C++, strictly zero `:gerbil-parser/src/*` imports) to prove LITERAL CST
;;;   ISOMORPHISM (`equal?` between forward-synthesized `c-node` CST and
;;;   reverse-parsed `parse-c->tree` CST!):
;;;     Compile-Time Hygienic GPU DSL (`compiler/abi/gpu-dsl.ss`)
;;;       -> Unified `compiler/abi/c/tree.ss` CST
;;;       -> Generic CST Unparser (`c-tree->string`)
;;;       -> Official `gerbil-parser` `LanguageLoader.` (`compiler/abi/c/parser.ss`)
;;;       -> Lossless `ParseArtifact v1` -> `parse-artifact->c-tree`
;;;       -> Literal `(equal? forward-tree reverse-tree)` Proof + `ParsedGpuUnitContract`.
;;;
;;;   Host / Verification plane module: keeps `:gerbil-parser` and `:clan/poo/*`
;;;   completely out of the AOT Actor-Fanout `kontinuum-serve` closure.

(import :clan/poo/object
        (only-in :clan/poo/type define-type Type. Record Bool Symbol String List element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c/parser
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?
                 parse-artifact-roundtrip)
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file))

(export c-language
        c-language-grammar
        +c-language-version+
        +c-syntax-contract+
        parse-c
        parse-c-phase2
        parse-c->tree
        verify-c-tree-roundtrip!
        c-tree-summary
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

(def gpu-kernel-syntax    c-syntax)
(def gpu-kernel-grammar   c-grammar)
(def gpu-kernel-parser-ir c-parser-ir)
(def gpu-kernel-parser    c-parser)

;;; =========================================================================
;;; 1. Strict Object Contract for Reverse-Parsed C / GPU Kernel Units
;;; =========================================================================

(define-type (NonNegInt @ Integer)
  .element?: (lambda (v) (and (exact-integer? v) (>= v 0))))

(define-type (ParsedBackendId @ Symbol)
  .element?: (lambda (v) (and (memq v '(c11 apple-metal cuda ascend vulkan unknown)) #t)))

(def SymbolList (List Symbol))

(define-type (RoundtripValidConstraint @ Type.)
  .element?: (lambda (self) (and (object? self) (eq? (.@ self roundtrip-ok?) #t))))

(define-type ParsedGpuUnitRecord
  (.cc (Record backend: [ParsedBackendId]
               struct-names: [SymbolList]
               inline-fn-names: [SymbolList]
               kernel-names: [SymbolList]
               shared-sram-bytes: [NonNegInt]
               forbidden-calls: [SymbolList]
               roundtrip-ok?: [Bool]
               audit-0ulp-ok?: [Bool])
       identity: 'kontinuum.kernel.parsed-gpu-unit.record))

(define-type (ParsedGpuUnitContract @ Type.)
  identity: 'kontinuum.kernel.parsed-gpu-unit
  .element?: (lambda (v)
               (and (element? ParsedGpuUnitRecord v)
                    (element? RoundtripValidConstraint v))))

;;; =========================================================================
;;; 2. Unified CST Projection & Literal Forward==Reverse CST Proof
;;; =========================================================================

(def (parse-gpu-kernel-source (source : :string))
  (parse-c source))

(def (project-parsed-gpu-unit artifact (source : :string))
  (unless (and (parse-artifact-success? artifact)
               (parse-artifact-valid-for-source? artifact source))
    (error "gerbil-parser c-language rejected C/GPU source" (assq 'diagnostics artifact)))
  (let* ((rt-ok? (string=? (parse-artifact-roundtrip artifact) source))
         (cst    (parse-artifact->c-tree artifact))
         (sum    (c-tree-summary cst))
         (obj    (.o backend:           (cdr (assq 'backend sum))
                     struct-names:      (cdr (assq 'struct-names sum))
                     inline-fn-names:   (cdr (assq 'inline-fn-names sum))
                     kernel-names:      (cdr (assq 'kernel-names sum))
                     shared-sram-bytes: (cdr (assq 'shared-sram-bytes sum))
                     forbidden-calls:   (cdr (assq 'forbidden-calls sum))
                     roundtrip-ok?:     rt-ok?
                     audit-0ulp-ok?:    (cdr (assq 'audit-0ulp-ok? sum)))))
    (unless (element? ParsedGpuUnitContract obj)
      (error "Projected GPU CST violated ParsedGpuUnitContract"
             'kontinuum.kernel.parsed-gpu-unit))
    obj))

;;; Exact CST Isomorphism Proof: Forward `c-node` CST == Reverse `parse-c-gpu` CST!
(def (verify-gpu-ast-bidirectional (gk : staged-gpu-kernel))
  (let* ((fwd-cst (staged-gpu-kernel-ast gk))
         (src     (staged-gpu-kernel-source gk))
         (art     (parse-gpu-kernel-source src))
         (rev-cst (parse-artifact->c-tree art))
         (parsed  (project-parsed-gpu-unit art src))
         (exp-b   (if (gpu-target-is-cuda? (staged-gpu-kernel-target gk)) 'cuda 'apple-metal)))
    (unless (equal? fwd-cst rev-cst)
      (error "Bidirectional CST isomorphism failed (forward c-node != reverse parse-c-gpu c-node)"
             (staged-gpu-kernel-fn-name gk) (staged-gpu-kernel-target gk)))
    (unless (eq? (.@ parsed backend) exp-b)
      (error "Bidirectional backend mismatch" exp-b (.@ parsed backend)))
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
  (host-storage-call-with-input-file path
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

(def (%strip-c-comments-and-strings (src : :string)) => :string
  (c-strip-comments-and-strings src))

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

(def (%try-parse-shader-cst (body : :string))
  (with-catch
    (lambda (_e) #f)
    (lambda ()
      (let ((art (parse-c-phase2 body)))
        (and (parse-artifact-success? art)
             (c-tree-summary (parse-artifact->c-tree art)))))))

(def (audit-shader-file (path : :string)) => :list
  (let* ((raw       (%read-file-text path))
         (raw-code  (%strip-c-comments-and-strings raw))
         (blocks    (%extract-msl-raw-blocks raw))
         (is-msl?   (pair? blocks))
         (body      (if is-msl? (apply string-append blocks) raw))
         (cst-sum   (%try-parse-shader-cst body))
         (code-body (if cst-sum "" (%strip-c-comments-and-strings body)))
         (marker    (if is-msl? "kernel void " "__global__ void "))
         (kcount    (if cst-sum
                      (length (cdr (assq 'kernel-names cst-sum)))
                      (%count-kernel-entries code-body marker)))
         (forb      (if cst-sum
                      (cdr (assq 'forbidden-calls cst-sum))
                      (%scan-forbidden-patterns code-body)))
         (sram-b    (if cst-sum (cdr (assq 'shared-sram-bytes cst-sum)) 0))
         (fast-opt? (if (%string-find-sub raw-code "fastMathEnabled = YES" 0) #t #f)))
    `((path . ,path)
      (backend . ,(if cst-sum
                    (let ((b (cdr (assq 'backend cst-sum))))
                      (if (eq? b 'c11) (if is-msl? 'apple-metal 'cuda) b))
                    (if is-msl? 'apple-metal 'cuda)))
      (parsed-via-cst? . ,(if cst-sum #t #f))
      (msl-raw-blocks . ,(length blocks))
      (kernel-entries . ,kcount)
      (shared-sram-bytes . ,sram-b)
      (fastmath-library-flag? . ,fast-opt?)
      (forbidden-fastmath . ,forb)
      (audit-0ulp-clean? . ,(and (null? forb) (not fast-opt?))))))
