;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-CB On-GPU Stage-1 Shift-Invariant `'prob-sum` + Per-Layer `strict_fs`
;;; Exact `0-ULP` Fallback & Direct Sparse Top-M Attention Rewriter
;;; (`runtime/decode/super-topm-rewriter.ss`).
;;;
;;; Grounded in:
;;;   - Lean 4: `ShiftInvariantGqaAggregationSafety.lean` (`[RED-NEG 111..115]`)
;;;   - Lean 4: `PerLayerStrictFallbackSafety.lean` (`[RED-NEG 116..120]`)
;;;   - Lean 4: `ZeroOverheadFallbackAndHalfFourSafety.lean` (`[RED-NEG 121..125]`)
;;;
;;; Architectural Properties:
;;;   - 100% GPU-resident incremental `[K_min, K_max, K_mean]` envelopes
;;;     (O(1) dirty tail-block sync per decode step, ZERO CPU K/V readbacks!).
;;;   - Single-CB fused Stage-1 (`kont_gqa_super_f16_stage_one_route`) +
;;;     Stage-2 (`kont_gqa_super_f16_topm_d{128,256,512}`): ZERO command-buffer
;;;     splits! Compliant layers physically skip `(N_blocks - M_l)` KV DRAM blocks;
;;;     violating layers (`est_l1 > tau_l1`) fail-close via sentinel `0` into exact
;;;     `0-ULP` Super32 Maxwell annihilation without disturbing sibling sparse layers.
;;;   - Inter-wave zero-stall `< 128 B` `layer_meta` feedback supports Cross-Layer
;;;     Water-Filling + Zero-Waste Budget Recycling conserving `sum_l M_l == M_total`.
;;;   - Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO new CLI flags or env vars.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b! f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-topm-ast
                 emit-gqa-super-topm-f16-msl)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "device-cps-annihilation-driver.ss"
        "super32-graph-rewriter.ss")

(export
  +super-topm-default-max-m+
  +super-topm-max-blocks+
  +super-topm-max-batch+
  (struct-out super-topm-layer-slot)
  (struct-out super-topm-bank)
  super-topm-bank-discover!
  super-topm-bank-free!
  super-topm-bank-set-track!
  super-topm-bank-set-tau!
  super-topm-bank-set-ucb-beta!
  super-topm-bank-set-cutoff!
  super-topm-bank-configure-auto!
  super-topm-bank-auto-pre-submit!
  super-topm-sublinear-budget
  super-topm-bank-apply-sublinear-budget!
  super-topm-bank-set-layer-budgets!
  super-topm-bank-reset-stats!
  super-topm-bank-sync-all!
  super-topm-bank-prepare-wave!
  super-topm-bank-rebalance-waterfill!
  super-topm-bank-install-rewriter!
  super-topm-bank-restore-rewriter!
  with-super-topm-rewriter
  super-topm-bank-stats)

(def +super-topm-default-max-m+ 64)
(def +super-topm-max-blocks+    1088)
(def +super-topm-max-batch+     16)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-and-wait! prog tape cnt) => :boolean
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (if (< tk 0)
      #f
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (gpu-prog-release-tickets! prog)
        (= rc 0)))))

