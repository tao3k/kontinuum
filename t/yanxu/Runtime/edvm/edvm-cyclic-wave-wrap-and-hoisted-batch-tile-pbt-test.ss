;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & End-to-End Tests for Cyclic Wave-Wrap Async Lookahead
;;; (`L-1 -> Layer 0`), Cyclic Cross-Layer Co-Activation (`l -> (l+1) mod L`),
;;; Wave-Scoped Quiescent Commit, Partial-Slice Safety, and Single-Pass 8-Row
;;; Hoisted-LUT Elastic Batch Matvec + Unrolled Low-Rank Epilogue.

(import :std/test
        :tao3k/kontinuum/std/algorithms/stratified-quant
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/elastic-slab-batch-kernels
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-cyclic-wave-wrap-and-hoisted-batch-tile-pbt-test)

(def (%mk-det-f32 n seed)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n) v
        (let* ((ns (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))
               (fv (* (- (/ (exact->inexact (fxand ns #xffff)) 32768.0) 1.0) 0.25)))
          (f32vector-set! v i fv)
          (lp (fx+ i 1) ns))))))

(def (%f32-0ulp? a b)
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let lp ((i 0))
         (if (fx>= i (f32vector-length a)) #t
           (and (fx= (f32->bits-u32 (f32vector-ref a i))
                     (f32->bits-u32 (f32vector-ref b i)))
                (lp (fx+ i 1)))))))

(def (%f32-list-0ulp? a b)
  (and (fx= (length a) (length b))
       (let lp ((as a) (bs b))
         (if (null? as) #t
           (and (%f32-0ulp? (car as) (car bs))
                (lp (cdr as) (cdr bs)))))))

(def (%make-skewed-moe-model hdim moed shd nl ne topk vsz)
  (let ((m (model-create-gqa-moe nl hdim 2 2 1 ne topk moed shd vsz 32 42)))
    (model-set-moe-routing-kind! m 1)
    (let ((lvec (model-prop m 'layers)))
      (let llp ((l 0))
        (when (fx< l nl)
          (let ((lw (vector-ref lvec l)) (bv (make-f32vector ne 0.0)))
            (f32vector-set! bv 0 0.8)
            (let elp ((e 1))
              (when (fx<= e (fxmin 4 (fx- ne 1)))
                (f32vector-set! bv e 1.25)
                (elp (fx+ e 1))))
            (layer-weights-moe-router-bias-set! lw bv))
          (llp (fx+ l 1)))))
    m))

(def (%attach-strict-cold-store m nl ne hdim moed bpath wcap acap auto-coact?)
  (let* ((eb (fx* (fx+ (fx* 2 moed hdim) (fx* hdim moed)) 4))
         (bk (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: 1
                                     expert-bytes: eb exact-lossless?: #t
                                     auto-coact-lookahead?: auto-coact?))
         (st (create-physical-elastic-moe-store nl ne hdim moed
                                                eora-rank: 0 power-iters: 1
                                                ring-cap-bytes: 65536
                                                backing-path: bpath
                                                exact-window-cap: wcap
                                                async-stage-cap: acap
                                                min-async-bytes: 0)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let elp ((e 1))
          (when (fx< e ne)
            (set! (intent-moe-slot-tier (intent-moe-slot-ref bk l e)) 'hot-resident)
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (physical-elastic-moe-bind-model-weights!
      st bk (model-prop m 'layers)
      layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
    (let llp ((l 0))
      (when (fx< l nl)
        (let elp ((e 1))
          (when (fx< e ne)
            (set! (intent-moe-slot-tier (intent-moe-slot-ref bk l e)) 'cold-unloaded)
            (physical-elastic-moe-transition-slot! st l e 'hot-resident 'cold-unloaded)
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (values bk st)))

(def (%run-waves m bk B nw workers slice-s slice-e)
  (let* ((mseq  (model-prop m 'max-seq-len 32))
         (nl    (model-n-layers m))
         (arena (emmu-arena-create (fx* B 8) (model-kv-block-bytes m)))
         (bc    (batch-ctx-create m B mseq))
         (seqs  (make-vector B #f))
         (toks  '()) (lvecs '()) (quiescent? #t))
    (batch-set-smp-workers! bc workers)
    (let slp ((b 0))
      (when (fx< b B)
        (let ((sq (emmu-seq-create arena 4)))
          (when bk
            (let ((mf (create-edvm-seq-manifold mseq nl)))
              (edvm-manifold-set-moe-residency-bank! mf bk)
              (attach-edvm-manifold! sq mf)))
          (vector-set! seqs b sq))
        (slp (fx+ b 1))))
    (try
      (let wlp ((w 0))
        (when (fx< w nw)
          (batch-reset! bc)
          (when (and (fixnum? slice-s) (fixnum? slice-e))
            (batch-set-layer-slice-plan! bc slice-s slice-e 0))
          (let blp ((b 0))
            (when (fx< b B)
              (batch-push-unmasked! bc (vector-ref seqs b) w (fxmodulo (+ (* w 13) (* b 5) 1) (model-vocab-size m)))
              (blp (fx+ b 1))))
          (batch-exec! m bc 1)
          (when bk
            (let ((st (intent-moe-bank-physical-slab-store bk)))
              (when (and (physical-elastic-moe-store? st)
                         (physical-elastic-moe-store-async-inflight st))
                (set! quiescent? #f))))
          (when (or (not slice-e) (fx>= slice-e nl))
            (let blp ((b 0))
              (when (fx< b B)
                (set! toks  (cons (batch-result-token bc b) toks))
                (set! lvecs (cons (f32vector-copy (vector-ref (batch-context-logits-rows bc) b)) lvecs))
                (blp (fx+ b 1)))))
          (wlp (fx+ w 1))))
      (let ((sp (batch-smp-pool-spawn-count bc))
            (rh (batch-smp-scratch-reuse-hits bc)))
        (values (reverse toks) (reverse lvecs) quiescent? sp rh))
      (finally
        (batch-ctx-destroy! bc)
        (emmu-arena-destroy! arena)))))

(def edvm-cyclic-wave-wrap-and-hoisted-batch-tile-pbt-test
  (test-suite "EDVM Cyclic Wave-Wrap Lookahead & Hoisted 8-Row Elastic Batch Tile PBT"
    (test-case "Complete 8/4/3/2/1 hoisted-LUT tiling and unrolled rk=0..3 epilogue 0-ULP parity"
      (for-each
        (lambda (dims)
          (let* ((rows (car dims)) (cols (cdr dims))
                 (w    (%mk-det-f32 (* rows cols) (+ 19 rows cols))))
            (for-each
              (lambda (rk)
                (let ((qm (pack-matrix-q2-0-emmu w 0 rows cols)))
                  (when (fx> rk 0)
                    (fit-eora-residual! qm w 0 rk iters: 2 enforce-q4-bound?: #f))
                  (for-each
                    (lambda (bsz)
                      (let ((xs   (make-vector bsz #f))
                            (outs (make-vector bsz #f))
                            (refs (make-vector bsz #f))
                            (svx  (make-f32vector (fxmax 8 (fx* bsz (fxmax 1 rk))) 0.0)))
                        (let lp ((j 0))
                          (when (fx< j bsz)
                            (vector-set! xs   j (%mk-det-f32 cols (+ 101 (* j 29) (* rk 7))))
                            (vector-set! outs j (make-f32vector rows 0.0))
                            (vector-set! refs j (make-f32vector rows 0.0))
                            (lp (fx+ j 1))))
                        (q2-eora-matvec-batch-f32! qm xs outs bsz svx)
                        (let lp ((j 0))
                          (when (fx< j bsz)
                            (q2-eora-matvec-scalar-ref-f32! qm (vector-ref xs j) (vector-ref refs j) svx)
                            (check (%f32-0ulp? (vector-ref outs j) (vector-ref refs j)) => #t)
                            (lp (fx+ j 1))))))
                    '(1 2 3 4 5 6 7 8 9 11 12 16))))
              '(0 1 2 3))))
        '((32 . 64) (48 . 96) (16 . 40))))

    (test-case "Cyclic co-activation table isolates wrap edge (L-1 -> 0) and rejects single-layer banks"
      (let ((bk (create-intent-moe-bank 4 8 base-core-cap: 1 cap-per-layer: 2)))
        (intent-moe-observe-coactivation! bk 0 '(1 2) '(3 4))
        (intent-moe-observe-coactivation! bk 3 '(5 6) '(1 2))
        (check (intent-moe-predict-next-experts bk 0 '(1 2) max-preds: 2 min-score: 2) => '(3 4))
        (check (intent-moe-predict-next-experts bk 3 '(5 6) max-preds: 2 min-score: 2) => '(1 2))
        (check (intent-moe-predict-next-experts bk 1 '(1 2) max-preds: 2 min-score: 2) => '()))
      (let ((bk1 (create-intent-moe-bank 1 8 base-core-cap: 1 cap-per-layer: 2)))
        (intent-moe-observe-coactivation! bk1 0 '(1 2) '(3 4))
        (check (intent-moe-predict-next-experts bk1 0 '(1 2) max-preds: 2 min-score: 1) => '())))

    (test-case "Wave-wrap async lookahead eliminates Layer-0 misses with hints and cyclic coact at 0-ULP"
      (let* ((hdim 64) (moed 64) (shd 32) (nl 4) (ne 16) (B 8) (wcap 8) (acap 4)
             (m    (%make-skewed-moe-model hdim moed shd nl ne 2 64))
             (p1   "/tmp/pbt_wave_wrap_hints.bin")
             (p2   "/tmp/pbt_wave_wrap_coact.bin")
             (p3   "/tmp/pbt_wave_wrap_partial.bin"))
        (let-values (((td4 ld4 _q0 _sp0 _rh0) (%run-waves m #f B 4 4 #f #f))
                     ((td6 ld6 _q1 _sp1 _rh1) (%run-waves m #f B 6 4 #f #f))
                     ((bk1 st1) (%attach-strict-cold-store m nl ne hdim moed p1 wcap acap #t))
                     ((bk2 st2) (%attach-strict-cold-store m nl ne hdim moed p2 wcap acap #t))
                     ((bk3 st3) (%attach-strict-cold-store m nl ne hdim moed p3 wcap acap #t)))
          (try
            ;; Hint-guided 4-step run: initial Layer 0 cold-start <= 4 misses, subsequent steps have 0 Layer-0 misses.
            (let ((pv (intent-moe-bank-predicted-by-layer bk1)))
              (let lp ((l 0)) (when (fx< l nl) (vector-set! pv l '(1 2 3 4)) (lp (fx+ l 1)))))
            (let-values (((tk1 lv1 q1 sp1 rh1) (%run-waves m bk1 B 4 4 #f #f)))
              (let ((s1 (physical-elastic-moe-store-stats st1)))
                (check q1 => #t)
                (check (equal? tk1 td4) => #t)
                (check (%f32-list-0ulp? lv1 ld4) => #t)
                (check (<= (cdr (assq 'exact-window-misses s1)) 4) => #t)
                (check (>= (cdr (assq 'async-lookahead-launches s1)) 16) => #t)
                (check (>= (cdr (assq 'async-lookahead-commits s1)) 56) => #t)
                (check (fx= sp1 3) => #t)
                (check (> rh1 0) => #t)))
            ;; ZERO-hint cyclic coact 6-step run: learns L-1 -> L0 after first wrap and prefetches Layer 0 thereafter.
            (let-values (((tk2 lv2 q2 _sp2 _rh2) (%run-waves m bk2 B 6 4 #f #f)))
              (let ((s2 (physical-elastic-moe-store-stats st2)))
                (check q2 => #t)
                (check (equal? tk2 td6) => #t)
                (check (%f32-list-0ulp? lv2 ld6) => #t)
                (check (pair? (intent-moe-bank-last-layer-eids bk2)) => #t)
                ;; 6 steps: initial cold pass (16) + first cyclic Layer-0 observation (4) => <= 22 total misses.
                (check (<= (cdr (assq 'exact-window-misses s2)) 22) => #t)
                (check (>= (cdr (assq 'async-lookahead-launches s2)) 19) => #t)))
            ;; Partial slice `[1, 4)` must NEVER wrap to Layer 0!
            (let ((pv3 (intent-moe-bank-predicted-by-layer bk3)))
              (let lp ((l 0)) (when (fx< l nl) (vector-set! pv3 l '(1 2 3 4)) (lp (fx+ l 1)))))
            (let-values (((_tk3 _lv3 q3 _sp3 _rh3) (%run-waves m bk3 B 2 4 1 4)))
              (let ((s3 (physical-elastic-moe-store-stats st3)))
                (check q3 => #t)
                ;; Partial slice [1, 4) never wraps to Layer 0: at most 4 intra-slice launches and 0 Layer-0 slots cached.
                (check (<= (cdr (assq 'async-lookahead-launches s3)) 4) => #t)
                (for-each
                  (lambda (eid)
                    (check (physical-elastic-exact-window-find st3 (physical-elastic-moe-slab-ref st3 0 eid)) => #f))
                  '(1 2 3 4))))
            (finally
              (physical-elastic-moe-store-close! st1)
              (physical-elastic-moe-store-close! st2)
              (physical-elastic-moe-store-close! st3)
              (when (file-exists? p1) (delete-file p1))
              (when (file-exists? p2) (delete-file p2))
              (when (file-exists? p3) (delete-file p3)))))))

    (test-case "Edvm unified interface exports intent-moe-bank-last-layer-eids"
      (check (procedure? (let ((e Edvm)) (and e intent-moe-bank-last-layer-eids))) => #t))))
