;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-21 (ADR-0211, Ceiling X, `REQ-CCCR-1..4`) True-SMP Verification Suite:
;;;   - `Std.Testing` `define-algorithm-test-suite` PBT + O(1) complexity check
;;;   - Independent Sound Over-Approximate Pre-Execution Refutation (`REQ-CCCR-1`)
;;;   - Zero False Rejections & M1 Witness-Verified Peer Censorship Defense (`REQ-CCCR-2`)
;;;   - Monotonic `still`-Bitset Retention & O(1) Retry-Amnesia Blocking (`REQ-CCCR-3`)
;;;   - Finite Lyapunov Conservation & Cost Dominance + Order-Invariant XOR Digest (`REQ-CCCR-4`)
;;;   - 3 Live Bridges: Wave-20 Graph-Diff (#36), Wave-19 Byzantine Mesh (#35),
;;;     and Bi-Temporal Causal-IR / Abduction Loop (`causal-extract-minimal-unsat-core`)
;;;   - `Std.Codec` RFC-8259 Wire, CLOS-MOP `clos-gen-cache-call-fast!`,
;;;     `:std/interface` `EpistemicStage`, `Std.Telemetry` (`policy-append`)
;;;   - 8-Worker True-SMP Concurrent Seqlock Stress (`0` torn reads)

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
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop)

(export counterfactual-causal-refutation-spec-test
        wave-twentyone-counterfactual-causal-refutation-test)

;; ============================================================================
;; 1. `Std.Testing` Spec-Driven PBT + O(1) Complexity Verification
;; ============================================================================

