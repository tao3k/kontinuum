;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard Kontinuum Scope Module Facade for `runtime/epistemic-attention/`
;;; (`ADR-0097` Epistemic Next-Gen Attention, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "information-certificate.ss" ic.)
        (prefix-in "objects.ss" impl.)
        (prefix-in "sgpt-cegar-actuator.ss" act.)
        (prefix-in "six-law-routing.ss" slr.))

(export EpistemicAttention)

(.def EpistemicAttention
  identity: 'epistemic-attention
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.epistemic-attention
          kontinuum.cap.super-warp-attention
          kontinuum.cap.chunked-wy-gdn)
  core:
  (.o admissions: (.o)
      scope-contract: EpistemicAttentionScopeType
      exports:
      (.o make-super32-attention-spec: impl.make-super32-attention-spec
          make-chunked-gdn-spec: impl.make-chunked-gdn-spec
          make-batched-gdn-spec: impl.make-batched-gdn-spec
          plan-head-role-split: impl.plan-head-role-split
          evaluate-epistemic-epilogue: impl.evaluate-epistemic-epilogue
          intensional-token-visible?: impl.intensional-token-visible?
          hot-tail-exfold-eligible?: impl.hot-tail-exfold-eligible?
          compute-wave-epistemic-surprisal-bps: impl.compute-wave-epistemic-surprisal-bps
          compute-spectral-replay-horizon: impl.compute-spectral-replay-horizon
          six-law-routed-blocklist-admit?: slr.six-law-routed-blocklist-admit?
          six-law-plan-attention-dispatch: slr.six-law-plan-attention-dispatch
          cert-admit-anchor-first-super32?: ic.cert-admit-anchor-first-super32?
          cert-effective-super32-cutoff: ic.cert-effective-super32-cutoff
          make-super32-attention-stage: impl.make-super32-attention-stage
          make-chunked-gdn-stage: impl.make-chunked-gdn-stage
          bind-edvm-epistemic-session!: act.bind-edvm-epistemic-session!
          dispatch-live-edvm-attention-spec!: act.dispatch-live-edvm-attention-spec!
          prototypes: (.o base-layer: impl.SequenceMixingLayer.
                          super32-attn: impl.SuperWarpSparseAttention.
                          anchor-first-super32: impl.AnchorFirstSuperWarpAttention.
                          head-role-split: impl.HeadRoleSplitPolicy.
                          epistemic-epilogue: impl.EpistemicEpilogueChannel.
                          intensional-predicate: impl.IntensionalPredicateAttention.
                          chunked-wy-gdn: impl.ChunkedWyGdnRecurrence.
                          spectral-gdn: impl.SpectralChunkedGdnRecurrence.
                          actuator-port: impl.EpistemicAttentionActuatorPort.
                          live-edvm-actuator: act.LiveEdvmEpistemicAttentionActuator.
                          boundary-contract: impl.EpistemicAttentionBoundaryContract.
                          six-law-attention: slr.SixLawAttentionPolicy.
                          information-certificate: ic.InformationCertificate.
                          zero-ulp-exact-cert: ic.ZeroUlpExactCert.
                          argmax-invariant-cert: ic.ArgmaxInvariantCert.
                          bounded-kl-cert: ic.BoundedKlCert.
                          canonical-quotient-cert: ic.CanonicalQuotientCert.)
          contracts: (.o sequence-mixing-layer: impl.SequenceMixingLayerContract
                         dispatch-spec: impl.EpistemicAttnDispatchSpecType
                         six-law-dispatch-plan: slr.SixLawAttentionDispatchPlanType
                         information-certificate: ic.InformationCertificateType)))
  features: (.o))
