;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-18 Actor-Fanout Verification Suite (ADR-0208):
;;;   - Ceiling XIV `Std.Algorithms` #33 `+reversible-epistemic-continuation`
;;;   - Ceiling XXXIV lock-free zero-alloc `epistemic-decision-collapse-lookup-fast`
;;;   - 100% Zero-`Any` sealed `Record` + `Function.` convergence across `Std.*`
;;;   - Real SRFI-226 multi-shot delimited continuation isolation
;;;   - Live bridges to `EpistemicDecisionCollapseEngine.` & `Std.Cache`
;;;   - Declarative `Std.Codec`, CLOS-MOP `clos-gen-cache-call-fast!`, `EpistemicStage`,
;;;     `Std.Telemetry`, `Std.Testing` PBT/O(1)/Bench, and 8-worker Actor-Fanout seqlock stress

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/cache/store
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/types
        :tao3k/kontinuum/std/algorithms/objects
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/features/reversible-epistemic-continuation/types
        :tao3k/kontinuum/std/algorithms/features/reversible-epistemic-continuation/objects
        :tao3k/kontinuum/std/algorithms/features/reversible-epistemic-continuation/interface)

(export std-wave-eighteen-reversible-continuation-and-fast-collapse-test
        reversible-continuation-spec-test)

;; ============================================================================
;; 1. Declarative `Std.Testing` Spec: PBT, O(1) Complexity & Zero-Alloc Bench
;; ============================================================================

