;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime Slab Probe & Compatibility Facade for Pure Tier-1 `Std.Decoding`
;;; DFlash Governance (`runtime/epistemic-collapse/dflash-governance-policy.ss`).
;;;
;;; All pure hardware-blind governance laws live in
;;; `:tao3k/kontinuum/std/decoding/features/dflash/governance`.
;;; This runtime module retains ONLY the two live `pre-wired-expert-slab-driver`
;;; state probes (`%dflash-inram-strided?`, `%dflash-coal-ready?`).

(import (prefix-in :tao3k/kontinuum/std/decoding/features/dflash/governance dfg.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-program? gpu-program-has-moe?)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-coal-ready?
                 pre-wired-expert-slab-driver-surge-coal-ready?
                 pre-wired-expert-slab-driver-surge-dflash-fastpath?
                 pre-wired-expert-slab-driver-full-pyramid-live?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/calibrated-pruner-and-resident-dflash-policy
                 zpr-tau16-obs-valid?
                 zpr-wide-horizon-probe-admissible?
                 zpr-resident-coal-init-tau16-milli)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/acceptance-preserving-union-cap-policy
                 acp-sunk-cost-b2-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/pyramid-conserving-swap-policy
                 pcs-unbiased-tau16-observe-milli
                 pcs-compact-draft-frspec-k
                 pcs-topic-shift-cal-reset-required?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/entropy-backoff-sanctity-policy
                 ebc-calm-backoff-wakeup-admissible?
                 ebc-resident-backoff-emit-pause
                 ebc-resident-backoff-next
                 ebc-tap-prefill-pending-admissible?
                 ebc-calibrated-sunk-cost-b2-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/control-plane-safety-policy
                 dflash-cooldown-skip-increment-admissible?
                 dflash-shortlist-tau-prior-active?
                 slab-cert-kind-and-floor->rank))

(export
  dflash-effective-cal-scale
  dflash-fifo-pipeline-safe?
  dflash-async-ground-write-safe?
  dflash-pure-verify-wave-ms
  dflash-topk-splitk-count
  dflash-tree-node-cold-byte-admissible?
  dflash-warm-splitk-ctx
  dflash-warm-calibration-clean-ms
  dflash-clean-obs-update-admissible?
  dflash-clean-obs-next-ewma
  dflash-init-tau-b2
  dflash-init-tau-b4
  dflash-init-tau-b8
  dflash-init-tau-b16
  dflash-effective-cert-rank
  dflash-asymmetric-tau-lane
  dflash-unified-asymmetric-tau-lane
  dflash-effective-inram-zero-ulp-tau
  dflash-prefetch-reuse-admissible?
  dflash-decoupled-wide-draft-admissible?
  dflash-decoupled-draft-block-size
  dflash-decoupled-verify-cap
  dflash-commit-should-stash-b1?
  dflash-fused-ground-diffusion-admissible?
  dflash-tap-hamming-in-flight-action
  dflash-tap-hamming-sample-admissible?
  dflash-init-tau-for-cert
  dflash-init-tau-for-regime
  %dflash-inram-strided?
  %dflash-resident-zero-miss?
  %dflash-coal-ready?
  dflash-zpr-tau16-obs-valid?
  dflash-zpr-wide-horizon-probe-admissible?
  dflash-zpr-resident-coal-init-tau16-milli
  dflash-acp-sunk-cost-b2-admissible?
  dflash-pcs-unbiased-tau16-observe-milli
  dflash-pcs-compact-draft-frspec-k
  dflash-pcs-topic-shift-cal-reset-required?
  dflash-ebc-calm-backoff-wakeup-admissible?
  dflash-ebc-resident-backoff-emit-pause
  dflash-ebc-resident-backoff-next
  dflash-ebc-tap-prefill-pending-admissible?
  dflash-ebc-calibrated-sunk-cost-b2-admissible?
  dflash-cooldown-skip-increment-admissible?
  dflash-shortlist-tau-prior-active?
  slab-cert-kind-and-floor->rank
  dflash-frspec-head-size
  dflash-adaptive-frspec-k
  dflash-draft-frspec-k
  dflash-logits-buf-bytes
  dflash-effective-block-size
  dflash-initial-active-block-size
  dflash-horizon-realized-demand
  dflash-adaptive-diffusion-block-size
  dflash-super-wave-block-size
  dflash-bellman-horizon-block-size
  dflash-ucb-effective-tau16
  dflash-robust-tau-obs-ratio
  lmhead-shortlist-cert-admissible?
  dflash-shortlist-prewarm-admissible?
  %build-frspec-core-set
  dflash-plan-frspec-tail-pin!
  dflash-attn-regime-bucket
  dflash-tape-patch-safe?
  dflash-tap-scatter-b-imm-offset
  dflash-renewal-reward-ms-per-tok
  dflash-hw-tau-bucket
  dflash-stepped-tau-for-width
  dflash-inram-unprefetched-predraft-admissible?
  dflash-fused-prefetch-entropy-admissible?
  dflash-shannon-predraft-h-cap-mbits
  dflash-effective-predraft-tau-milli
  dflash-prefetch-h-cap-mbits
  dflash-prefetch-launch-admissible?
  dflash-roi-observe-admissible?
  dflash-horizon-saturated?
  dflash-next-horizon-sat-streak
  dflash-b1-t1-calibration-mode
  dflash-inram-eblk-next-state
  dflash-inram-eblk-backoff-next
  dflash-inram-eblk-pause-wakeup?
  dflash-bf16-ground-width-bucket
  dflash-bf16-ground-rows-per-tg
  dflash-bf16-v4-admissible?
  dflash-symmetric-roi-base-b1-ms
  dflash-async-stash-cap-flush-admissible?
  dflash-aux-preempt-admissible?
  dflash-tree-spine-capacity
  dflash-spine-preserving-max-forks
  dflash-inram-eblk-wakeup-h-cap
  dflash-inram-eblk-probation-wakeup?
  dflash-inram-eblk-probation-wakeup-state
  dflash-bf16-ground-max-chunk
  dflash-target-lmhead-shortlist-admissible?
  dflash-target-lmhead-batch-shortlist-admissible?
  dflash-oov-tail-repack-admissible?
  dflash-frspec-dynamic-head-size
  dflash-frspec-pack-slice-plan
  dflash-spine-tip-extension-admissible?
  dflash-fresh-turn-calibration-reset-required?
  dflash-kv-regime-contraction-detected?
  dflash-kv-regime-tau-damp
  dflash-effective-post-chunk-window
  dflash-frspec-async-plan-admissible?
  focal-facts-async-defer-admissible?
  dflash-moe-pure-b1-admissible?
  dflash-b1-pre-drain-required?
  dflash-chunk-stale-rollback-required?
  dflash-prefill-sync-rollback-required?
  dflash-turn-horizon-preserved-block-size
  dflash-warm-prime-block-sizes
  dflash-splitk-linear-splits
  dflash-dual-qknorm-admissible?
  dflash-ground-layer-kv-slice-bytes
  dflash-ground-layer-kv-offset
  dflash-ground-layer-sk-slice-offset)

