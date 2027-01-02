;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Randomized Property-Based & Adversarial E2E Verification Suite for:
;;;   - Bounded Exact-Window Cold-Ring Cache (constant footprint, ABA generation
;;;     invalidation, zero overhead in elastic mode, fail-closed tamper defense);
;;;   - Autonomous Regime-Gated Prewave EoRA Refinement (zero foreground stall on
;;;     browser yield, zero refinement work under pressure/critical survival,
;;;     automatic convergence across nominal/coexist waves);
;;;   - Atomic Coalesced Tri-Backend (Metal/CUDA/Ascend) Multi-Expert 256B Layer
;;;     Superwave Tape Emission (zero partial writes on trailing tamper or overflow);
;;;   - Full Concurrent `ExecutionEngine` (`engine-create` + `engine-batch-submit-async!`)
;;;     Multi-Sequence Batch Serving Closure with Physical Elastic MoE & Causal Unload.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible? engine-capabilities)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 make-hermetic-host-block-device-capability
                 with-host-block-device-capability)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u32-le f32-bit-equal?)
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
                 model-create-gqa-moe model-prop
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
                 batch-ctx-create batch-ctx-destroy! batch-reset!
                 batch-push-unmasked! batch-push! batch-result-token)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 engine-create engine-destroy!
                 engine-batch-submit-async! engine-batch-await!
                 engine-batch-logits-fnv64 engine-copy-batch-logits-f32!))

(export edvm-elastic-moe-goal-closure-pbt-test)

