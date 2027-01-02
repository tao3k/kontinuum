;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fused Dim-1 × Dim-3 Sparse-MIMO KV-Shared Stage-2 + `strict_fs` Exact MIMO
;;; Split-K Fallback Single-CB Rewriter (`runtime/wavefront/mimo-sparse-topm-driver.ss`).
;;;
;;; Grounded in Lean 4: `SparseMimoStageTwoAndMconeSafety.lean`
;;; (`13` theorems + `[RED-NEG-SM-1..6]`, `0 sorry`, `0 axiom`):
;;;   - Delegates GPU envelope tracking, Stage-1 shift-invariant `'prob-sum`
;;;     routing, sublinear Top-M adaptation, and water-filling strictly to
;;;     `super-topm-bank` (SSOT, zero duplicated envelope logic).
;;;   - Dispatches `kont_gqa_mimo_sparse_f16_d{128,256,512}` (deduplicated
;;;     union-block cooperative SRAM streaming across `[b_lo..b_hi]`, falling
;;;     back fail-closed to exact double-tile MIMO Split-K on `strict_fs`
;;;     sentinel `0` or `cb_mode`) + unified `kont_gqa_mimo_f16_reduce` in the
;;;     SAME Command Buffer (`P == 1` writes directly to `out`).
;;;   - Shares ONE `<= 8.04 MiB` Split-K scratch pair across ALL Global FP16
;;;     layers combined (`< 0.2%` of the 5 GiB Residency ceiling).
;;;   - Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO new CLI flags or env vars.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-topm-ast
                 emit-gqa-super-topm-f16-msl)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "device-cps-annihilation-driver.ss"
        "super-topm-rewriter.ss"
        "mimo-flash-rewriter.ss")

(export
  +mimo-sparse-default-tau-slope+
  +mimo-sparse-default-tau-cap+
  +mimo-sparse-default-tau-step+
  (struct-out mimo-sparse-topm-bank)
  mimo-sparse-topm-select-splits
  mimo-sparse-topm-adaptive-tau
  mimo-sparse-topm-bank-discover!
  mimo-sparse-topm-bank-free!
  mimo-sparse-topm-bank-set-track!
  mimo-sparse-topm-bank-set-tau!
  mimo-sparse-topm-bank-configure-adaptive-tau!
  mimo-sparse-topm-bank-set-ucb-beta!
  mimo-sparse-topm-bank-set-fixed-splits!
  mimo-sparse-topm-bank-configure-auto!
  mimo-sparse-topm-rebalance-waterfill!
  mimo-sparse-topm-bank-reset-stats!
  mimo-sparse-topm-bank-prepare-wave!
  mimo-sparse-topm-bank-install-rewriter!
  mimo-sparse-topm-bank-restore-rewriter!
  with-mimo-sparse-topm-rewriter
  mimo-sparse-topm-bank-stats
  MimoSparseTopmAttentionBank.)

(def +mimo-sparse-default-tau-slope+ 0.25)
(def +mimo-sparse-default-tau-cap+   1.85)
(def +mimo-sparse-default-tau-step+  0.05)
(def +mimo-sparse-ref-log2-ratio+    3.0)   ;; `log2(8)` = 8x compression reference

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

;; Length-calibrated adaptive `tau_eff(N_blocks, top_m)` grounded in Lean 4
;; `AdaptiveTauMconeAndSpeculativeSafety.lean` (`adaptiveTauMilli_*`, `[RED-NEG-AT-1]`):
;;   - Monotone in `N_blocks / top_m` beyond reference compression `8x`.
;;   - Quantized onto `+mimo-sparse-default-tau-step+` (`0.05`) to prevent tape thrash.
;;   - Strictly capped at `eff-cap < 2.0` whenever `base-tau < eff-cap` so `strict_fs`
;;     NEVER disables itself on degenerate zero-mass uniform attention layers!
(def (mimo-sparse-topm-adaptive-tau
       (base-tau  : :flonum)
       (tau-cap   : :flonum)
       (tau-slope : :flonum)
       (n-blocks  : :fixnum)
       (top-m     : :fixnum)) => :flonum
  (let ((safe-cap (flmin 1.95 (flmax 0.0 tau-cap))))
    (if (or (fl>= base-tau safe-cap)
            (fl<= tau-slope 0.0)
            (fx<= n-blocks 0)
            (fx<= top-m 0))
      base-tau
      (let ((ratio (fl/ (exact->inexact n-blocks) (exact->inexact top-m))))
        (if (fl<= ratio 8.0)
          base-tau
          (let* ((lg2   (fl/ (fllog ratio) (fllog 2.0)))
                 (exc   (flmax 0.0 (fl- lg2 +mimo-sparse-ref-log2-ratio+)))
                 (raw-d (fl* tau-slope exc))
                 (step  +mimo-sparse-default-tau-step+)
                 (q-d   (fl* (flfloor (fl/ raw-d step)) step)))
            (flmin safe-cap (flmax base-tau (fl+ base-tau q-d)))))))))

