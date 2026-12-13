;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Server.SpeculativePlane.PipelineFacade
;;; Feature: speculative-pipeline-vsync-lifecycle-closure
;;;
;;; Backwards-compatible facade for `Server.speculative-plane` uniting:
;;;   - `spec-egress-broker.ss`    (drain-safe Actor-Fanout SSE post-egress broker)
;;;   - `spec-prefix-admission.ss` (strict-prefix disk hydration & request init)
;;;   - `spec-decode-step.ss`      (VSync-clamped four-tier decode & abort cleanup)
;;; plus POO / tracked CLOS-MOP, `Std.Telemetry`, and `Std.Pipelines` wiring.
;;; Strictly ZERO `Any` / `:t`, ZERO FFI.

(import (only-in :clan/poo/object .def .o .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/prompt-prefix-cache/cache
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/broker
        "spec-prefix-admission.ss"
        "spec-decode-step.ss")

(export opt-hash-table?
        spec-phase-ctrl
        spec-phase-ctrl-eff-w spec-phase-ctrl-eff-w-set!
        spec-phase-ctrl-hit-streak spec-phase-ctrl-hit-streak-set!
        spec-phase-ctrl-had-throttle? spec-phase-ctrl-had-throttle?-set!
        spec-phase-ctrl-reentry-accepts spec-phase-ctrl-reentry-accepts-set!
        spec-phase-ctrl-phase-switches spec-phase-ctrl-phase-switches-set!
        spec-phase-ctrl-t1-ewma-ms spec-phase-ctrl-t1-ewma-ms-set!
        spec-phase-ctrl-tw-ewma-ms spec-phase-ctrl-tw-ewma-ms-set!
        get-or-init-spec-ctrl!
        structural-trigger-piece?
        hard-json-anchor-piece?
        get-req-history-s32!
        fnv64-chain
        parse-spec-options
        build-gen-req
        build-kont-response-meta
        start-fanout-post-worker!
        stop-fanout-post-worker!
        fanout-post-worker-active?
        fanout-post-emit-token!
        fanout-post-emit-token-nosig!
        fanout-post-egress-flush-signal!
        fanout-post-emit-done!
        fanout-post-discard-stream-tail!
        fanout-post-clear-stream-tails!
        fanout-post-stream-tail-count
        fanout-post-egress-metrics
        sweep-expired-sessions!
        admit-req!
        extract-stratum-prefix-entries
        ensure-lineage-pool!
        clear-lineage-pool!
        lineage-pool-metrics
        req-lineage-key
        maybe-publish-stream-chunk!
        publish-req-trajectory!
        publish-recent-verified-slice!
        publish-prompt-gen-seam!
        store-subblock-prompt-prefix!
        lookup-subblock-prefix-extension!
        sweep-subblock-prompt-cache!
        subblock-prompt-cache-metrics
        run-speculative-decode-step!
        spec-disk-prefix-admissible?
        spec-disk-overhydrate-rejects
        spec-estimate-verify-slice-us
        spec-vsync-clamped-dimensions
        spec-break-even-admissible?
        spec-forced-span-admissible?
        spec-valid-winning-branch?
        spec-cleanup-aborted-req!
        spec-apply-forced-span-tokens!
        spec-decode-step-metrics
        spec-pipeline-telemetry-snapshot
        SpeculativePipelineEngine.
        SpeculativePipelineTelemetryCollector.
        SpeculativeAdmissionStage.
        SpeculativeAdmissionPipeline.)

(def (spec-pipeline-telemetry-snapshot)
  (let ((h (spec-decode-step-metrics)))
    (hash-put! h "disk_overhydrate_rejects" (spec-disk-overhydrate-rejects))
    (hash-put! h "egress" (fanout-post-egress-metrics))
    h))

;;; =========================================================================
;;; POO, Tracked CLOS-MOP, Std.Telemetry & Std.Pipelines Integration
;;; =========================================================================

(.def (SpeculativePipelineEngine. self [AlgorithmEngineBase.])
  feature-name:           'speculative-pipeline-vsync-lifecycle
  implementation-name:    'modular-drain-safe-vsync-four-tier-speculative-pipeline
  zero-ulp-exact?:        #t
  start-egress-worker!:   start-fanout-post-worker!
  stop-egress-worker!:    stop-fanout-post-worker!
  egress-worker-active?:  fanout-post-worker-active?
  clamp-vsync-dimensions: spec-vsync-clamped-dimensions
  break-even-admissible?: spec-break-even-admissible?
  disk-prefix-admissible?: spec-disk-prefix-admissible?
  valid-winning-branch?:  spec-valid-winning-branch?
  cleanup-aborted-req!:   spec-cleanup-aborted-req!
  apply-forced-span!:     spec-apply-forced-span-tokens!
  admit-request!:         admit-req!
  decode-step!:           run-speculative-decode-step!
  telemetry:              spec-pipeline-telemetry-snapshot)

(defmethod/tracked (engine-contract-admissible? (eng (prototype SpeculativePipelineEngine.)) ctx)
  (qualifier contract-and)
  (let* ((b-pair   (and (list? ctx) (assq 'branches ctx)))
         (w-pair   (and (list? ctx) (assq 'width ctx)))
         (cap-pair (and (list? ctx) (assq 'rem-cap ctx)))
         (req-b    (if (and b-pair (fixnum? (cdr b-pair))) (cdr b-pair) 1))
         (req-w    (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 4))
         (rem-cap  (if (and cap-pair (fixnum? (cdr cap-pair))) (cdr cap-pair) 16))
         (disk-pair (and (list? ctx) (assq 'disk-prefix ctx))))
    (let-values (((eff-b eff-w) (spec-vsync-clamped-dimensions req-b req-w rem-cap)))
      (and (fx<= (fx* eff-b eff-w) 16)
           (fx<= (spec-estimate-verify-slice-us (fx* eff-b eff-w)) 1500)
           (or (not disk-pair)
               (let ((dp (cdr disk-pair)))
                 (and (list? dp)
                      (fx= (length dp) 3)
                      (spec-disk-prefix-admissible? (car dp) (cadr dp) (caddr dp)))))))))

(defmethod/tracked (engine-capabilities (eng (prototype SpeculativePipelineEngine.)))
  (qualifier policy-append)
  '(drain-safe-post-egress-broker
    exact-once-egress-worker-stop
    aborted-request-dual-cleanup
    vsync-tree-width-clamp
    online-break-even-cold-bypass
    forced-span-zero-verify-path
    checked-winning-branch-accounting
    strict-prefix-disk-hydration))

(defmethod/tracked (engine-specialize (eng (prototype SpeculativePipelineEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'four-tier-forced-first-vsync-speculative-pipeline)
        (cons 'vsync-max-tree-nodes 16)
        (cons 'vsync-max-slice-us 1500)
        (cons 'forced-span-zero-verify? #t)
        (cons 'drain-safe-egress? #t)))

(defmethod/tracked (engine-specialize (eng (prototype SpeculativePipelineEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-break-even-bypass-speculative-pipeline)
        (cons 'vsync-max-tree-nodes 16)
        (cons 'vsync-max-slice-us 1500)
        (cons 'break-even-bypass? #t)
        (cons 'drain-safe-egress? #t)))

(.def (SpeculativePipelineTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'speculative-pipeline-telemetry
  implementation-name: 'wait-free-speculative-pipeline-telemetry-collector
  collect:             (lambda () (spec-pipeline-telemetry-snapshot)))

(define-pipeline-stage SpeculativeAdmissionStage. (GuardStageMixin.)
  (feature: 'speculative-pipeline-admission-stage)
  (implementation: 'guard-stage-vsync-and-strict-prefix-admission)
  (stage-name: 'speculative-pipeline-admission)
  (guard: (ctx)
    (let* ((hits-pair  (and (list? ctx) (assq 'hits ctx)))
           (tries-pair (and (list? ctx) (assq 'tries ctx)))
           (hits       (if (and hits-pair (fixnum? (cdr hits-pair))) (cdr hits-pair) 0))
           (tries      (if (and tries-pair (fixnum? (cdr tries-pair))) (cdr tries-pair) 0))
           (dp-pair    (and (list? ctx) (assq 'disk-prefix ctx))))
      (and (spec-break-even-admissible? hits tries)
           (or (not dp-pair)
               (let ((dp (cdr dp-pair)))
                 (and (list? dp)
                      (fx= (length dp) 3)
                      (spec-disk-prefix-admissible? (car dp) (cadr dp) (caddr dp))))))))
  (step: (ctx _escape!)
    (let* ((b-pair   (and (list? ctx) (assq 'branches ctx)))
           (w-pair   (and (list? ctx) (assq 'width ctx)))
           (cap-pair (and (list? ctx) (assq 'rem-cap ctx)))
           (req-b    (if (and b-pair (fixnum? (cdr b-pair))) (cdr b-pair) 2))
           (req-w    (if (and w-pair (fixnum? (cdr w-pair))) (cdr w-pair) 6))
           (rem-cap  (if (and cap-pair (fixnum? (cdr cap-pair))) (cdr cap-pair) 16)))
      (let-values (((eff-b eff-w) (spec-vsync-clamped-dimensions req-b req-w rem-cap)))
        (cons (cons 'vsync-branches eff-b)
              (cons (cons 'vsync-width eff-w)
                    (cons (cons 'vsync-slice-us (spec-estimate-verify-slice-us (fx* eff-b eff-w)))
                          (if (list? ctx) ctx '()))))))))

(define-composed-pipeline SpeculativeAdmissionPipeline.
  (feature: 'speculative-pipeline-composed-admission)
  (implementation: 'vsync-clamped-speculative-admission-pipeline)
  (stages: SpeculativeAdmissionStage.))
