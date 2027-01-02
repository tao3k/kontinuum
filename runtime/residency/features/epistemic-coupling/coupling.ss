;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
;;; Feature:   Modular Epistemic Live Decode & Serving Control-Plane Bridge
;;;            unifying `ByteDfaEpistemicHookAdapter.`, `DisjointDecisionPanelFolder.`,
;;;            `VsyncPreWaveAdmissionGuard.`, `MarginCertifiedStratumExitBridge.`,
;;;            128B-isolated `EpistemicWaveMetricsSchema.`,
;;;            `EpistemicServingPipeline.`, and `EpistemicDecodeBridgeIface`.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/interface
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defmethod .defmethod-bundle)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/stratum-exit
        "types.ss")

(export
  (import: "types.ss")
  ;; 1. Byte-DFA -> EpistemicDecodeOrchestrator & Closed-Set Ranker Adapter
  ByteDfaEpistemicHookAdapter.
  make-byte-dfa-epistemic-hooks
  byte-dfa-rank-closed-set-candidates!
  ;; 2. Disjoint-Footprint Structural Decision Panel Folder
  DisjointDecisionPanelFolder.
  (struct-out structural-bifurcation-slot)
  (struct-out folded-decision-panel)
  panel-pairwise-disjoint?
  fold-disjoint-decision-panels
  ;; 3. Pre-Wave 120Hz VSync Micro-Quantum Admission Guard (re-exported from `vsync-guard`)
  with-vsync-lock
  VsyncPreWaveAdmissionGuard.
  (struct-out vsync-pre-wave-guard)
  vsync-pre-wave-guard-create
  default-vsync-pre-wave-guard
  vsync-pre-wave-close!
  vsync-pre-wave-closed?
  vsync-pre-wave-frame-epoch
  vsync-pre-wave-ui-headroom-us
  vsync-pre-wave-begin-frame!
  vsync-pre-wave-admit!
  vsync-pre-wave-telemetry
  ;; 4. Still-Slab Margin-Certified Stratum Early-Exit Bridge (re-exported from `stratum-exit`)
  default-stratum-mcde-store
  MarginCertifiedStratumExitBridge.
  stratum-margin-certified-early-exit?
  stratum-certify-depth-exit-slab!
  stratum-early-exit-telemetry
  reset-stratum-early-exit-telemetry!
  ;; 5. Unified Std.Types + Std.Telemetry + Std.Contracts + Std.Pipelines Bridge
  (struct-out epistemic-wave-metrics-slab)
  make-epistemic-wave-metrics-slab
  epistemic-wave-metrics-slot-base
  epistemic-wave-metrics-forced-tokens-ref
  epistemic-wave-metrics-forced-tokens-set!
  epistemic-wave-metrics-closed-set-ranks-ref
  epistemic-wave-metrics-closed-set-ranks-set!
  epistemic-wave-metrics-vsync-granted-us-ref
  epistemic-wave-metrics-vsync-granted-us-set!
  epistemic-wave-metrics-stratum-exits-ref
  epistemic-wave-metrics-stratum-exits-set!
  EpistemicWaveMetricsSchema.
  default-epistemic-telemetry-sink
  EpistemicServingTelemetryCollector.
  epistemic-decode-bridge-tags-bundle
  activate-epistemic-decode-bridge-bundle!
  VsyncAdmissionStage.
  ByteDfaForcedShortCircuitStage.
  StratumMarginExitStage.
  EpistemicServingPipeline.
  ;; 6. Concrete `EpistemicDecodeBridgeIface` runtime adapter
  (struct-out runtime-epistemic-decode-bridge)
  make-epistemic-decode-bridge-iface
  default-epistemic-decode-bridge-iface)

;; ============================================================================
;; 1. Byte-DFA -> EpistemicDecodeOrchestrator & Closed-Set L2 Ranker Adapter
;; ============================================================================

