;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: Zero-Extra-Wave, Zero-Kernel-Fork Wavefront Stability Bridge
;;; (`reasoning/causal-stability/features/wavefront-stability/objects.ss`).
;;;
;;; Integrates all 5 `ADS-1..ADS-8` feature capabilities behind thin port callbacks:
;;;   - Single-pass observer inputs (`extraForwardWaves == 0`, `cpuLayerSyncs == 0`)
;;;   - Atomic dual KV+GDN rollback port (`EmmuKvGdnPrefixChain.`) iff `committedEgress <= t0`
;;;   - Forward-only block-mask port (`SixLawRoutedAttentionBank.`) iff `t0 < committedEgress`
;;;     (strictly `headKernelForks == 0`)
;;;   - `ADS-5b` zero-wave delimiter-stack closure trailer on Tier-B stops
;;;   - `ADS-7a/7b` anti-loop speculative draft veto & `B > 1` partial-wave causal truncation
;;;   - `ADS-8` fail-closed atomic runtime budget hot-reload.

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/reasoning/causal-stability/types
        :tao3k/kontinuum/reasoning/causal-stability/features/budget-envelope/objects
        :tao3k/kontinuum/reasoning/causal-stability/features/phase-governor/objects
        :tao3k/kontinuum/reasoning/causal-stability/features/speculative-loop-veto/objects)

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out stability-wavefront-bridge)
  create-stability-wavefront-bridge
  stability-bridge-reset!
  stability-bridge-reload-budget!
  stability-bridge-sync-config-desc!
  stability-bridge-advance-egress!
  stability-bridge-step-wave!
  stability-bridge-commit-partial-wave!
  stability-bridge-stats
  DynamicalStabilityWavefrontBridge.
  WavefrontBridgeExports
  EnableWavefrontBridge)

