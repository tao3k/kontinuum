;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
;;; Feature:   Lock-Safe, Yield-Outside-Mutex 120Hz VSync Pre-Wave Micro-Quantum
;;;            Admission Guard (`FrameQuantumBank`, `[800, 1500] us`,
;;;            `ui-headroom >= 5333 us`, `No-Allocate` SLC bypass), exact-once
;;;            atomic shutdown freeze, wait-free atomic telemetry, shared
;;;            128B-isolated `Std.Telemetry` sink, `VsyncAdmissionStage.`, and
;;;            `VsyncWaveGuardIface` concrete adapter.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO spin-wait loops, ZERO yields while holding `mu`.

(import :std/interface
        :std/sync/atomic
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  (import: "types.ss")
  with-vsync-lock
  default-epistemic-telemetry-sink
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
  VsyncPreWaveAdmissionGuard.
  VsyncAdmissionStage.
  (struct-out runtime-vsync-wave-guard-adapter)
  make-vsync-wave-guard-iface)

(defrules with-vsync-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

;; Shared 128B-isolated `Std.Telemetry` sink wired into VSync & Stratum hooks.
;; Slot indices: 0=vsync-admitted, 1=vsync-yielded, 2=vsync-deferred,
;;               3=stratum-probes, 4=stratum-certified, 5=stratum-recurrent-blocks,
;;               6=forced-span-tokens, 7=closed-set-l2-ranks
(def default-epistemic-telemetry-sink
  (make-still-telemetry-sink
    12
    '(vsync-admitted vsync-yielded vsync-deferred
      stratum-probes stratum-certified stratum-recurrent-blocks
      forced-span-tokens closed-set-l2-ranks)))

