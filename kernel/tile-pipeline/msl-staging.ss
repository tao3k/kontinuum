;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-LLVM Homoiconic Scheme -> Apple Metal MSL Staging Compiler
;;; (`kernel/tile-pipeline/msl-staging.ss`):
;;;   Implements Leverage 2 Pillar 2 (`composable-continuation-program-and-plan-ir.org`
;;;   Route 2 Level 2): synthesizes model-dimension-specialized, 0-ULP batch-invariant
;;;   Apple Silicon Metal shaders directly from homoiconic Scheme S-expression IR,
;;;   ready for content-addressed caching (`.cache/msl-staging/`) and isolated OS
;;;   subprocess 0-ULP qualification + live atomic PSO promotion via
;;;   `runtime/evolution/engine.ss`.
;;;
;;;   Synthesized specialized kernels:
;;;     1. `rmsnorm_f32`: exact `H_SPEC` unrolled register-cached single-read pass +
;;;        4-barrier exact SIMD-shuffle binary reduction tree (eliminates 5 barriers
;;;        and 2nd DRAM read of `X` while staying 0-ULP bit-exact!).
;;;     2. `residual_rmsnorm_f32`: fused `X += Add` + specialized register-cached
;;;        `RMSNorm` (active on every layer of GQA, Hybrid-SSM & MLA-MoE).
;;;     3. `flash_gqa_s8_merge`: specialized Split-8 Flash-GQA online-softmax merge.
;;;     4. `rmsnorm_fwht_f32`: fused `RMSNorm` + register-resident `simd_shuffle_xor`
;;;        signed Walsh-Hadamard transform specialized to `(H, hadamard_block)`.
;;;
;;;   Strictly zero `:clan/poo/*` imports so this module compiles directly into
;;;   AOT True-SMP `kontinuum-serve` via `dev/build-smp-serve.ss`.

(export (struct-out staged-msl-kernel)
        msl-string-fnv64
        emit-msl-sexpr
        finalize-staged-kernel
        stage-msl-rmsnorm-f32
        stage-msl-residual-rmsnorm-f32
        stage-msl-flash-gqa-s8-merge
        stage-msl-rmsnorm-fwht-fused
        stage-msl-negative-mutant-rmsnorm
        stage-msl-suite-for-model)

