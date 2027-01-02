;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass `O(tpb)` L1-Tiled Online-Softmax Attention Primitives,
;;; KV-Head-Parallel `M=1` Decode, Split-KV Parallel Online Decode (`SKV-1`),
;;; and Lock-Free Dataplane Telemetry (`runtime/inference-engine/tiled-online-attention.ss`).
;;;
;;; Strictly ZERO C/FFI, ZERO OS mutexes, `< 330` LOC.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-le-blit-to-f32vector!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 dot-f32/cell! axpy-f32/slice! softmax-f32/cell!
                 matvec-offset-batch-f32! matvec-rows-offset-batch-f32! row-block-shard-bounds)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        (only-in :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
                 metal-resident-fused-qkv!)
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool)

(export current-splitk-online-sdpa-enabled?
        tiled-attn-telemetry-reset!
        tiled-attn-telemetry-snapshot
        record-tiled-attn-wave!
        record-smp-m1-wave!
        record-ssm-scratch-reuse!
        record-ssm-head-par-wave!
        tiled-shard-lo
        tiled-decode-kv-block!
        tiled-online-softmax-step!
        materialized-gqa-sdpa-ref!
        tiled-headpar-online-sdpa!
        tiled-splitk-online-sdpa!
        batch-dispatch-fused-qkv!
        batch-dispatch-fused-gate-up!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Lock-Free Atomic Dataplane Telemetry & Mode Parameter ─────────────────

(def current-splitk-online-sdpa-enabled? (make-parameter #f))

(def *tiled-attn-waves*      (make-atomic-fxbox 0))
(def *splitk-decode-waves*   (make-atomic-fxbox 0))
(def *tiled-kv-blocks-read*  (make-atomic-fxbox 0))
(def *tiled-kv-blocks-saved* (make-atomic-fxbox 0))
(def *smp-m1-decode-waves*   (make-atomic-fxbox 0))
(def *ssm-scratch-reuses*    (make-atomic-fxbox 0))
(def *ssm-head-par-waves*    (make-atomic-fxbox 0))

(def (tiled-attn-telemetry-reset!)
  (atomic-fxbox-set! *tiled-attn-waves*      0 (memory-order relaxed))
  (atomic-fxbox-set! *splitk-decode-waves*   0 (memory-order relaxed))
  (atomic-fxbox-set! *tiled-kv-blocks-read*  0 (memory-order relaxed))
  (atomic-fxbox-set! *tiled-kv-blocks-saved* 0 (memory-order relaxed))
  (atomic-fxbox-set! *smp-m1-decode-waves*   0 (memory-order relaxed))
  (atomic-fxbox-set! *ssm-scratch-reuses*    0 (memory-order relaxed))
  (atomic-fxbox-set! *ssm-head-par-waves*    0 (memory-order relaxed))
  (void))

(def (tiled-attn-telemetry-snapshot)
  (list
    (cons 'tiled_attn_waves      (atomic-fxbox-ref *tiled-attn-waves*      (memory-order acquire)))
    (cons 'splitk_decode_waves   (atomic-fxbox-ref *splitk-decode-waves*   (memory-order acquire)))
    (cons 'tiled_kv_blocks_read  (atomic-fxbox-ref *tiled-kv-blocks-read*  (memory-order acquire)))
    (cons 'tiled_kv_blocks_saved (atomic-fxbox-ref *tiled-kv-blocks-saved* (memory-order acquire)))
    (cons 'smp_m1_decode_waves   (atomic-fxbox-ref *smp-m1-decode-waves*   (memory-order acquire)))
    (cons 'ssm_scratch_reuses    (atomic-fxbox-ref *ssm-scratch-reuses*    (memory-order acquire)))
    (cons 'ssm_head_par_waves    (atomic-fxbox-ref *ssm-head-par-waves*    (memory-order acquire)))))

(def (record-tiled-attn-wave! n-blks m-seq)
  (atomic-fxbox-fetch-add! *tiled-attn-waves* 1 (memory-order relaxed))
  (atomic-fxbox-fetch-add! *tiled-kv-blocks-read* n-blks (memory-order relaxed))
  (when (##fx> m-seq 1)
    (atomic-fxbox-fetch-add! *tiled-kv-blocks-saved*
                             (##fx* (##fx- m-seq 1) n-blks) (memory-order relaxed)))
  (void))

(def (record-smp-m1-wave!)
  (atomic-fxbox-fetch-add! *smp-m1-decode-waves* 1 (memory-order relaxed)) (void))

(def (record-ssm-scratch-reuse!)
  (atomic-fxbox-fetch-add! *ssm-scratch-reuses* 1 (memory-order relaxed)) (void))

(def (record-ssm-head-par-wave!)
  (atomic-fxbox-fetch-add! *ssm-head-par-waves* 1 (memory-order relaxed)) (void))

;; ── 2. Shared Online-Softmax Inner Primitives (`O(tpb)` L1 Tile, FP64 State) ─

(def (tiled-shard-lo total shards k)
  (cond ((##fx<= k 0) 0) ((##fx>= k shards) total) (else (##fxquotient (##fx* k total) shards))))

(def (tiled-decode-kv-block! arena seq bi si-lo si-hi lbase sb half-b kvdim kvdt
                             buf bpb k-fb v-fb k-tile v-tile head-only? kvh hd)
  (let* ((bid    (emmu-seq-block-at seq bi))
         (blen   (##u8vector-length buf))
         (okb?   (if (##fx>= bid 0) (begin (emmu-slab-read-bytes! arena bid buf 0 bpb) #t) #f))
         (koff   (##fx* kvh hd))
         (stride (if head-only? hd kvdim))
         (kbytes (##fxarithmetic-shift-left koff 2)))
    (let slp ((si si-lo))
      (when (##fx<= si si-hi)
        (let ((off (##fx+ lbase (##fx* si sb))) (dst (##fx* si stride)))
          (if (and okb? (##fx<= (##fx+ off sb) blen))
            (if (and head-only? (##fx= kvdt +dtype-f32+))
              (begin (u8-le-blit-to-f32vector! buf (##fx+ off kbytes) k-tile dst hd)
                     (u8-le-blit-to-f32vector! buf (##fx+ (##fx+ off half-b) kbytes) v-tile dst hd))
              (begin (forward-decode-vec-into! buf off k-tile dst kvdim kvdt)
                     (forward-decode-vec-into! buf (##fx+ off half-b) v-tile dst kvdim kvdt)))
            (let ((src-b (if head-only? kbytes 0))
                  (nb (##fxarithmetic-shift-left stride 2))
                  (db (##fxarithmetic-shift-left dst 2)))
              (##subu8vector-move! k-fb src-b (##fx+ src-b nb) k-tile db)
              (##subu8vector-move! v-fb src-b (##fx+ src-b nb) v-tile db))))
        (slp (##fx+ si 1))))
    (if okb? 1 0)))

(def (tiled-online-softmax-step! q qoff k-tile k-base v-tile v-base hd scale cap? acap
                                 bi-lay pos t st-m st-l st-o sidx o-base accv f32c)
  (declare (not safe))
  (let* ((s-raw (if (and bi-lay (not (oopp-attn.allows-key? bi-lay pos t))) -1e30
                  (begin (dot-f32/cell! q qoff k-tile k-base hd accv)
                         (let ((s0 (##fl* (##f64vector-ref accv 0) scale)))
                           (if cap? (##fl* acap (##fltanh (##fl/ s0 acap))) s0)))))
         (_q    (##f32vector-set! f32c 0 s-raw))
         (s     (##f32vector-ref f32c 0))
         (m     (##f64vector-ref st-m sidx))
         (l     (##f64vector-ref st-l sidx)))
    (if (##fl> s m)
      (let ((a (if (finite? m) (##flexp (##fl- m s)) 0.0)))
        (##f64vector-set! st-m sidx s)
        (##f64vector-set! st-l sidx (##fl+ (##fl* l a) 1.0))
        (let dlp ((d 0))
          (when (##fx< d hd)
            (let ((oi (##fx+ o-base d)))
              (##f64vector-set! st-o oi (##fl+ (##fl* (##f64vector-ref st-o oi) a)
                                               (##f32vector-ref v-tile (##fx+ v-base d)))))
            (dlp (##fx+ d 1)))))
      (let ((p (if (finite? m) (##flexp (##fl- s m)) 1.0)))
        (##f64vector-set! st-l sidx (##fl+ l p))
        (let dlp ((d 0))
          (when (##fx< d hd)
            (let ((oi (##fx+ o-base d)))
              (##f64vector-set! st-o oi (##fl+ (##f64vector-ref st-o oi)
                                               (##fl* p (##f32vector-ref v-tile (##fx+ v-base d))))))
            (dlp (##fx+ d 1))))))))

;; ── 3. Materialized Reference Oracle (Strictly for Benchmark & Precision Audit)

(def (materialized-gqa-sdpa-ref!
       arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt
       nh hd grp acap q k v attn-o row-sc)
  (forward-row-scratch-ensure-kv-slab! row-sc t-len kvdim)
  (using (s row-sc :- forward-row-scratch)
    (let* ((scores (:- s.scores :f32vector)) (probs (:- s.probs :f32vector))
           (k-slab (:- s.k-slab :f32vector)) (v-slab (:- s.v-slab :f32vector))
           (accv   (:- s.acc-cell :f64vector)) (scale (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (bi-lay (emuu-kv.seq-layout seq)) (bpb (emmu-slab-arena-bytes-per-block arena))
           (buf    (forward-row-scratch-ensure-blk! row-sc bpb)) (blen (##u8vector-length buf))
           (cap?   (##fl> acap 0.0)))
      (let tlp ((t t-lo) (last-bid -1) (have-buf? #f))
        (when (##fx<= t pos)
          (let* ((bi (##fxquotient t tpb)) (si (##fxmodulo t tpb)) (bid (emmu-seq-block-at seq bi))
                 (okb? (cond ((##fx< bid 0) #f) ((and have-buf? (##fx= bid last-bid)) #t)
                             (else (emmu-slab-read-bytes! arena bid buf 0 bpb) #t)))
                 (off (##fx+ lbase (##fx* si sb))) (dst (##fx* (##fx- t t-lo) kvdim)))
            (if (and okb? (##fx<= (##fx+ off sb) blen))
              (begin (forward-decode-vec-into! buf off k-slab dst kvdim kvdt)
                     (forward-decode-vec-into! buf (##fx+ off half-b) v-slab dst kvdim kvdt))
              (let ((nb (##fxarithmetic-shift-left kvdim 2)) (db (##fxarithmetic-shift-left dst 2)))
                (##subu8vector-move! k 0 nb k-slab db) (##subu8vector-move! v 0 nb v-slab db)))
            (tlp (##fx+ t 1) (if okb? bid -1) okb?))))
      (let hlp ((h 0))
        (when (##fx< h nh)
          (let* ((qoff (##fx* h hd)) (koff (##fx* (##fxquotient h grp) hd)))
            (let tlp ((i 0))
              (when (##fx< i t-len)
                (if (and bi-lay (not (oopp-attn.allows-key? bi-lay pos (##fx+ t-lo i))))
                  (##f32vector-set! scores i -1e30)
                  (begin (dot-f32/cell! q qoff k-slab (##fx+ (##fx* i kvdim) koff) hd accv)
                         (let ((s0 (##fl* (##f64vector-ref accv 0) scale)))
                           (##f32vector-set! scores i (if cap? (##fl* acap (##fltanh (##fl/ s0 acap))) s0)))))
                (tlp (##fx+ i 1))))
            (softmax-f32/cell! scores 0 probs 0 t-len accv)
            (let tlp ((i 0))
              (when (##fx< i t-len)
                (axpy-f32/slice! probs i v-slab (##fx+ (##fx* i kvdim) koff) attn-o qoff hd)
                (tlp (##fx+ i 1)))))
          (hlp (##fx+ h 1))))))
  (void))

;; ── 4. KV-Head-Parallel `M=1` Online-Softmax Attention (`0-ULP` Exact) ───────

(def (tiled-headpar-online-sdpa!
       bc pool eff-w arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt
       nh nkv hd grp acap q k v attn-o ser-sc)
  (if (or (not (and arena (##fx> sb 0))) (not (batch-smp-pool? pool))
          (##fx< eff-w 2) (##fx< nkv 2) (##fx< t-len 32))
    (forward-gqa-slab-sdpa!
      arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt nh hd grp acap q k v attn-o ser-sc)
    (let* ((bpb (emmu-slab-arena-bytes-per-block arena)) (scale (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (cap? (##fl> acap 0.0)) (bi-lay (emuu-kv.seq-layout seq))
           (blk-lo (##fxquotient t-lo tpb)) (blk-hi (##fxquotient pos tpb))
           (f32? (##fx= kvdt +dtype-f32+)) (n-w (fxmin eff-w nkv)))
      (batch-pool-dispatch! bc pool n-w
        (lambda (w sc)
          (let* ((kvh-lo (tiled-shard-lo nkv n-w w)) (kvh-hi (tiled-shard-lo nkv n-w (##fx+ w 1)))
                 (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc))
                 (buf (forward-row-scratch-ensure-blk! rsc bpb)) (tile-w (if f32? hd kvdim)))
            (forward-row-scratch-ensure-kv-slab! rsc tpb tile-w)
            (using (s rsc :- forward-row-scratch)
              (let* ((k-tile (:- s.k-slab :f32vector)) (v-tile (:- s.v-slab :f32vector))
                     (accv (:- s.acc-cell :f64vector)) (f32c (make-f32vector 1 0.0)) (st-m (make-f64vector grp -inf.0))
                     (st-l (make-f64vector grp 0.0)) (st-o (make-f64vector (##fx* grp hd) 0.0)))
                (let klp ((kvh kvh-lo))
                  (when (##fx< kvh kvh-hi)
                    (let ((h0 (##fx* kvh grp)) (koff (if f32? 0 (##fx* kvh hd))))
                      (let ilp ((g 0)) (when (##fx< g grp) (##f64vector-set! st-m g -inf.0) (##f64vector-set! st-l g 0.0) (ilp (##fx+ g 1))))
                      (let zlp ((i 0)) (when (##fx< i (##fx* grp hd)) (##f64vector-set! st-o i 0.0) (zlp (##fx+ i 1))))
                      (let blp ((bi blk-lo))
                        (when (##fx<= bi blk-hi)
                          (let* ((bt0 (##fx* bi tpb))
                                 (si-lo (if (##fx> t-lo bt0) (##fx- t-lo bt0) 0))
                                 (si-hi (let ((rem (##fx- pos bt0))) (if (##fx< rem (##fx- tpb 1)) rem (##fx- tpb 1)))))
                            (tiled-decode-kv-block!
                              arena seq bi si-lo si-hi lbase sb half-b kvdim kvdt buf bpb k v k-tile v-tile f32? kvh hd)
                            (let glp ((g 0))
                              (when (##fx< g grp)
                                (let* ((qoff (##fx* (##fx+ h0 g) hd)) (o-base (##fx* g hd)))
                                  (let slp ((si si-lo))
                                    (when (##fx<= si si-hi)
                                      (let ((kv-b (##fx+ (##fx* si tile-w) koff)))
                                        (tiled-online-softmax-step!
                                          q qoff k-tile kv-b v-tile kv-b hd scale cap? acap
                                          bi-lay pos (##fx+ bt0 si) st-m st-l st-o g o-base accv f32c))
                                      (slp (##fx+ si 1)))))
                                (glp (##fx+ g 1)))))
                          (blp (##fx+ bi 1))))
                      (let flp ((g 0))
                        (when (##fx< g grp)
                          (let* ((qoff (##fx* (##fx+ h0 g) hd)) (o-base (##fx* g hd))
                                 (lv (##f64vector-ref st-l g)) (inv-l (if (##fl> lv 0.0) (##fl/ 1.0 lv) 0.0)))
                            (let dlp ((d 0))
                              (when (##fx< d hd)
                                (##f32vector-set! attn-o (##fx+ qoff d) (##fl* (##f64vector-ref st-o (##fx+ o-base d)) inv-l))
                                (dlp (##fx+ d 1)))))
                          (flp (##fx+ g 1)))))
                    (klp (##fx+ kvh 1)))))))))))
  (void))

;; ── 5. Split-KV Parallel Online-Softmax Decode (`SKV-1`) ─────────────────────

(def (tiled-splitk-online-sdpa!
       bc pool eff-w arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt
       nh nkv hd grp acap q k v attn-o ser-sc)
  (let* ((blk-lo (##fxquotient t-lo tpb)) (blk-hi (##fxquotient pos tpb))
         (n-blks (##fx+ (##fx- blk-hi blk-lo) 1)))
    (if (or (not (and arena (##fx> sb 0))) (not (batch-smp-pool? pool)) (##fx< eff-w 2) (##fx< n-blks 2))
      (tiled-headpar-online-sdpa!
        bc pool eff-w arena seq pos t-lo t-len lbase sb half-b tpb kvdim kvdt nh nkv hd grp acap q k v attn-o ser-sc)
      (let* ((n-sh (fxmin eff-w n-blks)) (bpb (emmu-slab-arena-bytes-per-block arena))
             (scale (fl/ 1.0 (flsqrt (exact->inexact hd)))) (cap? (##fl> acap 0.0))
             (bi-lay (emuu-kv.seq-layout seq))
             (part-m (make-f64vector (##fx* n-sh nh) -inf.0))
             (part-l (make-f64vector (##fx* n-sh nh) 0.0))
             (part-o (make-f64vector (##fx* n-sh nh hd) 0.0)))
        (atomic-fxbox-fetch-add! *splitk-decode-waves* 1 (memory-order relaxed))
        (batch-pool-dispatch! bc pool n-sh
          (lambda (sh sc)
            (let* ((s-lo (##fx+ blk-lo (tiled-shard-lo n-blks n-sh sh)))
                   (s-hi (##fx+ blk-lo (tiled-shard-lo n-blks n-sh (##fx+ sh 1))))
                   (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc))
                   (buf (forward-row-scratch-ensure-blk! rsc bpb)) (sh-h0 (##fx* sh nh)))
              (forward-row-scratch-ensure-kv-slab! rsc tpb kvdim)
              (using (s rsc :- forward-row-scratch)
                (let ((k-tile (:- s.k-slab :f32vector)) (v-tile (:- s.v-slab :f32vector))
                      (accv (:- s.acc-cell :f64vector)) (f32c (make-f32vector 1 0.0)))
                  (let blp ((bi s-lo))
                    (when (##fx< bi s-hi)
                      (let* ((bt0 (##fx* bi tpb))
                             (si-lo (if (##fx> t-lo bt0) (##fx- t-lo bt0) 0))
                             (si-hi (let ((rem (##fx- pos bt0))) (if (##fx< rem (##fx- tpb 1)) rem (##fx- tpb 1)))))
                        (tiled-decode-kv-block!
                          arena seq bi si-lo si-hi lbase sb half-b kvdim kvdt buf bpb k v k-tile v-tile #f 0 hd)
                        (let hlp ((h 0))
                          (when (##fx< h nh)
                            (let* ((qoff (##fx* h hd)) (koff (##fx* (##fxquotient h grp) hd))
                                   (sidx (##fx+ sh-h0 h)) (o-base (##fx* sidx hd)))
                              (let slp ((si si-lo))
                                (when (##fx<= si si-hi)
                                  (let ((kv-b (##fx+ (##fx* si kvdim) koff)))
                                    (tiled-online-softmax-step!
                                      q qoff k-tile kv-b v-tile kv-b hd scale cap? acap
                                      bi-lay pos (##fx+ bt0 si) part-m part-l part-o sidx o-base accv f32c))
                                  (slp (##fx+ si 1)))))
                            (hlp (##fx+ h 1)))))
                      (blp (##fx+ bi 1)))))))))
        ;; Exact FP64 Log-Sum-Exp Reduction across `n-sh` disjoint KV-block shards.
        (let hlp ((h 0))
          (when (##fx< h nh)
            (let* ((qoff (##fx* h hd))
                   (max-m (let mlp ((sh 0) (mx -inf.0))
                            (if (##fx>= sh n-sh) mx
                              (let ((mv (##f64vector-ref part-m (##fx+ (##fx* sh nh) h))))
                                (mlp (##fx+ sh 1) (if (##fl> mv mx) mv mx))))))
                   (sum-l (let llp ((sh 0) (acc 0.0))
                            (if (##fx>= sh n-sh) acc
                              (let* ((sidx (##fx+ (##fx* sh nh) h))
                                     (mv (##f64vector-ref part-m sidx)) (lv (##f64vector-ref part-l sidx)))
                                (llp (##fx+ sh 1) (if (and (finite? mv) (##fl> lv 0.0))
                                                    (##fl+ acc (##fl* lv (##flexp (##fl- mv max-m)))) acc))))))
                   (inv-l (if (##fl> sum-l 0.0) (##fl/ 1.0 sum-l) 0.0)))
              (let dlp ((d 0))
                (when (##fx< d hd)
                  (let ((acc (let slp ((sh 0) (s 0.0))
                               (if (##fx>= sh n-sh) s
                                 (let* ((sidx (##fx+ (##fx* sh nh) h)) (mv (##f64vector-ref part-m sidx)))
                                   (slp (##fx+ sh 1)
                                        (if (finite? mv)
                                          (##fl+ s (##fl* (##f64vector-ref part-o (##fx+ (##fx* sidx hd) d))
                                                          (##flexp (##fl- mv max-m)))) s)))))))
                    (##f32vector-set! attn-o (##fx+ qoff d) (##fl* acc inv-l)))
                  (dlp (##fx+ d 1)))))
            (hlp (##fx+ h 1)))))))
  (void))

;; ── 6. Single-Barrier Fused QKV & Gate+Up Projections (Amdahl Work-Floor) ────

;; Computes `Q = wq·X`, `K = wk·X`, and `V = wv·X` (or `V = K`) in ONE SMP
;; wakeup instead of 3, avoiding barrier tax when total MACs < 131,072.
(def (batch-dispatch-fused-qkv! bc pool eff-w wq wk wv k-eq-v xb-v q-v k-v v-v m qdim kvdim hdim ser-mc)
  (unless (metal-resident-fused-qkv! wq wk wv k-eq-v xb-v q-v k-v v-v m qdim kvdim hdim)
    (let ((work (* (+ qdim kvdim (if k-eq-v 0 kvdim)) hdim m)))
      (if (and (batch-smp-pool? pool) (fx>= eff-w 2) (>= work 131072))
        (let ((n-sh (fxmin eff-w (fxmax 1 (fxmin qdim kvdim)))))
          (batch-pool-dispatch! bc pool n-sh
            (lambda (s sc)
              (let ((cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
                (let-values (((qlo qhi) (row-block-shard-bounds qdim n-sh s)))
                  (when (fx< qlo qhi)
                    (matvec-rows-offset-batch-f32! wq 0 xb-v q-v m hdim qlo qhi cell)))
                (let-values (((klo khi) (row-block-shard-bounds kvdim n-sh s)))
                  (when (fx< klo khi)
                    (matvec-rows-offset-batch-f32! wk 0 xb-v k-v m hdim klo khi cell)
                    (if k-eq-v
                      (let plp ((p 0))
                        (when (##fx< p m)
                          (let ((kp (vector-ref k-v p)) (vp (vector-ref v-v p)))
                            (let clp ((i klo))
                              (when (##fx< i khi)
                                (##f32vector-set! vp i (##f32vector-ref kp i))
                                (clp (##fx+ i 1)))))
                          (plp (##fx+ p 1))))
                      (matvec-rows-offset-batch-f32! wv 0 xb-v v-v m hdim klo khi cell))))))))
        (begin
          (matvec-offset-batch-f32! wq 0 xb-v q-v m qdim hdim ser-mc)
          (matvec-offset-batch-f32! wk 0 xb-v k-v m kvdim hdim ser-mc)
          (if k-eq-v
            (let plp ((p 0))
              (when (##fx< p m)
                (let ((kp (vector-ref k-v p)) (vp (vector-ref v-v p)))
                  (let clp ((i 0))
                    (when (##fx< i kvdim)
                      (##f32vector-set! vp i (##f32vector-ref kp i))
                      (clp (##fx+ i 1)))))
                (plp (##fx+ p 1))))
            (matvec-offset-batch-f32! wv 0 xb-v v-v m kvdim hdim ser-mc))))))
  (void))

;; Computes `gate = wg·X` and `up = wu·X` in ONE SMP wakeup (2x fewer barriers!).
(def (batch-dispatch-fused-gate-up! bc pool eff-w wg wu xb-v gv uv m fdim hdim ser-mc)
  (let ((work (* (* 2 fdim) hdim m)))
    (if (and (batch-smp-pool? pool) (fx>= eff-w 2) (fx>= fdim 32) (>= work 131072))
      (let ((n-sh (fxmin eff-w fdim)))
        (batch-pool-dispatch! bc pool n-sh
          (lambda (s sc)
            (let ((cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
              (let-values (((lo hi) (row-block-shard-bounds fdim n-sh s)))
                (when (fx< lo hi)
                  (matvec-rows-offset-batch-f32! wg 0 xb-v gv m hdim lo hi cell)
                  (matvec-rows-offset-batch-f32! wu 0 xb-v uv m hdim lo hi cell)))))))
      (begin
        (matvec-offset-batch-f32! wg 0 xb-v gv m fdim hdim ser-mc)
        (matvec-offset-batch-f32! wu 0 xb-v uv m fdim hdim ser-mc))))
  (void))