(defstruct stability-wavefront-bridge
  ((budget               : dynamic-stability-budget)
   (state                : stability-governor-state)
   (ring                 : centered-spectral-ring)
   (rollback-port!       : :t)       ;; #f or (lambda (t0) ...)
   (span-mask-port!      : :t)       ;; #f or (lambda (cursor-pos) ...)
   (waves-observed       : :fixnum)
   (rollbacks-count      : :fixnum)
   (span-masks-count     : :fixnum)
   (vetoed-drafts-count  : :fixnum)
   (config-rejects-count : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#stability-wavefront-bridge)

(def (create-stability-wavefront-bridge
       budget:          (budget (proto->dynamic-stability-budget DynamicStabilityBudget.))
       initial-cursor:  (initial-cursor 0)
       rollback-port!:  (rollback-port! #f)
       span-mask-port!: (span-mask-port! #f)) => stability-wavefront-bridge
  (let* ((valid-b (validate-dynamic-stability-budget! budget))
         (st      (make-initial-governor-state valid-b initial-cursor))
         (ring    (create-centered-spectral-ring (dynamic-stability-budget-rolling-tail-window valid-b))))
    (make-stability-wavefront-bridge
      valid-b st ring
      (and (procedure? rollback-port!) rollback-port!)
      (and (procedure? span-mask-port!) span-mask-port!)
      0 0 0 0 0)))

(def (stability-bridge-reset!
       (br : stability-wavefront-bridge)
       (initial-cursor : :fixnum := 0)) => stability-wavefront-bridge
  (set! br.state (make-initial-governor-state br.budget initial-cursor))
  (centered-spectral-ring-reset! br.ring)
  (set! br.waves-observed 0)
  (set! br.rollbacks-count 0)
  (set! br.span-masks-count 0)
  (set! br.vetoed-drafts-count 0)
  br)

;; Fail-closed atomic runtime budget hot-reload (`ADS-8`, `RED-NEG-ADS-15`).
;; Returns `#t` iff `proposed-budget` satisfied all safety inequalities and was applied.
(def (stability-bridge-reload-budget!
       (br : stability-wavefront-bridge)
       proposed-budget) => :boolean
  (let ((cand (config-desc->dynamic-stability-budget proposed-budget)))
    (let-values (((next-b applied?) (apply-dynamic-stability-budget br.budget cand)))
      (if applied?
        (begin
          (set! br.budget next-b)
          (let ((win (dynamic-stability-budget-rolling-tail-window next-b)))
            (when (not (fx= (centered-spectral-ring-capacity br.ring) win))
              (set! br.ring (create-centered-spectral-ring win))))
          #t)
        (begin
          (set! br.config-rejects-count (fx+ br.config-rejects-count 1))
          #f)))))

;; Sync a `Profiles.Config` `dynamical-stability-desc` (or prototype) into `br` fail-closed.
(def (stability-bridge-sync-config-desc!
       (br : stability-wavefront-bridge)
       desc) => :boolean
  (stability-bridge-reload-budget! br desc))

(def (stability-bridge-advance-egress!
       (br : stability-wavefront-bridge)
       (new-egress : :fixnum)) => :fixnum
  (let ((ns (governor-advance-egress br.state new-egress)))
    (set! br.state ns)
    (stability-governor-state-committed-egress ns)))

;; Executes one single-pass (`extraForwardWaves = 0`, `cpuLayerSyncs = 0`, `headKernelForks = 0`)
;; governance step, routing excisions strictly by causal egress safety (`ADS-4`), synthesizing
;; deterministic structural closure trailers on Tier-B stops (`ADS-5b`), and applying the
;; anti-loop speculative draft veto (`ADS-7a`).
(def (stability-bridge-step-wave!
       (br : stability-wavefront-bridge)
       (ev : stability-step-evidence)
       d-obs:                (d-obs -1)
       open-delim-stack:     (open-delim-stack '())
       periodic-draft-span?: (periodic-draft-span? #f)
       raw-draft-len:        (raw-draft-len 0)) => stability-wave-receipt
  (let* ((b      br.budget)
         (cur-st br.state))
    (let-values (((next-st regime t0) (step-stability-governor b cur-st ev d-obs)))
      (using (next-st :- stability-governor-state)
        (set! br.state next-st)
        (set! br.waves-observed (fx+ br.waves-observed 1))
        (case regime
          ((rollback-excise-and-ban)
           (set! br.rollbacks-count (fx+ br.rollbacks-count 1))
           (when (procedure? br.rollback-port!)
             ((:- br.rollback-port! :procedure) t0)))
          ((forward-span-mask-and-ban)
           (set! br.span-masks-count (fx+ br.span-masks-count 1))
           (when (procedure? br.span-mask-port!)
             ((:- br.span-mask-port! :procedure) next-st.cursor-pos)))
          (else (void)))
        (let* ((trailer (if (eq? regime 'clean-stop-with-closure)
                          (synthesize-structural-closure-trailer open-delim-stack)
                          ""))
               (veto?   (or periodic-draft-span?
                            (not (eq? regime 'healthy-zero-ulp-continue))))
               (admit-d (admitted-speculative-draft-len veto? raw-draft-len))
               (meas    (stability-termination-measure b next-st))
               (inv-ok? (stability-governor-invariant? b next-st)))
          (when (and veto? (fx> raw-draft-len 0))
            (set! br.vetoed-drafts-count (fx+ br.vetoed-drafts-count 1)))
          (make-stability-wave-receipt
            regime t0 trailer admit-d 0 0 next-st.head-kernel-forks meas inv-ok?))))))

;; Commits a `B > 1` partial-wave prefix up to `halt-offset <= wave-batch` (`ADS-7b`),
;; atomically advancing `cursor-pos`, `kv-epoch`, and `gdn-epoch` in lockstep while
;; preserving `committed-egress <= cursor-pos`.
(def (stability-bridge-commit-partial-wave!
       (br : stability-wavefront-bridge)
       (halt-offset : :fixnum)
       (wave-batch : :fixnum)) => partial-wave-commit-plan
  (let* ((st   br.state)
         (b    br.budget)
         (plan (plan-partial-wave-causal-truncation
                 (stability-governor-state-committed-egress st)
                 (stability-governor-state-cursor-pos st)
                 halt-offset wave-batch)))
    (using ((st :- stability-governor-state)
            (b :- dynamic-stability-budget)
            (plan :- partial-wave-commit-plan))
      (when plan.valid?
        (set! br.state
          (make-stability-governor-state
            plan.new-cursor-pos
            st.committed-egress
            plan.new-kv-epoch
            plan.new-gdn-epoch
            st.escapes-used
            (fxmin b.max-total-steps (fx+ st.total-steps plan.committed-tokens))
            st.stopped?
            st.head-kernel-forks
            st.d-base-ema))))
    plan))

(def (stability-bridge-stats (br : stability-wavefront-bridge)) => :list
  (let ((st br.state)
        (b  br.budget))
    (using ((st :- stability-governor-state)
            (b :- dynamic-stability-budget))
      (list (cons 'policy-id            b.policy-id)
            (cons 'cursor-pos           st.cursor-pos)
            (cons 'committed-egress     st.committed-egress)
            (cons 'kv-epoch             st.kv-epoch)
            (cons 'gdn-epoch            st.gdn-epoch)
            (cons 'escapes-used         st.escapes-used)
            (cons 'total-steps          st.total-steps)
            (cons 'stopped?             st.stopped?)
            (cons 'head-kernel-forks    st.head-kernel-forks)
            (cons 'd-base-ema           st.d-base-ema)
            (cons 'termination-measure  (stability-termination-measure b st))
            (cons 'invariant-ok?        (stability-governor-invariant? b st))
            (cons 'waves-observed       br.waves-observed)
            (cons 'rollbacks-count      br.rollbacks-count)
            (cons 'span-masks-count     br.span-masks-count)
            (cons 'vetoed-drafts-count  br.vetoed-drafts-count)
            (cons 'config-rejects-count br.config-rejects-count)))))

(.def DynamicalStabilityWavefrontBridge.
  feature-name:          'dynamical-stability-wavefront-bridge
  implementation-name:   'single-pass-zero-fork-wavefront-stability-bridge
  create:                create-stability-wavefront-bridge
  reset!:                stability-bridge-reset!
  reload-budget!:        stability-bridge-reload-budget!
  sync-config-desc!:     stability-bridge-sync-config-desc!
  advance-egress!:       stability-bridge-advance-egress!
  step-wave!:            stability-bridge-step-wave!
  commit-partial-wave!:  stability-bridge-commit-partial-wave!
  make-evidence:         make-stability-step-evidence
  detect-periodic-tail?: detect-periodic-token-tail?
  receipt-regime:        stability-wave-receipt-regime
  receipt-t0:            stability-wave-receipt-rollback-t0
  receipt-trailer:       stability-wave-receipt-closure-trailer
  receipt-draft-len:     stability-wave-receipt-admitted-draft-len
  stats:                 stability-bridge-stats)

(def WavefrontBridgeExports
  (.o (feature := 'dynamical-stability-wavefront-bridge)
      (implementation := 'single-pass-zero-fork-wavefront-stability-bridge)
      (library := 'tao3k/kontinuum/reasoning/causal-stability/features/wavefront-stability/interface)
      (bridge-prototype := DynamicalStabilityWavefrontBridge.)
      (bridge? := stability-wavefront-bridge?)
      (create := create-stability-wavefront-bridge)
      (reset! := stability-bridge-reset!)
      (reload-budget! := stability-bridge-reload-budget!)
      (sync-config-desc! := stability-bridge-sync-config-desc!)
      (advance-egress! := stability-bridge-advance-egress!)
      (step-wave! := stability-bridge-step-wave!)
      (commit-partial-wave! := stability-bridge-commit-partial-wave!)
      (make-evidence := make-stability-step-evidence)
      (detect-periodic-tail? := detect-periodic-token-tail?)
      (receipt-regime := stability-wave-receipt-regime)
      (receipt-t0 := stability-wave-receipt-rollback-t0)
      (receipt-trailer := stability-wave-receipt-closure-trailer)
      (receipt-draft-len := stability-wave-receipt-admitted-draft-len)
      (stats := stability-bridge-stats)))

(def (EnableWavefrontBridge (inherited :~ object?))
  (.o (:: self inherited)
      (wavefront-stability := WavefrontBridgeExports)
      (dynamical-stability := WavefrontBridgeExports)))
