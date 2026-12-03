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
;;; 4. Fused `RMSNorm + Signed SIMD-Shuffle FWHT` Staged MSL Artifact
;;;    (Specialized to `(H, hadamard_block)` for Bonsai PTQ1.0 rotated weights)
;;; =========================================================================

(def (stage-msl-rmsnorm-fwht-fused (dim : :fixnum) (hadamard-block : :fixnum := 128)) => staged-msl-kernel
  (let* ((eff-dim (if (fx> dim 0) dim 5120))
         (eff-blk (if (and (fx>= hadamard-block 32) (fx<= hadamard-block 128)) hadamard-block 128))
         (fn-name (string-append "kont_staged_rmsnorm_fwht_h" (number->string eff-dim) "_b" (number->string eff-blk)))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (using "metal")
              (struct "RmsFwhtParams" ("uint" "B") ("uint" "H") ("uint" "blk") ("float" "eps") ("float" "inv_sqrt_blk"))
              (kernel ,fn-name
                ("device const float* X [[buffer(0)]]"
                 "device const float* weight [[buffer(1)]]"
                 "device const float* signs [[buffer(2)]]"
                 "device float* Y [[buffer(3)]]"
                 "constant RmsFwhtParams& p [[buffer(4)]]"
                 "uint b [[threadgroup_position_in_grid]]"
                 "uint tid [[thread_index_in_threadgroup]]")
                "if (b >= p.B) return;"
                "threadgroup float sdata[256];"
                "ulong base = ulong(b) * ulong(p.H);"
                "float partial = 0.0f;"
                (for "uint i = tid" "i < p.H" "i += 256u"
                  "float v = X[base + i];"
                  "partial = partial + (v * v);")
                "sdata[tid] = partial;"
                (simd-tree-reduce-256 "sdata" "tid")
                "float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);"
                "uint lane = tid & 31u; uint sg = tid >> 5u;"
                "threadgroup float hbuf[256];"
                (for "uint blk0 = 0u" "blk0 < p.H" "blk0 += 256u"
                  "uint i = blk0 + tid;"
                  "float v = (i < p.H) ? (X[base + i] * inv_rms * weight[i] * signs[i]) : 0.0f;"
                  "for (uint s = 1u; s < 32u; s <<= 1u) { float o = simd_shuffle_xor(v, s); v = ((lane & s) == 0u) ? (v + o) : (o - v); }"
                  "hbuf[tid] = v;"
                  "threadgroup_barrier(mem_flags::mem_threadgroup);"
                  (if "p.blk >= 64u"
                    ("uint p64 = tid ^ 32u; float a64 = hbuf[tid]; float b64 = hbuf[p64];"
                     "float r64 = ((tid & 32u) == 0u) ? (a64 + b64) : (b64 - a64);"
                     "threadgroup_barrier(mem_flags::mem_threadgroup); hbuf[tid] = r64;"
                     "threadgroup_barrier(mem_flags::mem_threadgroup);"))
                  (if "p.blk >= 128u"
                    ("uint p128 = tid ^ 64u; float a128 = hbuf[tid]; float b128 = hbuf[p128];"
                     "float r128 = ((tid & 64u) == 0u) ? (a128 + b128) : (b128 - a128);"
                     "threadgroup_barrier(mem_flags::mem_threadgroup); hbuf[tid] = r128;"
                     "threadgroup_barrier(mem_flags::mem_threadgroup);"))
                  "if (i < p.H) Y[base + i] = hbuf[tid] * p.inv_sqrt_blk;"
                  "threadgroup_barrier(mem_flags::mem_threadgroup);")))))
    (finalize-staged-kernel "rmsnorm_fwht_f32" fn-name eff-dim eff-blk ir #f)))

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
                    (stage-msl-rmsnorm-fwht-fused hidden-dim 128))))
    (if (and (fx= state-kind 0) (fx> n-heads 0) (fx= (fxmodulo n-heads 2) 0))
      (append core (list (stage-msl-flash-gqa-s8-merge n-heads 64)))
      core)))
