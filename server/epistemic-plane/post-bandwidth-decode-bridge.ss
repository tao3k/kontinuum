;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Post-Bandwidth Live Decode & Serving Control-Plane Bridge
;;; (`server/epistemic-plane/post-bandwidth-decode-bridge.ss`).
;;;
;;; Unifies four pure-Scheme, zero-FFI Post-Bandwidth control-plane bridges
;;; implementing `AlgorithmContract` with canonical Feature & Implementation names:
;;;   1. `ByteDfaEpistemicHookAdapter.`   — Bridges compiled Byte-DFA grammars
;;;      (`|O(C)| = 1` forced spans + `2 <= |C| <= 16` closed sets) directly into
;;;      `PostBandwidthDecodeOrchestrator.` and `draft-provider`.
;;;   2. `DisjointDecisionPanelFolder.`   — Folds mutually disjoint structural
;;;      bifurcations (`disjoint-panel-foldable?`, `dep-depth <= 1`) into
;;;      coalesced waves (`B <= 4` recurrent GDN/HC, `B <= 16` pure attention).
;;;   3. `VsyncPreWaveAdmissionGuard.`    — Pre-wave 120Hz `FrameQuantumBank`
;;;      admission + zero-spin cooperative `(thread-yield!)` guard (`[800, 1500] us`,
;;;      `ui-headroom >= 5333 us`, `No-Allocate` SLC bypass).
;;;   4. `CeilingNineStratumExitBridge.`  — Margin-certified depth-adaptive early-
;;;      exit gate (`margin > 2 * remBound`, `check-us <= 40`, recurrent sync barrier).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO spin-wait loops.

(import :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defmethod .defmethod-bundle)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/runtime/decode/continuation-batch
        :tao3k/kontinuum/runtime/decode/post-bandwidth-orchestrator)

(export
  ;; 1. Byte-DFA -> PostBandwidthDecodeOrchestrator & Closed-Set Ranker Adapter
  ByteDfaEpistemicHookAdapter.
  make-byte-dfa-epistemic-hooks
  byte-dfa-rank-closed-set-candidates!
  ;; 2. Disjoint-Footprint Structural Decision Panel Folder
  DisjointDecisionPanelFolder.
  (struct-out structural-bifurcation-slot)
  (struct-out folded-decision-panel)
  panel-pairwise-disjoint?
  fold-disjoint-decision-panels
  ;; 3. Pre-Wave 120Hz VSync Micro-Quantum Admission Guard
  VsyncPreWaveAdmissionGuard.
  (struct-out vsync-pre-wave-guard)
  vsync-pre-wave-guard-create
  default-vsync-pre-wave-guard
  vsync-pre-wave-begin-frame!
  vsync-pre-wave-admit!
  vsync-pre-wave-telemetry
  ;; 4. Margin-Certified Depth-Adaptive Stratum Early-Exit Bridge
  CeilingNineStratumExitBridge.
  stratum-margin-certified-early-exit?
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
  default-post-bandwidth-telemetry-sink
  PostBandwidthTelemetryCollector.
  post-bandwidth-bridge-tags-bundle
  activate-post-bandwidth-bridge-bundle!
  VsyncAdmissionStage.
  ByteDfaForcedShortCircuitStage.
  StratumMarginExitStage.
  PostBandwidthServingPipeline.)

;; ============================================================================
;; 1. Byte-DFA -> PostBandwidthDecodeOrchestrator & Closed-Set L2 Ranker Adapter
;; ============================================================================

