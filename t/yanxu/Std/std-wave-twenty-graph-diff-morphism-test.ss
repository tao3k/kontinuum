;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-20 (ADR-0210, Ceiling VII) Actor-Fanout Verification Suite:
;;;   - `Std.Testing` `define-algorithm-test-suite` PBT + O(1) complexity check
;;;   - Pairwise Disjoint Target-Cone Permutation Confluence (`REQ-NAGD-1`)
;;;   - All-or-Nothing Atomic Commit & Zero Torn Graph-IR (`REQ-NAGD-2`)
;;;   - Bounded `1 <= K <= 16` Waves & `retries <= 2 -> FALLBACK_SYMBOLIC` (`REQ-NAGD-3`)
;;;   - `>= 8x` Decode-Step Collapse & Stale-Epoch Replay Firewall (`REQ-NAGD-4`)
;;;   - O(K) Exact Undo Rollback + Monotonic Anti-Replay Epoch
;;;   - Live Bridges: Ceiling XXXV Collapse, Wave-19 Byzantine Mesh & Wave-18 Reversible Slab
;;;   - `Std.Codec` RFC-8259 Wire, CLOS-MOP `clos-gen-cache-call-fast!`,
;;;     `:std/interface` `EpistemicStage`, `Std.Telemetry` (`policy-append`)
;;;   - 8-Worker Actor-Fanout Concurrent Seqlock Stress (`0` torn reads)

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism)

(export graph-diff-morphism-spec-test
        wave-twenty-graph-diff-morphism-test)

;; ============================================================================
;; 1. `Std.Testing` Spec-Driven PBT + O(1) Complexity Verification
;; ============================================================================

