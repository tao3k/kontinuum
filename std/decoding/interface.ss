;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Std.Decoding`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss"
        "objects.ss"
        "rules.ss"
        (prefix-in "funcs.ss" fn.)
        (prefix-in "objects.ss" impl.)
        (prefix-in "features/concept-quotient/objects.ss" cq.)
        (prefix-in "features/latent-bellman/objects.ss" lb.))

(export Decoding
        (import: "types.ss")
        (import: "objects.ss"))

(.def Decoding
  identity: 'decoding
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.exact-decoding
          kontinuum.cap.shannon-bpat
          kontinuum.assurance.lossless-0ulp)
  core:
  (.o admissions: (.o)
      scope-contract: StdDecodingScopeType
      exports:
      (.o decoding-spec-valid?:    decoding-algorithm-spec-valid?
          decoding-ratio-bps:      impl.decoding-ratio-bps
          decoding-step-4-to-8?:   impl.decoding-quantum-step-4-to-8-admitted?
          unbiased-b2-cal-q16:     impl.unbiased-b2-cal-q16
          adaptive-quantum-bps:    impl.adaptive-quantum-ratio-bps
          quantum-fill-width:      impl.quantum-fill-width
          prefetch-h-cap-mbits:    impl.prefetch-h-cap-mbits
          prefetch-launch-admit?:  impl.prefetch-launch-admissible?
          roi-observe-admit?:      impl.roi-observe-admissible?
          adaptive-union-cap-pct:  impl.adaptive-union-cap-pct
          mi-union-cap-pct:        impl.mi-preserving-union-cap-pct
          horizon-saturated?:      impl.horizon-saturated?
          next-horizon-sat-streak: impl.next-horizon-sat-streak
          cert-relax-dwell:        impl.cert-relax-dwell-threshold
          cert-relax-h-admit?:     impl.cert-relax-h-admissible?
          b1-t1-cal-mode:          impl.b1-t1-calibration-mode
          inram-coal-init-tau:     impl.inram-coal-init-tau-milli
          precommit-entropy-sync?: impl.precommit-entropy-sync-dispatch
          postwave-entropy-poll?:  impl.postwave-entropy-poll-required?
          silicon-h-ewma-mbits:    impl.silicon-entropy-ewma-next-mbits
          robust-t1-obs-us:        impl.robust-t1-obs-us
          next-t1-us-ewma:         impl.next-t1-us-ewma
          bf16-width-bucket:       impl.bf16-ground-width-bucket
          bf16-rows-per-tg:        impl.bf16-ground-rows-per-tg
          bf16-v4-admissible?:     impl.bf16-v4-admissible?
          symmetric-roi-base-b1:   impl.symmetric-roi-base-b1-us
          async-stash-cap-admit?:  impl.async-stash-cap-flush-admissible?
          inram-eblk-backoff-next: impl.inram-eblk-backoff-next
          aux-preempt-dflash?:     impl.aux-preempt-dflash-admissible?
          tree-spine-capacity:     impl.tree-spine-capacity
          spine-max-forks:         impl.spine-preserving-max-forks
          eblk-wakeup-h-cap:       impl.inram-eblk-wakeup-h-cap
          eblk-probation-wakeup?:  impl.inram-eblk-probation-wakeup?
          eblk-probation-state:    impl.inram-eblk-probation-wakeup-state
          bf16-ground-max-chunk:   impl.bf16-ground-max-chunk
          target-sl-cov?:          impl.target-lmhead-shortlist-coverage-admissible?
          frspec-adaptive-k-v2:    impl.frspec-adaptive-k-v2
          oov-tail-repack-ok?:     impl.oov-tail-repack-admissible?
          frspec-dyn-head:         impl.frspec-dynamic-head-size
          spine-tip-ext-ok?:       impl.spine-tip-extension-admissible?
          spine-tip-ext-nodes:     impl.spine-tip-extended-nodes
          spine-tip-parent-idx:    impl.spine-tip-parent-index
          fresh-cal-reset?:        impl.fresh-turn-calibration-reset-required?
          kv-contraction?:         impl.kv-regime-contraction-detected?
          kv-tau-damp-milli:       impl.kv-regime-tau-damp-milli
          pruner-uma-admissible?:  impl.exact-bitplane-pruner-uma-admissible?
          eagle-adaptive-width:    impl.eagle-adaptive-tree-width
          bpat-renewal-admits?:    impl.bpat-renewal-reward-admits?
          jacobi-window-width:     impl.jacobi-adaptive-window-width
          multi-drafter-arbitrate:     impl.multi-drafter-wave-arbitrate
          multi-drafter-explain:       impl.multi-drafter-wave-arbitrate/explain
          multi-drafter-ast-arbitrate: impl.multi-drafter-ast-wave-arbitrate
          multi-drafter-ast-explain:   impl.multi-drafter-ast-wave-arbitrate/explain
          ast-preempt-min-len:         impl.ast-symbol-preempt-min-len
          ast-extension-budget:        impl.ast-cross-drafter-extension-budget
          ast-multihop-budget:         impl.ast-multihop-chain-budget
          ast-graft-admissible?:       impl.ast-cross-drafter-graft-admissible?
          ast-indent-admissible?:      impl.ast-indent-continuation-admissible?
          ast-rescue-admissible?:      impl.ast-dflash-unavailable-rescue-admissible?
          ast-rescue-effective-width:  impl.ast-rescue-effective-width
          tile-cliff-crossing-ok?:     impl.tile-cliff-crossing-admissible?
          tile-cliff-verify-cap:       impl.tile-cliff-verify-cap
          aux-verify-width-cliff-cap:  impl.aux-verify-width-cliff-cap
          aux-preempt-prefetch-aware?: impl.aux-preempt-prefetch-aware?
          aux-preempt-ctx-match?:      impl.aux-preempt-context-match-admissible?
          trace-jit-preempt-df?:       impl.trace-jit-preempt-dflash-admissible?
          core-calibrated-m8-fill:     impl.core-calibrated-m8-fill-width
          core-calibrated-obs-count:   impl.core-calibrated-obs-count
          super-wave-verify-cap:       impl.super-wave-verify-cap
          deep-verbatim-superwave?:    impl.deep-verbatim-superwave-admissible?
          deep-verbatim-r-bps:         impl.deep-verbatim-effective-r-bps
          dead-token-horizon-cap:      impl.dead-token-horizon-cap
          streaming-ast-proto:         impl.StreamingAstDecodingProto.
          concept-quotient-proto:      cq.ConceptQuotientDecodingProto.
          concept-span-skip-admit?:    cq.concept-span-skip-admissible?
          vq-shortlist-size:           cq.vocab-quotient-shortlist-size
          maxwell-hot-admit?:          cq.maxwell-demon-hot-admissible?
          latent-bellman-proto:        lb.LatentBellmanDecodingProto.
          bellman-latent-admit?:       lb.bellman-latent-step-admissible?
          two-sided-spine-admit?:      lb.two-sided-depth-spine-admissible?
          dflash-delta-fault-req?:     lb.dflash-midstep-delta-fault-required?
          latent-horizon-cap:          lb.latent-bellman-horizon-cap
          rule-packs:                  (list impl.BpatGovernorRulePack.
                                             impl.DflashRulePack.
                                             impl.Eagle3RulePack.
                                             impl.Eagle4RulePack.
                                             impl.JacobiRulePack.
                                             impl.StreamingAstRulePack.
                                             cq.ConceptQuotientRulePack.
                                             lb.LatentBellmanRulePack.)
          evaluators:              (.o fast:     DirectFastEvaluator.
                                       contract: DualLayerContractEvaluator.
                                       explain:  ExplainTraceEvaluator.
                                       audit:    FormalAuditEvaluator.)
          funcs:                   (.o clamp-fx:                     fn.clamp-fx
                                       clamp-fl:                     fn.clamp-fl
                                       lerp-antitone-fx:             fn.lerp-antitone-fx
                                       lerp-monotone-fx:             fn.lerp-monotone-fx
                                       ewma-step-fx:                 fn.ewma-step-fx
                                       ceil-div-fx:                  fn.ceil-div-fx
                                       ratio-bps-fx:                 fn.ratio-bps-fx
                                       renewal-reward-dominates?:    fn.renewal-reward-dominates?
                                       bucket-ceil-pow2-fx:          fn.bucket-ceil-pow2-fx
                                       band-select-3:                fn.band-select-3
                                       pipe-vals:                    fn.pipe-vals
                                       compose-fns:                  fn.compose-fns
                                       gate-all:                     fn.gate-all
                                       gate-any:                     fn.gate-any
                                       gate-not:                     fn.gate-not
                                       fold-budget:                  fn.fold-budget
                                       feature-pack:                 fn.feature-pack
                                       feature-tunable-schema:       fn.feature-tunable-schema
                                       feature-law:                  fn.feature-law
                                       feature-gate:                 fn.feature-gate
                                       feature-arbiter:              fn.feature-arbiter
                                       apply-feature-law:            fn.apply-feature-law
                                       eval-feature-gate:            fn.eval-feature-gate
                                       eval-feature-arbiter:         fn.eval-feature-arbiter
                                       compose-feature-graph:           fn.compose-feature-graph
                                       project-feature-graph-config:    fn.project-feature-graph-config
                                       project-feature-graph-overrides: fn.project-feature-graph-overrides)
          canonical-specs:         impl.canonical-std-decoding-specs))
  features: '(bpat-governor
              dflash
              eagle3
              eagle4
              jacobi
              concept-quotient))
