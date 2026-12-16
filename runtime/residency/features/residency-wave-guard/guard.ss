;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
;;; Feature:   Single-Authority Single-Machine Residency Wave Guard & Desktop
;;;            Anti-Stutter Pacer bridging `MemoryFloorGovernor` (7D conserved
;;;            UMA quotas + 31%/8GiB OS headroom floor + 4-stage reclaim ladder),
;;;            `memory-governor` (real host OS headroom + process unified MB),
;;;            live `scheduler-loop!` real-weight GPU waves, and the 5-tier
;;;            Entropy-Driven Span-First Continuation Serving Kernel:
;;;              1. Fail-closed GPU circuit-breaker on `'critical` pressure or
;;;                 `avail < os_reserve` with single-flight CAS reclaim latch
;;;                 (zero reclaim stampedes, zero OOM/Jetsam/host freeze).
;;;              2. RAII `'model` wave-borrow pinning (`floor-governor-acquire-wave-borrow!`
;;;                 / `floor-governor-release-wave-borrow!` via `with-cleanup-fast`)
;;;                 preventing use-after-hibernate across concurrent track switches.
;;;              3. Monotonic anti-stutter desktop throttling under `'warn`
;;;                 (`max-holes <= 2`, `max-gamma <= 2`, `vsync-cap-us <= 8000`,
;;;                 background Lane-B deferred, cooperative `(thread-yield!)` on
;;;                 VSync overrun — zero `thread-sleep!`, smooth macOS UI).
;;;              4. Zero-GPU Tier 0/1 immunity (`0` GPU borrows, `0` DRAM debit).
;;;              5. Real-weight `WaveActuatorIface`, `BatchedWaveActuatorIface`,
;;;                 and `ProgressiveBitPlaneIface` guarded adapters + 128B `still`
;;;                 telemetry collector `ResidencyWaveGuardCollector.`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`, ZERO raw
;;; `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/std/lease/slice-residency-governor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/admission-gate
        "./types.ss"
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/decode/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  ;; 1. Pressure-Adaptive Desktop-Smooth Wave Budget Record & Pure Math
  (struct-out residency-wave-budget)
  residency-wave-guard-compute-budget
  residency-wave-guard-snapshot-budget
  residency-wave-guard-horizon-state

  ;; 2. Single-Authority Floor-Governor, Circuit Breaker & Track-Switcher Binding
  residency-wave-guard-attach-floor-governor!
  residency-wave-guard-floor-governor
  residency-wave-guard-attach-circuit-breaker!
  residency-wave-guard-circuit-breaker
  residency-wave-guard-ensure-host-circuit-breaker!
  residency-wave-guard-track-switcher
  residency-wave-guard-track-id
  residency-wave-guard-execute!
  residency-wave-guard-record-zero-gpu-save!
  residency-wave-guard-last-wave-us

  ;; 3. Guarded Real-Weight Actuator & `.kbp` Progressive Decoder Adapters
  wrap-residency-guarded-wave-actuator
  wrap-residency-guarded-batched-actuator
  wrap-residency-guarded-kbp-decoder

  ;; 4. 128B `still`-Slab Telemetry Collector & Metrics Snapshot
  default-residency-wave-guard-telemetry-sink
  ResidencyWaveGuardCollector.
  residency-wave-guard-metrics
  residency-wave-guard-metrics-hash
  reset-residency-wave-guard-metrics!
  make-residency-wave-guard-iface)

;; ============================================================================
;; 1. Single-Authority Atomic Bindings & 128B `still`-Slab Telemetry
;; ============================================================================

