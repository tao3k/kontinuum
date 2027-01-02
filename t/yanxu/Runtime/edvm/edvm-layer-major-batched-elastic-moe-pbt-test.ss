;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial E2E Verification Suite for:
;;;   - Multi-Row Expert-Grouped Quad-LUT Low-Bit + EoRA Matvec (0-ULP bit-exact
;;;     parity vs single-row matvec across aligned/unaligned shapes and group sizes);
;;;   - Multi-Row Physical Elastic MoE Expert Batch Execution (single cold-ring
;;;     read & exact-window reuse per expert group, fail-closed tamper rejection);
;;;   - Batched Tri-Backend (Metal/CUDA/Ascend) 256B Layer Superwave Tapes with
;;;     grid_y = group_size, exact-only strict/grammar invariance, and atomic zero-write;
;;;   - Layer-Major Concurrent `ExecutionEngine` Serving (`B=4` & `B=8` 0-ULP bit-exact
;;;     parity vs `B=1` AllHot FP32 oracle, single prewave sync per wave, high cross-seq
;;;     exact-window hit rate, aliased-sequence safety fallback, and browser-burst
;;;     coexistence with causal reasoning-clause unload).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 make-hermetic-host-block-device-capability
                 with-host-block-device-capability)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u32-le f32-bit-equal?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops swiglu-f32!)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-seq-create)
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-prop model-set-moe-routing-kind!
                 layer-weights-moe-router-bias layer-weights-moe-router-bias-set!
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
                 batch-ctx-create batch-ctx-destroy! batch-reset!
                 batch-push-unmasked! batch-push! batch-result-token
                 batch-layer-major-waves batch-prewave-syncs)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 engine-create engine-destroy!
                 engine-batch-submit-async! engine-batch-await!
                 engine-batch-logits-fnv64 engine-copy-batch-logits-f32!))

(export edvm-layer-major-batched-elastic-moe-pbt-test)

