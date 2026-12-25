;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `device-program` Drivers for:
;;;   1) Chunked F-Streaming Persistent Multi-Layer `Q4_0` CPS FFN Megakernel
;;;      with automatic safe fallback to the bit-identical `3*L` reference tape.
;;;   2) GQA Super32 Directed-Affine IEEE-754 Machine-Epsilon Annihilation with
;;;      strict `emuu-kv-write-epoch` freshness gating (zero stale-bounds false skip).
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
;;;
;;; Grounded in:
;;;   - Lean 4: `dev/proofs/lean/persistent-cps-mimo/{PersistentMegakernelVmSafety,Super32AnnihilationSafety}.lean` (`tao3k/lean-poo`)
;;;   - Quint:  `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt`
;;;
;;; Strictly ZERO C/FFI imports, ZERO hardcoded hardware core counts, ZERO raw
;;; OS mutexes, ZERO new CLI flags or environment variables.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cps-persistent-ffn-ast
                 emit-chunked-cps-ffn-megakernel-msl)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-annihilation-ast
                 emit-gqa-super-affine-annihilation-msl
                 emit-gqa-super32-f16-gguf-msl)
        "device-program.ss"
        (only-in "mimo-wave-coalescer.ss" mimo-coalesce-plan-admissible?))

(export
  +cps-ffn-lib-slot+
  +gqa-super32-lib-slot+
  +gqa-super32-f16-lib-slot+
  +default-super32-cutoff-f32+
  +default-super32-value-margin-f32+
  super32-cumulative-cutoff
  device-cps-sram-bytes
  device-cps-ffn-admit?
  (struct-out device-cps-ffn-driver)
  device-cps-ffn-create!
  device-cps-ffn-exec!
  device-cps-ffn-stats
  device-gqa-super32-admit?
  device-gqa-super32-f16-admit?
  device-gqa-super32-f16-pso
  device-gqa-super32-incremental-admit?
  (struct-out device-gqa-super32-driver)
  device-gqa-super32-create!
  device-gqa-super32-free!
  device-gqa-super32-rebuild-envelopes!
  device-gqa-super32-update-tail-envelopes!
  device-gqa-super32-sync-envelopes!
  device-gqa-super32-exec!
  device-gqa-super32-stats
  device-wave-cps-super32-admit-plan)

(def +cps-ffn-lib-slot+              5)
(def +gqa-super32-lib-slot+          6)
(def +gqa-super32-f16-lib-slot+      4)
(def +default-super32-cutoff-f32+    18.0)
(def +default-super32-value-margin-f32+ 6.0)

;; Single Source of Truth for dynamic cumulative Super32 annihilation cutoff
;; (Lean 4 Theorem 38): `base + value-margin + ln(max(1, n-kv))`.
;; Monotonically non-decreasing in `n-kv` and protects near-zero cancelled
;; value coordinates across arbitrary long-context growth.
(def (super32-cumulative-cutoff
       (n-kv : :fixnum)
       base: (base : :flonum := +default-super32-cutoff-f32+)
       value-margin: (margin : :flonum := +default-super32-value-margin-f32+)) => :flonum
  (let ((eff-n (if (fx> n-kv 1) n-kv 1)))
    (fl+ (fl+ base margin) (fllog (exact->inexact eff-n)))))

(def (%active-gpu-cores) => :fixnum
  (let ((c (:- (.@ (active-accelerator-profile) compute-units) :fixnum)))
    (if (fx> c 0) c 1)))

(def (%active-sram-budget) => :fixnum
  (let ((b (:- (.@ (active-accelerator-profile) core-sram-bytes) :fixnum)))
    (if (fx> b 0) b 32768)))

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%u32-le (n : :integer)) => :u8vector
  (u32s->u8v-le (list (bitwise-and n #xFFFFFFFF))))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-and-wait! prog tape cnt) => :boolean
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (if (< tk 0)
      #f
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (gpu-prog-release-tickets! prog)
        (= rc 0)))))

;; ============================================================================
;; 1. Chunked F-Streaming Persistent Multi-Layer Q4_0 CPS FFN Driver
;; ============================================================================

;; Exact per-TG SRAM footprint of `kont_cps_chunked_ffn_megakernel` (Lean Theorem 47):
;;   `(tg_x[H] + tg_xn[H] + tg_h_chunk[chunkF] + tg_red[4] + tg_row[1] + pad[3]) * 4 B`
(def (device-cps-sram-bytes (h-cap : :fixnum) (chunk-f : :fixnum)) => :fixnum
  (fx* (fx+ (fx* 2 h-cap) chunk-f 8) 4))

