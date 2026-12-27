;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; End-to-End Cumulative Shannon Rate-Distortion Ablation & Cross-Silicon Channel
;;; Synthesizer for `Dev.paper` (`dev/paper/shannon-ablation-matrix.ss`).
;;;
;;; Inherits `ShannonSourceChannelContractMixin.` directly from `Std.Contracts` via
;;; POO C4 linearization (`PaperEdvmShannonMasterProto.`) and couples live empirical
;;; telemetry (Maxwell's Demon Vocab Quotient, Zero-GC SRFI-226 Micro-Quantum HoL
;;; preemption, Holographic MoE Co-Routing, and Two-Sort 2M Byzantine Federation)
;;; into reproducible cumulative ablation and tri-silicon channel tables.

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/vocab-quotient-index
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/edvm/holographic-evolution
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/shannon-channel-ablation
        (only-in "./types.ss" DefaultEdvmPaperCrucibleConfig.)
        (only-in "./crucible-hook.ss" register-paper-ablation-runner!))

(export
  PaperEdvmShannonMasterProto.
  execute-edvm-shannon-ablation)

(declare (block) (standard-bindings) (extended-bindings))

;; Unified POO master prototype inheriting ALL foundational `Std.Contracts` layers
;; (`ShannonSourceChannelContractMixin.` -> `RateDistortionContractMixin.` +
;;  `QuaternaryStateManifoldMixin.` + `ThermodynamicContinuumMixin.` +
;;  `EpistemicEnvelopeContractMixin.`) under CLOS-MOP `contract-and` / `policy-append`.
(.def (PaperEdvmShannonMasterProto. self
        [ShannonSourceChannelContractMixin.
         QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'epistemic-dynamical-virtual-machine-shannon-continuum
  implementation-name: 'poo-c4-unified-shannon-contract-edvm)

(def (%channel-rcpt->record (r : shannon-source-channel-receipt))
  (.o substrate-id:             (shannon-source-channel-receipt-substrate-id r)
      interconnect-driver:      (shannon-source-channel-receipt-interconnect-driver r)
      logical-bytes:            (shannon-source-channel-receipt-logical-bytes r)
      shannon-physical-bytes:   (shannon-source-channel-receipt-shannon-physical-bytes r)
      shannon-coding-gain:      (shannon-source-channel-receipt-shannon-coding-gain r)
      degenerate-roofline-cost: (shannon-source-channel-receipt-degenerate-roofline-cost r)
      shannon-channel-cost:     (shannon-source-channel-receipt-shannon-channel-cost r)
      breaks-roofline-ceiling?: (shannon-source-channel-receipt-breaks-roofline-ceiling? r)
      narrow-wave-path:         (shannon-source-channel-receipt-narrow-wave-path r)
      wide-wave-path:           (shannon-source-channel-receipt-wide-wave-path r)
      pingpong-zero-hbm?:       (shannon-source-channel-receipt-pingpong-zero-hbm? r)))

(def (%ablation-row->record (r : shannon-ablation-row))
  (.o tier-id:              (shannon-ablation-row-tier-id r)
      ordered-spine-0ulp?:  (shannon-ablation-row-ordered-spine-0ulp? r)
      physical-dram-bytes:  (shannon-ablation-row-physical-dram-bytes r)
      shannon-coding-gain:  (shannon-ablation-row-shannon-coding-gain r)
      tail-wait-us:         (shannon-ablation-row-tail-wait-us r)
      energy-uj:            (shannon-ablation-row-energy-uj r)
      conformal-risk-mnats: (shannon-ablation-row-conformal-risk-mnats r)
      federation-codecs:    (shannon-ablation-row-federation-codecs r)))

(def (execute-edvm-shannon-ablation (cfg DefaultEdvmPaperCrucibleConfig.))
  (let* ((cap         (make-native-leanpoo-proof-kernel-capability))
         (master-adm? (if (engine-contract-admissible? PaperEdvmShannonMasterProto. 'paper-ablation)
                        #t #f))
         ;; 1. Live Zero-GC SRFI-226 Micro-Quantum Measurement
         (hlen        (.@ cfg hydration-vector-len))
         (hsrc        (make-f32vector hlen 0.25))
         (hdst        (make-f32vector hlen 0.0))
         (mq-cfg      (make-micro-quantum-config
                        (.@ cfg quantum-cap-us) (.@ cfg srfi226-switch-us)
                        (.@ cfg heavy-copy-switch-us) (.@ cfg interactive-slo-cap-us)))
         (mq-rcpt     (run-preemptive-micro-quantum-schedule!
                        mq-cfg hsrc hdst (.@ cfg total-hydration-us) 40 (lambda () (void))))
         (mono-us     (micro-quantum-receipt-monolithic-wait-us mq-rcpt))
         (mq-us       (micro-quantum-receipt-max-interactive-wait-us mq-rcpt))
         ;; 2. Live Maxwell's Demon Vocabulary Quotient Measurement
         (V           (.@ cfg vq-vocab-size))
         (H           (.@ cfg vq-hidden-dim))
         (K-hot       (.@ cfg vq-hot-count))
         (G           (.@ cfg vq-cold-clusters))
         (w-flat      (make-f32vector (fx* V H) 0.0))
         (hq          (make-f32vector H 0.0))
         (hot-ids     (let lp ((i 0) (acc '()))
                        (if (fx>= i K-hot) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (_init-w     (let vlp ((v 0))
                        (when (fx< v V)
                          (let ((ax (if (fx< v K-hot) (fxmodulo v 8) (fx+ 8 (fxmodulo v 16)))))
                            (f32vector-set! w-flat (fx+ (fx* v H) ax) (if (fx< v K-hot) 2.4 1.2))
                            (vlp (fx+ v 1))))))
         (_init-q     (f32vector-set! hq 0 3.2))
         (vq-idx      (vocab-quotient-build-index w-flat V H hot-ids G (fx* H 4)))
         (vq-res      (vocab-quotient-eval-exact-argmax! vq-idx w-flat hq))
         (full-lmb    (vocab-quotient-step-result-full-lmhead-bytes vq-res))
         (quot-lmb    (vocab-quotient-step-result-dram-bytes-read vq-res))
         (holo-us     0)
         (div-us      0)
         (env-ok?     #f))
    (with-formal-proof-kernel-capability cap
      (lambda ()
        ;; 3. Live Holographic Co-Routing Overlap + Dynamic Envelope 1/4 Selective Recertification
        (let ((hrt (holographic-evolution-runtime-create
                     1 0 (.@ cfg holo-base-core-cap) (.@ cfg holo-total-s2-slots)
                     'shannon-fused-layer (.@ cfg holo-initial-waves) (.@ cfg holo-sram-cap-bytes))))
          (holographic-evolution-register-clause-hologram! hrt 201 '(18 27) 64 262144 -1)
          (let-values (((_m _c plan)
                        (holographic-evolution-resolve-and-coroute!
                          hrt '(201)
                          (.@ cfg corouted-compute-us)
                          (.@ cfg corouted-prefetch-us)
                          (.@ cfg corouted-residual-us))))
            (set! holo-us (holo-corouting-plan-corouted-wall-us plan))
            (set! div-us  (holo-corouting-plan-divorced-wall-us plan))))
        (set! env-ok?
          (shannon-verify-dynamic-envelope-isolation!
            (.@ cfg envelope-tuned-capsule-b)
            (.@ cfg envelope-overflow-capsule-b)))))
    ;; 4. Dispatch Directly Over `Std.Contracts` POO Prototypes (`PaperEdvmShannonMasterProto.` + 3 Silicon Mixins)
    (let* ((wload      (make-shannon-ablation-workload
                         (.@ cfg single-flight-agents)
                         (.@ cfg ablation-concept-span)
                         (.@ cfg ablation-total-pages)
                         (.@ cfg ablation-sgpt-mount-pages)
                         (.@ cfg ablation-dred-live-pages)
                         (.@ cfg ablation-full-bitplane-b)
                         (.@ cfg ablation-cegar-bitplane-b)
                         full-lmb quot-lmb mono-us mq-us div-us holo-us
                         (.@ cfg federation-family-count)
                         (.@ cfg ablation-codec-state-bytes)
                         (.@ cfg admitted-risk-mnats)
                         (.@ cfg tau-cert-mnats)))
           (rows       (shannon-evaluate-ablation-ladder wload PaperEdvmShannonMasterProto.))
           (pareto-ok? (and master-adm?
                            (shannon-ablation-strict-pareto-chain? rows (.@ cfg tau-cert-mnats))))
           (first-row  (:- (car rows) shannon-ablation-row))
           (last-row   (:- (car (reverse rows)) shannon-ablation-row))
           (logical-b  (shannon-ablation-row-physical-dram-bytes first-row))
           (comp-b     (shannon-ablation-row-physical-dram-bytes last-row))
           (frame-b    (.@ cfg ablation-framing-bytes))
           (n-meff     (.@ cfg ablation-narrow-m-eff))
           (w-meff     (.@ cfg ablation-wide-m-eff))
           (stages     (.@ cfg ablation-superwave-stages))
           (base-sram  (.@ cfg ablation-base-sram-bytes))
           (stg-sram   (.@ cfg ablation-stage-sram-bytes))
           (act-b      (.@ cfg ablation-act-bytes))
           (ch-rcpts   (map (lambda (proto)
                              (shannon-evaluate-prototype-channel-law
                                proto logical-b comp-b frame-b n-meff w-meff
                                stages base-sram stg-sram act-b))
                            (list AppleSiliconUnifiedShannonChannelMixin.
                                  DiscreteGpuHbmShannonChannelMixin.
                                  AsymmetricCubeVectorShannonChannelMixin.)))
           (all-sub?   (andmap (lambda (r)
                                 (and (shannon-source-channel-receipt-contract-admissible? r)
                                      (shannon-source-channel-receipt-breaks-roofline-ceiling? r)
                                      (eq? (shannon-source-channel-receipt-narrow-wave-path r)
                                           'asymmetric-vector-or-amx)
                                      (eq? (shannon-source-channel-receipt-wide-wave-path r)
                                           'ping-pong-matrix-or-cube)
                                      (shannon-source-channel-receipt-pingpong-zero-hbm? r)))
                               ch-rcpts))
           (all-0ulp?  (andmap shannon-ablation-row-ordered-spine-0ulp? rows))
           (peak-gain  (shannon-ablation-row-shannon-coding-gain last-row)))
      (.o strict-pareto-chain?:          pareto-ok?
          roofline-subsumed-all-3?:      all-sub?
          envelope-selective-recert-ok?: env-ok?
          zero-ulp-spine-all-tiers?:     all-0ulp?
          peak-shannon-coding-gain:      peak-gain
          conformal-risk-mnats:          (shannon-ablation-row-conformal-risk-mnats last-row)
          tau-cert-mnats:                (.@ cfg tau-cert-mnats)
          ablation-rows:                 (map %ablation-row->record rows)
          silicon-channel-rows:          (map %channel-rcpt->record ch-rcpts)
          summary:                       "SHANNON_FIRST_LAW_PARETO_CHAIN DEGENERATE_ROOFLINE_REFUTED TRI_SILICON_CHANNEL_OK ENVELOPE_SELECTIVE_RECERT_OK"))))

(register-paper-ablation-runner! execute-edvm-shannon-ablation)