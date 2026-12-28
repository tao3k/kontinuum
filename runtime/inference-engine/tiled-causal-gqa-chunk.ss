;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 2D `B_r × B_c` Block-Tiled Causal Chunked Online-Softmax Attention (`TOA-1`)
;;; (`runtime/inference-engine/tiled-causal-gqa-chunk.ss`).
;;;
;;; Streams each physical EMUU-KV block ONCE per KV head group across all
;;; `m_seq` causal query tokens (`M×` fewer KV arena reads & decodes, strictly
;;; `O(tpb)` L1 tile scratch, `0-ULP` bit-exact with `M=1` online attention).
;;; Strictly ZERO C/FFI, ZERO OS mutexes, `< 190` LOC.

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention)

(export tiled-online-causal-gqa-chunk!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%tiled-one-seq-kvh-range!
       arena seq ps-vec m-seq rows p-idxs q-v k-v v-v ao-v
       lbase sb half-b tpb kvdim kvdt nh hd grp sw acap
       kvh-lo kvh-hi rsc record-reads?)
  (let* ((bpb    (emmu-slab-arena-bytes-per-block arena))
         (scale  (fl/ 1.0 (flsqrt (exact->inexact hd))))
         (cap?   (##fl> acap 0.0))
         (bi-lay (emuu-kv.seq-layout seq))
         (f32?   (##fx= kvdt +dtype-f32+))
         (tile-w (if f32? hd kvdim))
         (pos-v  (make-s32vector m-seq 0))
         (tlo-v  (make-s32vector m-seq 0))
         (min-tl 0) (max-po 0))
    (let ilp ((qi 0))
      (when (##fx< qi m-seq)
        (let* ((p   (##s32vector-ref ps-vec qi))
               (pos (batch-row-pos (vector-ref rows (vector-ref p-idxs p))))
               (tlo (if (and (##fx> sw 0) (##fx>= pos sw)) (##fx+ (##fx- pos sw) 1) 0)))
          (##s32vector-set! pos-v qi pos)
          (##s32vector-set! tlo-v qi tlo)
          (when (or (##fx= qi 0) (##fx< tlo min-tl)) (set! min-tl tlo))
          (when (or (##fx= qi 0) (##fx> pos max-po)) (set! max-po pos)))
        (ilp (##fx+ qi 1))))
    (let* ((blk-lo (##fxquotient min-tl tpb))
           (blk-hi (##fxquotient max-po tpb))
           (n-blks (##fx+ (##fx- blk-hi blk-lo) 1))
           (buf    (forward-row-scratch-ensure-blk! rsc bpb))
           (ng-q   (##fx* m-seq grp))
           (st-m   (make-f64vector ng-q -inf.0))
           (st-l   (make-f64vector ng-q 0.0))
           (st-o   (make-f64vector (##fx* ng-q hd) 0.0))
           (k-fb   (vector-ref k-v (##s32vector-ref ps-vec (##fx- m-seq 1))))
           (v-fb   (vector-ref v-v (##s32vector-ref ps-vec (##fx- m-seq 1)))))
      (when record-reads?
        (record-tiled-attn-wave! n-blks m-seq))
      (forward-row-scratch-ensure-kv-slab! rsc tpb tile-w)
      (using (s rsc :- forward-row-scratch)
        (let ((k-tile (:- s.k-slab :f32vector))
              (v-tile (:- s.v-slab :f32vector))
              (accv   (:- s.acc-cell :f64vector))
              (f32c   (make-f32vector 1 0.0)))
          (let klp ((kvh kvh-lo))
            (when (##fx< kvh kvh-hi)
              (let ((h0 (##fx* kvh grp)) (koff (if f32? 0 (##fx* kvh hd))))
                (let zlp ((i 0))
                  (when (##fx< i ng-q)
                    (##f64vector-set! st-m i -inf.0) (##f64vector-set! st-l i 0.0)
                    (zlp (##fx+ i 1))))
                (let olp ((i 0))
                  (when (##fx< i (##fx* ng-q hd))
                    (##f64vector-set! st-o i 0.0) (olp (##fx+ i 1))))
                (let blp ((bi blk-lo))
                  (when (##fx<= bi blk-hi)
                    (let* ((bt0 (##fx* bi tpb)) (bt1 (##fx+ bt0 (##fx- tpb 1)))
                           (si-lo (if (##fx> min-tl bt0) (##fx- min-tl bt0) 0))
                           (si-hi (if (##fx< max-po bt1) (##fx- max-po bt0) (##fx- tpb 1))))
                      (tiled-decode-kv-block!
                        arena seq bi si-lo si-hi lbase sb half-b kvdim kvdt
                        buf bpb k-fb v-fb k-tile v-tile f32? kvh hd)
                      (let qlp ((qi 0))
                        (when (##fx< qi m-seq)
                          (let ((qpos (##s32vector-ref pos-v qi))
                                (qtlo (##s32vector-ref tlo-v qi)))
                            (when (and (##fx<= bt0 qpos) (##fx>= bt1 qtlo))
                              (let* ((p (##s32vector-ref ps-vec qi)) (qp (vector-ref q-v p))
                                     (q-s0 (if (##fx> qtlo bt0) (##fx- qtlo bt0) 0))
                                     (q-s1 (if (##fx< qpos bt1) (##fx- qpos bt0) (##fx- tpb 1))))
                                (let glp ((g 0))
                                  (when (##fx< g grp)
                                    (let* ((qoff (##fx* (##fx+ h0 g) hd))
                                           (sidx (##fx+ (##fx* qi grp) g))
                                           (o-base (##fx* sidx hd)))
                                      (let slp ((si q-s0))
                                        (when (##fx<= si q-s1)
                                          (let ((kv-b (##fx+ (##fx* si tile-w) koff)))
                                            (tiled-online-softmax-step!
                                              qp qoff k-tile kv-b v-tile kv-b hd scale cap? acap
                                              bi-lay qpos (##fx+ bt0 si) st-m st-l st-o sidx o-base accv f32c))
                                          (slp (##fx+ si 1)))))
                                    (glp (##fx+ g 1)))))))
                          (qlp (##fx+ qi 1)))))
                    (blp (##fx+ bi 1))))
                (let qlp ((qi 0))
                  (when (##fx< qi m-seq)
                    (let ((ao (vector-ref ao-v (##s32vector-ref ps-vec qi))))
                      (let glp ((g 0))
                        (when (##fx< g grp)
                          (let* ((qoff (##fx* (##fx+ h0 g) hd))
                                 (sidx (##fx+ (##fx* qi grp) g))
                                 (o-base (##fx* sidx hd))
                                 (lv (##f64vector-ref st-l sidx))
                                 (inv-l (if (##fl> lv 0.0) (##fl/ 1.0 lv) 0.0)))
                            (let dlp ((d 0))
                              (when (##fx< d hd)
                                (##f32vector-set! ao (##fx+ qoff d)
                                  (##fl* (##f64vector-ref st-o (##fx+ o-base d)) inv-l))
                                (dlp (##fx+ d 1)))))
                          (glp (##fx+ g 1)))))
                    (qlp (##fx+ qi 1)))))
              (klp (##fx+ kvh 1))))))))
  (void))

(def (tiled-online-causal-gqa-chunk!
       bc pool eff-w groups ng rows p-idxs q-v k-v v-v ao-v
       lbase sb half-b tpb kvdim kvdt nh nkv hd grp sw acap ser-sc)
  (let ((zero-ao! (lambda (ps)
                    (let ((qdim (##fx* nh hd)))
                      (for-each (lambda (p)
                                  (let ((ao (vector-ref ao-v p)))
                                    (let zlp ((i 0))
                                      (when (##fx< i qdim)
                                        (##f32vector-set! ao i 0.0)
                                        (zlp (##fx+ i 1))))))
                                ps)))))
    (if (and (##fx= ng 1) (batch-smp-pool? pool) (##fx>= eff-w 2) (##fx>= nkv 2))
      (let* ((cell (vector-ref groups 0)) (seq (car cell)) (ps (cdr cell))
             (arena (and (emmu-seq? seq) (emmu-seq-arena seq)))
             (m-seq (length ps)) (ps-vec (make-s32vector m-seq 0)))
        (zero-ao! ps)
        (let flp ((xs ps) (i 0))
          (when (pair? xs) (##s32vector-set! ps-vec i (car xs)) (flp (cdr xs) (##fx+ i 1))))
        (if (and arena (##fx> sb 0))
          (let ((n-w (fxmin eff-w nkv)))
            (batch-pool-dispatch! bc pool n-w
              (lambda (w sc)
                (let ((kvh-lo (tiled-shard-lo nkv n-w w))
                      (kvh-hi (tiled-shard-lo nkv n-w (##fx+ w 1)))
                      (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
                  (%tiled-one-seq-kvh-range!
                    arena seq ps-vec m-seq rows p-idxs q-v k-v v-v ao-v
                    lbase sb half-b tpb kvdim kvdt nh hd grp sw acap
                    kvh-lo kvh-hi rsc (##fx= w 0))))))
          (for-each
            (lambda (p)
              (let* ((r (vector-ref rows (vector-ref p-idxs p))) (pos (batch-row-pos r))
                     (t-lo (if (and (fx> sw 0) (fx>= pos sw)) (fx+ (fx- pos sw) 1) 0)))
                (forward-gqa-slab-sdpa!
                  arena seq pos t-lo (fx+ (fx- pos t-lo) 1) lbase sb half-b tpb kvdim kvdt
                  nh hd grp acap (vector-ref q-v p) (vector-ref k-v p) (vector-ref v-v p)
                  (vector-ref ao-v p) ser-sc)))
            ps)))
      (batch-pool-dispatch! bc pool ng
        (lambda (gi sc)
          (let* ((cell (vector-ref groups gi)) (seq (car cell)) (ps (cdr cell))
                 (arena (and (emmu-seq? seq) (emmu-seq-arena seq)))
                 (m-seq (length ps)) (ps-vec (make-s32vector m-seq 0))
                 (rsc (if sc (batch-smp-worker-scratch-row-sc sc) ser-sc)))
            (zero-ao! ps)
            (let flp ((xs ps) (i 0))
              (when (pair? xs) (##s32vector-set! ps-vec i (car xs)) (flp (cdr xs) (##fx+ i 1))))
            (if (and arena (##fx> sb 0))
              (%tiled-one-seq-kvh-range!
                arena seq ps-vec m-seq rows p-idxs q-v k-v v-v ao-v
                lbase sb half-b tpb kvdim kvdt nh hd grp sw acap 0 nkv rsc #t)
              (for-each
                (lambda (p)
                  (let* ((r (vector-ref rows (vector-ref p-idxs p))) (pos (batch-row-pos r))
                         (t-lo (if (and (fx> sw 0) (fx>= pos sw)) (fx+ (fx- pos sw) 1) 0)))
                    (forward-gqa-slab-sdpa!
                      arena seq pos t-lo (fx+ (fx- pos t-lo) 1) lbase sb half-b tpb kvdim kvdt
                      nh hd grp acap (vector-ref q-v p) (vector-ref k-v p) (vector-ref v-v p)
                      (vector-ref ao-v p) rsc)))
                ps)))))))
  (void))
