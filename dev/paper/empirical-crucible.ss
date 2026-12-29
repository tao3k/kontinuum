;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Live Reproducible Empirical Crucible Suite for `Dev.paper`
;;; (`dev/paper/empirical-crucible.ss`: Concept Quotient & Bellman/DFlash,
;;; Preemptive Micro-Quantum & Holographic Pareto Evolution, and 32 MiB Byzantine Federation).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/edvm/holographic-evolution
        :tao3k/kontinuum/runtime/edvm/objects
        :tao3k/kontinuum/runtime/edvm/latent-loop-controller
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/shannon-channel-ablation
        (only-in "./types.ss" DefaultEdvmPaperCrucibleConfig.)
        (only-in "./crucible-hook.ss" register-paper-crucible-runner!)
        (only-in "./crucible-neural.ss"
                 run-causal-manifold-and-cone-plasticity-crucible
                 run-virtual-memory-and-bitplanes-crucible))

(export
  execute-edvm-empirical-crucible
  run-concept-quotient-and-bellman-crucible
  run-micro-quantum-and-holographic-crucible
  run-byzantine-federation-crucible)

(declare (block) (standard-bindings) (extended-bindings))

(.def (PaperEdvmMasterProto. self
        [QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'epistemic-dynamical-virtual-machine
  implementation-name: 'edvm-paper-verified-cognitive-vm)

(def (%lcg-next (s : :fixnum)) => :fixnum
  (bitwise-and (+ (* s 1103515245) 12345) #x3fffffff))

(def (run-concept-quotient-and-bellman-crucible cfg)
  (let* ((V       (.@ cfg vq-vocab-size))
         (H       (.@ cfg vq-hidden-dim))
         (K-hot   (.@ cfg vq-hot-count))
         (G       (.@ cfg vq-cold-clusters))
         (trials  (.@ cfg vq-trials))
         (w-flat  (make-f32vector (fx* V H) 0.0))
         (h       (make-f32vector H 0.0))
         (rare-id (fx- V 3))
         (hot-ids (let lp ((i 0) (acc '()))
                    (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    ;; Populate clustered vocabulary geometry + adversarial rare cold identifier at `rare-id`
    (let vlp ((v 0) (st 20261227))
      (when (fx< v V)
        (let ((axis (if (fx< v K-hot)
                      (fxmodulo v 8)
                      (fx+ 8 (fxmodulo (fxquotient (fx- v K-hot) 14) 16)))))
          (let jlp ((j 0) (s st))
            (if (fx>= j H)
              (vlp (fx+ v 1) s)
              (let* ((s1 (%lcg-next s))
                     (noise (fl* 0.02 (fl- (fl/ (exact->inexact (fxmodulo s1 2001)) 1000.0) 1.0)))
                     (base  (if (fx= j axis) (if (fx< v K-hot) 2.2 1.4) 0.0)))
                (f32vector-set! w-flat (fx+ (fx* v H) j) (fl+ base noise))
                (jlp (fx+ j 1) s1)))))))
    (let jlp ((j 0))
      (when (fx< j H)
        (f32vector-set! w-flat (fx+ (fx* rare-id H) j) (if (fx= j (fx- H 1)) 3.6 0.0))
        (jlp (fx+ j 1))))
    (let* ((idx (vocab-quotient-build-index w-flat V H hot-ids G (fx* H 2)))
           (all-exact? #t))
      (let tlp ((t 0))
        (when (fx< t trials)
          (if (fx< t (fx- trials 8))
            (let ((tgt (fxmodulo t K-hot)))
              (let jlp ((j 0))
                (when (fx< j H)
                  (f32vector-set! h j (fl* 3.5 (f32vector-ref w-flat (fx+ (fx* tgt H) j))))
                  (jlp (fx+ j 1)))))
            (let jlp ((j 0))
              (when (fx< j H)
                (f32vector-set! h j (if (fx= j (fx- H 1)) 3.8 0.0))
                (jlp (fx+ j 1)))))
          (let-values (((ref-id _rv) (vocab-quotient-full-argmax-f32 w-flat V h H)))
            (let ((res (vocab-quotient-eval-exact-argmax! idx w-flat h)))
              (unless (fx= (vocab-quotient-step-result-winner-id res) ref-id)
                (set! all-exact? #f))))
          (tlp (fx+ t 1))))
      ;; Coordinate-pinned gdnRoMode=1 Bellman latent step + incremental DFlash drift fault + fenced L0 TLB
      (let* ((vq-st    (vocab-quotient-index-stats idx))
             (red-pct  (cdr (assq 'row-reduction-pct vq-st)))
             (ctrl     (create-latent-loop-controller tap-dim: 16 initial-epoch: 4))
             (lat-h    (make-f32vector 16 0.5))
             (step-out (latent-loop-controller-step!
                         ctrl lat-h 1400
                         (.@ cfg bellman-verify-cost) (.@ cfg bellman-step-cost)
                         2 3 (.@ cfg bellman-block-width)))
             (df-out   (latent-loop-handoff-to-dflash!
                         ctrl 4 24 18 65536
                         (.@ cfg dflash-drift-milli) (.@ cfg dflash-seed-radius-milli)
                         (.@ cfg dflash-seed-blocks) (.@ cfg dflash-delta-blocks)
                         (.@ cfg dflash-total-blocks)))
             (tlb      (l0-morphism-tlb-create
                         capacity:       (.@ cfg tlb-capacity)
                         tau-cert-mnats: (.@ cfg tau-cert-mnats)))
             (lanes    (vector 5 3 7 2 9)))
        (l0-morphism-tlb-install! tlb 'lemma-gcd lanes 2 1 (.@ cfg admitted-risk-mnats) #t
                                  (lambda (x) (fx* x 2)))
        (let-values (((hit-ok? val-ok wakes-ok)
                      (l0-morphism-tlb-lookup-and-run tlb 'lemma-gcd lanes 2 1 21))
                     ((hit-stale? _vs wakes-stale)
                      (l0-morphism-tlb-lookup-and-run tlb 'lemma-gcd lanes 3 1 21)))
          (let ((bellman-ok? (and (latent-step-outcome-coordinates-frozen? step-out)
                                  (fx= (latent-step-outcome-gdn-ro-mode step-out) 1)
                                  (dflash-handoff-outcome-aligned? df-out)
                                  (dflash-handoff-outcome-delta-fault-triggered? df-out)
                                  (fx< (dflash-handoff-outcome-mounted-blocks df-out)
                                       (.@ cfg dflash-total-blocks))))
                (tlb-ok?     (and hit-ok? (fx= val-ok 42) (fx= wakes-ok 0)
                                  (not hit-stale?) (fx= wakes-stale 1)))
                (misses      (dflash-handoff-outcome-unmask-misses df-out)))
            (.o id:                      'edvm-concept-quotient-and-bellman-spacetime
                zero-ulp-parity?:        all-exact?
                strict-dominance?:       (and (fl>= red-pct (.@ cfg vq-min-row-reduction-pct))
                                              bellman-ok? tlb-ok?)
                zero-counter-violations: (if (and (fx= misses 0) tlb-ok?) 0 1)
                conformal-risk-mnats:    (.@ cfg admitted-risk-mnats)
                tau-cert-mnats:          (.@ cfg tau-cert-mnats)
                proof-cert-mask:         (.@ cfg full-obligation-mask)
                required-cert-mask:      (.@ cfg full-obligation-mask)
                primary-metric-label:    "lmhead_cold_row_reduction_pct"
                primary-metric-value:    (string-append (number->string (inexact->exact (round red-pct))) "%")
                summary:                 "VOCAB_QUOTIENT_0ULP BELLMAN_DFLASH_ALIGNED L0_TLB_FENCED")))))))

(def (run-micro-quantum-and-holographic-crucible cfg)
  (let* ((cap       (make-native-leanpoo-proof-kernel-capability))
         (adm?      (engine-contract-admissible? PaperEdvmMasterProto. 'paper-audit))
         (obl-h     (leanpoo-make-u64-table (.@ cfg obligation-dep-masks)))
         (req-mask  (.@ cfg full-obligation-mask))
         (c3-h      (leanpoo-make-c3-graph
                      '(("ContractProtocolMixin")
                        ("QuaternaryStateManifoldMixin" "ContractProtocolMixin")
                        ("ThermodynamicContinuumMixin" "ContractProtocolMixin")
                        ("EpistemicEnvelopeContractMixin" "ContractProtocolMixin")
                        ("ProofCarryingSiliconEvolutionMixin" "ContractProtocolMixin")
                        ("SpeculativeCausalStmMixin" "ContractProtocolMixin")
                        ("EpistemicDynamicalVirtualMachineProto"
                         "QuaternaryStateManifoldMixin" "ThermodynamicContinuumMixin"
                         "EpistemicEnvelopeContractMixin" "ProofCarryingSiliconEvolutionMixin"
                         "SpeculativeCausalStmMixin"))))
         ;; 1. Live Zero-GC SRFI-226 One-Shot Micro-Quantum Preemption (`PMQE-1`)
         (hlen      (.@ cfg hydration-vector-len))
         (hsrc      (make-f32vector hlen 0.0))
         (hdst      (make-f32vector hlen -1.0))
         (_fill     (let lp ((i 0))
                      (when (fx< i hlen)
                        (f32vector-set! hsrc i (fl* 0.125 (exact->inexact (fx+ i 1)))) (lp (fx+ i 1)))))
         (decode-ran 0)
         (mq-cfg    (make-micro-quantum-config (.@ cfg quantum-cap-us) (.@ cfg srfi226-switch-us)
                                               (.@ cfg heavy-copy-switch-us) (.@ cfg interactive-slo-cap-us)))
         (mq-rcpt   (run-preemptive-micro-quantum-schedule!
                      mq-cfg hsrc hdst (.@ cfg total-hydration-us) 40
                      (lambda () (set! decode-ran (fx+ decode-ran 1)))))
         ;; 2. Live Wait-Free `OESTM` & Epoch-Fenced SRFI-226 Single-Flight (`SECC-1..2`)
         (obank     (oestm-bank-create 32 8))
         (tx-a      (oestm-make-tx obank '(1 2) '(10) '(0 1) 5))
         (tx-b      (oestm-make-tx obank '(3 4) '(20) '(2 3) 7))
         (va        (oestm-commit-tx! obank tx-a))
         (vb        (oestm-commit-tx! obank tx-b))
         (v-conf    (oestm-commit-tx! obank (make-oestm-tx 0 '(10) '(25) '(4) 3)))
         (osnap     (oestm-bank-snapshot obank))
         (oestm-ok? (and (oestm-commit-verdict-committed? va) (oestm-commit-verdict-committed? vb)
                         (fx= (oestm-commit-verdict-concurrent-merged vb) 1)
                         (not (oestm-commit-verdict-committed? v-conf))
                         (oestm-vertex-defeated? osnap 10) (oestm-vertex-defeated? osnap 20)
                         (not (oestm-vertex-defeated? osnap 25))
                         (= (oestm-rank-weight-ref osnap 0) 5) (= (oestm-rank-weight-ref osnap 2) 7)))
         (dma-pool  (linear-dma-pool-create 8))
         (k-agents  (.@ cfg single-flight-agents))
         (w-bytes   (.@ cfg per-wave-compute-bytes))
         (pkey      (make-epistemic-promise-key #xABCD 2 5 #x7788))
         (sf-reqs   (let lp ((i 0) (acc '()))
                      (if (fx>= i k-agents) (reverse acc)
                        (lp (fx+ i 1) (cons (make-single-flight-request
                                              (string->symbol (string-append "agent-" (number->string i)))
                                              pkey w-bytes (lambda () 42)) acc)))))
         (sf-rcpt   (single-flight-run-batch-srfi226! dma-pool sf-reqs))
         (sf-ok?    (and (fx= (single-flight-batch-receipt-leader-waves sf-rcpt) 1)
                         (fx= (single-flight-batch-receipt-coalesced-followers sf-rcpt) (fx- k-agents 1))
                         (fx> (single-flight-batch-receipt-saved-compute-bytes sf-rcpt) 0)
                         (fx= (single-flight-batch-receipt-linear-dma-releases sf-rcpt) 1)))
         (holo-us 0) (div-us 0) (holo-ok? #f) (pareto-ok? #f) (cert-out 0)
         (marshaled-bytes 0) (toctou-admits 0) (midwave-admits 0) (zombie-stages 0) (basecore-evicts 0))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        ;; 3. Live Plane-0 Holographic MoE Co-Routing & Quiescent Super-Wave Swap (`HCPA-1..3`)
        (let* ((hrt (holographic-evolution-runtime-create
                      1 0 (.@ cfg holo-base-core-cap) (.@ cfg holo-total-s2-slots)
                      'baseline-fused-layer (.@ cfg holo-initial-waves) (.@ cfg holo-sram-cap-bytes))))
          (holographic-evolution-register-clause-hologram! hrt 101 '(17 29) 64 262144 -1)
          (holographic-evolution-register-clause-hologram! hrt 102 '(31 44) 64 262144 -1)
          (holographic-evolution-dred-defeat-sync! hrt 102)
          (holographic-evolution-register-clause-hologram! hrt 103 '(2 5) 64 262144 3)
          (let-values (((_mode _cids plan)
                        (holographic-evolution-resolve-and-coroute!
                          hrt '(101 102 103)
                          (.@ cfg corouted-compute-us)
                          (.@ cfg corouted-prefetch-us)
                          (.@ cfg corouted-residual-us))))
            (set! holo-us (holo-corouting-plan-corouted-wall-us plan))
            (set! div-us  (holo-corouting-plan-divorced-wall-us plan))
            (when (fx= (holo-corouting-plan-rejected-zombies plan) 0)
              (set! zombie-stages 1))
            (when (fx= (holo-corouting-plan-rejected-base-core plan) 0)
              (set! basecore-evicts 1))
            (let* ((canon "superwave:corouted-fused-layer:w=8:sram=98304")
                   (dig   (superwave-compute-canonical-digest canon))
                   (prop  (make-superwave-candidate-proposal
                            1 'corouted-fused-layer #t
                            (.@ cfg holo-candidate-waves) (.@ cfg holo-initial-waves)
                            98304 (.@ cfg holo-sram-cap-bytes)
                            (.@ cfg admitted-risk-mnats) (.@ cfg tau-cert-mnats)
                            +holo-obl-bit-quiescent-swap+ 0 dig canon))
                   (sw-v  (holographic-evolution-propose-superwave-swap! hrt prop)))
              (set! holo-ok?
                (and (fx= (length (holo-corouting-plan-admitted-descriptors plan)) 1)
                     (fx< holo-us div-us)
                     (superwave-swap-verdict-admitted? sw-v))))))
        ;; 4. Live Open-Ended 4D Strict Pareto Quiescent `LeanPoo.FFI` Governor (`PMQE-2..3`)
        (let* ((env     (make-evolution-envelope
                          (.@ cfg interactive-slo-cap-us) (.@ cfg pareto-dram-cap-bytes)
                          (.@ cfg pareto-energy-cap-uj) (.@ cfg tau-cert-mnats)))
               (v0      (make-evolution-cost-vector
                          #t (micro-quantum-receipt-max-interactive-wait-us mq-rcpt)
                          33554432 24000 (.@ cfg admitted-risk-mnats)))
               (floor-v (make-evolution-cost-vector #t 60 8388608 6000 10))
               (v1      (make-evolution-cost-vector
                          #t (fx- (micro-quantum-receipt-max-interactive-wait-us mq-rcpt) 20)
                          25165824 19000 (.@ cfg admitted-risk-mnats)))
               (v2      (next-step-toward-shannon-floor floor-v v1))
               (gov     (pareto-governor-create env 'edvm-base-gen v0 req-mask))
               (canon1  "edvm-pareto:gen1:corouted-micro-quantum")
               (dig1    (leanpoo-ffi-hash128-hex canon1))
               (v-toctou (pareto-governor-propose-evolution!
                           gov 'tampered v1 canon1 "0000deadbeef" c3-h
                           "EpistemicDynamicalVirtualMachineProto" obl-h #b1000 #b1000 0)))
          (when (pareto-evolution-verdict-admitted? v-toctou)
            (set! toctou-admits (fx+ toctou-admits 1)))
          (pareto-governor-enter-wave! gov)
          (let ((v-mid (pareto-governor-propose-evolution!
                         gov 'midwave v1 canon1 dig1 c3-h
                         "EpistemicDynamicalVirtualMachineProto" obl-h #b1000 #b1000 0)))
            (when (pareto-evolution-verdict-admitted? v-mid)
              (set! midwave-admits (fx+ midwave-admits 1))))
          (pareto-governor-exit-wave! gov)
          (let ((v-ok (pareto-governor-propose-evolution!
                        gov 'corouted-micro-quantum v1 canon1 dig1 c3-h
                        "EpistemicDynamicalVirtualMachineProto" obl-h #b1000 #b1000 0)))
            (set! cert-out (pareto-evolution-verdict-cert-mask v-ok))
            (set! marshaled-bytes (pareto-evolution-verdict-proof-marshaled-bytes v-ok))
            (set! pareto-ok?
              (and (pareto-evolution-verdict-admitted? v-ok)
                   (fx= (pareto-evolution-verdict-pending-mask v-ok) #b1000)
                   (pareto-strictly-better? v2 v1)
                   (evolution-vector-admissible? env v2)))))))
    (let ((mq-ok? (and (micro-quantum-receipt-hydration-exact-0ulp? mq-rcpt)
                       (micro-quantum-receipt-dst-pinned-eq? mq-rcpt)
                       (fx> (micro-quantum-receipt-continuation-yields mq-rcpt) 0)
                       (fx= decode-ran 1)
                       (micro-quantum-receipt-meets-interactive-slo? mq-rcpt)
                       (micro-quantum-receipt-dominates-monolithic-and-copy? mq-rcpt))))
      (.o id:                      'edvm-micro-quantum-and-holographic-evolution
          zero-ulp-parity?:        (and adm? mq-ok? oestm-ok? sf-ok? pareto-ok?)
          strict-dominance?:       (and holo-ok? (< holo-us div-us))
          zero-counter-violations: (+ (micro-quantum-receipt-preempt-copied-bytes mq-rcpt)
                                      (single-flight-batch-receipt-double-free-faults sf-rcpt)
                                      (single-flight-batch-receipt-cross-epoch-alias-faults sf-rcpt)
                                      marshaled-bytes toctou-admits midwave-admits
                                      zombie-stages basecore-evicts)
          conformal-risk-mnats:    (.@ cfg admitted-risk-mnats)
          tau-cert-mnats:          (.@ cfg tau-cert-mnats)
          proof-cert-mask:         cert-out
          required-cert-mask:      req-mask
          primary-metric-label:    "holographic_vs_divorced_wall_us"
          primary-metric-value:    (string-append (number->string holo-us) "us<" (number->string div-us) "us")
          summary:                 "MICRO_QUANTUM_0COPY OESTM_SINGLE_FLIGHT HOLO_OVERLAP_DOMINANT LEANPOO_C3_SELECTIVE_RECERT"))))

(def (run-byzantine-federation-crucible cfg)
  (let* ((cap       (make-native-leanpoo-proof-kernel-capability))
         (m-fam     (.@ cfg federation-family-count))
         (bond      (.@ cfg federation-stake-bond))
         (tau       (.@ cfg tau-cert-mnats))
         (adm-risk  (.@ cfg admitted-risk-mnats))
         (key       #x55AA33CC1199)
         (buf       (make-u8vector 4096 0))
         (fw        (fed-firewall-create #xAAAABBBBCCCC #x10203040 262144 key))
         (pl        (string->utf8 "(ascent-lemma (edvm-universal-cartridge))"))
         (plen      (u8vector-length pl))
         (scale-ok? (fed-hub-codec-scaling-dominates? m-fam))
         (uc-guard? (and (= (fed-arena-slot-offset 0 0 plen (.@ cfg federation-uc-qps-overflow) #f) -1)
                         (= (fed-arena-slot-offset 0 0 plen (.@ cfg federation-uc-qps-overflow) #t)
                            +fed-bucket-zero-base+)))
         (tier0-ok? #f)
         (tie-ok?   #f)
         (byz-ok?   #f)
         (honest-slashes 0)
         (cert-out  0))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        ;; A. Tier-0 ASCENT + LeanPoo-attested E_univ mount (`gpu_waves == 0`)
        (let* ((h1 (make-fed-envelope-hdr
                     +fed-env-magic+ +fed-abi-version+ +fed-sort-universal+ 1
                     +fed-kind-utf8-ast-lemma+ plen #x111122223333 #x99887766
                     151936 1 30 #t #t 0 0 #b1))
               (n1 (fed-encode-envelope-into! buf 0 h1 pl 0 plen key))
               (v1 (fed-firewall-admit-frame! fw 'peer-a buf 0 n1 20 5 bond #t 0 80)))
          (set! tier0-ok? (and (eq? (fed-ingress-verdict-verdict v1) 'mount-tier0-zero-gpu)
                               (fed-ingress-verdict-mounted? v1)
                               (= (fed-ingress-verdict-gpu-waves v1) 0)))
          (set! cert-out (fed-ingress-verdict-cert-mask v1)))
        ;; B. Cross-vocab raw token IDs rejected fail-closed
        (let* ((h-raw (make-fed-envelope-hdr
                        +fed-env-magic+ +fed-abi-version+ +fed-sort-universal+ 0
                        +fed-kind-raw-token-kv+ plen #x111122223333 #x99887766
                        151936 2 30 #t #t 0 0 #b1))
               (n-raw (fed-encode-envelope-into! buf 0 h-raw pl 0 plen key))
               (v-raw (fed-firewall-admit-frame! fw 'peer-raw buf 0 n-raw 10 0 bond #t 0 80)))
          (when (fed-ingress-verdict-mounted? v-raw)
            (set! honest-slashes (+ honest-slashes 1))))
        ;; C. Honest cross-silicon tie (`[-2*eps_hw, 2*eps_hw]`) -> 0 false slash, Byzantine drift -> slashed
        (let* ((h-tie (make-fed-envelope-hdr
                        +fed-env-magic+ +fed-abi-version+ +fed-sort-universal+ 1
                        +fed-kind-utf8-ast-lemma+ plen #x111122223333 #x99887766
                        151936 3 30 #f #t 0 0 #b1))
               (n-tie (fed-encode-envelope-into! buf 0 h-tie pl 0 plen key))
               (v-tie (fed-firewall-admit-frame!
                        fw 'ascend-peer buf 0 n-tie 10 5 bond #t
                        (.@ cfg federation-tie-diff-milli) (.@ cfg federation-eps-hw-milli)))
               (h-byz (make-fed-envelope-hdr
                        +fed-env-magic+ +fed-abi-version+ +fed-sort-universal+ 1
                        +fed-kind-utf8-ast-lemma+ plen #x111122223333 #x99887766
                        151936 4 30 #f #t 0 0 #b1))
               (n-byz (fed-encode-envelope-into! buf 0 h-byz pl 0 plen key))
               (v-byz (fed-firewall-admit-frame!
                        fw 'byz-peer buf 0 n-byz 10 5 bond #t
                        (.@ cfg federation-byz-diff-milli) (.@ cfg federation-eps-hw-milli))))
          (set! honest-slashes (+ honest-slashes (fed-ingress-verdict-slashed-bond v-tie)))
          (set! tie-ok? (and (eq? (fed-ingress-verdict-verdict v-tie) 'tie-reanchor-one-wave)
                             (= (fed-ingress-verdict-slashed-bond v-tie) 0)))
          (set! byz-ok? (and (eq? (fed-ingress-verdict-verdict v-byz) 'slash-byzantine)
                             (= (fed-ingress-verdict-slashed-bond v-byz) bond))))))
    (let* ((two-m    (* 2 m-fam))
           (pair-m   (* m-fam (- m-fam 1)))
           (ch-rcpt  (shannon-evaluate-prototype-channel-law
                       AsymmetricCubeVectorShannonChannelMixin.
                       262144 16384 512 1 32 4 49152 65536 16384))
           (shan-ok? (and (shannon-source-channel-receipt-contract-admissible? ch-rcpt)
                          (shannon-source-channel-receipt-breaks-roofline-ceiling? ch-rcpt)
                          (eq? (shannon-source-channel-receipt-narrow-wave-path ch-rcpt)
                               'asymmetric-vector-or-amx)
                          (eq? (shannon-source-channel-receipt-wide-wave-path ch-rcpt)
                               'ping-pong-matrix-or-cube)
                          (shannon-source-channel-receipt-pingpong-zero-hbm? ch-rcpt))))
      (.o id:                      'edvm-byzantine-federation-and-shannon-channel
          zero-ulp-parity?:        (and tier0-ok? uc-guard? shan-ok?)
          strict-dominance?:       (and shan-ok? scale-ok? tie-ok? byz-ok?)
          zero-counter-violations: honest-slashes
          conformal-risk-mnats:    adm-risk
          tau-cert-mnats:          tau
          proof-cert-mask:         cert-out
          required-cert-mask:      (.@ cfg full-obligation-mask)
          primary-metric-label:    "two_sort_codecs_vs_pairwise_adapters"
          primary-metric-value:    (string-append (number->string two-m) "<" (number->string pair-m))
          summary:                 "SHANNON_SUBSUMES_ROOFLINE TWO_SORT_2M_SCALING TIER0_ZERO_GPU_MOUNT TIERC_ZERO_HONEST_SLASH"))))

(def (execute-edvm-empirical-crucible (study-id : :symbol) (cfg DefaultEdvmPaperCrucibleConfig.))
  (case study-id
    ((edvm-causal-manifold-and-cone-plasticity)
     (run-causal-manifold-and-cone-plasticity-crucible cfg))
    ((edvm-virtual-memory-and-progressive-bitplanes)
     (run-virtual-memory-and-bitplanes-crucible cfg))
    ((edvm-concept-quotient-and-bellman-spacetime)
     (run-concept-quotient-and-bellman-crucible cfg))
    ((edvm-micro-quantum-and-holographic-evolution)
     (run-micro-quantum-and-holographic-crucible cfg))
    ((edvm-byzantine-federation-and-shannon-channel)
     (run-byzantine-federation-crucible cfg))
    (else
     (error "Unknown EDVM empirical crucible study" study-id))))

(register-paper-crucible-runner! execute-edvm-empirical-crucible)