(def (%ceil-pow2-cap (x : :fixnum) (cap : :fixnum)) => :fixnum
  (let* ((c (fxmin 16 (fxmax 1 cap)))
         (p (cond ((fx<= x 1) 1) ((fx<= x 2) 2) ((fx<= x 4) 4) ((fx<= x 8) 8) (else 16))))
    (cond ((fx<= p c) p) ((fx<= 8 c) 8) ((fx<= 4 c) 4) ((fx<= 2 c) 2) (else 1))))

(def (%floor-pow2-cap (x : :fixnum) (cap : :fixnum)) => :fixnum
  (let* ((c (fxmin 16 (fxmax 1 cap)))
         (m (fxmin x c)))
    (cond ((fx>= m 16) 16) ((fx>= m 8) 8) ((fx>= m 4) 4) ((fx>= m 2) 2) (else 1))))

(def (%active-gpu-cores) => :fixnum
  (let ((c (:- (.@ (active-accelerator-profile) compute-units) :fixnum)))
    (if (fx> c 0) c 1)))

(def (%bank-base-tgs (base : super-topm-bank) (batch : :fixnum)) => :fixnum
  (let ((layers (super-topm-bank-layers base)))
    (if (fx<= (vector-length layers) 0)
      16
      (using (s (vector-ref layers 0) :- super-topm-layer-slot)
        (let* ((b-cls (dyadic-batch-class (fxmax 1 (fxmin +uwc-max-hardware-batch+ batch))))
               (gsize (fxmax 1 (fxquotient s.h-q (fxmax 1 s.h-kv))))
               (qptg  (fxmax 1 (mimo-flash-q-per-tg s.head-dim)))
               (ngrp  (%ceil-div (fx* gsize b-cls) qptg)))
          (fxmax 1 (fx* s.h-kv ngrp)))))))

(def (%bank-max-top-m (base : super-topm-bank)) => :fixnum
  (let* ((layers (super-topm-bank-layers base))
         (nl     (vector-length layers)))
    (let lp ((i 0) (mx 16))
      (if (fx>= i nl)
        mx
        (lp (fx+ i 1)
            (fxmax mx (super-topm-layer-slot-top-m
                        (:- (vector-ref layers i) super-topm-layer-slot))))))))

