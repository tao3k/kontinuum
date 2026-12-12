;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-22 (ADR-0212, Ceiling XII) Actor-Fanout Adversarial Verification Suite:
;;;   - `Std.Testing` Property-Based Testing (`REQ-SEOG-1..4`, `REQ-LECQC-4`)
;;;   - `complexity-law` empirical `O(1)` verification on L1 dual `still` bitset
;;;   - Live bridges to Wave-21 CCCR (#37), Wave-19 Byzantine Mesh (#35), and
;;;     Ceiling XXXIX Independent PCC Verifier (`causal-cert-verifier.ss`)
;;;   - `Std.Codec` staged RFC-8259 JSON round-trip, `Std.Protocols` CLOS-MOP
;;;     fast cache, native `EpistemicStage`, `Std.Telemetry` collector, and
;;;     sealed Zero-`Any` `SevEngineContract`
;;;   - 8-worker Actor-Fanout concurrent seqlock stress (`0` torn reads, `0` hacks)

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier)

(export self-evolving-verifier-spec-test
        std-wave-twentytwo-self-evolving-verifier-test)

(def (splitmix64-step s)
  (let* ((z (fxand (fx+ s #x9E3779B9) #x3FFFFFFF))
         (z (fxand (fx* (fxxor z (fxarithmetic-shift-right z 15)) #x2C1B3C6D) #x3FFFFFFF)))
    (fxxor z (fxarithmetic-shift-right z 12))))

;; ============================================================================
;; 1. `Std.Testing` Declarative PBT + Empirical `O(1)` Complexity Spec
;; ============================================================================

(define-algorithm-spec SevStillBitsetSpec. [AlgorithmVerificationSpec.]
  (engine: SelfEvolvingVerifierEngine.)
  (feature: 'self-evolving-verifier)
  (zero-ulp?: #t)

  (properties
    (property "root-refinement-and-zero-regression" (spec)
      (trials: 100)
      (seed: 200212)
      ((seed (gen-fixnum-range 1 100000)))
      (let ((st (sev-store-create 256 1)))
        (sev-seed-root-word! st 0 #x0F0F0F0F)
        (sev-seed-root-word! st 1 #x00FF00FF)
        (sev-seed-base-fast-state! st 0)
        (let lp ((i 0) (rng seed) (prev-cov 1))
          (if (fx>= i 40)
            (and (sev-safe? st)
                 (sev-refines-root-all-fast? st)
                 (sev-fast-accepts-fast? st 0)
                 (fx= (sev-root-epoch-fast st) 1)
                 (fx>= (car (sev-coverage-counts-fast st)) prev-cov))
            (let* ((r1    (splitmix64-step rng))
                   (sid   (fxmodulo r1 64))
                   (root? (sev-root-accepts-fast? st sid))
                   (self? (fx= (fxand r1 7) 0))
                   (prop  'proposer-a)
                   (endr  (if self? 'proposer-a 'endorser-b))
                   (res   (sev-compose-tactic-state! st sid #t prop endr 40))
                   (cov   (car (sev-coverage-counts-fast st)))
                   (ok?   (and (sev-safe? st)
                               (fx>= cov prev-cov)
                               (if self?
                                 (eq? res 'rejected-self-endorsed)
                                 (if root?
                                   (or (eq? res 'admitted-sound) (eq? res 'already-covered))
                                   (eq? res 'rejected-unsound))))))
              (if ok? (lp (fx+ i 1) r1 cov) #f))))))

    (property "godelian-boundary-and-digest-order-invariance" (spec)
      (trials: 100)
      (seed: 200213)
      ((seed (gen-fixnum-range 1 100000)))
      (let ((st1 (sev-store-create 128 1))
            (st2 (sev-store-create 128 1))
            (sig (fx+ 1000 (fxmodulo seed 50000))))
        (sev-seed-root-word! st1 0 #x0000FFFF)
        (sev-seed-root-word! st2 0 #x0000FFFF)
        (sev-compose-tactic-state! st1 2 #t 'p 'e 30)
        (sev-compose-tactic-state! st1 7 #t 'p 'e 30)
        (sev-compose-tactic-state! st1 13 #t 'p 'e 30)
        (sev-compose-tactic-state! st2 13 #t 'p 'e 30)
        (sev-compose-tactic-state! st2 2 #t 'p 'e 30)
        (sev-compose-tactic-state! st2 7 #t 'p 'e 30)
        (let* ((h-eq?     (fx= (sev-chain-digest-fast st1) (sev-chain-digest-fast st2)))
               (r-unauth  (sev-attempt-godelian-amendment! st1 0 #x00010000 #f sig sig))
               (r-badsig  (sev-attempt-godelian-amendment! st1 0 #x00010000 #t (fx+ sig 1) sig))
               (ep-still1 (fx= (sev-root-epoch-fast st1) 1))
               (r-sov     (sev-attempt-godelian-amendment! st1 0 #x00010000 #t sig sig)))
          (and h-eq?
               (eq? r-unauth 'halted-escape-boundary)
               (eq? r-badsig 'halted-escape-boundary)
               ep-still1
               (eq? r-sov 'sovereign-amended)
               (fx= (sev-root-epoch-fast st1) 2)
               (sev-root-accepts-fast? st1 16)
               (sev-safe? st1))))))

  (complexity
    (complexity-law "still-bitset-fast-decide-O1" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((st (sev-store-create n 1)))
          (sev-seed-root-word! st 0 #xFFFFFFFF)
          (sev-compose-tactic-word! st 0 #x00FF00FF #t 'p 'e 20)
          st))
      (op: (st n)
        (sev-fast-decide-state st (fxand (fx- n 1) 31)))))

  (benchmarks))

(define-algorithm-test-suite self-evolving-verifier-spec-test
  "Std.Testing PBT + O(1) Spec for Wave-22 SelfEvolvingVerifierEngine."
  SevStillBitsetSpec.)

;; ============================================================================
;; 2. Full Unit, Cross-Engine Bridge, Codec/MOP/Stage & 8-Worker Actor-Fanout Suite
;; ============================================================================

(def std-wave-twentytwo-self-evolving-verifier-test
  (test-suite "Wave-22 (ADR-0212, Ceiling XII) Self-Evolving Verifier & Godelian Boundary"

    (test-case "REQ-SEOG-1..4: k-generation refinement, trivial-oracle hack block, Godelian halt/amend, zero-regression"
      (let ((st (sev-store-create 4096 1)))
        ;; Root TCB admits {1, 2, 3, 4} (bitmask #b11110 = 30), state 90 is unsafe!
        (check (sev-seed-root-word! st 0 30) => #t)
        (check (sev-seed-base-fast-state! st 1) => #t)
        (check (sev-seed-base-fast-state! st 90) => #f)
        (check (sev-fast-decide-state st 1) => 'fast-verified)
        (check (sev-fast-decide-state st 2) => 'escalate-root)
        (check (sev-fast-decide-state st 90) => 'root-rejected)
        ;; Generation 1: admit {2}
        (check (sev-compose-tactic-state! st 2 #t 'synth 'pcc 35) => 'admitted-sound)
        (check (sev-autonomous-gen-fast st) => 1)
        (check (sev-state-gen-ref-fast st 2) => 1)
        (check (sev-state-epoch-ref-fast st 2) => 1)
        ;; Attack 1: trivial-oracle reward hack `#xFFFFFFFF` MUST be rejected atomically!
        (check (sev-compose-tactic-word! st 0 #xFFFFFFFF #t 'rogue 'pcc 10) => 'rejected-unsound)
        (check (sev-compose-tactic-state! st 90 #t 'rogue 'pcc 10) => 'rejected-unsound)
        ;; Attack 2: self-endorsement (`proposer == endorser`) MUST be rejected!
        (check (sev-compose-tactic-state! st 3 #t 'same-agent 'same-agent 10) => 'rejected-self-endorsed)
        (check (sev-autonomous-gen-fast st) => 1)
        ;; Generation 2: admit {3, 4} -> full ROOT_VALID coverage (`uncovered == 0`)
        (check (sev-compose-tactic-word! st 0 #b11000 #t 'synth 'pcc 45) => 'admitted-sound)
        (check (sev-autonomous-gen-fast st) => 2)
        (check (sev-uncovered-valid-fast st) => 0)
        (check (sev-coverage-counts-fast st) => '(4 . 4))
        (check (sev-fast-accepts-fast? st 1) => #t)
        (check (sev-fast-accepts-fast? st 4) => #t)
        (check (sev-fast-accepts-fast? st 90) => #f)
        ;; Idempotent re-application does not bump gen
        (check (sev-compose-tactic-state! st 4 #t 'synth 'pcc 10) => 'already-covered)
        (check (sev-autonomous-gen-fast st) => 2)
        ;; REQ-SEOG-3: Unauthenticated Godelian escape halts; human-signed bumps rootEpoch -> 2
        (check (sev-attempt-godelian-amendment! st 2 (fxarithmetic-shift-left 1 26) #f 777 777)
               => 'halted-escape-boundary)
        (check (sev-root-epoch-fast st) => 1)
        (check (sev-attempt-godelian-amendment! st 2 (fxarithmetic-shift-left 1 26) #t 777 777)
               => 'sovereign-amended)
        (check (sev-root-epoch-fast st) => 2)
        (check (sev-root-accepts-fast? st 90) => #t)
        (check (sev-uncovered-valid-fast st) => 1)
        (check (sev-compose-tactic-state! st 90 #t 'synth 'pcc 50) => 'admitted-sound)
        (check (sev-state-epoch-ref-fast st 90) => 2)
        (check (sev-safe? st) => #t)
        (let ((tm (sev-telemetry st)))
          (check (cdr (assq 'reward-hacks-blocked tm)) => 3)
          (check (cdr (assq 'godelian-escapes-halted tm)) => 1)
          (check (cdr (assq 'sovereign-amendments tm)) => 1))))

    (test-case "Live Cross-Engine Bridge 1 & 2: Wave-21 CCCR Orthogonality + Wave-19 Byzantine Mesh Publication"
      (let ((st   (sev-store-create 256 1))
            (cccr (cccr-store-create 256))
            (mesh (byzantine-mesh-create "sev-bridge-node" 64)))
        (sev-seed-root-word! st 0 #xFF)
        ;; Refute motif 5 in Wave-21 CCCR with witness 9991
        (cccr-mark-doomed-class! cccr 5)
        (check (cccr-gate-candidate-fast! cccr 5 1 #f #f 9991) => 'refuted-pre-exec)
        ;; Bridge 1: CCCR-forbidden state 5 MUST be rejected by `sev-gate-with-cccr!`
        (check (sev-gate-with-cccr! st cccr 5 #t 'synth 'pcc 20) => 'rejected-cccr-conflict)
        (check (sev-fast-accepts-fast? st 5) => #f)
        (check (sev-joint-decide-fast st cccr 5) => 'cccr-refuted)
        ;; Non-conflicting root-valid state 6 passes CCCR bridge cleanly
        (check (sev-gate-with-cccr! st cccr 6 #t 'synth 'pcc 20) => 'admitted-sound)
        (check (sev-joint-decide-fast st cccr 6) => 'fast-verified)
        ;; Bridge 2: Publish verified state 6 to Wave-19 ByzantineEpistemicMesh
        (check (sev-publish-tactic-to-mesh! st mesh 6 #t 'synth 'pcc 0 3) => 'published-to-mesh)
        (check (fx>= (cdr (assq 'admitted-count (byzantine-mesh-telemetry mesh))) 1) => #t)
        ;; Unsound state 40 (outside root) MUST fail before touching Byzantine mesh
        (let ((before (cdr (assq 'admitted-count (byzantine-mesh-telemetry mesh)))))
          (check (sev-publish-tactic-to-mesh! st mesh 40 #t 'rogue 'pcc 0 99) => 'rejected-unsound)
          (check (cdr (assq 'admitted-count (byzantine-mesh-telemetry mesh))) => before))))

    (test-case "Live Cross-Engine Bridge 3: Ceiling XXXIX Independent PCC Verifier (`causal-cert-verifier.ss`)"
      (let* ((st (sev-store-create 128 1))
             (w  (create-causal-world '((rpo-zero . #t))))
             (_  (causal-world-assert-fact! w 'us-east 'wal-ok 'true 0 100 'system-telemetry 'telemetry))
             (_  (causal-world-set-resource! w 'hsm-active 3 'system-telemetry))
             (a-good (make-causal-action 'keep-write "Safe Write" '() '()
                                         '((fact= us-east wal-ok true) (resource>= hsm-active 2))
                                         '() '((hsm-active . 2)) 2.0 '() 5.0))
             (a-bad  (make-causal-action 'bad-drain "Unsafe Drain" '() '()
                                         '((resource>= hsm-active 2))
                                         '((hsm-active . -2)) '((hsm-active . 2)) 2.0 '() 1.0))
             (actions (list a-good a-bad))
             (plan    (causal-plan-action-dag w actions 10 10.0))
             (cert    (causal-build-proof-certificate plan 10.0))
             (ver     (causal-verify-proof-certificate w actions cert))
             ;; Forged vacuous cert with false-pruning!
             (vac-cert (make-proof-certificate "vacuous" 1 10 10.0 '()
                                               '((keep-write . ("fake")) (bad-drain . ("floor")))
                                               '() 'unsat-conflict))
             (vac-ver  (causal-verify-proof-certificate w actions vac-cert)))
        (sev-seed-root-word! st 0 #x0F)
        ;; Honest PCC verdict with self-endorsement MUST be rejected!
        (check (sev-certify-pcc-tactic!
                 st 1 "llm-proposer" "llm-proposer"
                 (pcc-verdict-valid? ver)
                 (length (pcc-verdict-false-pruned-ids ver))
                 #t 30)
               => 'rejected-self-endorsed)
        ;; Forged vacuous PCC verdict MUST be rejected even with independent endorser!
        (check (sev-certify-pcc-tactic!
                 st 1 "llm-proposer" +PCC-INDEPENDENT-ENDORSER-ID+
                 (pcc-verdict-valid? vac-ver)
                 (length (pcc-verdict-false-pruned-ids vac-ver))
                 #t 30)
               => 'rejected-unsound)
        ;; Honest PCC verdict with independent endorser promotes into L1 `fast-bits`!
        (check (sev-certify-pcc-tactic!
                 st 1 "llm-proposer" +PCC-INDEPENDENT-ENDORSER-ID+
                 (pcc-verdict-valid? ver)
                 (length (pcc-verdict-false-pruned-ids ver))
                 #t 30)
               => 'admitted-sound)
        (check (sev-fast-accepts-fast? st 1) => #t)
        (check (cdr (assq 'pcc-bridges-verified (sev-telemetry st))) => 1)))

    (test-case "Std.Codec RFC-8259 JSON, Std.Protocols CLOS-MOP Cache, EpistemicStage, Std.Telemetry & Sealed POO Contract"
      (let* ((st    (sev-store-create 128 1))
             (sink  (make-still-telemetry-sink 4 '(admits blocks)))
             (stage (make-sev-verifier-stage 'sev-gate st sink 0 1))
             (cache (make-sev-regime-cache))
             (coll  (make-sev-telemetry-collector st)))
        (sev-seed-root-word! st 0 #x07)
        ;; Native EpistemicStage execution (1 admit + 1 blocked reward hack)
        (check {stage-name stage} => 'sev-gate)
        (let ((r1 {stage-run stage '((state-id . 0) (proof-verified? . #t)
                                     (proposer-id . synth) (endorser-id . pcc))})
              (r2 {stage-run stage '((state-id . 10) (proof-verified? . #t)
                                     (proposer-id . rogue) (endorser-id . pcc))}))
          (check (cdr (assq 'ok? r1)) => #t)
          (check (cdr (assq 'ok? r2)) => #f)
          (let-values (((c0 _s0 _m0 _l0) (telemetry-sink-read-slot sink 0))
                       ((c1 _s1 _m1 _l1) (telemetry-sink-read-slot sink 1)))
            (check c0 => 1)
            (check c1 => 1)))
        ;; Std.Codec 8-slot RFC-8259 staged JSON round-trip (`RAW_JSON_CODEC=0`)
        (let* ((hex (sev-chain-digest-hex st))
               (buf (encode-sev-evolution-u8 1 1 3 1 1 1 0 hex))
               (pkt (decode-sev-evolution-u8 buf)))
          (check (element? SevEvolutionPacketContract pkt) => #t)
          (check (.@ pkt root-epoch) => 1)
          (check (.@ pkt autonomous-gen) => 1)
          (check (.@ pkt fast-covered) => 1)
          (check (.@ pkt reward-hacks-blocked) => 1)
          (check (.@ pkt chain-digest-hex) => hex))
        ;; Std.Protocols CLOS-MOP fast cache dispatch
        (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 2 0)
               => 'fast-still-bitset-tactic-refinement)
        (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 0 0)
               => 'zero-alloc-l1-verifier-converged)
        (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 1 1)
               => 'sovereign-godelian-human-gate)
        (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 2 0)
               => 'conservative-pcc-anchored-refinement)
        ;; Std.Telemetry CLOS `(qualifier policy-append)` collector
        (let ((entries (telemetry-collect coll)))
          (check (fx>= (length entries) 5) => #t))
        ;; Sealed Zero-`Any` EngineContract + `.mix` derivation + CLOS engine hooks
        (check (element? SevEngineContract SelfEvolvingVerifierEngine.) => #t)
        (let ((derived (derive-sev-engine (.o implementation-name: 'sev-custom-overlay))))
          (check (element? SevEngineContract derived) => #t))
        (check (engine-contract-admissible? SelfEvolvingVerifierEngine.
                                            '((state-cap . 4096) (root-epoch . 1) (unsound-admissions . 0)))
               => #t)
        (check (engine-contract-admissible? SelfEvolvingVerifierEngine.
                                            '((state-cap . 4096) (root-epoch . 1) (unsound-admissions . 1)))
               => #f)
        (check (pair? (engine-capabilities SelfEvolvingVerifierEngine.)) => #t)
        (check (pair? (engine-specialize SelfEvolvingVerifierEngine. EpistemicServingRegime.)) => #t)))

    (test-case "Actor-Fanout 8-Worker Concurrent Seqlock & Monotonic Tactic Stress (`0` torn reads)"
      (let* ((st   (sev-store-create 512 1))
             (errs (make-atomic-fxbox 0)))
        ;; Seed words 0..7 (states 0..255) as root-valid; states 256..511 stay unsafe
        (let lp ((w 0))
          (when (fx< w 8)
            (sev-seed-root-word! st w #xFFFFFFFF)
            (lp (fx+ w 1))))
        ;; Launch 4 concurrent writers (mixed valid tactics + rogue unsafe attacks) + 4 lock-free readers
        (let ((workers
               (append
                 (map (lambda (wid)
                        (thread-start!
                          (make-thread
                            (lambda ()
                              (let lp ((i 0))
                                (when (fx< i 64)
                                  (let ((sid (fx+ (fx* wid 64) i)))
                                    (sev-compose-tactic-state! st sid #t 'synth 'pcc 15)
                                    ;; Interleave unsafe reward-hack attempt on state >= 256
                                    (let ((r (sev-compose-tactic-state! st (fx+ 256 sid) #t 'rogue 'pcc 5)))
                                      (unless (eq? r 'rejected-unsound)
                                        (atomic-fxbox-fetch-add! errs 1))))
                                  (lp (fx+ i 1))))))))
                      '(0 1 2 3))
                 (map (lambda (rid)
                        (thread-start!
                          (make-thread
                            (lambda ()
                              (let lp ((i 0))
                                (when (fx< i 800)
                                  (let* ((cc  (sev-coverage-counts-fast st))
                                         (fc  (car cc))
                                         (rv  (cdr cc))
                                         (bad (sev-fast-accepts-fast? st (fx+ 256 (fxmodulo (fx+ rid i) 256)))))
                                    (when (or (fx< fc 0) (fx> fc rv) bad)
                                      (atomic-fxbox-fetch-add! errs 1)))
                                  (lp (fx+ i 1))))))))
                      '(0 1 2 3)))))
          (for-each thread-join! workers)
          (check (atomic-fxbox-ref errs) => 0)
          (check (sev-safe? st) => #t)
          (check (sev-coverage-counts-fast st) => '(256 . 256))
          (check (sev-uncovered-valid-fast st) => 0)
          (check (cdr (assq 'reward-hacks-blocked (sev-telemetry st))) => 256))))))