;; Runtime live residency probes (require `pre-wired-expert-slab-driver` or dense `gpu-program`).
;; Dense models (`gpu-program?` with `has-moe? = #f`) are fully resident in RAM with zero
;; Over-RAM SSD expert-slab paging and therefore share the In-RAM DFlash residency path.
(def (%dflash-resident-zero-miss? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (cond
      ((pre-wired-expert-slab-driver? pdrv)
       (and (pre-wired-expert-slab-driver-full-pyramid-live? pdrv) #t))
      ((and (gpu-program? prog) (not (gpu-program-has-moe? prog)))
       #t)
      (else #f))))

(def (%dflash-inram-strided? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (cond
      ((pre-wired-expert-slab-driver? pdrv)
       (and (or (pre-wired-expert-slab-driver-inram-strided? pdrv)
                (pre-wired-expert-slab-driver-full-pyramid-live? pdrv)
                (pre-wired-expert-slab-driver-surge-dflash-fastpath? pdrv))
            #t))
      ((and (gpu-program? prog) (not (gpu-program-has-moe? prog)))
       #t)
      (else #f))))

(def dflash-zpr-tau16-obs-valid?              zpr-tau16-obs-valid?)
(def dflash-zpr-wide-horizon-probe-admissible? zpr-wide-horizon-probe-admissible?)
(def dflash-zpr-resident-coal-init-tau16-milli zpr-resident-coal-init-tau16-milli)
(def dflash-acp-sunk-cost-b2-admissible?      acp-sunk-cost-b2-admissible?)
(def dflash-pcs-unbiased-tau16-observe-milli  pcs-unbiased-tau16-observe-milli)
(def dflash-pcs-compact-draft-frspec-k        pcs-compact-draft-frspec-k)
(def dflash-pcs-topic-shift-cal-reset-required? pcs-topic-shift-cal-reset-required?)
(def dflash-ebc-calm-backoff-wakeup-admissible? ebc-calm-backoff-wakeup-admissible?)
(def dflash-ebc-resident-backoff-emit-pause   ebc-resident-backoff-emit-pause)
(def dflash-ebc-resident-backoff-next         ebc-resident-backoff-next)
(def dflash-ebc-tap-prefill-pending-admissible? ebc-tap-prefill-pending-admissible?)
(def dflash-ebc-calibrated-sunk-cost-b2-admissible? ebc-calibrated-sunk-cost-b2-admissible?)

(def (%dflash-coal-ready? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and (pre-wired-expert-slab-driver? pdrv)
         (or (pre-wired-expert-slab-driver-coal-ready? pdrv)
             (and (pre-wired-expert-slab-driver-surge-dflash-fastpath? pdrv)
                  (pre-wired-expert-slab-driver-surge-coal-ready? pdrv)))
         #t)))

;; Thin compatibility facades delegating 1-to-1 to Tier-1 `Std.Decoding` governance SSOT.
(def dflash-effective-cal-scale                   dfg.effective-cal-scale)
(def dflash-fifo-pipeline-safe?                   dfg.fifo-pipeline-safe?)
(def dflash-async-ground-write-safe?              dfg.async-ground-write-safe?)
(def dflash-pure-verify-wave-ms                   dfg.pure-verify-wave-ms)
(def dflash-topk-splitk-count                     dfg.topk-splitk-count)
(def dflash-tree-node-cold-byte-admissible?       dfg.tree-node-cold-byte-admissible?)
(def dflash-warm-splitk-ctx                       dfg.warm-splitk-ctx)
(def dflash-warm-calibration-clean-ms             dfg.warm-calibration-clean-ms)
(def dflash-clean-obs-update-admissible?          dfg.clean-obs-update-admissible?)
(def dflash-clean-obs-next-ewma                   dfg.clean-obs-next-ewma)
(def dflash-init-tau-b2                           dfg.init-tau-b2)
(def dflash-init-tau-b4                           dfg.init-tau-b4)
(def dflash-init-tau-b8                           dfg.init-tau-b8)
(def dflash-init-tau-b16                          dfg.init-tau-b16)
(def dflash-effective-cert-rank                   dfg.effective-cert-rank)
(def dflash-asymmetric-tau-lane                   dfg.asymmetric-tau-lane)
(def dflash-unified-asymmetric-tau-lane           dfg.unified-asymmetric-tau-lane)
(def dflash-effective-inram-zero-ulp-tau          dfg.effective-inram-zero-ulp-tau)
(def dflash-prefetch-reuse-admissible?            dfg.prefetch-reuse-admissible?)
(def dflash-decoupled-wide-draft-admissible?      dfg.decoupled-wide-draft-admissible?)
(def dflash-decoupled-draft-block-size            dfg.decoupled-draft-block-size)
(def dflash-decoupled-verify-cap                  dfg.decoupled-verify-cap)
(def dflash-commit-should-stash-b1?               dfg.commit-should-stash-b1?)
(def dflash-fused-ground-diffusion-admissible?    dfg.fused-ground-diffusion-admissible?)
(def dflash-tap-hamming-in-flight-action          dfg.tap-hamming-in-flight-action)
(def dflash-tap-hamming-sample-admissible?        dfg.tap-hamming-sample-admissible?)
(def dflash-init-tau-for-cert                     dfg.init-tau-for-cert)
(def dflash-init-tau-for-regime                   dfg.init-tau-for-regime)
(def dflash-frspec-head-size                      dfg.frspec-head-size)
(def dflash-adaptive-frspec-k                     dfg.adaptive-frspec-k)
(def dflash-draft-frspec-k                        dfg.draft-frspec-k)
(def dflash-logits-buf-bytes                      dfg.logits-buf-bytes)
(def dflash-effective-block-size                  dfg.effective-block-size)
(def dflash-initial-active-block-size             dfg.initial-active-block-size)
(def dflash-horizon-realized-demand               dfg.horizon-realized-demand)
(def dflash-adaptive-diffusion-block-size         dfg.adaptive-diffusion-block-size)
(def dflash-super-wave-block-size                 dfg.super-wave-block-size)
(def dflash-bellman-horizon-block-size            dfg.bellman-horizon-block-size)
(def dflash-ucb-effective-tau16                   dfg.ucb-effective-tau16)
(def dflash-robust-tau-obs-ratio                  dfg.robust-tau-obs-ratio)
(def lmhead-shortlist-cert-admissible?            dfg.lmhead-shortlist-cert-admissible?)
(def dflash-shortlist-prewarm-admissible?         dfg.shortlist-prewarm-admissible?)
(def %build-frspec-core-set                       dfg.build-frspec-core-set)
(def dflash-plan-frspec-tail-pin!                 dfg.plan-frspec-tail-pin!)
(def dflash-attn-regime-bucket                    dfg.attn-regime-bucket)
(def dflash-tape-patch-safe?                      dfg.tape-patch-safe?)
(def dflash-tap-scatter-b-imm-offset              dfg.tap-scatter-b-imm-offset)
(def dflash-renewal-reward-ms-per-tok             dfg.renewal-reward-ms-per-tok)
(def dflash-hw-tau-bucket                         dfg.hw-tau-bucket)
(def dflash-stepped-tau-for-width                 dfg.stepped-tau-for-width)
(def dflash-inram-unprefetched-predraft-admissible? dfg.inram-unprefetched-predraft-admissible?)
(def dflash-fused-prefetch-entropy-admissible?    dfg.fused-prefetch-entropy-admissible?)
(def dflash-shannon-predraft-h-cap-mbits          dfg.shannon-predraft-h-cap-mbits)
(def dflash-effective-predraft-tau-milli          dfg.effective-predraft-tau-milli)
(def dflash-prefetch-h-cap-mbits                  dfg.prefetch-h-cap-mbits)
(def dflash-prefetch-launch-admissible?           dfg.prefetch-launch-admissible?)
(def dflash-roi-observe-admissible?               dfg.roi-observe-admissible?)
(def dflash-horizon-saturated?                    dfg.horizon-saturated?)
(def dflash-next-horizon-sat-streak               dfg.next-horizon-sat-streak)
(def dflash-b1-t1-calibration-mode                dfg.b1-t1-calibration-mode)
(def dflash-inram-eblk-next-state                 dfg.inram-eblk-next-state)
(def dflash-inram-eblk-backoff-next               dfg.inram-eblk-backoff-next)
(def dflash-inram-eblk-pause-wakeup?              dfg.inram-eblk-pause-wakeup?)
(def dflash-bf16-ground-width-bucket              dfg.bf16-ground-width-bucket)
(def dflash-bf16-ground-rows-per-tg               dfg.bf16-ground-rows-per-tg)
(def dflash-bf16-v4-admissible?                   dfg.bf16-v4-admissible?)
(def dflash-symmetric-roi-base-b1-ms              dfg.symmetric-roi-base-b1-ms)
(def dflash-async-stash-cap-flush-admissible?     dfg.async-stash-cap-flush-admissible?)
(def dflash-aux-preempt-admissible?               dfg.aux-preempt-admissible?)
(def dflash-tree-spine-capacity                   dfg.tree-spine-capacity)
(def dflash-spine-preserving-max-forks            dfg.spine-preserving-max-forks)
(def dflash-inram-eblk-wakeup-h-cap               dfg.inram-eblk-wakeup-h-cap)
(def dflash-inram-eblk-probation-wakeup?          dfg.inram-eblk-probation-wakeup?)
(def dflash-inram-eblk-probation-wakeup-state     dfg.inram-eblk-probation-wakeup-state)
(def dflash-bf16-ground-max-chunk                 dfg.bf16-ground-max-chunk)
(def dflash-target-lmhead-shortlist-admissible?   dfg.target-lmhead-shortlist-admissible?)
(def dflash-target-lmhead-batch-shortlist-admissible? dfg.target-lmhead-batch-shortlist-admissible?)
(def dflash-oov-tail-repack-admissible?           dfg.oov-tail-repack-admissible?)
(def dflash-frspec-dynamic-head-size              dfg.frspec-dynamic-head-size)
(def dflash-frspec-pack-slice-plan                dfg.frspec-pack-slice-plan)
(def dflash-spine-tip-extension-admissible?       dfg.spine-tip-extension-admissible?)
(def dflash-fresh-turn-calibration-reset-required? dfg.fresh-turn-calibration-reset-required?)
(def dflash-kv-regime-contraction-detected?       dfg.kv-regime-contraction-detected?)
(def dflash-kv-regime-tau-damp                    dfg.kv-regime-tau-damp)
(def dflash-effective-post-chunk-window           dfg.effective-post-chunk-window)
(def dflash-frspec-async-plan-admissible?         dfg.frspec-async-plan-admissible?)
(def focal-facts-async-defer-admissible?          dfg.focal-facts-async-defer-admissible?)
(def dflash-moe-pure-b1-admissible?               dfg.moe-pure-b1-admissible?)
(def dflash-b1-pre-drain-required?                dfg.b1-pre-drain-required?)
(def dflash-chunk-stale-rollback-required?        dfg.chunk-stale-rollback-required?)
(def dflash-prefill-sync-rollback-required?       dfg.prefill-sync-rollback-required?)
(def dflash-turn-horizon-preserved-block-size     dfg.turn-horizon-preserved-block-size)
(def dflash-warm-prime-block-sizes                dfg.warm-prime-block-sizes)
(def dflash-splitk-linear-splits                  dfg.splitk-linear-splits)
(def dflash-dual-qknorm-admissible?               dfg.dual-qknorm-admissible?)
(def dflash-ground-layer-kv-slice-bytes           dfg.ground-layer-kv-slice-bytes)
(def dflash-ground-layer-kv-offset                dfg.ground-layer-kv-offset)
(def dflash-ground-layer-sk-slice-offset          dfg.ground-layer-sk-slice-offset)