(define-algorithm-spec GraphDiffMorphismSpec. [AlgorithmVerificationSpec.]
  (engine: GraphDiffMorphismEngine.)
  (feature: 'graph-diff-morphism)
  (zero-ulp?: #t)

  (properties
    (property "disjoint-wave-permutation-confluent-and-order-invariant-digest" (spec)
      (trials: 100)
      (seed: 200210)
      ((base-nid (gen-fixnum-range 0 200))
       (val-seed (gen-fixnum-range 1 50000)))
      (let ((a (graph-diff-morphism-create 512))
            (b (graph-diff-morphism-create 512)))
        (graph-diff-stage-reset! a)
        (graph-diff-stage-reset! b)
        (let lp ((i 0))
          (when (fx< i 8)
            (let ((nid (fx+ base-nid (fx* i 3)))
                  (val (fx+ val-seed (fx* i 97)))
                  (cn  (fxarithmetic-shift-left 1 i)))
              (graph-diff-stage-push! a nid val 0 cn #t 12))
            (lp (fx+ i 1))))
        (let lp ((i 7))
          (when (fx>= i 0)
            (let ((nid (fx+ base-nid (fx* i 3)))
                  (val (fx+ val-seed (fx* i 97)))
                  (cn  (fxarithmetic-shift-left 1 i)))
              (graph-diff-stage-push! b nid val 0 cn #t 12))
            (lp (fx- i 1))))
        (let* ((da (graph-diff-wave-proof-digest a))
               (db (graph-diff-wave-proof-digest b))
               (sa (graph-diff-commit-staged-fast! a))
               (sb (graph-diff-commit-staged-fast! b)))
          (and (eq? sa 'committed)
               (eq? sb 'committed)
               (fx= da db)
               (graph-diff-slab-equal? a b)
               (graph-diff-safe? a)
               (graph-diff-safe? b)))))

    (property "invalid-wave-never-tears-live-graph-ir" (spec)
      (trials: 60)
      (seed: 200211)
      ((nid (gen-fixnum-range 0 120))
       (v1  (gen-fixnum-range 10 9999)))
      (let ((gdm (graph-diff-morphism-create 256))
            (ref (graph-diff-morphism-create 256)))
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm nid v1 0 1 #t 10)
        (graph-diff-stage-push! gdm (fx+ nid 1) (fx+ v1 1) 0 2 #f 10)
        (let ((st (graph-diff-commit-staged-fast! gdm)))
          (and (eq? st 'reject-witness)
               (fx= (graph-diff-epoch gdm) 0)
               (graph-diff-slab-equal? gdm ref)
               (graph-diff-safe? gdm))))))

  (complexity
    (complexity-law "o1-lockfree-seqlock-node-read" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((g (graph-diff-morphism-create n)))
          (graph-diff-stage-reset! g)
          (graph-diff-stage-push! g (fx- n 1) 4242 0 1 #t 16)
          (graph-diff-commit-staged-fast! g)
          (cons g (fx- n 1))))
      (op: (pair _n)
        (graph-diff-node-read-fast (car pair) (cdr pair)))))

  (benchmarks))

(define-algorithm-test-suite graph-diff-morphism-spec-test
  "Std.Testing PBT + O(1) Spec for Wave-20 GraphDiffMorphismEngine."
  GraphDiffMorphismSpec.)

;; ============================================================================
;; 2. Full Ceiling VII (`REQ-NAGD-1..4`), Bridges, Codec, MOP & Actor-Fanout Stress
;; ============================================================================

(def wave-twenty-graph-diff-morphism-test
  (test-suite "Wave-20 (ADR-0210, Ceiling VII) Confluent Still-Slab Graph-IR Diff Morphism"

    (test-case "REQ-NAGD-1/2/4: 16-op confluent commit, overlap/stale/cardinality/tokens guards & O(K) rollback"
      (let ((gdm (graph-diff-morphism-create 1024))
            (ref (graph-diff-morphism-create 1024)))
        ;; 16-op max wave commit (16 * 10 = 160 tokens collapsed >= 8x)
        (graph-diff-stage-reset! gdm)
        (let lp ((i 0))
          (when (fx< i 16)
            (check (graph-diff-stage-push! gdm (fx* i 7) (fx+ 1000 i) 0 (fxarithmetic-shift-left 1 i) #t 10)
                   => #t)
            (lp (fx+ i 1))))
        (check (graph-diff-stage-length gdm) => 16)
        (check (graph-diff-stage-tokens-sum gdm) => 160)
        (check (graph-diff-commit-staged-fast! gdm) => 'committed)
        (check (graph-diff-epoch gdm) => 1)
        (check (graph-diff-node-read-fast gdm 0) => 1000)
        (check (graph-diff-node-read-fast gdm (fx* 15 7)) => 1015)

        ;; O(K) exact undo rollback restores pre-wave slab and advances epoch +1 -> 2
        (check (graph-diff-rollback-last-wave! gdm) => #t)
        (check (graph-diff-epoch gdm) => 2)
        (check (graph-diff-slab-equal? gdm ref) => #t)

        ;; Stale-epoch replay (expected-epoch 0 or 1 < 2) rejected atomically
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 10 999 1 1 #t 12)
        (check (graph-diff-commit-staged-fast! gdm) => 'reject-stale-epoch)
        (check (graph-diff-node-read-fast gdm 10) => 0)

        ;; Target-node overlap & causal-cone bitmask overlap rejected atomically
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 20 111 2 #b0101 #t 12)
        (graph-diff-stage-push! gdm 21 222 2 #b0100 #t 12)
        (check (graph-diff-commit-staged-fast! gdm) => 'reject-overlap)
        (check (graph-diff-node-read-fast gdm 20) => 0)

        ;; Recover streak via valid commit
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 20 111 2 #b0001 #t 12)
        (graph-diff-stage-push! gdm 21 222 2 #b0010 #t 12)
        (check (graph-diff-commit-staged-fast! gdm) => 'committed)
        (check (graph-diff-epoch gdm) => 3)
        (check (graph-diff-retry-streak gdm) => 0)

        ;; Insufficient decode-step collapse (`tokens = 7 < 8`) rejected
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 30 333 3 #b0100 #t 7)
        (check (graph-diff-commit-staged-fast! gdm) => 'reject-witness)

        ;; 17-op overflow cardinality rejected
        (graph-diff-stage-reset! gdm)
        (let lp ((i 0))
          (when (fx< i 16)
            (graph-diff-stage-push! gdm (fx+ 50 i) i 3 (fxarithmetic-shift-left 1 i) #t 8)
            (lp (fx+ i 1))))
        (check (graph-diff-stage-push! gdm 99 99 3 (fxarithmetic-shift-left 1 16) #t 8) => #f)
        (check (graph-diff-commit-staged-fast! gdm) => 'reject-cardinality)
        (check (graph-diff-safe? gdm) => #t)))

    (test-case "REQ-NAGD-3: 3 consecutive invalid waves escalate cleanly to FALLBACK_SYMBOLIC"
      (let ((gdm (graph-diff-morphism-create 128)))
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 1 10 0 1 #f 8)
        (check (graph-diff-commit-staged-fast! gdm) => 'reject-witness)
        (check (graph-diff-retry-streak gdm) => 1)
        (check (graph-diff-mode gdm) => 'active)
        (check (graph-diff-commit-staged-fast! gdm) => 'reject-witness)
        (check (graph-diff-retry-streak gdm) => 2)
        (check (graph-diff-mode gdm) => 'active)
        ;; 3rd consecutive invalid wave triggers deterministic symbolic fallback
        (check (graph-diff-commit-staged-fast! gdm) => 'fallback-symbolic)
        (check (graph-diff-retry-streak gdm) => 2)
        (check (graph-diff-mode gdm) => 'fallback-symbolic)
        ;; Valid wave blocked while in fallback-symbolic until explicit recovery
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 1 10 0 1 #t 12)
        (check (graph-diff-commit-staged-fast! gdm) => 'fallback-symbolic)
        (check (graph-diff-recover-symbolic! gdm) => 'active)
        (check (graph-diff-retry-streak gdm) => 0)
        (check (graph-diff-commit-staged-fast! gdm) => 'committed)
        (check (graph-diff-node-read-fast gdm 1) => 10)
        (check (graph-diff-safe? gdm) => #t)))

    (test-case "Live Cross-Engine Bridges: Ceiling XXXV Collapse, Wave-19 Mesh & Wave-18 Reversible Slab"
      (let* ((gdm   (graph-diff-morphism-create 256))
             (dc    (epistemic-decision-collapse-create 64))
             (mesh  (byzantine-mesh-create "gdm-host" 7 1 1024))
             (rslab (reversible-slab-create 16 64))
             (kA    101)
             (kB    202))
        ;; Seed L0 collapse table: kA depends on cone bit 0 (#b001), kB on bit 1 (#b010)
        (check (epistemic-decision-collapse-seal! dc kA 1 1 1 1 0.92 "y" #f #f #f) => #t)
        (check (epistemic-decision-collapse-seal! dc kB 2 1 1 0 0.95 "x" #f #f #f) => #t)
        (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #f) => 1)
        (check (epistemic-decision-collapse-lookup-fast dc kB 7500 #f) => 0)
        ;; Bridge #1: Wave mutating cone #b001 fences kA (0 zombie resurrection) & preserves kB
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 5 777 0 #b001 #t 12)
        (check (graph-diff-commit-and-fence-collapse! gdm dc) => 'committed)
        (check (epistemic-decision-collapse-lookup-fast dc kA 7500 #f) => +EDC-FAST-CONE-DIRTY+)
        (check (epistemic-decision-collapse-lookup-fast dc kB 7500 #f) => 0)

        ;; Bridge #2: Wave commit publishes order-invariant 56-bit proof into Byzantine Mesh
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 8 888 1 #b0100 #t 16)
        (let ((dig (graph-diff-wave-proof-digest gdm)))
          (check (graph-diff-commit-and-publish-mesh! gdm mesh 3 40) => 'committed-and-published)
          (check (byzantine-mesh-contains-fast mesh (byzantine-mesh-digest->slot mesh dig)) => #t))

        ;; Bridge #3: Wave commit records invertible XOR checkpoint in Wave-18 Reversible Slab
        (reversible-slab-init-cell! rslab 0 12345 #b1000)
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 9 999 2 #b1000 #t 16)
        (check (graph-diff-commit-with-reversible-checkpoint! gdm rslab 0) => 'committed)
        (check (not (fx= (reversible-slab-read-cell-fast rslab 0) 12345)) => #t)
        (reversible-slab-rewind-cone! rslab #b1000)
        (check (reversible-slab-read-cell-fast rslab 0) => 12345)))

    (test-case "Std.Codec RFC-8259 Wire, CLOS-MOP Epoch Cache, EpistemicStage & Std.Telemetry"
      (let* ((gdm  (graph-diff-morphism-create 256))
             (buf  (make-u8vector 512 0)))
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 3 505 0 #b101 #t 16)
        (let* ((hex  (graph-diff-wave-proof-hex gdm))
               (bv   (encode-graph-diff-wave-u8 "wave-001" hex "active" 1 1 16 0 #b101))
               (n    (encode-graph-diff-wave-into! buf 0 "wave-001" hex "active" 1 1 16 0 #b101))
               (dec  (decode-graph-diff-wave-u8 bv)))
          (check (element? GraphDiffWavePacketContract dec) => #t)
          (check n => (u8vector-length bv))
          (check (.@ dec wave-id) => "wave-001")
          (check (.@ dec proof-hex) => hex)
          (check (.@ dec tokens-collapsed) => 16))
        ;; CLOS-MOP epoch-cached regime policy + engine protocol methods
        (let ((cache (make-graph-diff-regime-cache)))
          (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 8 0)
                 => 'fast-still-wave-commit)
          (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 8 2)
                 => 'escalate-symbolic-early)
          (check (clos-gen-cache-call-fast! cache ServingRegimeBase. 17 0)
                 => 'reject-cardinality)
          (check (engine-contract-admissible?
                   GraphDiffMorphismEngine. '((batch-ops . 8) (tokens-per-op . 12) (retry-streak . 0)))
                 => #t)
          (check (engine-contract-admissible?
                   GraphDiffMorphismEngine. '((batch-ops . 17) (tokens-per-op . 12) (retry-streak . 0)))
                 => #f)
          (check (pair? (engine-capabilities GraphDiffMorphismEngine.)) => #t)
          (check (assq 'strategy (engine-specialize GraphDiffMorphismEngine. EpistemicServingRegime.))
                 => '(strategy . still-staged-confluent-wave-atomic-commit)))
        ;; Native `:std/interface` `EpistemicStage`
        (let* ((sink (make-still-telemetry-sink 4 '(committed-ops rejected-waves)))
               (stg  (make-graph-diff-wave-stage 'gdm-commit gdm sink 0 1))
               (res  (using (st (EpistemicStage stg) :- EpistemicStage)
                       (check (st.stage-name) => 'gdm-commit)
                       (st.stage-run '((origin . test))))))
          (check (cdr (assq 'ok? res)) => #t)
          (let-values (((c0 s0 _m0 _l0) (telemetry-sink-read-slot sink 0)))
            (check c0 => 1)
            (check s0 => 1)))
        ;; `Std.Telemetry` `(qualifier policy-append)` + sealed `.mix` derivation
        (let* ((col     (make-graph-diff-telemetry-collector gdm))
               (lines   (telemetry-prometheus-lines col))
               (derived (derive-graph-diff-morphism-engine
                          (.o implementation-name: 'derived-confluent-graph-diff))))
          (check (pair? lines) => #t)
          (check (element? GraphDiffMorphismEngineContract derived) => #t))))

    (test-case "Actor-Fanout 8-Worker Concurrent Seqlock Stress (0 torn reads)"
      (let* ((gdm   (graph-diff-morphism-create 1024))
             (done  (make-atomic-fxbox 0))
             (bad   (make-atomic-fxbox 0))
             (waves 150)
             (writer
              (spawn
                (lambda ()
                  (let lp ((w 1))
                    (when (fx<= w waves)
                      (let ((ep (graph-diff-epoch gdm)))
                        (graph-diff-stage-reset! gdm)
                        (let stg ((i 0))
                          (when (fx< i 16)
                            (graph-diff-stage-push!
                              gdm i (fx+ (fx* w 1000) i) ep (fxarithmetic-shift-left 1 i) #t 8)
                            (stg (fx+ i 1))))
                        (let ((st (graph-diff-commit-staged-fast! gdm)))
                          (unless (eq? st 'committed)
                            (atomic-fxbox-set! bad 1 (memory-order release)))))
                      (lp (fx+ w 1))))
                  (atomic-fxbox-set! done 1 (memory-order release)))))
             (readers
              (let mk ((r 0) (acc '()))
                (if (fx>= r 7)
                  acc
                  (mk (fx+ r 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let lp ((k 0))
                              (when (or (fx= (atomic-fxbox-ref done (memory-order acquire)) 0)
                                        (fx< k 1200))
                                (let* ((idx (fxand k 15))
                                       (v   (graph-diff-node-read-fast gdm idx)))
                                  (unless (or (fx= v 0)
                                              (and (fx>= v 1000)
                                                   (fx= (fxmodulo v 1000) idx)))
                                    (atomic-fxbox-set! bad 1 (memory-order release))))
                                (lp (fx+ k 1))))))
                        acc))))))
        (thread-join! writer)
        (for-each thread-join! readers)
        (check (atomic-fxbox-ref bad (memory-order acquire)) => 0)
        (check (graph-diff-epoch gdm) => waves)
        (check (fxeven? (graph-diff-seqlock-version gdm)) => #t)
        (check (graph-diff-node-read-fast gdm 15) => (fx+ (fx* waves 1000) 15))
        (check (graph-diff-safe? gdm) => #t)
        ;; Deep-hunt boundary check: EpistemicServingRegime direct policy dispatch wave-ops guard
        (check (graph-diff-regime-policy EpistemicServingRegime. 2 0) => 'fast-still-wave-commit)
        (check (graph-diff-regime-policy EpistemicServingRegime. (fx+ +GDM-MAX-WAVE-OPS+ 1) 0) => 'reject-cardinality)))))