(def %rwg-floor-gov-box     (make-atomic-box #f))
(def %rwg-breaker-box       (make-atomic-box #f))
(def %rwg-track-sw-box      (make-atomic-box #f))
(def %rwg-track-id-box      (make-atomic-box 'primary-gen))
(def %rwg-reclaim-latch-b   (make-atomic-fxbox 0))
(def %rwg-last-wave-us-b    (make-atomic-fxbox 0))
(def %rwg-active-borrows-b  (make-atomic-fxbox 0))

;; Slots:
;;   0=borrows-acquired  1=borrows-released  2=denials-pressure
;;   3=denials-hibernated  4=vsync-yields  5=reclaim-triggers
;;   6=warn-throttled-waves  7=zero-gpu-pressure-saves  8=wave-exceptions
;;   9=plane1-shed-under-pressure  10=breaker-open-denials  11=breaker-half-open-probes
(def default-residency-wave-guard-telemetry-sink
  (make-still-telemetry-sink
    16
    '(residency-guard-borrows-acquired
      residency-guard-borrows-released
      residency-guard-denials-pressure
      residency-guard-denials-hibernated
      residency-guard-vsync-yields
      residency-guard-reclaim-triggers
      residency-guard-warn-throttled-waves
      residency-guard-zero-gpu-pressure-saves
      residency-guard-wave-exceptions
      residency-guard-plane1-shed-under-pressure
      residency-guard-breaker-open-denials
      residency-guard-breaker-half-open-probes)))

(.def (ResidencyWaveGuardCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'single-machine-residency-wave-guard
  implementation-name: 'still-slab-raii-residency-wave-guard-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-residency-wave-guard-telemetry-sink)

(def (reset-residency-wave-guard-metrics!) => :void
  (telemetry-sink-reset! default-residency-wave-guard-telemetry-sink)
  (atomic-fxbox-set! %rwg-last-wave-us-b 0 (memory-order release))
  (void))

(def (%rwg-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-residency-wave-guard-telemetry-sink idx)))
    s))

(def (residency-wave-guard-last-wave-us) => :fixnum
  (:- (atomic-fxbox-ref %rwg-last-wave-us-b (memory-order acquire)) :fixnum))

(def (residency-wave-guard-attach-floor-governor! fg
                                                  (track-id : :symbol := 'primary-gen)
                                                  (track-switcher #f)) => :boolean
  (cond
    ((not fg)
     (atomic-box-set! %rwg-floor-gov-box #f (memory-order release))
     (atomic-box-set! %rwg-track-sw-box #f (memory-order release))
     (atomic-box-set! %rwg-track-id-box 'primary-gen (memory-order release))
     #t)
    ((memory-floor-gov? fg)
     (atomic-box-set! %rwg-floor-gov-box fg (memory-order release))
     (atomic-box-set! %rwg-track-sw-box
                      (if (track-switch-coordinator? track-switcher) track-switcher #f)
                      (memory-order release))
     (atomic-box-set! %rwg-track-id-box track-id (memory-order release))
     #t)
    (else #f)))

(def (residency-wave-guard-floor-governor)
  (or (atomic-box-ref %rwg-floor-gov-box (memory-order acquire))
      (memory-governor-floor-governor)
      (floor-governor-process-default)))

(def (residency-wave-guard-attach-circuit-breaker! cb) => :boolean
  (cond
    ((not cb)
     (atomic-box-set! %rwg-breaker-box #f (memory-order release))
     #t)
    ((residency-circuit-breaker? cb)
     (atomic-box-set! %rwg-breaker-box cb (memory-order release))
     #t)
    (else #f)))

(def (residency-wave-guard-circuit-breaker)
  (atomic-box-ref %rwg-breaker-box (memory-order acquire)))

(def (residency-wave-guard-ensure-host-circuit-breaker! (display-hz : :fixnum := 60))
  => residency-breaker
  (let ((cur (residency-wave-guard-circuit-breaker)))
    (if (residency-circuit-breaker? cur)
      (:- cur residency-breaker)
      (let* ((fresh (make-host-probed-residency-circuit-breaker display-hz))
             (prev  (atomic-box-compare-and-swap! %rwg-breaker-box #f fresh (memory-order acquire-release))))
        (if (residency-circuit-breaker? prev)
          (:- prev residency-breaker)
          fresh)))))

(def (residency-wave-guard-track-switcher)
  (atomic-box-ref %rwg-track-sw-box (memory-order acquire)))

(def (residency-wave-guard-track-id) => :symbol
  (let ((tid (atomic-box-ref %rwg-track-id-box (memory-order acquire))))
    (if (symbol? tid) (:- tid :symbol) 'primary-gen)))

;; ============================================================================
;; 2. Pure Mathematical Pressure-Adaptive Desktop-Smooth Wave Budget
;;    (Mechanizes `SingleMachineResidencyWaveGuardSafety.lean` Thms 1-4)
;; ============================================================================

(defstruct residency-wave-budget
  ((admit-gpu-wave?  : :boolean)
   (pressure         : :symbol)   ;; 'nominal | 'warn | 'critical
   (track-state      : :symbol)   ;; 'active | 'hibernated | 'switching | 'closed | 'unbound
   (max-holes        : :fixnum)
   (max-gamma        : :fixnum)
   (vsync-cap-us     : :fixnum)
   (allow-lane-b?    : :boolean)
   (allow-plane1-lsb? : :boolean)
   (yield-on-exceed? : :boolean))
  final: #t)

(def (residency-wave-guard-compute-budget (raw-pressure : :symbol)
                                          (avail-mib : :fixnum)
                                          (os-reserve-mib : :fixnum)
                                          (track-state : :symbol)
                                          (base-holes : :fixnum := 8)
                                          (base-gamma : :fixnum := 8)
                                          (base-vsync-us : :fixnum := 12000))
  => residency-wave-budget
  (let* ((bh    (fxmax 0 base-holes))
         (bg    (fxmax 0 base-gamma))
         (bv    (fxmax 0 base-vsync-us))
         (eff-p (if (fx< avail-mib os-reserve-mib) 'critical raw-pressure)))
    (if (not (or (eq? track-state 'active) (eq? track-state 'unbound)))
      (make-residency-wave-budget #f eff-p track-state 0 0 0 #f #f #t)
      (case eff-p
        ((nominal)
         (make-residency-wave-budget #t 'nominal track-state bh bg bv #t #t #f))
        ((warn)
         (make-residency-wave-budget
           #t 'warn track-state
           (fxmin bh 2) (fxmin bg 2) (fxmin bv 8000) #f #t #t))
        (else
         (make-residency-wave-budget #f 'critical track-state 0 0 0 #f #f #t))))))

(def (%rwg-switcher-track-state sw (tid : :symbol) (fg-state : :symbol)) => :symbol
  (if (not (track-switch-coordinator? sw))
    fg-state
    (let ((swc (:- sw track-switch-coordinator)))
      (cond
        ((track-switcher-closed? swc) 'closed)
        ((not (fx= (atomic-fxbox-ref (track-switch-coordinator-switching-b swc) (memory-order acquire)) 0))
         'switching)
        ((eq? (track-switcher-active-track swc) tid) fg-state)
        (else 'hibernated)))))

;; Intersect a floor-governor `residency-wave-budget` with an attached
;; `residency-circuit-breaker` so circuit-breaker state (`'open` / `'half-open` /
;; `'degraded` / `'closed`) AND hardware-derived caps govern every wave!
(def (%rwg-intersect-with-breaker (bud : residency-wave-budget) cb
                                  (req-holes-opt #f) (req-gamma-opt #f) (req-vsync-opt #f))
  => residency-wave-budget
  (if (not (residency-circuit-breaker? cb))
    bud
    (let ((cb-b (circuit-breaker-snapshot-budget
                  (:- cb residency-breaker)
                  req-holes-opt req-gamma-opt req-vsync-opt)))
      (using ((b bud :- residency-wave-budget)
              (c cb-b :- adaptive-breaker-budget))
        (cond
          ((or (not b.admit-gpu-wave?) (not c.admit-gpu-wave?) (eq? c.state 'open))
           (make-residency-wave-budget
             #f 'critical b.track-state 0 0 0 #f #f #t))
          ((eq? c.state 'half-open)
           (make-residency-wave-budget
             #t 'warn b.track-state
             (fxmin b.max-holes c.max-holes)
             (fxmin b.max-gamma c.max-gamma)
             (fxmin b.vsync-cap-us c.vsync-cap-us)
             #f #f #t))
          ((eq? c.state 'degraded)
           (make-residency-wave-budget
             #t 'warn b.track-state
             (fxmin b.max-holes c.max-holes)
             (fxmin b.max-gamma c.max-gamma)
             (fxmin b.vsync-cap-us c.vsync-cap-us)
             #f (and b.allow-plane1-lsb? c.allow-plane1-lsb?) #t))
          (else
           ;; Breaker `'closed`: when caller did not pin explicit caps, adopt
           ;; hardware-derived caps directly (eliminates static 8/8/12000)!
           (make-residency-wave-budget
             #t b.pressure b.track-state
             (if (and (eq? b.pressure 'nominal) (not req-holes-opt)) c.max-holes (fxmin b.max-holes c.max-holes))
             (if (and (eq? b.pressure 'nominal) (not req-gamma-opt)) c.max-gamma (fxmin b.max-gamma c.max-gamma))
             (if (and (eq? b.pressure 'nominal) (not req-vsync-opt)) c.vsync-cap-us (fxmin b.vsync-cap-us c.vsync-cap-us))
             (and b.allow-lane-b? c.allow-lane-b?)
             (and b.allow-plane1-lsb? c.allow-plane1-lsb?)
             (or b.yield-on-exceed? c.yield-on-exceed?))))))))

;; Live single-authority probe combining `memory-governor`, `MemoryFloorGovernor`,
;; `SingleActiveTrackSwitcher`, AND `ResidencyCircuitBreaker`!
(def (residency-wave-guard-snapshot-budget (base-holes #f)
                                           (base-gamma #f)
                                           (base-vsync-us #f)
                                           (fg-opt #f)
                                           (track-opt #f))
  => residency-wave-budget
  (let* ((cb     (residency-wave-guard-circuit-breaker))
         (bh-arg (and (fixnum? base-holes) (fx> base-holes 0) base-holes))
         (bg-arg (and (fixnum? base-gamma) (fx> base-gamma 0) base-gamma))
         (bv-arg (and (fixnum? base-vsync-us) (fx>= base-vsync-us 0) base-vsync-us))
         (bh     (or bh-arg (if (residency-circuit-breaker? cb) 16 8)))
         (bg     (or bg-arg (if (residency-circuit-breaker? cb) 31 8)))
         (bv     (or bv-arg (if (residency-circuit-breaker? cb) 50000 12000)))
         (fg     (if (memory-floor-gov? fg-opt) fg-opt (residency-wave-guard-floor-governor)))
         (sw     (residency-wave-guard-track-switcher))
         (tid    (if (symbol? track-opt) (:- track-opt :symbol) (residency-wave-guard-track-id)))
         (mg-lvl (memory-governor-pressure-code))
         (mg-ok? (memory-governor-admit-allowed?))
         (mg-p   (cond ((or (not mg-ok?) (fx>= mg-lvl 3)) 'critical)
                       ((fx= mg-lvl 2) 'warn)
                       (else 'nominal)))
         (raw-b
          (if (not (memory-floor-gov? fg))
            (residency-wave-guard-compute-budget mg-p 1 0 (%rwg-switcher-track-state sw tid 'unbound)
                                                 bh bg bv)
            (let* ((fg-gov  (:- fg memory-floor-gov))
                   (closed? (floor-governor-closed? fg-gov))
                   (tst     (if closed? 'closed (floor-governor-model-state fg-gov tid)))
                   (base-ts (if (eq? tst 'unmounted) 'unbound tst))
                   (eff-ts  (%rwg-switcher-track-state sw tid base-ts))
                   (lav     (:- (atomic-fxbox-ref (memory-floor-gov-live-avail-box fg-gov) (memory-order acquire)) :fixnum))
                   (os-rsv  (memory-floor-gov-os-reserve-mib fg-gov))
                   (fg-p    (let ((p (atomic-box-ref (memory-floor-gov-pressure-box fg-gov) (memory-order acquire))))
                              (if (symbol? p) (:- p :symbol) 'nominal)))
                   (comb-p  (cond ((or (eq? mg-p 'critical) (eq? fg-p 'critical) closed?) 'critical)
                                  ((or (eq? mg-p 'warn) (eq? fg-p 'warn)) 'warn)
                                  (else 'nominal))))
              (residency-wave-guard-compute-budget comb-p lav os-rsv eff-ts bh bg bv)))))
    (%rwg-intersect-with-breaker raw-b cb bh-arg bg-arg bv-arg)))

;; Pure read-only single-authority horizon snapshot (`REQ-DELC-49`):
;; returns `(values admitted? pressure-level vsync-cap-us)` with ZERO state mutation.
;; `pressure-level`: 0 = nominal, 1 = warn/degraded, 3 = critical/breaker-OPEN/hibernated.
(def (residency-wave-guard-horizon-state)
  (let* ((b      (residency-wave-guard-snapshot-budget #f #f #f #f #f))
         (admit? (residency-wave-budget-admit-gpu-wave? b))
         (p      (residency-wave-budget-pressure b))
         (vcap   (residency-wave-budget-vsync-cap-us b))
         (lvl    (cond
                   ((or (not admit?) (eq? p 'critical)) 3)
                   ((eq? p 'warn) 1)
                   (else 0))))
    (values admit? lvl vcap)))

;; ============================================================================
;; 3. Single-Flight CAS Reclaim Trigger & RAII Borrow-Fenced GPU Wave Executor
;; ============================================================================

(def (%trigger-single-flight-reclaim! (fg : memory-floor-gov) (allow-aux-hib? : :boolean)) => :void
  (when (and (not (floor-governor-closed? fg))
             (fx= (atomic-fxbox-compare-and-swap! %rwg-reclaim-latch-b 0 1 (memory-order acquire-release)) 0))
    (with-cleanup-fast
      (atomic-fxbox-set! %rwg-reclaim-latch-b 0 (memory-order release))
      (let* ((lav     (:- (atomic-fxbox-ref (memory-floor-gov-live-avail-box fg) (memory-order acquire)) :fixnum))
             (os-rsv  (memory-floor-gov-os-reserve-mib fg))
             (deficit (fxmax 256 (fx- os-rsv lav))))
        (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 5 1)
        (with-catch
          (lambda (e)
            (display (string-append "[residency-wave-guard] reclaim ladder fault: "
                                    (error-message e) "\n")
                     (host-console-error-port)))
          (lambda () (floor-governor-run-reclaim-ladder! fg deficit allow-aux-hib?))))))
  (void))

(def (residency-wave-guard-record-zero-gpu-save!) => :void
  (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 7 1)
  (void))

(def (%now-us) => :fixnum
  (:- (inexact->exact (floor (* (:- (host-clock-now-s) :flonum) 1000000.0))) :fixnum))

;; Single-authority RAII GPU wave execution gate:
;;   - Denies immediately & triggers single-flight reclaim when pressure is
;;     `'critical` or `avail < os_reserve`.
;;   - Acquires `'model` wave-borrow on `MemoryFloorGovernor` (when bound &
;;     mounted) so concurrent track hibernation / eviction NEVER races an
;;     in-flight Metal command buffer.
;;   - Releases wave-borrow exact-once via zero-`dynamic-wind` `with-cleanup-fast`
;;     on both normal completion AND exception unwind.
;;   - Under `'warn` pressure, cooperatively yields via `(thread-yield!)`
;;     AFTER borrow release whenever `wave-us >= vsync-cap-us` so macOS
;;     WindowServer & desktop UI stay smooth (zero `thread-sleep!`).
(def (residency-wave-guard-execute! (wave-thunk : :procedure)
                                    (on-deny : :procedure)
                                    (fg-opt #f)
                                    (track-opt #f)
                                    (base-vsync-us #f)
                                    (wave-count-opt 1))
  (let* ((fg     (if (memory-floor-gov? fg-opt) fg-opt (residency-wave-guard-floor-governor)))
         (cb     (residency-wave-guard-circuit-breaker))
         (tid    (if (symbol? track-opt) (:- track-opt :symbol) (residency-wave-guard-track-id)))
         (budget (residency-wave-guard-snapshot-budget #f #f base-vsync-us fg tid)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin
        (if (or (eq? (residency-wave-budget-track-state budget) 'active)
                (eq? (residency-wave-budget-track-state budget) 'unbound))
          (begin
            (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 2 1)
            (when (and (residency-circuit-breaker? cb)
                       (eq? (circuit-breaker-state (:- cb residency-breaker)) 'open))
              (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 10 1)))
          (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 3 1))
        (when (memory-floor-gov? fg)
          (%trigger-single-flight-reclaim! (:- fg memory-floor-gov) #t))
        (on-deny (if (eq? (residency-wave-budget-pressure budget) 'critical)
                   'residency-pressure-critical
                   'track-hibernated-or-switching)))
      (let-values (((cb-ok? is-probe? cb-rsn _cb-bud cb-ep)
                    (if (residency-circuit-breaker? cb)
                      (let-values (((ok? pr? rsn bud)
                                    (circuit-breaker-try-enter-wave!
                                      (:- cb residency-breaker) #f #f base-vsync-us)))
                        (values ok? pr? rsn bud
                                (if ok? (circuit-breaker-wave-epoch (:- cb residency-breaker)) 0)))
                      (values #t #f 'admitted #f 0))))
        (if (not cb-ok?)
          (begin
            (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 2 1)
            (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 10 1)
            (when (memory-floor-gov? fg)
              (%trigger-single-flight-reclaim! (:- fg memory-floor-gov) #t))
            (on-deny cb-rsn))
          (let* ((need-borrow? (and (memory-floor-gov? fg)
                                    (eq? (residency-wave-budget-track-state budget) 'active)))
                 (borrowed?    (if need-borrow?
                                 (floor-governor-acquire-wave-borrow! (:- fg memory-floor-gov) 'model tid)
                                 #t))
                 ;; Zero-TOCTOU acquire-then-reverify fence against concurrent track switch!
                 (sw           (residency-wave-guard-track-switcher))
                 (still-act?   (if (and borrowed? need-borrow? (track-switch-coordinator? sw))
                                 (eq? (%rwg-switcher-track-state sw tid 'active) 'active)
                                 borrowed?)))
            (when (and borrowed? need-borrow? (not still-act?))
              (floor-governor-release-wave-borrow! (:- fg memory-floor-gov) 'model tid))
            (if (not still-act?)
              (begin
                ;; Never credit a hibernated/unexecuted wave as a clean GPU probe!
                (when (and is-probe? (residency-circuit-breaker? cb))
                  (circuit-breaker-abort-probe! (:- cb residency-breaker) cb-ep))
                (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 3 1)
                (on-deny 'track-hibernated-or-switching))
              (let ((t0 (%now-us))
                    (warn? (eq? (residency-wave-budget-pressure budget) 'warn))
                    (raised? #f))
                (when is-probe?
                  (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 11 1))
                (when need-borrow?
                  (atomic-fxbox-fetch-add! %rwg-active-borrows-b 1 (memory-order acquire-release))
                  (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 0 1))
                (when warn?
                  (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 6 1))
                (let ((res
                       (with-cleanup-fast
                         (let* ((dt-clean (fxmax 0 (fx- (%now-us) t0)))
                                (wc-raw   (cond
                                            ((atomic-box? wave-count-opt)
                                             (let ((v (atomic-box-ref wave-count-opt)))
                                               (if (fixnum? v) (:- v :fixnum) 1)))
                                            ((fixnum? wave-count-opt) (:- wave-count-opt :fixnum))
                                            (else 1)))
                                ;; Amortize multi-chunk prefill by actual GPU wave count so
                                ;; N sequential prefill waves report true per-wave Metal latency
                                ;; (while wc == 0 metadata/prefix blits never pollute compute EWMA!).
                                (rep-us   (cond
                                            ((and (not raised?) (fx<= wc-raw 0)) 0)
                                            ((fx> wc-raw 1) (fxquotient dt-clean wc-raw))
                                            (else dt-clean))))
                           ;; Release `'model` wave-borrow BEFORE circuit-breaker exit hooks run!
                           (when need-borrow?
                             (floor-governor-release-wave-borrow! (:- fg memory-floor-gov) 'model tid)
                             (atomic-fxbox-fetch-add! %rwg-active-borrows-b -1 (memory-order acquire-release))
                             (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 1 1))
                           (when (residency-circuit-breaker? cb)
                             (circuit-breaker-exit-wave!
                               (:- cb residency-breaker) is-probe? rep-us (not raised?) #f cb-ep)))
                         (with-exception-handler
                           (let ((prev (current-exception-handler)))
                             (lambda (e)
                               (set! raised? #t)
                               (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 8 1)
                               (prev e)))
                           wave-thunk))))
                  (let ((dt-us (fxmax 0 (fx- (%now-us) t0))))
                    (atomic-fxbox-set! %rwg-last-wave-us-b dt-us (memory-order release))
                    (when (and (not raised?)
                               (residency-wave-budget-yield-on-exceed? budget)
                               (fx>= dt-us (residency-wave-budget-vsync-cap-us budget)))
                      (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 4 1)
                      (host-thread-yield!)))
                  res)))))))))

;; ============================================================================
;; 4. Guarded Real-Weight Actuator & Progressive `.kbp` Decoder Adapters
;; ============================================================================

(defstruct residency-guarded-wave-actuator
  ((inner   : :t)       ;; WaveActuatorIface
   (fg-opt  : :t)       ;; #f (process default) or memory-floor-gov
   (track   : :symbol))
  final: #t)

(def (%rwg-exec-wave! (self : residency-guarded-wave-actuator)
                      sync-s32 sync-n draft-s32 draft-n mcde-ok?)
  (using (g self :- residency-guarded-wave-actuator)
    (let* ((budget (residency-wave-guard-snapshot-budget #f (:- draft-n :fixnum) #f g.fg-opt g.track))
           (eff-dn (fxmin (:- draft-n :fixnum) (residency-wave-budget-max-gamma budget))))
      (residency-wave-guard-execute!
        (lambda ()
          (using (act (:- g.inner WaveActuatorIface) :- WaveActuatorIface)
            (act.exec-coalesced-wave! sync-s32 sync-n draft-s32 eff-dn mcde-ok?)))
        (lambda (_reason) (vector 0 -1 0 #f 0))
        g.fg-opt g.track))))

(implement WaveActuatorIface residency-guarded-wave-actuator
  (exec-coalesced-wave! %rwg-exec-wave!))

(def (wrap-residency-guarded-wave-actuator inner-iface (fg-opt #f) (track-id : :symbol := 'primary-gen))
  (WaveActuatorIface (make-residency-guarded-wave-actuator inner-iface fg-opt track-id)))

(defstruct residency-guarded-batched-actuator
  ((inner   : :t)       ;; BatchedWaveActuatorIface
   (fg-opt  : :t)
   (track   : :symbol))
  final: #t)

(def (%rwg-exec-batched! (self : residency-guarded-batched-actuator)
                         hole-ids sync-vecs sync-lens draft-vecs draft-lens cone-masks batch-n mcde-flags)
  (using (g self :- residency-guarded-batched-actuator)
    (let ((bn (:- batch-n :fixnum)))
      (residency-wave-guard-execute!
        (lambda ()
          (using (act (:- g.inner BatchedWaveActuatorIface) :- BatchedWaveActuatorIface)
            (act.exec-batched-mcone-wave!
              hole-ids sync-vecs sync-lens draft-vecs draft-lens cone-masks bn mcde-flags)))
        (lambda (_reason)
          (vector (make-vector bn (vector 0 -1 0 #f 0)) 0))
        g.fg-opt g.track))))

(implement BatchedWaveActuatorIface residency-guarded-batched-actuator
  (exec-batched-mcone-wave! %rwg-exec-batched!))

(def (wrap-residency-guarded-batched-actuator inner-iface (fg-opt #f) (track-id : :symbol := 'primary-gen))
  (BatchedWaveActuatorIface (make-residency-guarded-batched-actuator inner-iface fg-opt track-id)))

(defstruct residency-guarded-kbp-decoder
  ((inner   : :t)       ;; ProgressiveBitPlaneIface
   (fg-opt  : :t)
   (track   : :symbol))
  final: #t)

(def (%rwg-eval-msb! (self : residency-guarded-kbp-decoder) req-id step-idx prompt-hash)
  (using (g self :- residency-guarded-kbp-decoder)
    (residency-wave-guard-execute!
      (lambda ()
        (using (dec (:- g.inner ProgressiveBitPlaneIface) :- ProgressiveBitPlaneIface)
          (dec.eval-msb-plane! req-id step-idx prompt-hash)))
      (lambda (_reason)
        ;; Fail-closed wide-separated sentinel with 0 bytes so caller aborts cleanly
        (make-msb-plane-probe
          (:- req-id :string) (:- step-idx :fixnum) -1 0 0 0 0 0 0 ""))
      g.fg-opt g.track)))

(def (%rwg-upgrade-lsb! (self : residency-guarded-kbp-decoder) reqs)
  (using (g self :- residency-guarded-kbp-decoder)
    (let ((budget (residency-wave-guard-snapshot-budget #f #f #f g.fg-opt g.track)))
      (if (not (residency-wave-budget-allow-plane1-lsb? budget))
        (begin
          (telemetry-sink-record-slot! default-residency-wave-guard-telemetry-sink 9 1)
          (map (lambda (r)
                 (let ((lr (:- r lsb-upgrade-request)))
                   (make-lsb-upgrade-result
                     (lsb-upgrade-request-req-id lr)
                     (lsb-upgrade-request-step-idx lr)
                     0 0 0 "" 0 'aborted-residency-pressure)))
               (:- reqs :list)))
        (residency-wave-guard-execute!
          (lambda ()
            (using (dec (:- g.inner ProgressiveBitPlaneIface) :- ProgressiveBitPlaneIface)
              (dec.upgrade-lsb-batch! reqs)))
          (lambda (_reason)
            (map (lambda (r)
                   (let ((lr (:- r lsb-upgrade-request)))
                     (make-lsb-upgrade-result
                       (lsb-upgrade-request-req-id lr)
                       (lsb-upgrade-request-step-idx lr)
                       0 0 0 "" 0 'aborted-residency-pressure)))
                 (:- reqs :list)))
          g.fg-opt g.track)))))

(implement ProgressiveBitPlaneIface residency-guarded-kbp-decoder
  (eval-msb-plane!   %rwg-eval-msb!)
  (upgrade-lsb-batch! %rwg-upgrade-lsb!))

(def (wrap-residency-guarded-kbp-decoder inner-iface (fg-opt #f) (track-id : :symbol := 'primary-gen))
  (ProgressiveBitPlaneIface (make-residency-guarded-kbp-decoder inner-iface fg-opt track-id)))

;; ============================================================================
;; 5. Metrics Snapshots (`alist` + JSON hash for `/metrics` & `/health`)
;; ============================================================================

(def (residency-wave-guard-metrics) => :list
  (let* ((b   (residency-wave-guard-snapshot-budget))
         (cb  (residency-wave-guard-circuit-breaker))
         (cbm (and (residency-circuit-breaker? cb)
                   (circuit-breaker-metrics (:- cb residency-breaker)))))
    `((bound?                    . ,(if (memory-floor-gov? (residency-wave-guard-floor-governor)) #t #f))
      (breaker-bound?            . ,(if cbm #t #f))
      (breaker-state             . ,(if cbm (cdr (assq 'state cbm)) 'unbound))
      (breaker-trip-reason       . ,(if cbm (cdr (assq 'trip-reason cbm)) 'none))
      (breaker-r-trip-mib        . ,(if cbm (cdr (assq 'r-trip-mib cbm)) 0))
      (breaker-r-recover-mib     . ,(if cbm (cdr (assq 'r-recover-mib cbm)) 0))
      (breaker-r-warn-mib        . ,(if cbm (cdr (assq 'r-warn-mib cbm)) 0))
      (breaker-gpu-cap-mib       . ,(if cbm (cdr (assq 'gpu-cap-mib cbm)) 0))
      (breaker-ewma-wave-us      . ,(if cbm (cdr (assq 'ewma-wave-us cbm)) 0))
      (breaker-total-trips       . ,(if cbm (cdr (assq 'total-trips cbm)) 0))
      (track-id                  . ,(residency-wave-guard-track-id))
      (track-state               . ,(residency-wave-budget-track-state b))
      (pressure                  . ,(residency-wave-budget-pressure b))
      (admit-gpu-wave?           . ,(residency-wave-budget-admit-gpu-wave? b))
      (active-borrows            . ,(atomic-fxbox-ref %rwg-active-borrows-b (memory-order acquire)))
      (last-wave-us              . ,(residency-wave-guard-last-wave-us))
      (borrows-acquired          . ,(%rwg-slot 0))
      (borrows-released          . ,(%rwg-slot 1))
      (denials-pressure          . ,(%rwg-slot 2))
      (denials-hibernated        . ,(%rwg-slot 3))
      (vsync-yields              . ,(%rwg-slot 4))
      (reclaim-triggers          . ,(%rwg-slot 5))
      (warn-throttled-waves      . ,(%rwg-slot 6))
      (zero-gpu-pressure-saves   . ,(%rwg-slot 7))
      (wave-exceptions           . ,(%rwg-slot 8))
      (plane1-shed-under-pressure . ,(%rwg-slot 9))
      (breaker-open-denials      . ,(%rwg-slot 10))
      (breaker-half-open-probes  . ,(%rwg-slot 11)))))

(def (residency-wave-guard-metrics-hash)
  (let ((m (residency-wave-guard-metrics)))
    (hash ("bound"                       (cdr (assq 'bound? m)))
          ("breaker_bound"               (cdr (assq 'breaker-bound? m)))
          ("breaker_state"               (symbol->string (cdr (assq 'breaker-state m))))
          ("breaker_trip_reason"         (symbol->string (cdr (assq 'breaker-trip-reason m))))
          ("breaker_r_trip_mib"          (cdr (assq 'breaker-r-trip-mib m)))
          ("breaker_r_recover_mib"       (cdr (assq 'breaker-r-recover-mib m)))
          ("breaker_r_warn_mib"          (cdr (assq 'breaker-r-warn-mib m)))
          ("breaker_gpu_cap_mib"         (cdr (assq 'breaker-gpu-cap-mib m)))
          ("breaker_ewma_wave_us"        (cdr (assq 'breaker-ewma-wave-us m)))
          ("breaker_total_trips"         (cdr (assq 'breaker-total-trips m)))
          ("track_id"                    (symbol->string (cdr (assq 'track-id m))))
          ("track_state"                 (symbol->string (cdr (assq 'track-state m))))
          ("pressure"                    (symbol->string (cdr (assq 'pressure m))))
          ("admit_gpu_wave"              (cdr (assq 'admit-gpu-wave? m)))
          ("active_borrows"              (cdr (assq 'active-borrows m)))
          ("last_wave_us"                (cdr (assq 'last-wave-us m)))
          ("borrows_acquired"            (cdr (assq 'borrows-acquired m)))
          ("borrows_released"            (cdr (assq 'borrows-released m)))
          ("denials_pressure"            (cdr (assq 'denials-pressure m)))
          ("denials_hibernated"          (cdr (assq 'denials-hibernated m)))
          ("vsync_yields"                (cdr (assq 'vsync-yields m)))
          ("reclaim_triggers"            (cdr (assq 'reclaim-triggers m)))
          ("warn_throttled_waves"        (cdr (assq 'warn-throttled-waves m)))
          ("zero_gpu_pressure_saves"     (cdr (assq 'zero-gpu-pressure-saves m)))
          ("wave_exceptions"             (cdr (assq 'wave-exceptions m)))
          ("plane1_shed_under_pressure"  (cdr (assq 'plane1-shed-under-pressure m)))
          ("breaker_open_denials"        (cdr (assq 'breaker-open-denials m)))
          ("breaker_half_open_probes"    (cdr (assq 'breaker-half-open-probes m))))))

;; Publish live single-authority horizon state into `SliceResidencyGovernor`
;; at module init so lower-layer planes (`kv-slice-worker`, `spec-verify`, `pareto-kdt`,
;; `scheduler-credit`, `layer-slice-continuation`) react to live breaker trips with zero cycles.
(slice-residency-register-horizon-probe!
  (lambda ()
    (let-values (((adm? plvl _vs) (residency-wave-guard-horizon-state)))
      (values adm? plvl (memory-governor-admit-allowed?)))))

(defstruct residency-wave-guard-adapter () final: #t)
(defmethod {snapshot-budget residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-snapshot-budget)))
(defmethod {live-horizon-state residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-horizon-state)))
(defmethod {floor-governor residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-floor-governor)))
(defmethod {circuit-breaker residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-circuit-breaker)))
(defmethod {track-switcher residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-track-switcher)))
(defmethod {track-id residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-track-id)))
(defmethod {last-wave-us residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-last-wave-us)))
(defmethod {metrics residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-metrics)))
(defmethod {metrics-hash residency-wave-guard-adapter} (lambda (_self) (residency-wave-guard-metrics-hash)))
(defmethod {reset-metrics! residency-wave-guard-adapter} (lambda (_self) (reset-residency-wave-guard-metrics!)))

(def (make-residency-wave-guard-iface)
  (ResidencyWaveGuardIface (make-residency-wave-guard-adapter)))
