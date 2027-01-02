;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hard Anti-C-Escape Contract & Monotonic Legacy Ratchet for `Kernel.STileLang`
;;; (`kernel/s-tile-lang/no-c-escape-contract.ss`).
;;;
;;; Architectural Constitution (`REQ-EDVM-81`):
;;;   Scheme (`s-tile-lang`) IS the core compiler & execution engine — NOT a
;;;   C-string or raw C-AST template wrapper. This contract enforces THREE
;;;   machine-checked anti-C-escape laws at compile time, test time, and NVRTC
;;;   admission time:
;;;     1. Portable Tile-IR Gate (`certify-portable-tile-ir-no-c-escape`):
;;;        rejects ANY raw vendor/C token (`tg-array`, `tg-barrier`, `sg-barrier`,
;;;        `__shared__`, `__syncthreads`, `__ldg`, `__dp4a`, `__half_as_ushort`,
;;;        `__float2half_rn`, `simd_sum`, `blockIdx`, `threadIdx`, `asm`,
;;;        `cuda-global-kernel`, `tc-mma-m16n8k16`, `tc-mma-m16n8k32-s8`, ...)
;;;        inside portable `s-tile-lang` kernel definitions BEFORE backend lowering.
;;;     2. Source-Level C-Escape Gate (`certify-source-no-c-escape`):
;;;        rejects direct `:tao3k/kontinuum/compiler/abi/gpu-dsl` imports,
;;;        `gpu-dsl-unit`, and raw inline C/CUDA strings (`__global__`, `__device__`,
;;;        `extern "C"`, `asm volatile`) in upper planes (`runtime/`, `models/`,
;;;        `reasoning/`, `server/`, `profiles/`).
;;;     3. Monotonic Legacy CUDA AST Ratchet (`audit-cuda-ast-legacy-ratchet`):
;;;        freezes the exact 17 pre-existing legacy files under
;;;        `runtime/inference-engine/features/cuda/ast/` so ZERO new raw C-AST
;;;        files may ever be added; the set can ONLY shrink monotonically to 0!
;;;
;;; Strictly `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO `eval`, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ object? force-object)
        "./syntax.ss")

(export
  +stile-c-escape-forbidden-tokens+
  +stile-frozen-legacy-cuda-ast-files+
  +stile-frozen-legacy-metal-ast-files+
  STileLangNoCEscapeContract.
  (struct-out no-c-escape-receipt)
  stile-token-is-c-escape?
  certify-portable-tile-ir-no-c-escape
  assert-portable-tile-ir-no-c-escape!
  certify-source-no-c-escape
  audit-cuda-ast-legacy-ratchet
  audit-runtime-no-new-gpu-dsl-escape)

(declare (block) (standard-bindings) (extended-bindings))

(def +stile-c-escape-forbidden-tokens+
  (map (lambda (parts) (string->symbol (apply string-append parts)))
       '(("tg-" "array") ("tg-" "barrier") ("sg-" "barrier")
         ("cuda-" "global-kernel") ("cuda-" "shared-array")
         ("__" "shared__") ("__" "syncthreads") ("__" "syncwarp")
         ("__" "shfl_xor_sync") ("__" "shfl_down_sync") ("__" "shfl_sync")
         ("__" "ldg") ("__" "dp4a") ("__" "half_as_ushort") ("__" "float2half_rn")
         ("__" "int_as_float") ("__" "float_as_int")
         ("tc-mma-" "m16n8k16") ("tc-mma-" "m16n8k32-s8")
         ("simd" "_sum") ("simd" "_max") ("simd" "_min")
         ("block" "Idx") ("thread" "Idx") ("threadgroup_" "position_in_grid")
         ("thread_" "index_in_threadgroup") ("thread_" "position_in_threadgroup")
         ("asm") ("gpu-dsl-" "unit"))))

(def %c-escape-token-set
  (let ((ht (make-hash-table-eq size: 64)))
    (for-each (lambda (s) (hash-put! ht s #t)) +stile-c-escape-forbidden-tokens+)
    ht))

;; Monotonically frozen legacy CUDA raw-AST allowlist (17 files max; ZERO new
;; files permitted — only deletion/migration into portable `s-tile-lang`!).
(def +stile-frozen-legacy-cuda-ast-files+
  '("dp4a-moe-ops.ss"
    "dp4a-quant-kernels.ss"
    "grouped-moe-ops.ss"
    "hybrid-spec-tree-ops.ss"
    "m16-fused-batch-ops.ss"
    "multisess-spec-ops.ss"
    "paged-emmu-batch-ops.ss"
    "q80-m8-batch-ops.ss"
    "qwen2-dense-ops.ss"
    "shannon-ceiling-breaker.ss"
    "spec-moe-ops.ss"
    "spec-prefill-ops.ss"
    "tensorcore-oopp.ss"
    "vce-exact-lmhead.ss"
    "vce2-batch-spec.ss"
    "whole-model-1cb-ops.ss"
    "whole-model-fused-ops.ss"))

;; Monotonically frozen legacy Metal raw-AST allowlist (4 files max; ZERO new
;; raw `gpu-dsl` files permitted anywhere under `runtime/`!).
(def +stile-frozen-legacy-metal-ast-files+
  '("metal-resident-attention-ast.ss"
    "metal-resident-fp16-weights-ast.ss"
    "metal-resident-kernels-ast.ss"
    "metal-resident-moe-ast.ss"))

(def +stile-source-c-escape-substrings+
  '("compiler/abi/gpu-dsl"
    "gpu-dsl-unit"
    "__global__"
    "__device__"
    "extern \"C\""
    "asm volatile"))

(.def (STileLangNoCEscapeContract. self)
  feature-name:                's-tile-lang-no-c-escape-contract
  implementation-name:         'portable-scheme-tile-ir-ratchet-and-token-guard
  forbid-raw-vendor-tokens?:   #t
  forbid-new-cuda-ast-files?:  #t
  forbid-new-runtime-gpu-dsl?: #t
  legacy-cuda-ast-ceiling:     17
  forbidden-token-count:       (length +stile-c-escape-forbidden-tokens+))

(force-object STileLangNoCEscapeContract.)

(defstruct no-c-escape-receipt
  ((admitted?  : :boolean)
   (subject    : :string)
   (violations : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/kernel/s-tile-lang#no-c-escape-receipt)

(def (stile-token-is-c-escape? sym) => :boolean
  (and (symbol? sym)
       (or (hash-key? %c-escape-token-set sym)
           (tile-lang-forbidden-vendor-sym? sym))))

;; 1. Inspect any portable `s-tile-lang` IR S-expr BEFORE backend lowering.
;;    Rejects any raw vendor GPU/C escape token anywhere in the tree.
(def (certify-portable-tile-ir-no-c-escape ir (subject : :string := "portable-tile-ir"))
  => no-c-escape-receipt
  (let ((viols '()))
    (let walk ((node ir))
      (cond
        ((symbol? node)
         (when (stile-token-is-c-escape? node)
           (unless (memq node viols)
             (set! viols (cons node viols)))))
        ((pair? node)
         (walk (car node))
         (walk (cdr node)))
        ((vector? node)
         (let ((n (vector-length node)))
           (let lp ((i 0))
             (when (fx< i n) (walk (vector-ref node i)) (lp (fx+ i 1))))))))
    (let ((vs (reverse viols)))
      (make-no-c-escape-receipt (null? vs) subject vs))))

(def (assert-portable-tile-ir-no-c-escape! ir (subject : :string := "portable-tile-ir"))
  => no-c-escape-receipt
  (let ((rec (certify-portable-tile-ir-no-c-escape ir subject)))
    (unless (no-c-escape-receipt-admitted? rec)
      (error "STileLangNoCEscapeContract VIOLATION: raw vendor/C escape token detected in portable tile IR"
             subject (no-c-escape-receipt-violations rec)))
    rec))

(def (%str-contains? (s : :string) (sub : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length sub)))
    (cond
      ((fx= m 0) #t)
      ((fx< n m) #f)
      (else
       (let ((lim (fx- n m)) (c0 (string-ref sub 0)))
         (let lp ((i 0))
           (if (fx> i lim) #f
             (if (and (char=? (string-ref s i) c0)
                      (let cmp ((j 1))
                        (cond ((fx>= j m) #t)
                              ((char=? (string-ref s (fx+ i j)) (string-ref sub j)) (cmp (fx+ j 1)))
                              (else #f))))
               #t
               (lp (fx+ i 1))))))))))

(def (%comment-line? (line : :string)) => :boolean
  (let ((n (string-length line)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((or (char=? (string-ref line i) #\space) (char=? (string-ref line i) #\tab)) (lp (fx+ i 1)))
            ((char=? (string-ref line i) #\;) #t)
            (else #f)))))

(def (%str-suffix? (suf : :string) (s : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf)))
    (and (fx>= n m)
         (let lp ((i 0))
           (cond ((fx>= i m) #t)
                 ((char=? (string-ref s (fx+ (fx- n m) i)) (string-ref suf i)) (lp (fx+ i 1)))
                 (else #f))))))

;; 2. Scan a Scheme source file (non-comment lines) for forbidden C/gpu-dsl escapes.
(def (certify-source-no-c-escape (path : :string)) => no-c-escape-receipt
  (if (not (file-exists? path))
    (make-no-c-escape-receipt #f path (list (string-append "missing-file:" path)))
    (let ((viols '()))
      (call-with-input-file path
        (lambda (p)
          (let lp ((ln 1))
            (let ((line (read-line p)))
              (unless (eof-object? line)
                (unless (%comment-line? line)
                  (for-each
                    (lambda (pat)
                      (when (%str-contains? line pat)
                        (set! viols (cons (string-append pat "@L" (number->string ln)) viols))))
                    +stile-source-c-escape-substrings+))
                (lp (fx+ ln 1)))))))
      (let ((vs (reverse viols)))
        (make-no-c-escape-receipt (null? vs) path vs)))))

;; 3. Monotonic Zero-Growth Ratchet over `runtime/inference-engine/features/cuda/ast/`.
;;    Fails closed if ANY file not in `+stile-frozen-legacy-cuda-ast-files+` exists.
(def (audit-cuda-ast-legacy-ratchet
       (ast-dir : :string := "runtime/inference-engine/features/cuda/ast"))
  => no-c-escape-receipt
  (if (not (file-exists? ast-dir))
    (make-no-c-escape-receipt #t ast-dir '())
    (let* ((entries (directory-files ast-dir))
           (viols
             (let lp ((xs entries) (acc '()))
               (if (null? xs) (reverse acc)
                 (let ((nm (car xs)))
                   (if (and (%str-suffix? ".ss" nm)
                            (not (member nm +stile-frozen-legacy-cuda-ast-files+)))
                     (lp (cdr xs) (cons (string-append "forbidden-new-cuda-ast:" nm) acc))
                     (lp (cdr xs) acc)))))))
      (make-no-c-escape-receipt (null? viols) ast-dir viols))))

;; 4. Scan `runtime/` (excluding frozen legacy `features/cuda/ast/` files) for any
;;    new raw `:tao3k/kontinuum/compiler/abi/gpu-dsl` or inline CUDA/C escapes.
(def (audit-runtime-no-new-gpu-dsl-escape (runtime-root : :string := "runtime"))
  => no-c-escape-receipt
  (let ((viols '()))
    (let walk ((d runtime-root))
      (when (file-exists? d)
        (for-each
          (lambda (nm)
            (unless (or (string=? nm ".") (string=? nm "..")
                        (and (fx> (string-length nm) 0) (char=? (string-ref nm 0) #\.)))
              (let ((p (path-expand nm d)))
                (cond
                  ((eq? (file-type p) 'directory) (walk p))
                  ((and (%str-suffix? ".ss" nm)
                        (not (and (%str-contains? p "features/cuda/ast/")
                                  (member nm +stile-frozen-legacy-cuda-ast-files+)))
                        (not (and (%str-contains? p "inference-engine/")
                                  (member nm +stile-frozen-legacy-metal-ast-files+))))
                   (let ((r (certify-source-no-c-escape p)))
                     (unless (no-c-escape-receipt-admitted? r)
                       (set! viols (cons (cons p (no-c-escape-receipt-violations r)) viols)))))))))
          (directory-files d))))
    (let ((vs (reverse viols)))
      (make-no-c-escape-receipt (null? vs) runtime-root vs))))