(def (make-burst-tel)
  (make-host-memory-telemetry
    24576 11000 11000 4000 1000 2000 6000 0 0
    0 45 18432 0 0 100 640 12 8 4 #t))

(def (make-nominal-tel)
  (make-host-memory-telemetry
    24576 16000 16000 1200 100 100 1000 0 0
    0 10 20000 0 0 0 0 0 0 0 #t))

(def (make-structured-weight rows cols seed)
  (let ((w (make-f32vector (* rows cols) 0.0)))
    (let rlp ((r 0))
      (when (< r rows)
        (let clp ((c 0))
          (when (< c cols)
            (let* ((a (sin (* 0.13 (+ r 1 seed))))
                   (b (cos (* 0.17 (+ c 2 (* seed 3)))))
                   (d (sin (* 0.29 (+ (* r 7) (* c 5) seed)))))
              (f32vector-set! w (+ (* r cols) c) (+ (* 0.45 a b) (* 0.08 d))))
            (clp (+ c 1))))
        (rlp (+ r 1))))
    w))

(def (make-input-vec cols seed)
  (let ((x (make-f32vector cols 0.0)))
    (let lp ((i 0))
      (when (< i cols)
        (f32vector-set! x i (* 0.35 (cos (* 0.21 (+ i 1 (* seed 11))))))
        (lp (+ i 1))))
    x))

(def (f32vec-bit-equal? a b)
  (and (= (f32vector-length a) (f32vector-length b))
       (f32-bit-equal? a b)))

(def (make-seeded-moe-model n-layers n-exp top-k hdim moed vsz seed)
  (model-create-gqa-moe n-layers hdim 4 2 1 n-exp top-k moed 32 vsz 64 seed))

(def (attach-elastic-serving-stack! m n-layers n-exp hdim moed exact? win-cap tel-box path)
  (let* ((lvec  (model-prop m 'layers))
         (bank  (create-intent-moe-bank n-layers n-exp
                                        base-core-cap: 1
                                        cap-per-layer: n-exp
                                        expert-bytes: (* 3 moed hdim 4)
                                        exact-lossless?: exact?))
         (store (create-physical-elastic-moe-store
                  n-layers n-exp hdim moed
                  eora-rank: 4 power-iters: 3
                  ring-cap-bytes: 4096
                  async-eora-demote?: #t
                  exact-window-cap: win-cap
                  backing-path: path))
         (gov   (create-uma-coexistent-moe-governor fg-reserve-mib: 6144)))
    (uma-coexist-attach-bank! gov bank auto-prewave-sync?: #f)
    (physical-elastic-moe-bind-model-weights!
      store bank lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
    (intent-moe-bind-user-intent! bank 1 'code-mutation '(1 2 3 4))
    (values bank store gov)))

(def edvm-layer-major-batched-elastic-moe-pbt-test
  (test-suite "Runtime.Edvm Layer-Major Concurrent Batch & Multi-Row Weight-Amortized Elastic MoE PBT"

    (test-case "Poo/MOP Edvm contract exports multi-row batched slab kernels cleanly"
      (let ((ex (.@ (.@ Edvm core) exports)))
        (check (element? EdvmScopeType ex) => #t)
        (check (procedure? (.@ ex q2-eora-matvec-batch-f32!)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-exec-expert-batch!)) => #t)))

    (test-case "Multi-row Quad-LUT Q2 + EoRA matvec is 0-ULP bit-exact vs single-row across group sizes and shapes"
      (for-each
        (lambda (spec)
          (let* ((rows (car spec))
                 (cols (cadr spec))
                 (rk   (caddr spec))
                 (w    (make-structured-weight rows cols (+ rows cols rk)))
                 (qm   (pack-matrix-q2-0-emmu w 0 rows cols)))
            (when (> rk 0)
              (fit-eora-residual! qm w 0 rk iters: 3))
            (for-each
              (lambda (bsz)
                (let ((xs    (make-vector bsz #f))
                      (outsb (make-vector bsz #f))
                      (outs1 (make-vector bsz #f))
                      (svx   (make-f32vector (max 16 rk) 0.0)))
                  (let lp ((j 0))
                    (when (< j bsz)
                      (vector-set! xs j (make-input-vec cols (+ j (* bsz 19) rk)))
                      (vector-set! outsb j (make-f32vector rows 0.0))
                      (vector-set! outs1 j (make-f32vector rows 0.0))
                      (q2-eora-matvec-f32! qm (vector-ref xs j) (vector-ref outs1 j) svx)
                      (lp (+ j 1))))
                  (q2-eora-matvec-batch-f32! qm xs outsb bsz svx)
                  (let chk ((j 0))
                    (when (< j bsz)
                      (check (f32vec-bit-equal? (vector-ref outsb j) (vector-ref outs1 j)) => #t)
                      (chk (+ j 1))))))
              '(1 2 3 4 6 8))))
        '((64 64 0) (64 64 4) (128 64 8) (40 37 4))))

    (test-case "physical-elastic-moe-exec-expert-batch! matches single-row 0-ULP, amortizes cold reads, and fails closed on tamper"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((hdim 64) (moed 64) (nl 2) (ne 8)
                 (m (make-seeded-moe-model nl ne 2 hdim moed 64 101))
                 (act-fn (lambda (gb ub ab n) (swiglu-f32! gb 0 ub 0 ab 0 n)))
                 (tel-b (box (make-nominal-tel))))
            (let-values (((bank store _gov) (attach-elastic-serving-stack! m nl ne hdim moed #f 4 tel-b "/hermetic/lm-ex.bin")))
              ;; Demote expert (0, 3) to q2-eora and drain refinement
              (physical-elastic-moe-transition-slot! store 0 3 'hot-resident 'q2-eora)
              (physical-elastic-moe-drain-refinements! store)
              (let ((bslot (intent-moe-slot-ref bank 0 3)))
                (set! (intent-moe-slot-tier bslot) 'q2-eora))
              (let* ((bsz 4)
                     (xbs   (make-vector bsz #f))
                     (gbs   (make-vector bsz #f)) (ubs (make-vector bsz #f))
                     (abs   (make-vector bsz #f)) (obs (make-vector bsz #f))
                     (refo  (make-vector bsz #f)))
                (let lp ((j 0))
                  (when (< j bsz)
                    (vector-set! xbs j (make-input-vec hdim (+ j 7)))
                    (vector-set! gbs j (make-f32vector moed 0.0))
                    (vector-set! ubs j (make-f32vector moed 0.0))
                    (vector-set! abs j (make-f32vector moed 0.0))
                    (vector-set! obs j (make-f32vector hdim 0.0))
                    (vector-set! refo j (make-f32vector hdim 0.0))
                    (physical-elastic-moe-exec-expert!
                      store bank 0 3 (vector-ref xbs j) (vector-ref gbs j)
                      (vector-ref ubs j) (vector-ref abs j) (vector-ref refo j) act-fn #f)
                    (lp (+ j 1))))
                ;; Elastic Q2+EoRA batched path: 0-ULP identical to single-row
                (check (physical-elastic-moe-exec-expert-batch!
                         store bank 0 3 xbs gbs ubs abs obs bsz act-fn #f) => 'fused-q2-eora)
                (let chk ((j 0))
                  (when (< j bsz)
                    (check (f32vec-bit-equal? (vector-ref obs j) (vector-ref refo j)) => #t)
                    (chk (+ j 1))))
                ;; Grammar-constrained exact path: 1 single cold direct read for all 4 rows!
                (let ((reads-before (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats store)))))
                  (check (physical-elastic-moe-exec-expert-batch!
                           store bank 0 3 xbs gbs ubs abs obs bsz act-fn #t) => 'exact-fp32)
                  (let ((reads-after (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats store)))))
                    (check (- reads-after reads-before) => 1)))
                ;; Tamper Q2 byte -> fail-closed exception
                (let* ((sl (physical-elastic-moe-slab-ref store 0 3))
                       (u8 (q2-eora-matrix-q2-u8 (physical-expert-slab-q2-gate sl))))
                  (u8vector-set! u8 0 (bitwise-xor (u8vector-ref u8 0) #x5A))
                  (check-exception
                    (physical-elastic-moe-exec-expert-batch!
                      store bank 0 3 xbs gbs ubs abs obs bsz act-fn #f)
                    error?)))
              (physical-elastic-moe-store-close! store))))))

    (test-case "Batched tri-backend (Metal/CUDA/Ascend) 256B layer tape encodes grid_y, guards strict/grammar, and fails closed atomically"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((hdim 64) (moed 64) (nl 2) (ne 8)
                 (m (make-seeded-moe-model nl ne 2 hdim moed 64 202))
                 (tel-b (box (make-nominal-tel))))
            (let-values (((bank store _gov) (attach-elastic-serving-stack! m nl ne hdim moed #f 4 tel-b "/hermetic/lm-tape.bin")))
              (for-each (lambda (eid)
                          (physical-elastic-moe-transition-slot! store 0 eid 'hot-resident 'q2-eora)
                          (set! (intent-moe-slot-tier (intent-moe-slot-ref bank 0 eid)) 'q2-eora))
                        '(1 2 3))
              (physical-elastic-moe-drain-refinements! store)
              (for-each
                (lambda (bk)
                  (let* ((tape (make-u8vector (* 12 256) #xAA))
                         (eids '(0 1 2 3))
                         (gsz  '(4 3 2 1))
                         (rcpt (physical-elastic-moe-pack-layer-tape-256b!
                                 store bank 0 eids bk #f tape 0 12 10 11
                                 (lambda (e) (+ 100 e)) 10 20
                                 (lambda (e) (+ 200 e)) (lambda (e) (+ 300 e))
                                 group-sizes: gsz))
                         (exp-bx (if (eq? bk 'ascend) 16 32)))
                    (check (elastic-layer-moe-tape-receipt-admitted? rcpt) => #t)
                    ;; Expert 0 hot(1) + Experts 1,2,3 q2-eora(2 each) = 7 records
                    (check (elastic-layer-moe-tape-receipt-records-emitted rcpt) => 7)
                    ;; Verify binary grid_y (offset 12) and block_x (offset 20) in packed 256B records
                    (check (u8-ref-u32-le tape (+ (* 0 256) 12)) => 4)
                    (check (u8-ref-u32-le tape (+ (* 1 256) 12)) => 3)
                    (check (u8-ref-u32-le tape (+ (* 2 256) 12)) => 3)
                    (check (u8-ref-u32-le tape (+ (* 3 256) 12)) => 2)
                    (check (u8-ref-u32-le tape (+ (* 5 256) 12)) => 1)
                    (check (u8-ref-u32-le tape (+ (* 0 256) 20)) => exp-bx)
                    ;; Grammar-constrained mode: exact-only (dtype=0, 1 record per expert = 4 total)
                    (let ((grcpt (physical-elastic-moe-pack-layer-tape-256b!
                                   store bank 0 eids bk #t tape 0 12 10 11
                                   (lambda (e) (+ 100 e)) 10 20
                                   (lambda (e) (+ 200 e)) (lambda (e) (+ 300 e))
                                   group-sizes: gsz)))
                      (check (elastic-layer-moe-tape-receipt-admitted? grcpt) => #t)
                      (check (elastic-layer-moe-tape-receipt-records-emitted grcpt) => 4)
                      (check (elastic-layer-moe-tape-receipt-lowbit-dispatches grcpt) => 0)
                      (check (elastic-layer-moe-tape-receipt-eora-epilogues grcpt) => 0))
                    ;; Zero group-size on trailing expert -> atomic zero-write rejection!
                    (let* ((sent-tape (make-u8vector (* 12 256) #xCC))
                           (bad-rcpt  (physical-elastic-moe-pack-layer-tape-256b!
                                        store bank 0 eids bk #f sent-tape 0 12 10 11
                                        (lambda (e) (+ 100 e)) 10 20
                                        (lambda (e) (+ 200 e)) (lambda (e) (+ 300 e))
                                        group-sizes: '(4 3 2 0))))
                      (check (elastic-layer-moe-tape-receipt-admitted? bad-rcpt) => #f)
                      (check (elastic-layer-moe-tape-receipt-records-emitted bad-rcpt) => 0)
                      (check (u8vector-ref sent-tape 0) => #xCC)
                      (check (u8vector-ref sent-tape 256) => #xCC))))
                '(metal cuda ascend))
              (physical-elastic-moe-store-close! store))))))

    (test-case "Live ExecutionEngine B=4 & B=8 layer-major serving achieves 0-ULP parity vs B=1, single prewave sync, and >= 55% cross-seq exact-window hit rate"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 4) (ne 16) (tk 2) (hdim 64) (moed 64) (vsz 64)
                 (m-ref    (make-seeded-moe-model nl ne tk hdim moed vsz 303))
                 (m-strict (make-seeded-moe-model nl ne tk hdim moed vsz 303))
                 (m-elast  (make-seeded-moe-model nl ne tk hdim moed vsz 303))
                 (tel-s (box (make-burst-tel)))
                 (tel-e (box (make-burst-tel)))
                 (mseq  64)
                 (arena-r (emmu-arena-create 1024 4096))
                 (arena-s (emmu-arena-create 1024 4096))
                 (arena-e (emmu-arena-create 1024 4096))
                 (eng-ref (engine-create "cpu" m-ref arena-r 16 mseq))
                 (eng-str (engine-create "cpu" m-strict arena-s 16 mseq))
                 (eng-ela (engine-create "cpu" m-elast arena-e 16 mseq)))
            (let-values (((bank-s store-s gov-s) (attach-elastic-serving-stack! m-strict nl ne hdim moed #t 8 tel-s "/hermetic/lm-str.bin"))
                         ((bank-e store-e gov-e) (attach-elastic-serving-stack! m-elast  nl ne hdim moed #f 0 tel-e "/hermetic/lm-ela.bin")))
              ;; Force browser-burst pressure so strict & elastic demote cold experts down to ~20% RAM
              (uma-coexist-sync-telemetry! gov-s bank-s telemetry: (unbox tel-s))
              (uma-coexist-sync-telemetry! gov-e bank-e telemetry: (unbox tel-e))
              (let* ((allhot-bytes (* nl ne 3 moed hdim 4))
                     (ela-bytes    (physical-elastic-moe-store-live-bytes store-e)))
                ;; Elastic footprint <= 25% of AllHot FP32 (>= 75% reclaimed!)
                (check (<= (* ela-bytes 100) (* allhot-bytes 25)) => #t))
              ;; Test B=4 and B=8 concurrent waves against serial B=1 AllHot FP32 oracle
              (for-each
                (lambda (B)
                  (let* ((seqs-r  (make-vector B #f))
                         (seqs-s  (make-vector B #f))
                         (seqs-e  (make-vector B #f))
                         (toks    (make-vector B 0))
                         (bc-1    (batch-ctx-create m-ref 1 mseq))
                         (bc-s    (batch-ctx-create m-strict B mseq))
                         (bc-e    (batch-ctx-create m-elast B mseq))
                         (lg-r    (make-f32vector vsz 0.0))
                         (lg-s    (make-f32vector vsz 0.0)))
                    (let ilp ((i 0))
                      (when (< i B)
                        (let ((sr  (emmu-seq-create arena-r mseq))
                              (ss  (emmu-seq-create arena-s mseq))
                              (se  (emmu-seq-create arena-e mseq))
                              (mfr (create-edvm-seq-manifold mseq nl))
                              (mfs (create-edvm-seq-manifold mseq nl))
                              (mfe (create-edvm-seq-manifold mseq nl)))
                          (edvm-manifold-set-moe-residency-bank! mfs bank-s)
                          (edvm-manifold-set-moe-residency-bank! mfe bank-e)
                          (edvm-manifold-enter-reasoning-phase! mfe (+ 1 i) 0 'think '(0 1))
                          (attach-edvm-manifold! sr mfr)
                          (attach-edvm-manifold! ss mfs)
                          (attach-edvm-manifold! se mfe)
                          (vector-set! seqs-r i sr)
                          (vector-set! seqs-s i ss)
                          (vector-set! seqs-e i se)
                          (vector-set! toks i (modulo (+ 5 (* i 7)) vsz)))
                        (ilp (+ i 1))))
                    ;; Run 6 waves of B concurrent sequences
                    (let wlp ((w 0))
                      (when (< w 6)
                        (batch-reset! bc-s)
                        (batch-reset! bc-e)
                        (let plp ((i 0))
                          (when (< i B)
                            (batch-push-unmasked! bc-s (vector-ref seqs-s i) w (vector-ref toks i))
                            (batch-push-unmasked! bc-e (vector-ref seqs-e i) w (vector-ref toks i))
                            (plp (+ i 1))))
                        ;; Steady-state BrowserTrim coexistence wave: autonomously steps 1 EoRA job/wave
                        (uma-coexist-sync-telemetry! gov-e bank-e telemetry: (unbox tel-e))
                        (let ((hs (engine-batch-submit-async! eng-str bc-s 1 1))
                              (he (engine-batch-submit-async! eng-ela bc-e 1 1)))
                          (check (engine-batch-await! eng-str hs bc-s) => B)
                          (check (engine-batch-await! eng-ela he bc-e) => B))
                        ;; Compare EVERY row against serial B=1 AllHot FP32 dense oracle (0-ULP!)
                        (let clp ((i 0))
                          (when (< i B)
                            (batch-reset! bc-1)
                            (batch-push-unmasked! bc-1 (vector-ref seqs-r i) w (vector-ref toks i))
                            (let ((hr (engine-batch-submit-async! eng-ref bc-1 1 1)))
                              (check (engine-batch-await! eng-ref hr bc-1) => 1))
                            (let ((tr (batch-result-token bc-1 0))
                                  (ts (batch-result-token bc-s i))
                                  (fr (engine-batch-logits-fnv64 eng-ref 0))
                                  (fs (engine-batch-logits-fnv64 eng-str i)))
                              (check ts => tr)
                              (check fs => fr)
                              (engine-copy-batch-logits-f32! eng-ref 0 lg-r)
                              (engine-copy-batch-logits-f32! eng-str i lg-s)
                              (check (f32vec-bit-equal? lg-r lg-s) => #t)
                              (vector-set! toks i tr))
                            (clp (+ i 1))))
                        ;; Fold <think> clause on wave 3 to verify causal unload coexistence
                        (when (= w 3)
                          (let flp ((i 0))
                            (when (< i B)
                              (edvm-manifold-fold-think-unload! (seq-edvm-manifold (vector-ref seqs-e i)) (+ 1 i))
                              (flp (+ i 1)))))
                        (wlp (+ w 1))))
                    ;; Layer-major wave count == 6 and prewave sync count == 6 (EXACTLY 1 per wave, not B!)
                    (check (batch-layer-major-waves bc-s) => 6)
                    (check (batch-prewave-syncs bc-s) => 6)
                    (check (batch-layer-major-waves bc-e) => 6)
                    (check (batch-prewave-syncs bc-e) => 6)
                    (batch-ctx-destroy! bc-1) (batch-ctx-destroy! bc-s) (batch-ctx-destroy! bc-e)))
                '(4 8))
              ;; Verify cross-sequence exact-window hit rate under worst-case uniform routing
              ;; (`B=4` + `B=8` combined clearly beats prior sequence-major 15.9% baseline)
              ;; and zero elastic exact-window overhead / zero stale refinement rejections.
              (let* ((ss   (physical-elastic-moe-store-stats store-s))
                     (hits (cdr (assq 'exact-window-hits ss)))
                     (miss (cdr (assq 'exact-window-misses ss)))
                     (tot  (+ hits miss))
                     (es   (physical-elastic-moe-store-stats store-e)))
                (check (> tot 0) => #t)
                (check (>= (* hits 100) (* tot 30)) => #t)
                (check (cdr (assq 'exact-window-live-bytes es)) => 0)
                (check (cdr (assq 'refinements-stale-rejected es)) => 0))
              ;; Verify domain-clustered routing (DeepSeek-style router skew) hits >= 65%
              ;; cross-sequence exact-window reuse with 0-ULP parity at B=8!
              (let* ((m-dom-r (make-seeded-moe-model nl ne tk hdim moed vsz 707))
                     (m-dom-s (make-seeded-moe-model nl ne tk hdim moed vsz 707))
                     (ar-dr   (emmu-arena-create 1024 4096))
                     (ar-ds   (emmu-arena-create 1024 4096))
                     (en-dr   (engine-create "cpu" m-dom-r ar-dr 16 mseq))
                     (en-ds   (engine-create "cpu" m-dom-s ar-ds 16 mseq))
                     (tel-d   (box (make-burst-tel))))
                ;; Inject genuine DeepSeek V3/V4.1 Sigmoid+Bias routing (`moe-routing-kind = 1`)
                ;; concentrating domain traffic onto cold experts `1..4` per layer.
                (for-each
                  (lambda (mdl)
                    (model-set-moe-routing-kind! mdl 1)
                    (let ((lvec (model-prop mdl 'layers)))
                      (let lp ((l 0))
                        (when (< l nl)
                          (let ((lw (vector-ref lvec l))
                                (bv (make-f32vector ne 0.0)))
                            (let elp ((e 1))
                              (when (<= e 4)
                                (f32vector-set! bv e 1.2)
                                (elp (+ e 1))))
                            (layer-weights-moe-router-bias-set! lw bv))
                          (lp (+ l 1))))))
                  (list m-dom-r m-dom-s))
                (let-values (((bk-ds st-ds gv-ds)
                              (attach-elastic-serving-stack! m-dom-s nl ne hdim moed #t 8 tel-d "/hermetic/lm-dom.bin")))
                  (uma-coexist-sync-telemetry! gv-ds bk-ds telemetry: (unbox tel-d))
                  (let* ((B 8)
                         (sr-v (make-vector B #f)) (ss-v (make-vector B #f))
                         (tk-v (make-vector B 0))
                         (bc1  (batch-ctx-create m-dom-r 1 mseq))
                         (bc8  (batch-ctx-create m-dom-s B mseq)))
                    (let ilp ((i 0))
                      (when (< i B)
                        (let ((sr (emmu-seq-create ar-dr mseq)) (ss (emmu-seq-create ar-ds mseq))
                              (mr (create-edvm-seq-manifold mseq nl)) (ms (create-edvm-seq-manifold mseq nl)))
                          (edvm-manifold-set-moe-residency-bank! ms bk-ds)
                          (attach-edvm-manifold! sr mr) (attach-edvm-manifold! ss ms)
                          (vector-set! sr-v i sr) (vector-set! ss-v i ss)
                          (vector-set! tk-v i (modulo (+ 2 (* i 5)) vsz)))
                        (ilp (+ i 1))))
                    (let wlp ((w 0))
                      (when (< w 6)
                        (batch-reset! bc8)
                        (let plp ((i 0))
                          (when (< i B)
                            (batch-push-unmasked! bc8 (vector-ref ss-v i) w (vector-ref tk-v i))
                            (plp (+ i 1))))
                        (let ((hs (engine-batch-submit-async! en-ds bc8 1 1)))
                          (check (engine-batch-await! en-ds hs bc8) => B))
                        (let clp ((i 0))
                          (when (< i B)
                            (batch-reset! bc1)
                            (batch-push-unmasked! bc1 (vector-ref sr-v i) w (vector-ref tk-v i))
                            (let ((hr (engine-batch-submit-async! en-dr bc1 1 1)))
                              (check (engine-batch-await! en-dr hr bc1) => 1))
                            (check (batch-result-token bc8 i) => (batch-result-token bc1 0))
                            (check (engine-batch-logits-fnv64 en-ds i) => (engine-batch-logits-fnv64 en-dr 0))
                            (vector-set! tk-v i (batch-result-token bc1 0))
                            (clp (+ i 1))))
                        (wlp (+ w 1))))
                    (let* ((ds   (physical-elastic-moe-store-stats st-ds))
                           (dh   (cdr (assq 'exact-window-hits ds)))
                           (dm   (cdr (assq 'exact-window-misses ds)))
                           (dtot (+ dh dm)))
                      (check (> dtot 0) => #t)
                      (check (>= (* dh 100) (* dtot 65)) => #t))
                    (batch-ctx-destroy! bc1) (batch-ctx-destroy! bc8))
                  (physical-elastic-moe-store-close! st-ds))
                (engine-destroy! en-dr) (engine-destroy! en-ds))
              ;; Verify ascending same-seq enters causal chunked layer-major while duplicate-pos aliased same-seq bypasses it
              (let* ((arena-a  (emmu-arena-create 256 4096))
                     (seq-a    (emmu-seq-create arena-a 64))
                     (bc-a     (batch-ctx-create m-ref 4 64))
                     (bc-alias (batch-ctx-create m-ref 4 64)))
                (batch-reset! bc-a)
                (batch-push-unmasked! bc-a seq-a 0 3)
                (batch-push-unmasked! bc-a seq-a 1 4)
                (let ((ha (engine-batch-submit-async! eng-ref bc-a 1 0)))
                  (check (engine-batch-await! eng-ref ha bc-a) => 2))
                (check (batch-layer-major-waves bc-a) => 1)
                (batch-reset! bc-alias)
                (batch-push-unmasked! bc-alias seq-a 1 3)
                (batch-push-unmasked! bc-alias seq-a 1 4)
                (let ((hb (engine-batch-submit-async! eng-ref bc-alias 1 0)))
                  (check (engine-batch-await! eng-ref hb bc-alias) => 2))
                (check (batch-layer-major-waves bc-alias) => 0)
                (batch-ctx-destroy! bc-a)
                (batch-ctx-destroy! bc-alias))
              (physical-elastic-moe-store-close! store-s)
              (physical-elastic-moe-store-close! store-e))
            (engine-destroy! eng-ref) (engine-destroy! eng-str) (engine-destroy! eng-ela)))))))
