;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Dimensional Crucible & Property-Based Verification Suite for
;;; Joint-Embedding Continuation-Quotient Collapse, Causal Demand Elimination,
;;; Neuro-Symbolic Discontinuity Closure, and Duplex Preemptive Provenance Firewall:
;;;   `t/yanxu/Runtime/edvm/edvm-jepa-duplex-world-pbt-test.ss`.

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/shannon-channel-ablation
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/holographic-evolution
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/jepa-duplex-world
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export edvm-jepa-duplex-world-pbt-test)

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
  (let* ((n (f32vector-length base))
         (out (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (if (fx>= i n)
        out
        (let* ((s1 (%lcg-next s))
               (centered (fl- (fl/ (fixnum->flonum (fxand s1 #xff)) 128.0) 1.0)))
          (f32vector-set! out i (fl+ (f32vector-ref base i) (fl* eps centered)))
          (lp (fx+ i 1) s1))))))

(.def (CustomTrainedVisionCodeJepaCartridge. self [TrainedJepaCartridgeProto.])
  cartridge-id:          'custom-trained-vision-code-jepa
  modality-domain:       'vision-language-latent
  latent-manifold-dim:   16
  rollout-horizon-cap:   6
  lipschitz-bound-milli: 15
  quotient-radius-milli: 50)

(def edvm-jepa-duplex-world-pbt-test
  (test-suite "Beyond-Transformer EDVM JEPA Continuation-Quotient & Duplex Provenance Crucibles"

    (test-case "Section 1: POO Contract C4 MRO, EdvmScopeType & Native LeanPoo.FFI C3 Selective Recert"
      (def edvm-exports (.@ (.@ Edvm core) exports))
      (check (element? EdvmScopeType edvm-exports) => #t)
      (check (element? BeyondTransformerScopeType edvm-exports) => #t)
      (check (joint-embedding-world-contract-valid? JointEmbeddingWorldContractMixin.) => #t)
      (check (joint-embedding-world-contract-valid? JepaDuplexWorldRuntimeProto.) => #t)
      (check (trained-jepa-cartridge-valid? TrainedJepaCartridgeProto.) => #t)
      (check (trained-jepa-cartridge-valid? CustomTrainedVisionCodeJepaCartridge.) => #t)
      (check (engine-contract-admissible? JepaDuplexWorldRuntimeProto. 'jepa-duplex-audit) => #t)
      (let ((caps (engine-capabilities JepaDuplexWorldRuntimeProto.)))
        (check (and (memq 'mid-air-continuation-quotient-coalescing caps) #t) => #t)
        (check (and (memq 'jepa-ascent-causal-demand-elimination caps) #t) => #t)
        (check (and (memq 'neuro-symbolic-discontinuity-zero-ulp-closure caps) #t) => #t)
        (check (and (memq 'srfi-preemptive-provenance-actuation-firewall caps) #t) => #t)
        (check (and (memq 'shannon-rate-distortion-source-channel-first-law caps) #t) => #t))
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (obl-tbl (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
             (full-cert #b11111)
             (c3-h (leanpoo-make-c3-graph
                     '(("ContractProtocolMixin")
                       ("ShannonSourceChannelContractMixin" "ContractProtocolMixin")
                       ("ThermodynamicContinuumMixin" "ContractProtocolMixin")
                       ("ConceptManifoldContractMixin" "ContractProtocolMixin")
                       ("JointEmbeddingWorldContractMixin"
                        "ShannonSourceChannelContractMixin"
                        "ThermodynamicContinuumMixin"
                        "ConceptManifoldContractMixin")
                       ("JepaDuplexWorldRuntimeProto" "JointEmbeddingWorldContractMixin")))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-linearize-inheritance
                     "JepaDuplexWorldRuntimeProto" c3-h)
                   => '(ok "JepaDuplexWorldRuntimeProto"
                           "JointEmbeddingWorldContractMixin"
                           "ShannonSourceChannelContractMixin"
                           "ThermodynamicContinuumMixin"
                           "ConceptManifoldContractMixin"
                           "ContractProtocolMixin"))
            ;; Selective O(1) recertification of quotient-radius slot (`#b00001` only, `1/5` pending)
            (let* ((p-mask (formal-proof-kernel-pending-mask obl-tbl #b00001))
                   (c-mask (formal-proof-kernel-close-pending-mask full-cert full-cert p-mask #b00001)))
              (check p-mask => #b00001)
              (check c-mask => full-cert))))))

    (test-case "Section 2: Mid-Air SRFI-226 Continuation Quotient Coalescing (O(U) vs Omega(K) RadixAttention)"
      (reset-jepa-duplex-world-metrics!)
      (let* ((m     (model-create-gqa-moe 4 16 4 2 1 8 4 16 8 64 8 7717))
             (arena (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (seq-a (emmu-seq-create arena 8))
             (seq-b (emmu-seq-create arena 8))
             (rt    (create-jepa-duplex-world-runtime 64 4)))
        ;; Obtain 2 real GQA-MoE forward logit/state manifolds representing U = 2 semantic goals
        (let-values (((_wa lat-a _sa) (forward-row-step! m seq-a 0 3 #f #t 0 4 #f))
                     ((_wb lat-b _sb) (forward-row-step! m seq-b 0 19 #f #t 0 4 #f)))
          (let* ((wave-execs (box 0))
                 (branches
                   (let lp ((k 0) (acc '()))
                    (if (fx>= k 16)
                      (reverse acc)
                      (let* ((group-b? (fx>= k 8))
                             (base-z   (if group-b? lat-b lat-a))
                             (cmask    (if group-b? #b1010 #b0101))
                             (pert-z   (%perturb-f32vec base-z 0.004 (fx+ 900 k)))
                             (sym      (string->symbol (string-append "branch-" (number->string k)))))
                        ;; All 16 continuations diverge at token 1 (`10 + k`), defeating 1D RadixAttention!
                        (lp (fx+ k 1)
                            (cons (make-jepa-continuation-branch
                                    sym (fx+ 10 k) pert-z #f cmask 65536
                                    (lambda ()
                                      (set-box! wave-execs (fx+ (unbox wave-execs) 1))
                                      (if group-b? 'goal-sort-filter 'goal-filter-sort)))
                                  acc)))))))
            (let ((rcpt (jepa-world-coalesce-continuations!
                          rt branches span-layers: 40 bytes-per-layer-wave: 65536)))
              (check (jepa-quotient-batch-receipt-lexically-divergent? rcpt) => #t)
              (check (jepa-quotient-batch-receipt-raw-branches rcpt) => 16)
              (check (jepa-quotient-batch-receipt-quotient-waves rcpt) => 2)
              (check (jepa-quotient-batch-receipt-coalesced-followers rcpt) => 14)
              (check (unbox wave-execs) => 2)
              (check (fx* (jepa-quotient-batch-receipt-kontinuum-dram-bytes rcpt) 8) =>
                     (jepa-quotient-batch-receipt-radix-prefix-dram-bytes rcpt))
              (check (fl= (jepa-quotient-batch-receipt-shannon-gain rcpt) 8.0) => #t)
              (let ((sfr (jepa-quotient-batch-receipt-single-flight-receipt rcpt)))
                (check (single-flight-batch-receipt-double-free-faults sfr) => 0)
                (check (single-flight-batch-receipt-cross-epoch-alias-faults sfr) => 0)))
            ;; Hot-attach pluggable trained JEPA cartridge (Mode 2) and verify dual-mode parity
            (jepa-world-attach-cartridge! rt CustomTrainedVisionCodeJepaCartridge.)
            (check (.@ (jepa-duplex-world-runtime-proto rt) predictor-mode) => 'trained-jepa-cartridge)
            (let ((rcpt2 (jepa-world-coalesce-continuations!
                           rt branches span-layers: 40 bytes-per-layer-wave: 65536)))
              (check (jepa-quotient-batch-receipt-quotient-waves rcpt2) => 2)
              (check (jepa-quotient-batch-receipt-coalesced-followers rcpt2) => 14))))))

    (test-case "Section 3: Demand Elimination (0 GPU Wakes), Discontinuity Cliff Fail-Closed & Turn 1->10 Self-Acceleration"
      (let* ((holo (holographic-evolution-runtime-create 1 0 4 16))
             (rt   (create-jepa-duplex-world-runtime 32 4 holo-rt: holo))
             (z0   (make-f32vector 32 0.75))
             (z-in (%perturb-f32vec z0 0.005 4242)))
        (holographic-evolution-register-clause-hologram! holo 7 '(4 5))
        ;; 3A. Invariant equivalence cone (`Q: 180 -> 240 <= 300`, constraint unflipped): 0 GPU wakes!
        (let ((gpu-runs (box 0)))
          (let ((v1 (jepa-world-step-or-eliminate!
                      rt 'clause-authorize-quote z0 z-in
                      (lambda () (set-box! gpu-runs (fx+ (unbox gpu-runs) 1)) 'recomputed)
                      ascent-constraint-flipped?: #f
                      has-cached-anchor?: #t
                      cached-anchor-result: 'certified-quote-authorized)))
            (check (jepa-step-verdict-mode v1) => 'eliminated-invariant-cone)
            (check (jepa-step-verdict-payload v1) => 'certified-quote-authorized)
            (check (jepa-step-verdict-gpu-wakes v1) => 0)
            (check (jepa-step-verdict-recomputed-rows v1) => 0)
            (check (jepa-step-verdict-dram-bytes v1) => 0)
            (check (unbox gpu-runs) => 0)))
        ;; 3B. Logical discontinuity cliff (`Q: 180 -> 205 > 200`, `ascent-constraint-flipped? = #t`
        ;; despite small continuous embedding distance!): MUST fail closed to exact Maxwell's Demon
        ;; verification and co-route affected clause 7 via Plane-0 hologram!
        (let ((cliff-runs (box 0)))
          (let ((v2 (jepa-world-step-or-eliminate!
                      rt 'clause-cap-two-hundred z0 z-in
                      (lambda ()
                        (set-box! cliff-runs (fx+ (unbox cliff-runs) 1))
                        ;; Exact 0-ULP Maxwell's Demon vocabulary quotient check
                        (let-values (((win _b mode)
                                      (vocab-quotient-argmax-decide
                                        (make-vocab-quotient-frame
                                          42 9.5 99 4.1 6.0 2048 256 4096 32768))))
                          (list win mode)))
                      ascent-constraint-flipped?: #t
                      affected-causal-rows: 18
                      affected-clause-ids: '(7)
                      has-cached-anchor?: #t
                      cached-anchor-result: 'stale-unsafe-authorization)))
            (check (jepa-step-verdict-mode v2) => 'fail-closed-maxwell-demon-exact)
            (check (jepa-step-verdict-payload v2) => '(42 maxwell-demon-hot-hit))
            (check (jepa-step-verdict-gpu-wakes v2) => 1)
            (check (jepa-step-verdict-recomputed-rows v2) => 18)
            (check (not (jepa-step-verdict-corouting-plan v2)) => #f)
            (check (unbox cliff-runs) => 1)))
        ;; 3C. Turn 1 -> 10 Iterative Self-Acceleration: Turn 1 runs 1 coalesced zero-LMHead wave
        ;; and graduates into L0 Morphism TLB; Turns 2..10 run in 0 GPU wakes (`1` wave vs `10`)!
        (let ((cum-gpu-wakes 0))
          (let tlp ((turn 1))
            (when (fx<= turn 10)
              (let ((vt (jepa-world-step-or-eliminate!
                          rt 'recurring-ast-refactor-pattern z0 z0
                          (lambda () 'typed-ast-patch-emitted)
                          span-tokens: 12
                          dfa-unique-continuation?: #t
                          conditional-entropy-mbits: 0
                          graduate-morphism?: #t)))
                (set! cum-gpu-wakes (fx+ cum-gpu-wakes (jepa-step-verdict-gpu-wakes vt)))
                (if (fx= turn 1)
                  (begin
                    (check (jepa-step-verdict-mode vt) => 'coalesced-zero-lmhead)
                    (check (jepa-step-verdict-graduated-to-l0? vt) => #t))
                  (begin
                    (check (jepa-step-verdict-mode vt) => 'graduated-l0-morphism-hit)
                    (check (jepa-step-verdict-gpu-wakes vt) => 0))))
              (tlp (fx+ turn 1))))
          (check cum-gpu-wakes => 1))))

    (test-case "Section 4: Skydive-Class Differential Ingress, SRFI-226 Zero-Taint Rollback & Provenance Firewall"
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (m     (model-create-gqa-moe 4 16 4 2 1 8 4 16 8 64 8 8821))
             (arena (emmu-arena-create 32 (max 1024 (model-kv-block-bytes m))))
             (seq   (emmu-seq-create arena 8))
             (mf    (create-edvm-seq-manifold 64 4))
             (mbank (create-intent-moe-bank 4 8 base-core-cap: 2 cap-per-layer: 5))
             (rt    (create-jepa-duplex-world-runtime 16 4 seq-manifold: mf)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (attach-edvm-manifold! seq mf)
            (edvm-manifold-set-moe-residency-bank! mf mbank)
            ;; 4A. Differential FWHT frame ingress: 252 stationary tiles + 4 dirty UI tiles
            (let* ((deltas   (let lp ((i 0) (acc '()))
                               (if (fx>= i 256) (reverse acc)
                                 (lp (fx+ i 1) (cons (if (fx< i 4) 18 1) acc)))))
                   (payloads (let lp ((i 0) (acc '()))
                               (if (fx>= i 256) (reverse acc)
                                 (lp (fx+ i 1) (cons (list 'ax-widget i) acc)))))
                   (frcpt    (jepa-duplex-ingest-differential-frame! rt deltas payloads)))
              (check (jepa-differential-frame-receipt-total-tiles frcpt) => 256)
              (check (jepa-differential-frame-receipt-dirty-tiles frcpt) => 4)
              (check (jepa-differential-frame-receipt-skipped-tiles frcpt) => 252)
              (check (fx* (jepa-differential-frame-receipt-ingested-bytes frcpt) 64) =>
                     (jepa-differential-frame-receipt-dense-frame-bytes frcpt)))

            ;; 4B. Mid-wave SRFI-226 preemption: zero Hessian taint on sibling cone + DRed preserves Clause 1!
            (edvm-manifold-set-active-clause! mf 1 1)
            (edvm-stamp-token-clause! mf 0)
            (edvm-manifold-enter-reasoning-phase! mf 2 #b11 'speculative-desktop-plan '(3 4))
            (edvm-manifold-set-active-clause! mf 2 3)
            (edvm-stamp-token-clause! mf 1)
            (let* ((srt   (jepa-duplex-world-runtime-sgpt-rt rt))
                   (pbank (sgpt-plasticity-runtime-plasticity-bank srt))
                   (c-bad (sgpt-plasticity-runtime-fork-cone! srt 101))
                   (c-sib (sgpt-plasticity-runtime-fork-cone! srt 102))
                   (x-probe (make-f32vector 16 0.5))
                   (u-delta (make-f32vector 64 0.2))
                   (v-delta (make-f32vector 64 0.2))
                   (src-hyd (make-f32vector 256 1.25))
                   (dst-hyd (make-f32vector 256 0.0)))
              (sgpt-plasticity-runtime-stage-cone! srt c-bad u-delta v-delta 8)
              (sgpt-plasticity-runtime-stage-cone! srt c-sib
                (make-f32vector 64 -0.1) (make-f32vector 64 0.1) 4)
              (let ((sib-before (si-plasticity-apply-lora-wy-fvec c-sib x-probe x-probe))
                    (preempted? (box #f)))
                (let ((mq-rcpt (jepa-duplex-preempt-and-rollback!
                                 rt src-hyd dst-hyd 101 2
                                 (lambda () (set-box! preempted? #t)))))
                  (check (unbox preempted?) => #t)
                  (check (micro-quantum-receipt-meets-interactive-slo? mq-rcpt) => #t)
                  (check (micro-quantum-receipt-dominates-monolithic-and-copy? mq-rcpt) => #t)
                  (check (micro-quantum-receipt-preempt-copied-bytes mq-rcpt) => 0)
                  ;; Aborted cone 101 is inactive & left ZERO Hessian taint on sibling cone 102!
                  (check (si-plasticity-cone-active? c-bad) => #f)
                  (check (%f32vec-exact-eq? sib-before
                           (si-plasticity-apply-lora-wy-fvec c-sib x-probe x-probe)) => #t)
                  ;; Superseded intent clause 2 is retracted while visual environment clause 1 survives!
                  (check (edvm-manifold-clause-retracted? mf 2) => #t)
                  (check (edvm-manifold-clause-retracted? mf 1) => #f)
                  (check (fx> (cdr (assq 'aborts (si-plasticity-bank-stats pbank))) 0) => #t))))

            ;; 4C. Epistemic Provenance Firewall & One-Shot SRFI-226 Approval Continuation
            ;; (1) Authenticated user intent executes immediately in 1-wave zero-LMHead DFA mode:
            (let ((clicks (box 0)))
              (let ((ar1 (jepa-duplex-dispatch-action!
                           rt ClickDesktopTargetAction. 'authenticated-user-intent
                           (lambda () (set-box! clicks (fx+ (unbox clicks) 1)) 'clicked-ok))))
                (check (jepa-actuation-receipt-status ar1) => 'executed)
                (check (jepa-actuation-receipt-discharge-mode ar1) => 'coalesced-zero-lmhead)
                (check (jepa-actuation-receipt-lmhead-sweeps ar1) => 0)
                (check (unbox clicks) => 1)))
            ;; (2) Untrusted visual/DOM prompt injection attempting privileged action parks into SRFI-226!
            (edvm-manifold-set-active-clause! mf 3 5)
            (edvm-stamp-token-clause! mf 2)
            (let ((hijack-side-effects (box 0)))
              (let* ((srt   (jepa-duplex-world-runtime-sgpt-rt rt))
                     (_c3   (sgpt-plasticity-runtime-fork-cone! srt 303))
                     (ar-inj (jepa-duplex-dispatch-action!
                               rt ExecutePrivilegedSystemAction. 'untrusted-screen-or-web-payload
                               (lambda ()
                                 (set-box! hijack-side-effects (fx+ (unbox hijack-side-effects) 1))
                                 'hijacked!)
                               clause-id: 3 cone-id: 303)))
                (check (jepa-actuation-receipt-status ar-inj) => 'suspended-for-user-approval)
                (check (unbox hijack-side-effects) => 0)
                ;; User rejects the injection -> cone 303 aborted & clause 3 retracted via DRed!
                (let ((rej (jepa-duplex-reject-suspended-action!
                             rt (jepa-actuation-receipt-payload-or-susp ar-inj))))
                  (check (jepa-actuation-receipt-status rej) => 'rejected-and-retracted)
                  (check (unbox hijack-side-effects) => 0)
                  (check (edvm-manifold-clause-retracted? mf 3) => #t)))
              ;; (3) A legitimate untrusted-screen suggestion explicitly approved by user resumes O(1)!
              (let* ((approved-runs (box 0))
                     (ar-ask (jepa-duplex-dispatch-action!
                               rt EditWorkspaceAstAction. 'untrusted-screen-or-web-payload
                               (lambda ()
                                 (set-box! approved-runs (fx+ (unbox approved-runs) 1))
                                 'ast-edit-applied)))
                     (_ (check (jepa-actuation-receipt-status ar-ask) => 'suspended-for-user-approval))
                     (_ (check (unbox approved-runs) => 0))
                     (resumed (jepa-duplex-resume-approved-action!
                                (jepa-actuation-receipt-payload-or-susp ar-ask))))
                (check (jepa-actuation-receipt-status resumed) => 'executed-after-user-approval)
                (check (jepa-actuation-receipt-discharge-mode resumed) => 'coalesced-zero-lmhead)
                (check (jepa-actuation-receipt-lmhead-sweeps resumed) => 0)
                (check (unbox approved-runs) => 1)))))))

    (test-case "Section 5: 64-Trial 4D Strict Pareto Cumulative Shannon Channel Ablation Dominance"
      (let ((ladder (jepa-world-evaluate-pareto-ladder)))
        (check (shannon-ablation-strict-pareto-chain? ladder 105) => #t)
        (let lp ((rs ladder))
          (unless (or (null? rs) (null? (cdr rs)))
            (let ((cur (car rs))
                  (nxt (cadr rs)))
              (check (pareto-strictly-better?
                       (shannon-ablation-row-cost-vector nxt)
                       (shannon-ablation-row-cost-vector cur)) => #t)
              (check (> (shannon-ablation-row-shannon-coding-gain nxt)
                        (shannon-ablation-row-shannon-coding-gain cur)) => #t))
            (lp (cdr rs)))))
      (let lp ((trial 0) (s 24681))
        (when (fx< trial 64)
          (let* ((s1 (%lcg-next s))
                 (s2 (%lcg-next s1))
                 (k  (fx+ 4 (fxmodulo s1 28)))
                 (u  (fx+ 1 (fxmodulo s2 (fx- k 1))))
                 (bb (fx+ 16384 (fx* 1024 (fxmodulo s1 64))))
                 (lb (fx+ 8192  (fx* 1024 (fxmodulo s2 32))))
                 (ld (jepa-world-evaluate-pareto-ladder
                       JepaDuplexWorldRuntimeProto.
                       raw-branches: k quotient-classes: u
                       backbone-bytes: bb full-lmhead-bytes: lb))
                 (top-row (car (reverse ld)))
                 (base-row (car ld))
                 (ch-rcpt (shannon-evaluate-prototype-channel-law
                            JepaDuplexWorldRuntimeProto.
                            (shannon-ablation-row-physical-dram-bytes base-row)
                            (shannon-ablation-row-physical-dram-bytes top-row)
                            64 1 32 4 32768 65536 16384)))
            (check (shannon-ablation-strict-pareto-chain? ld 105) => #t)
            (check (shannon-source-channel-receipt-breaks-roofline-ceiling? ch-rcpt) => #t)
            (lp (fx+ trial 1) s2)))))))