(define-algorithm-spec ReversibleContinuationSpec. [AlgorithmVerificationSpec.]
  (engine: ReversibleContinuationEngine.)
  (feature: 'reversible-epistemic-continuation)
  (zero-ulp?: #t)

  (properties
    (property "group-action-inverse-and-cone-frame" (spec)
      (trials: 160)
      (seed: 180207)
      ((a0 (gen-fixnum-range -1000 1000))
       (b0 (gen-fixnum-range -1000 1000))
       (d1 (gen-fixnum-range -500 500))
       (d2 (gen-fixnum-range 1 65535))
       (db (gen-fixnum-range -500 500)))
      (let ((slab (reversible-slab-create 8 32)))
        (reversible-slab-init-cell! slab 0 a0 1)
        (reversible-slab-init-cell! slab 1 b0 2)
        (let ((ep0 (reversible-slab-epoch-fast slab)))
          (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ d1 1)
          (reversible-slab-apply-delta! slab 1 +REC-OP-ADD+ db 2)
          (reversible-slab-apply-delta! slab 0 +REC-OP-XOR+ d2 1)
          (let ((rev (reversible-slab-rewind-cone! slab 1))
                (ep1 (reversible-slab-epoch-fast slab)))
            (and (fx= rev 2)
                 (fx= (reversible-slab-read-cell-fast slab 0) a0)
                 (fx= (reversible-slab-read-cell-fast slab 1) (fx+ b0 db))
                 (fx> ep1 ep0)
                 (reversible-slab-safe? slab))))))

    (property "irreversible-clobber-fail-closed" (spec)
      (trials: 120)
      (seed: 180208)
      ((v0     (gen-fixnum-range 1 500))
       (bad-op (gen-fixnum-range 3 99)))
      (let ((slab (reversible-slab-create 4 16)))
        (reversible-slab-init-cell! slab 0 v0 1)
        (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 7 1)
        (let ((ok? (reversible-slab-apply-delta! slab 0 bad-op 999 1)))
          (and (not ok?)
               (fx= (reversible-slab-read-cell-fast slab 0) (fx+ v0 7))
               (fx= (reversible-slab-audit-get slab 'rejected-irreversible) 1)
               (reversible-slab-safe? slab))))))

  (complexity
    (complexity-law "o1-lockfree-collapse-fast-lookup" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((dc (epistemic-decision-collapse-create (fxmax 64 (fx* n 2)) 0.75)))
          (let lp ((i 1))
            (when (fx<= i (fxmin n 64))
              (epistemic-decision-collapse-seal!
                dc (fx+ 10000 i) 1 1 1 (fxmodulo i 4) 0.92 "ok" #f #f #f)
              (lp (fx+ i 1))))
          dc))
      (op: (dc _n)
        (epistemic-decision-collapse-lookup-fast dc 10001 7500 #f))))

  (benchmarks
    (benchmark "lockfree-zero-alloc-collapse-lookup-fast" (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 5)
      (setup: ()
        (let ((dc (epistemic-decision-collapse-create 256 0.75)))
          (epistemic-decision-collapse-seal! dc 424242 1 1 1 2 0.95 "B" #f #f #f)
          dc))
      (op: (dc)
        (epistemic-decision-collapse-lookup-fast dc 424242 7500 #f)))

    (benchmark "lockfree-zero-alloc-reversible-read-fast" (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 5)
      (setup: ()
        (let ((slab (reversible-slab-create 16 64)))
          (reversible-slab-init-cell! slab 0 12345 1)
          slab))
      (op: (slab)
        (reversible-slab-read-cell-fast slab 0)))))

(define-algorithm-test-suite
  reversible-continuation-spec-test
  "Wave-18 Reversible Epistemic Continuation & Fast Collapse Spec"
  ReversibleContinuationSpec.)

;; ============================================================================
;; 2. Full Architectural, SRFI-226, Bridge, Codec, MOP & 8-Worker fan-out Suite
;; ============================================================================

(def std-wave-eighteen-reversible-continuation-and-fast-collapse-test
  (test-suite "Wave-18 Reversible Epistemic Continuation, Zero-Alloc Collapse & Zero-Any Std (ADR-0208)"

    (test-case "1. Zero-Any sealed contracts across Reversible #33, Collapse #31 & Cartridge #32"
      (check (element? AlgorithmContract ReversibleContinuationEngine.) => #t)
      (check (element? ReversibleContinuationEngineContract ReversibleContinuationEngine.) => #t)
      (check (element? EpistemicDecisionCollapseEngineContract EpistemicDecisionCollapseEngine.) => #t)
      (check (element? ProofCarryingSkillCartridgeEngineContract ProofCarryingSkillCartridgeEngine.) => #t)
      (check (element? ReversibleEpistemicContinuationFeatureRecord
                       reversible-epistemic-continuation-feature) => #t)
      (let* ((refined (EnableReversibleEpistemicContinuation (.o)))
             (derived (derive-reversible-continuation-engine
                        (.o implementation-name: 'custom-verified-reversible-ring))))
        (check (element? ReversibleEpistemicContinuationFeatureScopeType refined) => #t)
        (check (element? ReversibleContinuationEngineContract derived) => #t)
        (check-exception
          (derive-reversible-continuation-engine (.o unexpected-extra-slot: 1))
          true)))

    (test-case "2. Exact REQ-REEC-1..4 scenarios + 128B still audit slab invariants"
      (let* ((slab (reversible-slab-create 8 64))
             (aslab (reversible-slab-audit-slab slab)))
        (check (reversible-audit-cell-slab? aslab) => #t)
        (check (reversible-slab-init-cell! slab 0 10 1) => #t)
        (check (reversible-slab-init-cell! slab 1 20 2) => #t)
        ;; Scenario REQ-REEC-1: +3 then reject irreversible op 99
        (check (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 3 1) => #t)
        (check (reversible-slab-apply-delta! slab 0 99 500 1) => #f)
        (check (reversible-slab-read-cell-fast slab 0) => 13)
        (check (reversible-slab-audit-get slab 'rejected-irreversible) => 1)
        ;; Scenario REQ-REEC-2 & 4: interleaved Cone A & Cone B + surgical Cone A rewind
        (let ((ep-before (reversible-slab-epoch-fast slab)))
          (check (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 7 1) => #t)
          (check (reversible-slab-apply-delta! slab 1 +REC-OP-ADD+ 9 2) => #t)
          (check (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ -3 1) => #t)
          (check (reversible-slab-rewind-cone! slab 1) => 3)
          (check (reversible-slab-read-cell-fast slab 0) => 10)
          (check (reversible-slab-read-cell-fast slab 1) => 29)
          (check (> (reversible-slab-epoch-fast slab) ep-before) => #t)
          (check (reversible-slab-audit-get slab 'full-recomputes) => 0)
          (check (reversible-slab-safe? slab) => #t))))

    (test-case "3. Real SRFI-226 multi-shot delimited continuation branch isolation (REQ-REEC-3)"
      (let ((base (reversible-slab-create 4 32)))
        (reversible-slab-init-cell! base 0 10 1)
        (reversible-slab-init-cell! base 1 20 2)
        (let ((results
               (reversible-branch-fork-multi-shot
                 base
                 (list (list 'branch-a 0 +REC-OP-ADD+ 8 1)
                       (list 'branch-b 0 +REC-OP-XOR+ 255 1)
                       (list 'branch-c 1 +REC-OP-ADD+ 11 2)
                       (list 'branch-d 0 +REC-OP-ADD+ -5 1))
                 (lambda (iso spec)
                   (list (car spec)
                         (reversible-slab-read-cell-fast iso 0)
                         (reversible-slab-read-cell-fast iso 1))))))
          (check (length results) => 4)
          ;; Base slab completely untouched (zero cross-branch leak!)
          (check (reversible-slab-read-cell-fast base 0) => 10)
          (check (reversible-slab-read-cell-fast base 1) => 20)
          (check (reversible-slab-audit-get base 'branch-forks) => 4)
          (check (reversible-slab-audit-get base 'leaked-effects) => 0)
          ;; Verify each isolated branch got its exact independent state
          (check (cadr (assq 'branch-a results)) => '(branch-a 18 20))
          (check (cadr (assq 'branch-b results)) => (list 'branch-b (fxxor 10 255) 20))
          (check (cadr (assq 'branch-c results)) => '(branch-c 10 31))
          (check (cadr (assq 'branch-d results)) => '(branch-d 5 20)))))

    (test-case "4. Live bridges: Ceiling XXXIV zero-alloc fast collapse & ADR-0205 Std.Cache"
      (let* ((slab (reversible-slab-create 8 32))
             (dc   (epistemic-decision-collapse-create 64 0.75))
             (kA   (decision-collapse-canonical-key "a" "d" "qA" '("x" "y") "m" "mc" 1))
             (kB   (decision-collapse-canonical-key "a" "d" "qB" '("x" "y") "m" "mc" 1))
             (evicted-log '())
             (cstore (make-bounded-cache-store
                       16
                       policy: EpochWatermarkEvictionPolicy.
                       on-evict!: (lambda (k _entry)
                                    (set! evicted-log (cons k evicted-log))))))
        (reversible-slab-init-cell! slab 0 100 1)
        (reversible-slab-init-cell! slab 1 200 2)
        (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 50 1)
        (reversible-slab-apply-delta! slab 1 +REC-OP-ADD+ 25 2)
        (check (epistemic-decision-collapse-seal! dc kA 1 1 1 1 0.91 "y" #f #f #f) => #t)
        (check (epistemic-decision-collapse-seal! dc kB 2 1 1 0 0.95 "x" #f #f #f) => #t)
        ;; Fast lookup hits both cleanly before surgical rewind
        (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #f) => 1)
        (check (epistemic-decision-collapse-lookup-fast dc kB 7500 #f) => 0)
        (check (epistemic-decision-collapse-lookup-fast dc kA 9900 #f) => +EDC-FAST-BELOW-CONF+)
        (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #t) => +EDC-FAST-CONTAMINATED+)
        ;; Surgical rewind of Cone A retracts Cone A in collapse while preserving Cone B!
        (let-values (((reverted new-ep new-wep)
                      (reversible-slab-rewind-and-retract-collapse! slab 1 dc)))
          (check reverted => 1)
          (check (> new-ep 1) => #t)
          (check new-wep => 2)
          (check (reversible-slab-read-cell-fast slab 0) => 100)
          (check (reversible-slab-read-cell-fast slab 1) => 225)
          (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #f) => +EDC-FAST-CONE-DIRTY+)
          (check (epistemic-decision-collapse-lookup-fast dc kB 7500 #f) => 0))
        ;; Std.Cache epoch fence bridge evicts older-epoch entries with zero leaks
        (cache-store-insert! cstore 'old-entry "cone-a" "v1" 100 0 1)
        (cache-store-insert! cstore 'fresh-entry "cone-b" "v2" 100 0 999)
        (let-values (((_rev _ep ev-cnt)
                      (reversible-slab-rewind-and-fence-cache! slab 2 cstore)))
          (check ev-cnt => 1)
          (check (memq 'old-entry evicted-log) => '(old-entry))
          (check (cache-store-lookup! cstore 'fresh-entry 101) => "v2"))))

    (test-case "5. Declarative Std.Codec wire witness, CLOS-MOP epoch cache, EpistemicStage & Std.Telemetry"
      (let* ((slab (reversible-slab-create 8 32)))
        (reversible-slab-init-cell! slab 0 42 1)
        (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 8 1)
        (let* ((wire (encode-reversible-checkpoint-u8 slab))
               (w    (decode-reversible-checkpoint-u8 wire))
               (tiny (make-u8vector 8 0)))
          (check (u8vector? wire) => #t)
          (check (element? ReversibleCheckpointWitnessContract w) => #t)
          (check (.@ w causal-epoch) => (reversible-slab-epoch-fast slab))
          (check (.@ w active-depth) => 1)
          (check (.@ w full-recomputes) => 0)
          (check (.@ w safe?) => #t)
          ;; Fail-closed `-1` on undersized scratch buffer
          (check (reversible-checkpoint-wire-encode-into! tiny 0 2 1 0 0 0 0 0 #t) => -1))
        ;; CLOS-MOP epoch-cached regime dispatch + EpistemicStage + Telemetry Prometheus lines
        (let* ((pcache (make-reversible-policy-cache))
               (stage  (reversible-rewind-stage-create 'cone-a-rewind slab EpistemicServingRegime.))
               (coll   (make-reversible-telemetry-collector slab))
               (lines  (telemetry-prometheus-lines coll)))
          (check (clos-gen-cache-call-fast! pcache EpistemicServingRegime. slab 1)
                 => 'surgical-cone-rewind-and-preserve-clean-l0)
          (check (clos-gen-cache-call-fast! pcache ColdNoveltyServingRegime. slab 1)
                 => 'surgical-cone-rewind-bypass-l0)
          (check (clos-gen-cache-call-fast! pcache RecurrentBarrierServingRegime. slab 1)
                 => 'surgical-cone-rewind-and-epoch-fence)
          (check (clos-gen-cache-call-fast! pcache EpistemicServingRegime. slab 0)
                 => 'noop-empty-cone)
          (using (st (EpistemicStage stage) :- EpistemicStage)
            (check (st.stage-name) => 'cone-a-rewind)
            (let ((out (st.stage-run 1)))
              (check (cdr (assq 'reverted out)) => 1)
              (check (cdr (assq 'safe? out)) => #t)))
          (check (pair? lines) => #t))))

    (test-case "6. 8-worker Actor-Fanout concurrent seqlock stress across Reversible + Fast Collapse"
      (let* ((slab (reversible-slab-create 8 4096))
             (dc   (epistemic-decision-collapse-create 256 0.75))
             (kClean 888001)
             (kFlip  888002)
             (bad-reads (make-atomic-fxbox 0)))
        (reversible-slab-init-cell! slab 0 1000 1)
        (reversible-slab-init-cell! slab 1 7777 2)
        (epistemic-decision-collapse-seal! dc kClean 2 1 1 3 0.96 "clean" #f #f #f)
        (epistemic-decision-collapse-seal! dc kFlip  1 1 1 1 0.93 "flip"  #f #f #f)
        (let* ((readers
                (let lp ((w 0) (acc '()))
                  (if (fx>= w 7)
                    acc
                    (lp (fx+ w 1)
                        (cons
                          (spawn/name
                            'rec-fanout-reader
                            (lambda ()
                              (let rlp ((i 0))
                                (when (fx< i 4000)
                                  (let ((v1 (reversible-slab-read-cell-fast slab 1))
                                        (wc (epistemic-decision-collapse-lookup-fast dc kClean 7500 #f))
                                        (wf (epistemic-decision-collapse-lookup-fast dc kFlip 7500 #f)))
                                    (when (or (not (fx= v1 7777))
                                              (not (fx= wc 3))
                                              (not (or (fx= wf 1) (fx= wf +EDC-FAST-CONE-DIRTY+))))
                                      (atomic-fxbox-fetch-add! bad-reads 1 (memory-order relaxed))))
                                  (rlp (fx+ i 1))))))
                          acc)))))
               (writer
                (spawn/name
                  'rec-fanout-writer
                  (lambda ()
                    (let wlp ((i 0))
                      (when (fx< i 200)
                        (reversible-slab-apply-delta! slab 0 +REC-OP-ADD+ 5 1)
                        (reversible-slab-rewind-and-retract-collapse! slab 1 dc)
                        (epistemic-decision-collapse-reverify-facts! dc 1)
                        (wlp (fx+ i 1))))))))
          (thread-join! writer)
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref bad-reads (memory-order acquire)) => 0)
          (check (reversible-slab-read-cell-fast slab 0) => 1000)
          (check (reversible-slab-read-cell-fast slab 1) => 7777)
          (check (fx= (fxand (reversible-slab-seqlock-version slab) 1) 0) => #t)
          (check (fx>= (epistemic-decision-collapse-probe-slot-fast! dc kClean 7500 2) 0) => #t)
          (check (reversible-slab-safe? slab) => #t)
          (check (epistemic-decision-collapse-safe? dc) => #t))))

    (test-case "7. Slab cell-capacity floor & expansion above minimum 4 cells"
      (let ((expanded (reversible-slab-create 16 64))
            (clamped  (reversible-slab-create 1 64)))
        (check (reversible-slab-num-cells expanded) => 16)
        (check (reversible-slab-num-cells clamped) => 4)
        (reversible-slab-init-cell! expanded 15 4242 3)
        (check (reversible-slab-read-cell-fast expanded 15) => 4242)
        ;; Deep-hunt check: reversible-slab-clone-isolated copies active delta log (L381)
        (reversible-slab-apply-delta! expanded 15 +REC-OP-ADD+ 58 3)
        (check (reversible-slab-read-cell-fast expanded 15) => 4300)
        (let ((cloned (reversible-slab-clone-isolated expanded)))
          (check (reversible-slab-read-cell-fast cloned 15) => 4300)
          (check (reversible-slab-rewind-cone! cloned 3) => 1)
          (check (reversible-slab-read-cell-fast cloned 15) => 4242))))))