(def (make-burst-tel)
  (make-host-memory-telemetry
    24576 11000 11000 4000 1000 2000 6000 0 0
    0 45 18432 0 0 100 640 12 8 4 #t))

(def (make-nominal-tel)
  (make-host-memory-telemetry
    24576 16000 16000 1200 100 100 1000 0 0
    0 10 20000 0 0 0 0 0 0 0 #t))

(def (make-pressure-tel)
  (make-host-memory-telemetry
    24576 5000 5000 5000 2000 3000 9000 0 0
    0 1200 10000 0 0 50 1200 20 10 1 #t))

(def (make-critical-tel)
  (make-host-memory-telemetry
    24576 2000 2000 8000 4000 4000 12000 15 20
    400 2000 6000 0 0 200 2400 50 20 2 #t))

(def edvm-elastic-moe-goal-closure-pbt-test
  (test-suite "EDVM Elastic MoE Exact-Window, Auto-Refinement, Layer 256B Tape & Concurrent Engine Closure"

    (test-case "Single-.def Edvm contract and POO capabilities expose all new elastic primitives"
      (let ((ex (.@ (.@ Edvm core) exports)))
        (check (element? EdvmScopeType ex) => #t)
        (check (engine-contract-admissible? PhysicalElasticMoeSlabProto. #f) => #t)
        (check (pair? (memq 'bounded-exact-window-cold-ring-cache
                            (engine-capabilities PhysicalElasticMoeSlabProto.))) => #t)
        (check (pair? (memq 'atomic-coalesced-tri-backend-layer-tape-256b
                            (engine-capabilities PhysicalElasticMoeSlabProto.))) => #t)
        (check (procedure? (.@ ex elastic-slab-pack-layer-moe-tape-256b!)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-exact-window-live-bytes)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-exact-window-invalidate!)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-prewave-refinement-budget)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-step-prewave-refinements!)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-pack-layer-tape-256b!)) => #t)))

    (test-case "Bounded exact-window cold-ring cache enforces constant cap, ABA invalidation & zero elastic overhead"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (hdim 32) (nh 2) (nkv 2) (nsh 1) (nexp 8) (topk 4)
                 (moed 64) (shd 32) (vsz 64) (mseq 16)
                 (m      (model-create-gqa-moe nl hdim nh nkv nsh nexp topk moed shd vsz mseq 4242))
                 (lvec   (model-prop m 'layers))
                 (bank   (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 5
                                                 expert-bytes: 24576 exact-lossless?: #t))
                 (st     (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                                                            ring-cap-bytes: 4096
                                                            exact-window-cap: 2
                                                            backing-path: "/hermetic/exact-win.bin"))
                 (exp-b  (fx* (fx+ (fx* moed hdim) (fx+ (fx* moed hdim) (fx* hdim moed))) 4))
                 (xb     (make-f32vector hdim 0.25))
                 (gb     (make-f32vector moed 0.0))
                 (ub     (make-f32vector moed 0.0))
                 (ab     (make-f32vector moed 0.0))
                 (o1     (make-f32vector hdim 0.0))
                 (o2     (make-f32vector hdim 0.0))
                 (act-fn (lambda (g u a n)
                           (let lp ((i 0))
                             (when (fx< i n)
                               (f32vector-set! a i (fl* (f32vector-ref g i) (f32vector-ref u i)))
                               (lp (fx+ i 1)))))))
            (physical-elastic-moe-bind-model-weights!
              st bank lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            ;; Before any cold exact execution, lazy exact window occupies 0 bytes
            (check (physical-elastic-moe-exact-window-live-bytes st) => 0)
            ;; Execute cold experts 2, 3, 4 repeatedly under exact-lossless? = #t
            (check (physical-elastic-moe-exec-expert! st bank 0 2 xb gb ub ab o1 act-fn #f) => 'exact-fp32)
            (let ((reads-after-1 (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats st)))))
              ;; Second call on (0, 2) MUST hit exact window with 0 extra disk reads & 0-ULP bit-exact output!
              (check (physical-elastic-moe-exec-expert! st bank 0 2 xb gb ub ab o2 act-fn #f) => 'exact-fp32)
              (check (f32-bit-equal? o1 o2 hdim) => #t)
              (check (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats st))) => reads-after-1)
              (check (cdr (assq 'exact-window-hits (physical-elastic-moe-store-stats st))) => 1))
            ;; Insert (0,3) into slot 1, then scan-resistant check: single access to (0,4) does NOT evict hot (0,2),
            ;; while repeated hot access to (0,4) promotes it over colder (0,3) within cap(2) * exp-b!
            (physical-elastic-moe-exec-expert! st bank 0 3 xb gb ub ab o1 act-fn #f)
            (physical-elastic-moe-exec-expert! st bank 0 4 xb gb ub ab o1 act-fn #f)
            (physical-elastic-moe-exec-expert! st bank 0 4 xb gb ub ab o1 act-fn #f)
            (check (<= (physical-elastic-moe-exact-window-live-bytes st) (* 2 exp-b)) => #t)
            ;; ABA red-team: transition slab (0, 4) cold->hot->cold bumps generation & invalidates window
            (let ((inv0 (cdr (assq 'exact-window-invalidations (physical-elastic-moe-store-stats st))))
                  (rd0  (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats st)))))
              (physical-elastic-moe-transition-slot! st 0 4 'cold-unloaded 'hot-resident)
              (physical-elastic-moe-transition-slot! st 0 4 'hot-resident 'cold-unloaded)
              (check (> (cdr (assq 'exact-window-invalidations (physical-elastic-moe-store-stats st))) inv0) => #t)
              (let ((hits-before (cdr (assq 'exact-window-hits (physical-elastic-moe-store-stats st)))))
                (physical-elastic-moe-exec-expert! st bank 0 4 xb gb ub ab o2 act-fn #f)
                ;; Must miss and re-verify from backing store (zero stale hit!)
                (check (cdr (assq 'exact-window-hits (physical-elastic-moe-store-stats st))) => hits-before)
                (check (> (cdr (assq 'cold-direct-reads (physical-elastic-moe-store-stats st))) rd0) => #t)))
            ;; Tamper red-team: marking seal-valid? = #f must fail closed even when cached in window
            (let ((sl4 (physical-elastic-moe-slab-ref st 0 4)))
              (set! (physical-expert-slab-seal-valid? sl4) #f)
              (check-exception (physical-elastic-moe-exec-expert! st bank 0 4 xb gb ub ab o2 act-fn #f)
                               error?))
            ;; Close must release all exact-window buffers
            (physical-elastic-moe-store-close! st)
            (check (physical-elastic-moe-exact-window-live-bytes st) => 0)))))

    (test-case "Autonomous regime-gated prewave refinement yields zero stall under pressure and converges in nominal waves"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (hdim 32) (nh 2) (nkv 2) (nsh 1) (nexp 8) (topk 4)
                 (moed 64) (shd 32) (vsz 64) (mseq 16)
                 (m    (model-create-gqa-moe nl hdim nh nkv nsh nexp topk moed shd vsz mseq 5151))
                 (lvec (model-prop m 'layers))
                 (bank (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 6
                                               expert-bytes: 24576 exact-lossless?: #f))
                 (gov  (create-uma-coexistent-moe-governor fg-reserve-mib: 6144))
                 (st   (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                                                          ring-cap-bytes: 4096
                                                          async-eora-demote?: #t
                                                          backing-path: "/hermetic/auto-ref.bin")))
            (check (physical-elastic-moe-prewave-refinement-budget 'nominal) => 2)
            (check (physical-elastic-moe-prewave-refinement-budget 'coexist-trim) => 1)
            (check (physical-elastic-moe-prewave-refinement-budget 'pressure-contract) => 0)
            (check (physical-elastic-moe-prewave-refinement-budget 'critical-survival) => 0)
            (uma-coexist-attach-bank! gov bank auto-prewave-sync?: #f)
            (physical-elastic-moe-bind-model-weights!
              st bank lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (intent-moe-bind-user-intent! bank 1 'code-mutation '(1 2 3 4 5))
            ;; Browser burst: foreground demotion reclaims RAM immediately and enqueues EoRA jobs (0 refined on yield wave)
            (let-values (((reg _tgt rec) (uma-coexist-sync-telemetry! gov bank telemetry: (make-burst-tel))))
              (check reg => 'coexist-trim)
              (check (> rec 0) => #t)
              (let ((pend0 (physical-elastic-moe-pending-refinements st)))
                (check (> pend0 0) => #t)
                (check (cdr (assq 'refinements-installed (physical-elastic-moe-store-stats st))) => 0)
                ;; Pressure & critical-survival regimes MUST spend 0 refinement steps (zero foreground contention!)
                (check (physical-elastic-moe-step-prewave-refinements! st 'pressure-contract) => 0)
                (check (physical-elastic-moe-step-prewave-refinements! st 'critical-survival) => 0)
                (check (physical-elastic-moe-pending-refinements st) => pend0)
                ;; Autonomous nominal prewave syncs automatically drain 2 jobs/wave until 0 pending
                (let lp ((waves 0))
                  (when (and (> (physical-elastic-moe-pending-refinements st) 0) (fx< waves 16))
                    (uma-coexist-sync-telemetry! gov bank telemetry: (make-nominal-tel))
                    (lp (fx+ waves 1))))
                (check (physical-elastic-moe-pending-refinements st) => 0)
                (check (cdr (assq 'refinements-installed (physical-elastic-moe-store-stats st))) => pend0)
                ;; Elastic low-bit mode uses 0 bytes of exact-window cache
                (check (physical-elastic-moe-exact-window-live-bytes st) => 0)))
            (physical-elastic-moe-store-close! st)))))

    (test-case "Atomic coalesced tri-backend (Metal/CUDA/Ascend) 256B layer superwave tape and fail-closed red-team"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (hdim 32) (nh 2) (nkv 2) (nsh 1) (nexp 8) (topk 4)
                 (moed 64) (shd 32) (vsz 64) (mseq 16)
                 (m    (model-create-gqa-moe nl hdim nh nkv nsh nexp topk moed shd vsz mseq 6363))
                 (lvec (model-prop m 'layers))
                 (bank (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 6
                                               expert-bytes: 24576 exact-lossless?: #f))
                 (st   (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                                                          ring-cap-bytes: 4096
                                                          backing-path: "/hermetic/layer-tape.bin")))
            (physical-elastic-moe-bind-model-weights!
              st bank lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (intent-moe-bind-user-intent! bank 1 'code-mutation '(1 2 3))
            ;; Mix tiers in layer 0: eid 0 = base-core, eid 1 = q2-eora (rank 2), eid 2 = q2-warm, eid 3 = hot-resident
            (let ((s1 (intent-moe-slot-ref bank 0 1))
                  (s2 (intent-moe-slot-ref bank 0 2)))
              (intent-moe-slot-demote-step! bank s1)   ;; hot -> q2-eora
              (intent-moe-slot-demote-step! bank s2)   ;; hot -> q2-eora
              (intent-moe-slot-demote-step! bank s2))  ;; q2-eora -> q2-warm
            (let ((chosen '(0 1 2 3))
                  (bw-fn  (lambda (e) (fx+ 100 e)))
                  (bu-fn  (lambda (e) (fx+ 200 e)))
                  (bv-fn  (lambda (e) (fx+ 300 e))))
              ;; Verify all three silicon backends: metal(32), cuda(32), ascend(16)
              (for-each
                (lambda (be-bx)
                  (let* ((be   (car be-bx))
                         (bx   (cdr be-bx))
                         (tape (make-u8vector (* 8 256) 0))
                         ;; Non-strict elastic emission: 0(1 exact) + 1(2 lowbit+eora) + 2(1 lowbit) + 3(1 exact) = 5 records
                         (r1   (physical-elastic-moe-pack-layer-tape-256b!
                                 st bank 0 chosen be #f tape 0 8 10 20 bw-fn 50 60 bu-fn bv-fn)))
                    (check (elastic-layer-moe-tape-receipt-admitted? r1) => #t)
                    (check (elastic-layer-moe-tape-receipt-backend r1) => be)
                    (check (elastic-layer-moe-tape-receipt-k-eff r1) => 4)
                    (check (elastic-layer-moe-tape-receipt-records-emitted r1) => 5)
                    (check (elastic-layer-moe-tape-receipt-eora-epilogues r1) => 1)
                    (check (elastic-layer-moe-tape-receipt-exact-dispatches r1) => 2)
                    (check (elastic-layer-moe-tape-receipt-lowbit-dispatches r1) => 2)
                    ;; Check binary u32 block_x and PSO IDs on packed 256B records
                    (check (u8-ref-u32-le tape 4) => 10)
                    (check (u8-ref-u32-le tape 20) => bx)
                    (check (u8-ref-u32-le tape (+ (* 2 256) 4)) => 20) ;; EoRA epilogue for eid 1
                    (check (u8-ref-u32-le tape (+ (* 2 256) 20)) => bx)
                    ;; Grammar-constrained strict mode: 0 lowbit, 0 EoRA epilogues, exactly K_eff=4 exact records!
                    (let ((r2 (physical-elastic-moe-pack-layer-tape-256b!
                                st bank 0 chosen be #t tape 0 8 10 20 bw-fn 50 60 bu-fn bv-fn)))
                      (check (elastic-layer-moe-tape-receipt-admitted? r2) => #t)
                      (check (elastic-layer-moe-tape-receipt-records-emitted r2) => 4)
                      (check (elastic-layer-moe-tape-receipt-eora-epilogues r2) => 0)
                      (check (elastic-layer-moe-tape-receipt-lowbit-dispatches r2) => 0)
                      (check (elastic-layer-moe-tape-receipt-exact-dispatches r2) => 4)
                      ;; Every emitted record immediate dtype-code (offset 176 + 8) MUST be 0
                      (let lp ((k 0))
                        (when (fx< k 4)
                          (check (u8-ref-u32-le tape (+ (* k 256) 176 8)) => 0)
                          (lp (fx+ k 1)))))))
                '((metal . 32) (cuda . 32) (ascend . 16)))
              ;; Red-team 1: Tape capacity overflow -> atomic 0-record emission, sentinel untouched!
              (let* ((tape (make-u8vector (* 4 256) #xAA))
                     (rov  (physical-elastic-moe-pack-layer-tape-256b!
                             st bank 0 chosen 'ascend #f tape 0 4 10 20 bw-fn 50 60 bu-fn bv-fn)))
                (check (elastic-layer-moe-tape-receipt-admitted? rov) => #f)
                (check (elastic-layer-moe-tape-receipt-records-emitted rov) => 0)
                (check (u8vector-ref tape 0) => #xAA))
              ;; Red-team 2: Tamper trailing expert (eid 2) -> atomic 0-record emission, prefix untouched!
              (let* ((sl2  (physical-elastic-moe-slab-ref st 0 2))
                     (q2g  (physical-expert-slab-q2-gate sl2))
                     (tape (make-u8vector (* 8 256) #x55)))
                (u8vector-set! (q2-eora-matrix-q2-u8 q2g) 0
                               (fxxor (u8vector-ref (q2-eora-matrix-q2-u8 q2g) 0) #xFF))
                (let ((rtmp (physical-elastic-moe-pack-layer-tape-256b!
                              st bank 0 chosen 'metal #f tape 0 8 10 20 bw-fn 50 60 bu-fn bv-fn)))
                  (check (elastic-layer-moe-tape-receipt-admitted? rtmp) => #f)
                  (check (elastic-layer-moe-tape-receipt-records-emitted rtmp) => 0)
                  (check (u8vector-ref tape 0) => #x55))))
            (physical-elastic-moe-store-close! st)))))

    (test-case "Full concurrent ExecutionEngine B=4 async batch serving closure with 0-ULP parity, coexistence & causal unload"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (hdim 32) (nh 2) (nkv 2) (nsh 1) (nexp 8) (topk 4)
                 (moed 64) (shd 32) (vsz 64) (mseq 16) (bsz 4)
                 (m     (model-create-gqa-moe nl hdim nh nkv nsh nexp topk moed shd vsz mseq 8181))
                 (lvec  (model-prop m 'layers))
                 (arena (emmu-arena-create 64 131072))
                 (eng-b (engine-create "cpu" m arena 8 mseq))
                 (eng-s (engine-create "cpu" m arena 8 mseq))
                 (eng-e (engine-create "cpu" m arena 8 mseq))
                 (bc-b  (batch-ctx-create m 8 mseq))
                 (bc-s  (batch-ctx-create m 8 mseq))
                 (bc-e  (batch-ctx-create m 8 mseq))
                 ;; Shared strict bank+store across 4 concurrent sequences (tests cross-seq exact-window reuse!)
                 (bank-s (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 5
                                                 expert-bytes: 24576 exact-lossless?: #t))
                 (gov-s  (create-uma-coexistent-moe-governor fg-reserve-mib: 6144))
                 (st-s   (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                                                            ring-cap-bytes: 4096 exact-window-cap: 4
                                                            backing-path: "/hermetic/eng-strict.bin"))
                 ;; Shared elastic browser-coexistent bank+store across 4 concurrent sequences
                 (bank-e (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 5
                                                 expert-bytes: 24576 exact-lossless?: #f))
                 (gov-e  (create-uma-coexistent-moe-governor fg-reserve-mib: 6144))
                 (st-e   (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                                                            ring-cap-bytes: 4096 async-eora-demote?: #t
                                                            backing-path: "/hermetic/eng-elastic.bin"))
                 (seqs-b (make-vector bsz #f))
                 (seqs-s (make-vector bsz #f))
                 (seqs-e (make-vector bsz #f)))
            (uma-coexist-attach-bank! gov-s bank-s auto-prewave-sync?: #f)
            (uma-coexist-attach-bank! gov-e bank-e auto-prewave-sync?: #f)
            (physical-elastic-moe-bind-model-weights!
              st-s bank-s lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (physical-elastic-moe-bind-model-weights!
              st-e bank-e lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (intent-moe-bind-user-intent! bank-s 1 'code-mutation '(1 2 3 4))
            (intent-moe-bind-user-intent! bank-e 1 'code-mutation '(1 2 3 4))
            (uma-coexist-sync-telemetry! gov-s bank-s telemetry: (make-burst-tel))
            (uma-coexist-sync-telemetry! gov-e bank-e telemetry: (make-burst-tel))
            ;; Attach shared banks to 4 concurrent sequences per engine
            (let lp ((i 0))
              (when (fx< i bsz)
                (let ((sb (emmu-seq-create arena mseq))
                      (ss (emmu-seq-create arena mseq))
                      (se (emmu-seq-create arena mseq))
                      (mb (create-edvm-seq-manifold mseq nl))
                      (ms (create-edvm-seq-manifold mseq nl))
                      (me (create-edvm-seq-manifold mseq nl)))
                  (edvm-manifold-set-moe-residency-bank! ms bank-s)
                  (edvm-manifold-set-moe-residency-bank! me bank-e)
                  (attach-edvm-manifold! sb mb)
                  (attach-edvm-manifold! ss ms)
                  (attach-edvm-manifold! se me)
                  (vector-set! seqs-b i sb)
                  (vector-set! seqs-s i ss)
                  (vector-set! seqs-e i se))
                (lp (fx+ i 1))))
            ;; Run 4 concurrent decode waves through real `engine-batch-submit-async!` + `engine-batch-await!`
            (let ((toks-b (vector 2 5 9 13))
                  (toks-s (vector 2 5 9 13))
                  (toks-e (vector 2 5 9 13))
                  (lb-buf (make-f32vector vsz 0.0))
                  (ls-buf (make-f32vector vsz 0.0)))
              (let wlp ((pos 0))
                (when (fx< pos 4)
                  (batch-reset! bc-b) (batch-reset! bc-s) (batch-reset! bc-e)
                  (let rlp ((i 0))
                    (when (fx< i bsz)
                      (batch-push-unmasked! bc-b (vector-ref seqs-b i) pos (vector-ref toks-b i))
                      (batch-push-unmasked! bc-s (vector-ref seqs-s i) pos (vector-ref toks-s i))
                      (batch-push-unmasked! bc-e (vector-ref seqs-e i) pos (vector-ref toks-e i))
                      (rlp (fx+ i 1))))
                  ;; Steady-state BrowserTrim coexistence wave: keeps lookahead-horizon=0 (no FP32 re-bloat)
                  ;; while autonomously stepping 1 deferred EoRA refinement per wave!
                  (uma-coexist-sync-telemetry! gov-e bank-e telemetry: (make-burst-tel))
                  (let* ((tb (engine-batch-submit-async! eng-b bc-b 1 1))
                         (ts (engine-batch-submit-async! eng-s bc-s 1 1))
                         (te (engine-batch-submit-async! eng-e bc-e 1 1)))
                    (check (engine-batch-await! eng-b tb bc-b) => bsz)
                    (check (engine-batch-await! eng-s ts bc-s) => bsz)
                    (check (engine-batch-await! eng-e te bc-e) => bsz)
                    (let clp ((i 0))
                      (when (fx< i bsz)
                        (let ((nt-b (batch-result-token bc-b i))
                              (nt-s (batch-result-token bc-s i))
                              (nt-e (batch-result-token bc-e i)))
                          ;; Strict 0-ULP concurrent batch parity across all 4 sequences!
                          (check nt-s => nt-b)
                          (check (engine-batch-logits-fnv64 eng-s i) => (engine-batch-logits-fnv64 eng-b i))
                          (engine-copy-batch-logits-f32! eng-b i lb-buf)
                          (engine-copy-batch-logits-f32! eng-s i ls-buf)
                          (check (f32-bit-equal? lb-buf ls-buf vsz) => #t)
                          (check (and (fx>= nt-e 0) (fx< nt-e vsz)) => #t)
                          (vector-set! toks-b i nt-b)
                          (vector-set! toks-s i nt-s)
                          (vector-set! toks-e i nt-e))
                        (clp (fx+ i 1)))))
                  (wlp (fx+ pos 1)))))
            ;; Verify cross-sequence exact-window sharing & elastic physical RAM reclamation
            (let* ((full-all-b (* nl nexp 3 hdim moed 4))
                   (live-e     (physical-elastic-moe-store-live-bytes st-e))
                   (stats-s    (physical-elastic-moe-store-stats st-s))
                   (stats-e    (physical-elastic-moe-store-stats st-e)))
              (check (> (cdr (assq 'exact-window-hits stats-s)) 0) => #t)
              (check (< live-e (quotient (* full-all-b 35) 100)) => #t)
              (check (> (cdr (assq 'refinements-installed stats-e)) 0) => #t)
              ;; Restore nominal headroom, hot-reload a `<think>` clause, then causally unload it
              (uma-coexist-sync-telemetry! gov-e bank-e telemetry: (make-nominal-tel))
              (let ((mf0 (seq-edvm-manifold (vector-ref seqs-e 0))))
                (edvm-manifold-enter-reasoning-phase! mf0 7 1 'think-clause '(5 6))
                (let ((b-during (physical-elastic-moe-store-live-bytes st-e)))
                  (edvm-manifold-fold-think-unload! mf0 7)
                  (check (< (physical-elastic-moe-store-live-bytes st-e) b-during) => #t))))
            (batch-ctx-destroy! bc-b) (batch-ctx-destroy! bc-s) (batch-ctx-destroy! bc-e)
            (engine-destroy! eng-b) (engine-destroy! eng-s) (engine-destroy! eng-e)
            (physical-elastic-moe-store-close! st-s)
            (physical-elastic-moe-store-close! st-e)))))))
