;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed Structural GPU/C Kernel AST Algebra (`compiler/abi/gpu-ast.ss`):
;;;   Modeled directly on `gerbil-parser/src/compiler/rust-syntax.ss`:
;;;     - Closed, immutable `defstruct` syntax values with construction-time
;;;       invariants (zero raw C/MSL/CUDA text snippets permitted).
;;;     - Single structural representation shared across Apple Silicon Metal MSL
;;;       and NVIDIA CUDA C++ (`compiler/abi/c-ast.ss` is the sole textual
;;;       rendering boundary).
;;;     - Structural AST verification passes operating directly on typed nodes:
;;;         1. `gpu-ast-validate!`         (duplicate params, buffer slots, void kernel return)
;;;         2. `gpu-ast-static-sram-bytes` (exact threadgroup/__shared__ SRAM byte accounting)
;;;         3. `gpu-ast-audit-0ulp-report` (structural fast-math & FP16-accumulator dataflow audit)
;;;         4. `gpu-ast-audit-0ulp-clean?` (boolean fail-closed Audit0ULP predicate)
;;;     - Backward-compatible `sexpr->gpu-ast` elaborator so existing S-expr IR
;;;       callers (`msl-staging.ss`, `ssm-ast.ss`) pass through the exact same
;;;       typed structural algebra before rendering.
;;;
;;;   Strictly zero `:clan/poo/*` imports (AOT True-SMP `kontinuum-serve`).

(export
  (struct-out gpu-type-form) (struct-out gpu-field-form) (struct-out gpu-param-form)
  (struct-out gpu-ident-form) (struct-out gpu-uint-form) (struct-out gpu-int-form)
  (struct-out gpu-ulong-form) (struct-out gpu-float-form) (struct-out gpu-half-form)
  (struct-out gpu-unary-form) (struct-out gpu-binary-form) (struct-out gpu-ternary-form)
  (struct-out gpu-fma-form) (struct-out gpu-vec4-form) (struct-out gpu-index-form) (struct-out gpu-index2-form)
  (struct-out gpu-member-form) (struct-out gpu-cast-form) (struct-out gpu-call-form)
  (struct-out gpu-unit-form) (struct-out gpu-include-form) (struct-out gpu-using-form)
  (struct-out gpu-struct-form) (struct-out gpu-fn-form) (struct-out gpu-decl-form)
  (struct-out gpu-array-decl-form) (struct-out gpu-assign-form) (struct-out gpu-inc-form)
  (struct-out gpu-call-stmt-form) (struct-out gpu-return-form) (struct-out gpu-continue-form)
  (struct-out gpu-barrier-form) (struct-out gpu-block-form) (struct-out gpu-if-form)
  (struct-out gpu-for-form) (struct-out gpu-unroll-for-form) (struct-out gpu-pragma-unroll-form)
  (struct-out gpu-warp-reduce-form) (struct-out gpu-simd-sum-form) (struct-out gpu-simd-tree-reduce-form)
  gpu-expr? gpu-stmt? gpu-type-is-fp16? gpu-type-scalar-bytes
  gpu-type gpu-field gpu-param gpu-ident gpu-uint gpu-int gpu-ulong gpu-float gpu-half
  gpu-unary gpu-binary gpu-ternary gpu-fma gpu-vec4 gpu-index gpu-index2 gpu-member gpu-cast gpu-call
  gpu-unit gpu-include gpu-using gpu-struct gpu-inline-fn gpu-kernel gpu-decl gpu-const-decl
  gpu-array-decl gpu-tg-array gpu-tg-array2 gpu-const-static-array
  gpu-set! gpu-add-assign! gpu-shl-assign! gpu-inc! gpu-call-stmt gpu-return gpu-continue
  gpu-tg-barrier gpu-dev-barrier gpu-block gpu-scope gpu-if gpu-for gpu-unroll-for
  gpu-pragma-unroll gpu-warp-reduce-sum-32 gpu-simd-sum-32 gpu-simd-tree-reduce-256
  sexpr->gpu-type sexpr->gpu-expr sexpr->gpu-stmt sexpr->gpu-ast
  gpu-ast-validate! gpu-ast-static-sram-bytes gpu-ast-audit-0ulp-report gpu-ast-audit-0ulp-clean?)

;;; =========================================================================
;;; Closed Typed Structural Syntax Nodes
;;; =========================================================================

