;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
;;; Feature:   Backwards-compatible Session Timeline facade re-exporting pure
;;;            DAG algebra & field-bound seals (`session-timeline-dag.ss`),
;;;            wait-free atomic-nonce persistence (`session-timeline-persistence.ss`),
;;;            native `:std/sync` concurrent store (`session-timeline-store.ss`),
;;;            admission predicates, tracked CLOS-MOP `SessionTimelineEngine.`,
;;;            `SessionTimelineTelemetryCollector.`, and `SessionTimelinePipeline.`.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-dag
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-persistence
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-store)

(export
  (import: :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-dag)
  (import: :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-persistence)
  (import: :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-store)
  idwr-session-rewind-admitted?
  idwr-session-persist-admitted?
  idwr-session-dag-branch-admitted?
  idwr-session-dag-merge-admitted?
  SessionTimelineEngine.
  SessionTimelineTelemetryCollector.
  SessionTimelineSealStage.
  SessionTimelineIntegrityStage.
  SessionTimelinePipeline.)

(def (idwr-session-rewind-admitted? sessions-n turns-before target-turn seal-ok
                                    cursor-match cross-branch-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-rewind-admitted
         sessions-n turns-before target-turn seal-ok cursor-match cross-branch-ok
         max-ab coord-gpu nan)))

(def (idwr-session-persist-admitted? turns-saved tamper-rej reload-seal cross-pid
                                     cursor-match cross-branch-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-persist-admitted
         turns-saved tamper-rej reload-seal cross-pid cursor-match cross-branch-ok
         max-ab coord-gpu nan)))

(def (idwr-session-dag-branch-admitted? branch-cnt src-preserved fork-seal fork-cur
                                        checkout-ok tree-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-dag-branch-admitted
         branch-cnt src-preserved fork-seal fork-cur checkout-ok tree-ok
         max-ab coord-gpu nan)))

(def (idwr-session-dag-merge-admitted? cmp-ok lca-turn dual-seals self-rej
                                       merge-rec synth-toks max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-session-dag-merge-admitted
         cmp-ok lca-turn dual-seals self-rej merge-rec synth-toks
         max-ab coord-gpu nan)))

;; --- POO / Tracked CLOS-MOP Engine & Composed Integrity Pipeline ---

(.def (SessionTimelineEngine. self [AlgorithmEngineBase.])
  feature-name:        'session-timeline-dag-store
  implementation-name: 'native-sync-optimistic-cas-session-timeline-engine
  zero-ulp-exact?:     #t
  verify-cut-seal:     timeline-verify-cut-seal
  entries-contiguous?: timeline-entries-contiguous?
  dag-valid?:          timeline-dag-valid?
  head-sig-matches?:   timeline-head-signature-matches?)

(defmethod/tracked (engine-contract-admissible? (eng (prototype SessionTimelineEngine.)) ctx)
  (qualifier contract-and)
  (let ((e-pair (and (list? ctx) (assq 'cut-entry ctx)))
        (d-pair (and (list? ctx) (assq 'dag ctx))))
    (and (or (not e-pair) (timeline-verify-cut-seal (cdr e-pair)))
         (or (not d-pair) (timeline-dag-valid? (cdr d-pair))))))

(defmethod/tracked (engine-capabilities (eng (prototype SessionTimelineEngine.)))
  (qualifier policy-append)
  '(native-mutex-guard-store-lifecycle
    wait-free-atomic-temp-file-nonce
    optimistic-head-signature-cas-toctou-firewall
    non-clobbering-branch-install
    field-bound-continuation-cut-seals
    contiguous-turn-and-unique-branch-integrity
    exact-once-atomic-store-close))

(defmethod/tracked (engine-specialize (eng (prototype SessionTimelineEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-optimistic-cas-session-timeline)
        (cons 'raw-mutex-sites 0)
        (cons 'field-bound-seals? #t)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype SessionTimelineEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-sealed-session-timeline)
        (cons 'raw-mutex-sites 0)
        (cons 'field-bound-seals? #t)
        (cons 'native-sync-convergence? #t)))

(.def (SessionTimelineTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'session-timeline-telemetry
  implementation-name: 'atomic-session-timeline-telemetry-collector
  collect:             (lambda (store) (timeline-store-telemetry-alist store)))

(define-pipeline-stage SessionTimelineSealStage. (GuardStageMixin.)
  (feature: 'session-timeline-seal-stage)
  (implementation: 'guard-stage-field-bound-continuation-cut-seal)
  (stage-name: 'session-timeline-cut-seal)
  (guard: (ctx)
    (let ((e-pair (and (list? ctx) (assq 'cut-entry ctx))))
      (or (not e-pair) (timeline-verify-cut-seal (cdr e-pair)))))
  (step: (ctx _escape!)
    (cons (cons 'cut-seal-verified #t)
          (if (list? ctx) ctx '()))))

(define-pipeline-stage SessionTimelineIntegrityStage. (GuardStageMixin.)
  (feature: 'session-timeline-integrity-stage)
  (implementation: 'guard-stage-contiguous-turn-and-unique-branch-dag)
  (stage-name: 'session-timeline-dag-integrity)
  (guard: (ctx)
    (let ((d-pair (and (list? ctx) (assq 'dag ctx))))
      (or (not d-pair) (timeline-dag-valid? (cdr d-pair)))))
  (step: (ctx _escape!)
    (cons (cons 'dag-integrity-verified #t)
          (if (list? ctx) ctx '()))))

(define-composed-pipeline SessionTimelinePipeline.
  (feature: 'session-timeline-composed-integrity-pipeline)
  (implementation: 'seal-and-dag-integrity-guarded-session-timeline-pipeline)
  (stages: SessionTimelineSealStage. SessionTimelineIntegrityStage.))