(define-algorithm-spec CccrStillBitsetSpec. [AlgorithmVerificationSpec.]
  (engine: CounterfactualCausalRefutationEngine.)
  (feature: 'counterfactual-causal-refutation)
  (zero-ulp?: #t)

  (properties
    (property "order-invariant-xor-digest-and-monotonic-unsat-core" (spec)
      (trials: 100)
      (seed: 200211)
      ((m1 (gen-fixnum-range 1 500))
       (d1 (gen-fixnum-range 1 200))
       (d2 (gen-fixnum-range 1 200))
       (wseed (gen-fixnum-range 10 50000)))
      (let* ((m2 (fx+ m1 d1))
             (m3 (fx+ m2 d2))
             (a  (cccr-store-create 1024))
             (b  (cccr-store-create 1024)))
        (cccr-mark-doomed-class! a m1) (cccr-mark-doomed-class! a m2) (cccr-mark-doomed-class! a m3)
        (cccr-mark-doomed-class! b m1) (cccr-mark-doomed-class! b m2) (cccr-mark-doomed-class! b m3)
        ;; Insert in forward order into A, reversed order into B
        (and (eq? (cccr-gate-candidate-fast! a m1 #b001 #f #f (fx+ wseed 11)) 'refuted-pre-exec)
             (eq? (cccr-gate-candidate-fast! a m2 #b010 #f #f (fx+ wseed 22)) 'refuted-pre-exec)
             (eq? (cccr-gate-candidate-fast! a m3 #b100 #f #f (fx+ wseed 33)) 'refuted-pre-exec)
             (eq? (cccr-gate-candidate-fast! b m3 #b100 #f #f (fx+ wseed 33)) 'refuted-pre-exec)
             (eq? (cccr-gate-candidate-fast! b m1 #b001 #f #f (fx+ wseed 11)) 'refuted-pre-exec)
             (eq? (cccr-gate-candidate-fast! b m2 #b010 #f #f (fx+ wseed 22)) 'refuted-pre-exec)
             (fx= (cccr-unsat-core-digest a) (cccr-unsat-core-digest b))
             (string=? (cccr-unsat-core-hex a) (cccr-unsat-core-hex b))
             (fx= (cccr-lyapunov-potential-fast a) 0)
             (fx= (cccr-lyapunov-potential-fast b) 0)
             (cccr-forbidden-fast? a m1)
             (cccr-forbidden-fast? a m2)
             (cccr-forbidden-fast? a m3)
             ;; Repeat proposal blocked in O(1) without extra refutation cost
             (eq? (cccr-gate-candidate-fast! a m2 #b010 #f #f (fx+ wseed 22)) 'blocked-unsat-core)
             (cccr-safe? a)
             (cccr-safe? b))))

    (property "sound-over-approx-never-falsely-rejects-valid-motif" (spec)
      (trials: 100)
      (seed: 200212)
      ((valid-m  (gen-fixnum-range 600 999))
       (doomed-m (gen-fixnum-range 1 500))
       (wit      (gen-fixnum-range 1 99999)))
      (let ((st (cccr-store-create 1024)))
        (cccr-mark-doomed-class! st doomed-m)
        (let ((r1 (cccr-gate-candidate-fast! st doomed-m #b11 #f #f wit))
              ;; Malicious peer tries to censor `valid-m`
              (r2 (cccr-admit-peer-clause! st valid-m #b11 (fx+ wit 7) (lambda (m _c) (fx= m valid-m))))
              ;; Valid candidate arrives and MUST pass cleanly
              (r3 (cccr-gate-candidate-fast! st valid-m #b11 #t #t 0)))
          (and (eq? r1 'refuted-pre-exec)
               (eq? r2 'rejected-peer-censorship)
               (eq? r3 'admitted-valid)
               (not (cccr-forbidden-fast? st valid-m))
               (cccr-safe? st))))))

  (complexity
    (complexity-law "still-bitset-forbidden-lookup-O1" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((st (cccr-store-create n)))
          (let lp ((i 0))
            (when (fx< i (fxmin n 64))
              (cccr-gate-candidate-fast! st (fx* i 1) 1 #f #f (fx+ i 100))
              (lp (fx+ i 1))))
          st))
      (op: (st n)
        (cccr-forbidden-fast? st (fxand (fx- n 1) 63)))))

  (benchmarks))

(define-algorithm-test-suite counterfactual-causal-refutation-spec-test
  "Std.Testing PBT + O(1) Spec for Wave-21 CounterfactualCausalRefutationEngine."
  CccrStillBitsetSpec.)

;; ============================================================================
;; 2. Full Functional, Bridge, Codec/MOP, & 8-Worker True-SMP Verification
;; ============================================================================

(def wave-twentyone-counterfactual-causal-refutation-test
  (test-suite "Wave-21 Counterfactual Causal-Graph Refutation Still-Bitset Engine (#37)"

    (test-case "REQ-CCCR-1..4: Sound refutation, zero false rejection, retry amnesia & Lyapunov exhaustion"
      (let ((st (cccr-store-create 1024 80 12000)))
        ;; Register 6 finite doomed classes {1..6}
        (for-each (lambda (m) (check (cccr-mark-doomed-class! st m) => #t)) '(1 2 3 4 5 6))
        (check (cccr-lyapunov-potential-fast st) => 6)
        ;; Scenario 1: motif 1 refuted pre-exec in 80 us avoiding 12,000 us build
        (check (cccr-precheck-fast st 1 #f) => 'refute-needed)
        (check (cccr-gate-candidate-fast! st 1 #b0001 #f #f 1001) => 'refuted-pre-exec)
        (check (cccr-forbidden-fast? st 1) => #t)
        (check (cccr-witness-ref-fast st 1) => 1001)
        (check (cccr-cone-ref-fast st 1) => #b0001)
        (check (cccr-lyapunov-potential-fast st) => 5)
        ;; Scenario 3: motif 2 proposed 3x -> 1 refute + 2 O(1) amnesia blocks
        (check (cccr-gate-candidate-fast! st 2 #b0010 #f #f 1002) => 'refuted-pre-exec)
        (check (cccr-precheck-fast st 2 #f) => 'blocked-unsat-core)
        (check (cccr-gate-candidate-fast! st 2 #b0010 #f #f 1002) => 'blocked-unsat-core)
        (check (cccr-gate-candidate-fast! st 2 #b0010 #f #f 1002) => 'blocked-unsat-core)
        ;; Unsound witness claiming concretely valid motif 7 is doomed MUST NOT poison bitset
        (check (cccr-gate-candidate-fast! st 7 #b0100 #f #t 9999) => 'rejected-unsound-witness)
        (check (cccr-forbidden-fast? st 7) => #f)
        ;; Exhaust remaining doomed motifs {3,4,5,6} -> strict descent 4 -> 3 -> 2 -> 1 -> 0
        (let lp ((ms '(3 4 5 6)) (expected 3))
          (when (pair? ms)
            (check (cccr-gate-candidate-fast! st (car ms) #b1000 #f #f (fx+ 1000 (car ms)))
                   => 'refuted-pre-exec)
            (check (cccr-lyapunov-potential-fast st) => expected)
            (lp (cdr ms) (fx- expected 1))))
        ;; Scenario 2: valid motif 7 passes cleanly after all 6 refutations
        (check (cccr-precheck-fast st 7 #t) => 'valid-fast)
        (check (cccr-gate-candidate-fast! st 7 #b0100 #t #t 0) => 'admitted-valid)
        (check (cccr-safe? st) => #t)
        (let ((tel (cccr-telemetry st)))
          (check (cdr (assq 'forbidden-count tel)) => 6)
          (check (cdr (assq 'remaining-doomed tel)) => 0)
          (check (cdr (assq 'refutations tel)) => 6)
          (check (cdr (assq 'amnesia-blocks tel)) => 2)
          (check (cdr (assq 'valid-admits tel)) => 1)
          (check (cdr (assq 'censorship-rejects tel)) => 1)
          (check (cdr (assq 'false-rejections tel)) => 0)
          (check (cdr (assq 'wasted-builds tel)) => 0)
          (check (cdr (assq 'total-refute-us tel)) => 480)
          (check (cdr (assq 'avoided-build-us tel)) => 96000))))

    (test-case "Bridge 1 -> Wave-20 Graph-Diff Morphism (#36): Pre-exec gate prevents wasted slab commits"
      (let ((st  (cccr-store-create 512))
            (gdm (graph-diff-morphism-create 128)))
        (cccr-mark-doomed-class! st 42)
        ;; Stage a Graph-IR wave tagged with doomed motif 42 -> MUST abort with 0 slab mutations
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 10 777 0 #b0001 #t 8)
        (let-values (((v1 c1) (cccr-gate-and-commit-graph-diff! st gdm 42 #b0001 #f #f 4242)))
          (check v1 => 'refuted-pre-exec)
          (check c1 => 'not-committed)
          (check (graph-diff-epoch gdm) => 0)
          (check (graph-diff-node-read-fast gdm 10) => 0))
        ;; Repeat proposal of motif 42 -> O(1) blocked, still 0 slab mutations
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 10 888 0 #b0001 #t 8)
        (let-values (((v2 c2) (cccr-gate-and-commit-graph-diff! st gdm 42 #b0001 #f #f 4242)))
          (check v2 => 'blocked-unsat-core)
          (check c2 => 'not-committed)
          (check (graph-diff-epoch gdm) => 0)
          (check (graph-diff-node-read-fast gdm 10) => 0))
        ;; Valid motif 99 -> admitted and atomically committed to Graph-IR slab
        (graph-diff-stage-reset! gdm)
        (graph-diff-stage-push! gdm 10 999 0 #b0001 #t 8)
        (let-values (((v3 c3) (cccr-gate-and-commit-graph-diff! st gdm 99 #b0001 #t #t 0)))
          (check v3 => 'admitted-valid)
          (check c3 => 'committed)
          (check (graph-diff-epoch gdm) => 1)
          (check (graph-diff-node-read-fast gdm 10) => 999)
          (check (graph-diff-safe? gdm) => #t))))

    (test-case "Bridge 2 -> Wave-19 Byzantine Epistemic Mesh (#35): M1 Peer Censorship Firewall"
      (let* ((st   (cccr-store-create 512))
             (mesh (byzantine-mesh-create "cccr-node-0" 256))
             ;; Local independent truth oracle: motif 55 is valid (#t), motif 66 is doomed (#f)
             (local-safe? (lambda (m _c) (fx= m 55))))
        ;; Adversarial peer attempts to censor valid motif 55 -> blocked in BOTH store & mesh
        (let-values (((v1 mstat1 slot1) (cccr-verify-and-sync-mesh! st mesh 55 #b10 5555 local-safe?)))
          (check v1 => 'rejected-peer-censorship)
          (check mstat1 => 'mesh-blocked)
          (check slot1 => -1)
          (check (cccr-forbidden-fast? st 55) => #f)
          (check (byzantine-mesh-contains-fast mesh (byzantine-mesh-digest->slot mesh 5555)) => #f))
        ;; Honest peer submits locally witness-verified doomed motif 66 -> admitted to BOTH!
        (let-values (((v2 mstat2 slot2) (cccr-verify-and-sync-mesh! st mesh 66 #b10 6666 local-safe?)))
          (check v2 => 'admitted-peer-clause)
          (check (or (eq? mstat2 'admitted) (eq? mstat2 'idempotent)) => #t)
          (check (fx>= slot2 0) => #t)
          (check (cccr-forbidden-fast? st 66) => #t)
          (check (byzantine-mesh-contains-fast mesh slot2) => #t))))

    (test-case "Bridge 3 -> Upstream Bi-Temporal Causal-IR & Abduction Loop (`causal-extract-minimal-unsat-core`)"
      (let* ((w (create-causal-world '()))
             (_ (causal-world-set-resource! w 'gpu-vram 4 'system-telemetry))
             (bad-act (make-causal-action
                        'oversize-deploy "Oversize Deploy"
                        '() '()
                        '((resource>= gpu-vram 16))
                        '((gpu-vram . -16))
                        '((gpu-vram . 0))
                        1.0 '() 1.0))
             (plan    (causal-plan-action-dag w (list bad-act) 1 10.0))
             (reasons (causal-extract-minimal-unsat-core plan))
             (st      (cccr-store-create 1024)))
        (check (pair? reasons) => #t)
        ;; First ingestion compiles Causal-IR minimal unsat core into L1 `still` bitset
        (let ((ing1 (cccr-ingest-unsat-reasons! st reasons #b101 (lambda (_m _c) #f))))
          (check (pair? ing1) => #t)
          (check (list-ref (car ing1) 3) => 'refuted-pre-exec)
          (check (cccr-forbidden-fast? st (list-ref (car ing1) 1)) => #t))
        ;; Re-encountering the exact same Causal-IR unsat core is blocked in O(1) (`0` retry amnesia)
        (let ((ing2 (cccr-ingest-unsat-reasons! st reasons #b101 (lambda (_m _c) #f))))
          (check (list-ref (car ing2) 3) => 'blocked-unsat-core)
          (check (cccr-safe? st) => #t))))

    (test-case "Std.Codec RFC-8259 Wire, CLOS-MOP Cache, EpistemicStage, Telemetry & Sealed Engine Contract"
      (let ((st (cccr-store-create 256)))
        (cccr-mark-doomed-class! st 5)
        (check (cccr-gate-candidate-fast! st 5 #b11 #f #f 5050) => 'refuted-pre-exec)
        ;; `Std.Codec` 8-slot staged JSON round-trip (zero raw JSON strings)
        (let* ((hex (cccr-unsat-core-hex st))
               (buf (make-u8vector 512 0))
               (bv  (encode-cccr-refutation-u8 5 #b11 'refuted-pre-exec hex 1 1 0 12000))
               (n   (encode-cccr-refutation-into! buf 0 5 #b11 'refuted-pre-exec hex 1 1 0 12000))
               (dec (decode-cccr-refutation-u8 bv)))
          (check (element? CccrRefutationPacketContract dec) => #t)
          (check n => (u8vector-length bv))
          (check (.@ dec motif-id) => 5)
          (check (.@ dec verdict) => "refuted-pre-exec")
          (check (.@ dec witness-hex) => hex)
          (check (.@ dec avoided-build-us) => 12000))
        ;; CLOS-MOP epoch-cached regime policy + engine protocol methods
        (let ((cache (make-cccr-regime-cache)))
          (check (clos-gen-cache-call-fast! cache PostBandwidthServingRegime. 3 0)
                 => 'fast-still-bitset-pre-exec-gate)
          (check (clos-gen-cache-call-fast! cache PostBandwidthServingRegime. 0 0)
                 => 'zero-alloc-l1-bitset-converged)
          (check (clos-gen-cache-call-fast! cache PostBandwidthServingRegime. 0 1)
                 => 'strict-local-witness-quarantine)
          (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 2 0)
                 => 'conservative-abstract-cone-audit)
          (check (engine-contract-admissible?
                   CounterfactualCausalRefutationEngine.
                   '((motif-cap . 4096) (refute-us . 80) (build-us . 12000) (false-rejections . 0)))
                 => #t)
          (check (engine-contract-admissible?
                   CounterfactualCausalRefutationEngine.
                   '((motif-cap . 4096) (refute-us . 80) (build-us . 12000) (false-rejections . 1)))
                 => #f)
          (check (pair? (engine-capabilities CounterfactualCausalRefutationEngine.)) => #t)
          (check (assq 'strategy (engine-specialize CounterfactualCausalRefutationEngine. PostBandwidthServingRegime.))
                 => '(strategy . l1-still-bitset-pre-exec-refutation-gate)))
        ;; Native `:std/interface` `EpistemicStage`
        (let* ((sink (make-still-telemetry-sink 4 '(refutes admits)))
               (stg  (make-cccr-refutation-stage 'cccr-gate st sink 0 1))
               (r1   (using (es (EpistemicStage stg) :- EpistemicStage)
                       (check (es.stage-name) => 'cccr-gate)
                       (es.stage-run '((motif-id . 5) (cone-mask . 3)
                                       (abstract-safe? . #f) (concrete-safe? . #f)
                                       (witness-digest . 5050)))))
               (r2   (using (es (EpistemicStage stg) :- EpistemicStage)
                       (es.stage-run '((motif-id . 8) (cone-mask . 3)
                                       (abstract-safe? . #t) (concrete-safe? . #t)
                                       (witness-digest . 0))))))
          (check (cdr (assq 'ok? r1)) => #f)
          (check (cdr (assq 'verdict r1)) => 'blocked-unsat-core)
          (check (cdr (assq 'ok? r2)) => #t)
          (check (cdr (assq 'verdict r2)) => 'admitted-valid)
          (let-values (((c0 _s0 _m0 _l0) (telemetry-sink-read-slot sink 0))
                       ((c1 _s1 _m1 _l1) (telemetry-sink-read-slot sink 1)))
            (check c0 => 1)
            (check c1 => 1)))
        ;; `Std.Telemetry` `(qualifier policy-append)` + sealed `.mix` derivation
        (let* ((col     (make-cccr-telemetry-collector st))
               (lines   (telemetry-prometheus-lines col))
               (derived (derive-cccr-engine
                          (.o implementation-name: 'derived-still-bitset-cccr))))
          (check (pair? lines) => #t)
          (check (element? CccrEngineContract derived) => #t)
          (check (element? AlgorithmContract derived) => #t))))

    (test-case "8-Worker True-SMP Concurrent Seqlock Stress (`0` torn reads, Lyapunov -> 0)"
      (let* ((n     512)
             (st    (cccr-store-create 1024))
             (done1 (make-atomic-fxbox 0))
             (done2 (make-atomic-fxbox 0))
             (bad   (make-atomic-fxbox 0)))
        (let init ((i 0))
          (when (fx< i n)
            (cccr-mark-doomed-class! st i)
            (init (fx+ i 1))))
        (check (cccr-lyapunov-potential-fast st) => n)
        (let* ((w1
                (spawn
                  (lambda ()
                    (let lp ((i 0))
                      (when (fx< i n)
                        (cccr-gate-candidate-fast! st i (fxior 1 (fxand i 15)) #f #f (fx+ 10000 i))
                        (lp (fx+ i 2))))
                    (atomic-fxbox-set! done1 1 (memory-order release)))))
               (w2
                (spawn
                  (lambda ()
                    (let lp ((i 1))
                      (when (fx< i n)
                        (cccr-gate-candidate-fast! st i (fxior 1 (fxand i 15)) #f #f (fx+ 10000 i))
                        (lp (fx+ i 2))))
                    (atomic-fxbox-set! done2 1 (memory-order release)))))
               (readers
                (let mk ((r 0) (acc '()))
                  (if (fx>= r 6)
                    acc
                    (mk (fx+ r 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let lp ((k 0))
                                (when (or (fx= (atomic-fxbox-ref done1 (memory-order acquire)) 0)
                                          (fx= (atomic-fxbox-ref done2 (memory-order acquire)) 0)
                                          (fx< k 1500))
                                  (let ((mid (fxand k 511)))
                                    (when (cccr-forbidden-fast? st mid)
                                      (let ((w (cccr-witness-ref-fast st mid)))
                                        (unless (fx= w (fx+ 10000 mid))
                                          (atomic-fxbox-set! bad 1 (memory-order release))))))
                                  (let ((pot (cccr-lyapunov-potential-fast st)))
                                    (when (or (fx< pot 0) (fx> pot n))
                                      (atomic-fxbox-set! bad 1 (memory-order release))))
                                  (lp (fx+ k 1))))))
                          acc))))))
          (thread-join! w1)
          (thread-join! w2)
          (for-each thread-join! readers)
          (check (atomic-fxbox-ref bad (memory-order acquire)) => 0)
          (check (cccr-lyapunov-potential-fast st) => 0)
          (check (cccr-safe? st) => #t)
          (check (fx= (fxand (cccr-seqlock-version st) 1) 0) => #t)
          (check (cdr (assq 'forbidden-count (cccr-telemetry st))) => n))))))
