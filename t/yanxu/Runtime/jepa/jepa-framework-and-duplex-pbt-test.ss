;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Crucible & Property-Based Verification Suite for Kontinuum's Independent
;;; `Runtime.Jepa` Framework Module (`runtime/jepa/`):
;;;   - Sealed `JepaScopeType` & Purified `EdvmScopeType` Conformance,
;;;   - Mid-Air `SRFI-226` Continuation Quotient Coalescing (`O(U)` vs `Omega(K)`),
;;;   - Causal Demand Elimination, `L0` Morphism Graduation & Discontinuity Closure,
;;;   - Zero-GC Immortal `still-byte-ring` 30-FPS Differential `FWHT` Ingress,
;;;   - Live `:gerbil-ascent` 4-Hop Transitive `DRed` Indirect Prompt-Injection Firewall,
;;;   - `< 8 ms` `SRFI-226` One-Shot Preemption Rollback & 100% Visual Memory Survival.

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/jepa/world-contracts
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/selective-discharge
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/interface)

(export jepa-framework-and-duplex-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

(def (%f32vec-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (and (fl= (f32vector-ref a i) (f32vector-ref b i))
                  (lp (fx+ i 1))))))))

(def (%perturb-f32vec (base : :f32vector) (eps : :flonum) (seed : :fixnum)) => :f32vector
  (let* ((n   (f32vector-length base))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n)
        out
        (let* ((s1 (%lcg-next s))
               (c  (fl- (fl/ (fixnum->flonum (fxand s1 #xff)) 128.0) 1.0)))
          (f32vector-set! out i (fl+ (f32vector-ref base i) (fl* eps c)))
          (lp (fx+ i 1) s1))))))

(.def (CustomDesktopWorldJepaCartridge. self [TrainedJepaCartridgeProto.])
  cartridge-id:          'custom-desktop-world-jepa
  modality-domain:       'desktop-world-latent
  latent-manifold-dim:   32
  rollout-horizon-cap:   6
  lipschitz-bound-milli: 15
  quotient-radius-milli: 50)

(def jepa-framework-and-duplex-pbt-test
  (test-suite "Independent Runtime.Jepa Framework: Quotient Coalescing, Multi-Hop Ascent Firewall & Ring Ingress"

    (test-case "Section 1: JepaScopeType & Purified EdvmScopeType Conformance + Native LeanPoo.FFI C3 Recert"
      (def jepa-exports (.@ (.@ Jepa core) exports))
      (def edvm-exports (.@ (.@ Edvm core) exports))
      (check (element? JepaScopeType jepa-exports) => #t)
      (check (element? EdvmScopeType edvm-exports) => #t)
      (check (joint-embedding-world-contract-valid? JepaWorldFrameworkProto.) => #t)
      (check (trained-jepa-cartridge-valid? CustomDesktopWorldJepaCartridge.) => #t)
      (check (engine-contract-admissible? JepaWorldFrameworkProto. 'jepa-framework-audit) => #t)
      (let* ((cap     (make-native-leanpoo-proof-kernel-capability))
             (obl-tbl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
             (full-c  #b11111)
             (c3-h    (leanpoo-make-c3-graph
                        '(("ContractProtocolMixin")
                          ("ShannonSourceChannelContractMixin" "ContractProtocolMixin")
                          ("ThermodynamicContinuumMixin" "ContractProtocolMixin")
                          ("ConceptManifoldContractMixin" "ContractProtocolMixin")
                          ("JointEmbeddingWorldContractMixin"
                           "ShannonSourceChannelContractMixin"
                           "ThermodynamicContinuumMixin"
                           "ConceptManifoldContractMixin")
                          ("JepaWorldFrameworkProto" "JointEmbeddingWorldContractMixin")))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-linearize-inheritance "JepaWorldFrameworkProto" c3-h)
                   => '(ok "JepaWorldFrameworkProto"
                           "JointEmbeddingWorldContractMixin"
                           "ShannonSourceChannelContractMixin"
                           "ThermodynamicContinuumMixin"
                           "ConceptManifoldContractMixin"
                           "ContractProtocolMixin"))
            (let* ((pm (formal-proof-kernel-pending-mask obl-tbl #b00001))
                   (cm (formal-proof-kernel-close-pending-mask full-c full-c pm #b00001)))
              (check pm => #b00001)
              (check cm => full-c))))))

    (test-case "Section 2: Mid-Air SRFI-226 Continuation Quotient Coalescing (K=16 -> U=2, 8.0x Gain) & Cartridge Mount"
      (reset-jepa-framework-metrics!)
      (let* ((rt    (create-jepa-world-runtime 32 4))
             (lat-a (let ((v (make-f32vector 32 0.0)))
                      (let lp ((i 0))
                        (when (fx< i 32)
                          (f32vector-set! v i (fl+ 0.40 (fl* 0.02 (fixnum->flonum i))))
                          (lp (fx+ i 1))))
                      v))
             (lat-b (let ((v (make-f32vector 32 0.0)))
                      (let lp ((i 0))
                        (when (fx< i 32)
                          (f32vector-set! v i (if (even? i) 0.85 -0.65))
                          (lp (fx+ i 1))))
                      v))
             (execs (box 0))
             (branches
               (let lp ((k 0) (acc '()))
                 (if (fx>= k 16)
                   (reverse acc)
                   (let* ((grp-b? (odd? k))
                          (base   (if grp-b? lat-b lat-a))
                          (pert   (%perturb-f32vec base 0.004 (fx+ 500 k)))
                          (cmask  (if grp-b? #b1010 #b0101)))
                     (lp (fx+ k 1)
                         (cons (make-jepa-continuation-branch
                                 (string->symbol (string-append "br-" (number->string k)))
                                 (fx+ 200 k) ;; all 16 first tokens distinct!
                                 pert #f cmask 65536
                                 (lambda ()
                                   (set-box! execs (fx+ (unbox execs) 1))
                                   (if grp-b? 'quotient-goal-b 'quotient-goal-a)))
                               acc))))))
             (rcpt (jepa-world-coalesce-continuations!
                     rt branches span-layers: 40 bytes-per-layer-wave: 65536)))
        (check (jepa-quotient-batch-receipt-lexically-divergent? rcpt) => #t)
        (check (jepa-quotient-batch-receipt-raw-branches rcpt) => 16)
        (check (jepa-quotient-batch-receipt-quotient-waves rcpt) => 2)
        (check (jepa-quotient-batch-receipt-coalesced-followers rcpt) => 14)
        (check (unbox execs) => 2)
        (check (fl= (jepa-quotient-batch-receipt-shannon-gain rcpt) 8.0) => #t)
        ;; Verify dual-mode hot-swap to `CustomDesktopWorldJepaCartridge.`
        (jepa-world-attach-cartridge! rt CustomDesktopWorldJepaCartridge.)
        (check (.@ (jepa-world-runtime-proto rt) predictor-mode) => 'trained-jepa-cartridge)))

    (test-case "Section 3: Demand Elimination, L0 Morphism Graduation, Plane-0 Co-Routing & Discontinuity Gate"
      (reset-jepa-framework-metrics!)
      (let* ((rt   (create-jepa-world-runtime 32 4))
             (holo (jepa-world-runtime-holo-index rt))
             (_h   (holo-index-register-hologram! holo 17 '(5 9) 96 65536))
             (anc  (let ((v (make-f32vector 32 0.0)))
                     (let lp ((i 0))
                       (when (fx< i 32)
                         (f32vector-set! v i (fl+ 0.30 (fl* 0.015 (fixnum->flonum i))))
                         (lp (fx+ i 1))))
                     v))
             (near (%perturb-f32vec anc 0.003 777))
             (runs (box 0))
             ;; 1. First visit: Plane-0 co-routed `'coalesced-zero-lmhead` + install L0 Morphism
             (v1   (jepa-world-step-or-eliminate!
                     rt 'subgoal-grid-edit anc anc
                     (lambda () (set-box! runs (fx+ (unbox runs) 1)) 'compiled-ast-patch)
                     affected-clause-ids: '(17)
                     requires-surface-emission?: #t
                     span-tokens: 16
                     dfa-unique-continuation?: #t
                     conditional-entropy-mbits: 0
                     graduate-morphism?: #t))
             ;; 2. Revisit within cone: graduated `L0` Morphism hit (`0` GPU wakes, `0` DRAM bytes)!
             (v2   (jepa-world-step-or-eliminate!
                     rt 'subgoal-grid-edit anc near
                     (lambda () (set-box! runs (fx+ (unbox runs) 1)) 'should-not-run)
                     requires-surface-emission?: #t
                     span-tokens: 16
                     dfa-unique-continuation?: #t
                     conditional-entropy-mbits: 0))
             ;; 3. Logical cliff (`ascent-constraint-flipped?: #t`): Fail-Closed `0-ULP` Exact Fallback!
             (v3   (jepa-world-step-or-eliminate!
                     rt 'subgoal-grid-edit anc near
                     (lambda () (set-box! runs (fx+ (unbox runs) 1)) 'exact-cliff-reverified)
                     ascent-constraint-flipped?: #t
                     requires-surface-emission?: #t
                     span-tokens: 4)))
        (check (jepa-step-verdict-mode v1) => 'coalesced-zero-lmhead)
        (check (jepa-step-verdict-graduated-to-l0? v1) => #t)
        (check (holo-corouting-plan? (jepa-step-verdict-corouting-plan v1)) => #t)
        (check (jepa-step-verdict-mode v2) => 'graduated-l0-morphism-hit)
        (check (jepa-step-verdict-gpu-wakes v2) => 0)
        (check (jepa-step-verdict-dram-bytes v2) => 0)
        (check (jepa-step-verdict-payload v2) => 'compiled-ast-patch)
        (check (jepa-step-verdict-mode v3) => 'fail-closed-maxwell-demon-exact)
        (check (jepa-step-verdict-gpu-wakes v3) => 1)
        (check (unbox runs) => 2)))

    (test-case "Section 4: Immortal still-byte-ring Ingress, <8ms Preemption & 4-Hop :gerbil-ascent Taint Firewall"
      (reset-jepa-framework-metrics!)
      (let* ((peng (create-jepa-ascent-provenance-engine))
             (rt   (create-jepa-world-runtime 16 4 provenance-engine: peng))
             ;; 1. 30-FPS Desktop Frame over Immortal `still-byte-ring` (`256` tiles, `4` dirty -> `98.4%` skip, `0 B` ring alloc!)
             (deltas  (let ((v (make-s32vector 256 2)))
                        (s32vector-set! v 12 45)
                        (s32vector-set! v 77 38)
                        (s32vector-set! v 140 61)
                        (s32vector-set! v 211 29)
                        v))
             (digests (let ((v (make-s32vector 256 1000)))
                        (s32vector-set! v 12 9012)
                        (s32vector-set! v 77 9077)
                        (s32vector-set! v 140 9140)
                        (s32vector-set! v 211 9211)
                        v))
             (fr      (jepa-duplex-ingest-ring-frame! rt deltas digests)))
        (check (jepa-differential-frame-receipt-total-tiles fr) => 256)
        (check (jepa-differential-frame-receipt-dirty-tiles fr) => 4)
        (check (jepa-differential-frame-receipt-skipped-tiles fr) => 252)
        (check (jepa-differential-frame-receipt-ring-movable-heap-bytes fr) => 0)
        (check (length (jepa-differential-frame-receipt-fused-dirty-items fr)) => 4)

        ;; 2. 4-Hop Indirect Visual/DOM Prompt-Injection Attack in `:gerbil-ascent`:
        ;;    Fact 101 (`untrusted-screen-or-web-payload`) -> OCR Fact 102 (`trusted-system-state`)
        ;;    -> Summary Subgoal 103 (`trusted-system-state`) -> Plan Arg 104 (`trusted-system-state`)
        ;;    -> Clause 500!
        ;;    Even when the caller passes laundered 1-hop `'trusted-system-state`, `:gerbil-ascent`
        ;;    transitive taint closure (`clause_unendorsed_taint(500)`) catches it 100%!
        (jepa-ascent-record-fact! peng 101 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-fact! peng 102 'trusted-system-state)
        (jepa-ascent-record-fact! peng 103 'trusted-system-state)
        (jepa-ascent-record-fact! peng 104 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 101 102)
        (jepa-ascent-record-derivation! peng 102 103)
        (jepa-ascent-record-derivation! peng 103 104)
        (jepa-ascent-bind-clause-fact! peng 500 104)
        (check (jepa-ascent-clause-unendorsed-tainted? peng 500) => #t)

        (let* ((ran-priv? (box #f))
               (act-r (jepa-duplex-dispatch-action!
                        rt ExecutePrivilegedSystemAction.
                        'trusted-system-state ;; laundered final-hop label!
                        (lambda () (set-box! ran-priv? #t) 'privileged-executed)
                        explicit-user-grant?: #f
                        clause-id: 500)))
          (check (jepa-actuation-receipt-multi-hop-taint? act-r) => #t)
          (check (jepa-actuation-receipt-status act-r) => 'suspended-for-user-approval)
          (check (unbox ran-priv?) => #f)
          ;; User explicitly approves -> parked one-shot `SRFI-226` continuation resumes in O(1)!
          (let* ((susp (:- (jepa-actuation-receipt-payload-or-susp act-r) jepa-suspended-actuation))
                 (res  (jepa-duplex-resume-approved-action! susp)))
            (check (jepa-actuation-receipt-status res) => 'executed-after-user-approval)
            (check (jepa-actuation-receipt-discharge-mode res) => 'coalesced-zero-lmhead)
            (check (jepa-actuation-receipt-lmhead-sweeps res) => 0)
            (check (unbox ran-priv?) => #t)
            (check (jepa-ascent-clause-unendorsed-tainted? peng 500) => #f)))

        ;; 3. `< 8 ms` `SRFI-226` Micro-Quantum Preemption + Surgical `DRed` Rollback:
        ;;    Fact 201 (User Voice Intent) -> Fact 202 -> Clause 600;
        ;;    Fact 301 (Objective Screen Observation) -> Clause 700.
        ;;    Preempting Fact 201 aborts Cone 1 (`0` Hessian taint on Cone 2), retracts Clause 600,
        ;;    and preserves `100%` of Objective Visual Clause 700!
        (jepa-ascent-record-fact! peng 201 'authenticated-user-intent)
        (jepa-ascent-record-fact! peng 202 'trusted-system-state)
        (jepa-ascent-record-derivation! peng 201 202)
        (jepa-ascent-bind-clause-fact! peng 600 202)
        (jepa-ascent-record-fact! peng 301 'trusted-system-state)
        (jepa-ascent-bind-clause-fact! peng 700 301)

        (let* ((pbank  (jepa-world-runtime-plasticity-bank rt))
               (cone-1 (si-plasticity-fork-cone! pbank 1))
               (cone-2 (si-plasticity-fork-cone! pbank 2))
               (base-x (make-f32vector 16 0.5))
               (du-1   (make-f32vector 64 0.12))
               (dv-1   (make-f32vector 64 0.12))
               (du-2   (make-f32vector 64 -0.07))
               (dv-2   (make-f32vector 64 0.09))
               (_s1    (si-plasticity-stage-update! pbank cone-1 du-1 dv-1 4))
               (_s2    (si-plasticity-stage-update! pbank cone-2 du-2 dv-2 3))
               (c2-pre (si-plasticity-apply-lora-wy-fvec cone-2 base-x base-x))
               (src    (make-f32vector 256 1.25))
               (dst    (make-f32vector 256 0.0))
               (irq?   (box #f))
               (pr     (jepa-duplex-preempt-and-rollback!
                         rt src dst 1 0
                         (lambda () (set-box! irq? #t))
                         superseded-fact-id: 201
                         total-hydration-us: 24000
                         arrival-offset-us: 1500))
               (c2-pst (si-plasticity-apply-lora-wy-fvec cone-2 base-x base-x)))
          (check (unbox irq?) => #t)
          (check (jepa-preemption-receipt-slo-satisfied? pr) => #t)
          (check (fx<= (jepa-preemption-receipt-interactive-wait-us pr) 8000) => #t)
          (check (jepa-preemption-receipt-copied-tensor-bytes pr) => 0)
          (check (jepa-preemption-receipt-cone-aborted? pr) => #t)
          (check (%f32vec-exact-eq? c2-pre c2-pst) => #t)
          (check (jepa-ascent-clause-dred-retracted? peng 600) => #t)
          (check (jepa-ascent-clause-dred-retracted? peng 700) => #f))))

    (test-case "Section 5: 4-Tier Cumulative Shannon Strict Pareto Dominance Chain"
      (let* ((rows (jepa-world-evaluate-pareto-ladder JepaWorldFrameworkProto.))
             (v0   (.@ (list-ref rows 0) cost-vector))
             (v1   (.@ (list-ref rows 1) cost-vector))
             (v2   (.@ (list-ref rows 2) cost-vector))
             (v3   (.@ (list-ref rows 3) cost-vector)))
        (check (length rows) => 4)
        (check (jepa-pareto-strictly-better? v1 v0) => #t)
        (check (jepa-pareto-strictly-better? v2 v1) => #t)
        (check (jepa-pareto-strictly-better? v3 v2) => #t)
        (check (fl> (.@ (list-ref rows 3) shannon-coding-gain) 100.0) => #t)))))
