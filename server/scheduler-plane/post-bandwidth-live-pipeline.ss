;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline
;;; Feature:   Unified `Std.{Types,Contracts,Telemetry,Pipelines}` Live Serving Pipeline
;;;            composing live Post-Bandwidth still-slab governors (`TurnQuiescentConfigEngine.`,
;;;            `CoherentServingLeaseEngine.`, `DecisionHeadUmaLeaseEngine.`), the tracked
;;;            `PostBandwidthLiveBridgeEngine.`, and the unified eight-engine Epistemic
;;;            Frontier Governance plane (`FrontierGovernanceEngine.`) into SRFI-226
;;;            short-circuit serving with `Std.Telemetry` 128B sinks.

(import :std/interface
        :std/iter
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defmethod .defmethod-bundle)
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        "post-bandwidth-live-bridge.ss")

(export
  ;; 1. `Std.Types` `StillSlabIface` + `:std/iter` Live Governor Fleet Audit
  live-bridge-still-slabs
  live-bridge-still-slabs-audit
  ;; 2. `Std.Contracts` Reactive Config Causal-Cone, Tracked Bridge Engine & Bundle
  LiveServingConfigProto.
  PostBandwidthLiveBridgeEngine.
  live-config-semantic-cone-affected?
  post-bandwidth-live-governors-bundle
  activate-post-bandwidth-live-governors-bundle!
  ;; 3. `Std.Telemetry` 128B-Isolated Live Bridge Telemetry Sink & Collector
  default-live-bridge-telemetry-sink
  PostBandwidthLiveTelemetryCollector.
  live-pipeline-telemetry-snapshot
  ;; 4. `Std.Pipelines` Composed SRFI-226 Live Serving Pipeline & Runner
  LiveConfigCoherencyGuardStage.
  LiveFrontierGovernanceStage.
  LiveGraduatedShortCircuitStage.
  LiveUmaAnchorAuditStage.
  PostBandwidthLiveServingPipeline.
  run-post-bandwidth-live-pipeline!)

;; ============================================================================
;; 1. `Std.Types` `StillSlabIface` + `:std/iter` Uniform Slab Audit
;; ============================================================================