(defstruct super-topm-layer-slot
  ((layer-idx     : :fixnum)
   (op-idx        : :fixnum)
   (q-bid         : :fixnum)
   (k-bid         : :fixnum)
   (v-bid         : :fixnum)
   (o-bid         : :fixnum)
   (kmin-bid      : :fixnum)
   (kmax-bid      : :fixnum)
   (kmean-bid     : :fixnum)
   (kept-bid      : :fixnum)
   (meta-bid      : :fixnum)
   (h-q           : :fixnum)
   (h-kv          : :fixnum)
   (head-dim      : :fixnum)
   (kv-cap        : :fixnum)
   (scale-u32     : :integer)
   (gated-q       : :fixnum)
   (kept-stride   : :fixnum)
   (top-m         : :fixnum)
   (env-bytes     : :fixnum)
   (bounds-epoch            : :fixnum)
   (bounds-compaction-epoch : :fixnum)
   (indexed-n-kv            : :fixnum)
   (full-rebuilds           : :fixnum)
   (incremental-rebuilds    : :fixnum)
   (rewritten-waves         : :fixnum)
   (last-kept-mass          : :flonum)
   (last-est-l1             : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#super-topm-layer-slot)

(defstruct super-topm-bank
  (prog
   (layers             : :vector)
   layers-by-op
   (p-env-mean         : :fixnum)
   (p-stage-one        : :fixnum)
   (p-topm-d128        : :fixnum)
   (p-topm-d256        : :fixnum)
   (p-topm-d512        : :fixnum)
   (p-topm-b-d128      : :fixnum)
   (p-topm-b-d256      : :fixnum)
   (p-topm-b-d512      : :fixnum)
   (stats-bid          : :fixnum)
   (stats-u32          : :u32vector)
   (zero-u32           : :u32vector)
   (wave-ctrl-bid      : :fixnum)
   (wave-ctrl-u32      : :u32vector)
   (routing-track      : :symbol)   ;; `'star-causal-routed-top-m` or `'flat-strict-zero-ulp`
   (ucb-beta           : :flonum)
   (tau-l1             : :flonum)
   (cutoff-f32         : :flonum)
   (value-margin-f32   : :flonum)
   (sink-blocks        : :fixnum)
   (local-blocks       : :fixnum)
   (max-top-m          : :fixnum)
   (total-sparse-bgt   : :fixnum)
   (active-seq-len     : :fixnum)
   (active-batch       : :fixnum)
   (total-env-bytes    : :fixnum)
   (auto-sublinear?    : :boolean)
   (base-top-m         : :fixnum)
   (sublinear-tier-m   : :fixnum)
   (waterfill-interval : :fixnum)
   (auto-waves         : :fixnum)
   (freed?             : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#super-topm-bank)

(def (%resolve-topm-psos! prog)
  (let* ((msl-f16 (emit-gqa-super-topm-f16-msl))
         (rc      (gpu-prog-load-library! prog +gqa-super32-f16-lib-slot+ msl-f16 1)))
    (when (< rc 0)
      (error "super-topm-bank: failed to compile FP16 Top-M Metal library" rc))
    (let ((p-env   (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_env_mean_range" -1 0 0 0 0))
          (p-st1   (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_stage_one_route" -1 0 0 0 0))
          (p-d128  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_topm_d128" -1 0 0 0 0))
          (p-d256  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_topm_d256" -1 0 0 0 0))
          (p-d512  (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_topm_d512" -1 0 0 0 0))
          (p-bd128 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_topm_batch_d128" -1 0 0 0 0))
          (p-bd256 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_topm_batch_d256" -1 0 0 0 0))
          (p-bd512 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_super_f16_topm_batch_d512" -1 0 0 0 0)))
      (when (or (< p-env 0) (< p-st1 0) (< p-d128 0) (< p-d256 0) (< p-d512 0)
                (< p-bd128 0) (< p-bd256 0) (< p-bd512 0))
        (error "super-topm-bank: failed to resolve Top-M PSOs"
               p-env p-st1 p-d128 p-d256 p-d512 p-bd128 p-bd256 p-bd512))
      (values p-env p-st1 p-d128 p-d256 p-d512 p-bd128 p-bd256 p-bd512))))

(def (%topm-pso-for-dim (b : super-topm-bank) (d : :fixnum)) => :fixnum
  (case d ((128) (super-topm-bank-p-topm-d128 b)) ((256) (super-topm-bank-p-topm-d256 b)) ((512) (super-topm-bank-p-topm-d512 b)) (else -1)))
(def (%topm-batch-pso-for-dim (b : super-topm-bank) (d : :fixnum)) => :fixnum
  (case d ((128) (super-topm-bank-p-topm-b-d128 b)) ((256) (super-topm-bank-p-topm-b-d256 b)) ((512) (super-topm-bank-p-topm-b-d512 b)) (else -1)))

;; Model-blind scan of any compiled `gpu-program` for all Global FP16
;; (`swa-window == 0`, `head-dim ∈ {128, 256, 512}`) attention ops.
(def (super-topm-bank-discover!
       prog
       default-top-m: (default-top-m : :fixnum := 16)
       max-top-m:     (max-top-m : :fixnum := +super-topm-default-max-m+)
       routing-track: (routing-track : :symbol := 'star-causal-routed-top-m)
       ucb-beta:      (ucb-beta : :flonum := 0.15)
       tau-l1:        (tau-l1 : :flonum := 0.85)
       cutoff:        (cutoff : :flonum := +default-super32-cutoff-f32+)
       value-margin:  (val-margin : :flonum := +default-super32-value-margin-f32+)
       sink-blocks:   (sink-blks : :fixnum := 2)
       local-blocks:  (local-blks : :fixnum := 2)) => super-topm-bank
  (let-values (((p-env p-st1 p-d128 p-d256 p-d512 p-bd128 p-bd256 p-bd512) (%resolve-topm-psos! prog)))
    (let* ((nops    (:- (gpu-prog-op-count prog) :fixnum))
           (bb      (gpu-program-buf-bytes prog))
           (meta    (make-u32vector +gpu-op-meta-u32s+ 0))
           (kstride (fx+ max-top-m 4))
           (st-bid  (gpu-prog-alloc-raw-buf! prog 16 0))
           (wc-bid  (gpu-prog-alloc-raw-buf! prog 32 0))
           (specs
             (let lp ((i 0) (acc '()))
               (if (fx>= i nops)
                 (reverse acc)
                 (begin
                   (gpu-prog-read-op prog i meta)
                   (if (fx= (u32vector-ref meta 0) +mg-op-gqa-attn+)
                     (let* ((q-b    (u32vector-ref meta 1))
                            (k-b    (u32vector-ref meta 2))
                            (v-b    (u32vector-ref meta 3))
                            (o-b    (u32vector-ref meta 4))
                            (h-q    (u32vector-ref meta 25))
                            (h-kv   (u32vector-ref meta 26))
                            (d      (u32vector-ref meta 27))
                            (kv-rng (u32vector-ref meta 28))
                            (gatedq (u32vector-ref meta 29))
                            (swa    (u32vector-ref meta 30))
                            (sc32   (u32vector-ref meta 33))
                            (kbytes (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                                      (:- (vector-ref bb k-b) :fixnum)
                                      0))
                            (row-b  (fx* h-kv d 2))
                            (kcap   (cond
                                      ((fx> kv-rng 0) kv-rng)
                                      ((and (fx> row-b 0) (fx> kbytes 0) (fx= (fxmodulo kbytes row-b) 0))
                                       (fxquotient kbytes row-b))
                                      (else 0)))
                            (is-f16 (and (fx> kcap 0) (fx= kbytes (fx* kcap row-b))))
                            (d-ok?  (or (fx= d 128) (fx= d 256) (fx= d 512))))
                       (if (and is-f16 (fx= swa 0) d-ok?
                                (fx> h-q 0) (fx> h-kv 0) (fx> kcap 0)
                                (fx= (fxmodulo h-q h-kv) 0))
                         (lp (fx+ i 1)
                             (cons (vector i q-b k-b v-b o-b h-q h-kv d kcap sc32 gatedq) acc))
                         (lp (fx+ i 1) acc)))
                     (lp (fx+ i 1) acc)))))))
      (when (or (< st-bid 0) (< wc-bid 0))
        (error "super-topm-bank-discover!: failed to allocate stats/ctrl buffers" st-bid wc-bid))
      (gpu-prog-write-u32! prog st-bid 0 (make-u32vector 4 0) 4)
      (gpu-prog-write-u32! prog wc-bid 0 (make-u32vector 8 0) 8)
      (let* ((nl     (length specs))
             (vec    (make-vector nl #f))
             (by-op  (make-hash-table))
             (tot-eb 0))
        (let alloc-lp ((xs specs) (lidx 0))
          (when (pair? xs)
            (let* ((sp       (car xs))
                   (op-idx   (:- (vector-ref sp 0) :fixnum))
                   (q-bid    (:- (vector-ref sp 1) :fixnum))
                   (k-bid    (:- (vector-ref sp 2) :fixnum))
                   (v-bid    (:- (vector-ref sp 3) :fixnum))
                   (o-bid    (:- (vector-ref sp 4) :fixnum))
                   (h-q      (:- (vector-ref sp 5) :fixnum))
                   (h-kv     (:- (vector-ref sp 6) :fixnum))
                   (d        (:- (vector-ref sp 7) :fixnum))
                   (kcap     (:- (vector-ref sp 8) :fixnum))
                   (sc32     (vector-ref sp 9))
                   (gatedq   (:- (vector-ref sp 10) :fixnum))
                   (cap-blks (fxquotient (fx+ kcap 31) 32))
                   (eb       (fx* h-kv cap-blks d 2))
                   (kb-bytes (fx* +super-topm-max-batch+ h-kv kstride 4))
                   (mt-bytes (fx* h-kv 8))
                   (kmin-b   (gpu-prog-alloc-raw-buf! prog eb 0))
                   (kmax-b   (gpu-prog-alloc-raw-buf! prog eb 0))
                   (kmean-b  (gpu-prog-alloc-raw-buf! prog eb 0))
                   (kept-b   (gpu-prog-alloc-raw-buf! prog kb-bytes 0))
                   (meta-b   (gpu-prog-alloc-raw-buf! prog mt-bytes 0)))
              (when (or (< kmin-b 0) (< kmax-b 0) (< kmean-b 0) (< kept-b 0) (< meta-b 0))
                (error "super-topm-bank-discover!: GPU buffer alloc failed"
                       lidx eb kmin-b kmax-b kmean-b kept-b meta-b))
              (set! tot-eb (fx+ tot-eb (fx* 3 eb) kb-bytes mt-bytes))
              (let ((slot (make-super-topm-layer-slot
                            lidx op-idx q-bid k-bid v-bid o-bid
                            kmin-b kmax-b kmean-b kept-b meta-b
                            h-q h-kv d kcap sc32 gatedq kstride
                            (fxmin default-top-m max-top-m)
                            (fx+ (fx* 3 eb) kb-bytes mt-bytes)
                            0 0 0 0 0 0 1.0 0.0)))
                (vector-set! vec lidx slot)
                (hash-put! by-op op-idx slot)))
            (alloc-lp (cdr xs) (fx+ lidx 1))))
        (make-super-topm-bank
          prog vec by-op p-env p-st1 p-d128 p-d256 p-d512 p-bd128 p-bd256 p-bd512
          st-bid (make-u32vector 4 0) (make-u32vector 4 0)
          wc-bid (make-u32vector 8 0)
          routing-track ucb-beta tau-l1 cutoff val-margin
          sink-blks local-blks max-top-m
          (fx* nl (fxmin default-top-m max-top-m))
          0 1 tot-eb #f (fxmin default-top-m max-top-m) -1 0 0 #f)))))

(def (super-topm-bank-free! (bank : super-topm-bank)) => :void
  (using (b bank :- super-topm-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (when (fx>= b.stats-bid 0) (gpu-prog-free-buf! b.prog b.stats-bid))
      (when (fx>= b.wave-ctrl-bid 0) (gpu-prog-free-buf! b.prog b.wave-ctrl-bid))
      (let ((n (vector-length b.layers)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((slot (vector-ref b.layers i)))
            (when (super-topm-layer-slot? slot)
              (using (s slot :- super-topm-layer-slot)
                (when (fx>= s.kmin-bid 0)  (gpu-prog-free-buf! b.prog s.kmin-bid))
                (when (fx>= s.kmax-bid 0)  (gpu-prog-free-buf! b.prog s.kmax-bid))
                (when (fx>= s.kmean-bid 0) (gpu-prog-free-buf! b.prog s.kmean-bid))
                (when (fx>= s.kept-bid 0)  (gpu-prog-free-buf! b.prog s.kept-bid))
                (when (fx>= s.meta-bid 0)  (gpu-prog-free-buf! b.prog s.meta-bid)))))))))
  (void))

(def (super-topm-bank-set-track! (bank : super-topm-bank) (track : :symbol)) => :void
  (set! (super-topm-bank-routing-track bank) track)
  (when (and (not (super-topm-bank-freed? bank)) (fx> (super-topm-bank-active-seq-len bank) 0))
    (%write-wave-ctrl! bank (super-topm-bank-active-seq-len bank) (super-topm-bank-active-batch bank)))
  (void))
(def (super-topm-bank-set-tau! (bank : super-topm-bank) (tau-l1 : :flonum)) => :void
  (set! (super-topm-bank-tau-l1 bank) tau-l1) (void))
(def (super-topm-bank-set-ucb-beta! (bank : super-topm-bank) (beta : :flonum)) => :void
  (set! (super-topm-bank-ucb-beta bank) beta) (void))
(def (super-topm-bank-set-cutoff! (bank : super-topm-bank) (cutoff : :flonum)) => :void
  (set! (super-topm-bank-cutoff-f32 bank) cutoff) (void))

(def (super-topm-bank-configure-auto!
       (bank : super-topm-bank)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       base-top-m:         (base-m : :fixnum := 16)
       waterfill-interval: (wf-int : :fixnum := 16)) => :void
  (using (b bank :- super-topm-bank)
    (set! b.auto-sublinear? auto-sub?)
    (set! b.base-top-m (fxmax 2 (fxmin b.max-top-m base-m)))
    (set! b.sublinear-tier-m -1)
    (set! b.waterfill-interval (fxmax 0 wf-int)))
  (void))

;; Sublinear context-adaptive Top-M schedule (`<=256 -> M`, `<=512 -> 1.5M`, `<=1024 -> 2M`, `>1024 -> 2.5M`).
(def (super-topm-sublinear-budget (base-m : :fixnum) (max-m : :fixnum) (n-blocks : :fixnum)) => :fixnum
  (let* ((half (fxquotient (fxmax 2 base-m) 2))
         (raw  (cond ((fx<= n-blocks 256)  base-m)
                     ((fx<= n-blocks 512)  (fx+ base-m half))
                     ((fx<= n-blocks 1024) (fx* 2 base-m))
                     (else                 (fx+ (fx* 2 base-m) half)))))
    (fxmax 2 (fxmin max-m raw))))

;; Apply sublinear context-adaptive Top-M budget across all Global layers.
;; Tracks `sublinear-tier-m` (`[RED-NEG 133]`): ONLY mutates layer budgets and
;; invalidates `tenc-opt` at actual tier crossings (`<= 3` across 32K!), preserving
;; water-filled per-layer allocations between crossings with zero tape thrash!
(def (super-topm-bank-apply-sublinear-budget!
       (bank : super-topm-bank)
       (seq-len : :fixnum)
       base-m: (base-m : :fixnum := 16)
       tenc:   (tenc-opt #f)) => :fixnum
  (using (b bank :- super-topm-bank)
    (let* ((n-blks  (fxquotient (fx+ (fxmax 1 seq-len) 31) 32))
           (new-m   (super-topm-sublinear-budget base-m b.max-top-m n-blks)))
      (if (fx= new-m b.sublinear-tier-m)
        new-m
        (let ((nl (vector-length b.layers)) (changed #f) (tot 0))
          (do ((i 0 (fx+ i 1))) ((fx>= i nl))
            (let ((s (:- (vector-ref b.layers i) super-topm-layer-slot)))
              (unless (fx= (super-topm-layer-slot-top-m s) new-m)
                (set! (super-topm-layer-slot-top-m s) new-m)
                (set! changed #t))
              (set! tot (fx+ tot new-m))))
          (set! b.sublinear-tier-m new-m)
          (set! b.total-sparse-bgt tot)
          (when (and changed (graph-tape-encoder? tenc-opt))
            (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))
          new-m)))))

(def (super-topm-bank-set-layer-budgets! (bank : super-topm-bank) (budgets : :list)
                                         tenc: (tenc-opt #f)) => :void
  (using (b bank :- super-topm-bank)
    (let ((n (vector-length b.layers))
          (changed #f)
          (tot 0))
      (let lp ((i 0) (bs budgets))
        (when (and (fx< i n) (pair? bs))
          (let* ((s  (:- (vector-ref b.layers i) super-topm-layer-slot))
                 (ml (fxmax 2 (fxmin b.max-top-m (:- (car bs) :fixnum)))))
            (unless (fx= (super-topm-layer-slot-top-m s) ml)
              (set! (super-topm-layer-slot-top-m s) ml)
              (set! changed #t))
            (set! tot (fx+ tot ml)))
          (lp (fx+ i 1) (cdr bs))))
      (set! b.total-sparse-bgt tot)
      (when (and changed (graph-tape-encoder? tenc-opt))
        (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder)))))
  (void))

(def (super-topm-bank-reset-stats! (bank : super-topm-bank)) => :void
  (using (b bank :- super-topm-bank)
    (when (and (not b.freed?) (fx>= b.stats-bid 0))
      (gpu-prog-write-u32! b.prog b.stats-bid 0 b.zero-u32 4)))
  (void))

;; Synchronize all Global FP16 layers' `[K_min, K_max, K_mean]` envelopes in ONE
;; single batched Metal CB (O(1) dirty tail block per decode step!).
(def (super-topm-bank-sync-all! (bank : super-topm-bank) (seq-len : :fixnum)) => :list
  (using (b bank :- super-topm-bank)
    (set! b.active-seq-len seq-len)
    (let* ((n       (vector-length b.layers))
           (cur-ep  (gpu-prog-kv-write-epoch b.prog))
           (cur-cep (gpu-prog-kv-compaction-epoch b.prog)))
      (let lp ((i 0) (acts '()) (dirty '()))
        (if (fx>= i n)
          (let ((dirty-rev (reverse dirty))
                (acts-rev  (reverse acts)))
            (when (pair? dirty-rev)
              (let* ((dcnt (length dirty-rev))
                     (tape (make-u8vector (fx* dcnt +dev-disp-bytes+) 0)))
                (let pack-lp ((ds dirty-rev) (ci 0))
                  (when (pair? ds)
                    (let* ((item      (car ds))
                           (s         (:- (vector-ref item 0) super-topm-layer-slot))
                           (n-blocks  (:- (vector-ref item 2) :fixnum))
                           (start-blk (:- (vector-ref item 3) :fixnum))
                           (cnt       (:- (vector-ref item 4) :fixnum))
                           (cap-blks  (fxquotient (fx+ (super-topm-layer-slot-kv-cap s) 31) 32)))
                      (%pack-tg! tape ci b.p-env-mean cnt (super-topm-layer-slot-h-kv s) 128
                                 `((0 ,(%h-dev (super-topm-layer-slot-k-bid s)))
                                   (1 ,(%h-dev (super-topm-layer-slot-kmin-bid s)))
                                   (2 ,(%h-dev (super-topm-layer-slot-kmax-bid s)))
                                   (3 ,(%h-dev (super-topm-layer-slot-kmean-bid s)))
                                   (6 ,(%h-dev b.wave-ctrl-bid)))
                                 `((4 ,(u32s->u8v-le (list (super-topm-layer-slot-h-q s)
                                                          (super-topm-layer-slot-h-kv s)
                                                          seq-len
                                                          (super-topm-layer-slot-head-dim s))))
                                   (5 ,(u32s->u8v-le (list n-blocks cap-blks start-blk 0)))))
                      (pack-lp (cdr ds) (fx+ ci 1)))))
                (unless (%submit-and-wait! b.prog tape dcnt)
                  (error "super-topm-bank-sync-all!: batched GPU envelope sync failed" dcnt seq-len))
                (for-each
                  (lambda (item)
                    (using (s (vector-ref item 0) :- super-topm-layer-slot)
                      (let ((kind (vector-ref item 1)))
                        (set! s.bounds-epoch cur-ep)
                        (set! s.indexed-n-kv seq-len)
                        (if (eq? kind 'incremental)
                          (set! s.incremental-rebuilds (fx+ s.incremental-rebuilds 1))
                          (begin
                            (set! s.bounds-compaction-epoch cur-cep)
                            (set! s.full-rebuilds (fx+ s.full-rebuilds 1)))))))
                  dirty-rev)))
            acts-rev)
          (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
            (cond
              ((or (fx<= seq-len 0) (fx> seq-len s.kv-cap))
               (lp (fx+ i 1) (cons (cons i 'out-of-range) acts) dirty))
              ((and (fx= s.bounds-epoch cur-ep)
                    (fx= s.bounds-compaction-epoch cur-cep)
                    (fx= s.indexed-n-kv seq-len))
               (lp (fx+ i 1) (cons (cons i 'fresh) acts) dirty))
              ((and (fx= s.bounds-compaction-epoch cur-cep)
                    (fx>= s.indexed-n-kv 1)
                    (fx< s.indexed-n-kv seq-len))
               (let* ((n-blocks  (fxquotient (fx+ seq-len 31) 32))
                      (start-blk (fxarithmetic-shift-right (fxmax 0 (fx- s.indexed-n-kv 1)) 5))
                      (dirty-cnt (fx- n-blocks start-blk)))
                 (lp (fx+ i 1) (cons (cons i 'incremental) acts)
                     (cons (vector s 'incremental n-blocks start-blk dirty-cnt) dirty))))
              (else
               (let ((n-blocks (fxquotient (fx+ seq-len 31) 32)))
                 (lp (fx+ i 1) (cons (cons i 'full) acts)
                     (cons (vector s 'full n-blocks 0 n-blocks) dirty)))))))))))

(def (%write-wave-ctrl! (b : super-topm-bank) (seq-len : :fixnum) (batch : :fixnum := 1)) => :void
  (let* ((eff-b     (fxmax 1 batch))
         (pos0      (fxmax 0 (fx- seq-len eff-b)))
         (n-blks    (fxquotient (fx+ seq-len 31) 32))
         (hist-blks (fxarithmetic-shift-right pos0 5))
         (start-blk (if (fx> eff-b 1) hist-blks (fxarithmetic-shift-right (fxmax 0 (fx- seq-len 1)) 5)))
         (track-ok  (if (eq? b.routing-track 'star-causal-routed-top-m) 1 0))
         (wc        b.wave-ctrl-u32))
    (u32vector-set! wc 0 seq-len)
    (u32vector-set! wc 1 n-blks)
    (u32vector-set! wc 2 start-blk)
    (u32vector-set! wc 3 track-ok)
    (u32vector-set! wc 4 pos0)
    (u32vector-set! wc 5 hist-blks)
    (gpu-prog-write-u32! b.prog b.wave-ctrl-bid 0 wc 6)
    (void)))

;; Zero-stall wave preparation (`B = 1` AND batched `2 <= B <= 16`):
;;   - `B == 1`: steady-state writes 24 B into `wave-ctrl-bid` (`< 5 us`), ZERO extra CB.
;;   - `2 <= B <= 16`: ensures committed historical prefix `[0 .. (pos0 >> 5) * 32)` is
;;     indexed (never polluting envelopes with unverified speculative tokens!), then
;;     writes 24 B into `wave-ctrl-bid` so Stage-1 routes `[0 .. hist_blocks)` per row
;;     and Stage-2 attends `[tail_start .. t_lim(b))` unconditionally & causally!
(def (super-topm-bank-prepare-wave!
       (bank : super-topm-bank)
       (seq-len : :fixnum)
       (batch : :fixnum)
       tenc: (tenc-opt #f)) => :list
  (using (b bank :- super-topm-bank)
    (cond
      (b.freed?
       `((wave-mode . bank-freed-bypass) (batch . ,batch) (seq-len . ,seq-len)))
      ((fx> batch +super-topm-max-batch+)
       `((wave-mode . oversize-batch-bypass) (batch . ,batch) (seq-len . ,seq-len)))
      ((fx> batch 1)
       (let* ((n         (vector-length b.layers))
              (cur-ep    (gpu-prog-kv-write-epoch b.prog))
              (cur-cep   (gpu-prog-kv-compaction-epoch b.prog))
              (pos0      (fxmax 0 (fx- seq-len batch)))
              (hist-blks (fxarithmetic-shift-right pos0 5))
              (hist-end  (fxarithmetic-shift-left hist-blks 5))
              (need-sync?
                (and (fx> hist-end 0)
                     (let lp ((i 0))
                       (and (fx< i n)
                            (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
                              (or (fx<= s.indexed-n-kv 0)
                                  (not (fx= s.bounds-compaction-epoch cur-cep))
                                  (fx< s.indexed-n-kv hist-end)
                                  (fx> s.indexed-n-kv seq-len)
                                  (lp (fx+ i 1))))))))
              (actions (if need-sync? (super-topm-bank-sync-all! bank hist-end) '())))
         (set! b.active-seq-len seq-len)
         (set! b.active-batch batch)
         (do ((i 0 (fx+ i 1))) ((fx>= i n))
           (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
             (set! s.bounds-epoch cur-ep)
             (set! s.bounds-compaction-epoch cur-cep)))
         (%write-wave-ctrl! b seq-len batch)
         `((wave-mode . batch-super-topm-synced)
           (batch . ,batch) (seq-len . ,seq-len) (hist-blocks . ,hist-blks)
           (full-or-catchup-sync? . ,need-sync?) (tape-invalidated? . #f)
           (layer-actions . ,actions))))
      (else
       (let* ((n       (vector-length b.layers))
              (cur-ep  (gpu-prog-kv-write-epoch b.prog))
              (cur-cep (gpu-prog-kv-compaction-epoch b.prog))
              (need-sync?
                (let lp ((i 0))
                  (and (fx< i n)
                       (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
                         (or (fx<= s.indexed-n-kv 0)
                             (not (fx= s.bounds-compaction-epoch cur-cep))
                             (fx< seq-len s.indexed-n-kv)
                             (fx> seq-len (fx+ s.indexed-n-kv 1))
                             (lp (fx+ i 1)))))))
              (actions
                (if need-sync?
                  (super-topm-bank-sync-all! bank (fxmax 1 (fx- seq-len 1)))
                  '())))
         (set! b.active-seq-len seq-len)
         (set! b.active-batch 1)
         (do ((i 0 (fx+ i 1))) ((fx>= i n))
           (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
             (set! s.bounds-epoch cur-ep)
             (set! s.bounds-compaction-epoch cur-cep)
             (set! s.indexed-n-kv seq-len)))
         (%write-wave-ctrl! b seq-len 1)
         `((wave-mode . decode-super-topm-synced)
           (seq-len . ,seq-len)
           (full-or-catchup-sync? . ,need-sync?)
           (tape-invalidated? . #f)
           (layer-actions . ,actions)))))))

;; Zero-stall inter-wave Cross-Layer Water-Filling + Zero-Waste Budget Recycling
;; driven by `< 128 B` `layer_meta` GPU telemetry (`est_l1` per global layer).
;; Conserves `sum_l M_l == total-sparse-bgt` across sparse layers!
(def (super-topm-bank-rebalance-waterfill!
       (bank : super-topm-bank)
       m-min: (m-min : :fixnum := 4)
       tenc:  (tenc-opt #f)) => :list
  (using (b bank :- super-topm-bank)
    (let ((nl (vector-length b.layers)))
      (if (fx<= nl 1)
        '()
        (let ((l1s (make-f64vector nl 0.0)))
          ;; Read `< 16 B` per global layer (`[kept_mass, est_l1]` averaged across h_kv)
          (do ((i 0 (fx+ i 1))) ((fx>= i nl))
            (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
              (let* ((nf  (fx* s.h-kv 2))
                     (tmp (make-f32vector nf 0.0)))
                (gpu-prog-read-f32! b.prog s.meta-bid 0 tmp nf)
                (let ((skm 0.0) (sl1 0.0))
                  (do ((h 0 (fx+ h 1))) ((fx>= h s.h-kv))
                    (set! skm (fl+ skm (f32vector-ref tmp (fx* h 2))))
                    (set! sl1 (fl+ sl1 (f32vector-ref tmp (fx+ (fx* h 2) 1)))))
                  (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 s.h-kv)))))
                    (set! s.last-kept-mass (fl* skm inv))
                    (set! s.last-est-l1    (fl* sl1 inv))
                    (f64vector-set! l1s i s.last-est-l1))))))
          ;; Shift +1 slot from the sharpest compliant layer (`min est_l1`, `top_m > m-min`)
          ;; to the highest-error compliant layer (`max est_l1 <= tau_l1`, `top_m < max_top_m`),
          ;; strictly conserving `sum_l M_l == total-sparse-bgt`!
          (let ((donor -1) (donor-l1 9.0)
                (recv  -1) (recv-l1 -1.0))
            (do ((i 0 (fx+ i 1))) ((fx>= i nl))
              (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
                (let ((el1 (f64vector-ref l1s i)))
                  (when (and (fx> s.top-m m-min) (fl< el1 donor-l1))
                    (set! donor i) (set! donor-l1 el1))
                  (when (and (fx< s.top-m b.max-top-m) (fl<= el1 b.tau-l1) (fl> el1 recv-l1))
                    (set! recv i) (set! recv-l1 el1)))))
            (when (and (fx>= donor 0) (fx>= recv 0) (not (fx= donor recv))
                       (fl> (fl- recv-l1 donor-l1) 0.05))
              (let ((sd (:- (vector-ref b.layers donor) super-topm-layer-slot))
                    (sr (:- (vector-ref b.layers recv) super-topm-layer-slot)))
                (set! (super-topm-layer-slot-top-m sd) (fx- (super-topm-layer-slot-top-m sd) 1))
                (set! (super-topm-layer-slot-top-m sr) (fx+ (super-topm-layer-slot-top-m sr) 1))
                (when (graph-tape-encoder? tenc-opt)
                  (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))))
          (let lp ((i 0) (acc '()))
            (if (fx>= i nl)
              (reverse acc)
              (lp (fx+ i 1)
                  (cons (super-topm-layer-slot-top-m (:- (vector-ref b.layers i) super-topm-layer-slot))
                        acc)))))))))

(def (super-topm-bank-auto-pre-submit!
       (bank : super-topm-bank)
       (tenc : graph-tape-encoder)
       (B : :fixnum)
       (pos0 : :fixnum)
       (run-lm? : :boolean)) => :void
  (using (b bank :- super-topm-bank)
    (when (and (not b.freed?) run-lm? (fx>= B 1) (fx<= B +super-topm-max-batch+))
      (let ((seq-len (fx+ pos0 B)))
        (when (and (fx> b.waterfill-interval 0)
                   (fx> b.auto-waves 0)
                   (fx= (fxmodulo b.auto-waves b.waterfill-interval) 0)
                   (eq? b.routing-track 'star-causal-routed-top-m))
          (super-topm-bank-rebalance-waterfill! bank tenc: tenc))
        (when b.auto-sublinear?
          (super-topm-bank-apply-sublinear-budget! bank seq-len base-m: b.base-top-m tenc: tenc))
        (super-topm-bank-prepare-wave! bank seq-len B tenc: tenc)
        (set! b.auto-waves (fx+ b.auto-waves 1)))))
  (void))

;; Install Single-CB composable op-rewriter + automatic pre-submit hook on `tenc`.
(def (super-topm-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : super-topm-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev))))
    (using (b bank :- super-topm-bank)
      (graph-tape-set-pre-submit-hook!
        tenc 'super-topm-bank
        (lambda (enc _os _oe B pos0 run-lm? _akb)
          (super-topm-bank-auto-pre-submit! bank enc B pos0 run-lm?)))
      (graph-tape-set-op-rewriter!
        tenc
        (list 'super-topm-bank (vector-length b.layers) (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (let ((kind (u32vector-ref op 0)))
            (cond
              ((and (not b.freed?) (fx= kind +mg-op-gqa-attn+))
               (let ((slot (hash-get b.layers-by-op i)))
                 (if (not (super-topm-layer-slot? slot))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                   (using (s slot :- super-topm-layer-slot)
                     (let* ((cur-ep    (gpu-prog-kv-write-epoch b.prog))
                            (cur-cep   (gpu-prog-kv-compaction-epoch b.prog))
                            (seq-len   b.active-seq-len)
                            (n-blks    (fxquotient (fx+ seq-len 31) 32))
                            (pos0      (fxmax 0 (fx- seq-len B)))
                            (hist-blks (fxarithmetic-shift-right pos0 5))
                            (hist-end  (fxarithmetic-shift-left hist-blks 5))
                            (pso2      (%topm-pso-for-dim b s.head-dim))
                            (pso2b     (%topm-batch-pso-for-dim b s.head-dim))
                            (min-blks  (fx+ b.sink-blocks b.local-blocks))
                            (b1-ok?    (and (fx= B 1) (fx>= pso2 0) (fx> seq-len 0) (fx<= seq-len s.kv-cap)
                                            (fx= s.bounds-epoch cur-ep) (fx= s.bounds-compaction-epoch cur-cep)
                                            (fx= s.indexed-n-kv seq-len) (fx> n-blks min-blks)))
                            (bn-ok?    (and (fx>= B 2) (fx<= B +super-topm-max-batch+) (fx>= pso2b 0)
                                            (fx> seq-len 0) (fx<= seq-len s.kv-cap)
                                            (fx= s.bounds-epoch cur-ep) (fx= s.bounds-compaction-epoch cur-cep)
                                            (fx>= s.indexed-n-kv hist-end) (fx> hist-blks min-blks))))
                       (if (or b1-ok? bn-ok?)
                         (let* ((cap-blks   (fxquotient (fx+ s.kv-cap 31) 32))
                                (eff-cut    (if (fl<= b.cutoff-f32 0.0)
                                              0.0
                                              (flmax b.cutoff-f32
                                                     (super32-cumulative-cutoff
                                                       seq-len
                                                       base: +default-super32-cutoff-f32+
                                                       value-margin: b.value-margin-f32))))
                                (cut-u32    (f32->u32-bits eff-cut))
                                (beta-u32   (f32->u32-bits b.ucb-beta))
                                (tau-u32    (f32->u32-bits b.tau-l1))
                                (track-ok   (if (eq? b.routing-track 'star-causal-routed-top-m) 1 0))
                                (st1-pack   (fxior (fxarithmetic-shift-left (fxand s.gated-q #xFFFF) 16)
                                                   (fxand s.kept-stride #xFFFF)))
                                (st2-pack   (fxior (fxarithmetic-shift-left (fxand b.sink-blocks #xFFFF) 16)
                                                   (fxand b.local-blocks #xFFFF))))
                           (when b1-ok?
                             ;; Dispatch 1 (SAME CB, `B == 1`): O(1) 1-block tail `[K_min, K_max, K_mean]` update
                             (emit-tg!
                               b.p-env-mean 1 s.h-kv 1 128 1 1
                               `((0 ,(%h-dev s.k-bid)) (1 ,(%h-dev s.kmin-bid))
                                 (2 ,(%h-dev s.kmax-bid)) (3 ,(%h-dev s.kmean-bid))
                                 (6 ,(%h-dev b.wave-ctrl-bid)))
                               `((4 ,s.h-q ,s.h-kv 0 ,s.head-dim) (5 0 ,cap-blks #xFFFFFFFF 0))))
                           ;; Stage-1 (SAME CB, `B == 1` or `2 <= B <= 16`): per-row `'prob-sum` + `strict_fs` Gate
                           (emit-tg!
                             b.p-stage-one s.h-kv B 1 256 1 1
                             `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.kmean-bid))
                               (2 ,(%h-dev s.kmin-bid)) (3 ,(%h-dev s.kmax-bid))
                               (4 ,(%h-dev s.kept-bid)) (5 ,(%h-dev b.stats-bid))
                               (6 ,(%h-dev s.meta-bid)) (10 ,(%h-dev b.wave-ctrl-bid)))
                             `((7 ,s.h-q ,s.h-kv ,B ,s.head-dim)
                               (8 0 ,cap-blks ,s.top-m ,st1-pack)
                               (9 ,s.scale-u32 ,beta-u32 ,tau-u32 ,track-ok)))
                           ;; Stage-2 (SAME CB): Direct Sparse Top-M OR Zero-Overhead Exact `0-ULP` Fallback
                           (if b1-ok?
                             (emit-tg!
                               pso2 s.h-q 1 1 256 1 1
                               `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.k-bid))
                                 (2 ,(%h-dev s.v-bid)) (3 ,(%h-dev s.o-bid))
                                 (4 ,(%h-dev s.kmin-bid)) (5 ,(%h-dev s.kmax-bid))
                                 (6 ,(%h-dev b.stats-bid)) (10 ,(%h-dev s.kept-bid))
                                 (11 ,(%h-dev b.wave-ctrl-bid)))
                               `((7 ,s.h-q ,s.h-kv 0 ,s.kept-stride)
                                 (8 0 ,cap-blks ,s.gated-q ,st2-pack)
                                 (9 ,s.scale-u32 ,cut-u32)))
                             (emit-tg!
                               pso2b s.h-q B 1 256 1 1
                               `((0 ,(%h-dev s.q-bid)) (1 ,(%h-dev s.k-bid))
                                 (2 ,(%h-dev s.v-bid)) (3 ,(%h-dev s.o-bid))
                                 (4 ,(%h-dev (%active-plan-buf b.prog)))
                                 (5 ,(%h-dev s.kmin-bid))
                                 (6 ,(%h-dev b.stats-bid)) (10 ,(%h-dev s.kept-bid))
                                 (11 ,(%h-dev b.wave-ctrl-bid)) (12 ,(%h-dev s.kmax-bid)))
                               `((7 ,s.h-q ,s.h-kv ,B ,s.kept-stride)
                                 (8 0 ,cap-blks ,s.gated-q ,s.kv-cap)
                                 (9 ,s.scale-u32 ,cut-u32 ,st2-pack))))
                           (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                           1)
                         (if prev-fn (prev-fn i op B emit-tg! rem) 0)))))))
              (prev-fn (prev-fn i op B emit-tg! rem))
              (else 0))))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (super-topm-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (graph-tape-clear-pre-submit-hook! tenc)
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-super-topm-rewriter (tenc : graph-tape-encoder) (bank : super-topm-bank) thunk)
  (let ((prev (super-topm-bank-install-rewriter! tenc bank)))
    (try
      (thunk)
      (finally
        (super-topm-bank-restore-rewriter! tenc prev)))))

(def (super-topm-bank-stats (bank : super-topm-bank)) => :list
  (using (b bank :- super-topm-bank)
    (when (and (not b.freed?) (fx>= b.stats-bid 0))
      (gpu-prog-read-u32! b.prog b.stats-bid 0 b.stats-u32 4))
    (let* ((sk   (u32vector-ref b.stats-u32 0))
           (ev   (u32vector-ref b.stats-u32 1))
           (spw  (u32vector-ref b.stats-u32 2))
           (fbw  (u32vector-ref b.stats-u32 3))
           (tot  (fx+ sk ev))
           (srat (if (fx> tot 0) (fl/ (exact->inexact sk) (exact->inexact tot)) 0.0))
           (nl   (vector-length b.layers))
           (lstats
             (let lp ((i 0) (acc '()))
               (if (fx>= i nl)
                 (reverse acc)
                 (using (s (vector-ref b.layers i) :- super-topm-layer-slot)
                   (lp (fx+ i 1)
                       (cons `((layer-idx . ,s.layer-idx)
                               (top-m     . ,s.top-m)
                               (kept-mass . ,s.last-kept-mass)
                               (est-l1    . ,s.last-est-l1)
                               (waves     . ,s.rewritten-waves))
                             acc)))))))
      `((routing-track   . ,b.routing-track)
        (tau-l1          . ,b.tau-l1)
        (ucb-beta        . ,b.ucb-beta)
        (global-layers   . ,nl)
        (env-bytes       . ,b.total-env-bytes)
        (blocks-skipped  . ,sk)
        (blocks-eval     . ,ev)
        (kv-skip-ratio   . ,srat)
        (sparse-waves    . ,spw)
        (fallback-waves  . ,fbw)
        (layers          . ,lstats)))))
