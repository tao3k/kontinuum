;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0039: Scheme-Owned Execution DAG & Policy Lowering Kernel
;;; (`Kontinuum.Compiler.DagLower`).
;;;
;;; Zero `:clan/poo` and zero C-FFI dependencies so the EXACT same single
;;; source of truth compiles into BOTH:
;;;   - Yuanxu domain verification (`t/yanxu/Compiler/graph-ir/...`)
;;;   - AOT True-SMP production binary (`dev/build-smp-serve.ss` -> `kontinuum-serve`)
;;;
;;; Lowers declarative model geometry + Frontier Graph-IR DAG fusion decisions +
;;; Exo/Legion tile-schedule legality (`:tao3k/kontinuum/kernel/tile-schedule/funcs`)
;;; + hardware wave-curve calibration (`hw-b-ridge`) + single-point Scheme operator
;;; overrides into an immutable flat `compiled-dag-policy` transferred into C11
;;; `kont_exec_plan_t` via `kont_engine_hotswap_compiled_plan` (~10 ns).
;;;
;;; Formal grounding:
;;;   - `project.sysml`: `REQ-SCHEME-CONTROL-PLANE-SOVEREIGNTY`
;;;   - `dev/proofs/lean/SchemeDagLoweringAndSmpCompute.lean` (Theorems 172--175)
;;;   - `dev/proofs/quint/scheme-dag-lowering-hotswap/` (Spec #47)
;;;   - `dev/proofs/cbmc/exec-dag-hotswap-pso/` (CBMC Harness #6, `--mm pso`)
;;; Strictly ZERO `Any` / `:t` types.

(import :tao3k/kontinuum/kernel/tile-schedule/funcs)

(export +pol-fused-qkv+
        +pol-fused-swiglu+
        +pol-fused-moe-ffn+
        +pol-fused-moe-rmsnorm+
        +pol-force-moe-rmsnorm+
        +pol-metal-moe-4sg-auto+
        +pol-metal-moe-4sg-force+
        +pol-metal-mla-amx+
        +pol-metal-direct-a-64+
        +pol-fast-b1-decode+
        +pol-hybrid-lineage-gqa+
        +pol-cpu-gqa-opt+
        +pol-cpu-gqa-force-par+
        +pol-cpu-mla-moe-opt+
        +pol-cpu-mla-force-par+
        +pol-cuda-graph-capture+
        +pol-default-audit-flags+
        +pol-default-fast-flags+
        +pol-default-graph-buckets+
        +regime-decode+
        +regime-prefill+
        +regime-mixed+
        (struct-out compiled-dag-policy)
        normalize-compiled-dag-policy
        compute-dag-policy-digest
        compile-dag-policy
        compile-dag-policy-from-env
        compiled-dag-policy-flag-set?
        compiled-dag-policy-hex-flags)

;; Exact bitmask parity with `csrc/include/kont_backend.h` (`KONT_POL_*`).
(def +pol-fused-qkv+             1)
(def +pol-fused-swiglu+          2)
(def +pol-fused-moe-ffn+         4)
(def +pol-fused-moe-rmsnorm+     8)
(def +pol-force-moe-rmsnorm+     16)
(def +pol-metal-moe-4sg-auto+    32)
(def +pol-metal-moe-4sg-force+   64)
(def +pol-metal-mla-amx+         128)
(def +pol-metal-direct-a-64+     256)
(def +pol-fast-b1-decode+        512)
(def +pol-hybrid-lineage-gqa+    1024)
(def +pol-cpu-gqa-opt+           2048)
(def +pol-cpu-gqa-force-par+     4096)
(def +pol-cpu-mla-moe-opt+       8192)
(def +pol-cpu-mla-force-par+     16384)
(def +pol-cuda-graph-capture+    32768)

(def +pol-default-audit-flags+
  (fxior +pol-fused-qkv+
         +pol-fused-swiglu+
         +pol-fused-moe-ffn+
         +pol-fused-moe-rmsnorm+
         +pol-metal-moe-4sg-auto+
         +pol-metal-mla-amx+
         +pol-metal-direct-a-64+
         +pol-hybrid-lineage-gqa+
         +pol-cpu-gqa-opt+
         +pol-cpu-mla-moe-opt+
         +pol-cuda-graph-capture+))

(def +pol-default-fast-flags+
  (fxior +pol-default-audit-flags+ +pol-fast-b1-decode+))

(def +pol-default-graph-buckets+ #x3F)

(def +regime-decode+  0)
(def +regime-prefill+ 1)
(def +regime-mixed+   2)

(defstruct compiled-dag-policy
  ((regime                : :fixnum)
   (require-0ulp?         : :boolean)
   (fusion-flags          : :fixnum)
   (graph-bucket-mask     : :fixnum)
   (moe-4sg-min-b         : :fixnum)
   (moe-4sg-min-n         : :fixnum)
   (moe-fused-rms-min-b   : :fixnum)
   (fused-qkv-max-b       : :fixnum)
   (cpu-parallel-min-work : :fixnum)
   (policy-epoch          : :fixnum)
   (dag-ir-digest         : :integer)
   (arch-kind             : :symbol)
   (backend-sym           : :symbol)
   (original-dispatches   : :fixnum)
   (fused-dispatches      : :fixnum)
   (saved-dispatches      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#compiled-dag-policy)

(def (bit-set? (mask : :fixnum) (bit : :fixnum))
  => :boolean
  (not (fx= (fxand mask bit) 0)))

(def (compiled-dag-policy-flag-set? (pol : compiled-dag-policy) (bit : :fixnum))
  => :boolean
  (using (p pol :- compiled-dag-policy)
    (bit-set? p.fusion-flags bit)))

(def (compiled-dag-policy-hex-flags (pol : compiled-dag-policy))
  => :string
  (using (p pol :- compiled-dag-policy)
    (string-append "0x" (number->string p.fusion-flags 16))))

;; Deterministic 64-bit FNV-1a mix over nonnegative integer tokens.
(def +fnv64-offset+ 14695981039346656037)
(def +fnv64-prime+  1099511628211)
(def +u64-mask+     18446744073709551615)

(def (fnv64-step (h : :integer) (v : :integer))
  => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v +u64-mask+)) +fnv64-prime+)
               +u64-mask+))

(def (compute-dag-policy-digest (arch-code : :fixnum)
                                (backend-code : :fixnum)
                                (n-layers : :fixnum)
                                (hidden-dim : :fixnum)
                                (weight-dtype : :fixnum)
                                (regime : :fixnum)
                                (require-0ulp? : :boolean)
                                (fusion-flags : :fixnum)
                                (graph-bucket-mask : :fixnum)
                                (moe-4sg-min-b : :fixnum)
                                (moe-4sg-min-n : :fixnum)
                                (moe-fused-rms-min-b : :fixnum)
                                (fused-qkv-max-b : :fixnum)
                                (cpu-parallel-min-work : :fixnum)
                                (saved-dispatches : :fixnum)
                                (sched-code : :fixnum))
  => :integer
  (let* ((h +fnv64-offset+)
         (h (fnv64-step h arch-code))
         (h (fnv64-step h backend-code))
         (h (fnv64-step h n-layers))
         (h (fnv64-step h hidden-dim))
         (h (fnv64-step h weight-dtype))
         (h (fnv64-step h regime))
         (h (fnv64-step h (if require-0ulp? 1 0)))
         (h (fnv64-step h fusion-flags))
         (h (fnv64-step h graph-bucket-mask))
         (h (fnv64-step h moe-4sg-min-b))
         (h (fnv64-step h moe-4sg-min-n))
         (h (fnv64-step h moe-fused-rms-min-b))
         (h (fnv64-step h fused-qkv-max-b))
         (h (fnv64-step h cpu-parallel-min-work))
         (h (fnv64-step h saved-dispatches))
         (h (fnv64-step h sched-code)))
    ;; Guarantee nonzero digest for every Scheme-compiled DAG policy.
    (if (= h 0) 1 h)))

;;; Fail-closed normalization mirroring `kont_compiled_policy_normalize` (C11)
;;; and Lean Theorem 172 (`policy_normalize_audit_non_downgrade`):
;;;   - Under `require-0ulp? = #t`, `+pol-fast-b1-decode+` is unconditionally cleared.
;;;   - `graph-bucket-mask` is masked to canonical buckets `{1,2,4,8,16,32}` (`0x3F`).
;;;   - Nonpositive thresholds clamp to safe calibrated defaults.
(def (normalize-compiled-dag-policy (pol : compiled-dag-policy))
  => compiled-dag-policy
  (using (p pol :- compiled-dag-policy)
    (let* ((flags0 (fxand p.fusion-flags #xFFFF))
           (flags  (if p.require-0ulp?
                     (fxand flags0 (fxnot +pol-fast-b1-decode+))
                     flags0))
           (bmask  (fxand p.graph-bucket-mask +pol-default-graph-buckets+))
           (m4b    (if (fx> p.moe-4sg-min-b 0) p.moe-4sg-min-b 16))
           (m4n    (if (fx> p.moe-4sg-min-n 0) p.moe-4sg-min-n 512))
           (mrms   (if (fx> p.moe-fused-rms-min-b 0) p.moe-fused-rms-min-b 8))
           (qmax   (if (fx> p.fused-qkv-max-b 0) p.fused-qkv-max-b 48))
           (cmin   (if (fx> p.cpu-parallel-min-work 0) p.cpu-parallel-min-work 786432))
           (reg    (if (and (fx>= p.regime +regime-decode+) (fx<= p.regime +regime-mixed+))
                     p.regime
                     +regime-mixed+))
           (ep     (if (fx> p.policy-epoch 0) p.policy-epoch 1)))
      (make-compiled-dag-policy
        reg p.require-0ulp? flags bmask m4b m4n mrms qmax cmin ep
        p.dag-ir-digest p.arch-kind p.backend-sym
        p.original-dispatches p.fused-dispatches p.saved-dispatches))))

(def (classify-arch-kind (attn-kind : :fixnum) (ffn-kind : :fixnum))
  => :symbol
  (cond
   ((or (fx= attn-kind 2) (fx= attn-kind 3)) 'mla-moe)
   ((fx= attn-kind 4) 'hybrid-ssm-moe)
   ((fx= ffn-kind 1) 'gqa-moe)
   (else 'gqa-dense)))

(def (classify-backend-sym (backend-name : :string))
  => :symbol
  (cond
   ((string=? backend-name "metal")  'apple-metal)
   ((string=? backend-name "cuda")   'cuda-sm90)
   ((string=? backend-name "rocm")   'rocm-hip)
   ((string=? backend-name "ascend") 'ascend-npu)
   ((string=? backend-name "vulkan") 'vulkan-gpu)
   (else 'cpu-c11)))

(def (arch-sym->code (arch : :symbol))
  => :fixnum
  (case arch
    ((gqa-dense)      1)
    ((gqa-moe)        2)
    ((mla-moe)        3)
    ((hybrid-ssm-moe) 4)
    (else             1)))

(def (backend-sym->code (bsym : :symbol))
  => :fixnum
  (case bsym
    ((cpu-c11)     1)
    ((apple-metal) 2)
    ((cuda-sm90)   3)
    ((rocm-hip)    4)
    ((ascend-npu)  5)
    ((vulkan-gpu)  6)
    (else          1)))

(def (apply-flag-override (flags : :fixnum) (bit : :fixnum) (val : :fixnum))
  => :fixnum
  (cond
   ((fx< val 0) flags)
   ((fx= val 0) (fxand flags (fxnot bit)))
   (else (fxior flags bit))))

(def (override-ref (overrides : :list) (key : :symbol))
  => :fixnum
  (let ((pair (assq key overrides)))
    (if (and pair (fixnum? (cdr pair)) (fx>= (:- (cdr pair) :fixnum) 0))
      (:- (cdr pair) :fixnum)
      -1)))

(def (override-or (overrides : :list) (key : :symbol) (default : :fixnum))
  => :fixnum
  (let ((v (override-ref overrides key)))
    (if (fx>= v 0) v default)))

;;; Lower model geometry + Graph-IR DAG frontier fusion + Exo/Legion schedule
;;; metadata + calibrated hardware ridge into an immutable `compiled-dag-policy`.
(def (compile-dag-policy (attn-kind : :fixnum)
                         (ffn-kind : :fixnum)
                         (n-layers : :fixnum)
                         (hidden-dim : :fixnum)
                         (weight-dtype : :fixnum)
                         (backend-name : :string)
                         (require-0ulp? : :boolean)
                         (hw-b-ridge : :fixnum := 12)
                         (regime : :fixnum := +regime-mixed+)
                         (epoch : :fixnum := 1)
                         (overrides : :list := '()))
  => compiled-dag-policy
  (let* ((arch  (classify-arch-kind attn-kind ffn-kind))
         (bsym  (classify-backend-sym backend-name))
         (nl    (fxmax 1 n-layers))
         (hd    (fxmax 1 hidden-dim))
         ;; Validate schedule permission & effect encodings from `kernel/tile-schedule/funcs.ss`.
         (sched-code (fx+ (fx* (effect-class->code 'pure-cow-multishot) 16)
                          (fx+ (fx* (perm->code 'read) 4)
                               (cut-policy->code 'keep))))
         ;; Base flags strictly derived from custody mode (`Audit0ULP` vs `FastCommodity`).
         (flags0 (if require-0ulp? +pol-default-audit-flags+ +pol-default-fast-flags+))
         ;; Single-point declarative overrides (zero C hot-path `getenv`).
         (flags1  (apply-flag-override flags0  +pol-fused-qkv+           (override-ref overrides 'fused-qkv)))
         (flags2  (apply-flag-override flags1  +pol-fused-swiglu+        (override-ref overrides 'fused-swiglu)))
         (flags3  (apply-flag-override flags2  +pol-fused-moe-ffn+       (override-ref overrides 'fused-moe-ffn)))
         (flags4  (apply-flag-override flags3  +pol-hybrid-lineage-gqa+  (override-ref overrides 'hybrid-lineage-gqa)))
         (flags5  (apply-flag-override flags4  +pol-metal-mla-amx+       (override-ref overrides 'metal-mla-amx)))
         (flags6  (apply-flag-override flags5  +pol-metal-direct-a-64+   (override-ref overrides 'metal-direct-a-64)))
         (flags7  (apply-flag-override flags6  +pol-fast-b1-decode+      (override-ref overrides 'fast-b1-decode)))
         (flags8  (apply-flag-override flags7  +pol-cpu-gqa-opt+         (override-ref overrides 'cpu-gqa-opt)))
         (flags9  (apply-flag-override flags8  +pol-cpu-gqa-force-par+   (override-ref overrides 'cpu-gqa-force-par)))
         (flags10 (apply-flag-override flags9  +pol-cpu-mla-moe-opt+     (override-ref overrides 'cpu-mla-moe-opt)))
         (flags11 (apply-flag-override flags10 +pol-cpu-mla-force-par+   (override-ref overrides 'cpu-mla-force-par)))
         (flags12 (apply-flag-override flags11 +pol-cuda-graph-capture+  (override-ref overrides 'cuda-graph-capture)))
         ;; Tri-state Metal MoE 4-simdgroup override: 0=off, 1=force, -1=auto.
         (ov-4sg (override-ref overrides 'metal-moe-4sg))
         (flags13 (cond
                   ((fx< ov-4sg 0) flags12)
                   ((fx= ov-4sg 0)
                    (fxand flags12 (fxnot (fxior +pol-metal-moe-4sg-auto+ +pol-metal-moe-4sg-force+))))
                   (else
                    (fxior (fxand flags12 (fxnot +pol-metal-moe-4sg-auto+))
                           +pol-metal-moe-4sg-force+))))
         ;; Tri-state Metal MoE fused reduce+RMSNorm override: 0=off, 1=force, -1=thresholded.
         (ov-mrms (override-ref overrides 'fused-moe-rmsnorm))
         (flags14 (cond
                   ((fx< ov-mrms 0) flags13)
                   ((fx= ov-mrms 0)
                    (fxand flags13 (fxnot (fxior +pol-fused-moe-rmsnorm+ +pol-force-moe-rmsnorm+))))
                   (else
                    (fxior flags13 (fxior +pol-fused-moe-rmsnorm+ +pol-force-moe-rmsnorm+)))))
         ;; Calibrate tile/fusion thresholds from hardware `b-ridge` (clamped safely).
         (ridge  (fxmax 4 (fxmin 32 hw-b-ridge)))
         (moe-4sg-min-b (override-or overrides 'moe-4sg-min-b (fxmax 8 (fxmin 24 (fx+ ridge 4)))))
         (moe-4sg-min-n (override-or overrides 'moe-4sg-min-n 512))
         (moe-rms-min-b (override-or overrides 'moe-fused-rms-min-b (fxmax 4 (fxmin 16 (fxarithmetic-shift-right ridge 1)))))
         (qkv-max-b     (override-or overrides 'fused-qkv-max-b 48))
         (cpu-min-work  (override-or overrides 'cpu-parallel-min-work 786432))
         (bmask         (override-or overrides 'graph-bucket-mask +pol-default-graph-buckets+))
         ;; Compute Graph-IR DAG Frontier Fusion dispatch reduction counts (exact parity with `graph-fuse-frontier-ops`).
         (gpu-target?   (or (eq? bsym 'apple-metal) (eq? bsym 'cuda-sm90)))
         (orig-per-layer (case arch
                           ((mla-moe)        12)
                           ((hybrid-ssm-moe) 13)
                           ((gqa-moe)        12)
                           (else             11)))
         (saved-proj (if (and gpu-target? (bit-set? flags14 +pol-fused-qkv+))
                       (if (eq? arch 'hybrid-ssm-moe) 3 2)
                       0))
         (saved-ffn  (if gpu-target?
                       (if (eq? arch 'gqa-dense)
                         (if (bit-set? flags14 +pol-fused-swiglu+) 2 0)
                         (if (bit-set? flags14 +pol-fused-moe-ffn+) 2 0))
                       0))
         (saved-rms  (if (and gpu-target?
                              (not (eq? arch 'gqa-dense))
                              (bit-set? flags14 +pol-fused-moe-rmsnorm+))
                       1
                       0))
         (orig-total  (fx+ (fx* nl orig-per-layer) 4))
         (saved-total (fx* nl (fx+ saved-proj (fx+ saved-ffn saved-rms))))
         (fused-total (fxmax 1 (fx- orig-total saved-total)))
         ;; Normalize fail-closed BEFORE hashing so the digest commits to exact active bits.
         (draft (make-compiled-dag-policy
                  regime require-0ulp? flags14 bmask
                  moe-4sg-min-b moe-4sg-min-n moe-rms-min-b qkv-max-b cpu-min-work
                  (fxmax 1 epoch) 0 arch bsym orig-total fused-total saved-total))
         (norm  (normalize-compiled-dag-policy draft)))
    (using (np norm :- compiled-dag-policy)
      (let ((digest (compute-dag-policy-digest
                      (arch-sym->code arch) (backend-sym->code bsym)
                      nl hd weight-dtype np.regime np.require-0ulp?
                      np.fusion-flags np.graph-bucket-mask
                      np.moe-4sg-min-b np.moe-4sg-min-n np.moe-fused-rms-min-b
                      np.fused-qkv-max-b np.cpu-parallel-min-work
                      np.saved-dispatches sched-code)))
        (make-compiled-dag-policy
          np.regime np.require-0ulp? np.fusion-flags np.graph-bucket-mask
          np.moe-4sg-min-b np.moe-4sg-min-n np.moe-fused-rms-min-b
          np.fused-qkv-max-b np.cpu-parallel-min-work np.policy-epoch
          digest np.arch-kind np.backend-sym
          np.original-dispatches np.fused-dispatches np.saved-dispatches)))))

(def (parse-env-flag-opt (name : :string))
  => :fixnum
  (let ((v (getenv name #f)))
    (cond
     ((not (string? v)) -1)
     ((string=? v "0") 0)
     ((string=? v "1") 1)
     (else
      (let ((n (string->number v)))
        (if (and n (exact-integer? n) (fx>= (:- n :fixnum) 0)) (:- n :fixnum) -1))))))

;;; Single-point Scheme startup env collection -> pure `compile-dag-policy`.
;;; Replaces all per-layer C hot-path `getenv("KONTINUUM_...")` calls (ADR-0039).
(def (compile-dag-policy-from-env (attn-kind : :fixnum)
                                  (ffn-kind : :fixnum)
                                  (n-layers : :fixnum)
                                  (hidden-dim : :fixnum)
                                  (weight-dtype : :fixnum)
                                  (backend-name : :string)
                                  (require-0ulp? : :boolean)
                                  (hw-b-ridge : :fixnum := 12)
                                  (regime : :fixnum := +regime-mixed+)
                                  (epoch : :fixnum := 1))
  => compiled-dag-policy
  (let ((ov '()))
    (def (maybe-add! (k : :symbol) (env-name : :string))
      => :void
      (let ((v (parse-env-flag-opt env-name)))
        (when (fx>= v 0) (set! ov (cons (cons k v) ov)))))
    (maybe-add! 'metal-moe-4sg         "KONTINUUM_METAL_MOE_4SG")
    (maybe-add! 'fused-moe-ffn         "KONTINUUM_METAL_FUSED_MOE_FFN")
    (maybe-add! 'fused-moe-rmsnorm     "KONTINUUM_METAL_FUSED_MOE_RMSNORM")
    (maybe-add! 'metal-mla-amx         "KONTINUUM_METAL_MLA_AMX_PROJ")
    (maybe-add! 'hybrid-lineage-gqa    "KONTINUUM_HYBRID_LINEAGE_GQA")
    (maybe-add! 'cpu-gqa-opt           "KONTINUUM_CPU_GQA_OPT")
    (maybe-add! 'cpu-gqa-force-par     "KONTINUUM_CPU_GQA_FORCE_PARALLEL")
    (maybe-add! 'cpu-mla-moe-opt       "KONTINUUM_CPU_MLA_MOE_OPT")
    (maybe-add! 'cpu-mla-force-par     "KONTINUUM_CPU_MLA_FORCE_PARALLEL")
    (maybe-add! 'fused-qkv             "KONTINUUM_POL_FUSED_QKV")
    (maybe-add! 'fused-swiglu          "KONTINUUM_POL_FUSED_SWIGLU")
    (maybe-add! 'metal-direct-a-64     "KONTINUUM_POL_METAL_DIRECT_A_64")
    (maybe-add! 'fast-b1-decode        "KONTINUUM_POL_FAST_B1_DECODE")
    (maybe-add! 'cuda-graph-capture    "KONTINUUM_POL_CUDA_GRAPH_CAPTURE")
    (maybe-add! 'graph-bucket-mask     "KONTINUUM_POL_GRAPH_BUCKET_MASK")
    (maybe-add! 'cpu-parallel-min-work "KONTINUUM_POL_CPU_MIN_WORK")
    (compile-dag-policy attn-kind ffn-kind n-layers hidden-dim weight-dtype
                        backend-name require-0ulp? hw-b-ridge regime epoch ov)))