;; Hardware-parametric & sparse-aware Split-K slab count `P ∈ {1, 2, 4, 8, 16}`
;; grounded in Lean 4 `CrossOpSuperstageAndSparseSplitKSafety.lean`
;; (`cs_sparse_splits_pow2_and_bounded`, `cs_sparse_splits_dyadic_class_invariant`,
;;  `[RED-NEG-CS-6]`): saturates `4 * gpu-cores` resident TGs with ZERO hardcoded
;; core counts, stays invariant across dyadic batch classes, and caps sparse union
;; splits at `eff-blks / 4` (`top-m = 16 -> P <= 4`, `top-m = 32 -> P <= 8`) while
;; preserving full `n-blks / 2` Split-K under `'dense-exact`.
(def (mimo-sparse-topm-select-splits
       (seq-len    : :fixnum)
       (max-splits : :fixnum)
       gpu-cores:  (gpu-cores : :fixnum  := 0)
       base-tgs:   (base-tgs  : :fixnum  := 16)
       sparse?:    (sparse?   : :boolean := #f)
       top-m:      (top-m     : :fixnum  := 16)) => :fixnum
  (let* ((cap-p    (fxmax 1 (fxmin +mimo-flash-max-splits+ max-splits)))
         (cores    (if (fx> gpu-cores 0) gpu-cores (%active-gpu-cores)))
         (n-blks   (fxquotient (fx+ (fxmax 0 seq-len) 31) 32))
         (work-cap (if sparse?
                     (fxmax 1 (fxquotient (fxmin n-blks (fxmax 16 top-m)) 4))
                     (fxmax 1 (fxquotient n-blks 2))))
         (target   (fxmax 1 (fx* 4 cores)))
         (bt       (fxmax 1 base-tgs))
         (occ-need (%ceil-div target bt))
         (occ-p    (%ceil-pow2-cap occ-need cap-p)))
    (%floor-pow2-cap work-cap occ-p)))

(defstruct mimo-sparse-topm-bank
  ((base             : super-topm-bank)
   (p-sp-d128        : :fixnum)
   (p-sp-d256        : :fixnum)
   (p-sp-d512        : :fixnum)
   (p-reduce         : :fixnum)
   (part-o-bid       : :fixnum)
   (part-ml-bid      : :fixnum)
   (max-splits       : :fixnum)
   (fixed-splits     : :fixnum)
   (active-splits    : :fixnum)
   (scratch-bytes    : :fixnum)
   (adaptive-tau?    : :boolean)
   (base-tau-l1      : :flonum)
   (tau-slope        : :flonum)
   (tau-cap          : :flonum)
   (waterfill-shifts : :fixnum)
   (rollback-syncs   : :fixnum)
   (active-run-lm?   : :boolean)
   (freed?           : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-sparse-topm-bank)

(def (%resolve-mimo-sparse-psos! prog)
  ;; Shares unified slot `+gqa-super32-f16-lib-slot+` (4) with Super-TopM & MIMO Flash.
  (let* ((msl (emit-gqa-super-topm-f16-msl))
         (rc  (gpu-prog-load-library! prog +gqa-super32-f16-lib-slot+ msl 1)))
    (when (< rc 0)
      (error "mimo-sparse-topm-bank: failed to compile unified FP16 Metal library" rc))
    (let ((p128 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_sparse_f16_d128" -1 0 0 0 0))
          (p256 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_sparse_f16_d256" -1 0 0 0 0))
          (p512 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_sparse_f16_d512" -1 0 0 0 0))
          (pred (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_f16_reduce" -1 0 0 0 0)))
      (when (or (< p128 0) (< p256 0) (< p512 0) (< pred 0))
        (error "mimo-sparse-topm-bank: failed to resolve Sparse-MIMO PSOs" p128 p256 p512 pred))
      (values p128 p256 p512 pred))))

(def (%sparse-mimo-pso-for-dim (b : mimo-sparse-topm-bank) (d : :fixnum)) => :fixnum
  (case d
    ((128) (mimo-sparse-topm-bank-p-sp-d128 b))
    ((256) (mimo-sparse-topm-bank-p-sp-d256 b))
    ((512) (mimo-sparse-topm-bank-p-sp-d512 b))
    (else  -1)))

(def (mimo-sparse-topm-bank-discover!
       prog
       default-top-m: (default-top-m : :fixnum  := 16)
       max-top-m:     (max-top-m     : :fixnum  := +super-topm-default-max-m+)
       routing-track: (routing-track : :symbol  := 'star-causal-routed-top-m)
       ucb-beta:      (ucb-beta      : :flonum  := 0.15)
       tau-l1:        (tau-l1        : :flonum  := 1.20)
       adaptive-tau?: (adaptive-tau? : :boolean := #t)
       tau-slope:     (tau-slope     : :flonum  := +mimo-sparse-default-tau-slope+)
       tau-cap:       (tau-cap       : :flonum  := +mimo-sparse-default-tau-cap+)
       sink-blocks:   (sink-blks     : :fixnum  := 2)
       local-blocks:  (local-blks    : :fixnum  := 2)
       max-splits:    (max-splits    : :fixnum  := +mimo-flash-max-splits+)
       fixed-splits:  (fixed-splits  : :fixnum  := 0)) => mimo-sparse-topm-bank
  (let* ((base (super-topm-bank-discover!
                 prog
                 default-top-m: default-top-m
                 max-top-m:     max-top-m
                 routing-track: routing-track
                 ucb-beta:      ucb-beta
                 tau-l1:        tau-l1
                 sink-blocks:   sink-blks
                 local-blocks:  local-blks)))
    (let-values (((p128 p256 p512 pred) (%resolve-mimo-sparse-psos! prog)))
      (let* ((layers (super-topm-bank-layers base))
             (nl     (vector-length layers))
             (eff-mp (fxmax 1 (fxmin +mimo-flash-max-splits+ max-splits)))
             (max-hq 1)
             (max-d  128))
        (do ((i 0 (fx+ i 1))) ((fx>= i nl))
          (using (s (vector-ref layers i) :- super-topm-layer-slot)
            (set! max-hq (fxmax max-hq s.h-q))
            (set! max-d  (fxmax max-d s.head-dim))))
        (let* ((po-bytes  (fx* +super-topm-max-batch+ max-hq eff-mp max-d 4))
               (pml-bytes (fx* +super-topm-max-batch+ max-hq eff-mp 8))
               (po-bid    (gpu-prog-alloc-raw-buf! prog (fxmax 256 po-bytes) 0))
               (pml-bid   (gpu-prog-alloc-raw-buf! prog (fxmax 256 pml-bytes) 0)))
          (when (or (< po-bid 0) (< pml-bid 0))
            (super-topm-bank-free! base)
            (error "mimo-sparse-topm-bank-discover!: failed to allocate Split-K scratch"
                   po-bid pml-bid))
          (make-mimo-sparse-topm-bank
            base p128 p256 p512 pred
            po-bid pml-bid eff-mp
            (fxmax 0 (fxmin eff-mp fixed-splits))
            1 (fx+ po-bytes pml-bytes)
            adaptive-tau? tau-l1
            (flmax 0.0 tau-slope)
            (flmin 1.95 (flmax 0.0 tau-cap))
            0 0 #t #f))))))

(def (mimo-sparse-topm-bank-free! (bank : mimo-sparse-topm-bank)) => :void
  (using (b bank :- mimo-sparse-topm-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (let ((prog (super-topm-bank-prog b.base)))
        (when (fx>= b.part-o-bid 0)  (gpu-prog-free-buf! prog b.part-o-bid))
        (when (fx>= b.part-ml-bid 0) (gpu-prog-free-buf! prog b.part-ml-bid)))
      (super-topm-bank-free! b.base)))
  (void))

(def (mimo-sparse-topm-bank-set-track! (bank : mimo-sparse-topm-bank) (track : :symbol)) => :void
  (super-topm-bank-set-track! (mimo-sparse-topm-bank-base bank) track))

(def (%mean-layer-top-m (base : super-topm-bank)) => :fixnum
  (let* ((layers (super-topm-bank-layers base))
         (nl     (vector-length layers)))
    (if (fx<= nl 0)
      (fxmax 1 (super-topm-bank-base-top-m base))
      (let ((tot 0))
        (do ((i 0 (fx+ i 1))) ((fx>= i nl))
          (set! tot (fx+ tot (super-topm-layer-slot-top-m
                               (:- (vector-ref layers i) super-topm-layer-slot)))))
        (fxmax 1 (fxquotient tot nl))))))

(def (%sync-adaptive-tau!
       (bank : mimo-sparse-topm-bank)
       (seq-len : :fixnum)
       (batch   : :fixnum)
       tenc-opt) => :flonum
  (using (b bank :- mimo-sparse-topm-bank)
    (let* ((base   b.base)
           (pos0   (fxmax 0 (fx- seq-len (fxmax 1 batch))))
           (r-blks (if (fx> batch 1)
                     (fxarithmetic-shift-right pos0 5)
                     (fxquotient (fx+ (fxmax 1 seq-len) 31) 32)))
           (eff-m  (%mean-layer-top-m base))
           (want   (if b.adaptive-tau?
                     (mimo-sparse-topm-adaptive-tau
                       b.base-tau-l1 b.tau-cap b.tau-slope r-blks eff-m)
                     b.base-tau-l1)))
      (unless (fl= (super-topm-bank-tau-l1 base) want)
        (super-topm-bank-set-tau! base want)
        (when (graph-tape-encoder? tenc-opt)
          (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))
      want)))

;; Strict speculative/branch rollback envelope guard (`[RED-NEG-AT-3]`):
;; for `B >= 2`, requires `s.indexed-n-kv <= pos0` (NOT `<= seq-len`) so any
;; branch/cartridge rollback past `indexed-n-kv` triggers an exact rebuild of
;; committed historical envelopes `[0 .. (pos0 >> 5) * 32)`.
(def (%enforce-batch-rollback-guard!
       (bank : mimo-sparse-topm-bank)
       (pos0 : :fixnum)
       (batch : :fixnum)) => :boolean
  (if (fx<= batch 1)
    #f
    (using (b bank :- mimo-sparse-topm-bank)
      (let* ((layers (super-topm-bank-layers b.base))
             (nl     (vector-length layers))
             (tripped? #f))
        (do ((i 0 (fx+ i 1))) ((fx>= i nl))
          (using (s (vector-ref layers i) :- super-topm-layer-slot)
            (when (fx> s.indexed-n-kv pos0)
              (set! s.indexed-n-kv 0)
              (set! tripped? #t))))
        (when tripped?
          (set! b.rollback-syncs (fx+ b.rollback-syncs 1)))
        tripped?))))

(def (mimo-sparse-topm-bank-set-tau!
       (bank : mimo-sparse-topm-bank)
       (tau-l1 : :flonum)
       tenc: (tenc-opt #f)) => :void
  (using (b bank :- mimo-sparse-topm-bank)
    (set! b.base-tau-l1 tau-l1)
    (let ((seq (super-topm-bank-active-seq-len b.base))
          (bat (super-topm-bank-active-batch b.base)))
      (if (fx> seq 0)
        (%sync-adaptive-tau! bank seq bat tenc-opt)
        (unless (fl= (super-topm-bank-tau-l1 b.base) tau-l1)
          (super-topm-bank-set-tau! b.base tau-l1)
          (when (graph-tape-encoder? tenc-opt)
            (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))))))
  (void))

(def (mimo-sparse-topm-bank-configure-adaptive-tau!
       (bank : mimo-sparse-topm-bank)
       adaptive-tau?: (adaptive-tau? : :boolean := #t)
       tau-slope:     (tau-slope     : :flonum  := +mimo-sparse-default-tau-slope+)
       tau-cap:       (tau-cap       : :flonum  := +mimo-sparse-default-tau-cap+)
       tenc:          (tenc-opt #f)) => :void
  (using (b bank :- mimo-sparse-topm-bank)
    (set! b.adaptive-tau? adaptive-tau?)
    (set! b.tau-slope (flmax 0.0 tau-slope))
    (set! b.tau-cap (flmin 1.95 (flmax 0.0 tau-cap)))
    (let ((seq (super-topm-bank-active-seq-len b.base))
          (bat (super-topm-bank-active-batch b.base)))
      (if (fx> seq 0)
        (%sync-adaptive-tau! bank seq bat tenc-opt)
        (unless (fl= (super-topm-bank-tau-l1 b.base) b.base-tau-l1)
          (super-topm-bank-set-tau! b.base b.base-tau-l1)
          (when (graph-tape-encoder? tenc-opt)
            (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))))))
  (void))

;; Borderline-Rescuing Zero-Waste Water-Filling (`AdaptiveTauMconeAndSpeculativeSafety`):
;; Shifts `-1` slot from sharpest donor (`min est_l1`, `top_m > m-min`) to the most
;; rescuable borderline fallback layer (`eff_tau < est_l1 <= eff_tau + margin`,
;; closest to `eff_tau`), or highest-error compliant layer if none are borderline.
;; Strictly conserves `sum_l top_m(l) == total-sparse-bgt` (`[RED-NEG-AT-2]`).
(def (mimo-sparse-topm-rebalance-waterfill!
       (bank : mimo-sparse-topm-bank)
       m-min:             (m-min  : :fixnum := 4)
       tau-rescue-margin: (margin : :flonum := 0.35)
       tenc:              (tenc-opt #f)) => :list
  (using (b bank :- mimo-sparse-topm-bank)
    (let* ((base   b.base)
           (layers (super-topm-bank-layers base))
           (nl     (vector-length layers)))
      (if (or b.freed? (fx<= nl 1))
        '()
        (let ((l1s     (make-f64vector nl 0.0))
              (prog    (super-topm-bank-prog base))
              (eff-tau (super-topm-bank-tau-l1 base))
              (max-m   (super-topm-bank-max-top-m base)))
          (do ((i 0 (fx+ i 1))) ((fx>= i nl))
            (using (s (vector-ref layers i) :- super-topm-layer-slot)
              (let* ((nf  (fx* s.h-kv 2))
                     (tmp (make-f32vector nf 0.0)))
                (gpu-prog-read-f32! prog s.meta-bid 0 tmp nf)
                (let ((skm 0.0) (sl1 0.0))
                  (do ((h 0 (fx+ h 1))) ((fx>= h s.h-kv))
                    (set! skm (fl+ skm (f32vector-ref tmp (fx* h 2))))
                    (set! sl1 (fl+ sl1 (f32vector-ref tmp (fx+ (fx* h 2) 1)))))
                  (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 s.h-kv)))))
                    (set! s.last-kept-mass (fl* skm inv))
                    (set! s.last-est-l1    (fl* sl1 inv))
                    (f64vector-set! l1s i s.last-est-l1))))))
          (let ((donor -1) (donor-l1 9.0)
                (brecv -1) (brecv-gap 9.0)
                (crecv -1) (crecv-l1 -1.0)
                (rescue-hi (flmin 1.95 (fl+ eff-tau (flmax 0.0 margin)))))
            (do ((i 0 (fx+ i 1))) ((fx>= i nl))
              (using (s (vector-ref layers i) :- super-topm-layer-slot)
                (let ((el1 (f64vector-ref l1s i)))
                  (when (and (fx> s.top-m m-min) (fl< el1 eff-tau) (fl< el1 donor-l1))
                    (set! donor i) (set! donor-l1 el1))
                  (when (and (fx< s.top-m max-m) (fl> el1 eff-tau) (fl<= el1 rescue-hi))
                    (let ((gap (fl- el1 eff-tau)))
                      (when (fl< gap brecv-gap)
                        (set! brecv i) (set! brecv-gap gap))))
                  (when (and (fx< s.top-m max-m) (fl<= el1 eff-tau) (fl> el1 crecv-l1))
                    (set! crecv i) (set! crecv-l1 el1)))))
            (let ((recv (cond
                          ((fx>= brecv 0) brecv)
                          ((and (fx>= crecv 0) (fl> (fl- crecv-l1 donor-l1) 0.05)) crecv)
                          (else -1))))
              (when (and (fx>= donor 0) (fx>= recv 0) (not (fx= donor recv)))
                (let ((sd (:- (vector-ref layers donor) super-topm-layer-slot))
                      (sr (:- (vector-ref layers recv)  super-topm-layer-slot)))
                  (set! (super-topm-layer-slot-top-m sd) (fx- (super-topm-layer-slot-top-m sd) 1))
                  (set! (super-topm-layer-slot-top-m sr) (fx+ (super-topm-layer-slot-top-m sr) 1))
                  (set! b.waterfill-shifts (fx+ b.waterfill-shifts 1))
                  (when (graph-tape-encoder? tenc-opt)
                    (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))))))
          (let lp ((i 0) (acc '()))
            (if (fx>= i nl)
              (reverse acc)
              (lp (fx+ i 1)
                  (cons (super-topm-layer-slot-top-m
                          (:- (vector-ref layers i) super-topm-layer-slot))
                        acc)))))))))

(def (mimo-sparse-topm-bank-set-ucb-beta!
       (bank : mimo-sparse-topm-bank)
       (beta : :flonum)
       tenc: (tenc-opt #f)) => :void
  (let ((base (mimo-sparse-topm-bank-base bank)))
    (unless (fl= (super-topm-bank-ucb-beta base) beta)
      (super-topm-bank-set-ucb-beta! base beta)
      (when (graph-tape-encoder? tenc-opt)
        (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))))
  (void))

(def (mimo-sparse-topm-bank-set-fixed-splits!
       (bank : mimo-sparse-topm-bank)
       (splits : :fixnum)
       tenc: (tenc-opt #f)) => :void
  (using (b bank :- mimo-sparse-topm-bank)
    (let ((clamped (fxmax 0 (fxmin b.max-splits splits))))
      (unless (fx= clamped b.fixed-splits)
        (set! b.fixed-splits clamped)
        (when (graph-tape-encoder? tenc-opt)
          (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))))
  (void))

(def (mimo-sparse-topm-bank-configure-auto!
       (bank : mimo-sparse-topm-bank)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       base-top-m:         (base-m    : :fixnum  := 16)
       waterfill-interval: (wf-int    : :fixnum  := 16)) => :void
  (super-topm-bank-configure-auto!
    (mimo-sparse-topm-bank-base bank)
    auto-sublinear?:    auto-sub?
    base-top-m:         base-m
    waterfill-interval: wf-int))

(def (mimo-sparse-topm-bank-reset-stats! (bank : mimo-sparse-topm-bank)) => :void
  (super-topm-bank-reset-stats! (mimo-sparse-topm-bank-base bank)))

(def (mimo-sparse-topm-bank-prepare-wave!
       (bank : mimo-sparse-topm-bank)
       (seq-len : :fixnum)
       (batch   : :fixnum)
       tenc: (tenc-opt #f)) => :list
  (using (b bank :- mimo-sparse-topm-bank)
    (if b.freed?
      `((wave-mode . bank-freed-bypass) (batch . ,batch) (seq-len . ,seq-len))
      (let* ((_rlm    (set! b.active-run-lm? #t))
             (pos0    (fxmax 0 (fx- seq-len (fxmax 1 batch))))
             (want-p  (if (fx> b.fixed-splits 0)
                        b.fixed-splits
                        (mimo-sparse-topm-select-splits
                          seq-len b.max-splits
                          base-tgs: (%bank-base-tgs b.base batch)
                          sparse?:  (eq? (super-topm-bank-routing-track b.base) 'star-causal-routed-top-m)
                          top-m:    (%bank-max-top-m b.base))))
             (eff-tau (%sync-adaptive-tau! bank seq-len batch tenc-opt))
             (rb?     (%enforce-batch-rollback-guard! bank pos0 batch))
             (res     (super-topm-bank-prepare-wave! b.base seq-len batch tenc: tenc-opt)))
        (unless (fx= want-p b.active-splits)
          (set! b.active-splits want-p)
          (when (graph-tape-encoder? tenc-opt)
            (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))
        (cons (cons 'active-splits want-p)
              (cons (cons 'effective-tau-l1 eff-tau)
                    (cons (cons 'rollback-guard-tripped? rb?) res)))))))

(def (%auto-pre-submit!
       (bank : mimo-sparse-topm-bank)
       (tenc : graph-tape-encoder)
       (B : :fixnum)
       (pos0 : :fixnum)
       (run-lm? : :boolean)) => :void
  (using (b bank :- mimo-sparse-topm-bank)
    (set! b.active-run-lm? run-lm?)
    (let* ((base b.base)
           (prog (super-topm-bank-prog base)))
      (when (and (not b.freed?)
                 run-lm?
                 (not (gpu-program-oopp-compacted? prog))
                 (fx>= B 1)
                 (fx<= B +super-topm-max-batch+))
        (let* ((seq-len (fx+ pos0 B))
               (want-p  (if (fx> b.fixed-splits 0)
                          b.fixed-splits
                          (mimo-sparse-topm-select-splits
                            seq-len b.max-splits
                            base-tgs: (%bank-base-tgs base B)
                            sparse?:  (eq? (super-topm-bank-routing-track base) 'star-causal-routed-top-m)
                            top-m:    (%bank-max-top-m base)))))
          (when (and run-lm?
                     (fx> (super-topm-bank-waterfill-interval base) 0)
                     (fx> (super-topm-bank-auto-waves base) 0)
                     (fx= (fxmodulo (super-topm-bank-auto-waves base)
                                    (super-topm-bank-waterfill-interval base))
                          0)
                     (eq? (super-topm-bank-routing-track base) 'star-causal-routed-top-m))
            (mimo-sparse-topm-rebalance-waterfill! bank tenc: tenc))
          (when (and run-lm? (super-topm-bank-auto-sublinear? base))
            (super-topm-bank-apply-sublinear-budget!
              base seq-len base-m: (super-topm-bank-base-top-m base) tenc: tenc))
          (%sync-adaptive-tau! bank seq-len B tenc)
          (%enforce-batch-rollback-guard! bank pos0 B)
          (super-topm-bank-prepare-wave! base seq-len B tenc: tenc)
          (when run-lm?
            (set! (super-topm-bank-auto-waves base)
                  (fx+ (super-topm-bank-auto-waves base) 1)))
          (unless (fx= want-p b.active-splits)
            (set! b.active-splits want-p)
            (graph-tape-invalidate-tapes! tenc))))))
  (void))

;; Install Single-CB Fused Sparse-MIMO op-rewriter + pre-submit hook on `tenc`.
(def (mimo-sparse-topm-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : mimo-sparse-topm-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev)))
         (prev-ps (graph-tape-encoder-pre-submit-hook tenc))
         (prev-pf (and prev-ps (cdr prev-ps))))
    (using (b bank :- mimo-sparse-topm-bank)
      (let* ((base (:- b.base super-topm-bank))
             (prog (super-topm-bank-prog base)))
        (graph-tape-set-pre-submit-hook!
          tenc (list 'mimo-sparse-topm-bank (and prev-ps (car prev-ps)))
          (lambda (enc os oe B pos0 run-lm? akb)
            (%auto-pre-submit! bank enc B pos0 run-lm?)
            (when prev-pf (prev-pf enc os oe B pos0 run-lm? akb))))
        (graph-tape-set-op-rewriter!
          tenc
          (list 'mimo-sparse-topm-bank
                (vector-length (super-topm-bank-layers base))
                (and prev (car prev)))
          (lambda (i op B emit-tg! rem)
            (let ((kind (u32vector-ref op 0)))
              (cond
                ((and (not b.freed?)
                      b.active-run-lm?
                      (not (gpu-program-oopp-compacted? prog))
                      (fx= kind +mg-op-gqa-attn+)
                      (fx>= B 1)
                      (fx<= B +super-topm-max-batch+))
                 (let ((slot (hash-get (super-topm-bank-layers-by-op base) i)))
                   (if (not (super-topm-layer-slot? slot))
                     (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                     (using (s slot :- super-topm-layer-slot)
                       (let* ((cur-ep    (gpu-prog-emuu-kv-write-epoch prog))
                              (cur-cep   (gpu-prog-emuu-kv-compaction-epoch prog))
                              (seq-len   (super-topm-bank-active-seq-len base))
                              (n-blks    (fxquotient (fx+ seq-len 31) 32))
                              (pos0      (fxmax 0 (fx- seq-len B)))
                              (hist-blks (fxarithmetic-shift-right pos0 5))
                              (hist-end  (fxarithmetic-shift-left hist-blks 5))
                              (pso2      (%sparse-mimo-pso-for-dim b s.head-dim))
                              (min-blks  (fx+ (super-topm-bank-sink-blocks base)
                                              (super-topm-bank-local-blocks base)))
                              (b1-ok?    (and (fx= B 1) (fx>= pso2 0)
                                              (fx> seq-len 0) (fx<= seq-len s.kv-cap)
                                              (fx<= n-blks +super-topm-max-blocks+)
                                              (fx= s.bounds-epoch cur-ep)
                                              (fx= s.bounds-compaction-epoch cur-cep)
                                              (fx= s.indexed-n-kv seq-len)
                                              (fx> n-blks min-blks)))
                              (bn-ok?    (and (fx>= B 2) (fx<= B +super-topm-max-batch+)
                                              (fx>= pso2 0)
                                              (fx> seq-len 0) (fx<= seq-len s.kv-cap)
                                              (fx<= hist-blks +super-topm-max-blocks+)
                                              (fx= s.bounds-epoch cur-ep)
                                              (fx= s.bounds-compaction-epoch cur-cep)
                                              (fx>= s.indexed-n-kv hist-end)
                                              (fx<= s.indexed-n-kv pos0)
                                              (fx> hist-blks min-blks))))
                         (if (or b1-ok? bn-ok?)
                           (let* ((cap-blks (fxquotient (fx+ s.kv-cap 31) 32))
                                  (beta-u32 (f32->u32-bits (super-topm-bank-ucb-beta base)))
                                  (tau-u32  (f32->u32-bits (super-topm-bank-tau-l1 base)))
                                  (track-ok (if (eq? (super-topm-bank-routing-track base)
                                                     'star-causal-routed-top-m) 1 0))
                                  (pack-gk  (fxior (fxarithmetic-shift-left (fxand s.gated-q #xFFFF) 16)
                                                   (fxand s.kept-stride #xFFFF)))
                                  (P        (fxmax 1 (fxmin b.max-splits b.active-splits)))
                                  (gsize    (fxquotient s.h-q s.h-kv))
                                  (qptg     (mimo-flash-q-per-tg s.head-dim))
                                  (ngrp     (%ceil-div (fx* gsize B) qptg))
                                  (col      (graph-tape-encoder-patch-col tenc))
                                  (wc-bid   (super-topm-bank-wave-ctrl-bid base))
                                  (st-bid   (super-topm-bank-stats-bid base)))
                             (when b1-ok?
                               ;; Dispatch 1 (SAME CB, `B == 1`): O(1) tail-block envelope sync
                               (emit-tg!
                                 (super-topm-bank-p-env-mean base) 1 s.h-kv 1 128 1 1
                                 `((0 ,(%h-dev s.k-bid)) (1 ,(%h-dev s.kmin-bid))
                                   (2 ,(%h-dev s.kmax-bid)) (3 ,(%h-dev s.kmean-bid))
                                   (6 ,(%h-dev wc-bid)) (7 ,(%h-dev s.radii-bid)))
                                 `((4 ,s.h-q ,s.h-kv 0 ,s.head-dim)
                                   (5 0 ,cap-blks #xFFFFFFFF ,s.split-pack))))
                             ;; Stage-1 (SAME CB): Shift-Invariant `'prob-sum` + `strict_fs` Gate
                             (let ((b1 (emit-tg!
                                         (super-topm-bank-p-stage-one base) s.h-kv B 1 256 1 1
                                         `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.kmean-bid))
                                           (2 ,(%h-dev s.kmin-bid)) (3 ,(%h-dev s.kmax-bid))
                                           (4 ,(%h-dev s.kept-bid)) (5 ,(%h-dev st-bid))
                                           (6 ,(%h-dev s.meta-bid)) (10 ,(%h-dev wc-bid))
                                           (11 ,(%h-dev s.radii-bid)))
                                         `((7 ,s.h-q ,s.h-kv ,B ,s.head-dim)
                                           (8 ,s.split-pack ,cap-blks ,s.top-m ,pack-gk)
                                           (9 ,s.scale-u32 ,beta-u32 ,tau-u32 ,track-ok)))))
                               (when col
                                 (tape-patch-record-batch-mul! col (fx+ b1 12) 1)
                                 (tape-patch-record-batch-mul! col (fx+ b1 184) 1)))
                             ;; Stage-2 (SAME CB): Fused Sparse-MIMO Union OR Exact MIMO Split-K Fallback
                             (let ((b2 (emit-tg!
                                         pso2 s.h-kv ngrp P 256 1 1
                                         `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.k-bid))
                                           (2 ,(%h-dev s.v-bid)) (3 ,(%h-dev b.part-o-bid))
                                           (4 ,(%h-dev b.part-ml-bid))
                                           (5 ,(%h-dev (%active-plan-buf prog)))
                                           (6 ,(%h-dev s.o-bid)) (7 ,(%h-dev s.kept-bid))
                                           (8 ,(%h-dev st-bid)) (9 ,(%h-dev wc-bid)))
                                         `((10 ,s.h-q ,s.h-kv ,B ,P)
                                           (11 ,pack-gk ,s.kv-cap 0 ,s.scale-u32)))))
                               (when col
                                 (tape-patch-record-batch-ceil-div! col (fx+ b2 12) gsize qptg)
                                 (tape-patch-record-batch-mul! col (fx+ b2 184) 1)))
                             ;; Reduce (SAME CB, ONLY when `P > 1`): Barrier-free 0-SRAM LSE Merge
                             (when (fx> P 1)
                               (let ((b3 (emit-tg!
                                           b.p-reduce s.h-q B 1 32 1 1
                                           `((0 ,(%h-dev b.part-o-bid)) (1 ,(%h-dev b.part-ml-bid))
                                             (2 ,(%h-dev s.q-bid)) (3 ,(%h-dev s.o-bid)))
                                           `((4 ,s.h-q ,s.head-dim ,B ,P)
                                             (5 ,s.gated-q 0 0 0)))))
                                 (when col
                                   (tape-patch-record-batch-mul! col (fx+ b3 12) 1)
                                   (tape-patch-record-batch-mul! col (fx+ b3 184) 1))))
                             (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                             1)
                           (if prev-fn (prev-fn i op B emit-tg! rem) 0)))))))
                (prev-fn (prev-fn i op B emit-tg! rem))
                (else 0)))))))
    (graph-tape-invalidate-tapes! tenc)
    (cons prev prev-ps)))

(def (mimo-sparse-topm-bank-restore-rewriter! (tenc : graph-tape-encoder) saved) => :void
  (let ((prev    (and (pair? saved) (car saved)))
        (prev-ps (and (pair? saved) (cdr saved))))
    (if prev-ps
      (graph-tape-set-pre-submit-hook! tenc (car prev-ps) (cdr prev-ps))
      (graph-tape-clear-pre-submit-hook! tenc))
    (if prev
      (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
      (graph-tape-clear-op-rewriter! tenc))
    (graph-tape-invalidate-tapes! tenc))
  (void))

(def (with-mimo-sparse-topm-rewriter
       (tenc : graph-tape-encoder)
       (bank : mimo-sparse-topm-bank)
       thunk)
  (let ((saved (mimo-sparse-topm-bank-install-rewriter! tenc bank)))
    (try
      (thunk)
      (finally
        (mimo-sparse-topm-bank-restore-rewriter! tenc saved)))))

(def (mimo-sparse-topm-bank-stats (bank : mimo-sparse-topm-bank)) => :list
  (using (b bank :- mimo-sparse-topm-bank)
    (append `((active-splits    . ,b.active-splits)
              (fixed-splits     . ,b.fixed-splits)
              (scratch-bytes    . ,b.scratch-bytes)
              (adaptive-tau?    . ,b.adaptive-tau?)
              (base-tau-l1      . ,b.base-tau-l1)
              (effective-tau-l1 . ,(super-topm-bank-tau-l1 b.base))
              (tau-slope        . ,b.tau-slope)
              (tau-cap          . ,b.tau-cap)
              (waterfill-shifts . ,b.waterfill-shifts)
              (rollback-syncs   . ,b.rollback-syncs))
            (super-topm-bank-stats b.base))))

(.def (MimoSparseTopmAttentionBank. self [AlgorithmEngineBase.])
  feature-name:        'decode-fused-sparse-mimo-kv-shared-stage-two-attention
  implementation-name: 'union-block-cooperative-sram-sparse-mimo-with-strict-fs-splitk-fallback
  zero-ulp-exact?:     #f
  discover!:           mimo-sparse-topm-bank-discover!
  free!:               mimo-sparse-topm-bank-free!
  prepare-wave!:       mimo-sparse-topm-bank-prepare-wave!
  with-rewriter:       with-mimo-sparse-topm-rewriter
  stats:               mimo-sparse-topm-bank-stats)
