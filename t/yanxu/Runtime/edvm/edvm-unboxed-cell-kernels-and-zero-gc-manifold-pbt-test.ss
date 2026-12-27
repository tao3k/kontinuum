;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite: Unboxed-Cell Tensor & Elastic Low-Bit Kernels,
;;; Parallel Worker Fail-Closed Seal Verification, and Per-Head Cached Zero-GC
;;; EDVM Attention Manifold.

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32-bit-equal?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 matvec-f32! matvec-offset-f32!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena emmu-arena-create emmu-seq-create)
        (only-in :tao3k/kontinuum/runtime/edvm/elastic-slab-batch-kernels
                 pack-matrix-q2-0-emmu fit-eora-residual!
                 q2-eora-matrix-q2-u8
                 q2-eora-matvec-scalar-ref-f32! q2-eora-matvec-f32! q2-eora-matvec-batch-f32!)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 create-edvm-seq-manifold attach-edvm-manifold!
                 edvm-manifold-set-moe-residency-bank!
                 edvm-manifold-retract-clause!)
        (only-in :tao3k/kontinuum/runtime/edvm/forward-manifold exec-edvm-gqa-attention!)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 create-intent-moe-bank intent-moe-slot-ref intent-moe-slot-tier-set!)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 create-physical-elastic-moe-store physical-elastic-moe-store-close!
                 physical-elastic-moe-bind-model-weights! physical-elastic-moe-slab-ref
                 physical-elastic-moe-transition-slot!
                 physical-elastic-moe-classify-group-path
                 physical-elastic-moe-classify-group-path-fast
                 physical-elastic-moe-exec-readonly-group!
                 physical-expert-slab-q2-gate physical-expert-slab-q2-up physical-expert-slab-q2-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-prop model-kv-block-bytes
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
                 make-empty-forward-row-scratch forward-row-scratch-ensure-gqa!
                 forward-row-scratch-ensure-seq!
                 forward-row-scratch-q-rot forward-row-scratch-k-st
                 forward-row-scratch-scores forward-row-scratch-v-src
                 forward-row-scratch-active forward-row-scratch-sc-c
                 forward-row-scratch-pr-c forward-row-scratch-k-hist
                 forward-row-scratch-v-hist forward-row-scratch-vis-ts
                 forward-row-scratch-vis-lp forward-row-scratch-ac-idx
                 forward-read-block-u8 forward-write-block-u8!
                 forward-encode-vec-into! forward-decode-vec-from
                 forward-ensure-seq-blocks!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
                 batch-ctx-create batch-ctx-destroy! batch-reset!
                 batch-push-unmasked-ex! batch-exec-rows-core!
                 batch-result-token batch-context-logits-fnv64
                 batch-set-smp-workers!))

(export edvm-unboxed-cell-kernels-and-zero-gc-manifold-pbt-test)

(def (%cleanup! p) (with-catch (lambda (_) (void)) (lambda () (host-storage-delete-file p))))

(def (%fill-det-f32 n seed)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (* 0.013 (- (exact->inexact (modulo (+ (* i 41) seed) 29)) 14.0)))
        (lp (fx+ i 1))))
    v))

(def (%scalar-matvec-ref w w-off x rows cols)
  (let ((out (make-f32vector rows 0.0)))
    (let rlp ((r 0))
      (when (fx< r rows)
        (f32vector-set! out r (dot-f32 w (fx+ w-off (fx* r cols)) x 0 cols))
        (rlp (fx+ r 1))))
    out))

