;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime `EMUU-KV` x `S2` Holographic Lookahead Co-Routing & Zero-Serialization
;;; Proof-Carrying Online Super-Wave Self-Evolution Feature
;;; (`runtime/emmu-kv/features/holographic-evolution/objects.ss`).
;;;
;;; Unifies across all EDVM dimensions with ZERO new C11 primitives:
;;;   1. `(emmu +sgpt-plasticity)`: `L0` Morphism TLB short-circuit (`0` GPU wakes)
;;;      + `SGPT` cut resolution + `DRed` defeat sync + `SI-Plasticity` consolidation;
;;;   2. `HolographicCoroutingEvolutionEngine.`: Plane-0 `<= 128 B` clause
;;;      expert-affinity holograms overlapping cold `S2` expert DMA behind compute
;;;      (`DRed`-fenced, dual-epoch-exact, Base-Core `[0 .. baseCoreCap)` protected);
;;;   3. Live Lake-locked `FormalProofKernelCap.` (`LeanPoo`): zero-serialization
;;;      in-process `attestDigest` TOCTOU lock + `O(1)` `1/5` `closePending`
;;;      selective recertification + turn-quiescent atomic seqlock catalog swap;
;;;   4. `(emmu +epistemic-federation)`: ingests verified cross-architecture
;;;      evolution cartridges from the `32 MiB` staging ring straight into the
;;;      turn-quiescent Super-Wave evolution catalog;
;;;   5. Lock-free 128B `still` telemetry sink (`still-telemetry-sink`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-entry-page-id)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-bank-epoch)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/objects
                 sgpt-plasticity-runtime
                 sgpt-plasticity-runtime-plasticity-bank
                 sgpt-plasticity-runtime-resolve-or-short-circuit!
                 sgpt-plasticity-runtime-dred-defeat!
                 sgpt-plasticity-runtime-consolidate-cone!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-federation/objects
                 epistemic-federation-runtime
                 epistemic-federation-receive-and-mount!)
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-federation
                 fed-ingress-verdict-verdict))

(export
  (struct-out holographic-evolution-runtime)
  default-holographic-evolution-telemetry-sink
  holographic-evolution-metrics
  reset-holographic-evolution-metrics!
  holographic-evolution-runtime-create
  holographic-evolution-register-clause-hologram!
  holographic-evolution-resolve-and-coroute!
  holographic-evolution-dred-defeat-sync!
  holographic-evolution-consolidate-and-bump!
  holographic-evolution-enter-wave!
  holographic-evolution-exit-wave!
  holographic-evolution-propose-superwave-swap!
  holographic-evolution-federated-evolve-superwave!
  holographic-evolution-active-entry
  holographic-evolution-stats
  EmmuHolographicEvolutionExports
  EnableEmmuHolographicEvolution)

(declare (block) (standard-bindings) (extended-bindings))

(def +holo-evo-telemetry-slots+
  '((l0-short-circuits         . 0)
    (coroute-prefetches-ok     . 1)
    (coroute-zombies-blocked   . 2)
    (coroute-basecore-blocked  . 3)
    (coroute-wall-us-saved     . 4)
    (superwave-swaps-committed . 5)
    (superwave-toctou-blocked  . 6)
    (superwave-midwave-blocked . 7)))

(def default-holographic-evolution-telemetry-sink
  (make-still-telemetry-sink
    8
    '(holo-l0-short-circuits
      holo-coroute-prefetches-ok
      holo-coroute-zombies-blocked
      holo-coroute-basecore-blocked
      holo-coroute-wall-us-saved
      holo-superwave-swaps-committed
      holo-superwave-toctou-blocked
      holo-superwave-midwave-blocked)))

(def (%inc-he-metric! (slot : :fixnum) (delta : :fixnum)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-holographic-evolution-telemetry-sink slot delta))
  (void))

(def (%ref-he-metric (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-holographic-evolution-telemetry-sink slot)))
    s))