(defstruct vsync-pre-wave-guard
  ((mu              : :t)
   (bank            : frame-quantum-bank)
   (closed-b        : :t)       ;; atomic-fxbox: 0=open, 1=closed
   (frame-epoch-b   : :t)       ;; wait-free mirror of bank frame-epoch
   (ui-headroom-b   : :t)       ;; wait-free mirror of bank UI headroom (us)
   (admitted-waves  : :t)
   (yielded-waves   : :t)
   (deferred-waves  : :t)
   (fg-us-granted   : :t)
   (bg-us-denied    : :t))
  final: #t)

(def (vsync-pre-wave-guard-create) => vsync-pre-wave-guard
  (let ((bk (frame-quantum-bank-create)))
    (make-vsync-pre-wave-guard
      (make-completion-fifo-gate 'vsync-pre-wave-guard)
      bk
      (make-atomic-fxbox 0)
      (make-atomic-fxbox (frame-quantum-bank-frame-epoch bk))
      (make-atomic-fxbox (frame-bank-ui-headroom-us bk))
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def %default-vsync-guard (vsync-pre-wave-guard-create))
(def (default-vsync-pre-wave-guard) => vsync-pre-wave-guard %default-vsync-guard)

(def (vsync-pre-wave-closed? (g : vsync-pre-wave-guard)) => :boolean
  (fx= (atomic-fxbox-ref (vsync-pre-wave-guard-closed-b g) (memory-order acquire)) 1))

;; Exact-once quiescent atomic shutdown fence: synchronizes under `mu`
;; so any in-flight `begin-frame!` or `admit!` finishes before `close!` returns.
(def (vsync-pre-wave-close! (g : vsync-pre-wave-guard)) => :boolean
  (:- (with-vsync-lock (vsync-pre-wave-guard-mu g)
        (fx= (atomic-fxbox-swap!
               (vsync-pre-wave-guard-closed-b g) 1 (memory-order acquire-release))
             0))
      :boolean))

(def (vsync-pre-wave-frame-epoch (g : vsync-pre-wave-guard)) => :fixnum
  (atomic-fxbox-ref (vsync-pre-wave-guard-frame-epoch-b g) (memory-order acquire)))

(def (vsync-pre-wave-ui-headroom-us (g : vsync-pre-wave-guard)) => :fixnum
  (atomic-fxbox-ref (vsync-pre-wave-guard-ui-headroom-b g) (memory-order acquire)))

(def (vsync-pre-wave-begin-frame! (g : vsync-pre-wave-guard)
                                  (fg-waiting : :fixnum := 0)
                                  (host-pressure : :fixnum := 0)) => :fixnum
  (if (vsync-pre-wave-closed? g)
    (vsync-pre-wave-frame-epoch g)
    (let ((bk (vsync-pre-wave-guard-bank g))
          (safe-fg (fxmax 0 fg-waiting))
          (safe-hp (fxmax 0 host-pressure)))
      (:- (with-vsync-lock (vsync-pre-wave-guard-mu g)
            (if (vsync-pre-wave-closed? g)
              (vsync-pre-wave-frame-epoch g)
              (begin
                (frame-bank-reset-tick! bk safe-fg safe-hp)
                (let ((ep (frame-quantum-bank-frame-epoch bk))
                      (hr (frame-bank-ui-headroom-us bk)))
                  (atomic-fxbox-set! (vsync-pre-wave-guard-frame-epoch-b g) ep (memory-order release))
                  (atomic-fxbox-set! (vsync-pre-wave-guard-ui-headroom-b g) hr (memory-order release))
                  ep))))
          :fixnum))))

;; Materialize immutable No-Allocate SLC bypass flag from `pareto-overlap-model`.
(def %vsync-no-allocate-slc?
  (l3-dispatch-no-allocate? 1))

;; Invoked BEFORE submitting an accelerator wave.
;; Enforces `[800, 1500] us` Pareto micro-quantum clamping, `FrameQuantumBank`
;; admission (`fg + bg <= 4000 us`, `ui-headroom >= 5333 us`), `No-Allocate` SLC
;; bypass, and cooperative `(thread-yield!)` strictly OUTSIDE `mu` (zero lock
;; convoy, zero spin-wait cores, unwind-protected mutex).
;; Returns `(values admitted? clamped-slice-us yielded? no-allocate-slc?)`.
(def (vsync-pre-wave-admit! (g : vsync-pre-wave-guard)
                            (est-slice-us : :fixnum)
                            (last-slice-us : :fixnum := 0)
                            (foreground? : :boolean := #t))
  (let ((no-alloc? %vsync-no-allocate-slc?))
    (if (vsync-pre-wave-closed? g)
      (begin
        (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-deferred-waves g) 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-epistemic-telemetry-sink 2 1)
        (values #f 0 #f no-alloc?))
      (let* ((clamped   (clamp-vsync-slice-us (fxmax 1 est-slice-us)))
             (safe-last (fxmax 0 last-slice-us))
             (jitter?   (vsync-jitter-yield? safe-last clamped))
             (bk        (vsync-pre-wave-guard-bank g)))
        ;; Cooperative breath yield on >15% jitter happens strictly OUTSIDE `mu`.
        (when jitter?
          (host-thread-yield!))
        (let ((granted
                (:- (with-vsync-lock (vsync-pre-wave-guard-mu g)
                      (if (vsync-pre-wave-closed? g)
                        0
                        (let ((gr (if foreground?
                                    (frame-bank-admit-fg! bk clamped)
                                    (frame-bank-admit-bg! bk clamped))))
                          (atomic-fxbox-set!
                            (vsync-pre-wave-guard-ui-headroom-b g)
                            (frame-bank-ui-headroom-us bk)
                            (memory-order release))
                          gr)))
                    :fixnum)))
          (let* ((ok?  (fx> granted 0))
                 (yld? (or jitter? (not ok?))))
            ;; Cooperative yield on budget deferral also happens strictly OUTSIDE `mu`.
            (unless ok?
              (host-thread-yield!))
            (when yld?
              (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-yielded-waves g) 1 (memory-order relaxed))
              (telemetry-sink-record-slot! default-epistemic-telemetry-sink 1 1))
            (if ok?
              (begin
                (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-admitted-waves g) 1 (memory-order relaxed))
                (telemetry-sink-record-slot! default-epistemic-telemetry-sink 0 granted)
                (when foreground?
                  (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-fg-us-granted g) granted (memory-order relaxed))))
              (begin
                (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-deferred-waves g) 1 (memory-order relaxed))
                (telemetry-sink-record-slot! default-epistemic-telemetry-sink 2 1)
                (unless foreground?
                  (atomic-fxbox-fetch-add! (vsync-pre-wave-guard-bg-us-denied g) 1 (memory-order relaxed)))))
            (values ok? granted yld? no-alloc?)))))))

;; 100% wait-free telemetry snapshot (zero mutexes, zero unlocked struct reads).
(def (vsync-pre-wave-telemetry (g : vsync-pre-wave-guard)) => :list
  (list (cons 'admitted-waves (atomic-fxbox-ref (vsync-pre-wave-guard-admitted-waves g) (memory-order acquire)))
        (cons 'yielded-waves  (atomic-fxbox-ref (vsync-pre-wave-guard-yielded-waves g) (memory-order acquire)))
        (cons 'deferred-waves (atomic-fxbox-ref (vsync-pre-wave-guard-deferred-waves g) (memory-order acquire)))
        (cons 'fg-us-granted  (atomic-fxbox-ref (vsync-pre-wave-guard-fg-us-granted g) (memory-order acquire)))
        (cons 'bg-us-denied   (atomic-fxbox-ref (vsync-pre-wave-guard-bg-us-denied g) (memory-order acquire)))
        (cons 'frame-epoch    (vsync-pre-wave-frame-epoch g))
        (cons 'ui-headroom-us (vsync-pre-wave-ui-headroom-us g))
        (cons 'closed?        (vsync-pre-wave-closed? g))
        (cons 'yield-outside-lock? #t)
        (cons 'spin-wait-cores 0)
        (cons 'no-allocate-slc? %vsync-no-allocate-slc?)))

(.def (VsyncPreWaveAdmissionGuard. self [AlgorithmEngineBase.])
  feature-name:        'vsync-pre-wave-micro-quantum-guard
  implementation-name: 'frame-quantum-bank-zero-spin-yield-outside-lock-guard
  zero-ulp-exact?:     #t
  admit!:              vsync-pre-wave-admit!
  begin-frame!:        vsync-pre-wave-begin-frame!
  close!:              vsync-pre-wave-close!
  closed?:             vsync-pre-wave-closed?
  telemetry:           vsync-pre-wave-telemetry)

(.defmethod (engine-capabilities (e (prototype VsyncPreWaveAdmissionGuard.)))
  (qualifier policy-append)
  '(vsync-micro-quantum-guard zero-spin-yield yield-outside-lock no-allocate-slc))

(.defmethod (engine-contract-admissible? (e (prototype VsyncPreWaveAdmissionGuard.)) ctx)
  (qualifier (contract-and))
  (let ((hr (and (list? ctx) (assq 'ui-headroom-us ctx)))
        (gp (and (list? ctx) (assq 'vsync-guard ctx))))
    (and (or (not hr) (fx>= (cdr hr) 5333))
         (or (not gp) (not (vsync-pre-wave-guard? (cdr gp)))
             (not (vsync-pre-wave-closed? (cdr gp)))))))

(define-pipeline-stage VsyncAdmissionStage. (GuardStageMixin.)
  (feature: 'vsync-pre-wave-pipeline-stage)
  (implementation: 'guard-stage-frame-quantum-bank-admission)
  (stage-name: 'vsync-pre-wave-admission)
  (guard: (ctx)
    (let ((hr (and (list? ctx) (assq 'ui-headroom-us ctx)))
          (gp (and (list? ctx) (assq 'vsync-guard ctx))))
      (and (or (not hr) (fx>= (cdr hr) 5333))
           (or (not gp) (not (vsync-pre-wave-guard? (cdr gp)))
               (not (vsync-pre-wave-closed? (cdr gp)))))))
  (step: (ctx _escape!)
    (let* ((est (or (and (list? ctx) (let ((p (assq 'est-slice-us ctx))) (and p (cdr p)))) 1200))
           (clamped (clamp-vsync-slice-us (fxmax 1 est))))
      (cons (cons 'clamped-slice-us clamped) (if (list? ctx) ctx '())))))

(defstruct runtime-vsync-wave-guard-adapter
  ((guard : vsync-pre-wave-guard))
  final: #t)

(implement VsyncWaveGuardIface runtime-vsync-wave-guard-adapter
  (closed?
    (lambda (self)
      (vsync-pre-wave-closed? (runtime-vsync-wave-guard-adapter-guard self))))
  (frame-epoch
    (lambda (self)
      (vsync-pre-wave-frame-epoch (runtime-vsync-wave-guard-adapter-guard self))))
  (ui-headroom-us
    (lambda (self)
      (vsync-pre-wave-ui-headroom-us (runtime-vsync-wave-guard-adapter-guard self))))
  (begin-frame!
    (lambda (self fg-waiting host-pressure)
      (vsync-pre-wave-begin-frame!
        (runtime-vsync-wave-guard-adapter-guard self) fg-waiting host-pressure)))
  (admit!
    (lambda (self est-slice-us last-slice-us foreground?)
      (let-values (((ok? granted yld? no-alloc?)
                    (vsync-pre-wave-admit!
                      (runtime-vsync-wave-guard-adapter-guard self)
                      est-slice-us last-slice-us foreground?)))
        (vector ok? granted yld? no-alloc?))))
  (telemetry
    (lambda (self)
      (vsync-pre-wave-telemetry (runtime-vsync-wave-guard-adapter-guard self)))))

(def (make-vsync-wave-guard-iface (guard : vsync-pre-wave-guard := (default-vsync-pre-wave-guard)))
  (VsyncWaveGuardIface (make-runtime-vsync-wave-guard-adapter guard)))