;; Rank up to `max-out` top legal candidate tokens out of a closed DFA candidate
;; set (`2 <= deg <= 16`) using P-Core L2 `latent-propagator-rank-closed-set`
;; (`0.0 GB/s` DRAM) without altering the legal candidate set.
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
            ;; Score the full closed set via L2 micro-propagator, place winner first,
            ;; and greedily extract up to `lim` distinct legal candidates by score.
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
                      ;; Compact `rem` in-place removing `chosen`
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
;; Keeps a synchronized causal DFA state cursor across every emitted token:
;;   - When `|O(C)| = 1`: extracts contiguous forced spans via `byte-dfa-jump-forward-s32!`
;;     on P-Core (`0` neural verify passes, `0 B` DRAM!).
;;   - When `2 <= |O(C)| <= 16`: supplies exact closed-set legal `s32vector` to Tier-2 L2 ranker!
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
  (let* ((state-box (box start-state))
         (jbuf      (make-s32vector (fxmax 1 (fxmin 64 max-forced-chunk)) 0))
         (meta      (make-s32vector 2 0))
         (cbuf      (make-s32vector 16 0))
         (advance-token!
          (lambda (tid)
            (let ((st (unbox state-box)))
              (when (and dfa tok (fx>= st 0) (fx>= tid 0)
                         (or (fx< eos-id 0) (not (fx= tid eos-id))))
                (let ((ns (byte-dfa-step-token ops dfa tok st tid)))
                  (when (fx>= ns 0)
                    (set-box! state-box ns)))))))
         (reset-state!
          (lambda ((st : :fixnum := start-state))
            (set-box! state-box st)))
         (get-state
          (lambda () (unbox state-box)))
         (forced-span-fn
          (lambda (_cur-tok _emitted)
            (let ((st (unbox state-box)))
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
;; 2. Ceiling IV Disjoint-Footprint Structural Decision Panel Folder
;; ============================================================================

;; One pending structural bifurcation slot (e.g. JSON sibling field or AST edit hunk).
(defstruct structural-bifurcation-slot
  ((slot-id       : :fixnum)
   (read-mask     : :fixnum)
   (write-mask    : :fixnum)
   (dep-depth     : :fixnum)
   (legal-choices : :fixnum)
   (payload       : :t))
  transparent: #t
  final: #t)

;; One coalesced wave of mutually disjoint structural bifurcations (`0` RAW/WAR/WAW hazards).
(defstruct folded-decision-panel
  ((slots                  : :list)
   (batch-size             : :fixnum)
   (union-read-mask        : :fixnum)
   (union-write-mask       : :fixnum)
   (wave-compression-ratio : :flonum))
  transparent: #t
  final: #t)

(def (%slot-disjoint-from-all? (cand : structural-bifurcation-slot) (existing : :list)) => :boolean
  (if (fx> (structural-bifurcation-slot-dep-depth cand) 1)
    #f
    (let ((cr (structural-bifurcation-slot-read-mask cand))
          (cw (structural-bifurcation-slot-write-mask cand))
          (cd (structural-bifurcation-slot-dep-depth cand)))
      (let lp ((xs existing))
        (if (null? xs)
          #t
          (let* ((o  (:- (car xs) structural-bifurcation-slot))
                 (or-m (structural-bifurcation-slot-read-mask o))
                 (ow-m (structural-bifurcation-slot-write-mask o))
                 (od   (fxmax cd (structural-bifurcation-slot-dep-depth o))))
            (if (disjoint-panel-foldable? cr cw or-m ow-m od)
              (lp (cdr xs))
              #f)))))))

;; Exhaustive pairwise hazard verifier (`0` RAW / WAR / WAW hazards, `dep-depth <= 1`).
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

;; Greedily fold a list of pending `structural-bifurcation-slot`s into the minimum
;; number of hazard-free `folded-decision-panel` waves strictly honoring:
;;   - `B <= 4` on recurrent GDN/HC models (pure-FP32 `mv4` exactness ceiling)
;;   - `B <= 16` on pure attention/MoE models (120Hz VSync width ceiling)
;;   - Pairwise `disjoint-panel-foldable?` (`write-a & read-b == 0`, `write-b & read-a == 0`,
;;     `write-a & write-b == 0`, `dep-depth <= 1`) on every packed panel.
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
;; 3. Pre-Wave 120Hz VSync Micro-Quantum Admission Guard (Zero Spin-Wait)
;; ============================================================================

(defstruct vsync-pre-wave-guard
  ((mu             : :t)
   (bank           : frame-quantum-bank)
   (admitted-waves : :t)
   (yielded-waves  : :t)
   (deferred-waves : :t)
   (fg-us-granted  : :t)
   (bg-us-denied   : :t))
  final: #t)

(def (vsync-pre-wave-guard-create)
  (make-vsync-pre-wave-guard
    (make-mutex 'vsync-pre-wave-guard)
    (frame-quantum-bank-create)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def %default-vsync-guard (vsync-pre-wave-guard-create))
(def (default-vsync-pre-wave-guard) %default-vsync-guard)

(def (vsync-pre-wave-begin-frame! (g : vsync-pre-wave-guard)
                                  (fg-waiting : :fixnum := 0)
                                  (host-pressure : :fixnum := 0)) => :fixnum
  (let ((mu (vsync-pre-wave-guard-mu g))
        (bk (vsync-pre-wave-guard-bank g)))
    (mutex-lock! mu)
    (frame-bank-reset-tick! bk fg-waiting host-pressure)
    (let ((ep (frame-quantum-bank-frame-epoch bk)))
      (mutex-unlock! mu)
      ep)))

;; Invoked BEFORE submitting an L3 GPU wave.
;; Enforces `[800, 1500] us` Pareto micro-quantum clamping, `FrameQuantumBank`
;; admission (`fg + bg <= 4000 us`, `ui-headroom >= 5333 us`), `No-Allocate` SLC
;; bypass, and cooperative `(thread-yield!)` on `> 15%` jitter (`0` spin-wait cores!).
;; Returns `(values admitted? clamped-slice-us yielded? no-allocate-slc?)`.
(def (vsync-pre-wave-admit! (g : vsync-pre-wave-guard)
                            (est-slice-us : :fixnum)
                            (last-slice-us : :fixnum := 0)
                            (foreground? : :boolean := #t))
  (let ((mu (vsync-pre-wave-guard-mu g))
        (bk (vsync-pre-wave-guard-bank g))
        (clamped (clamp-vsync-slice-us (fxmax 1 est-slice-us))))
    (mutex-lock! mu)
    (let-values (((granted yld?)
                  (vsync-admit-slice-or-yield!
                    bk clamped last-slice-us clamped (not foreground?))))
      (mutex-unlock! mu)
      (let ((ok? (fx> granted 0)))
        (when yld?
          (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-yielded-waves g) 1 (memory-order relaxed))
          (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 1 1))
        (if ok?
          (begin
            (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-admitted-waves g) 1 (memory-order relaxed))
            (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 0 granted)
            (when foreground?
              (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-fg-us-granted g) granted (memory-order relaxed))))
          (begin
            (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-deferred-waves g) 1 (memory-order relaxed))
            (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 2 1)
            (unless foreground?
              (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-bg-us-denied g) 1 (memory-order relaxed)))))
        (values ok? granted yld? (.@ VsyncParetoMicroQuantumScheduler. no-allocate-slc?))))))

(def (vsync-pre-wave-telemetry (g : vsync-pre-wave-guard))
  (let ((bk (vsync-pre-wave-guard-bank g)))
    (list (cons 'admitted-waves (atomic-fxbox-ref (vsync-pre-wave-guard-admitted-waves g) (memory-order acquire)))
          (cons 'yielded-waves  (atomic-fxbox-ref (vsync-pre-wave-guard-yielded-waves g) (memory-order acquire)))
          (cons 'deferred-waves (atomic-fxbox-ref (vsync-pre-wave-guard-deferred-waves g) (memory-order acquire)))
          (cons 'fg-us-granted  (atomic-fxbox-ref (vsync-pre-wave-guard-fg-us-granted g) (memory-order acquire)))
          (cons 'bg-us-denied   (atomic-fxbox-ref (vsync-pre-wave-guard-bg-us-denied g) (memory-order acquire)))
          (cons 'ui-headroom-us (frame-bank-ui-headroom-us bk))
          (cons 'spin-wait-cores 0)
          (cons 'no-allocate-slc? (.@ VsyncParetoMicroQuantumScheduler. no-allocate-slc?)))))

(.def (VsyncPreWaveAdmissionGuard. self [AlgorithmEngineBase.])
  feature-name:        'vsync-pre-wave-micro-quantum-guard
  implementation-name: 'frame-quantum-bank-zero-spin-pre-wave-admission-guard
  zero-ulp-exact?:     #t
  admit!:              vsync-pre-wave-admit!
  begin-frame!:        vsync-pre-wave-begin-frame!
  telemetry:           vsync-pre-wave-telemetry)

;; ============================================================================
;; 4. Ceiling IX Margin-Certified Stratum Depth-Adaptive Early-Exit Bridge
;; ============================================================================

(def %stratum-exit-probes    (make-atomic-fxbox 0))
(def %stratum-exit-certified (make-atomic-fxbox 0))
(def %stratum-exit-rec-block (make-atomic-fxbox 0))

(def (reset-stratum-early-exit-telemetry!) => :void
  (atomic-fxbox-set! %stratum-exit-probes 0 (memory-order release))
  (atomic-fxbox-set! %stratum-exit-certified 0 (memory-order release))
  (atomic-fxbox-set! %stratum-exit-rec-block 0 (memory-order release))
  (void))

(def (stratum-margin-certified-early-exit? (layer : :fixnum)
                                           (total-layers : :fixnum)
                                           (top1-logit : :flonum)
                                           (top2-logit : :flonum)
                                           (rem-lipschitz-bound : :flonum)
                                           (recurrent? : :boolean)
                                           (recurrent-sync-layer : :fixnum)
                                           (check-overhead-us : :fixnum := 15)
                                           (slice-us : :fixnum := 1200)) => :boolean
  (atomic-fxbox-fetch-add! %stratum-exit-probes 1 (memory-order relaxed))
  (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 3 1)
  (when (and recurrent? (fx< layer recurrent-sync-layer))
    (atomic-fxbox-fetch-add! %stratum-exit-rec-block 1 (memory-order relaxed))
    (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 5 1))
  (let* ((tail-rec-delta (if (and recurrent? (fx< layer recurrent-sync-layer))
                           (fx- recurrent-sync-layer layer)
                           0))
         (ok? (margin-certified-depth-exit-admissible?
                layer total-layers top1-logit top2-logit rem-lipschitz-bound
                recurrent? recurrent-sync-layer tail-rec-delta check-overhead-us slice-us)))
    (when ok?
      (atomic-fxbox-fetch-add! %stratum-exit-certified 1 (memory-order relaxed))
      (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 4 1))
    ok?))

(def (stratum-early-exit-telemetry)
  (list (cons 'probes          (atomic-fxbox-ref %stratum-exit-probes (memory-order acquire)))
        (cons 'certified-exits (atomic-fxbox-ref %stratum-exit-certified (memory-order acquire)))
        (cons 'recurrent-barrier-blocks
              (atomic-fxbox-ref %stratum-exit-rec-block (memory-order acquire)))))

(.def (CeilingNineStratumExitBridge. self [AlgorithmEngineBase.])
  feature-name:        'margin-certified-stratum-depth-exit
  implementation-name: 'lipschitz-margin-recurrent-barrier-stratum-exit-gate
  zero-ulp-exact?:     #t
  admissible?:         stratum-margin-certified-early-exit?
  telemetry:           stratum-early-exit-telemetry)

;; ============================================================================
;; 5. Unified Std.Types + Std.Telemetry + Std.Contracts + Std.Pipelines Bridge
;; ============================================================================

;; Compile-time 128B cache-line-aligned immortal `still` wave metrics slab
(define-still-slab-schema epistemic-wave-metrics
  (feature: 'post-bandwidth-wave-metrics-slab)
  (implementation: 'compiled-cacheline-isolated-still-wave-metrics-slab)
  (cacheline-bytes: 128)
  (fields:
    (forced-tokens   20)
    (closed-set-ranks 20)
    (vsync-granted-us 20)
    (stratum-exits   20)))

;; Shared 128B-isolated `Std.Telemetry` sink wired into VSync & Stratum hooks
;; Slot indices: 0=vsync-admitted, 1=vsync-yielded, 2=vsync-deferred,
;;               3=stratum-probes, 4=stratum-certified, 5=stratum-recurrent-blocks,
;;               6=forced-span-tokens, 7=closed-set-l2-ranks
(def default-post-bandwidth-telemetry-sink
  (make-still-telemetry-sink
    12
    '(vsync-admitted vsync-yielded vsync-deferred
      stratum-probes stratum-certified stratum-recurrent-blocks
      forced-span-tokens closed-set-l2-ranks)))

(.def (PostBandwidthTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'post-bandwidth-serving-telemetry
  implementation-name: 'still-slab-backed-post-bandwidth-serving-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-post-bandwidth-telemetry-sink)

;; Open CLOS-MOP capabilities, fail-closed guards & 2-arg regime dispatch
(.defmethod (engine-capabilities (e (prototype ByteDfaEpistemicHookAdapter.)))
  (qualifier policy-append)
  '(forced-span-bypass closed-set-l2-ranking zero-dram-dfa-jump))

(.defmethod (engine-capabilities (e (prototype DisjointDecisionPanelFolder.)))
  (qualifier policy-append)
  '(disjoint-footprint-panel-folding b4-recurrent-coalescing))

(.defmethod (engine-capabilities (e (prototype VsyncPreWaveAdmissionGuard.)))
  (qualifier policy-append)
  '(vsync-micro-quantum-guard zero-spin-yield no-allocate-slc))

(.defmethod (engine-capabilities (e (prototype CeilingNineStratumExitBridge.)))
  (qualifier policy-append)
  '(lipschitz-margin-early-exit fail-closed-recurrent-barrier))

(.defmethod (engine-contract-admissible? (e (prototype VsyncPreWaveAdmissionGuard.)) ctx)
  (qualifier (contract-and))
  (let ((hr (and (list? ctx) (assq 'ui-headroom-us ctx))))
    (or (not hr) (fx>= (cdr hr) 5333))))

(.defmethod (engine-contract-admissible? (e (prototype CeilingNineStratumExitBridge.)) ctx)
  (qualifier (contract-and))
  (if (not (list? ctx))
    #t
    (let ((rec? (let ((p (assq 'recurrent? ctx))) (and p (cdr p))))
          (lyr  (let ((p (assq 'layer ctx))) (if p (cdr p) 0)))
          (sync (let ((p (assq 'recurrent-sync-layer ctx))) (if p (cdr p) 0))))
      (or (not rec?) (fx>= lyr sync)))))

(.defmethod (engine-specialize (e (prototype ByteDfaEpistemicHookAdapter.))
                               (r (prototype PostBandwidthServingRegime.)))
  '((engine . byte-dfa-forced-first-epistemic-adapter)
    (regime . post-bandwidth)
    (strategy . zero-dram-forced-span-and-closed-set-l2)))

(.defmethod (engine-specialize (e (prototype CeilingNineStratumExitBridge.))
                               (r (prototype RecurrentBarrierServingRegime.)))
  '((engine . margin-certified-stratum-depth-exit)
    (regime . recurrent-barrier)
    (strategy . strict-recurrent-sync-layer-floor)))

(.defmethod-bundle post-bandwidth-bridge-tags-bundle +std-contract-protocol+
  (.defmethod (engine-extension-tags (e (prototype ByteDfaEpistemicHookAdapter.)))
    (qualifier policy-append)
    '(dfa-forced-first))
  (.defmethod (engine-extension-tags (e (prototype VsyncPreWaveAdmissionGuard.)))
    (qualifier policy-append)
    '(vsync-120hz-zero-spin))
  (.defmethod (engine-extension-tags (e (prototype CeilingNineStratumExitBridge.)))
    (qualifier policy-append)
    '(stratum-lipschitz-exit)))

(def (activate-post-bandwidth-bridge-bundle!) => :boolean
  (activate-contract-bundle-once!
    'post-bandwidth-bridge-tags
    engine-extension-tags$clos-generic
    post-bandwidth-bridge-tags-bundle))

;; Composable `Std.Pipelines` serving stages + SRFI-226 short-circuit pipeline
(define-pipeline-stage VsyncAdmissionStage. (GuardStageMixin.)
  (feature: 'vsync-pre-wave-pipeline-stage)
  (implementation: 'guard-stage-frame-quantum-bank-admission)
  (stage-name: 'vsync-pre-wave-admission)
  (guard: (ctx)
    (let ((hr (and (list? ctx) (assq 'ui-headroom-us ctx))))
      (or (not hr) (fx>= (cdr hr) 5333))))
  (step: (ctx _escape!)
    (let* ((est (or (and (list? ctx) (let ((p (assq 'est-slice-us ctx))) (and p (cdr p)))) 1200))
           (clamped (clamp-vsync-slice-us (fxmax 1 est))))
      (cons (cons 'clamped-slice-us clamped) (if (list? ctx) ctx '())))))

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

(define-pipeline-stage StratumMarginExitStage. (ObservabilityStageMixin.)
  (feature: 'stratum-margin-exit-pipeline-stage)
  (implementation: 'lipschitz-margin-recurrent-safe-stage)
  (stage-name: 'stratum-margin-exit)
  (step: (ctx _escape!)
    (let* ((lyr  (or (and (list? ctx) (let ((p (assq 'layer ctx))) (and p (cdr p)))) 24))
           (tot  (or (and (list? ctx) (let ((p (assq 'total-layers ctx))) (and p (cdr p)))) 40))
           (t1   (or (and (list? ctx) (let ((p (assq 'top1-logit ctx))) (and p (cdr p)))) 12.0))
           (t2   (or (and (list? ctx) (let ((p (assq 'top2-logit ctx))) (and p (cdr p)))) 2.0))
           (rem  (or (and (list? ctx) (let ((p (assq 'rem-bound ctx))) (and p (cdr p)))) 1.5))
           (rec? (and (list? ctx) (let ((p (assq 'recurrent? ctx))) (and p (cdr p))) #t))
           (sync (or (and (list? ctx) (let ((p (assq 'recurrent-sync-layer ctx))) (and p (cdr p)))) 24))
           (ok?  (stratum-margin-certified-early-exit? lyr tot t1 t2 rem rec? sync)))
      (cons (cons 'stratum-early-exit? ok?) (if (list? ctx) ctx '())))))

(define-composed-pipeline PostBandwidthServingPipeline.
  (feature: 'post-bandwidth-composed-serving-pipeline)
  (implementation: 'vsync-dfa-shortcircuit-stratum-srfi226-pipeline)
  (stages: VsyncAdmissionStage.
           ByteDfaForcedShortCircuitStage.
           StratumMarginExitStage.))