;; Hardware-parametric admission predicate matching Lean 4 `deviceCpsFfnAdmitted`.
(def (device-cps-ffn-admit?
       (batch : :fixnum)
       (hidden-dim : :fixnum)
       (ffn-dim : :fixnum)
       (chunk-f : :fixnum)
       (layers : :fixnum)
       h-cap: (h-cap : :fixnum := hidden-dim)
       gpu-cores: (gpu-cores : :fixnum := (%active-gpu-cores))
       k-res: (k-res : :fixnum := 2)
       sram-budget: (sram-budget : :fixnum := (%active-sram-budget))) => :boolean
  (and (fx>= batch 1)
       (fx>= gpu-cores 1)
       (fx>= k-res 1)
       (fx<= batch (fx* gpu-cores k-res))
       (fx>= hidden-dim 32)
       (fx= (fxmodulo hidden-dim 32) 0)
       (fx<= hidden-dim h-cap)
       (fx>= chunk-f 1024)
       (fx= (fxmodulo chunk-f 1024) 0)
       (fx>= ffn-dim chunk-f)
       (fx= (fxmodulo ffn-dim chunk-f) 0)
       (fx>= layers 1)
       (fx<= (device-cps-sram-bytes h-cap chunk-f) sram-budget)))

(defstruct device-cps-ffn-driver
  (prog
   (n-warps       : :fixnum)
   (h-cap         : :fixnum)
   (chunk-f       : :fixnum)
   (gpu-cores     : :fixnum)
   (k-res         : :fixnum)
   (sram-budget   : :fixnum)
   (p-cps         : :fixnum)
   (p-ref-rms     : :fixnum)
   (p-ref-gu      : :fixnum)
   (p-ref-down    : :fixnum)
   (ctrl-buf-id   : :fixnum)
   (cps-dispatches      : :fixnum)
   (fallback-dispatches : :fixnum)
   (saved-dispatches    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#device-cps-ffn-driver)

(def (device-cps-ffn-create!
       prog
       n-warps:     (n-warps : :fixnum := 8)
       h-cap:       (h-cap : :fixnum := 2048)
       chunk-f:     (chunk-f : :fixnum := 1024)
       k-res:       (k-res : :fixnum := 2)
       gpu-cores:   (gpu-cores : :fixnum := (%active-gpu-cores))
       sram-budget: (sram-budget : :fixnum := (%active-sram-budget)))
  => device-cps-ffn-driver
  (let* ((msl (emit-chunked-cps-ffn-megakernel-msl
                n-warps h-cap: h-cap chunk-f: chunk-f sram-budget: sram-budget))
         (rc  (gpu-prog-load-library! prog +cps-ffn-lib-slot+ msl 0)))
    (when (< rc 0)
      (error "device-cps-ffn-create!: failed to compile chunked CPS FFN library" rc))
    (let ((p-cps  (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_cps_chunked_ffn_megakernel" -1 0 0 0 0))
          (p-rms  (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_chunk_ref_rmsnorm" -1 0 0 0 0))
          (p-gu   (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_chunk_ref_gate_up_swiglu" -1 0 0 0 0))
          (p-down (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_chunk_ref_down_residual" -1 0 0 0 0))
          (ctrl   (gpu-prog-alloc-raw-buf! prog 64 0)))
      (when (or (< p-cps 0) (< p-rms 0) (< p-gu 0) (< p-down 0) (< ctrl 0))
        (error "device-cps-ffn-create!: failed to resolve chunked CPS FFN PSOs"
               p-cps p-rms p-gu p-down ctrl))
      (gpu-prog-write-u32! prog ctrl 0 (make-u32vector 16 0) 16)
      (make-device-cps-ffn-driver
        prog n-warps h-cap chunk-f gpu-cores k-res sram-budget
        p-cps p-rms p-gu p-down ctrl 0 0 0))))

;; Execute `layers` stacked `Q4_0` FFN blocks directly on `prog`.
;; Returns `(values mode dispatches ok?)` where `mode` is `'cps-megakernel`
;; (1 dispatch) when `device-cps-ffn-admit?` passes and `force-reference?` is `#f`,
;; or `'sequential-reference` (`3 * layers` dispatches) on fail-closed fallback.
(def (device-cps-ffn-exec!
       (drv : device-cps-ffn-driver)
       (x-a-bid : :fixnum) (x-b-bid : :fixnum)
       (x-norm-bid : :fixnum) (h-buf-bid : :fixnum)
       (w-norm-bid : :fixnum) (w-gate-bid : :fixnum)
       (w-up-bid : :fixnum) (w-down-bid : :fixnum)
       (batch : :fixnum) (hidden-dim : :fixnum)
       (ffn-dim : :fixnum) (layers : :fixnum)
       eps: (eps : :flonum := 1e-6)
       force-reference?: (force-ref? : :boolean := #f)
       allow-work-steal?: (allow-steal? : :boolean := #f))
  (using (d drv :- device-cps-ffn-driver)
    (let* ((max-tgs    (fx* d.gpu-cores d.k-res))
           (eff-batch  (if allow-steal? (fxmin batch max-tgs) batch))
           (admitted?  (and (not force-ref?)
                            (device-cps-ffn-admit?
                              eff-batch hidden-dim ffn-dim d.chunk-f layers
                              h-cap: d.h-cap
                              gpu-cores: d.gpu-cores
                              k-res: d.k-res
                              sram-budget: d.sram-budget)))
           (launch-tgs (fxmin batch max-tgs))
           (eps-u32 (f32->u32-bits eps))
           (bufs    `((0 ,(%h-dev x-a-bid))
                      (1 ,(%h-dev x-b-bid))
                      (2 ,(%h-dev x-norm-bid))
                      (3 ,(%h-dev h-buf-bid))
                      (4 ,(%h-dev w-norm-bid))
                      (5 ,(%h-dev w-gate-bid))
                      (6 ,(%h-dev w-up-bid))
                      (7 ,(%h-dev w-down-bid))
                      (8 ,(%h-dev d.ctrl-buf-id)))))
      (if admitted?
        (let* ((tape (make-u8vector +dev-disp-bytes+ 0))
               (imms `((9  ,(%u32-le batch))
                       (10 ,(%u32-le hidden-dim))
                       (11 ,(%u32-le ffn-dim))
                       (12 ,(%u32-le layers))
                       (13 ,(%u32-le eps-u32))
                       (14 ,(%u32-le launch-tgs))
                       (15 ,(%u32-le 0)))))
          (%pack-tg! tape 0 d.p-cps launch-tgs 1 (fx* d.n-warps 32) bufs imms)
          (let ((ok? (%submit-and-wait! d.prog tape 1)))
            (when ok?
              (set! d.cps-dispatches (fx+ d.cps-dispatches 1))
              (set! d.saved-dispatches (fx+ d.saved-dispatches (fx- (fx* 3 layers) 1))))
            (values 'cps-megakernel 1 ok?)))
        (let* ((nd   (fx* 3 layers))
               (tape (make-u8vector (fx* nd +dev-disp-bytes+) 0))
               (fg   (fx* batch (fxarithmetic-shift-right ffn-dim 2)))
               (dg   (fx* batch (fxarithmetic-shift-right hidden-dim 2))))
          (let lp ((l 0))
            (when (fx< l layers)
              (let ((imms `((9  ,(%u32-le batch))
                            (10 ,(%u32-le hidden-dim))
                            (11 ,(%u32-le ffn-dim))
                            (12 ,(%u32-le layers))
                            (13 ,(%u32-le eps-u32))
                            (14 ,(%u32-le batch))
                            (15 ,(%u32-le l)))))
                (%pack-tg! tape (fx* l 3)          d.p-ref-rms  batch 1 128 bufs imms)
                (%pack-tg! tape (fx+ (fx* l 3) 1)  d.p-ref-gu   fg    1 128 bufs imms)
                (%pack-tg! tape (fx+ (fx* l 3) 2)  d.p-ref-down dg    1 128 bufs imms))
              (lp (fx+ l 1))))
          (let ((ok? (%submit-and-wait! d.prog tape nd)))
            (when ok?
              (set! d.fallback-dispatches (fx+ d.fallback-dispatches 1)))
            (values 'sequential-reference nd ok?)))))))

(def (device-cps-ffn-stats (drv : device-cps-ffn-driver)) => :list
  (using (d drv :- device-cps-ffn-driver)
    `((gpu-cores           . ,d.gpu-cores)
      (k-res               . ,d.k-res)
      (max-active-tgs      . ,(fx* d.gpu-cores d.k-res))
      (sram-budget-bytes   . ,d.sram-budget)
      (req-sram-bytes      . ,(device-cps-sram-bytes d.h-cap d.chunk-f))
      (cps-dispatches      . ,d.cps-dispatches)
      (fallback-dispatches . ,d.fallback-dispatches)
      (saved-dispatches    . ,d.saved-dispatches))))

;; ============================================================================
;; 2. GQA Super32 Directed-Affine IEEE-754 Machine-Epsilon Annihilation Driver
;; ============================================================================

;; Epoch-freshness and shape guard matching Lean 4 `super32AnnihilationAdmitted`.
(def (device-gqa-super32-admit?
       (emuu-kv-write-epoch : :fixnum)
       (bounds-epoch : :fixnum)
       (h-q : :fixnum)
       (h-kv : :fixnum)
       (head-dim : :fixnum)
       (n-blocks : :fixnum)
       emuu-kv-compaction-epoch: (kv-comp-ep : :fixnum := 1)
       bounds-compaction-epoch: (b-comp-ep : :fixnum := 1)) => :boolean
  (and (fx= bounds-epoch emuu-kv-write-epoch)
       (fx= b-comp-ep kv-comp-ep)
       (fx>= h-kv 1)
       (fx>= h-q h-kv)
       (fx= (fxmodulo h-q h-kv) 0)
       (fx>= head-dim 1)
       (fx<= head-dim 256)
       (fx>= n-blocks 1)))

;; Incremental O(1) tail-block envelope admissibility matching Lean 4
;; `super32IncrementalTailAdmitted` (Theorems 31 & 32).
(def (device-gqa-super32-incremental-admit?
       (bounds-compaction-epoch : :fixnum)
       (emuu-kv-compaction-epoch : :fixnum)
       (bounds-epoch : :fixnum)
       (indexed-n-kv : :fixnum)
       (new-n-kv : :fixnum)
       (indexed-h-kv : :fixnum)
       (new-h-kv : :fixnum)
       (indexed-head-dim : :fixnum)
       (new-head-dim : :fixnum)
       (indexed-kv-cap : :fixnum)
       (new-kv-cap : :fixnum)) => :boolean
  (and (fx= bounds-compaction-epoch emuu-kv-compaction-epoch)
       (fx>= bounds-epoch 1)
       (fx>= indexed-n-kv 1)
       (fx< indexed-n-kv new-n-kv)
       (fx<= new-n-kv new-kv-cap)
       (fx= indexed-h-kv new-h-kv)
       (fx= indexed-head-dim new-head-dim)
       (fx= indexed-kv-cap new-kv-cap)))

;; Native FP16 (`half`) token-major GGUF Super32 dispatch-gate admission
;; matching Lean 4 Theorem 44 (`fp16GgufSuper32Admit`).
(def (device-gqa-super32-f16-admit?
       (batch : :fixnum)
       (is-tree : :fixnum)
       (head-dim : :fixnum)
       (h-q : :fixnum)
       (h-kv : :fixnum)
       (seq-len : :fixnum)
       (kv-cap : :fixnum)
       (swa-window : :fixnum)
       (emuu-kv-write-epoch : :fixnum)
       (bounds-epoch : :fixnum)
       (emuu-kv-compaction-epoch : :fixnum)
       (bounds-compaction-epoch : :fixnum)
       (indexed-n-kv : :fixnum)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => :boolean
  (let ((eff-win (if (fx> swa-window 0) swa-window kv-cap))
        (n-blks  (fxquotient (fx+ seq-len 31) 32)))
    (and (fx= batch 1)
         (fx= is-tree 0)
         (fx> head-dim 0)
         (fx<= head-dim 512)
         (fx= (fxmodulo head-dim 32) 0)
         (fx> h-kv 0)
         (fx> h-q 0)
         (fx= (fxmodulo h-q h-kv) 0)
         (fx> seq-len 0)
         (fx<= seq-len eff-win)
         (fx= emuu-kv-write-epoch bounds-epoch)
         (fx= emuu-kv-compaction-epoch bounds-compaction-epoch)
         (fx= indexed-n-kv seq-len)
         (fx> n-blks (fx+ sink-blks local-blks)))))

(defstruct device-gqa-super32-driver
  (prog
   (p-env-build     : :fixnum)
   (p-ref-attn      : :fixnum)
   (p-ann-attn      : :fixnum)
   (p-env-strided   : :fixnum)
   (p-ref-strided   : :fixnum)
   (p-ann-strided   : :fixnum)
   (p-f16-env       : :fixnum)
   (p-f16-d128      : :fixnum)
   (p-f16-d256      : :fixnum)
   (p-f16-d512      : :fixnum)
   (p-f16-generic   : :fixnum)
   (stats-buf-id    : :fixnum)
   (stats-u32       : :u32vector)
   (zero-u32        : :u32vector)
   (bounds-epoch            : :fixnum)
   (bounds-compaction-epoch : :fixnum)
   (indexed-n-kv            : :fixnum)
   (indexed-h-kv            : :fixnum)
   (indexed-head-dim        : :fixnum)
   (indexed-kv-cap          : :fixnum)
   (full-rebuilds           : :fixnum)
   (incremental-rebuilds    : :fixnum)
   (blocks-rebuilt          : :fixnum)
   (annihilated-waves       : :fixnum)
   (stale-fallback-waves    : :fixnum)
   (total-blocks-skipped    : :fixnum)
   (total-blocks-eval       : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#device-gqa-super32-driver)

;; Select the native FP16 GGUF Super32 PSO + threadgroup width matching
;; `mg_gqa_attn_d128/256/512_b` (256t) or `mg_gqa_attn_b` (128t).
(def (device-gqa-super32-f16-pso (drv : device-gqa-super32-driver) (head-dim : :fixnum))
  (using (d drv :- device-gqa-super32-driver)
    (case head-dim
      ((128) (values d.p-f16-d128 256))
      ((256) (values d.p-f16-d256 256))
      ((512) (values d.p-f16-d512 256))
      (else  (values d.p-f16-generic 128)))))

(def (device-gqa-super32-create! prog) => device-gqa-super32-driver
  (let* ((msl     (emit-gqa-super-affine-annihilation-msl))
         (rc      (gpu-prog-load-library! prog +gqa-super32-lib-slot+ msl 0))
         (msl-f16 (emit-gqa-super32-f16-gguf-msl))
         ;; Compile FP16 GGUF Super32 library with `fast-math = 1` to match
         ;; slot 1 (`mg_gqa_attn_d128/256/512_b` / `mg_gqa_attn_b`) bit-for-bit.
         (rc-f16  (gpu-prog-load-library! prog +gqa-super32-f16-lib-slot+ msl-f16 1)))
    (when (or (< rc 0) (< rc-f16 0))
      (error "device-gqa-super32-create!: failed to compile GQA Super32 libraries" rc rc-f16))
    (let ((p-env   (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_super_envelope_build" -1 0 0 0 0))
          (p-ref   (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_ref_full_attn" -1 0 0 0 0))
          (p-ann   (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_super_annihilation_attn" -1 0 0 0 0))
          (p-envs  (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_super_envelope_strided_range" -1 0 0 0 0))
          (p-refs  (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_ref_full_attn_strided" -1 0 0 0 0))
          (p-anns  (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_super_annihilation_attn_strided" -1 0 0 0 0))
          (p-fenv  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super32_f16_env_range" -1 0 0 0 0))
          (p-f128  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super32_f16_d128" -1 0 0 0 0))
          (p-f256  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super32_f16_d256" -1 0 0 0 0))
          (p-f512  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super32_f16_d512" -1 0 0 0 0))
          (p-fgen  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super32_f16_generic" -1 0 0 0 0))
          (st-b    (gpu-prog-alloc-raw-buf! prog 16 0)))
      (when (or (< p-env 0) (< p-ref 0) (< p-ann 0)
                (< p-envs 0) (< p-refs 0) (< p-anns 0)
                (< p-fenv 0) (< p-f128 0) (< p-f256 0) (< p-f512 0) (< p-fgen 0)
                (< st-b 0))
        (error "device-gqa-super32-create!: failed to resolve GQA Super32 PSOs"
               p-env p-ref p-ann p-envs p-refs p-anns
               p-fenv p-f128 p-f256 p-f512 p-fgen st-b))
      (make-device-gqa-super32-driver
        prog p-env p-ref p-ann p-envs p-refs p-anns
        p-fenv p-f128 p-f256 p-f512 p-fgen st-b
        (make-u32vector 4 0) (make-u32vector 4 0)
        0 0 0 0 0 0
        0 0 0 0 0 0 0))))

;; Idempotent GPU resource teardown for a GQA Super32 driver (frees owned
;; device-side stats buffer and resets epoch/index state).
(def (device-gqa-super32-free! (drv : device-gqa-super32-driver)) => :void
  (using (d drv :- device-gqa-super32-driver)
    (when (and (fx>= d.stats-buf-id 0) (gpu-program-dev d.prog))
      (gpu-prog-free-buf! d.prog d.stats-buf-id))
    (set! d.stats-buf-id -1)
    (set! d.bounds-epoch 0)
    (set! d.bounds-compaction-epoch 0)
    (set! d.indexed-n-kv 0)
    (set! d.indexed-h-kv 0)
    (set! d.indexed-head-dim 0)
    (set! d.indexed-kv-cap 0)
    (void)))

(def (%gqa-super32-pack-imms h-q h-kv n-kv head-dim n-blocks scale-u32 cutoff-u32
                             kv-cap env-cap-blocks start-blk sink-blks local-blks)
  (let* ((pack (fxior (fxarithmetic-shift-left (fxand sink-blks #xFFFF) 16)
                      (fxand local-blks #xFFFF)))
         (meta (u32s->u8v-le (list (bitwise-and kv-cap #xFFFFFFFF)
                                   (bitwise-and env-cap-blocks #xFFFFFFFF)
                                   (bitwise-and start-blk #xFFFFFFFF)
                                   (bitwise-and pack #xFFFFFFFF)))))
    `((7  ,(%u32-le h-q))
      (8  ,(%u32-le h-kv))
      (9  ,(%u32-le n-kv))
      (10 ,(%u32-le head-dim))
      (11 ,(%u32-le n-blocks))
      (12 ,(%u32-le scale-u32))
      (13 ,(%u32-le cutoff-u32))
      (14 ,meta))))

(def (%gqa-super32-bufs q-bid k-bid v-bid kmin-bid kmax-bid o-bid stats-bid)
  `((0 ,(%h-dev q-bid))
    (1 ,(%h-dev k-bid))
    (2 ,(%h-dev v-bid))
    (3 ,(%h-dev kmin-bid))
    (4 ,(%h-dev kmax-bid))
    (5 ,(%h-dev o-bid))
    (6 ,(%h-dev stats-bid))))

(def (%gqa-effective-kv-cap (kv-cap : :fixnum) (n-kv : :fixnum)) => :fixnum
  (if (fx> kv-cap 0) kv-cap n-kv))

;; Full `[0 .. n-blocks)` Super32 `[K_min, K_max]` envelope rebuild on GPU;
;; stamps BOTH `bounds-epoch` and `bounds-compaction-epoch`.
(def (device-gqa-super32-rebuild-envelopes!
       (drv : device-gqa-super32-driver)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (o-bid : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (n-kv : :fixnum) (head-dim : :fixnum)
       kv-cap: (kv-cap-in : :fixnum := 0)
       scale: (scale : :flonum := (/ 1.0 (sqrt (exact->inexact head-dim))))
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => :boolean
  (using (d drv :- device-gqa-super32-driver)
    (let* ((eff-cap  (%gqa-effective-kv-cap kv-cap-in n-kv))
           (n-blocks (fxquotient (fx+ n-kv 31) 32))
           (cap-blks (fxquotient (fx+ eff-cap 31) 32))
           (cur-ep   (gpu-prog-emuu-kv-write-epoch d.prog))
           (cur-cep  (gpu-prog-emuu-kv-compaction-epoch d.prog))
           (tape     (make-u8vector +dev-disp-bytes+ 0))
           (bufs     (%gqa-super32-bufs q-bid k-bid v-bid kmin-bid kmax-bid o-bid d.stats-buf-id))
           (imms     (%gqa-super32-pack-imms
                       h-q h-kv n-kv head-dim n-blocks
                       (f32->u32-bits scale) (f32->u32-bits cutoff)
                       eff-cap cap-blks 0 sink-blks local-blks)))
      (if (or (fx<= n-blocks 0) (fx> n-kv eff-cap) (fx<= h-kv 0) (fx<= head-dim 0) (fx> head-dim 128))
        #f
        (begin
          (%pack-tg! tape 0 d.p-env-strided n-blocks h-kv 128 bufs imms)
          (let ((ok? (%submit-and-wait! d.prog tape 1)))
            (when ok?
              (set! d.bounds-epoch cur-ep)
              (set! d.bounds-compaction-epoch cur-cep)
              (set! d.indexed-n-kv n-kv)
              (set! d.indexed-h-kv h-kv)
              (set! d.indexed-head-dim head-dim)
              (set! d.indexed-kv-cap eff-cap)
              (set! d.full-rebuilds (fx+ d.full-rebuilds 1))
              (set! d.blocks-rebuilt (fx+ d.blocks-rebuilt (fx* n-blocks h-kv))))
            ok?))))))

;; Incremental O(1) tail-block Super32 envelope update covering
;; `[floor(indexed-n-kv / 32) .. ceil(n-kv / 32))`.
;; Strictly fail-closed: returns `#f` (without advancing `bounds-epoch`) if
;; compaction/reset/rewind/shape-change occurred (Lean 4 Theorems 31 & 32).
(def (device-gqa-super32-update-tail-envelopes!
       (drv : device-gqa-super32-driver)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (o-bid : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (n-kv : :fixnum) (head-dim : :fixnum)
       kv-cap: (kv-cap-in : :fixnum := 0)
       scale: (scale : :flonum := (/ 1.0 (sqrt (exact->inexact head-dim))))
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => :boolean
  (using (d drv :- device-gqa-super32-driver)
    (let* ((eff-cap  (%gqa-effective-kv-cap kv-cap-in n-kv))
           (cur-ep   (gpu-prog-emuu-kv-write-epoch d.prog))
           (cur-cep  (gpu-prog-emuu-kv-compaction-epoch d.prog)))
      (if (not (device-gqa-super32-incremental-admit?
                 d.bounds-compaction-epoch cur-cep d.bounds-epoch
                 d.indexed-n-kv n-kv
                 d.indexed-h-kv h-kv
                 d.indexed-head-dim head-dim
                 d.indexed-kv-cap eff-cap))
        #f
        (let* ((n-blocks  (fxquotient (fx+ n-kv 31) 32))
               (cap-blks  (fxquotient (fx+ eff-cap 31) 32))
               (start-blk (fxarithmetic-shift-right d.indexed-n-kv 5))
               (dirty-cnt (fx- n-blocks start-blk)))
          (if (fx<= dirty-cnt 0)
            (begin
              (set! d.bounds-epoch cur-ep)
              (set! d.indexed-n-kv n-kv)
              #t)
            (let* ((tape (make-u8vector +dev-disp-bytes+ 0))
                   (bufs (%gqa-super32-bufs q-bid k-bid v-bid kmin-bid kmax-bid o-bid d.stats-buf-id))
                   (imms (%gqa-super32-pack-imms
                           h-q h-kv n-kv head-dim n-blocks
                           (f32->u32-bits scale) (f32->u32-bits cutoff)
                           eff-cap cap-blks start-blk sink-blks local-blks)))
              (%pack-tg! tape 0 d.p-env-strided dirty-cnt h-kv 128 bufs imms)
              (let ((ok? (%submit-and-wait! d.prog tape 1)))
                (when ok?
                  (set! d.bounds-epoch cur-ep)
                  (set! d.indexed-n-kv n-kv)
                  (set! d.incremental-rebuilds (fx+ d.incremental-rebuilds 1))
                  (set! d.blocks-rebuilt (fx+ d.blocks-rebuilt (fx* dirty-cnt h-kv))))
                ok?))))))))

;; Automatic Super32 envelope synchronizer: uses O(1) incremental tail-block update
;; when monotonic append is proven safe, else forces a full `[0 .. n-blocks)` rebuild.
;; Returns `(values kind ok?)` where `kind` is `'fresh`, `'incremental`, or `'full`.
(def (device-gqa-super32-sync-envelopes!
       (drv : device-gqa-super32-driver)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (o-bid : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (n-kv : :fixnum) (head-dim : :fixnum)
       kv-cap: (kv-cap-in : :fixnum := 0)
       scale: (scale : :flonum := (/ 1.0 (sqrt (exact->inexact head-dim))))
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2))
  (using (d drv :- device-gqa-super32-driver)
    (let* ((eff-cap (%gqa-effective-kv-cap kv-cap-in n-kv))
           (cur-ep  (gpu-prog-emuu-kv-write-epoch d.prog))
           (cur-cep (gpu-prog-emuu-kv-compaction-epoch d.prog)))
      (cond
        ((and (fx= d.bounds-epoch cur-ep)
              (fx= d.bounds-compaction-epoch cur-cep)
              (fx= d.indexed-n-kv n-kv)
              (fx= d.indexed-h-kv h-kv)
              (fx= d.indexed-head-dim head-dim)
              (fx= d.indexed-kv-cap eff-cap))
         (values 'fresh #t))
        ((device-gqa-super32-incremental-admit?
           d.bounds-compaction-epoch cur-cep d.bounds-epoch
           d.indexed-n-kv n-kv
           d.indexed-h-kv h-kv
           d.indexed-head-dim head-dim
           d.indexed-kv-cap eff-cap)
         (values 'incremental
                 (device-gqa-super32-update-tail-envelopes!
                   drv q-bid k-bid v-bid kmin-bid kmax-bid o-bid
                   h-q h-kv n-kv head-dim
                   kv-cap: eff-cap scale: scale cutoff: cutoff
                   sink-blocks: sink-blks local-blocks: local-blks)))
        (else
         (values 'full
                 (device-gqa-super32-rebuild-envelopes!
                   drv q-bid k-bid v-bid kmin-bid kmax-bid o-bid
                   h-q h-kv n-kv head-dim
                   kv-cap: eff-cap scale: scale cutoff: cutoff
                   sink-blocks: sink-blks local-blocks: local-blks)))))))

;; Execute GQA attention with strict `emuu-kv-write-epoch` + `emuu-kv-compaction-epoch`
;; freshness enforcement. When `auto-rebuild?: #t`, automatically selects O(1)
;; incremental tail update on monotonic append or full rebuild on compaction.
(def (device-gqa-super32-exec!
       (drv : device-gqa-super32-driver)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (o-bid : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (n-kv : :fixnum) (head-dim : :fixnum)
       kv-cap: (kv-cap-in : :fixnum := 0)
       scale: (scale : :flonum := (/ 1.0 (sqrt (exact->inexact head-dim))))
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       cumulative-cutoff?: (cum-cut? : :boolean := #f)
       value-margin: (val-margin : :flonum := +default-super32-value-margin-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)
       auto-rebuild?: (auto-rebuild? : :boolean := #f)
       force-reference?: (force-ref? : :boolean := #f))
  (using (d drv :- device-gqa-super32-driver)
    (let* ((eff-cap  (%gqa-effective-kv-cap kv-cap-in n-kv))
           (eff-cut  (if cum-cut?
                       (flmax cutoff
                              (super32-cumulative-cutoff n-kv
                                                         base: +default-super32-cutoff-f32+
                                                         value-margin: val-margin))
                       cutoff))
           (n-blocks (fxquotient (fx+ n-kv 31) 32))
           (cap-blks (fxquotient (fx+ eff-cap 31) 32))
           (cur-ep   (gpu-prog-emuu-kv-write-epoch d.prog))
           (cur-cep  (gpu-prog-emuu-kv-compaction-epoch d.prog)))
      (when (and auto-rebuild?
                 (not force-ref?)
                 (or (not (fx= d.bounds-epoch cur-ep))
                     (not (fx= d.bounds-compaction-epoch cur-cep))
                     (not (fx= d.indexed-n-kv n-kv))
                     (not (fx= d.indexed-kv-cap eff-cap))))
        (device-gqa-super32-sync-envelopes!
          drv q-bid k-bid v-bid kmin-bid kmax-bid o-bid
          h-q h-kv n-kv head-dim
          kv-cap: eff-cap scale: scale cutoff: eff-cut
          sink-blocks: sink-blks local-blocks: local-blks))
      (let* ((use-ann? (and (not force-ref?)
                            (fx= d.indexed-n-kv n-kv)
                            (fx= d.indexed-kv-cap eff-cap)
                            (device-gqa-super32-admit?
                              cur-ep d.bounds-epoch h-q h-kv head-dim n-blocks
                              emuu-kv-compaction-epoch: cur-cep
                              bounds-compaction-epoch: d.bounds-compaction-epoch)))
             (pso      (if use-ann? d.p-ann-strided d.p-ref-strided))
             (tape     (make-u8vector +dev-disp-bytes+ 0))
             (bufs     (%gqa-super32-bufs q-bid k-bid v-bid kmin-bid kmax-bid o-bid d.stats-buf-id))
             (imms     (%gqa-super32-pack-imms
                         h-q h-kv n-kv head-dim n-blocks
                         (f32->u32-bits scale) (f32->u32-bits eff-cut)
                         eff-cap cap-blks 0 sink-blks local-blks)))
        (gpu-prog-write-u32! d.prog d.stats-buf-id 0 d.zero-u32 4)
        (%pack-tg! tape 0 pso h-q 1 128 bufs imms)
        (let ((ok? (%submit-and-wait! d.prog tape 1)))
          (if (not ok?)
            (values (if use-ann? 'super32-annihilation 'full-reference-fallback) 0 0 #f)
            (begin
              (gpu-prog-read-u32! d.prog d.stats-buf-id 0 d.stats-u32 2)
              (let ((sk (u32vector-ref d.stats-u32 0))
                    (ev (u32vector-ref d.stats-u32 1)))
                (if use-ann?
                  (set! d.annihilated-waves (fx+ d.annihilated-waves 1))
                  (set! d.stale-fallback-waves (fx+ d.stale-fallback-waves 1)))
                (set! d.total-blocks-skipped (fx+ d.total-blocks-skipped sk))
                (set! d.total-blocks-eval (fx+ d.total-blocks-eval ev))
                (values (if use-ann? 'super32-annihilation 'full-reference-fallback)
                        sk ev #t)))))))))

(def (device-gqa-super32-stats (drv : device-gqa-super32-driver)) => :list
  (using (d drv :- device-gqa-super32-driver)
    (let ((cur-ep  (gpu-prog-emuu-kv-write-epoch d.prog))
          (cur-cep (gpu-prog-emuu-kv-compaction-epoch d.prog)))
      `((emuu-kv-write-epoch          . ,cur-ep)
        (bounds-epoch            . ,d.bounds-epoch)
        (emuu-kv-compaction-epoch     . ,cur-cep)
        (bounds-compaction-epoch . ,d.bounds-compaction-epoch)
        (indexed-n-kv            . ,d.indexed-n-kv)
        (indexed-kv-cap          . ,d.indexed-kv-cap)
        (bounds-fresh?           . ,(and (fx= d.bounds-epoch cur-ep)
                                         (fx= d.bounds-compaction-epoch cur-cep)))
        (full-rebuilds           . ,d.full-rebuilds)
        (incremental-rebuilds    . ,d.incremental-rebuilds)
        (blocks-rebuilt          . ,d.blocks-rebuilt)
        (annihilated-waves       . ,d.annihilated-waves)
        (stale-fallback-waves    . ,d.stale-fallback-waves)
        (total-blocks-skipped    . ,d.total-blocks-skipped)
        (total-blocks-eval       . ,d.total-blocks-eval)))))

;; ============================================================================
;; 3. Unified Coalesced-Wave + Chunked CPS FFN + Incremental Super32 Plan Gate
;; ============================================================================

;; Jointly evaluates MIMO continuous-batching admissibility (`mimo-coalesce-plan-admissible?`),
;; hardware-parametric Chunked CPS FFN occupancy/SRAM safety (`device-cps-ffn-admit?`),
;; and GQA Super32 epoch + incremental tail-update eligibility for a live wave.
(def (device-wave-cps-super32-admit-plan
       (cps-drv : device-cps-ffn-driver)
       (s32-drv : device-gqa-super32-driver)
       (streams : :fixnum)
       (prefix-len : :fixnum)
       (max-lane-need : :fixnum)
       (min-kv-cap : :fixnum)
       (hidden-dim : :fixnum)
       (ffn-dim : :fixnum)
       (layers : :fixnum)
       (h-q : :fixnum)
       (h-kv : :fixnum)
       (n-kv : :fixnum)
       (head-dim : :fixnum)
       has-recurrent?: (has-rec? : :boolean := #f)
       gdn-banked?: (gdn-banked? : :boolean := #f)
       kv-cap: (kv-cap-in : :fixnum := 0)) => :list
  (using ((c cps-drv :- device-cps-ffn-driver)
          (s s32-drv :- device-gqa-super32-driver))
    (let* ((eff-cap  (%gqa-effective-kv-cap kv-cap-in n-kv))
           (n-blocks (fxquotient (fx+ n-kv 31) 32))
           (cur-ep   (gpu-prog-emuu-kv-write-epoch s.prog))
           (cur-cep  (gpu-prog-emuu-kv-compaction-epoch s.prog))
           (mimo-ok? (mimo-coalesce-plan-admissible?
                       has-rec? streams prefix-len max-lane-need min-kv-cap
                       gdn-banked?: gdn-banked?))
           (cps-ok?  (device-cps-ffn-admit?
                       streams hidden-dim ffn-dim c.chunk-f layers
                       h-cap: c.h-cap gpu-cores: c.gpu-cores
                       k-res: c.k-res sram-budget: c.sram-budget))
           (s32-ok?  (and (fx= s.indexed-n-kv n-kv)
                          (fx= s.indexed-kv-cap eff-cap)
                          (device-gqa-super32-admit?
                            cur-ep s.bounds-epoch h-q h-kv head-dim n-blocks
                            emuu-kv-compaction-epoch: cur-cep
                            bounds-compaction-epoch: s.bounds-compaction-epoch)))
           (inc-ok?  (device-gqa-super32-incremental-admit?
                       s.bounds-compaction-epoch cur-cep s.bounds-epoch
                       s.indexed-n-kv n-kv
                       s.indexed-h-kv h-kv
                       s.indexed-head-dim head-dim
                       s.indexed-kv-cap eff-cap)))
      `((mimo-admitted?               . ,mimo-ok?)
        (cps-ffn-admitted?            . ,cps-ok?)
        (super32-fresh-admitted?      . ,s32-ok?)
        (super32-incremental-allowed? . ,inc-ok?)
        (recommended-envelope-action  . ,(cond (s32-ok? 'none)
                                               (inc-ok? 'incremental-tail)
                                               (else    'full-rebuild)))))))
