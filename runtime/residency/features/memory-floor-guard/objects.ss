;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/memory-floor-guard/objects
;;; Feature:   MemoryFloorGuard (`REQ-DELC-65`)
;;;
;;; Scale-invariant concave OS reserve, smooth monotonic working-set ceiling
;;; (ZERO 36864 MiB step cliff!), and strictly ordered hysteresis watermarks
;;; (`0 <= r-trip < r-recover <= r-warn < H` for all `H >= 64 MiB`).
;;; Converges `runtime/residency-guard/` governance directly under
;;; `runtime/residency/features/memory-floor-guard/`.
;;;
;;; Matches `PortableResidencyConvergenceSafety.lean` and
;;; `portable_residency_convergence_spec.qnt` 1:1.

(import (only-in :clan/poo/object .o .@ object?)
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        "types.ss")

(export
  scale-invariant-working-set-cap-mib
  scale-invariant-watermarks-mib
  scale-invariant-aux-scratch-mib
  scale-invariant-wave-caps
  select-memory-floor-policy-for-platform
  MemoryFloorGuardExports
  EnableMemoryFloorGuard)

(declare (block) (standard-bindings) (extended-bindings))

;; Smooth monotonic working-set ceiling (`REQ-DELC-65`):
;;   - Unified: `clamp(H - R_os(H), floor(2*H/3), floor(3*H/4))`
;;   - Discrete: `floor(85*H/100)`
;; Zero hardware magic steps (no `36864` cliff), strictly monotonic in `H`.
(def (scale-invariant-working-set-cap-mib (total-ram-mib : :fixnum)
                                          (unified? : :boolean := #t)
                                          (gpu-hint-mib : :fixnum := 0)) => :fixnum
  (let ((h (fxmax 0 total-ram-mib)))
    (cond
      ((fx> gpu-hint-mib 0) (fxmin h gpu-hint-mib))
      (unified?
       (let* ((ros  (adaptive-os-reserve-mib h #t))
              (rem  (fxmax 0 (fx- h ros)))
              (lo   (fxquotient (fx* 2 h) 3))
              (hi   (fxquotient (fx* 3 h) 4)))
         (fxmin hi (fxmax lo rem))))
      (else
       (fxquotient (fx* 85 h) 100)))))

;; Strictly ordered hysteresis watermarks for ALL `H >= 64 MiB`:
;;   `0 <= r-trip < r-recover <= r-warn < H`.
;; Eliminates the `H < 2048` inversion where fixed `512` exceeded `r-warn`.
(def (scale-invariant-watermarks-mib (total-ram-mib : :fixnum)
                                     (unified? : :boolean := #t))
  (let* ((rw (adaptive-os-reserve-mib total-ram-mib unified?))
         (rt (fxquotient rw 2))
         (gap (fxmax 1 (fxquotient (fxmax 0 (fx- rw rt)) 2)))
         (rr (fxmin rw (fx+ rt (if (fx>= rw 1024) (fxmax 256 gap) gap)))))
    (values rt rr rw)))

;; Scale-invariant auxiliary scratch derivation (no fixed 128 MiB floor on small edge devices).
(def (scale-invariant-aux-scratch-mib (total-ram-mib : :fixnum)
                                      (gdn-slots : :fixnum := 12)
                                      (max-seq : :fixnum := 4096)) => :fixnum
  (let* ((h       (fxmax 64 total-ram-mib))
         (min-scr (fxmin 128 (fxmax 32 (fxquotient h 64))))
         (gdn-mib (fxmax 32 (fx+ (fx* (fxmax 4 gdn-slots) 12)
                                 (fxquotient (fxmax 512 max-seq) 64)))))
    (fxmax min-scr gdn-mib)))

;; Scale-invariant continuous hardware wave caps (`REQ-DELC-68`):
;;   - `holes(H, P) = max(2, min(max(1, P), clamp(2 + floor(H / 4096), 2, 64)))`
;;   - `gamma(H, ewma, base) = thermal-backoff(clamp(3 + floor(H / 1024), 3, 63))`
;; Smooth, monotonic, Lipschitz-bounded (`<= 1` per GiB/4GiB), ZERO 24 GiB cliff.
(def (scale-invariant-wave-caps (total-ram-mib : :fixnum)
                                (pcores : :fixnum)
                                (display-hz : :fixnum := 60)
                                (ewma-wave-us : :fixnum := 0)
                                (unified? : :boolean := #t)
                                (baseline-wave-us : :fixnum := 0))
  (adaptive-derive-hardware-wave-caps
    total-ram-mib pcores display-hz ewma-wave-us unified? baseline-wave-us))

(def (select-memory-floor-policy-for-platform (total-ram-mib : :fixnum)
                                              (unified? : :boolean := #t))
  (cond
    ((not unified?)                DiscreteGpuMemoryFloorPolicy.)
    ((fx<= total-ram-mib 16384)    EdgeLowMemoryFloorPolicy.)
    (else                          UnifiedMemoryFloorPolicy.)))

(def MemoryFloorGuardExports
  (.o (feature := 'memory-floor-guard)
      (implementation := 'scale-invariant-memory-floor-guard)
      (library := 'tao3k/kontinuum/runtime/residency/features/memory-floor-guard/interface)
      (base-policy := ScaleInvariantMemoryFloorPolicy.)
      (unified-policy := UnifiedMemoryFloorPolicy.)
      (discrete-policy := DiscreteGpuMemoryFloorPolicy.)
      (edge-policy := EdgeLowMemoryFloorPolicy.)
      (working-set-cap-mib := scale-invariant-working-set-cap-mib)
      (watermarks-mib := scale-invariant-watermarks-mib)
      (aux-scratch-mib := scale-invariant-aux-scratch-mib)
      (wave-caps := scale-invariant-wave-caps)
      (select-policy := select-memory-floor-policy-for-platform)
      (make-governor := make-memory-floor-governor)
      (make-host-probed-governor := make-host-probed-memory-floor-governor)
      (co-residency-feasible? := dual-track-co-residency-feasible?)
      (make-track-switcher := make-single-active-track-switcher)))

(def (EnableMemoryFloorGuard (inherited :~ object?))
  (.o (:: self inherited)
      (memory-floor-guard := MemoryFloorGuardExports)))
