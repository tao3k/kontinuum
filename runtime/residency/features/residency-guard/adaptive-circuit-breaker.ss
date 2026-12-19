;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Adaptive Concave Sublinear Residency Sizing & Multi-Level
;;; Hysteresis Circuit Breaker (`runtime/residency-guard/adaptive-circuit-breaker.ss`):
;;;
;;; Replaces legacy hardcoded machine-RAM floors (`8 GiB` / `31%` / static
;;; `base-holes=8, base-gamma=8, base-vsync=12000`) with a scientifically derived,
;;; hardware-probed protection & circuit-breaker model mechanized 1-to-1 in
;;; `dev/proofs/lean/AdaptiveResidencyCircuitBreakerSafety.lean` (unbounded math)
;;; and `dev/proofs/quint/adaptive-residency-circuit-breaker/` (concurrent races):
;;;
;;;   1. Concave Sublinear OS Reserve (`R_os(H) = clamp(base + k*isqrt(H), H/16, 40%*H)`):
;;;      8G->3.2G, 16G->4.5G, 32G->5.95G, 64G->8.0G, 128G->10.9G, 192G->13.1G reserve.
;;;   2. Strictly Ordered Non-Oscillating Hysteresis Watermarks:
;;;      `0 < R_trip + 256 <= R_recover <= R_warn < H`
;;;   3. 4-State Multi-Signal Circuit Breaker (`'closed | 'degraded | 'half-open | 'open`):
;;;      - Trips on ANY of: memory floor breach (`avail < R_trip`), kernel VM critical,
;;;        swapout/pageout/burn velocity spike, consecutive GPU VSync-SLO overruns,
;;;        or consecutive GPU wave faults/NaNs.
;;;      - `OPEN`: admits 0 GPU waves, fires ABBA-free `on-trip` eviction hooks
;;;        (KV/GDN prefix slot trim + reclaim), routes eligible traffic to Tier 0/1.
;;;      - `HALF_OPEN`: requires exponential cooldown elapsed + `avail >= R_recover` +
;;;        `swapout_rate == 0`; atomic CAS admits AT MOST 1 bounded probe wave
;;;        (`max-holes <= 1, max-gamma <= 1`) before closing after `M_ok` clean probes.
;;;   4. Hardware-Derived Wave Caps: derives `(base-holes, base-gamma, base-vsync-us)`
;;;      from probed P-core count, display refresh Hz, and live EWMA GPU wave latency.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO
;;; `ObjectContract.`, ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        "objects.ss"
        :tao3k/kontinuum/std/lease/memory-floor-governor
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy breaker-birth-effective-burn-rate)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy
                 shannon-bpat-resident-breaker-avail shannon-bpat-birth-swapout-rate shannon-bpat-live-swapout-effective)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count) (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  ;; 1. Pure Hardware-Adaptive Sizing & Watermark Math (Lean 4 Exact)
  adaptive-isqrt
  adaptive-os-reserve-mib
  adaptive-gpu-working-set-cap-mib
  adaptive-safe-model-ceiling-mib
  adaptive-watermarks-mib
  adaptive-headroom-scale-pct
  adaptive-exponential-cooldown-ms
  adaptive-derive-hardware-wave-caps
  (struct-out adaptive-breaker-budget)
  adaptive-compute-breaker-budget

  ;; 2. POO Hardware-Adaptive Policies (Extending `MemoryFloorPolicy.`)
  AdaptiveHardwareResidencyPolicy.
  AdaptiveServerResidencyPolicy.

  ;; 3. Multi-Level 4-State Thread-Safe Circuit Breaker
  (struct-out residency-breaker)
  residency-circuit-breaker?
  make-residency-circuit-breaker
  make-host-probed-residency-circuit-breaker
  circuit-breaker-state
  circuit-breaker-watermarks
  circuit-breaker-hardware-caps
  circuit-breaker-ingest-telemetry!
  circuit-breaker-refresh-host-telemetry!
  circuit-breaker-snapshot-budget
  circuit-breaker-try-enter-wave!
  circuit-breaker-wave-epoch
  circuit-breaker-abort-probe!
  circuit-breaker-exit-wave!
  circuit-breaker-register-evict-hook!
  circuit-breaker-unregister-evict-hook!
  circuit-breaker-force-trip!
  circuit-breaker-reset!
  circuit-breaker-metrics
  circuit-breaker-metrics-hash)

;; ============================================================================
;; 1. Pure Integer Hardware-Adaptive Reserve, Watermarks & Wave Caps
;;    (Exact 1-to-1 Mechanization of `AdaptiveResidencyCircuitBreakerSafety.lean`)
;; ============================================================================

;; Exact integer floor square root (`floor(sqrt(n))`).
(def (adaptive-isqrt (n : :fixnum)) => :fixnum
  (if (fx<= n 0)
    0
    (let lp ((x n))
      (let ((nx (fxquotient (fx+ x (fxquotient n x)) 2)))
        (if (fx>= nx x) x (lp nx))))))