;; Rank up to `max-out` top legal candidate tokens out of a closed DFA candidate
;; set (`2 <= deg <= 16`) using host L2 `latent-propagator-rank-closed-set`
;; (`0 B` DRAM) without altering the legal candidate set.
;; Writes ranked legal token IDs into `out-s32[0..k)` and returns `(values k best-score runner-up)`.
(def (byte-dfa-rank-closed-set-candidates! ranker-core
                                           (ops : dfa-tok-ops)
                                           dfa
                                           tok
                                           (vocab-size : :fixnum)
                                           (dfa-state : :fixnum)
                                           (max-out : :fixnum)
                                           (out-s32 : :s32vector)
                                           (temp : :flonum := 0.0)
                                           (seed : :fixnum := 1))
  (if (or (not dfa) (not tok) (fx<= vocab-size 0) (fx< dfa-state 0) (fx<= max-out 0))
    (values 0 0.0 0.0)
    (let* ((cand-buf (make-s32vector 16 -1))
           (deg (byte-dfa-state-allowed-tokens-s32! ops dfa tok vocab-size dfa-state 16 cand-buf)))
      (if (or (fx< deg 2) (fx> deg 16))
        (values 0 0.0 0.0)
        (let ((lim (fxmin max-out (fxmin deg (s32vector-length out-s32)))))
          (if (not ranker-core)
            (begin
              (let cp ((i 0))
                (when (fx< i lim)
                  (s32vector-set! out-s32 i (s32vector-ref cand-buf i))
                  (cp (fx+ i 1))))
              (values lim 0.0 0.0))
            (let-values (((best-tok best-sc second-sc)
                          (latent-propagator-rank-closed-set ranker-core cand-buf deg temp seed)))
              (let ((rem (make-s32vector deg -1))
                    (rem-n deg))
                (let init ((i 0))
                  (when (fx< i deg)
                    (s32vector-set! rem i (s32vector-ref cand-buf i))
                    (init (fx+ i 1))))
                (let pick ((k 0) (cur-best best-tok))
                  (if (or (fx>= k lim) (fx<= rem-n 0))
                    (values k best-sc second-sc)
                    (let* ((chosen (if (fx>= cur-best 0) cur-best (s32vector-ref rem 0))))
                      (s32vector-set! out-s32 k chosen)
                      (let comp ((i 0) (w 0))
                        (if (fx>= i rem-n)
                          (set! rem-n w)
                          (let ((v (s32vector-ref rem i)))
                            (if (fx= v chosen)
                              (comp (fx+ i 1) w)
                              (begin
                                (s32vector-set! rem w v)
                                (comp (fx+ i 1) (fx+ w 1)))))))
                      (if (and (fx< (fx+ k 1) lim) (fx>= rem-n 2))
                        (let-values (((nb _ns _ns2)
                                      (latent-propagator-rank-closed-set
                                        ranker-core rem rem-n temp (fx+ seed k 1))))
                          (pick (fx+ k 1) nb))
                        (pick (fx+ k 1) (if (fx> rem-n 0) (s32vector-ref rem 0) -1))))))))))))))