(def (live-bridge-still-slabs (br : post-bandwidth-live-bridge) (uma-lease #f))
  (let ((base (list (cons 'turn-config-fence (post-bandwidth-live-bridge-config-fence br))
                    (cons 'coherent-serving-lease (post-bandwidth-live-bridge-lease-slab br)))))
    (if (decision-head-uma-lease? uma-lease)
      (append base (list (cons 'decision-head-uma-lease (uma-lease-cell uma-lease))))
      base)))

(def (live-bridge-still-slabs-audit (br : post-bandwidth-live-bridge) (uma-lease #f))
  (for/collect ((entry (live-bridge-still-slabs br uma-lease)))
    (let* ((name   (car entry))
           (slab   (cdr entry))
           (iface  (cast StillSlabIface slab))
           (pad    (StillSlabIface-pad-words iface))
           (stride (StillSlabIface-stride-words iface))
           (slots  (StillSlabIface-slot-count iface))
           (bytes  (StillSlabIface-byte-footprint iface))
           (bases  (for/collect ((b (in-still-slab-slots slab))) b))
           (aligned? (fx= (fxmodulo (slab-cell-aligned-byte-addr 8 pad 0 stride) 128) 0)))
      (list (cons 'governor name)
            (cons 'slot-count slots)
            (cons 'stride-words stride)
            (cons 'pad-words pad)
            (cons 'byte-footprint bytes)
            (cons 'iter-slot-bases bases)
            (cons 'cacheline-aligned? aligned?)))))

;; ============================================================================
;; 2. `Std.Contracts` Reactive Config Causal-Cone, Tracked Bridge Engine & Bundle
;; ============================================================================

;; Reactive POO config prototype: semantic readers touch ONLY `(enable-thinking? proj-mode)`;
;; resource-only `gdn-soft-limit` edits stay outside the semantic causal cone (0 wipes!).
(.def (LiveServingConfigProto. self [ReactiveConfigLensMixin.])
  enable-thinking?: #t
  proj-mode:        +TQCE-PROJ-DFA+
  gdn-soft-limit:   8
  thermal-cap-mw:   22500
  semantic-signature: (lambda ()
                        (cons (.@ self enable-thinking?) (.@ self proj-mode))))

(def (live-config-semantic-cone-affected? (mutated-keys : :list)) => :boolean
  (let-values (((_sig deps)
                (trace-slot-dependencies
                  (lambda ()
                    (cons (.@ LiveServingConfigProto. enable-thinking?)
                          (.@ LiveServingConfigProto. proj-mode))))))
    (causal-cone-affected? deps mutated-keys)))

;; Tracked CLOS-MOP engine prototype for the unified live serving spine bridge.
(.def (PostBandwidthLiveBridgeEngine. self [AlgorithmEngineBase.])
  feature-name:        'unified-live-post-bandwidth-serving-bridge
  implementation-name: 'shared-slab-triple-epoch-frontier-coupled-bridge
  zero-ulp-exact?:     #t
  create:              post-bandwidth-live-bridge-create
  close!:              post-bandwidth-bridge-close!
  closed?:             post-bandwidth-bridge-closed?
  epochs:              post-bandwidth-bridge-epochs
  unified-slabs?:      post-bandwidth-bridge-unified-slabs?
  short-circuit-fast!: post-bandwidth-try-http-short-circuit-fast!
  observe-l2!:         post-bandwidth-observe-l2-completion!
  guarded-rewind!:     post-bandwidth-guarded-rewind!
  hot-reload!:         post-bandwidth-hot-reload-config!)

(defmethod/tracked (engine-capabilities (e (prototype PostBandwidthLiveBridgeEngine.)))
  (qualifier policy-append)
  '(shared-still-slab-ownership
    coupled-guarded-rewind
    epoch-captured-distillation
    wait-free-triple-epoch-short-circuit
    atomic-frontier-coupled-shutdown))

(defmethod/tracked (engine-contract-admissible? (e (prototype PostBandwidthLiveBridgeEngine.)) ctx)
  (qualifier (contract-and))
  (if (not (list? ctx))
    #t
    (let ((bp (assq 'bridge ctx)))
      (if (and bp (post-bandwidth-live-bridge? (cdr bp)))
        (let ((br (cdr bp)))
          (and (not (post-bandwidth-bridge-closed? br))
               (post-bandwidth-bridge-unified-slabs? br)))
        #t))))

(defmethod/tracked (engine-specialize (e (prototype PostBandwidthLiveBridgeEngine.))
                                      (r (prototype PostBandwidthServingRegime.)))
  '((engine . unified-live-post-bandwidth-serving-bridge)
    (regime . post-bandwidth)
    (strategy . zero-split-brain-frontier-fenced-l0-short-circuit)))

(defmethod/tracked (engine-specialize (e (prototype PostBandwidthLiveBridgeEngine.))
                                      (r (prototype ColdNoveltyServingRegime.)))
  '((engine . unified-live-post-bandwidth-serving-bridge)
    (regime . cold-novelty)
    (strategy . direct-l3-bypass-zero-cascade-tax)))

;; Protocol-guarded `.defmethod-bundle` extending `engine-extension-tags` across
;; the live still-slab governors, unified bridge, and frontier governance plane.
(.defmethod-bundle post-bandwidth-live-governors-bundle +std-contract-protocol+
  (.defmethod (engine-extension-tags (e (prototype TurnQuiescentConfigEngine.)))
    (qualifier policy-append)
    '(turn-quiescent-fence shadow-pareto-cas))
  (.defmethod (engine-extension-tags (e (prototype CoherentServingLeaseEngine.)))
    (qualifier policy-append)
    '(dual-mask-dirty-fence semantic-policy-epoch))
  (.defmethod (engine-extension-tags (e (prototype DecisionHeadUmaLeaseEngine.)))
    (qualifier policy-append)
    '(srfi-atomic-uma-lease watermark-aba-anchor))
  (.defmethod (engine-extension-tags (e (prototype FrontierGovernanceEngine.)))
    (qualifier policy-append)
    '(eight-engine-still-slab-frontier triple-epoch-silicon-fence))
  (.defmethod (engine-extension-tags (e (prototype PostBandwidthLiveBridgeEngine.)))
    (qualifier policy-append)
    '(shared-slab-bridge-plane epoch-captured-distiller)))

(def (activate-post-bandwidth-live-governors-bundle!) => :boolean
  (and (activate-contract-bundle-once!
         'post-bandwidth-live-governors-tags
         engine-extension-tags$clos-generic
         post-bandwidth-live-governors-bundle)
       #t))

;; ============================================================================
;; 3. `Std.Telemetry` 128B-Isolated Live Bridge Telemetry Sink & Collector
;; ============================================================================

;; Slots: 0=pipeline-runs, 1=config-guard-admits, 2=config-guard-rejects,
;;        3=short-circuit-hits, 4=short-circuit-misses, 5=uma-anchor-audits,
;;        6=frontier-guard-admits, 7=frontier-guard-rejects
(def default-live-bridge-telemetry-sink
  (make-still-telemetry-sink
    16
    '(live-pipeline-runs
      live-config-guard-admits
      live-config-guard-rejects
      live-short-circuit-hits
      live-short-circuit-misses
      live-uma-anchor-audits
      live-frontier-guard-admits
      live-frontier-guard-rejects)))

(.def (PostBandwidthLiveTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'post-bandwidth-live-bridge-telemetry
  implementation-name: 'still-slab-backed-live-bridge-governor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-live-bridge-telemetry-sink)

(def (%sink-slot-count-val (sink : still-telemetry-sink) (idx : :fixnum)) => :fixnum
  (let-values (((c _s _mx _lv) (telemetry-sink-read-slot sink idx)))
    c))

(def (live-pipeline-telemetry-snapshot (sink default-live-bridge-telemetry-sink))
  (list (cons 'live-pipeline-runs          (%sink-slot-count-val sink 0))
        (cons 'live-config-guard-admits    (%sink-slot-count-val sink 1))
        (cons 'live-config-guard-rejects   (%sink-slot-count-val sink 2))
        (cons 'live-short-circuit-hits     (%sink-slot-count-val sink 3))
        (cons 'live-short-circuit-misses   (%sink-slot-count-val sink 4))
        (cons 'live-uma-anchor-audits      (%sink-slot-count-val sink 5))
        (cons 'live-frontier-guard-admits  (%sink-slot-count-val sink 6))
        (cons 'live-frontier-guard-rejects (%sink-slot-count-val sink 7))))

;; ============================================================================
;; 4. `Std.Pipelines` Composed SRFI-226 Live Serving Pipeline
;; ============================================================================

(def (%emit-slot! ctx slot-idx val)
  (let ((cap (and (list? ctx) (let ((p (assq 'telemetry-cap ctx))) (and p (cdr p))))))
    (if cap
      (record-telemetry-slot! cap slot-idx val)
      (telemetry-sink-record-slot! default-live-bridge-telemetry-sink slot-idx val))))

(define-pipeline-stage LiveConfigCoherencyGuardStage. (GuardStageMixin.)
  (feature: 'live-config-coherency-guard-stage)
  (implementation: 'clos-contract-and-governor-guard-stage)
  (stage-name: 'live-config-coherency-guard)
  (guard: (ctx)
    (let ((ok? (and (engine-contract-admissible? TurnQuiescentConfigEngine. ctx)
                    (engine-contract-admissible? CoherentServingLeaseEngine. ctx))))
      (unless ok?
        (%emit-slot! ctx 2 1))
      ok?))
  (step: (ctx _escape!)
    (%emit-slot! ctx 1 1)
    (cons (cons 'config-guard-passed? #t) (if (list? ctx) ctx '()))))

(def (%live-ctx-frontier ctx)
  (and (list? ctx)
       (let ((fp (assq 'frontier ctx)))
         (if (and fp (frontier-governance-coord? (cdr fp)))
           (cdr fp)
           (let ((bp (assq 'bridge ctx)))
             (and bp (post-bandwidth-live-bridge? (cdr bp))
                  (post-bandwidth-live-bridge-frontier (cdr bp))))))))

(define-pipeline-stage LiveFrontierGovernanceStage. (GuardStageMixin.)
  (feature: 'live-frontier-governance-guard-stage)
  (implementation: 'eight-engine-still-slab-frontier-health-and-unsat-guard)
  (stage-name: 'live-frontier-governance-guard)
  (guard: (ctx)
    (let* ((fg (and (list? ctx) (%live-ctx-frontier ctx)))
           (enriched (if (and fg (not (assq 'frontier ctx)))
                       (cons (cons 'frontier fg) ctx)
                       ctx))
           (ok? (and (engine-contract-admissible? PostBandwidthLiveBridgeEngine. enriched)
                     (engine-contract-admissible? FrontierGovernanceEngine. enriched))))
      (unless ok?
        (%emit-slot! ctx 7 1))
      ok?))
  (step: (ctx _escape!)
    (%emit-slot! ctx 6 1)
    (cons (cons 'frontier-guard-passed? #t) (if (list? ctx) ctx '()))))

(define-pipeline-stage LiveGraduatedShortCircuitStage. (ShortCircuitStageMixin.)
  (feature: 'live-graduated-short-circuit-stage)
  (implementation: 'srfi226-graduated-l0-zero-dram-short-circuit)
  (stage-name: 'live-graduated-short-circuit)
  (step: (ctx escape!)
    (let* ((reg   (and (list? ctx) (let ((p (assq 'regime ctx))) (and p (cdr p)))))
           (disp  (and reg (stage-dispatch LiveGraduatedShortCircuitStage. reg ctx)))
           (br    (and (list? ctx) (let ((p (assq 'bridge ctx))) (and p (cdr p)))))
           (ph    (or (and (list? ctx) (let ((p (assq 'prompt-hash ctx))) (and p (cdr p)))) 0))
           (ch    (or (and (list? ctx) (let ((p (assq 'ctx-hash ctx))) (and p (cdr p)))) 0))
           (rmask (or (and (list? ctx) (let ((p (assq 'req-cone-mask ctx))) (and p (cdr p)))) 0))
           (spec? (let ((p (and (list? ctx) (assq 'spec-complete? ctx)))) (if p (cdr p) #t)))
           (q     (or (and (list? ctx) (let ((p (assq 'query ctx))) (and p (cdr p)))) ""))
           (sep   (or (and (list? ctx) (let ((p (assq 'seal-world-epoch ctx))) (and p (cdr p)))) 0))
           (mid   (or (and (list? ctx) (let ((p (assq 'motif-id ctx))) (and p (cdr p)))) 0)))
      (if (and disp (lifecycle-result? disp)
               (eq? (lifecycle-result-reason disp) 'cold-novelty-bypass))
        (begin
          (%emit-slot! ctx 4 1)
          (cons (cons 'short-circuit-status 'cold-novelty-bypass) ctx))
        (if (post-bandwidth-live-bridge? br)
          (let-values (((st ans slot ep gen)
                        (post-bandwidth-try-http-short-circuit-fast! br ph ch rmask spec? q sep #f mid)))
            (if (eq? st 'l0-short-circuit)
              (begin
                (%emit-slot! ctx 3 1)
                (escape! (list (cons 'mode 'l0-short-circuit)
                               (cons 'answer ans)
                               (cons 'slot slot)
                               (cons 'epoch ep)
                               (cons 'generation gen)
                               (cons 'dram-bytes 0))))
              (begin
                (%emit-slot! ctx 4 1)
                (cons (cons 'short-circuit-status st)
                      (cons (cons 'world-epoch ep)
                            (cons (cons 'generation gen) ctx))))))
          ctx)))))

(define-pipeline-stage LiveUmaAnchorAuditStage. (ObservabilityStageMixin.)
  (feature: 'live-uma-anchor-audit-stage)
  (implementation: 'still-slab-uma-anchor-health-stage)
  (stage-name: 'live-uma-anchor-audit)
  (step: (ctx _escape!)
    (%emit-slot! ctx 5 1)
    (let* ((ul  (and (list? ctx) (let ((p (assq 'uma-lease ctx))) (and p (cdr p)))))
           (ok? (and (engine-contract-admissible? DecisionHeadUmaLeaseEngine. ctx)
                     (or (not (decision-head-uma-lease? ul))
                         (uma-lease-safe? ul)))))
      (cons (cons 'uma-anchor-safe? ok?) (if (list? ctx) ctx '())))))

(define-composed-pipeline PostBandwidthLiveServingPipeline.
  (feature: 'post-bandwidth-live-serving-pipeline)
  (implementation: 'config-guard-frontier-guard-l0-shortcircuit-uma-audit-srfi226-pipeline)
  (stages: LiveConfigCoherencyGuardStage.
           LiveFrontierGovernanceStage.
           LiveGraduatedShortCircuitStage.
           LiveUmaAnchorAuditStage.))

;; Execute the live pipeline under `Std.Telemetry`'s zero-capture SRFI-226 capability
;; and `Std.Pipelines`'s 2-arg regime dispatch (honoring `ColdNoveltyServingRegime.`).
(def (run-post-bandwidth-live-pipeline! (ctx : :list)
                                        (regime PostBandwidthServingRegime.)
                                        (sink default-live-bridge-telemetry-sink))
  (with-telemetry-sink (tcap sink)
    (record-telemetry-slot! tcap 0 1)
    (.call PostBandwidthLiveServingPipeline. run
           (cons (cons 'regime regime)
                 (cons (cons 'telemetry-cap tcap) ctx))
           regime: regime
           telemetry-sink: sink)))
