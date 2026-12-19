;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
;;; Feature:   Typed Compile-Time Certified Algebraic Effect Bus for the
;;;            Entropy-Driven Span-First Pure-Scheme Continuation Serving Kernel.
;;;
;;; Compiles all serving-plane control flow into typed algebraic effects over
;;; `with-certified-effects` (compile-time Koka `KUse` lattice specialization):
;;;   1. `emit-span`      ('tail-resumptive, 0 continuation capture)
;;;   2. `resolve-span`   ('tail-resumptive, 0 continuation capture)
;;;   3. `entropy-gate`   ('tail-resumptive, 0 continuation capture)
;;;   4. `acquire-lease`  ('tail-resumptive, 0 continuation capture)
;;;   5. `await-gpu-wave` ('one-shot CAS-linear SRFI-226 continuation suspend)
;;;   6. `fork-actor`     ('multi-shot COW continuation clone + actor nursery)
;;;   7. `abort-turn`     ('abort-only, 0 capture, fail-closed exact-once close)
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine)

(export
  ;; 1. Typed `final: #t` Effect Request & Response Payloads
  (struct-out span-emit-effect)
  (struct-out span-resolve-effect)
  (struct-out span-resolve-result)
  (struct-out entropy-gate-effect)
  (struct-out entropy-gate-decision)
  (struct-out wave-lease-effect)
  (struct-out gpu-wave-effect)
  (struct-out gpu-wave-result)
  (struct-out actor-fork-effect)
  (struct-out turn-abort-effect)
  (struct-out span-turn-receipt)

  ;; 2. Pure Entropy-Gate Decision Oracle (Zero-Alloc, 0-ULP Certified)
  evaluate-entropy-gate

  ;; 3. Typed `perform!` Wrappers
  perform-emit-span!
  perform-resolve-span!
  perform-entropy-gate!
  perform-acquire-lease!
  perform-await-gpu-wave!
  perform-fork-actor!
  perform-abort-turn!

  ;; 4. Compile-Time Certified Effect Manifests & Installed Handlers
  +tail-span-effects-manifest+
  +fast-span-effects-manifest+
  +full-span-effects-manifest+
  with-tail-span-effects
  with-fast-span-serving-effects
  with-full-span-serving-effects

  ;; 5. 128B `still` Telemetry Sink & Collector
  default-serving-effects-telemetry-sink
  ServingEffectsTelemetryCollector.
  serving-effects-metrics
  reset-serving-effects-metrics!)

;; ============================================================================
;; 1. Typed `final: #t` Serving Algebraic Effect Payloads & Receipts
;; ============================================================================

(defstruct span-emit-effect
  ((req-id            : :string)
   (model-name        : :string)
   (is-chat?          : :boolean)
   (text              : :string)
   (token-count       : :fixnum)
   (tier              : :symbol)   ;; 'r0-tlb | 'r1-forced | 'r2-draft | 'r3-neural
   (entropy-centibits : :fixnum))
  final: #t)

(defstruct span-resolve-effect
  ((plan             : turn-span-plan)
   (cur-tok          : :fixnum)
   (emitted-so-far   : :fixnum)
   (remaining-budget : :fixnum)
   (dred-epoch       : :fixnum)
   (scratch-s32      : :s32vector)
   (closed-s32       : :s32vector))
  final: #t)

(defstruct span-resolve-result
  ((tier         : :symbol)      ;; 'r0-hit | 'r1-forced | 'r2-draft | 'r3-cold-bypass | 'r3-bifurcation
   (token-count  : :fixnum)      ;; count written into scratch-s32 (or text span token estimate for r0)
   (r0-text      :? :string)     ;; non-#f for R0 certified text span
   (closed-deg   : :fixnum)      ;; 2..16 when closed-set DFA candidate set is active
   (entropy-cb   : :fixnum)      ;; estimated entropy in centibits (0 for R0/R1)
   (dram-avoided : :integer))
  final: #t)

(defstruct entropy-gate-effect
  ((regime-name         : :symbol)
   (cold-bypass?        : :boolean)
   (mcde-enabled?       : :boolean)
   (entropy-centibits   : :fixnum)
   (top1-logit          : :flonum)
   (top2-logit          : :flonum)
   (rem-perturb-bound   : :flonum)
   (layer               : :fixnum)
   (total-layers        : :fixnum)
   (has-recurrent?      : :boolean)
   (min-recurrent-layer : :fixnum)
   (tail-rec-delta      : :fixnum)
   (n-choices           : :fixnum)
   (draft-len           : :fixnum))
  final: #t)

(defstruct entropy-gate-decision
  ((action            : :symbol)  ;; 'collapse-span | 'depth-exit-certified | 'speculative-verify-chunk | 'actor-fork-speculate | 'cold-novelty-direct
   (mcde-certified?   : :boolean)
   (allow-actor-fork? : :boolean))
  final: #t)

(defstruct wave-lease-effect
  ((owner-tag  : :t)
   (uma-mib    : :fixnum)
   (vsync-us   : :fixnum)
   (thermal-mw : :fixnum)
   (slots      : :fixnum))
  final: #t)

(defstruct gpu-wave-effect
  ((sync-s32       : :s32vector)
   (sync-n         : :fixnum)
   (draft-s32      : :s32vector)
   (draft-n        : :fixnum)
   (mcde-certified? : :boolean)
   (lease-handle   : :t))
  final: #t)

(defstruct gpu-wave-result
  ((accepted-draft : :fixnum)
   (next-tok       : :fixnum)     ;; >= 0 or -1 on EOS
   (entropy-cb     : :fixnum)
   (depth-exited?  : :boolean)
   (dram-bytes     : :integer)
   (parked?        : :boolean))
  final: #t)

(defstruct actor-fork-effect
  ((branch-count : :fixnum)
   (branch-seeds : :list)
   (base-tok     : :fixnum))
  final: #t)

(defstruct turn-abort-effect
  ((reason : :symbol)             ;; 'pressure-abort | 'client-disconnect | 'constraint-unsat | 'backbone-closed | 'error
   (detail : :string))
  final: #t)

(defstruct span-turn-receipt
  ((req-id                : :string)
   (regime-name           : :symbol)
   (status                : :symbol)   ;; 'ok | 'r0-short-circuit | 'aborted
   (finish-reason         : :symbol)   ;; 'stop | 'length | 'pressure_abort | 'constraint_unsat | 'aborted
   (total-tokens          : :fixnum)
   (r0-tokens             : :fixnum)
   (r1-forced-tokens      : :fixnum)
   (r2-draft-accepted     : :fixnum)
   (r3-neural-tokens      : :fixnum)
   (gpu-waves             : :fixnum)
   (mcde-depth-exits      : :fixnum)
   (actor-forks           : :fixnum)
   (pressure-parks        : :fixnum)
   (r0-probes             : :fixnum)
   (r1-probes             : :fixnum)
   (r2-drafts             : :fixnum)
   (dram-bytes-read       : :integer)
   (dram-bytes-saved      : :integer)
   (nsr                   : :flonum)
   (effective-span-stride : :flonum)
   (sse-frames-emitted    : :fixnum)
   (sse-bytes-emitted     : :fixnum)
   (done-emitted-count    : :fixnum)
   (zero-ulp-verified?    : :boolean)
   (lease-conserved?      : :boolean)
   (active-child-actors   : :fixnum)
   (output-text           : :string))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=emit-span-calls      1=resolve-span-calls    2=entropy-gate-calls
;;   3=acquire-lease-calls  4=gpu-wave-suspends     5=actor-fork-clones
;;   6=turn-aborts          7=mcde-depth-exits
(def default-serving-effects-telemetry-sink
  (make-still-telemetry-sink
    16
    '(serving-eff-emit-span
      serving-eff-resolve-span
      serving-eff-entropy-gate
      serving-eff-acquire-lease
      serving-eff-gpu-wave-suspend
      serving-eff-actor-fork-clone
      serving-eff-turn-abort
      serving-eff-mcde-depth-exit)))

(.def (ServingEffectsTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'serving-algebraic-effects-telemetry
  implementation-name: 'still-slab-backed-certified-serving-effects-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-serving-effects-telemetry-sink)

(def (reset-serving-effects-metrics!) => :void
  (telemetry-sink-reset! default-serving-effects-telemetry-sink)
  (void))

(def (serving-effects-metrics)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-serving-effects-telemetry-sink idx)))
                s))))
    (list (cons 'emit-span-calls    (rd 0))
          (cons 'resolve-span-calls (rd 1))
          (cons 'entropy-gate-calls (rd 2))
          (cons 'acquire-lease-calls (rd 3))
          (cons 'gpu-wave-suspends  (rd 4))
          (cons 'actor-fork-clones  (rd 5))
          (cons 'turn-aborts        (rd 6))
          (cons 'mcde-depth-exits   (rd 7)))))

;; ============================================================================
;; 3. Pure 0-ULP Entropy Gate Decision Oracle
;; ============================================================================

(def (evaluate-entropy-gate (req : entropy-gate-effect)) => entropy-gate-decision
  (using (r req :- entropy-gate-effect)
    (let ((mcde-ok?
           (and r.mcde-enabled?
                (fx> r.total-layers 1)
                (fx> r.layer 0)
                (fx< r.layer r.total-layers)
                (margin-certified-depth-exit-admissible?
                  r.layer r.total-layers r.top1-logit r.top2-logit r.rem-perturb-bound
                  r.has-recurrent? r.min-recurrent-layer r.tail-rec-delta 15 1200))))
      (when mcde-ok?
        (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 7 1))
      (cond
       ((fx<= r.entropy-centibits 0)
        (make-entropy-gate-decision 'collapse-span mcde-ok? #f))
       (r.cold-bypass?
        (make-entropy-gate-decision
          (if mcde-ok? 'depth-exit-certified 'cold-novelty-direct)
          mcde-ok? #f))
       (mcde-ok?
        (make-entropy-gate-decision 'depth-exit-certified #t #f))
       ((and (fx> r.n-choices 1) (fx>= r.entropy-centibits 250))
        (make-entropy-gate-decision 'actor-fork-speculate #f #t))
       ((fx> r.draft-len 0)
        (make-entropy-gate-decision 'speculative-verify-chunk #f #f))
       (else
        (make-entropy-gate-decision 'cold-novelty-direct #f #f))))))

;; ============================================================================
;; 4. Typed `perform!` Effect Operations
;; ============================================================================

(def (perform-emit-span! (req : span-emit-effect)) => :fixnum
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 0 1)
  (:- (perform! 'emit-span req) :fixnum))

(def (perform-resolve-span! (req : span-resolve-effect)) => span-resolve-result
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 1 1)
  (:- (perform! 'resolve-span req) span-resolve-result))

(def (perform-entropy-gate! (req : entropy-gate-effect)) => entropy-gate-decision
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 2 1)
  (:- (perform! 'entropy-gate req) entropy-gate-decision))

(def (perform-acquire-lease! (req : wave-lease-effect))
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 3 1)
  (perform! 'acquire-lease req))

(def (perform-await-gpu-wave! (req : gpu-wave-effect)) => gpu-wave-result
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 4 1)
  (:- (perform! 'await-gpu-wave req) gpu-wave-result))

(def (perform-fork-actor! (req : actor-fork-effect))
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 5 1)
  (perform! 'fork-actor req))

(def (perform-abort-turn! (req : turn-abort-effect))
  (telemetry-sink-record-slot! default-serving-effects-telemetry-sink 6 1)
  (perform! 'abort-turn req))

;; ============================================================================
;; 5. Compile-Time Certified Algebraic Effect Handlers (`with-certified-effects`)
;; ============================================================================

;; Compile-time proof manifest: pure R0/R1/R2 hot-path handlers MUST specialize
;; strictly to `'tail` (ZERO continuation captures, ZERO prompt frame allocation).
(def +tail-span-effects-manifest+
  (certified-effects-manifest
    ((emit-span     (req k) (resume-effect-k! k (on-emit req)))
     (resolve-span  (req k) (resume-effect-k! k (on-resolve req)))
     (entropy-gate  (req k) (resume-effect-k! k (on-entropy req)))
     (acquire-lease (req k) (resume-effect-k! k (on-lease req))))))

;; Compile-time proof manifest: single-choice (`n <= 1`) serving handler
;; certifies ALL 5 hot effects (`emit-span`, `resolve-span`, `entropy-gate`,
;; `acquire-lease`, `await-gpu-wave`) as zero-capture `'tail-resumptive` and
;; `abort-turn` as zero-capture `'abort-only`, lowering the entire prompt to
;; `'fast-abort` (0 continuation captures per GPU wave!).
(def +fast-span-effects-manifest+
  (certified-effects-manifest
    ((emit-span      (req k) (resume-effect-k! k (on-emit req)))
     (resolve-span   (req k) (resume-effect-k! k (on-resolve req)))
     (entropy-gate   (req k) (resume-effect-k! k (on-entropy req)))
     (acquire-lease  (req k) (resume-effect-k! k (on-lease req)))
     (await-gpu-wave (req k) (resume-effect-k! k (on-wave req #f)))
     (abort-turn     (req k) (on-abort req)))))

;; Compile-time proof manifest: full serving handler classifies the 4 hot
;; effects as `'tail-resumptive` (zero capture!), `abort-turn` as `'abort-only`
;; (zero capture!), `await-gpu-wave` as `'one-shot`, and `fork-actor` as `'multi-shot`!
(def +full-span-effects-manifest+
  (certified-effects-manifest
    ((emit-span      (req k) (resume-effect-k! k (on-emit req)))
     (resolve-span   (req k) (resume-effect-k! k (on-resolve req)))
     (entropy-gate   (req k) (resume-effect-k! k (on-entropy req)))
     (acquire-lease  (req k) (resume-effect-k! k (on-lease req)))
     (abort-turn     (req k) (on-abort req))
     (await-gpu-wave (req k) (on-wave req k))
     (fork-actor     (req k) (let ((k2 (fork-effect-k! k))) (on-fork req k k2))))))

;; Zero-capture pure `'tail` handler combinator for R0/R1/R2 fast path and microbench.
(def (with-tail-span-effects (on-emit    : :procedure)
                             (on-resolve : :procedure)
                             (on-entropy : :procedure)
                             (on-lease   : :procedure)
                             (thunk      : :procedure))
  (with-certified-effects
    ((emit-span     (req k) (resume-effect-k! k (on-emit req)))
     (resolve-span  (req k) (resume-effect-k! k (on-resolve req)))
     (entropy-gate  (req k) (resume-effect-k! k (on-entropy req)))
     (acquire-lease (req k) (resume-effect-k! k (on-lease req))))
    (thunk)))

;; Compile-time `'fast-abort` serving effect bus for single-choice turns (`n <= 1`):
;;   - Zero-capture `'tail-resumptive`: `emit-span`, `resolve-span`, `entropy-gate`,
;;     `acquire-lease`, AND `await-gpu-wave` (0 continuation captures per Metal wave!)
;;   - Zero-capture `'abort-only`:      `abort-turn` (fails closed, never resumes `k`)
(def (with-fast-span-serving-effects (on-emit    : :procedure)
                                     (on-resolve : :procedure)
                                     (on-entropy : :procedure)
                                     (on-lease   : :procedure)
                                     (on-wave    : :procedure)
                                     (on-abort   : :procedure)
                                     (thunk      : :procedure))
  (with-certified-effects
    ((emit-span      (req k) (resume-effect-k! k (on-emit req)))
     (resolve-span   (req k) (resume-effect-k! k (on-resolve req)))
     (entropy-gate   (req k) (resume-effect-k! k (on-entropy req)))
     (acquire-lease  (req k) (resume-effect-k! k (on-lease req)))
     (await-gpu-wave (req k) (resume-effect-k! k (on-wave req #f)))
     (abort-turn     (req k) (on-abort req)))
    (thunk)))

;; Full compile-time certified serving effect bus uniting:
;;   - Zero-capture `'tail-resumptive`: `emit-span`, `resolve-span`, `entropy-gate`, `acquire-lease`
;;   - Zero-capture `'abort-only`:      `abort-turn` (fails closed, never resumes `k`)
;;   - Linear `'one-shot` CAS resume:   `await-gpu-wave` (suspends fiber ONLY on GPU wave)
;;   - Multi-shot COW `fork-effect-k!`: `fork-actor` (clones continuation cleanly with QSBR pin)
(def (with-full-span-serving-effects (on-emit    : :procedure)
                                     (on-resolve : :procedure)
                                     (on-entropy : :procedure)
                                     (on-lease   : :procedure)
                                     (on-wave    : :procedure)
                                     (on-fork    : :procedure)
                                     (on-abort   : :procedure)
                                     (thunk      : :procedure))
  (with-certified-effects
    ((emit-span      (req k) (resume-effect-k! k (on-emit req)))
     (resolve-span   (req k) (resume-effect-k! k (on-resolve req)))
     (entropy-gate   (req k) (resume-effect-k! k (on-entropy req)))
     (acquire-lease  (req k) (resume-effect-k! k (on-lease req)))
     (abort-turn     (req k) (on-abort req))
     (await-gpu-wave (req k)
       (let ((wres (on-wave req k)))
         (when (fx= (effect-continuation-state k) +EFFECT-K-PENDING+)
           (resume-effect-k! k wres))))
     (fork-actor     (req k)
       (let ((dup (clone-effect-k! k)))
         (on-fork req k dup))))
    (thunk)))
