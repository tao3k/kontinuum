;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fused Dim-1 × Dim-3 Sparse-MIMO KV-Shared Stage-2 + `strict_fs` Exact MIMO
;;; Split-K Fallback Single-CB Rewriter (`runtime/decode/mimo-sparse-topm-driver.ss`).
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

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-topm-ast
                 emit-gqa-super-topm-f16-msl)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "device-cps-annihilation-driver.ss"
        "super-topm-rewriter.ss"
        "mimo-flash-rewriter.ss")

(export
  (struct-out mimo-sparse-topm-bank)
  mimo-sparse-topm-select-splits
  mimo-sparse-topm-bank-discover!
  mimo-sparse-topm-bank-free!
  mimo-sparse-topm-bank-set-track!
  mimo-sparse-topm-bank-set-tau!
  mimo-sparse-topm-bank-set-ucb-beta!
  mimo-sparse-topm-bank-set-fixed-splits!
  mimo-sparse-topm-bank-configure-auto!
  mimo-sparse-topm-bank-reset-stats!
  mimo-sparse-topm-bank-prepare-wave!
  mimo-sparse-topm-bank-install-rewriter!
  mimo-sparse-topm-bank-restore-rewriter!
  with-mimo-sparse-topm-rewriter
  mimo-sparse-topm-bank-stats
  MimoSparseTopmAttentionBank.)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

;; Select Split-K slab count `P ∈ {1, 2, 4, 8, 16}` balancing GPU core
;; saturation across both sparse union blocks (`u_cnt ~ 16..64`) and exact
;; `strict_fs` MIMO Split-K fallback (`8K..32K`).
(def (mimo-sparse-topm-select-splits
       (seq-len    : :fixnum)
       (max-splits : :fixnum)) => :fixnum
  (let ((cap-p (fxmax 1 (fxmin +mimo-flash-max-splits+ max-splits))))
    (cond
      ((fx<= seq-len 256)  1)
      ((fx<= seq-len 1024) (fxmin cap-p 2))
      ((fx<= seq-len 4096) (fxmin cap-p 4))
      (else                (fxmin cap-p 8)))))