(defstruct gpu-type-form  (space const? base ptr? ref? volatile?) transparent: #t final: #t id: tao3k/kontinuum#gpu-type-form)
(defstruct gpu-field-form (type name)                             transparent: #t final: #t id: tao3k/kontinuum#gpu-field-form)
(defstruct gpu-param-form (type name attr)                        transparent: #t final: #t id: tao3k/kontinuum#gpu-param-form)

;; Expression forms
(defstruct gpu-ident-form   (name)                          transparent: #t final: #t id: tao3k/kontinuum#gpu-ident-form)
(defstruct gpu-uint-form    (value)                         transparent: #t final: #t id: tao3k/kontinuum#gpu-uint-form)
(defstruct gpu-int-form     (value)                         transparent: #t final: #t id: tao3k/kontinuum#gpu-int-form)
(defstruct gpu-ulong-form   (value)                         transparent: #t final: #t id: tao3k/kontinuum#gpu-ulong-form)
(defstruct gpu-float-form   (value)                         transparent: #t final: #t id: tao3k/kontinuum#gpu-float-form)
(defstruct gpu-half-form    (value)                         transparent: #t final: #t id: tao3k/kontinuum#gpu-half-form)
(defstruct gpu-unary-form   (op arg)                        transparent: #t final: #t id: tao3k/kontinuum#gpu-unary-form)
(defstruct gpu-binary-form  (op args)                       transparent: #t final: #t id: tao3k/kontinuum#gpu-binary-form)
(defstruct gpu-ternary-form (cond-expr then-expr else-expr) transparent: #t final: #t id: tao3k/kontinuum#gpu-ternary-form)
(defstruct gpu-fma-form     (a b c)                         transparent: #t final: #t id: tao3k/kontinuum#gpu-fma-form)
(defstruct gpu-vec4-form    (x y z w)                       transparent: #t final: #t id: tao3k/kontinuum#gpu-vec4-form)
(defstruct gpu-index-form   (base idx)                      transparent: #t final: #t id: tao3k/kontinuum#gpu-index-form)
(defstruct gpu-index2-form  (base idx0 idx1)                transparent: #t final: #t id: tao3k/kontinuum#gpu-index2-form)
(defstruct gpu-member-form  (base field)                    transparent: #t final: #t id: tao3k/kontinuum#gpu-member-form)
(defstruct gpu-cast-form    (type expr deref?)              transparent: #t final: #t id: tao3k/kontinuum#gpu-cast-form)
(defstruct gpu-call-form    (callee targs args)             transparent: #t final: #t id: tao3k/kontinuum#gpu-call-form)

;; Statement & top-level declaration forms
(defstruct gpu-unit-form            (kind items)                        transparent: #t final: #t id: tao3k/kontinuum#gpu-unit-form)
(defstruct gpu-include-form         (header)                            transparent: #t final: #t id: tao3k/kontinuum#gpu-include-form)
(defstruct gpu-using-form           (ns)                                transparent: #t final: #t id: tao3k/kontinuum#gpu-using-form)
(defstruct gpu-struct-form          (name fields)                       transparent: #t final: #t id: tao3k/kontinuum#gpu-struct-form)
(defstruct gpu-fn-form              (inline? ret-type name params body) transparent: #t final: #t id: tao3k/kontinuum#gpu-fn-form)
(defstruct gpu-decl-form            (const? type name init)             transparent: #t final: #t id: tao3k/kontinuum#gpu-decl-form)
(defstruct gpu-array-decl-form      (kind type name dim0 dim1 init-vals) transparent: #t final: #t id: tao3k/kontinuum#gpu-array-decl-form)
(defstruct gpu-assign-form          (op lhs rhs)                        transparent: #t final: #t id: tao3k/kontinuum#gpu-assign-form)
(defstruct gpu-inc-form             (target)                            transparent: #t final: #t id: tao3k/kontinuum#gpu-inc-form)
(defstruct gpu-call-stmt-form       (call)                              transparent: #t final: #t id: tao3k/kontinuum#gpu-call-stmt-form)
(defstruct gpu-return-form          (value)                             transparent: #t final: #t id: tao3k/kontinuum#gpu-return-form)
(defstruct gpu-continue-form        ()                                  transparent: #t final: #t id: tao3k/kontinuum#gpu-continue-form)
(defstruct gpu-barrier-form         (scope)                             transparent: #t final: #t id: tao3k/kontinuum#gpu-barrier-form)
(defstruct gpu-block-form           (scoped? stmts)                     transparent: #t final: #t id: tao3k/kontinuum#gpu-block-form)
(defstruct gpu-if-form              (cond-expr then-stmts else-stmts)   transparent: #t final: #t id: tao3k/kontinuum#gpu-if-form)
(defstruct gpu-for-form             (init cond-expr step body)          transparent: #t final: #t id: tao3k/kontinuum#gpu-for-form)
(defstruct gpu-unroll-for-form      (var count body)                    transparent: #t final: #t id: tao3k/kontinuum#gpu-unroll-for-form)
(defstruct gpu-pragma-unroll-form   (factor)                            transparent: #t final: #t id: tao3k/kontinuum#gpu-pragma-unroll-form)
(defstruct gpu-warp-reduce-form     (var)                               transparent: #t final: #t id: tao3k/kontinuum#gpu-warp-reduce-form)
(defstruct gpu-simd-sum-form        (var)                               transparent: #t final: #t id: tao3k/kontinuum#gpu-simd-sum-form)
(defstruct gpu-simd-tree-reduce-form (arr tid)                          transparent: #t final: #t id: tao3k/kontinuum#gpu-simd-tree-reduce-form)

;;; =========================================================================
;;; Identifier, String & Predicate Guards (Construction-Time Invariants)
;;; =========================================================================

(def (%ident-start-char? (c : :char)) => :boolean
  (or (and (char>=? c #\a) (char<=? c #\z))
      (and (char>=? c #\A) (char<=? c #\Z))
      (char=? c #\_)))

(def (%ident-body-char? (c : :char)) => :boolean
  (or (%ident-start-char? c) (and (char>=? c #\0) (char<=? c #\9))))

(def (%valid-ident-string? (s : :string) (allow-scope? : :boolean)) => :boolean
  (let ((n (string-length s)))
    (if (and (fx> n 0)
             (%ident-start-char? (string-ref s 0))
             (let lp ((i 1))
               (cond
                 ((fx>= i n) #t)
                 ((%ident-body-char? (string-ref s i)) (lp (fx+ i 1)))
                 ((and allow-scope? (char=? (string-ref s i) #\:)
                       (fx< (fx+ i 2) n) (char=? (string-ref s (fx+ i 1)) #\:)
                       (%ident-start-char? (string-ref s (fx+ i 2))))
                  (lp (fx+ i 3)))
                 (else #f))))
      #t #f)))

(def (%require-ident val (allow-scope? : :boolean := #f)) => :symbol
  (let* ((sym (cond ((symbol? val) val)
                    ((string? val) (string->symbol val))
                    (else (error "Expected GPU AST identifier symbol" val))))
         (s (symbol->string sym)))
    (unless (%valid-ident-string? s allow-scope?)
      (error "Invalid GPU AST identifier (raw syntax text forbidden)" val))
    sym))

(def (%str-has-char? (s : :string) (ch : :char)) => :boolean
  (let ((n (string-length s)))
    (if (let lp ((i 0))
          (cond ((fx>= i n) #f) ((char=? (string-ref s i) ch) #t) (else (lp (fx+ i 1)))))
      #t #f)))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let ((lim (fx- hl nl)))
        (if (let outer ((i 0))
              (if (fx> i lim)
                #f
                (let inner ((j 0))
                  (cond ((fx= j nl) #t)
                        ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (inner (fx+ j 1)))
                        (else (outer (fx+ i 1)))))))
          #t #f)))))

(def (%pos-exact-int? x) => :boolean (if (and (integer? x) (exact? x) (> x 0)) #t #f))
(def (%nonneg-exact-int? x) => :boolean (if (and (integer? x) (exact? x) (>= x 0)) #t #f))
(def (%every pred xs) => :boolean
  (if (let lp ((rest xs))
        (cond ((null? rest) #t) ((pred (car rest)) (lp (cdr rest))) (else #f)))
    #t #f))

(def (gpu-expr? x) => :boolean
  (or (gpu-ident-form? x) (gpu-uint-form? x) (gpu-int-form? x) (gpu-ulong-form? x)
      (gpu-float-form? x) (gpu-half-form? x) (gpu-unary-form? x) (gpu-binary-form? x)
      (gpu-ternary-form? x) (gpu-fma-form? x) (gpu-vec4-form? x) (gpu-index-form? x)
      (gpu-index2-form? x) (gpu-member-form? x) (gpu-cast-form? x) (gpu-call-form? x)))

(def (gpu-stmt? x) => :boolean
  (or (gpu-unit-form? x) (gpu-include-form? x) (gpu-using-form? x) (gpu-struct-form? x)
      (gpu-fn-form? x) (gpu-decl-form? x) (gpu-array-decl-form? x) (gpu-assign-form? x)
      (gpu-inc-form? x) (gpu-call-stmt-form? x) (gpu-return-form? x) (gpu-continue-form? x)
      (gpu-barrier-form? x) (gpu-block-form? x) (gpu-if-form? x) (gpu-for-form? x)
      (gpu-unroll-for-form? x) (gpu-pragma-unroll-form? x) (gpu-warp-reduce-form? x)
      (gpu-simd-sum-form? x) (gpu-simd-tree-reduce-form? x)))

(def +gpu-valid-spaces+ '(#f device constant threadgroup thread))
(def +gpu-builtin-attrs+
  '(threadgroup_position_in_grid thread_position_in_grid
    thread_index_in_threadgroup thread_position_in_threadgroup
    simdgroup_index_in_threadgroup thread_index_in_simdgroup
    threads_per_threadgroup threadgroups_per_grid))
(def +gpu-unary-ops+ '(neg addr sizeof sqrtf rsqrt expf f16-bits-to-f32 q2t-u8-to-f4))
(def +gpu-binary-ops+
  '(+ - * / % == != > >= < <= bit-and bit-or shl shr and or
    fadd-rn fmul-rn min2 warp-shfl-down warp-shfl-xor warp-bcast))

(def (gpu-type-is-fp16? (ty : gpu-type-form)) => :boolean
  (and (memq (gpu-type-form-base ty) '(half __half half2 half4 half8 simdgroup_half8x8)) #t))

(def (gpu-type-scalar-bytes (ty : gpu-type-form)) => :fixnum
  (if (or (gpu-type-form-ptr? ty) (gpu-type-form-ref? ty))
    8
    (case (gpu-type-form-base ty)
      ((bool char uchar int8_t uint8_t) 1)
      ((short ushort int16_t uint16_t half __half) 2)
      ((int uint int32_t uint32_t float half2 uchar4 char4) 4)
      ((long ulong int64_t uint64_t double float2 uint2 int2 half4 ushort4 short4) 8)
      ((float4 uint4 int4 half8 ulong2 long2) 16)
      ((simdgroup_half8x8) 128)
      ((simdgroup_float8x8) 256)
      (else 4))))

;;; =========================================================================
;;; Validated Structural Constructors
;;; =========================================================================

(def (gpu-type base space: (space #f) const?: (const? #f) ptr?: (ptr? #f)
               ref?: (ref? #f) volatile?: (volatile? #f)) => gpu-type-form
  (let ((bsym (%require-ident base #t)))
    (unless (memq space +gpu-valid-spaces+) (error "Invalid GPU address space" space))
    (when (and ptr? ref?) (error "GPU type cannot be both pointer and reference" base))
    (make-gpu-type-form space (and const? #t) bsym (and ptr? #t) (and ref? #t) (and volatile? #t))))

(def (gpu-field (ty : gpu-type-form) name) => gpu-field-form
  (make-gpu-field-form ty (%require-ident name #f)))

(def (gpu-param (ty : gpu-type-form) name (attr #f)) => gpu-param-form
  (let ((nsym (%require-ident name #f)))
    (unless (or (not attr)
                (and (symbol? attr) (memq attr +gpu-builtin-attrs+))
                (and (pair? attr) (eq? (car attr) 'buffer)
                     (pair? (cdr attr)) (null? (cddr attr)) (%nonneg-exact-int? (cadr attr))))
      (error "Invalid GPU parameter attribute" name attr))
    (make-gpu-param-form ty nsym attr)))

(def (gpu-ident name) => gpu-ident-form (make-gpu-ident-form (%require-ident name #t)))
(def (gpu-uint val) => gpu-uint-form
  (unless (%nonneg-exact-int? val) (error "gpu-uint requires non-negative exact integer" val))
  (make-gpu-uint-form val))
(def (gpu-int val) => gpu-int-form
  (unless (and (integer? val) (exact? val)) (error "gpu-int requires exact integer" val))
  (make-gpu-int-form val))
(def (gpu-ulong val) => gpu-ulong-form
  (unless (%nonneg-exact-int? val) (error "gpu-ulong requires non-negative exact integer" val))
  (make-gpu-ulong-form val))
(def (gpu-float val) => gpu-float-form
  (unless (real? val) (error "gpu-float requires real number" val))
  (make-gpu-float-form (exact->inexact val)))
(def (gpu-half val) => gpu-half-form
  (unless (real? val) (error "gpu-half requires real number" val))
  (make-gpu-half-form (exact->inexact val)))

(def (gpu-unary (op : :symbol) arg) => gpu-unary-form
  (unless (memq op +gpu-unary-ops+) (error "Unsupported GPU unary operator" op))
  (unless (or (gpu-expr? arg) (and (eq? op 'sizeof) (gpu-type-form? arg)))
    (error "gpu-unary requires valid expression argument" op arg))
  (make-gpu-unary-form op arg))

(def (gpu-binary (op : :symbol) . args) => gpu-binary-form
  (unless (memq op +gpu-binary-ops+) (error "Unsupported GPU binary operator" op))
  (unless (and (pair? args) (pair? (cdr args)) (%every gpu-expr? args))
    (error "gpu-binary requires >= 2 GPU expressions" op args))
  (make-gpu-binary-form op args))

(def (gpu-ternary c t e) => gpu-ternary-form
  (unless (and (gpu-expr? c) (gpu-expr? t) (gpu-expr? e)) (error "gpu-ternary requires 3 GPU expressions"))
  (make-gpu-ternary-form c t e))
(def (gpu-fma a b c) => gpu-fma-form
  (unless (and (gpu-expr? a) (gpu-expr? b) (gpu-expr? c)) (error "gpu-fma requires 3 GPU expressions"))
  (make-gpu-fma-form a b c))
(def (gpu-vec4 x y z w) => gpu-vec4-form
  (unless (and (gpu-expr? x) (gpu-expr? y) (gpu-expr? z) (gpu-expr? w))
    (error "gpu-vec4 requires 4 GPU expressions"))
  (make-gpu-vec4-form x y z w))
(def (gpu-index base idx) => gpu-index-form
  (unless (and (gpu-expr? base) (gpu-expr? idx)) (error "gpu-index requires GPU expressions" base idx))
  (make-gpu-index-form base idx))
(def (gpu-index2 base i0 i1) => gpu-index2-form
  (unless (and (gpu-expr? base) (gpu-expr? i0) (gpu-expr? i1)) (error "gpu-index2 requires GPU expressions"))
  (make-gpu-index2-form base i0 i1))
(def (gpu-member base field) => gpu-member-form
  (unless (gpu-expr? base) (error "gpu-member requires GPU expression base" base))
  (make-gpu-member-form base (%require-ident field #f)))
(def (gpu-cast (ty : gpu-type-form) expr (deref? : :boolean := #f)) => gpu-cast-form
  (unless (gpu-expr? expr) (error "gpu-cast requires GPU expression" expr))
  (make-gpu-cast-form ty expr deref?))

(def (gpu-call callee args (targs : :list := '())) => gpu-call-form
  (let ((csym (%require-ident callee #t)))
    (unless (and (list? targs)
                 (%every (lambda (t) (or (gpu-type-form? t) (and (integer? t) (exact? t)))) targs))
      (error "Invalid GPU template arguments" callee targs))
    (unless (and (list? args) (%every gpu-expr? args))
      (error "gpu-call requires list of GPU expressions" callee args))
    (make-gpu-call-form csym targs args)))

(def (gpu-unit (kind : :symbol) items) => gpu-unit-form
  (unless (memq kind '(portable msl cuda)) (error "Invalid GPU unit kind" kind))
  (unless (and (list? items) (%every gpu-stmt? items)) (error "gpu-unit requires list of GPU statements"))
  (let ((u (make-gpu-unit-form kind items))) (gpu-ast-validate! u) u))

(def (gpu-include header) => gpu-include-form
  (let ((hs (cond ((symbol? header) (symbol->string header))
                  ((string? header) header)
                  (else (error "Invalid GPU include header" header)))))
    (when (or (fx= (string-length hs) 0) (%str-has-char? hs #\newline))
      (error "Invalid GPU include header" header))
    (make-gpu-include-form hs)))

(def (gpu-using ns) => gpu-using-form (make-gpu-using-form (%require-ident ns #t)))
(def (gpu-struct name fields) => gpu-struct-form
  (unless (and (list? fields) (%every gpu-field-form? fields)) (error "gpu-struct requires gpu-field-form list" name))
  (make-gpu-struct-form (%require-ident name #f) fields))

(def (gpu-inline-fn (ret-type : gpu-type-form) name params body) => gpu-fn-form
  (unless (and (list? params) (%every gpu-param-form? params)) (error "gpu-inline-fn requires gpu-param-form list" name))
  (unless (and (list? body) (%every gpu-stmt? body)) (error "gpu-inline-fn requires gpu-stmt list" name))
  (make-gpu-fn-form #t ret-type (%require-ident name #f) params body))

(def (gpu-kernel name params body) => gpu-fn-form
  (unless (and (list? params) (%every gpu-param-form? params)) (error "gpu-kernel requires gpu-param-form list" name))
  (unless (and (list? body) (%every gpu-stmt? body)) (error "gpu-kernel requires gpu-stmt list" name))
  (make-gpu-fn-form #f (gpu-type 'void) (%require-ident name #f) params body))

(def (gpu-decl (ty : gpu-type-form) name (init #f)) => gpu-decl-form
  (unless (or (not init) (gpu-expr? init)) (error "gpu-decl init must be #f or GPU expression" name init))
  (make-gpu-decl-form #f ty (%require-ident name #f) init))

(def (gpu-const-decl (ty : gpu-type-form) name init) => gpu-decl-form
  (unless (gpu-expr? init) (error "gpu-const-decl requires GPU expression init" name init))
  (make-gpu-decl-form #t ty (%require-ident name #f) init))

(def (gpu-array-decl (ty : gpu-type-form) name dim0) => gpu-array-decl-form
  (unless (%pos-exact-int? dim0) (error "gpu-array-decl requires positive dimension" name dim0))
  (make-gpu-array-decl-form 'local ty (%require-ident name #f) dim0 #f #f))

(def (gpu-tg-array (ty : gpu-type-form) name dim0) => gpu-array-decl-form
  (unless (%pos-exact-int? dim0) (error "gpu-tg-array requires positive dimension" name dim0))
  (make-gpu-array-decl-form 'threadgroup ty (%require-ident name #f) dim0 #f #f))

(def (gpu-tg-array2 (ty : gpu-type-form) name dim0 dim1) => gpu-array-decl-form
  (unless (and (%pos-exact-int? dim0) (%pos-exact-int? dim1)) (error "gpu-tg-array2 requires positive dimensions" name dim0 dim1))
  (make-gpu-array-decl-form 'threadgroup ty (%require-ident name #f) dim0 dim1 #f))

(def (gpu-const-static-array (ty : gpu-type-form) name dim0 vals) => gpu-array-decl-form
  (unless (and (%pos-exact-int? dim0) (list? vals) (= (length vals) dim0) (%every gpu-expr? vals))
    (error "gpu-const-static-array requires exact dim0 GPU expression initializers" name dim0))
  (make-gpu-array-decl-form 'constexpr ty (%require-ident name #f) dim0 #f vals))

(def (gpu-set! lhs rhs) => gpu-assign-form
  (unless (and (gpu-expr? lhs) (gpu-expr? rhs)) (error "gpu-set! requires GPU expressions"))
  (make-gpu-assign-form '= lhs rhs))
(def (gpu-add-assign! lhs rhs) => gpu-assign-form
  (unless (and (gpu-expr? lhs) (gpu-expr? rhs)) (error "gpu-add-assign! requires GPU expressions"))
  (make-gpu-assign-form '+= lhs rhs))
(def (gpu-shl-assign! lhs rhs) => gpu-assign-form
  (unless (and (gpu-expr? lhs) (gpu-expr? rhs)) (error "gpu-shl-assign! requires GPU expressions"))
  (make-gpu-assign-form '<<= lhs rhs))
(def (gpu-inc! target) => gpu-inc-form
  (unless (gpu-expr? target) (error "gpu-inc! requires GPU expression"))
  (make-gpu-inc-form target))
(def (gpu-call-stmt (call : gpu-call-form)) => gpu-call-stmt-form (make-gpu-call-stmt-form call))
(def (gpu-return (val #f)) => gpu-return-form
  (unless (or (not val) (gpu-expr? val)) (error "gpu-return requires #f or GPU expression" val))
  (make-gpu-return-form val))
(def (gpu-continue) => gpu-continue-form (make-gpu-continue-form))
(def (gpu-tg-barrier) => gpu-barrier-form (make-gpu-barrier-form 'threadgroup))
(def (gpu-dev-barrier) => gpu-barrier-form (make-gpu-barrier-form 'device))
(def (gpu-block stmts) => gpu-block-form
  (unless (and (list? stmts) (%every gpu-stmt? stmts)) (error "gpu-block requires GPU statements"))
  (make-gpu-block-form #f stmts))
(def (gpu-scope stmts) => gpu-block-form
  (unless (and (list? stmts) (%every gpu-stmt? stmts)) (error "gpu-scope requires GPU statements"))
  (make-gpu-block-form #t stmts))
(def (gpu-if cond-e then-stmts (else-stmts : :list := '())) => gpu-if-form
  (unless (and (gpu-expr? cond-e) (list? then-stmts) (%every gpu-stmt? then-stmts)
               (list? else-stmts) (%every gpu-stmt? else-stmts))
    (error "gpu-if requires GPU condition and statement lists"))
  (make-gpu-if-form cond-e then-stmts else-stmts))
(def (gpu-for init cond-e step body) => gpu-for-form
  (unless (and (or (gpu-decl-form? init) (gpu-assign-form? init) (gpu-inc-form? init) (gpu-expr? init))
               (gpu-expr? cond-e)
               (or (gpu-assign-form? step) (gpu-inc-form? step) (gpu-expr? step))
               (list? body) (%every gpu-stmt? body))
    (error "gpu-for requires valid init, cond, step, and body statements"))
  (make-gpu-for-form init cond-e step body))
(def (gpu-unroll-for var count body) => gpu-unroll-for-form
  (unless (and (%pos-exact-int? count) (list? body) (%every gpu-stmt? body))
    (error "gpu-unroll-for requires positive count and GPU statements" var count))
  (make-gpu-unroll-for-form (%require-ident var #f) count body))
(def (gpu-pragma-unroll (factor #f)) => gpu-pragma-unroll-form
  (unless (or (not factor) (%pos-exact-int? factor)) (error "gpu-pragma-unroll requires #f or positive integer" factor))
  (make-gpu-pragma-unroll-form factor))
(def (gpu-warp-reduce-sum-32 var) => gpu-warp-reduce-form
  (make-gpu-warp-reduce-form (if (gpu-ident-form? var) var (gpu-ident var))))
(def (gpu-simd-sum-32 var) => gpu-simd-sum-form
  (make-gpu-simd-sum-form (if (gpu-ident-form? var) var (gpu-ident var))))
(def (gpu-simd-tree-reduce-256 arr tid) => gpu-simd-tree-reduce-form
  (make-gpu-simd-tree-reduce-form (if (gpu-ident-form? arr) arr (gpu-ident arr))
                                  (if (gpu-ident-form? tid) tid (gpu-ident tid))))

;;; =========================================================================
;;; S-Expression -> Typed Structural AST Elaborator (Backward Compatible)
;;; =========================================================================

(def (%strip-type-suffix (sym : :symbol))
  (let* ((s (symbol->string sym)) (n (string-length s)))
    (cond
      ((and (fx> n 1) (char=? (string-ref s (fx- n 1)) #\*))
       (values (string->symbol (substring s 0 (fx- n 1))) #t #f))
      ((and (fx> n 1) (char=? (string-ref s (fx- n 1)) #\&))
       (values (string->symbol (substring s 0 (fx- n 1))) #f #t))
      (else (values sym #f #f)))))

(def (%sexpr->gpu-type-loop xs space const? vol? ptr? ref? base ty)
  (if (null? xs)
    (begin (unless base (error "GPU type missing base identifier" ty))
           (gpu-type base space: space const?: const? ptr?: ptr? ref?: ref? volatile?: vol?))
    (let ((tok (car xs)))
      (cond
        ((memq tok '(device constant threadgroup thread)) (%sexpr->gpu-type-loop (cdr xs) tok const? vol? ptr? ref? base ty))
        ((eq? tok 'const)    (%sexpr->gpu-type-loop (cdr xs) space #t vol? ptr? ref? base ty))
        ((eq? tok 'volatile) (%sexpr->gpu-type-loop (cdr xs) space const? #t ptr? ref? base ty))
        ((eq? tok '*)        (%sexpr->gpu-type-loop (cdr xs) space const? vol? #t ref? base ty))
        ((eq? tok '&)        (%sexpr->gpu-type-loop (cdr xs) space const? vol? ptr? #t base ty))
        ((symbol? tok)
         (let-values (((clean-base p? r?) (%strip-type-suffix tok)))
           (%sexpr->gpu-type-loop (cdr xs) space const? vol? (or ptr? p?) (or ref? r?) clean-base ty)))
        (else (error "Unsupported GPU type token" tok ty))))))

(def (sexpr->gpu-type ty) => gpu-type-form
  (let ((res (if (gpu-type-form? ty)
               ty
               (%sexpr->gpu-type-loop (if (pair? ty) ty (list ty)) #f #f #f #f #f #f ty))))
    (using (t res :- gpu-type-form) t)))

(def (sexpr->gpu-expr expr)
  (cond
    ((gpu-expr? expr) expr)
    ((symbol? expr) (gpu-ident expr))
    ((and (integer? expr) (exact? expr)) (if (< expr 0) (gpu-int expr) (gpu-uint expr)))
    ((flonum? expr) (gpu-float expr))
    ((pair? expr)
     (let ((op (car expr)))
       (case op
         ((sizeof) (let ((a (cadr expr))) (gpu-unary 'sizeof (if (gpu-type-form? a) a (sexpr->gpu-expr a)))))
         ((ul)     (gpu-ulong (cadr expr)))
         ((int)    (gpu-int (cadr expr)))
         ((half)   (gpu-half (cadr expr)))
         ((neg addr sqrtf rsqrt expf f16-bits-to-f32 q2t-u8-to-f4) (gpu-unary op (sexpr->gpu-expr (cadr expr))))
         ((fma)    (gpu-fma (sexpr->gpu-expr (cadr expr)) (sexpr->gpu-expr (caddr expr)) (sexpr->gpu-expr (cadddr expr))))
         ((vec4)   (gpu-vec4 (sexpr->gpu-expr (list-ref expr 1)) (sexpr->gpu-expr (list-ref expr 2))
                             (sexpr->gpu-expr (list-ref expr 3)) (sexpr->gpu-expr (list-ref expr 4))))
         ((+ - * / % == != > >= < <= bit-and bit-or shl shr and or
           fadd-rn fmul-rn min2 warp-shfl-down warp-shfl-xor warp-bcast)
          (apply gpu-binary op (map sexpr->gpu-expr (cdr expr))))
         ((?:)     (gpu-ternary (sexpr->gpu-expr (cadr expr)) (sexpr->gpu-expr (caddr expr)) (sexpr->gpu-expr (cadddr expr))))
         ((ref)    (gpu-index (sexpr->gpu-expr (cadr expr)) (sexpr->gpu-expr (caddr expr))))
         ((ref2)   (gpu-index2 (sexpr->gpu-expr (cadr expr)) (sexpr->gpu-expr (caddr expr)) (sexpr->gpu-expr (cadddr expr))))
         ((field)  (gpu-member (sexpr->gpu-expr (cadr expr)) (caddr expr)))
         ((cast)       (gpu-cast (sexpr->gpu-type (cadr expr)) (sexpr->gpu-expr (caddr expr)) #f))
         ((deref-cast) (gpu-cast (sexpr->gpu-type (cadr expr)) (sexpr->gpu-expr (caddr expr)) #t))
         ((call)   (gpu-call (cadr expr) (map sexpr->gpu-expr (cddr expr))))
         ((call-t)
          (let ((targs (map (lambda (t) (if (and (integer? t) (exact? t)) t (sexpr->gpu-type t))) (caddr expr))))
            (gpu-call (cadr expr) (map sexpr->gpu-expr (cdddr expr)) targs)))
         (else (error "Unsupported GPU-AST expression operator" op expr)))))
    (else (error "Unsupported GPU-AST expression node" expr))))

(def (%sexpr->gpu-param p) => gpu-param-form
  (if (gpu-param-form? p) p
    (begin
      (unless (and (pair? p) (pair? (cdr p))) (error "Expected GPU parameter `(type name [attr])`" p))
      (gpu-param (sexpr->gpu-type (car p)) (cadr p) (if (pair? (cddr p)) (caddr p) #f)))))

(def (%sexpr->for-clause clause)
  (cond
    ((or (gpu-decl-form? clause) (gpu-assign-form? clause) (gpu-inc-form? clause) (gpu-expr? clause)) clause)
    ((pair? clause)
     (case (car clause)
       ((decl) (gpu-decl (sexpr->gpu-type (cadr clause)) (caddr clause) (sexpr->gpu-expr (cadddr clause))))
       ((set!) (gpu-set! (sexpr->gpu-expr (cadr clause)) (sexpr->gpu-expr (caddr clause))))
       ((+=)   (gpu-add-assign! (sexpr->gpu-expr (cadr clause)) (sexpr->gpu-expr (caddr clause))))
       ((<<=)  (gpu-shl-assign! (sexpr->gpu-expr (cadr clause)) (sexpr->gpu-expr (caddr clause))))
       ((++)   (gpu-inc! (sexpr->gpu-expr (cadr clause))))
       (else   (sexpr->gpu-expr clause))))
    (else (sexpr->gpu-expr clause))))

(def (sexpr->gpu-stmt form)
  (cond
    ((gpu-stmt? form) form)
    ((pair? form)
     (case (car form)
       ((gpu-unit)  (gpu-unit 'portable (map sexpr->gpu-stmt (cdr form))))
       ((msl-unit)  (gpu-unit 'msl      (map sexpr->gpu-stmt (cdr form))))
       ((cuda-unit) (gpu-unit 'cuda     (map sexpr->gpu-stmt (cdr form))))
       ((include)   (gpu-include (cadr form)))
       ((using)     (gpu-using (cadr form)))
       ((pragma-unroll) (gpu-pragma-unroll (if (pair? (cdr form)) (cadr form) #f)))
       ((struct)    (gpu-struct (cadr form) (map (lambda (f) (gpu-field (sexpr->gpu-type (car f)) (cadr f))) (cddr form))))
       ((inline-fn) (gpu-inline-fn (sexpr->gpu-type (cadr form)) (caddr form)
                                   (map %sexpr->gpu-param (cadddr form)) (map sexpr->gpu-stmt (cddddr form))))
       ((kernel)    (gpu-kernel (cadr form) (map %sexpr->gpu-param (caddr form)) (map sexpr->gpu-stmt (cdddr form))))
       ((decl)      (gpu-decl (sexpr->gpu-type (cadr form)) (caddr form)
                              (if (pair? (cdddr form)) (sexpr->gpu-expr (cadddr form)) #f)))
       ((const-decl) (gpu-const-decl (sexpr->gpu-type (cadr form)) (caddr form) (sexpr->gpu-expr (cadddr form))))
       ((const-static-array)
        (gpu-const-static-array (sexpr->gpu-type (list-ref form 1)) (list-ref form 2)
                                (list-ref form 3) (map sexpr->gpu-expr (list-ref form 4))))
       ((array-decl) (gpu-array-decl (sexpr->gpu-type (cadr form)) (caddr form) (cadddr form)))
       ((tg-array)   (gpu-tg-array   (sexpr->gpu-type (cadr form)) (caddr form) (cadddr form)))
       ((tg-array2)  (gpu-tg-array2  (sexpr->gpu-type (list-ref form 1)) (list-ref form 2) (list-ref form 3) (list-ref form 4)))
       ((set!) (gpu-set! (sexpr->gpu-expr (cadr form)) (sexpr->gpu-expr (caddr form))))
       ((+=)   (gpu-add-assign! (sexpr->gpu-expr (cadr form)) (sexpr->gpu-expr (caddr form))))
       ((<<=)  (gpu-shl-assign! (sexpr->gpu-expr (cadr form)) (sexpr->gpu-expr (caddr form))))
       ((++)   (gpu-inc! (sexpr->gpu-expr (cadr form))))
       ((call-stmt) (gpu-call-stmt (gpu-call (cadr form) (map sexpr->gpu-expr (cddr form)))))
       ((return)    (gpu-return (if (pair? (cdr form)) (sexpr->gpu-expr (cadr form)) #f)))
       ((continue)    (gpu-continue))
       ((tg-barrier)  (gpu-tg-barrier))
       ((dev-barrier) (gpu-dev-barrier))
       ((block) (gpu-block (map sexpr->gpu-stmt (cdr form))))
       ((scope) (gpu-scope (map sexpr->gpu-stmt (cdr form))))
       ((if)    (gpu-if (sexpr->gpu-expr (cadr form)) (map sexpr->gpu-stmt (caddr form))
                        (if (pair? (cdddr form)) (map sexpr->gpu-stmt (cadddr form)) '())))
       ((unroll-for) (gpu-unroll-for (cadr form) (caddr form) (map sexpr->gpu-stmt (cdddr form))))
       ((for)   (gpu-for (%sexpr->for-clause (cadr form)) (sexpr->gpu-expr (caddr form))
                         (%sexpr->for-clause (cadddr form)) (map sexpr->gpu-stmt (cddddr form))))
       ((warp-reduce-sum-32)   (gpu-warp-reduce-sum-32 (cadr form)))
       ((simd-sum-32)          (gpu-simd-sum-32 (cadr form)))
       ((simd-tree-reduce-256) (gpu-simd-tree-reduce-256 (cadr form) (caddr form)))
       (else (error "Unknown GPU AST statement form" form))))
    (else (error "GPU AST requires typed struct or structural S-expr (no raw text)" form))))

(def (sexpr->gpu-ast form) => gpu-unit-form
  (let ((st (sexpr->gpu-stmt form)))
    (unless (gpu-unit-form? st)
      (error "Top-level GPU AST must be a gpu-unit-form" st))
    (using (u st :- gpu-unit-form) u)))

;;; =========================================================================
;;; Structural Verification Passes (Validate, Exact SRAM Accounting, 0-ULP Audit)
;;; =========================================================================

(def (gpu-ast-validate! (unit : gpu-unit-form)) => :boolean
  (for-each
    (lambda (item)
      (when (gpu-fn-form? item)
        (let ((seen-names '()) (seen-bufs '()))
          (when (and (not (gpu-fn-form-inline? item))
                     (not (eq? (gpu-type-form-base (gpu-fn-form-ret-type item)) 'void)))
            (error "GPU kernel return type must be void" (gpu-fn-form-name item)))
          (for-each
            (lambda (p)
              (let ((nm (gpu-param-form-name p)) (at (gpu-param-form-attr p)))
                (when (memq nm seen-names) (error "Duplicate GPU parameter name" (gpu-fn-form-name item) nm))
                (set! seen-names (cons nm seen-names))
                (when (and (pair? at) (eq? (car at) 'buffer))
                  (let ((idx (cadr at)))
                    (when (memv idx seen-bufs) (error "Duplicate GPU kernel buffer slot" (gpu-fn-form-name item) idx))
                    (set! seen-bufs (cons idx seen-bufs))))))
            (gpu-fn-form-params item)))))
    (gpu-unit-form-items unit))
  #t)

(def (%stmts-sram-bytes stmts) => :fixnum
  (fx+ 0 (foldl (lambda (s a) (fx+ a (%stmt-sram-bytes s))) 0 stmts)))

(def (%stmt-sram-bytes st) => :fixnum
  (cond
    ((gpu-array-decl-form? st)
     (if (eq? (gpu-array-decl-form-kind st) 'threadgroup)
       (fx* (gpu-array-decl-form-dim0 st) (or (gpu-array-decl-form-dim1 st) 1)
            (gpu-type-scalar-bytes (gpu-array-decl-form-type st)))
       0))
    ((gpu-block-form? st)      (%stmts-sram-bytes (gpu-block-form-stmts st)))
    ((gpu-if-form? st)         (fx+ (%stmts-sram-bytes (gpu-if-form-then-stmts st))
                                    (%stmts-sram-bytes (gpu-if-form-else-stmts st))))
    ((gpu-for-form? st)        (%stmts-sram-bytes (gpu-for-form-body st)))
    ((gpu-unroll-for-form? st) (%stmts-sram-bytes (gpu-unroll-for-form-body st)))
    (else 0)))

(def (gpu-ast-static-sram-bytes (unit : gpu-unit-form)) => :fixnum
  (fx+ 0
       (let lp ((items (gpu-unit-form-items unit)) (mx 0))
         (if (null? items)
           mx
           (let ((it (car items)))
             (if (gpu-fn-form? it)
               (let ((b (%stmts-sram-bytes (gpu-fn-form-body it))))
                 (lp (cdr items) (if (fx> b mx) b mx)))
               (lp (cdr items) mx)))))))

(def +gpu-forbidden-fastmath-callees+
  '(__expf __fdividef __frsqrt_rn __fsqrt_rn __fadd_rz __fmul_rz __fmaf_rz __logf __sinf __cosf __powf))
(def +gpu-accum-var-names+ '(c0 c1 c2 c3 acc acc0 acc1 acc_g acc_u ss))

(def (%sym-has-fastmath? (sym : :symbol)) => :boolean
  (let ((s (symbol->string sym)))
    (or (and (memq sym +gpu-forbidden-fastmath-callees+) #t)
        (%str-contains? s "fast::") (%str-contains? s "ffast-math") (%str-contains? s "use_fast_math"))))

(def (%expr-root-ident e)
  (cond ((gpu-ident-form? e)  (gpu-ident-form-name e))
        ((gpu-index-form? e)  (%expr-root-ident (gpu-index-form-base e)))
        ((gpu-index2-form? e) (%expr-root-ident (gpu-index2-form-base e)))
        ((gpu-member-form? e) (%expr-root-ident (gpu-member-form-base e)))
        (else #f)))

(def (gpu-ast-audit-0ulp-report ast) => :list
  (let ((unit (if (gpu-unit-form? ast) ast (sexpr->gpu-ast ast)))
        (violations '()))
    (def (violate! kind detail) (set! violations (cons (list kind detail) violations)))
    (def (audit-expr e fp16)
      (cond
        ((gpu-ident-form? e)
         (when (%sym-has-fastmath? (gpu-ident-form-name e))
           (violate! 'forbidden-fastmath-ident (gpu-ident-form-name e))))
        ((gpu-unary-form? e)   (when (gpu-expr? (gpu-unary-form-arg e)) (audit-expr (gpu-unary-form-arg e) fp16)))
        ((gpu-binary-form? e)  (for-each (lambda (a) (audit-expr a fp16)) (gpu-binary-form-args e)))
        ((gpu-ternary-form? e) (audit-expr (gpu-ternary-form-cond-expr e) fp16)
                               (audit-expr (gpu-ternary-form-then-expr e) fp16)
                               (audit-expr (gpu-ternary-form-else-expr e) fp16))
        ((gpu-fma-form? e)
         (audit-expr (gpu-fma-form-a e) fp16) (audit-expr (gpu-fma-form-b e) fp16) (audit-expr (gpu-fma-form-c e) fp16)
         (let ((r (%expr-root-ident (gpu-fma-form-c e))))
           (when (and r (memq r fp16)) (violate! 'fp16-fma-accumulator r))))
        ((gpu-vec4-form? e)
         (audit-expr (gpu-vec4-form-x e) fp16) (audit-expr (gpu-vec4-form-y e) fp16)
         (audit-expr (gpu-vec4-form-z e) fp16) (audit-expr (gpu-vec4-form-w e) fp16))
        ((gpu-index-form? e)   (audit-expr (gpu-index-form-base e) fp16) (audit-expr (gpu-index-form-idx e) fp16))
        ((gpu-index2-form? e)  (audit-expr (gpu-index2-form-base e) fp16)
                               (audit-expr (gpu-index2-form-idx0 e) fp16) (audit-expr (gpu-index2-form-idx1 e) fp16))
        ((gpu-member-form? e)  (audit-expr (gpu-member-form-base e) fp16))
        ((gpu-cast-form? e)    (audit-expr (gpu-cast-form-expr e) fp16))
        ((gpu-call-form? e)
         (when (%sym-has-fastmath? (gpu-call-form-callee e)) (violate! 'forbidden-fastmath-call (gpu-call-form-callee e)))
         (for-each (lambda (a) (audit-expr a fp16)) (gpu-call-form-args e)))))
    (def (audit-stmts stmts fp16-in)
      (let lp ((rest stmts) (fp16 fp16-in))
        (when (pair? rest)
          (let ((st (car rest)))
            (cond
              ((gpu-fn-form? st) (audit-stmts (gpu-fn-form-body st) '()) (lp (cdr rest) fp16))
              ((gpu-decl-form? st)
               (when (gpu-decl-form-init st) (audit-expr (gpu-decl-form-init st) fp16))
               (let* ((nm (gpu-decl-form-name st))
                      (is16? (and (gpu-type-is-fp16? (gpu-decl-form-type st)) (not (gpu-type-form-ptr? (gpu-decl-form-type st))))))
                 (when (and is16? (memq nm +gpu-accum-var-names+)) (violate! 'fp16-accumulator-decl nm))
                 (lp (cdr rest) (if is16? (cons nm fp16) fp16))))
              ((gpu-array-decl-form? st)
               (when (gpu-array-decl-form-init-vals st) (for-each (lambda (v) (audit-expr v fp16)) (gpu-array-decl-form-init-vals st)))
               (let* ((nm (gpu-array-decl-form-name st)) (is16? (gpu-type-is-fp16? (gpu-array-decl-form-type st))))
                 (when (and is16? (memq nm +gpu-accum-var-names+)) (violate! 'fp16-accumulator-array nm))
                 (lp (cdr rest) (if is16? (cons nm fp16) fp16))))
              ((gpu-assign-form? st)
               (audit-expr (gpu-assign-form-lhs st) fp16) (audit-expr (gpu-assign-form-rhs st) fp16)
               (when (eq? (gpu-assign-form-op st) '+=)
                 (let ((r (%expr-root-ident (gpu-assign-form-lhs st))))
                   (when (and r (memq r fp16)) (violate! 'fp16-add-assign-accumulator r))))
               (lp (cdr rest) fp16))
              ((gpu-inc-form? st)       (audit-expr (gpu-inc-form-target st) fp16) (lp (cdr rest) fp16))
              ((gpu-call-stmt-form? st) (audit-expr (gpu-call-stmt-form-call st) fp16) (lp (cdr rest) fp16))
              ((gpu-return-form? st)    (when (gpu-return-form-value st) (audit-expr (gpu-return-form-value st) fp16)) (lp (cdr rest) fp16))
              ((gpu-block-form? st)     (audit-stmts (gpu-block-form-stmts st) fp16) (lp (cdr rest) fp16))
              ((gpu-if-form? st)        (audit-expr (gpu-if-form-cond-expr st) fp16)
                                        (audit-stmts (gpu-if-form-then-stmts st) fp16)
                                        (audit-stmts (gpu-if-form-else-stmts st) fp16) (lp (cdr rest) fp16))
              ((gpu-for-form? st)
               (let ((init (gpu-for-form-init st)))
                 (when (and (gpu-decl-form? init) (gpu-decl-form-init init)) (audit-expr (gpu-decl-form-init init) fp16))
                 (when (gpu-expr? init) (audit-expr init fp16)))
               (audit-expr (gpu-for-form-cond-expr st) fp16)
               (audit-stmts (gpu-for-form-body st) fp16) (lp (cdr rest) fp16))
              ((gpu-unroll-for-form? st) (audit-stmts (gpu-unroll-for-form-body st) fp16) (lp (cdr rest) fp16))
              (else (lp (cdr rest) fp16)))))))
    (audit-stmts (gpu-unit-form-items unit) '())
    (using (vs (reverse violations) :- :list) vs)))

(def (gpu-ast-audit-0ulp-clean? ast) => :boolean
  (null? (gpu-ast-audit-0ulp-report ast)))