(def +msl-fnv64-offset+ 14695981039346656037)
(def +msl-fnv64-prime+  1099511628211)
(def +msl-u64-mask+     #xffffffffffffffff)

(defstruct staged-msl-kernel
  ((op          : :string)
   (fn-name     : :string)
   (dim         : :fixnum)
   (param1      : :fixnum)
   (digest-hex  : :string)
   (cache-key   : :string)
   (msl-source  : :string)
   (sexpr-ir    : :list)
   (promotable? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-msl-kernel)

(def (msl-string-fnv64 (s : :string)) => :integer
  (let ((n (string-length s)))
    (let lp ((i 0) (h +msl-fnv64-offset+))
      (if (fx>= i n)
        (if (= h 0) 1 h)
        (let* ((b (char->integer (string-ref s i)))
               (h2 (bitwise-and (* (bitwise-xor h b) +msl-fnv64-prime+) +msl-u64-mask+)))
          (lp (fx+ i 1) h2))))))

(def (msl-indent (depth : :fixnum)) => :string
  (make-string (fx* depth 4) #\space))

;;; =========================================================================
;;; Homoiconic Scheme S-Expression -> Metal Shading Language Emitter
;;; =========================================================================
;;; Supported S-expr IR forms:
;;;   (msl-unit <form> ...)
;;;   (include <header>)
;;;   (using <ns>)
;;;   (struct <name> (<type> <field>) ...)
;;;   (kernel <name> ((<param-decl>) ...) <stmt> ...)
;;;   (raw <line>)
;;;   (block <stmt> ...)
;;;   (if <cond> <then-stmts-list> [<else-stmts-list>])
;;;   (unroll-for <var> <count> <stmt> ...)
;;;   (for <init> <cond> <step> <stmt> ...)
;;;   (simd-tree-reduce-256 <sdata> <tid>)

(def (emit-msl-stmt form (depth : :fixnum) out)
  (let ((pad (msl-indent depth)))
    (cond
      ((string? form)
       (display pad out) (display form out) (newline out))
      ((not (pair? form))
       (void))
      (else
       (case (car form)
         ((include)
          (display "#include " out) (display (cadr form) out) (newline out))
         ((using)
          (display "using namespace " out) (display (cadr form) out) (display ";" out) (newline out))
         ((raw)
          (display pad out) (display (cadr form) out) (newline out))
         ((struct)
          (display pad out) (display "struct " out) (display (cadr form) out) (display " {" out) (newline out)
          (for-each (lambda (fld)
                      (display (msl-indent (fx+ depth 1)) out)
                      (display (car fld) out) (display " " out)
                      (display (cadr fld) out) (display ";" out) (newline out))
                    (cddr form))
          (display pad out) (display "};" out) (newline out))
         ((inline-fn)
          (let ((ret-ty (cadr form))
                (name   (caddr form))
                (params (cadddr form))
                (body   (cddddr form)))
            (display "inline " out) (display ret-ty out) (display " " out)
            (display name out) (display "(" out)
            (let lp ((ps params))
              (unless (null? ps)
                (display (car ps) out)
                (when (pair? (cdr ps)) (display ", " out))
                (lp (cdr ps))))
            (display ") {" out) (newline out)
            (for-each (lambda (st) (emit-msl-stmt st (fx+ depth 1) out)) body)
            (display "}" out) (newline out)))
         ((kernel)
          (let ((name (cadr form))
                (params (caddr form))
                (body (cdddr form)))
            (display "kernel void " out) (display name out) (display "(" out) (newline out)
            (let lp ((ps params))
              (unless (null? ps)
                (display "    " out) (display (car ps) out)
                (when (pair? (cdr ps)) (display "," out))
                (newline out)
                (lp (cdr ps))))
            (display ") {" out) (newline out)
            (for-each (lambda (st) (emit-msl-stmt st (fx+ depth 1) out)) body)
            (display "}" out) (newline out)))
         ((block)
          (for-each (lambda (st) (emit-msl-stmt st depth out)) (cdr form)))
         ((if)
          (let ((cnd (cadr form))
                (thn (caddr form))
                (els (if (pair? (cdddr form)) (cadddr form) '())))
            (display pad out) (display "if (" out) (display cnd out) (display ") {" out) (newline out)
            (for-each (lambda (st) (emit-msl-stmt st (fx+ depth 1) out)) thn)
            (if (pair? els)
              (begin
                (display pad out) (display "} else {" out) (newline out)
                (for-each (lambda (st) (emit-msl-stmt st (fx+ depth 1) out)) els)
                (display pad out) (display "}" out) (newline out))
              (begin
                (display pad out) (display "}" out) (newline out)))))
         ((unroll-for)
          (let ((var (cadr form))
                (cnt (caddr form))
                (body (cdddr form)))
            (display pad out) (display "#pragma unroll" out) (newline out)
            (display pad out)
            (display (string-append "for (uint " var " = 0u; " var " < " (number->string cnt) "u; ++" var ") {") out)
            (newline out)
            (for-each (lambda (st) (emit-msl-stmt st (fx+ depth 1) out)) body)
            (display pad out) (display "}" out) (newline out)))
         ((for)
          (let ((init (cadr form))
                (cnd  (caddr form))
                (step (cadddr form))
                (body (cddddr form)))
            (display pad out)
            (display (string-append "for (" init "; " cnd "; " step ") {") out) (newline out)
            (for-each (lambda (st) (emit-msl-stmt st (fx+ depth 1) out)) body)
            (display pad out) (display "}" out) (newline out)))
         ((simd-tree-reduce-256)
          ;; Exact IEEE-754 256-thread binary reduction tree matching baseline 0-ULP
          ;; bit-for-bit while replacing strides 16/8/4/2/1 barriers with warp shuffles.
          (let ((sd (cadr form))
                (tid (caddr form)))
            (for-each
              (lambda (ln) (display pad out) (display ln out) (newline out))
              (list
                "threadgroup_barrier(mem_flags::mem_threadgroup);"
                (string-append "if (" tid " < 128u) " sd "[" tid "] = " sd "[" tid "] + " sd "[" tid " + 128u];")
                "threadgroup_barrier(mem_flags::mem_threadgroup);"
                (string-append "if (" tid " < 64u) " sd "[" tid "] = " sd "[" tid "] + " sd "[" tid " + 64u];")
                "threadgroup_barrier(mem_flags::mem_threadgroup);"
                (string-append "if (" tid " < 32u) {")
                (string-append "    float acc = " sd "[" tid "] + " sd "[" tid " + 32u];")
                "    acc = acc + simd_shuffle_down(acc, 16u);"
                "    acc = acc + simd_shuffle_down(acc, 8u);"
                "    acc = acc + simd_shuffle_down(acc, 4u);"
                "    acc = acc + simd_shuffle_down(acc, 2u);"
                "    acc = acc + simd_shuffle_down(acc, 1u);"
                (string-append "    if (" tid " == 0u) " sd "[0] = acc;")
                "}"
                "threadgroup_barrier(mem_flags::mem_threadgroup);"))))
         ((msl-unit)
          (for-each (lambda (st) (emit-msl-stmt st depth out)) (cdr form)))
         (else
          (error "Unknown MSL S-expr staging form" form)))))))

(def (emit-msl-sexpr (ir : :list)) => :string
  (call-with-output-string
    (lambda (out) (emit-msl-stmt ir 0 out))))

(def (finalize-staged-kernel (op : :string) (fn-name : :string)
                             (dim : :fixnum) (param1 : :fixnum)
                             (ir : :list) (promotable? : :boolean))
  => staged-msl-kernel
  (let* ((src  (emit-msl-sexpr ir))
         (dig  (number->string (msl-string-fnv64 src) 16))
         (ckey (string-append op "-d" (number->string dim) "-p" (number->string param1) "-" dig)))
    (make-staged-msl-kernel op fn-name dim param1 dig ckey src ir promotable?)))

;;; =========================================================================
;;; 1. Specialized 0-ULP `rmsnorm_f32` (Register-Cached Single-Read + 4-Barrier SIMD Tree)
;;; =========================================================================

(def (stage-msl-rmsnorm-f32 (dim : :fixnum)) => staged-msl-kernel
  (let* ((eff-dim (if (fx> dim 0) dim 512))
         (k-iters (quotient (fx+ eff-dim 255) 256))
         ;; Hardware-calibrated Apple Silicon register-pressure ceiling:
         ;;   - `k-iters <= 8` (`H <= 2048`): full register cache `float rval[K]` (zero spill, 1 DRAM read).
         ;;   - `k-iters >  8` (`H >  2048`, e.g. 27B `H=5120`): constant-bound `#pragma unroll(4)`
         ;;     streaming pass + 4-barrier SIMD-shuffle tree (1.52x faster than `rval[20]` on M2 Pro).
         (use-reg? (and (fx>= k-iters 1) (fx<= k-iters 8)))
         (exact-mult? (fx= (fxmodulo eff-dim 256) 0))
         (dim-s (number->string eff-dim))
         (fn-name (string-append "kont_staged_rmsnorm_h" dim-s))
         (fast-body
           (if use-reg?
             (list
               (string-append "float rval[" (number->string k-iters) "];")
               "float partial = 0.0f;"
               `(unroll-for "k" ,k-iters
                  "uint idx = tid + (k << 8u);"
                  ,(if exact-mult?
                     '(block
                        "float v = X[base + idx];"
                        "rval[k] = v;"
                        "partial = partial + (v * v);")
                     `(if ,(string-append "idx < " dim-s "u")
                        ("float v = X[base + idx];"
                         "rval[k] = v;"
                         "partial = partial + (v * v);"))))
               "sdata[tid] = partial;"
               '(simd-tree-reduce-256 "sdata" "tid")
               (string-append "float inv_rms = 1.0f / sqrt(sdata[0] / float(" dim-s "u) + p.eps);")
               `(unroll-for "k" ,k-iters
                  "uint idx = tid + (k << 8u);"
                  ,(if exact-mult?
                     "Y[base + idx] = rval[k] * inv_rms * weight[idx];"
                     `(if ,(string-append "idx < " dim-s "u")
                        ("Y[base + idx] = rval[k] * inv_rms * weight[idx];"))))
               "return;")
             (list
               "float partial = 0.0f;"
               '(raw "#pragma unroll(4)")
               `(for "uint i = tid" ,(string-append "i < " dim-s "u") "i += 256u"
                  "float v = X[base + i];"
                  "partial = partial + (v * v);")
               "sdata[tid] = partial;"
               '(simd-tree-reduce-256 "sdata" "tid")
               (string-append "float inv_rms = 1.0f / sqrt(sdata[0] / float(" dim-s "u) + p.eps);")
               '(raw "#pragma unroll(4)")
               `(for "uint i = tid" ,(string-append "i < " dim-s "u") "i += 256u"
                  "Y[base + i] = X[base + i] * inv_rms * weight[i];")
               "return;")))
         (generic-body
           '("float partial = 0.0f;"
             (for "uint i = tid" "i < p.H" "i += 256u"
               "float v = X[base + i];"
               "partial = partial + (v * v);")
             "sdata[tid] = partial;"
             (simd-tree-reduce-256 "sdata" "tid")
             "float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);"
             (for "uint i = tid" "i < p.H" "i += 256u"
               "Y[base + i] = X[base + i] * inv_rms * weight[i];")))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (using "metal")
              (struct "RmsParams" ("uint" "B") ("uint" "H") ("float" "eps"))
              (kernel ,fn-name
                ("device const float* X [[buffer(0)]]"
                 "device const float* weight [[buffer(1)]]"
                 "device float* Y [[buffer(2)]]"
                 "constant RmsParams& p [[buffer(3)]]"
                 "uint b [[threadgroup_position_in_grid]]"
                 "uint tid [[thread_index_in_threadgroup]]")
                "if (b >= p.B) return;"
                "threadgroup float sdata[256];"
                "ulong base = ulong(b) * ulong(p.H);"
                (if ,(string-append "p.H == " dim-s "u") ,fast-body)
                ,@generic-body))))
    (finalize-staged-kernel "rmsnorm_f32" fn-name eff-dim k-iters ir #t)))

;;; =========================================================================
;;; 2. Specialized 0-ULP Fused `residual_rmsnorm_f32` (`X += Add` + Specialized RMSNorm)
;;; =========================================================================

(def (stage-msl-residual-rmsnorm-f32 (dim : :fixnum)) => staged-msl-kernel
  (let* ((eff-dim (if (fx> dim 0) dim 512))
         (k-iters (quotient (fx+ eff-dim 255) 256))
         (use-reg? (and (fx>= k-iters 1) (fx<= k-iters 8)))
         (exact-mult? (fx= (fxmodulo eff-dim 256) 0))
         (dim-s (number->string eff-dim))
         (fn-name (string-append "kont_staged_res_rmsnorm_h" dim-s))
         (fast-body
           (if use-reg?
             (list
               (string-append "float rval[" (number->string k-iters) "];")
               "float partial = 0.0f;"
               `(unroll-for "k" ,k-iters
                  "uint idx = tid + (k << 8u);"
                  ,(if exact-mult?
                     '(block
                        "float v = X[base + idx] + Add[base + idx];"
                        "X[base + idx] = v;"
                        "rval[k] = v;"
                        "partial = partial + (v * v);")
                     `(if ,(string-append "idx < " dim-s "u")
                        ("float v = X[base + idx] + Add[base + idx];"
                         "X[base + idx] = v;"
                         "rval[k] = v;"
                         "partial = partial + (v * v);"))))
               "sdata[tid] = partial;"
               '(simd-tree-reduce-256 "sdata" "tid")
               (string-append "float inv_rms = 1.0f / sqrt(sdata[0] / float(" dim-s "u) + p.eps);")
               `(unroll-for "k" ,k-iters
                  "uint idx = tid + (k << 8u);"
                  ,(if exact-mult?
                     "Y[base + idx] = rval[k] * inv_rms * weight[idx];"
                     `(if ,(string-append "idx < " dim-s "u")
                        ("Y[base + idx] = rval[k] * inv_rms * weight[idx];"))))
               "return;")
             (list
               "float partial = 0.0f;"
               '(raw "#pragma unroll(4)")
               `(for "uint i = tid" ,(string-append "i < " dim-s "u") "i += 256u"
                  "float v = X[base + i] + Add[base + i];"
                  "X[base + i] = v;"
                  "partial = partial + (v * v);")
               "sdata[tid] = partial;"
               '(simd-tree-reduce-256 "sdata" "tid")
               (string-append "float inv_rms = 1.0f / sqrt(sdata[0] / float(" dim-s "u) + p.eps);")
               '(raw "#pragma unroll(4)")
               `(for "uint i = tid" ,(string-append "i < " dim-s "u") "i += 256u"
                  "Y[base + i] = X[base + i] * inv_rms * weight[i];")
               "return;")))
         (generic-body
           '("float partial = 0.0f;"
             (for "uint i = tid" "i < p.H" "i += 256u"
               "float v = X[base + i] + Add[base + i];"
               "X[base + i] = v;"
               "partial = partial + (v * v);")
             "sdata[tid] = partial;"
             (simd-tree-reduce-256 "sdata" "tid")
             "float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);"
             (for "uint i = tid" "i < p.H" "i += 256u"
               "Y[base + i] = X[base + i] * inv_rms * weight[i];")))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (using "metal")
              (struct "RmsParams" ("uint" "B") ("uint" "H") ("float" "eps"))
              (kernel ,fn-name
                ("device float* X [[buffer(0)]]"
                 "device const float* Add [[buffer(1)]]"
                 "device const float* weight [[buffer(2)]]"
                 "device float* Y [[buffer(3)]]"
                 "constant RmsParams& p [[buffer(4)]]"
                 "uint b [[threadgroup_position_in_grid]]"
                 "uint tid [[thread_index_in_threadgroup]]")
                "if (b >= p.B) return;"
                "threadgroup float sdata[256];"
                "ulong base = ulong(b) * ulong(p.H);"
                (if ,(string-append "p.H == " dim-s "u") ,fast-body)
                ,@generic-body))))
    (finalize-staged-kernel "residual_rmsnorm_f32" fn-name eff-dim k-iters ir #t)))

;;; =========================================================================
;;; 3. Specialized 0-ULP `flash_gqa_s8_merge` (Split-8 Online Softmax Merge)
;;; =========================================================================

(def (stage-msl-flash-gqa-s8-merge (n-heads : :fixnum) (head-dim : :fixnum := 64)) => staged-msl-kernel
  (let* ((eff-nh (if (and (fx> n-heads 0) (fx= (fxmodulo n-heads 2) 0)) n-heads 8))
         (eff-hd (if (fx> head-dim 0) head-dim 64))
         (fn-name (string-append "kont_staged_flash_gqa_merge_d" (number->string eff-hd)))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (using "metal")
              (struct "RopeScatterParams"
                ("uint" "B") ("uint" "H") ("uint" "KV") ("uint" "n_heads")
                ("uint" "n_kv_heads") ("uint" "head_dim") ("uint" "layer")
                ("uint" "tokens_per_block") ("uint" "block_stride_elems")
                ("uint" "max_blocks_per_seq") ("uint" "has_bias")
                ("uint" "rope_neox") ("float" "rope_theta") ("uint" "rope_dim"))
              (kernel ,fn-name
                ("device const float* split_O [[buffer(0)]]"
                 "device const float2* split_MS [[buffer(1)]]"
                 "device float* OUT [[buffer(2)]]"
                 "constant RopeScatterParams& p [[buffer(3)]]"
                 "uint2 tgid [[threadgroup_position_in_grid]]"
                 "uint lane [[thread_index_in_simdgroup]]")
                "uint h = tgid.x; uint b = tgid.y;"
                "if (b >= p.B || h >= p.n_heads) return;"
                "uint d0 = lane << 2u;"
                "if (d0 >= p.head_dim) return;"
                "float g_max = -FLT_MAX;"
                "float2 ms[8];"
                (unroll-for "s" 8
                  "ms[s] = split_MS[(ulong(b) * 8ul + ulong(s)) * ulong(p.n_heads) + ulong(h)];"
                  "if (ms[s].y > 0.0f && ms[s].x > g_max) g_max = ms[s].x;")
                "float g_sum = 0.0f;"
                "float4 g_out = float4(0.0f);"
                (unroll-for "s" 8
                  (if "ms[s].y > 0.0f"
                    ("float sc = exp2(ms[s].x - g_max);"
                     "g_sum = g_sum + ms[s].y * sc;"
                     "ulong off = (ulong(b) * 8ul + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0);"
                     "g_out = g_out + (*(device const float4*)(split_O + off)) * sc;")))
                "*(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;"))))
    (finalize-staged-kernel "flash_gqa_s8_merge" fn-name eff-nh eff-hd ir #t)))

;;; =========================================================================
;;; 4. Specialized 0-ULP Fused `RMSNorm + Signed SIMD-Shuffle FWHT`
;;;    (Matches production 6-buffer `Qwen35RmsFwhtParams` ABI bit-for-bit:
;;;     writes both unrotated `Y` and rotated `Y_rot` in one pass with
;;;     4-barrier SIMD-shuffle RMSNorm reduction + SIMD32 butterfly FWHT;
;;;     live-promotable via `kontinuum-metal-eval-worker`!)
;;; =========================================================================

(def (choose-fwht-block (dim : :fixnum) (hint : :fixnum)) => :fixnum
  (cond
   ((and (fx> hint 0) (fx<= hint 1024)
         (fx= (bitwise-and hint (fx- hint 1)) 0)
         (fx= (fxmodulo dim hint) 0))
    hint)
   ((and (fx>= dim 1024) (fx= (fxmodulo dim 1024) 0)) 1024)
   ((and (fx>= dim 256) (fx= (fxmodulo dim 256) 0)) 256)
   ((and (fx>= dim 128) (fx= (fxmodulo dim 128) 0)) 128)
   ((and (fx>= dim 64) (fx= (fxmodulo dim 64) 0)) 64)
   (else 32)))

(def (stage-msl-rmsnorm-fwht-fused (dim : :fixnum) (hadamard-block : :fixnum := 0)) => staged-msl-kernel
  (let* ((eff-dim (if (and (fx>= dim 32) (fx= (fxmodulo dim 32) 0)) dim 5120))
         (eff-blk (choose-fwht-block eff-dim hadamard-block))
         (dim-s   (number->string eff-dim))
         (blk-s   (number->string eff-blk))
         (fn-name (string-append "kont_staged_rmsnorm_fwht_h" dim-s "_b" blk-s))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (using "metal")
              (struct "Qwen35RmsFwhtParams" ("uint" "B") ("uint" "H") ("float" "eps") ("uint" "block"))
              (raw "static inline float kont_staged_fwht_simd32(float val, uint lane, uint blk) {")
              (raw "  #pragma unroll")
              (raw "  for (uint h = 1u; h <= 16u; h <<= 1u) {")
              (raw "    if (h < blk) { float p = simd_shuffle_xor(val, h); val = ((lane & h) == 0u) ? (val + p) : (p - val); }")
              (raw "  }")
              (raw "  return val;")
              (raw "}")
              (kernel ,fn-name
                ("device const float* X [[buffer(0)]]"
                 "device const float* weight [[buffer(1)]]"
                 "device const float* signs [[buffer(2)]]"
                 "device float* Y [[buffer(3)]]"
                 "device float* Y_rot [[buffer(4)]]"
                 "constant Qwen35RmsFwhtParams& p [[buffer(5)]]"
                 "uint b [[threadgroup_position_in_grid]]"
                 "uint tid [[thread_index_in_threadgroup]]")
                "if (b >= p.B) return;"
                "threadgroup float sdata[256];"
                "threadgroup float fbuf[1024];"
                "ulong base = ulong(b) * ulong(p.H);"
                "float partial = 0.0f;"
                (raw "#pragma unroll(4)")
                (for "uint i = tid" "i < p.H" "i += 256u"
                  "float v = X[base + i];"
                  "partial = partial + (v * v);")
                "sdata[tid] = partial;"
                (simd-tree-reduce-256 "sdata" "tid")
                "float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);"
                "uint blk = p.block;"
                "float inv_sqrt = 1.0f / sqrt(float(blk));"
                "uint half_blk = blk >> 1u;"
                "uint lane = tid & 31u;"
                (if "blk <= 256u"
                  ("uint n_par = 256u / blk;"
                   "uint sub = tid / blk;"
                   "uint lt = tid % blk;"
                   (for "uint b0 = 0u" "b0 < p.H" "b0 += n_par * blk"
                     "uint col0 = b0 + sub * blk;"
                     "bool valid = (col0 < p.H);"
                     "float val = 0.0f;"
                     (if "valid"
                       ("uint col = col0 + lt;"
                        "float y = X[base + col] * inv_rms * weight[col];"
                        "Y[base + col] = y;"
                        "val = y * signs[col];"))
                     (if "blk >= 32u"
                       ("val = kont_staged_fwht_simd32(val, lane, blk);"
                        "if (blk == 32u) { if (valid) Y_rot[base + col0 + lt] = val * inv_sqrt; continue; }"
                        "if (valid) fbuf[sub * blk + lt] = val;"
                        "threadgroup_barrier(mem_flags::mem_threadgroup);"
                        (for "uint h = 32u" "h < blk" "h <<= 1u"
                          (if "valid && lt < half_blk"
                            ("uint group = lt / h; uint pos = lt % h;"
                             "uint i0 = sub * blk + group * (h << 1u) + pos; uint i1 = i0 + h;"
                             "float u = fbuf[i0]; float v = fbuf[i1];"
                             "fbuf[i0] = u + v; fbuf[i1] = u - v;"))
                          "threadgroup_barrier(mem_flags::mem_threadgroup);")
                        "if (valid) Y_rot[base + col0 + lt] = fbuf[sub * blk + lt] * inv_sqrt;"
                        "threadgroup_barrier(mem_flags::mem_threadgroup);"))
                     (if "blk < 32u"
                       ("if (valid) fbuf[sub * blk + lt] = val;"
                        "threadgroup_barrier(mem_flags::mem_threadgroup);"
                        (for "uint h = 1u" "h < blk" "h <<= 1u"
                          (if "valid && lt < half_blk"
                            ("uint group = lt / h; uint pos = lt % h;"
                             "uint i0 = sub * blk + group * (h << 1u) + pos; uint i1 = i0 + h;"
                             "float u = fbuf[i0]; float v = fbuf[i1];"
                             "fbuf[i0] = u + v; fbuf[i1] = u - v;"))
                          "threadgroup_barrier(mem_flags::mem_threadgroup);")
                        "if (valid) Y_rot[base + col0 + lt] = fbuf[sub * blk + lt] * inv_sqrt;"
                        "threadgroup_barrier(mem_flags::mem_threadgroup);")))
                   "return;"))
                (for "uint b0 = 0u" "b0 < p.H" "b0 += blk"
                  (for "uint i = tid" "i < blk" "i += 256u"
                    "uint col = b0 + i;"
                    "float y = X[base + col] * inv_rms * weight[col];"
                    "Y[base + col] = y;"
                    "fbuf[i] = kont_staged_fwht_simd32(y * signs[col], lane, blk);")
                  "threadgroup_barrier(mem_flags::mem_threadgroup);"
                  (for "uint h = 32u" "h < blk" "h <<= 1u"
                    (for "uint pair = tid" "pair < half_blk" "pair += 256u"
                      "uint group = pair / h; uint pos = pair % h;"
                      "uint i0 = group * (h << 1u) + pos; uint i1 = i0 + h;"
                      "float u = fbuf[i0]; float v = fbuf[i1];"
                      "fbuf[i0] = u + v; fbuf[i1] = u - v;")
                    "threadgroup_barrier(mem_flags::mem_threadgroup);")
                  (for "uint i = tid" "i < blk" "i += 256u"
                    "Y_rot[base + b0 + i] = fbuf[i] * inv_sqrt;")
                  "threadgroup_barrier(mem_flags::mem_threadgroup);")))))
    (finalize-staged-kernel "rmsnorm_fwht_f32" fn-name eff-dim eff-blk ir #t)))

;;; Deliberate non-0-ULP negative-control mutant (perturbed eps) to prove fail-closed
;;; rejection in isolated OS subprocess evaluation.
(def (stage-msl-negative-mutant-rmsnorm (dim : :fixnum)) => staged-msl-kernel
  (let* ((eff-dim (if (fx> dim 0) dim 512))
         (fn-name (string-append "kont_staged_mutant_rmsnorm_h" (number->string eff-dim)))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (using "metal")
              (struct "RmsParams" ("uint" "B") ("uint" "H") ("float" "eps"))
              (kernel ,fn-name
                ("device const float* X [[buffer(0)]]"
                 "device const float* weight [[buffer(1)]]"
                 "device float* Y [[buffer(2)]]"
                 "constant RmsParams& p [[buffer(3)]]"
                 "uint b [[threadgroup_position_in_grid]]"
                 "uint tid [[thread_index_in_threadgroup]]")
                "if (b >= p.B) return;"
                "ulong base = ulong(b) * ulong(p.H);"
                (for "uint i = tid" "i < p.H" "i += 256u"
                  "Y[base + i] = X[base + i] * 0.5f * weight[i];")))))
    (finalize-staged-kernel "rmsnorm_f32" fn-name eff-dim 0 ir #t)))

;;; Synthesize the complete model-specialized MSL staging suite for `(hidden-dim n-heads state-kind)`.
(def (stage-msl-suite-for-model (hidden-dim : :fixnum)
                                (n-heads : :fixnum)
                                (state-kind : :fixnum))
  => :list
  (let ((core (list (stage-msl-rmsnorm-f32 hidden-dim)
                    (stage-msl-residual-rmsnorm-f32 hidden-dim)
                    (stage-msl-rmsnorm-fwht-fused hidden-dim 0))))
    (if (and (fx= state-kind 0) (fx> n-heads 0) (fx= (fxmodulo n-heads 2) 0))
      (append core (list (stage-msl-flash-gqa-s8-merge n-heads 64)))
      core)))