(defstruct mimo-sparse-topm-bank
  ((base          : super-topm-bank)
   (p-sp-d128     : :fixnum)
   (p-sp-d256     : :fixnum)
   (p-sp-d512     : :fixnum)
   (p-reduce      : :fixnum)
   (part-o-bid    : :fixnum)
   (part-ml-bid   : :fixnum)
   (max-splits    : :fixnum)
   (fixed-splits  : :fixnum)
   (active-splits : :fixnum)
   (scratch-bytes : :fixnum)
   (freed?        : :boolean))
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
       default-top-m: (default-top-m : :fixnum := 16)
       max-top-m:     (max-top-m     : :fixnum := +super-topm-default-max-m+)
       routing-track: (routing-track : :symbol := 'star-causal-routed-top-m)
       ucb-beta:      (ucb-beta      : :flonum := 0.15)
       tau-l1:        (tau-l1        : :flonum := 1.20)
       sink-blocks:   (sink-blks     : :fixnum := 2)
       local-blocks:  (local-blks    : :fixnum := 2)
       max-splits:    (max-splits    : :fixnum := +mimo-flash-max-splits+)
       fixed-splits:  (fixed-splits  : :fixnum := 0)) => mimo-sparse-topm-bank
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
            1 (fx+ po-bytes pml-bytes) #f))))))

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

(def (mimo-sparse-topm-bank-set-tau!
       (bank : mimo-sparse-topm-bank)
       (tau-l1 : :flonum)
       tenc: (tenc-opt #f)) => :void
  (let ((base (mimo-sparse-topm-bank-base bank)))
    (unless (fl= (super-topm-bank-tau-l1 base) tau-l1)
      (super-topm-bank-set-tau! base tau-l1)
      (when (graph-tape-encoder? tenc-opt)
        (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))))
  (void))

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
      (let* ((want-p (if (fx> b.fixed-splits 0)
                       b.fixed-splits
                       (mimo-sparse-topm-select-splits seq-len b.max-splits)))
             (res    (super-topm-bank-prepare-wave! b.base seq-len batch tenc: tenc-opt)))
        (unless (fx= want-p b.active-splits)
          (set! b.active-splits want-p)
          (when (graph-tape-encoder? tenc-opt)
            (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))
        (cons (cons 'active-splits want-p) res)))))

(def (%auto-pre-submit!
       (bank : mimo-sparse-topm-bank)
       (tenc : graph-tape-encoder)
       (B : :fixnum)
       (pos0 : :fixnum)
       (run-lm? : :boolean)) => :void
  (using (b bank :- mimo-sparse-topm-bank)
    (let ((prog (super-topm-bank-prog b.base)))
      (when (and (not b.freed?)
                 (not (gpu-program-oopp-compacted? prog))
                 (fx>= B 1)
                 (fx<= B +super-topm-max-batch+))
        (let* ((seq-len (fx+ pos0 B))
               (want-p  (if (fx> b.fixed-splits 0)
                          b.fixed-splits
                          (mimo-sparse-topm-select-splits seq-len b.max-splits))))
          (if run-lm?
            (super-topm-bank-auto-pre-submit! b.base tenc B pos0 #t)
            (super-topm-bank-prepare-wave! b.base seq-len B tenc: tenc))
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
                      (not (gpu-program-oopp-compacted? prog))
                      (fx= kind +mg-op-gqa-attn+)
                      (fx>= B 1)
                      (fx<= B +super-topm-max-batch+))
                 (let ((slot (hash-get (super-topm-bank-layers-by-op base) i)))
                   (if (not (super-topm-layer-slot? slot))
                     (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                     (using (s slot :- super-topm-layer-slot)
                       (let* ((cur-ep    (gpu-prog-kv-write-epoch prog))
                              (cur-cep   (gpu-prog-kv-compaction-epoch prog))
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
                             (emit-tg!
                               (super-topm-bank-p-stage-one base) s.h-kv B 1 256 1 1
                               `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.kmean-bid))
                                 (2 ,(%h-dev s.kmin-bid)) (3 ,(%h-dev s.kmax-bid))
                                 (4 ,(%h-dev s.kept-bid)) (5 ,(%h-dev st-bid))
                                 (6 ,(%h-dev s.meta-bid)) (10 ,(%h-dev wc-bid))
                                 (11 ,(%h-dev s.radii-bid)))
                               `((7 ,s.h-q ,s.h-kv ,B ,s.head-dim)
                                 (8 ,s.split-pack ,cap-blks ,s.top-m ,pack-gk)
                                 (9 ,s.scale-u32 ,beta-u32 ,tau-u32 ,track-ok)))
                             ;; Stage-2 (SAME CB): Fused Sparse-MIMO Union OR Exact MIMO Split-K Fallback
                             (emit-tg!
                               pso2 s.h-kv ngrp P 256 1 1
                               `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.k-bid))
                                 (2 ,(%h-dev s.v-bid)) (3 ,(%h-dev b.part-o-bid))
                                 (4 ,(%h-dev b.part-ml-bid))
                                 (5 ,(%h-dev (%active-plan-buf prog)))
                                 (6 ,(%h-dev s.o-bid)) (7 ,(%h-dev s.kept-bid))
                                 (8 ,(%h-dev st-bid)) (9 ,(%h-dev wc-bid)))
                               `((10 ,s.h-q ,s.h-kv ,B ,P)
                                 (11 ,pack-gk ,s.kv-cap 0 ,s.scale-u32)))
                             ;; Reduce (SAME CB, ONLY when `P > 1`): Barrier-free 0-SRAM LSE Merge
                             (when (fx> P 1)
                               (emit-tg!
                                 b.p-reduce s.h-q B 1 32 1 1
                                 `((0 ,(%h-dev b.part-o-bid)) (1 ,(%h-dev b.part-ml-bid))
                                   (2 ,(%h-dev s.q-bid)) (3 ,(%h-dev s.o-bid)))
                                 `((4 ,s.h-q ,s.head-dim ,B ,P)
                                   (5 ,s.gated-q 0 0 0))))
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
    (cons (cons 'active-splits b.active-splits)
          (cons (cons 'fixed-splits b.fixed-splits)
                (cons (cons 'scratch-bytes b.scratch-bytes)
                      (super-topm-bank-stats b.base))))))

(.def (MimoSparseTopmAttentionBank. self [AlgorithmEngineBase.])
  feature-name:        'decode-fused-sparse-mimo-kv-shared-stage-two-attention
  implementation-name: 'union-block-cooperative-sram-sparse-mimo-with-strict-fs-splitk-fallback
  zero-ulp-exact?:     #f
  discover!:           mimo-sparse-topm-bank-discover!
  free!:               mimo-sparse-topm-bank-free!
  prepare-wave!:       mimo-sparse-topm-bank-prepare-wave!
  with-rewriter:       with-mimo-sparse-topm-rewriter
  stats:               mimo-sparse-topm-bank-stats)