;; Concave sublinear OS reserve (MiB):
;;   R_raw(H) = base + k * isqrt(H)
;;   R_os(H)  = min(40*H/100, max(H/16, R_raw(H)))
(def (adaptive-os-reserve-mib (total-ram-mib : :fixnum)
                              (unified? : :boolean := #t)) => :fixnum
  (let* ((h    (fxmax 0 total-ram-mib))
         (sq   (adaptive-isqrt h))
         (raw  (if unified? (fx+ 1024 (fx* 28 sq)) (fx+ 768 (fx* 16 sq))))
         (lo   (fxquotient h 16))
         (hi   (fxquotient (fx* 40 h) 100)))
    (fxmin hi (fxmax lo raw))))

;; Scale-invariant GPU working-set ceiling (`REQ-DELC-65`):
;; Smooth monotonic clamp `[floor(2*H/3), floor(3*H/4)]` around `H - R_os(H)`
;; on unified memory (zero hardware-specific step cliffs!), `85% H` on discrete.
(def (adaptive-gpu-working-set-cap-mib (total-ram-mib : :fixnum)
                                       (unified? : :boolean := #t)
                                       (gpu-hint-mib : :fixnum := 0)) => :fixnum
  (let ((h (fxmax 0 total-ram-mib)))
    (cond
      ((fx> gpu-hint-mib 0) (fxmin h gpu-hint-mib))
      (unified?
       (let* ((ros (adaptive-os-reserve-mib h #t))
              (rem (fxmax 0 (fx- h ros)))
              (lo  (fxquotient (fx* 2 h) 3))
              (hi  (fxquotient (fx* 3 h) 4)))
         (fxmin hi (fxmax lo rem))))
      (else
       (fxquotient (fx* 85 h) 100)))))

;; Safe model working-set ceiling never encroaches on `adaptive-os-reserve-mib`.
(def (adaptive-safe-model-ceiling-mib (total-ram-mib : :fixnum)
                                      (unified? : :boolean := #t)
                                      (gpu-hint-mib : :fixnum := 0)) => :fixnum
  (let* ((h    (fxmax 0 total-ram-mib))
         (ros  (adaptive-os-reserve-mib h unified?))
         (gcap (adaptive-gpu-working-set-cap-mib h unified? gpu-hint-mib)))
    (fxmin (fxmax 0 (fx- h ros)) gcap)))

;; Strictly ordered hysteresis watermarks: `(values r-trip r-recover r-warn)`
;; Guaranteed: `0 <= r-trip < r-recover <= r-warn < H` for ALL `H >= 64 MiB`,
;; and `r-trip + 256 <= r-recover <= r-warn` whenever `r-warn >= 1024`.
(def (adaptive-watermarks-mib (total-ram-mib : :fixnum)
                              (unified? : :boolean := #t))
  (let* ((rw  (adaptive-os-reserve-mib total-ram-mib unified?))
         (rt  (fxquotient rw 2))
         (gap (fxmax 1 (fxquotient (fxmax 0 (fx- rw rt)) 2)))
         (rr  (fxmin rw (fx+ rt (if (fx>= rw 1024) (fxmax 256 gap) gap)))))
    (values rt rr rw)))

;; Proportional AIMD headroom scale `rho in [0, 100]` across `[r-trip, r-warn]`.
(def (adaptive-headroom-scale-pct (avail-mib : :fixnum)
                                  (r-trip : :fixnum)
                                  (r-warn : :fixnum)) => :fixnum
  (cond
    ((fx<= avail-mib r-trip) 0)
    ((fx>= avail-mib r-warn) 100)
    (else
     (fxmin 100
            (fxquotient (fx* (fx- avail-mib r-trip) 100)
                        (fxmax 1 (fx- r-warn r-trip)))))))

;; Bounded exponential cooldown backoff (ms): `min(max-ms, base-ms * 2^(min(trip-1, 5)))`.
(def (adaptive-exponential-cooldown-ms (trip-count : :fixnum)
                                       (base-ms : :fixnum := 500)
                                       (max-ms : :fixnum := 16000)) => :fixnum
  (let* ((sh   (fxmin 5 (fxmax 0 (fx- trip-count 1))))
         (mult (fxarithmetic-shift-left 1 sh)))
    (fxmin max-ms (fx* (fxmax 1 base-ms) mult))))

;; Hardware-derived base GPU wave caps (eliminates hardcoded 8/8/12000!).
;; Compares live `ewma-wave-us` against self-calibrated `baseline-wave-us` (so
;; normal 50-150ms LLM Metal waves run at full SIMD tile efficiency, while true
;; REQ-DELC-68: Continuous, scale-invariant, Lipschitz-bounded hardware wave caps
;; (ZERO 65536/24576/12288 step cliffs, ZERO 4.4x gamma drop at 24 GiB, ZERO 16-hole server cap!).
;;   - `mem_holes(H) = clamp(2 + floor(H / 4096), 2, 64)`
;;   - `holes(H, P)  = max(2, min(max(1, P), mem_holes(H)))`
;;   - `base_gamma(H)= clamp(3 + floor(H / 1024), 3, 63)`
;;   - Smooth thermal back-off preserves `3 <= gamma <= base_gamma(H) <= 63`.
;; Returns `(values base-holes base-gamma base-vsync-us)`.
(def (adaptive-derive-hardware-wave-caps (total-ram-mib : :fixnum)
                                         (pcores : :fixnum)
                                         (display-hz : :fixnum := 60)
                                         (ewma-wave-us : :fixnum := 0)
                                         (unified? : :boolean := #t)
                                         (baseline-wave-us : :fixnum := 0))
  (let* ((h      (fxmax 64 total-ram-mib))
         (pc     (fxmax 1 pcores))
         ;; Interactive VSync frame budget: 70% of display frame period (60Hz -> 11666us,
         ;; 120Hz ProMotion -> 5833us), or 50000us on headless servers (`display-hz <= 0`).
         (vsync  (if (and unified? (fx> display-hz 0))
                   (fxmax 4000 (fxquotient (fx* 700000 1) display-hz))
                   50000))
         ;; Continuous monotonic hole scaling (Lipschitz <= 1 per 4 GiB, range [2, 64]).
         (mem-h  (fxmax 2 (fxmin 64 (fx+ 2 (fxquotient h 4096)))))
         (holes  (fxmax 2 (fxmin pc mem-h)))
         ;; Continuous monotonic gamma scaling (Lipschitz <= 1 per 1 GiB, range [3, 63]).
         (base-g (fxmax 3 (fxmin 63 (fx+ 3 (fxquotient h 1024)))))
         (gamma  (cond
                   ((and (fx> baseline-wave-us 0)
                         (fx> ewma-wave-us (fxmax 200000 (fx* baseline-wave-us 4))))
                    (fxmax 3 (fxquotient base-g 4)))
                   ((and (fx> baseline-wave-us 0)
                         (fx> ewma-wave-us (fxmax 120000 (fx* baseline-wave-us 3))))
                    (fxmax 3 (fxquotient base-g 2)))
                   (else base-g))))
    (values holes gamma vsync)))

(defstruct adaptive-breaker-budget
  ((admit-gpu-wave?    : :boolean)
   (state              : :symbol)   ;; 'closed | 'degraded | 'half-open | 'open
   (max-holes          : :fixnum)
   (max-gamma          : :fixnum)
   (vsync-cap-us       : :fixnum)
   (allow-lane-b?      : :boolean)
   (allow-plane1-lsb?  : :boolean)
   (yield-on-exceed?   : :boolean)
   (headroom-scale-pct : :fixnum)
   (is-probe?          : :boolean))
  id: tao3k/kontinuum#adaptive-breaker-budget
  transparent: #t
  final: #t)

(def (adaptive-compute-breaker-budget (st : :symbol)
                                      (avail-mib : :fixnum)
                                      (r-trip : :fixnum)
                                      (r-warn : :fixnum)
                                      (base-holes : :fixnum)
                                      (base-gamma : :fixnum)
                                      (base-vsync-us : :fixnum))
  => adaptive-breaker-budget
  (let ((bh (fxmax 0 base-holes))
        (bg (fxmax 0 base-gamma))
        (bv (fxmax 0 base-vsync-us)))
    (case st
      ((open)
       (make-adaptive-breaker-budget #f 'open 0 0 0 #f #f #t 0 #f))
      ((half-open)
       (make-adaptive-breaker-budget
         #t 'half-open (fxmin bh 1) (fxmin bg 1) (fxmin bv 8000) #f #f #t 10 #t))
      ((degraded)
       (let* ((rho   (adaptive-headroom-scale-pct avail-mib r-trip r-warn))
              (scale (fxmax 20 rho))
              (vsc   (fxmax 50 rho))
              (mh    (fxmin bh (fxmax 1 (fxquotient (fx* bh scale) 100))))
              (mg    (fxmin bg (fxmax 1 (fxquotient (fx* bg scale) 100))))
              (mv    (fxmin bv (fxmax 4000 (fxquotient (fx* bv vsc) 100)))))
         (make-adaptive-breaker-budget
           #t 'degraded mh mg mv #f (fx>= rho 50) #t rho #f)))
      (else
       (make-adaptive-breaker-budget #t 'closed bh bg bv #t #t #f 100 #f)))))

;; ============================================================================
;; 2. POO Hardware-Adaptive Policies (Zero Hardcoded Machine GiB!)
;; ============================================================================

(.def (AdaptiveHardwareResidencyPolicy. @ MemoryFloorPolicy.)
  feature-name: 'adaptive-hardware-residency-policy
  implementation-name: 'concave-sublinear-hardware-adaptive-residency-policy
  policy-id: "adaptive-hardware-unified-residency"
  platform-kind: 'desktop-unified
  min-os-reserve-pct: 18
  min-os-reserve-floor-mib: 1024
  max-active-primaries: 1
  max-active-aux: 1
  default-aux-cap-mib: 3200
  unified-memory?: #t
  memory-floor-mib: 65536
  min-working-scratch-mib: 256
  max-pin-ratio-pct: 75
  .compute-os-reserve-mib:
    (lambda (policy total-ram-mib)
      (adaptive-os-reserve-mib total-ram-mib (.@ policy unified-memory?)))
  .reserve-feasible?:
    (lambda (policy total-ram-mib os-rsv)
      (and (fx>= total-ram-mib 4096)
           (fx>= os-rsv (fxquotient total-ram-mib 16))
           (fx<= os-rsv (fxquotient (fx* 40 total-ram-mib) 100)))))

(.def (AdaptiveServerResidencyPolicy. @ AdaptiveHardwareResidencyPolicy.)
  policy-id: "adaptive-hardware-discrete-server-residency"
  platform-kind: 'server-discrete-vram
  min-os-reserve-pct: 10
  min-os-reserve-floor-mib: 768
  unified-memory?: #f
  memory-floor-mib: 262144)

;; ============================================================================
;; 3. Single-Authority Multi-Level 4-State Thread-Safe Circuit Breaker
;; ============================================================================

(def (%cb-now-us) => :fixnum
  (:- (inexact->exact (floor (* (:- (host-clock-now-s) :flonum) 1000000.0))) :fixnum))

(defstruct residency-breaker
  ((mu                   : :t)
   (total-ram-mib        : :fixnum)
   (unified-memory?      : :boolean)
   (pcores               : :fixnum)
   (display-hz           : :fixnum)
   (gpu-cap-mib          : :fixnum)
   (r-trip-mib           : :fixnum)
   (r-recover-mib        : :fixnum)
   (r-warn-mib           : :fixnum)
   ;; Configurable control thresholds (all derived from hardware, zero magic RAM GiB)
   (base-cooldown-ms     : :fixnum)
   (max-cooldown-ms      : :fixnum)
   (probe-ok-target      : :fixnum)
   (fault-trip-limit     : :fixnum)
   (slow-trip-limit      : :fixnum)
   (slo-breach-mult      : :fixnum)
   (slo-floor-us         : :fixnum)   ;; minimum anomaly stall threshold (us, default 250ms)
   (swapout-trip-rate    : :fixnum)
   (pageout-trip-rate    : :fixnum)
   (burn-trip-mib-s      : :fixnum)
   ;; Mutable state protected by `mu` (plus atomic fast-path state/probe latches)
   (state                : :symbol)   ;; 'closed | 'degraded | 'half-open | 'open
   (trip-reason          : :symbol)   ;; 'none | 'memory-floor | 'kernel-critical | 'swap-velocity | 'burn-velocity | 'latency-slo | 'wave-fault | 'manual
   (last-avail-mib       : :fixnum)
   (last-zero-swap-mib   : :fixnum)
   (last-swapout-rate    : :fixnum)
   (last-pageout-rate    : :fixnum)
   (last-burn-rate       : :fixnum)
   (last-kernel-crit?    : :boolean)
   (open-until-us        : :fixnum)
   (trip-count           : :fixnum)
   (total-trips          : :fixnum)
   (total-recoveries     : :fixnum)
   (total-probes         : :fixnum)
   (total-open-denials   : :fixnum)
   (consec-faults        : :fixnum)
   (consec-slow-waves    : :fixnum)
   (probe-ok-streak      : :fixnum)
   (ewma-wave-us         : :fixnum)
   (baseline-wave-us     : :fixnum)   ;; self-calibrated healthy wave latency floor (us)
   (wave-epoch           : :fixnum)   ;; monotonic epoch fencing stale pre-trip / post-reset exits
   (active-probe-epoch   : :fixnum)   ;; 0 when no probe active; exact epoch of the live HALF_OPEN probe
   probe-in-flight-b                  ;; atomic-fxbox (0 or 1 — strict single-probe CAS!)
   (evict-hooks          : :list))    ;; list of `(cons id thunk)` run OUTSIDE lock on trip
  id: tao3k/kontinuum#residency-circuit-breaker
  final: #t)

(def residency-circuit-breaker? residency-breaker?)

(def (make-residency-circuit-breaker (total-ram-mib : :fixnum)
                                     unified?: (unified? #t)
                                     pcores: (pcores 0)
                                     display-hz: (display-hz 60)
                                     gpu-hint-mib: (gpu-hint 0)
                                     init-avail-mib: (init-avail #f)
                                     base-cooldown-ms: (base-cool 500)
                                     max-cooldown-ms: (max-cool 16000)
                                     probe-ok-target: (probe-ok 2)
                                     fault-trip-limit: (fault-lim 2)
                                     slow-trip-limit: (slow-lim 4)
                                     slo-breach-mult: (slo-mult 4)
                                     slo-floor-us: (slo-flr 1500000)
                                     swapout-trip-rate: (sw-trip 64)
                                     pageout-trip-rate: (po-trip 64)
                                     burn-trip-mib-s: (burn-trip 0))
  => residency-breaker
  (let* ((h    (fxmax 4096 total-ram-mib))
         (pc   (if (fx> pcores 0) pcores (fxmax 2 (host-os-port-processor-count))))
         (gcap (adaptive-gpu-working-set-cap-mib h unified? gpu-hint)))
    (let-values (((rt rr rw) (adaptive-watermarks-mib h unified?)))
      (let* ((av0    (if (and (fixnum? init-avail) (fx>= init-avail 0))
                       (fxmin h init-avail)
                       (fxmax rw (fx- h rw))))
             ;; Default burn-velocity trip scales with host RAM (`max(256, H / 32)` MiB/s)
             (b-trip (if (fx> burn-trip 0) burn-trip (fxmax 256 (fxquotient h 32))))
             (st0    (cond ((fx< av0 rt) 'open)
                           ((fx< av0 rw) 'degraded)
                           (else 'closed))))
        (make-residency-breaker
          (make-completion-fifo-gate 'residency-circuit-breaker)
          h unified? pc display-hz gcap rt rr rw
          (fxmax 1 base-cool) (fxmax (fxmax 1 base-cool) max-cool)
          (fxmax 1 probe-ok) (fxmax 1 fault-lim) (fxmax 1 slow-lim)
          (fxmax 2 slo-mult) (fxmax 10000 slo-flr)
          (fxmax 1 sw-trip) (fxmax 1 po-trip) b-trip
          st0 (if (eq? st0 'open) 'memory-floor 'none)
          av0 av0 0 0 0 #f
          (if (eq? st0 'open) (fx+ (%cb-now-us) (fx* (fxmax 1 base-cool) 1000)) 0)
          (if (eq? st0 'open) 1 0) (if (eq? st0 'open) 1 0)
          0 0 0 0 0 0 0 0
          1 0
          (make-atomic-fxbox 0) '())))))

(def (make-host-probed-residency-circuit-breaker (display-hz : :fixnum := 60)) => residency-breaker
  (let ((t (host-os-detailed-memory-telemetry)))
    (using (ht t :- host-memory-telemetry)
      (let* ((h (fxmax 4096 ht.total-ram-mib))
             (rr0 (let-values (((_rt rr _rw) (adaptive-watermarks-mib h ht.unified-memory?))) rr))
             (av-eff (shannon-bpat-resident-breaker-avail ht.effective-avail-mib ht.total-ram-mib ht.kernel-free-pct ht.kernel-pressure-level rr0))
             (sw-eff (shannon-bpat-birth-swapout-rate #t ht.swapout-pages-per-s ht.effective-avail-mib ht.kernel-free-pct ht.kernel-pressure-level))
             (cb (make-residency-circuit-breaker h unified?: ht.unified-memory? pcores: (fxmax 2 (if (fx> ht.pcores 0) ht.pcores ht.ncpu))
                   display-hz: (if ht.unified-memory? display-hz 0) gpu-hint-mib: ht.gpu-working-set-cap-mib init-avail-mib: av-eff)))
        (circuit-breaker-ingest-telemetry!
          cb av-eff sw-eff (if (and (fx= sw-eff 0) (fx< ht.kernel-pressure-level 2) (fx>= av-eff rr0)) 0 ht.pageout-pages-per-s)
          (breaker-birth-effective-burn-rate ht.avail-burn-mib-per-s #t) (fx>= ht.kernel-pressure-level 2))
        cb))))

(def (%cb-run-evict-hooks! hooks) => :void
  (for-each
    (lambda (entry)
      (let ((fn (cdr entry)))
        (when (procedure? fn)
          (with-catch (lambda (e) (display (string-append "[circuit-breaker] evict hook fault: " (error-message e) "\n") (host-console-error-port))) fn))))
    hooks)
  (void))

;; Must be called with `cb.mu` held; returns list of evict hooks to invoke AFTER unlock.
(def (%cb-trip-locked! (cb : residency-breaker) (reason : :symbol) (now-us : :fixnum)) => :list
  (using (c cb :- residency-breaker)
    ;; SB-31a: Polling refresh while ALREADY `'open` must NOT exponentially ratchet cooldown to 16s!
    (let* ((was-open? (eq? c.state 'open))
           (next-tc   (if was-open? (fxmax 1 c.trip-count) (fx+ c.trip-count 1)))
           (cool-ms   (if was-open? c.base-cooldown-ms (adaptive-exponential-cooldown-ms next-tc c.base-cooldown-ms c.max-cooldown-ms))))
      (set! c.state 'open) (set! c.trip-reason reason)
      (set! c.trip-count next-tc) (unless was-open? (set! c.total-trips (fx+ c.total-trips 1)))
      (set! c.open-until-us (if was-open? (fxmax c.open-until-us (fx+ now-us (fx* cool-ms 1000))) (fx+ now-us (fx* cool-ms 1000))))
      (set! c.probe-ok-streak 0) (set! c.wave-epoch (fx+ c.wave-epoch 1)) (set! c.active-probe-epoch 0)
      (atomic-fxbox-set! c.probe-in-flight-b 0 (memory-order release))
      (if was-open? '() c.evict-hooks))))

(def (circuit-breaker-state (cb : residency-breaker)) => :symbol
  (:- (with-completion-fifo-gate (residency-breaker-mu cb)
        (residency-breaker-state cb))
      :symbol))

(def (circuit-breaker-wave-epoch (cb : residency-breaker)) => :fixnum
  (:- (with-completion-fifo-gate (residency-breaker-mu cb)
        (residency-breaker-wave-epoch cb))
      :fixnum))

(def (circuit-breaker-watermarks (cb : residency-breaker))
  (using (c cb :- residency-breaker)
    (values c.r-trip-mib c.r-recover-mib c.r-warn-mib c.gpu-cap-mib)))

(def (circuit-breaker-hardware-caps (cb : residency-breaker))
  (with-completion-fifo-gate (residency-breaker-mu cb)
    (using (c cb :- residency-breaker)
      (adaptive-derive-hardware-wave-caps
        c.total-ram-mib c.pcores c.display-hz c.ewma-wave-us c.unified-memory? c.baseline-wave-us))))

(def (circuit-breaker-register-evict-hook! (cb : residency-breaker)
                                           (hook-id : :symbol)
                                           (fn : :procedure)) => :void
  (with-completion-fifo-gate (residency-breaker-mu cb)
    (using (c cb :- residency-breaker)
      (let ((filtered (let lp ((xs c.evict-hooks) (acc '()))
                        (cond ((null? xs) (reverse acc))
                              ((eq? (caar xs) hook-id) (lp (cdr xs) acc))
                              (else (lp (cdr xs) (cons (car xs) acc)))))))
        (set! c.evict-hooks (cons (cons hook-id fn) filtered)))))
  (void))

(def (circuit-breaker-unregister-evict-hook! (cb : residency-breaker)
                                             (hook-id : :symbol)) => :void
  (with-completion-fifo-gate (residency-breaker-mu cb)
    (using (c cb :- residency-breaker)
      (set! c.evict-hooks
            (let lp ((xs c.evict-hooks) (acc '()))
              (cond ((null? xs) (reverse acc))
                    ((eq? (caar xs) hook-id) (lp (cdr xs) acc))
                    (else (lp (cdr xs) (cons (car xs) acc))))))))
  (void))

;; Ingest live or synthetic OS telemetry into the 4-state circuit breaker.
;; Accepts either a `host-memory-telemetry` record OR explicit numeric values.
(def (circuit-breaker-ingest-telemetry! (cb : residency-breaker)
                                        sample
                                        (swapout-rate : :fixnum := 0)
                                        (pageout-rate : :fixnum := 0)
                                        (burn-rate : :fixnum := 0)
                                        (kernel-crit? : :boolean := #f)
                                        (now-us-opt #f)) => :symbol
  (let* ((now-us (if (fixnum? now-us-opt) (:- now-us-opt :fixnum) (%cb-now-us)))
         (av     (if (host-memory-telemetry? sample)
                   (shannon-bpat-resident-breaker-avail
                     (host-memory-telemetry-effective-avail-mib sample) (host-memory-telemetry-total-ram-mib sample)
                     (host-memory-telemetry-kernel-free-pct sample) (host-memory-telemetry-kernel-pressure-level sample) (residency-breaker-r-recover-mib cb))
                   (fxmax 0 (:- sample :fixnum))))
         (zsw    (if (host-memory-telemetry? sample)
                   (host-memory-telemetry-zero-swap-avail-mib sample)
                   av))
         (kpres-s (if (host-memory-telemetry? sample) (host-memory-telemetry-kernel-pressure-level sample) 0))
         (rr-cb  (residency-breaker-r-recover-mib cb))
         (sw-r   (if (host-memory-telemetry? sample)
                   (shannon-bpat-live-swapout-effective (host-memory-telemetry-swapout-pages-per-s sample) kpres-s av rr-cb)
                   swapout-rate))
         (po-r   (if (host-memory-telemetry? sample)
                   (if (and (fx< sw-r (residency-breaker-swapout-trip-rate cb)) (fx< kpres-s 2) (fx>= av rr-cb))
                     0 (host-memory-telemetry-pageout-pages-per-s sample))
                   pageout-rate))
         (bn-r   (if (host-memory-telemetry? sample)
                   (if (and (fx= kpres-s 0) (fx= sw-r 0) (fx>= av rr-cb)) 0 (host-memory-telemetry-avail-burn-mib-per-s sample))
                   burn-rate))
         (kcrit? (if (host-memory-telemetry? sample) (fx>= kpres-s 2) kernel-crit?)))
    (let-values (((new-st hooks)
                  (with-completion-fifo-gate (residency-breaker-mu cb)
                    (using (c cb :- residency-breaker)
                      (set! c.last-avail-mib (fxmin c.total-ram-mib av))
                      (set! c.last-zero-swap-mib (fxmin c.total-ram-mib zsw))
                      (set! c.last-swapout-rate sw-r)
                      (set! c.last-pageout-rate po-r)
                      (set! c.last-burn-rate bn-r)
                      (set! c.last-kernel-crit? kcrit?)
                      (let ((trip-rsn
                             (cond
                               (kcrit?                        'kernel-critical)
                               ((fx< av c.r-trip-mib)         'memory-floor)
                               ((or (fx>= sw-r c.swapout-trip-rate)
                                    (fx>= po-r c.pageout-trip-rate))
                                'swap-velocity)
                               ((fx>= bn-r c.burn-trip-mib-s) 'burn-velocity)
                               (else #f))))
                        (cond
                          (trip-rsn
                           (let ((hk (%cb-trip-locked! cb trip-rsn now-us)))
                             (values 'open hk)))
                          ((and (eq? c.state 'closed) (fx< av c.r-warn-mib))
                           (set! c.state 'degraded)
                           (values 'degraded '()))
                          ((and (eq? c.state 'degraded) (fx>= av c.r-warn-mib))
                           (set! c.state 'closed)
                           (set! c.trip-reason 'none)
                           (values 'closed '()))
                          (else
                           (values c.state '()))))))))
      (when (pair? hooks)
        (%cb-run-evict-hooks! hooks))
      (:- new-st :symbol))))

(def (circuit-breaker-refresh-host-telemetry! (cb : residency-breaker)) => :symbol
  (circuit-breaker-ingest-telemetry! cb (host-os-detailed-memory-telemetry)))

(def (%cb-recovery-eligible? (c : residency-breaker) (now-us : :fixnum)) => :boolean
  (and (eq? (residency-breaker-state c) 'open)
       (fx>= now-us (residency-breaker-open-until-us c))
       (fx>= (residency-breaker-last-avail-mib c) (residency-breaker-r-recover-mib c))
       (fx= (residency-breaker-last-swapout-rate c) 0)
       (fx= (residency-breaker-last-pageout-rate c) 0)
       (fx< (residency-breaker-last-burn-rate c) (residency-breaker-burn-trip-mib-s c))
       (not (residency-breaker-last-kernel-crit? c))))

(def (circuit-breaker-snapshot-budget (cb : residency-breaker)
                                      (req-holes-opt #f)
                                      (req-gamma-opt #f)
                                      (req-vsync-opt #f)
                                      (now-us-opt #f)) => adaptive-breaker-budget
  (let ((now-us (if (fixnum? now-us-opt) (:- now-us-opt :fixnum) (%cb-now-us))))
    (:- (with-completion-fifo-gate (residency-breaker-mu cb)
          (using (c cb :- residency-breaker)
            (let ((eff-st (if (%cb-recovery-eligible? cb now-us) 'half-open c.state)))
              (let-values (((hw-h hw-g hw-v)
                            (adaptive-derive-hardware-wave-caps
                              c.total-ram-mib c.pcores c.display-hz c.ewma-wave-us c.unified-memory? c.baseline-wave-us)))
                (let ((bh (if (and (fixnum? req-holes-opt) (fx> req-holes-opt 0)) (fxmin hw-h req-holes-opt) hw-h))
                      (bg (if (and (fixnum? req-gamma-opt) (fx> req-gamma-opt 0)) (fxmin hw-g req-gamma-opt) hw-g))
                      (bv (if (and (fixnum? req-vsync-opt) (fx>= req-vsync-opt 0)) (fxmin hw-v req-vsync-opt) hw-v)))
                  (adaptive-compute-breaker-budget
                    eff-st c.last-avail-mib c.r-trip-mib c.r-warn-mib bh bg bv))))))
        adaptive-breaker-budget)))

(def (circuit-breaker-try-enter-wave! (cb : residency-breaker)
                                      (req-holes-opt #f)
                                      (req-gamma-opt #f)
                                      (req-vsync-opt #f)
                                      (now-us-opt #f))
  (let ((now-us (if (fixnum? now-us-opt) (:- now-us-opt :fixnum) (%cb-now-us))))
    (with-completion-fifo-gate (residency-breaker-mu cb)
      (using (c cb :- residency-breaker)
        (when (%cb-recovery-eligible? cb now-us)
          (set! c.state 'half-open)
          (set! c.probe-ok-streak 0))
        (let-values (((hw-h hw-g hw-v)
                      (adaptive-derive-hardware-wave-caps
                        c.total-ram-mib c.pcores c.display-hz c.ewma-wave-us c.unified-memory? c.baseline-wave-us)))
          (let* ((bh  (if (and (fixnum? req-holes-opt) (fx> req-holes-opt 0)) (fxmin hw-h req-holes-opt) hw-h))
                 (bg  (if (and (fixnum? req-gamma-opt) (fx> req-gamma-opt 0)) (fxmin hw-g req-gamma-opt) hw-g))
                 (bv  (if (and (fixnum? req-vsync-opt) (fx>= req-vsync-opt 0)) (fxmin hw-v req-vsync-opt) hw-v))
                 (bud (adaptive-compute-breaker-budget
                        c.state c.last-avail-mib c.r-trip-mib c.r-warn-mib bh bg bv)))
            (case c.state
              ((open)
               (set! c.total-open-denials (fx+ c.total-open-denials 1))
               (values #f #f 'circuit-breaker-open bud))
              ((half-open)
               (if (fx= (atomic-fxbox-compare-and-swap! c.probe-in-flight-b 0 1 (memory-order acquire-release)) 0)
                 (begin
                   (set! c.wave-epoch (fx+ c.wave-epoch 1))
                   (set! c.active-probe-epoch c.wave-epoch)
                   (set! c.total-probes (fx+ c.total-probes 1))
                   (values #t #t 'half-open-probe bud))
                 (begin
                   (set! c.total-open-denials (fx+ c.total-open-denials 1))
                   (values #f #f 'half-open-probe-busy
                           (make-adaptive-breaker-budget #f 'half-open 0 0 0 #f #f #t 0 #f)))))
              (else
               (values #t #f 'admitted bud)))))))))

;; Cancel a HALF_OPEN probe that was denied before executing on GPU
;; (e.g. track hibernated/switching) WITHOUT crediting `probe-ok-streak`!
(def (circuit-breaker-abort-probe! (cb : residency-breaker)
                                   (wave-epoch-opt #f)) => :symbol
  (:- (with-completion-fifo-gate (residency-breaker-mu cb)
        (using (c cb :- residency-breaker)
          (when (and (fx> c.active-probe-epoch 0)
                     (or (not (fixnum? wave-epoch-opt))
                         (fx= (:- wave-epoch-opt :fixnum) c.active-probe-epoch)))
            (set! c.active-probe-epoch 0)
            (atomic-fxbox-set! c.probe-in-flight-b 0 (memory-order release)))
          c.state))
      :symbol))

;; Exact-once epoch-fenced wave completion / exception unwind handler:
;;   - Ignores stale probes whose epoch no longer matches `active-probe-epoch`
;;     (never clobbers a newer live probe or re-trips a freshly reset breaker!)
;;   - Ignores stale normal waves from prior epochs or when breaker is already `'open`
;;   - Closes `HALF_OPEN -> CLOSED` after `probe-ok-target` clean probes, or re-trips `OPEN`!
(def (circuit-breaker-exit-wave! (cb : residency-breaker)
                                 (is-probe? : :boolean)
                                 (wave-us : :fixnum)
                                 (ok? : :boolean)
                                 (now-us-opt #f)
                                 (wave-epoch-opt #f)) => :symbol
  (let ((now-us (if (fixnum? now-us-opt) (:- now-us-opt :fixnum) (%cb-now-us))))
    (let-values (((new-st hooks)
                  (with-completion-fifo-gate (residency-breaker-mu cb)
                    (using (c cb :- residency-breaker)
                      (cond
                        ;; Stale probe fence (wrong epoch or post-reset/trip)
                        ((and is-probe?
                              (or (fx= c.active-probe-epoch 0)
                                  (and (fixnum? wave-epoch-opt)
                                       (not (fx= (:- wave-epoch-opt :fixnum) c.active-probe-epoch)))))
                         (values c.state '()))
                        ;; Stale pre-trip normal wave fence
                        ((and (not is-probe?)
                              (or (eq? c.state 'open)
                                  (and (fixnum? wave-epoch-opt)
                                       (not (fx= (:- wave-epoch-opt :fixnum) c.wave-epoch)))))
                         (values c.state '()))
                        (else
                         (when is-probe?
                           (set! c.active-probe-epoch 0)
                           (atomic-fxbox-set! c.probe-in-flight-b 0 (memory-order release)))
                         (when (and ok? (fx>= wave-us 2000))
                           (set! c.baseline-wave-us
                                 (if (fx= c.baseline-wave-us 0)
                                   wave-us
                                   (fxmin c.baseline-wave-us wave-us)))
                           (set! c.ewma-wave-us
                                 (if (fx= c.ewma-wave-us 0)
                                   wave-us
                                   (fxquotient (fx+ (fx* c.ewma-wave-us 3) wave-us) 4))))
                         (let* ((ref-base (if (fx> c.baseline-wave-us 0) c.baseline-wave-us c.ewma-wave-us))
                                (slo-cap  (fxmax c.slo-floor-us (fx* ref-base c.slo-breach-mult)))
                                (slow?    (and (fx> slo-cap 0) (fx> wave-us slo-cap))))
                           (cond
                             (is-probe?
                              (let ((clean? (and ok?
                                                 (not slow?)
                                                 (eq? c.state 'half-open)
                                                 (fx>= c.last-avail-mib c.r-recover-mib)
                                                 (fx= c.last-swapout-rate 0)
                                                 (fx= c.last-pageout-rate 0)
                                                 (fx< c.last-burn-rate c.burn-trip-mib-s)
                                                 (not c.last-kernel-crit?))))
                                (if clean?
                                  (let ((ns (fx+ c.probe-ok-streak 1)))
                                    (if (fx>= ns c.probe-ok-target)
                                      (begin
                                        (set! c.state (if (fx>= c.last-avail-mib c.r-warn-mib) 'closed 'degraded))
                                        (set! c.trip-reason 'none)
                                        (set! c.trip-count 0)
                                        (set! c.consec-faults 0)
                                        (set! c.consec-slow-waves 0)
                                        (set! c.probe-ok-streak 0)
                                        (set! c.total-recoveries (fx+ c.total-recoveries 1))
                                        (values c.state '()))
                                      (begin
                                        (set! c.probe-ok-streak ns)
                                        (values 'half-open '()))))
                                  (let ((hk (%cb-trip-locked! cb (if ok? 'probe-slo-breach 'probe-fault) now-us)))
                                    (values 'open hk)))))
                             ((not ok?)
                              (let ((nf (fx+ c.consec-faults 1)))
                                (set! c.consec-faults nf)
                                (if (fx>= nf c.fault-trip-limit)
                                  (let ((hk (%cb-trip-locked! cb 'wave-fault now-us)))
                                    (values 'open hk))
                                  (values c.state '()))))
                             (slow?
                              (set! c.consec-faults 0)
                              (let ((ns (fx+ c.consec-slow-waves 1)))
                                (set! c.consec-slow-waves ns)
                                (if (fx>= ns c.slow-trip-limit)
                                  (let ((hk (%cb-trip-locked! cb 'latency-slo now-us)))
                                    (values 'open hk))
                                  (values c.state '()))))
                             (else
                              (set! c.consec-faults 0)
                              (set! c.consec-slow-waves 0)
                              (values c.state '()))))))))))
      (when (pair? hooks)
        (%cb-run-evict-hooks! hooks))
      (:- new-st :symbol))))

(def (circuit-breaker-force-trip! (cb : residency-breaker)
                                  (reason : :symbol := 'manual)
                                  (now-us-opt #f)) => :symbol
  (let ((now-us (if (fixnum? now-us-opt) (:- now-us-opt :fixnum) (%cb-now-us))))
    (let ((hooks (with-completion-fifo-gate (residency-breaker-mu cb)
                   (%cb-trip-locked! cb reason now-us))))
      (when (pair? hooks)
        (%cb-run-evict-hooks! hooks))
      'open)))

(def (circuit-breaker-reset! (cb : residency-breaker)
                             (avail-mib-opt #f)) => :void
  (with-completion-fifo-gate (residency-breaker-mu cb)
    (using (c cb :- residency-breaker)
      (set! c.wave-epoch (fx+ c.wave-epoch 1))
      (set! c.active-probe-epoch 0)
      (atomic-fxbox-set! c.probe-in-flight-b 0 (memory-order release))
      (set! c.state 'closed)
      (set! c.trip-reason 'none)
      (set! c.open-until-us 0)
      (set! c.trip-count 0)
      (set! c.consec-faults 0)
      (set! c.consec-slow-waves 0)
      (set! c.probe-ok-streak 0)
      (set! c.ewma-wave-us 0)
      (set! c.baseline-wave-us 0)
      (set! c.last-swapout-rate 0)
      (set! c.last-pageout-rate 0)
      (set! c.last-burn-rate 0)
      (set! c.last-kernel-crit? #f)
      (when (fixnum? avail-mib-opt)
        (set! c.last-avail-mib (fxmax 0 (fxmin c.total-ram-mib (:- avail-mib-opt :fixnum))))
        (set! c.last-zero-swap-mib c.last-avail-mib))))
  (void))

(def (circuit-breaker-metrics (cb : residency-breaker)) => :list
  (:- (with-completion-fifo-gate (residency-breaker-mu cb)
        (using (c cb :- residency-breaker)
          (let-values (((hw-h hw-g hw-v)
                        (adaptive-derive-hardware-wave-caps
                          c.total-ram-mib c.pcores c.display-hz c.ewma-wave-us c.unified-memory? c.baseline-wave-us)))
            `((state               . ,c.state)
              (trip-reason         . ,c.trip-reason)
              (total-ram-mib       . ,c.total-ram-mib)
              (gpu-cap-mib         . ,c.gpu-cap-mib)
              (r-trip-mib          . ,c.r-trip-mib)
              (r-recover-mib       . ,c.r-recover-mib)
              (r-warn-mib          . ,c.r-warn-mib)
              (last-avail-mib      . ,c.last-avail-mib)
              (last-zero-swap-mib  . ,c.last-zero-swap-mib)
              (swapout-rate        . ,c.last-swapout-rate)
              (pageout-rate        . ,c.last-pageout-rate)
              (burn-rate-mib-s     . ,c.last-burn-rate)
              (ewma-wave-us        . ,c.ewma-wave-us)
              (baseline-wave-us    . ,c.baseline-wave-us)
              (hw-base-holes       . ,hw-h)
              (hw-base-gamma       . ,hw-g)
              (hw-base-vsync-us    . ,hw-v)
              (trip-count          . ,c.trip-count)
              (total-trips         . ,c.total-trips)
              (total-recoveries    . ,c.total-recoveries)
              (total-probes        . ,c.total-probes)
              (total-open-denials  . ,c.total-open-denials)
              (probe-in-flight     . ,(atomic-fxbox-ref c.probe-in-flight-b (memory-order acquire)))))))
      :list))

(def (circuit-breaker-metrics-hash (cb : residency-breaker))
  (let ((m (circuit-breaker-metrics cb)))
    (hash ("state"              (symbol->string (cdr (assq 'state m))))
          ("trip_reason"        (symbol->string (cdr (assq 'trip-reason m))))
          ("total_ram_mib"      (cdr (assq 'total-ram-mib m)))
          ("gpu_cap_mib"        (cdr (assq 'gpu-cap-mib m)))
          ("r_trip_mib"         (cdr (assq 'r-trip-mib m)))
          ("r_recover_mib"      (cdr (assq 'r-recover-mib m)))
          ("r_warn_mib"         (cdr (assq 'r-warn-mib m)))
          ("last_avail_mib"     (cdr (assq 'last-avail-mib m)))
          ("last_zero_swap_mib" (cdr (assq 'last-zero-swap-mib m)))
          ("swapout_rate"       (cdr (assq 'swapout-rate m)))
          ("pageout_rate"       (cdr (assq 'pageout-rate m)))
          ("burn_rate_mib_s"    (cdr (assq 'burn-rate-mib-s m)))
          ("ewma_wave_us"       (cdr (assq 'ewma-wave-us m)))
          ("hw_base_holes"      (cdr (assq 'hw-base-holes m)))
          ("hw_base_gamma"      (cdr (assq 'hw-base-gamma m)))
          ("hw_base_vsync_us"   (cdr (assq 'hw-base-vsync-us m)))
          ("trip_count"         (cdr (assq 'trip-count m)))
          ("total_trips"        (cdr (assq 'total-trips m)))
          ("total_recoveries"   (cdr (assq 'total-recoveries m)))
          ("total_probes"       (cdr (assq 'total-probes m)))
          ("total_open_denials" (cdr (assq 'total-open-denials m)))
          ("probe_in_flight"    (cdr (assq 'probe-in-flight m))))))
