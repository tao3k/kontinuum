;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Semantic POO Policy for Online Self-Measured Residual-
;;; Convergence Epistemic Depth-Skip (Closed-Loop Anti-Drift Streak) & Unified
;;; Compact-Activation Zero-Dead-Write FFN Pipeline (`REQ-EMMU-76..77`,
;;; `runtime/oopp-prefill/convergence-skip-compact-act.ss`).
;;;
;;; Strictly platform-agnostic & zero closed-cardinality naming:
;;;   - Completely decoupled from low-level native bridges and serving layers.
;;;   - Parameterized POO prototype slots (zero hardcoded tuning suffixes).

(import :clan/poo/object)

(export ConvergenceDepthSkipPolicy.
        CompactActivationPipePolicy.
        plan-convergence-skip-compact-act)

(.def ConvergenceDepthSkipPolicy.
  max-tau-bps: 5000
  max-streak-ceiling: 3
  min-warmup-layers: 1
  .policy-valid?:
    (lambda (pol conv-tau-bps max-skip-streak audit-exact?)
      (and (>= conv-tau-bps 0) (<= conv-tau-bps (.@ pol max-tau-bps))
           (or (not audit-exact?) (= conv-tau-bps 0))
           (or (= conv-tau-bps 0)
               (and (>= max-skip-streak 1)
                    (<= max-skip-streak (.@ pol max-streak-ceiling))
                    (>= (.@ pol min-warmup-layers) 1)))))
  .admit-skip?:
    (lambda (pol layer-idx is-spine? ratio-bps cur-streak conv-tau-bps max-skip-streak audit-exact?)
      (and (.call ConvergenceDepthSkipPolicy. .policy-valid? pol conv-tau-bps max-skip-streak audit-exact?)
           (not audit-exact?)
           (> conv-tau-bps 0)
           (>= layer-idx (.@ pol min-warmup-layers))
           (not is-spine?)
           (< cur-streak max-skip-streak)
           (< ratio-bps conv-tau-bps)))
  .next-streak:
    (lambda (cur-streak skipped? max-skip-streak)
      (if (and skipped? (> max-skip-streak 0))
          (if (< cur-streak max-skip-streak) (+ cur-streak 1) max-skip-streak)
          0)))

(.def CompactActivationPipePolicy.
  half-core-sram-cap: 16384
  reduce-sram-bytes: 256
  wide-elem-bytes: 4
  compact-elem-bytes: 2
  .pipe-valid?:
    (lambda (pol batch-tokens hidden-dim all-consumers-compact? emit-wide-xnorm?)
      (and (> batch-tokens 0) (<= batch-tokens 8192)
           (>= hidden-dim 64) (= (modulo hidden-dim 64) 0)
           (or emit-wide-xnorm? all-consumers-compact?)
           (<= (.@ pol reduce-sram-bytes) (.@ pol half-core-sram-cap))))
  .saved-bytes-per-layer:
    (lambda (pol batch-tokens hidden-dim emit-wide-xnorm?)
      (if emit-wide-xnorm? 0 (* batch-tokens hidden-dim (.@ pol wide-elem-bytes)))))

(def (plan-convergence-skip-compact-act (batch-tokens : :fixnum)
                                        (hidden-dim : :fixnum)
                                        (conv-tau-bps : :fixnum)
                                        (streak-limit : :fixnum)
                                        (audit-exact? : :boolean)
                                        (all-consumers-compact? : :boolean)
                                        (skip-pol ConvergenceDepthSkipPolicy.)
                                        (pipe-pol CompactActivationPipePolicy.))
  (let* ((eff-tau (if audit-exact? 0 conv-tau-bps))
         (skip-ok? (.call ConvergenceDepthSkipPolicy. .policy-valid?
                          skip-pol eff-tau streak-limit audit-exact?))
         (emit-wide? (not all-consumers-compact?))
         (pipe-ok? (.call CompactActivationPipePolicy. .pipe-valid?
                          pipe-pol batch-tokens hidden-dim all-consumers-compact? emit-wide?)))
    (unless (and skip-ok? pipe-ok?)
      (error "plan-convergence-skip-compact-act: contract violation"))
    (.o convergence-skip-enabled?: (> eff-tau 0)
        effective-conv-tau-bps: eff-tau
        max-skip-streak: streak-limit
        min-warmup-layers: (.@ skip-pol min-warmup-layers)
        compact-act-only?: (not emit-wide?)
        fused-conv-telemetry?: #t
        saved-write-bytes-per-layer:
          (.call CompactActivationPipePolicy. .saved-bytes-per-layer
                 pipe-pol batch-tokens hidden-dim emit-wide?)
        reduce-sram-bytes: (.@ pipe-pol reduce-sram-bytes))))