(def (holographic-evolution-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ref-he-metric (cdr kv))))
       +holo-evo-telemetry-slots+))

(def (reset-holographic-evolution-metrics!) => :void
  (telemetry-sink-reset! default-holographic-evolution-telemetry-sink)
  (void))

(defstruct holographic-evolution-runtime
  ((corouting-index   : holo-corouting-index)
   (superwave-catalog : quiescent-superwave-catalog)
   (sgpt-runtime      : :t)   ;; optional `sgpt-plasticity-runtime`
   (fed-runtime       : :t))  ;; optional `epistemic-federation-runtime`
  final: #t)

(def (holographic-evolution-runtime-create
       (initial-model-epoch 1)
       (initial-plasticity-epoch 0)
       (base-core-cap 16)
       (total-s2-slots 64)
       (initial-recipe-tag 'baseline-fused-layer)
       (initial-waves 12)
       (initial-sram 131072)
       (sgpt-rt #f)
       (fed-rt #f))
  (let ((init-pep (if sgpt-rt
                    (si-plasticity-bank-epoch (sgpt-plasticity-runtime-plasticity-bank sgpt-rt))
                    initial-plasticity-epoch)))
    (make-holographic-evolution-runtime
      (holo-index-create initial-model-epoch init-pep
                         base-core-cap total-s2-slots)
      (superwave-catalog-create initial-recipe-tag initial-waves initial-sram)
      sgpt-rt
      fed-rt)))

(def (holographic-evolution-register-clause-hologram!
       (rt : holographic-evolution-runtime)
       (clause-id : :fixnum)
       (expert-ids : :list)
       (hologram-bytes 64)
       (staged-expert-bytes 262144)
       (requested-slot -1)
       (model-epoch-override -1)
       (plasticity-epoch-override -1))
  (holo-index-register-hologram!
    (holographic-evolution-runtime-corouting-index rt)
    clause-id expert-ids hologram-bytes staged-expert-bytes
    requested-slot model-epoch-override plasticity-epoch-override))

;; Unified cut-resolution + holographic `S2` lookahead co-routing:
;;   - When `sgpt-rt` is attached, first runs `L0` Morphism TLB short-circuit +
;;     `SGPT` page-table cut resolution (`0` GPU wakes on `L0` hit).
;;   - For faulted `SGPT` pages (or explicit `clause-ids`), plans overlapped
;;     `DRed`-fenced, dual-epoch-exact, Base-Core-protected `S2` cold-expert DMA.
;; Returns `(values mode payload-or-pages corouting-plan-or-#f)`.
(def (holographic-evolution-resolve-and-coroute!
       (rt : holographic-evolution-runtime)
       (clause-ids : :list)
       (compute-window-us : :fixnum)
       (per-hint-dma-us : :fixnum)
       (residual-dma-us : :fixnum)
       (l0-key-sym #f)
       (l0-fwht-lanes #f)
       (l0-input #f)
       (q-vec #f)
       (gram-res 0)
       (v-max 0)
       (delta-tol 0)
       (tau-fault 0.0)
       (fault-cap 16))
  (let ((sgpt-rt (holographic-evolution-runtime-sgpt-runtime rt))
        (idx     (holographic-evolution-runtime-corouting-index rt)))
    (if (and sgpt-rt l0-key-sym l0-fwht-lanes q-vec)
      (let-values (((mode val _gpu-wakes _pruned _zombies)
                    (sgpt-plasticity-runtime-resolve-or-short-circuit!
                      sgpt-rt l0-key-sym l0-fwht-lanes l0-input q-vec
                      gram-res v-max delta-tol tau-fault fault-cap)))
        (cond
          ((eq? mode 'l0-morphism-hit)
           (%inc-he-metric! 0 1)
           (values 'l0-morphism-hit val #f))
          (else
           (let* ((resolved-cids (if (and (list? val) (not (null? val)))
                                   (map sgpt-page-entry-page-id val)
                                   clause-ids))
                  (plan          (holo-index-plan-lookahead-prefetches!
                                   idx resolved-cids compute-window-us
                                   per-hint-dma-us residual-dma-us)))
             (%inc-he-metric! 1 (length (holo-corouting-plan-admitted-descriptors plan)))
             (%inc-he-metric! 2 (holo-corouting-plan-rejected-zombies plan))
             (%inc-he-metric! 3 (holo-corouting-plan-rejected-base-core plan))
             (%inc-he-metric! 4 (holo-corouting-plan-saved-wall-us plan))
             (values mode val plan)))))
      (let ((plan (holo-index-plan-lookahead-prefetches!
                    idx clause-ids compute-window-us per-hint-dma-us residual-dma-us)))
        (%inc-he-metric! 1 (length (holo-corouting-plan-admitted-descriptors plan)))
        (%inc-he-metric! 2 (holo-corouting-plan-rejected-zombies plan))
        (%inc-he-metric! 3 (holo-corouting-plan-rejected-base-core plan))
        (%inc-he-metric! 4 (holo-corouting-plan-saved-wall-us plan))
        (values 'coroute-direct clause-ids plan)))))

;; Atomically retracts a `DRed`-defeated clause across BOTH the Plane-0
;; hologram index and attached `SGPT` page table (`0` zombie mounts + `0` zombie DMA).
(def (holographic-evolution-dred-defeat-sync! (rt : holographic-evolution-runtime)
                                              (clause-id : :fixnum)) => :boolean
  (let* ((idx     (holographic-evolution-runtime-corouting-index rt))
         (sgpt-rt (holographic-evolution-runtime-sgpt-runtime rt))
         (h-ok?   (holo-index-dred-retract-clause! idx clause-id)))
    (when sgpt-rt
      (sgpt-plasticity-runtime-dred-defeat! sgpt-rt clause-id))
    h-ok?))

;; Consolidates a `SI-Plasticity` cone via live `LeanPoo` and synchronizes the
;; bumped `plasticity-epoch` into the Plane-0 holographic co-routing index.
(def (holographic-evolution-consolidate-and-bump!
       (rt : holographic-evolution-runtime)
       cone
       (quiescent? : :boolean)
       (ascent-ok? : :boolean)
       (base-untouched? : :boolean)
       (risk-mnats : :fixnum))
  (let ((sgpt-rt (holographic-evolution-runtime-sgpt-runtime rt))
        (idx     (holographic-evolution-runtime-corouting-index rt)))
    (if sgpt-rt
      (let-values (((ok? new-ep cert-mask)
                    (sgpt-plasticity-runtime-consolidate-cone!
                      sgpt-rt cone quiescent? ascent-ok?
                      base-untouched? risk-mnats)))
        (when ok?
          (holo-index-bump-plasticity-epoch! idx))
        (values ok? new-ep cert-mask))
      (let ((new-ep (holo-index-bump-plasticity-epoch! idx)))
        (values #t new-ep +holo-full-obligation-mask+)))))

(def (holographic-evolution-enter-wave! (rt : holographic-evolution-runtime)) => :fixnum
  (superwave-catalog-enter-wave! (holographic-evolution-runtime-superwave-catalog rt)))

(def (holographic-evolution-exit-wave! (rt : holographic-evolution-runtime)) => :fixnum
  (superwave-catalog-exit-wave! (holographic-evolution-runtime-superwave-catalog rt)))

(def (holographic-evolution-propose-superwave-swap!
       (rt : holographic-evolution-runtime)
       (proposal : superwave-candidate-proposal)) => superwave-swap-verdict
  (let* ((cat (holographic-evolution-runtime-superwave-catalog rt))
         (v   (superwave-catalog-propose-and-swap! cat proposal)))
    (cond
      ((superwave-swap-verdict-admitted? v)
       (%inc-he-metric! 5 1))
      ((eq? (superwave-swap-verdict-reason v) 'toctou-or-ipc-rejected)
       (%inc-he-metric! 6 1))
      ((eq? (superwave-swap-verdict-reason v) 'midwave-non-quiescent-rejected)
       (%inc-he-metric! 7 1)))
    v))

;; Bridges `(emmu +epistemic-federation)` directly into online Super-Wave
;; self-evolution: harvests & verifies a cross-architecture cartridge from the
;; `32 MiB` staging ring, then feeds the verified recipe into turn-quiescent
;; `LeanPoo`-certified catalog swap (`0` TOCTOU, `0` mid-wave tearing).
(def (holographic-evolution-federated-evolve-superwave!
       (rt : holographic-evolution-runtime)
       (lane : :symbol)
       (arena-offset : :fixnum)
       (frame-bytes : :fixnum)
       (peer-id : :symbol)
       (local-step-risk-mnats : :fixnum)
       (cross-silicon-penalty-mnats : :fixnum)
       (stake-bond : :fixnum)
       (ascent-ok? : :boolean)
       (observed-diff-milli : :fixnum)
       (margin-milli : :fixnum)
       (proposal : superwave-candidate-proposal)) => superwave-swap-verdict
  (let ((fed-rt (holographic-evolution-runtime-fed-runtime rt)))
    (if (not fed-rt)
      (make-superwave-swap-verdict #f 'federation-runtime-absent "" 0 0 0 0)
      (let* ((fed-verdict (epistemic-federation-receive-and-mount!
                            fed-rt lane arena-offset frame-bytes peer-id
                            local-step-risk-mnats cross-silicon-penalty-mnats
                            stake-bond ascent-ok? observed-diff-milli margin-milli))
             (vs          (fed-ingress-verdict-verdict fed-verdict)))
        (if (not (eq? vs 'mount-tier0-zero-gpu))
          (make-superwave-swap-verdict #f vs "" 0 0 0 0)
          (holographic-evolution-propose-superwave-swap! rt proposal))))))

(def (holographic-evolution-active-entry (rt : holographic-evolution-runtime))
  => superwave-catalog-entry
  (superwave-catalog-read-consistent
    (holographic-evolution-runtime-superwave-catalog rt)))

(def (holographic-evolution-stats (rt : holographic-evolution-runtime)) => :list
  (list (cons 'corouting (holo-index-stats (holographic-evolution-runtime-corouting-index rt)))
        (cons 'catalog   (superwave-catalog-stats (holographic-evolution-runtime-superwave-catalog rt)))
        (cons 'metrics   (holographic-evolution-metrics))))

(def EmmuHolographicEvolutionExports
  (.o feature: 'holographic-evolution
      engine-proto: HolographicCoroutingEvolutionEngine.
      create-runtime: holographic-evolution-runtime-create
      register-clause-hologram!: holographic-evolution-register-clause-hologram!
      resolve-and-coroute!: holographic-evolution-resolve-and-coroute!
      dred-defeat-sync!: holographic-evolution-dred-defeat-sync!
      consolidate-and-bump!: holographic-evolution-consolidate-and-bump!
      enter-wave!: holographic-evolution-enter-wave!
      exit-wave!: holographic-evolution-exit-wave!
      propose-superwave-swap!: holographic-evolution-propose-superwave-swap!
      federated-evolve-superwave!: holographic-evolution-federated-evolve-superwave!
      active-entry: holographic-evolution-active-entry
      stats: holographic-evolution-stats
      metrics: holographic-evolution-metrics
      reset-metrics!: reset-holographic-evolution-metrics!))

(def (EnableEmmuHolographicEvolution super)
  (if (object? super)
    (.o (:: @ super)
        holographic-evolution: EmmuHolographicEvolutionExports)
    (.o holographic-evolution: EmmuHolographicEvolutionExports)))