(def (%bytes-alloc-delta thunk)
  (##gc)
  (let* ((s0 (##process-statistics))
         (_  (thunk))
         (s1 (##process-statistics)))
    (- (f64vector-ref s1 7) (f64vector-ref s0 7))))

(def edvm-unboxed-cell-kernels-and-zero-gc-manifold-pbt-test
  (test-suite "Unboxed-Cell Kernels, Parallel Worker Seals, and Zero-GC EDVM Manifold"

    (test-case "4x-unrolled unboxed-cell matvec-f32! and matvec-offset-f32! 0-ULP parity and near-zero alloc"
      (for-each
        (lambda (cols)
          (let* ((rows 17)
                 (w-off 11)
                 (w    (%fill-det-f32 (fx+ w-off (fx* rows cols)) (+ 7 cols)))
                 (x    (%fill-det-f32 cols (+ 19 cols)))
                 (ref0 (%scalar-matvec-ref w 0 x rows cols))
                 (got0 (make-f32vector rows 0.0))
                 (ref1 (%scalar-matvec-ref w w-off x rows cols))
                 (got1 (make-f32vector rows 0.0)))
            (matvec-f32! w x got0 rows cols)
            (matvec-offset-f32! w w-off x got1 rows cols)
            (check (f32-bit-equal? ref0 got0) => #t)
            (check (f32-bit-equal? ref1 got1) => #t)))
        '(1 2 3 4 5 7 15 16 17 31 32 33 64 127 128))
      ;; Verify near-zero allocation on 512x512 matvec (old boxed loop allocated ~80 MB / 10x)
      (let* ((R 512) (C 512)
             (w (%fill-det-f32 (fx* R C) 3))
             (x (%fill-det-f32 C 5))
             (o (make-f32vector R 0.0))
             (alloc (%bytes-alloc-delta
                      (lambda ()
                        (let lp ((k 0)) (when (fx< k 10) (matvec-f32! w x o R C) (lp (fx+ k 1))))))))
        (check (< alloc 65536.0) => #t)))

    (test-case "Unboxed-cell 2x-unrolled Quad-LUT batch tiling covers bsz=1..8 and non-32-aligned dims 0-ULP"
      (for-each
        (lambda (cfg)
          (let* ((rows (car cfg)) (cols (cadr cfg)) (rk (caddr cfg))
                 (w  (%fill-det-f32 (fx* rows cols) (+ rows cols)))
                 (qm (pack-matrix-q2-0-emmu w 0 rows cols)))
            (when (fx> rk 0)
              (fit-eora-residual! qm w 0 rk iters: 2))
            (for-each
              (lambda (bsz)
                (let* ((xs  (make-vector bsz #f))
                       (os  (make-vector bsz #f))
                       (rs  (make-vector bsz #f))
                       (svx (make-f32vector (fxmax 16 (fx* bsz (fxmax 1 rk))) 0.0)))
                  (let lp ((j 0))
                    (when (fx< j bsz)
                      (vector-set! xs j (%fill-det-f32 cols (+ 101 (* j 17) bsz)))
                      (vector-set! os j (make-f32vector rows 0.0))
                      (vector-set! rs j (make-f32vector rows 0.0))
                      (q2-eora-matvec-scalar-ref-f32! qm (vector-ref xs j) (vector-ref rs j) svx)
                      (lp (fx+ j 1))))
                  (q2-eora-matvec-batch-f32! qm xs os bsz svx)
                  (let chk ((j 0))
                    (when (fx< j bsz)
                      (check (f32-bit-equal? (vector-ref rs j) (vector-ref os j)) => #t)
                      (chk (fx+ j 1))))))
              '(1 2 3 4 5 6 7 8))))
        '((32 64 0) (32 64 2) (24 128 2) (19 45 2)))
      ;; Verify near-zero allocation on 512x512 m=3 and m=4 (old boxed loop allocated ~44-49 MB / 10x)
      (let* ((R 512) (C 512)
             (w (%fill-det-f32 (fx* R C) 23))
             (qm (pack-matrix-q2-0-emmu w 0 R C))
             (_  (fit-eora-residual! qm w 0 2 iters: 2))
             (x0 (%fill-det-f32 C 1)) (x1 (%fill-det-f32 C 2))
             (x2 (%fill-det-f32 C 3)) (x3 (%fill-det-f32 C 4))
             (o0 (make-f32vector R 0.0)) (o1 (make-f32vector R 0.0))
             (o2 (make-f32vector R 0.0)) (o3 (make-f32vector R 0.0))
             (svx (make-f32vector 32 0.0))
             (xs3 (vector x0 x1 x2)) (os3 (vector o0 o1 o2))
             (xs4 (vector x0 x1 x2 x3)) (os4 (vector o0 o1 o2 o3))
             (a3 (%bytes-alloc-delta
                   (lambda ()
                     (let lp ((k 0)) (when (fx< k 10) (q2-eora-matvec-batch-f32! qm xs3 os3 3 svx) (lp (fx+ k 1)))))))
             (a4 (%bytes-alloc-delta
                   (lambda ()
                     (let lp ((k 0)) (when (fx< k 10) (q2-eora-matvec-batch-f32! qm xs4 os4 4 svx) (lp (fx+ k 1))))))))
        (check (< a3 65536.0) => #t)
        (check (< a4 65536.0) => #t)))

    (test-case "Two-stage parallel worker fail-closed seal verification catches single-byte tamper under SMP"
      (let* ((nl 2) (hdim 64) (moed 64) (shd 32) (nexp 8) (topk 2) (vsz 32) (mseq 8) (bsz 4)
             (m (model-create-gqa-moe nl hdim 2 2 1 nexp topk moed shd vsz mseq 4242))
             (path "/tmp/edvm_pbt_worker_seal.bin"))
        (%cleanup! path)
        (let* ((arena (emmu-arena-create 16 (model-kv-block-bytes m)))
               (bank  (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: nexp
                                              expert-bytes: (* 3 hdim moed 4)
                                              q2-bytes: (* 3 (quotient (* hdim moed) 32) 10)
                                              eora-bytes: (* 3 2 (+ hdim moed) 4)
                                              exact-lossless?: #f))
               (store (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2 power-iters: 2
                                                         ring-cap-bytes: 65536 backing-path: path))
               (seqs  (let lp ((i 0) (a '()))
                        (if (fx>= i bsz) (list->vector (reverse a))
                          (let* ((s (emmu-seq-create arena 4)) (mf (create-edvm-seq-manifold mseq nl)))
                            (edvm-manifold-set-moe-residency-bank! mf bank)
                            (attach-edvm-manifold! s mf)
                            (lp (fx+ i 1) (cons s a))))))
               (bc    (batch-ctx-create m bsz mseq)))
          (let ll ((l 0))
            (when (fx< l nl)
              (let el ((e 0))
                (when (fx< e nexp)
                  (intent-moe-slot-tier-set! (intent-moe-slot-ref bank l e) 'hot-resident)
                  (el (fx+ e 1))))
              (ll (fx+ l 1))))
          (physical-elastic-moe-bind-model-weights!
            store bank (model-prop m 'layers)
            layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
          ;; Transition all experts to q2-eora so every routed expert uses worker-parallel seal path
          (let ll ((l 0))
            (when (fx< l nl)
              (let el ((e 0))
                (when (fx< e nexp)
                  (intent-moe-slot-tier-set! (intent-moe-slot-ref bank l e) 'q2-eora)
                  (physical-elastic-moe-transition-slot! store l e 'hot-resident 'q2-eora)
                  (el (fx+ e 1))))
              (ll (fx+ l 1))))
          ;; Untampered fast classify matches full serial classify
          (let-values (((p1 _s1 ro1) (physical-elastic-moe-classify-group-path store bank 0 0 #f))
                       ((p2 _s2 ro2) (physical-elastic-moe-classify-group-path-fast store bank 0 0 #f)))
            (check p1 => 'fused-q2-eora)
            (check p2 => p1)
            (check ro2 => ro1))
          ;; Untampered SMP w=1 vs w=4 0-ULP parity
          (batch-set-smp-workers! bc 1)
          (batch-reset! bc)
          (let pl ((i 0)) (when (fx< i bsz) (batch-push-unmasked-ex! bc (vector-ref seqs i) 0 (+ 3 i) 1) (pl (fx+ i 1))))
          (batch-exec-rows-core! m bc 1 #f)
          (let ((fnv-w1 (let lp ((i 0) (a '())) (if (fx>= i bsz) (reverse a) (lp (fx+ i 1) (cons (u64vector-ref (batch-context-logits-fnv64 bc) i) a))))))
            (batch-set-smp-workers! bc 4)
            (batch-reset! bc)
            (let pl ((i 0)) (when (fx< i bsz) (batch-push-unmasked-ex! bc (vector-ref seqs i) 0 (+ 3 i) 1) (pl (fx+ i 1))))
            (batch-exec-rows-core! m bc 1 #f)
            (let ((fnv-w4 (let lp ((i 0) (a '())) (if (fx>= i bsz) (reverse a) (lp (fx+ i 1) (cons (u64vector-ref (batch-context-logits-fnv64 bc) i) a))))))
              (check fnv-w4 => fnv-w1)))
          ;; Now tamper 1 byte in down-projection of EVERY expert in layer 0 and verify fail-closed under SMP w=4!
          (let el ((e 0))
            (when (fx< e nexp)
              (let* ((sl (physical-elastic-moe-slab-ref store 0 e))
                     (u8 (q2-eora-matrix-q2-u8 (physical-expert-slab-q2-down sl))))
                (u8vector-set! u8 0 (fxxor (u8vector-ref u8 0) #xFF)))
              (el (fx+ e 1))))
          (let ((caught? #f))
            (with-catch
              (lambda (_e) (set! caught? #t))
              (lambda ()
                (batch-reset! bc)
                (let pl ((i 0)) (when (fx< i bsz) (batch-push-unmasked-ex! bc (vector-ref seqs i) 1 (+ 5 i) 1) (pl (fx+ i 1))))
                (batch-exec-rows-core! m bc 1 #f)))
            (check caught? => #t))
          ;; Direct readonly-group verify-seals?: #t also fails closed on tampered gate/up/down
          (let* ((sl0 (physical-elastic-moe-slab-ref store 0 0))
                 (xb  (%fill-det-f32 hdim 1))
                 (gb  (make-f32vector moed 0.0)) (ub (make-f32vector moed 0.0))
                 (ab  (make-f32vector moed 0.0)) (ob (make-f32vector hdim 0.0))
                 (svx (make-f32vector 16 0.0))
                 (caught2? #f))
            (with-catch
              (lambda (_e) (set! caught2? #t))
              (lambda ()
                (physical-elastic-moe-exec-readonly-group!
                  store sl0 'fused-q2-eora (vector xb) (vector gb) (vector ub) (vector ab) (vector ob)
                  1 (lambda (_g _u _a _n) (void)) svx verify-seals?: #t)))
            (check caught2? => #t))
          (batch-ctx-destroy! bc)
          (physical-elastic-moe-store-close! store)
          (%cleanup! path))))

    (test-case "Per-head cached zero-GC EDVM GQA manifold reduces decodes by nhx with 0-ULP and stale-reset isolation"
      (let* ((nl 2) (nh 4) (nkv 2) (hd 16) (qdim (* nh hd)) (kvdim (* nkv hd))
             (grp (quotient nh nkv)) (tpb 4) (kvdt 0) (mseq 12)
             (bpb (* tpb nl kvdim 2 4))
             (arena-ref (emmu-arena-create 16 bpb))
             (arena-sc  (emmu-arena-create 16 bpb))
             (seq-ref   (emmu-seq-create arena-ref 4))
             (seq-sc    (emmu-seq-create arena-sc 4))
             (mf-ref    (create-edvm-seq-manifold mseq nl))
             (mf-sc     (create-edvm-seq-manifold mseq nl))
             (sc        (make-empty-forward-row-scratch))
             (dec-ref-calls 0)
             (dec-sc-calls  0))
        (attach-edvm-manifold! seq-ref mf-ref)
        (attach-edvm-manifold! seq-sc mf-sc)
        (forward-row-scratch-ensure-gqa! sc qdim kvdim)
        (forward-row-scratch-ensure-seq! sc mseq)
        (let ((dec-ref (lambda (buf off len dt)
                         (set! dec-ref-calls (fx+ dec-ref-calls 1))
                         (forward-decode-vec-from buf off len dt)))
              (dec-sc  (lambda (buf off len dt)
                         (set! dec-sc-calls (fx+ dec-sc-calls 1))
                         (forward-decode-vec-from buf off len dt))))
          ;; Run 6 positions across 2 layers, polluting scratch between calls to verify stale-entry reset!
          (let plp ((pos 0))
            (when (fx< pos 6)
              (let llp ((l 0))
                (when (fx< l nl)
                  (let ((q (%fill-det-f32 qdim (+ 10 (* pos 7) l)))
                        (k (%fill-det-f32 kvdim (+ 20 (* pos 7) l)))
                        (v (%fill-det-f32 kvdim (+ 30 (* pos 7) l)))
                        (o-ref (make-f32vector qdim 0.0))
                        (o-sc  (make-f32vector qdim 0.0))
                        (lbase (* l tpb kvdim 2 4)))
                    ;; Pollute scratch with sentinel vectors/indices before each layer call
                    (vector-fill! (forward-row-scratch-k-hist sc) (make-f32vector kvdim 99.0))
                    (vector-fill! (forward-row-scratch-v-hist sc) (make-f32vector kvdim -99.0))
                    (exec-edvm-gqa-attention!
                      mf-ref #f #f l seq-ref pos q k v o-ref
                      nh nkv hd kvdim grp tpb kvdt 0 0.0 10000.0 lbase
                      forward-read-block-u8 forward-write-block-u8!
                      forward-encode-vec-into! dec-ref forward-ensure-seq-blocks!)
                    (exec-edvm-gqa-attention!
                      mf-sc #f #f l seq-sc pos q k v o-sc
                      nh nkv hd kvdim grp tpb kvdt 0 0.0 10000.0 lbase
                      forward-read-block-u8 forward-write-block-u8!
                      forward-encode-vec-into! dec-sc forward-ensure-seq-blocks!
                      (forward-row-scratch-q-rot sc) (forward-row-scratch-k-st sc)
                      (forward-row-scratch-scores sc) (forward-row-scratch-v-src sc)
                      (forward-row-scratch-active sc) (forward-row-scratch-sc-c sc)
                      (forward-row-scratch-pr-c sc)
                      (forward-row-scratch-k-hist sc) (forward-row-scratch-v-hist sc)
                      (forward-row-scratch-vis-ts sc) (forward-row-scratch-vis-lp sc)
                      (forward-row-scratch-ac-idx sc))
                    (check (f32-bit-equal? o-ref o-sc) => #t))
                  (llp (fx+ l 1))))
              (plp (fx+ pos 1))))
          ;; Both fresh and scratch paths now share per-layer caching: for 2 layers x (0+1+2+3+4+5)=15 past tokens x 2 (K+V) = 60 decodes (NOT 4x = 240)!
          (check dec-ref-calls => 60)
          (check dec-sc-calls  => 60))))))