;; Build `epistemic-decode-hooks` backed directly by a live compiled `byte-dfa`.
;; Returns `(values hooks advance-dfa-token! reset-dfa-state! get-dfa-state)`.
(def (make-byte-dfa-epistemic-hooks (ops : dfa-tok-ops)
                                    dfa
                                    tok
                                    (vocab-size : :fixnum)
                                    (start-state : :fixnum)
                                    (eos-id : :fixnum)
                                    (model-weight-bytes : :fixnum := 2200000000)
                                    (sync-span-fn #f)
                                    (tlb-slab #f)
                                    (tlb-probe-fn #f)
                                    (l2-ranker-core #f)
                                    (frame-bank #f)
                                    (max-forced-chunk : :fixnum := 64))
  (let* ((state-box (make-atomic-box start-state))
         (jbuf      (make-s32vector (fxmax 1 (fxmin 64 max-forced-chunk)) 0))
         (meta      (make-s32vector 2 0))
         (cbuf      (make-s32vector 16 0))
         (advance-token!
          (lambda (tid)
            (when (and dfa tok (fx>= tid 0)
                       (or (fx< eos-id 0) (not (fx= tid eos-id))))
              (atomic-box-update! state-box
                (lambda (st)
                  (if (fx>= st 0)
                    (let ((ns (byte-dfa-step-token ops dfa tok st tid)))
                      (if (fx>= ns 0) ns st))
                    st))))))
         (reset-state!
          (lambda ((st : :fixnum := start-state))
            (atomic-box-set! state-box st)))
         (get-state
          (lambda () (atomic-box-ref state-box)))
         (forced-span-fn
          (lambda (_cur-tok _emitted)
            (let ((st (atomic-box-ref state-box)))
              (if (or (not dfa) (not tok) (fx< st 0) (fx<= vocab-size 0))
                (values '() #f 0 'spec-complete)
                (let* ((lim (s32vector-length jbuf))
                       (jk  (byte-dfa-jump-forward-s32! ops dfa tok vocab-size st lim jbuf meta))
                       (hit-eos? (not (fx= (s32vector-ref meta 1) 0)))
                       (n-forced (if (and hit-eos? (fx> jk 0)) (fx- jk 1) jk)))
                  (if (fx> n-forced 0)
                    (let ((span (let lp ((i (fx- n-forced 1)) (acc '()))
                                  (if (fx< i 0)
                                    acc
                                    (lp (fx- i 1) (cons (s32vector-ref jbuf i) acc))))))
                      (values span #f 0 'spec-complete))
                    (let ((deg (byte-dfa-state-allowed-tokens-s32!
                                 ops dfa tok vocab-size st 16 cbuf)))
                      (if (and (fx>= deg 2) (fx<= deg 16))
                        (let ((copy-buf (make-s32vector deg 0)))
                          (let cp ((i 0))
                            (when (fx< i deg)
                              (s32vector-set! copy-buf i (s32vector-ref cbuf i))
                              (cp (fx+ i 1))))
                          (values '() copy-buf deg 'spec-complete))
                        (values '() #f 0 'spec-complete)))))))))
         (hooks (make-default-epistemic-hooks
                  model-weight-bytes #t tlb-slab tlb-probe-fn
                  forced-span-fn sync-span-fn l2-ranker-core frame-bank)))
    (values hooks advance-token! reset-state! get-state)))

(.def (ByteDfaEpistemicHookAdapter. self [AlgorithmEngineBase.])
  feature-name:        'byte-dfa-forced-first-epistemic-adapter
  implementation-name: 'zero-copy-csr-forced-span-and-closed-set-hook-adapter
  zero-ulp-exact?:     #t
  make-hooks:          make-byte-dfa-epistemic-hooks
  rank-closed-set!:    byte-dfa-rank-closed-set-candidates!)

;; ============================================================================
;; 2. Disjoint-Footprint Structural Decision Panel Folder
;; ============================================================================

(def (%slot-disjoint-from-all? (cand : structural-bifurcation-slot) (existing : :list)) => :boolean
  (if (fx> (structural-bifurcation-slot-dep-depth cand) 1)
    #f
    (let ((cr (structural-bifurcation-slot-read-mask cand))
          (cw (structural-bifurcation-slot-write-mask cand))
          (cd (structural-bifurcation-slot-dep-depth cand)))
      (let lp ((xs existing))
        (if (null? xs)
          #t
          (let* ((o    (:- (car xs) structural-bifurcation-slot))
                 (or-m (structural-bifurcation-slot-read-mask o))
                 (ow-m (structural-bifurcation-slot-write-mask o))
                 (od   (fxmax cd (structural-bifurcation-slot-dep-depth o))))
            (if (disjoint-panel-foldable? cr cw or-m ow-m od)
              (lp (cdr xs))
              #f)))))))

(def (panel-pairwise-disjoint? (panel : folded-decision-panel)) => :boolean
  (let ((slots (folded-decision-panel-slots panel)))
    (if (or (null? slots) (null? (cdr slots)))
      #t
      (let outer ((xs slots))
        (if (null? xs)
          #t
          (let ((a (:- (car xs) structural-bifurcation-slot)))
            (if (%slot-disjoint-from-all? a (cdr xs))
              (outer (cdr xs))
              #f)))))))

(def (fold-disjoint-decision-panels (slots : :list)
                                    (recurrent? : :boolean := #f)
                                    (max-batch : :fixnum := 16)) => :list
  (let ((cap (fxmax 1 (if recurrent? (fxmin 4 max-batch) (fxmin 16 max-batch)))))
    (let lp ((rem slots) (panels '()))
      (if (null? rem)
        (reverse panels)
        (let* ((first-slot (:- (car rem) structural-bifurcation-slot))
               (can-pack?  (fx<= (structural-bifurcation-slot-dep-depth first-slot) 1)))
          (if (or (not can-pack?) (fx= cap 1))
            (lp (cdr rem)
                (cons (make-folded-decision-panel
                        (list first-slot) 1
                        (structural-bifurcation-slot-read-mask first-slot)
                        (structural-bifurcation-slot-write-mask first-slot)
                        1.0)
                      panels))
            (let pack ((xs (cdr rem))
                       (packed (list first-slot))
                       (n-packed 1)
                       (u-read (structural-bifurcation-slot-read-mask first-slot))
                       (u-write (structural-bifurcation-slot-write-mask first-slot))
                       (deferred '()))
              (if (or (null? xs) (fx>= n-packed cap))
                (let ((ordered (reverse packed))
                      (rest-rem (append (reverse deferred) xs)))
                  (lp rest-rem
                      (cons (make-folded-decision-panel
                              ordered n-packed u-read u-write
                              (exact->inexact n-packed))
                            panels)))
                (let ((cand (:- (car xs) structural-bifurcation-slot)))
                  (if (%slot-disjoint-from-all? cand packed)
                    (pack (cdr xs)
                          (cons cand packed)
                          (fx+ n-packed 1)
                          (fxior u-read (structural-bifurcation-slot-read-mask cand))
                          (fxior u-write (structural-bifurcation-slot-write-mask cand))
                          deferred)
                    (pack (cdr xs) packed n-packed u-read u-write
                          (cons cand deferred))))))))))))

(.def (DisjointDecisionPanelFolder. self [AlgorithmEngineBase.])
  feature-name:         'disjoint-structural-decision-panel
  implementation-name:  'bitmask-disjoint-footprint-b4-coalesced-panel-folder
  zero-ulp-exact?:      #t
  fold-panels:          fold-disjoint-decision-panels
  pairwise-disjoint?:   panel-pairwise-disjoint?)

;; ============================================================================
;; 3. Unified Std.Types + Std.Telemetry + Std.Contracts + Std.Pipelines Bridge
;; ============================================================================

(define-still-slab-schema epistemic-wave-metrics
  (feature: 'epistemic-wave-metrics-slab)
  (implementation: 'compiled-cacheline-isolated-still-wave-metrics-slab)
  (cacheline-bytes: 128)
  (fields:
    (forced-tokens   20)
    (closed-set-ranks 20)
    (vsync-granted-us 20)
    (stratum-exits   20)))

(.def (EpistemicServingTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'epistemic-serving-telemetry
  implementation-name: 'still-slab-backed-epistemic-serving-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-epistemic-telemetry-sink)

(.defmethod (engine-capabilities (e (prototype ByteDfaEpistemicHookAdapter.)))
  (qualifier policy-append)
  '(forced-span-bypass closed-set-l2-ranking zero-dram-dfa-jump))

(.defmethod (engine-capabilities (e (prototype DisjointDecisionPanelFolder.)))
  (qualifier policy-append)
  '(disjoint-footprint-panel-folding b4-recurrent-coalescing))

(.defmethod (engine-specialize (e (prototype ByteDfaEpistemicHookAdapter.))
                               (r (prototype ServingRegimeBase.)))
  '((engine . byte-dfa-forced-first-epistemic-adapter)
    (regime . epistemic-forced-first)
    (strategy . zero-dram-forced-span-and-closed-set-l2)))

(.defmethod-bundle epistemic-decode-bridge-tags-bundle +std-contract-protocol+
  (.defmethod (engine-extension-tags (e (prototype ByteDfaEpistemicHookAdapter.)))
    (qualifier policy-append)
    '(dfa-forced-first))
  (.defmethod (engine-extension-tags (e (prototype VsyncPreWaveAdmissionGuard.)))
    (qualifier policy-append)
    '(vsync-120hz-zero-spin))
  (.defmethod (engine-extension-tags (e (prototype MarginCertifiedStratumExitBridge.)))
    (qualifier policy-append)
    '(stratum-lipschitz-exit)))

(def (activate-epistemic-decode-bridge-bundle!) => :boolean
  (and (activate-contract-bundle-once!
         'epistemic-decode-bridge-tags
         engine-extension-tags$clos-generic
         epistemic-decode-bridge-tags-bundle)
       #t))

(define-pipeline-stage ByteDfaForcedShortCircuitStage. (ShortCircuitStageMixin.)
  (feature: 'byte-dfa-forced-short-circuit-stage)
  (implementation: 'srfi226-zero-dram-forced-span-short-circuit)
  (stage-name: 'byte-dfa-forced-short-circuit)
  (step: (ctx escape!)
    (let ((forced (and (list? ctx) (let ((p (assq 'forced-span ctx))) (and p (cdr p))))))
      (if (and (pair? forced) (fx> (length forced) 0))
        (escape! (list (cons 'mode 'forced-span-short-circuit)
                       (cons 'tokens forced)
                       (cons 'dram-bytes 0)))
        ctx))))

(define-composed-pipeline EpistemicServingPipeline.
  (feature: 'epistemic-composed-serving-pipeline)
  (implementation: 'vsync-dfa-shortcircuit-stratum-srfi226-pipeline)
  (stages: VsyncAdmissionStage.
           ByteDfaForcedShortCircuitStage.
           StratumMarginExitStage.))

;; ============================================================================
;; 4. Concrete `EpistemicDecodeBridgeIface` Runtime Adapter
;; ============================================================================

(defstruct runtime-epistemic-decode-bridge
  ((name : :symbol))
  final: #t)

(implement EpistemicDecodeBridgeIface runtime-epistemic-decode-bridge
  (rank-closed-set!
    (lambda (_self ranker-core ops dfa tok vocab-size dfa-state max-out out-s32 temp seed)
      (let-values (((k best-sc second-sc)
                    (byte-dfa-rank-closed-set-candidates!
                      ranker-core ops dfa tok vocab-size dfa-state max-out out-s32 temp seed)))
        (vector k best-sc second-sc))))
  (fold-panels
    (lambda (_self slots recurrent? max-batch)
      (fold-disjoint-decision-panels slots recurrent? max-batch)))
  (pairwise-disjoint?
    (lambda (_self panel)
      (panel-pairwise-disjoint? panel)))
  (activate-bundle!
    (lambda (_self)
      (activate-epistemic-decode-bridge-bundle!))))

(def (make-epistemic-decode-bridge-iface (name : :symbol := 'runtime-epistemic-decode-bridge))
  (EpistemicDecodeBridgeIface (make-runtime-epistemic-decode-bridge name)))

(def default-epistemic-decode-bridge-iface
  (make-epistemic-decode-bridge-iface))
