;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XVII Composable POO Pillar (`std/algorithms/lowmem-asymmetric-silicon.ss`,
;;; Wave-27 ADR-0217, `REQ-ASEL-1..4` + Cross-Plane Defect M4):
;;;   - Joules-per-verified-answer (`J/VCA`) break-even asymmetric router across
;;;     Host CPU (0), Vector/SIMD (1), and Matrix Cube (2) backed by an immortal
;;;     `##still-copy` 15-slot L1D-resident `s64vector` island profile slab,
;;;   - Defect M4 defense: 2-bank ping-pong Unified Buffer (UB) fence
;;;     (`cubeReadBank != vectorWriteBank`, `ubUsedKiB <= 256`, `power <= 35000 mW`),
;;;   - Hardware-agnostic 3-backend zero-drift algebraic tile equivalence
;;;     (Ascend DaVinci / Apple Metal-AMX / Commodity CPU),
;;;   - Sealed POO Pillar Contract (`AsymmetricSiliconPillarContract`) + composable
;;;     `.mix` mixin (`AsymmetricSiliconPillar.`) + CLOS-MOP `silicon-island-policy`.

(declare (not safe) (block))

(import (only-in :clan/poo/object .o .mix .cc)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Record Function. Bool element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects)

(export
  +SILICON-TDP-CAP-MW+ +SILICON-UB-CAP-KIB+
  make-silicon-island-slab silicon-island-route-slab
  silicon-island-power-mw silicon-island-energy-slab-uj
  island-energy-microj island-latency-us asymmetric-island-route
  ub-fenced-read-bank ub-fenced-write-bank ub-pingpong-stage-admit?
  tile-backend-eval silicon-island-policy
  AsymmetricSiliconPillarSchema AsymmetricSiliconPillarContract
  AsymmetricSiliconPillar. derive-asymmetric-silicon-pillar)

(def +SILICON-TDP-CAP-MW+ 35000)
(def +SILICON-UB-CAP-KIB+   256)

;; Immortal 15-slot island slab:
;;   0..4:   CPU  (wake-uj, uj-rate, setup-us, us-rate, power-mw)
;;   5..9:   VEC  (wake-uj, uj-rate, setup-us, us-rate, power-mw)
;;   10..14: CUBE (wake-uj, uj-rate, setup-us, us-rate, power-mw)
(def (make-silicon-island-slab
       (cpu-wake 20) (cpu-uj-r 18) (cpu-setup 4) (cpu-us-r 12) (cpu-mw 4000)
       (vec-wake 120) (vec-uj-r 8) (vec-setup 12) (vec-us-r 4) (vec-mw 12000)
       (cube-wake 1400) (cube-uj-r 2) (cube-setup 95) (cube-us-r 1) (cube-mw 32000))
  (let ((isl (##still-copy (make-s64vector 15 0))))
    (s64vector-set! isl 0 cpu-wake)   (s64vector-set! isl 1 cpu-uj-r)
    (s64vector-set! isl 2 cpu-setup)  (s64vector-set! isl 3 cpu-us-r)
    (s64vector-set! isl 4 cpu-mw)
    (s64vector-set! isl 5 vec-wake)   (s64vector-set! isl 6 vec-uj-r)
    (s64vector-set! isl 7 vec-setup)  (s64vector-set! isl 8 vec-us-r)
    (s64vector-set! isl 9 vec-mw)
    (s64vector-set! isl 10 cube-wake) (s64vector-set! isl 11 cube-uj-r)
    (s64vector-set! isl 12 cube-setup)(s64vector-set! isl 13 cube-us-r)
    (s64vector-set! isl 14 cube-mw)
    isl))

(def (silicon-island-route-slab (isl : :s64vector) (k-ops : :fixnum) (eff-cap : :fixnum)) => :fixnum
  (let* ((cap    (if (##fx< eff-cap +SILICON-TDP-CAP-MW+) eff-cap +SILICON-TDP-CAP-MW+))
         (e-cpu  (##fx+ (s64vector-ref isl 0)  (##fx* (s64vector-ref isl 1)  k-ops)))
         (l-cpu  (##fx+ (s64vector-ref isl 2)  (##fx* (s64vector-ref isl 3)  k-ops)))
         (p-cpu  (s64vector-ref isl 4))
         (e-vec  (##fx+ (s64vector-ref isl 5)  (##fx* (s64vector-ref isl 6)  k-ops)))
         (l-vec  (##fx+ (s64vector-ref isl 7)  (##fx* (s64vector-ref isl 8)  k-ops)))
         (e-cube (##fx+ (s64vector-ref isl 10) (##fx* (s64vector-ref isl 11) k-ops)))
         (l-cube (##fx+ (s64vector-ref isl 12) (##fx* (s64vector-ref isl 13) k-ops)))
         (p-cube (s64vector-ref isl 14)))
    (cond
      ((and (##fx<= p-cube cap) (##fx< e-cube e-vec) (##fx<= l-cube l-vec)) 2)
      ((and (##fx<= p-cpu  cap) (##fx< e-cpu  e-vec) (##fx<= l-cpu  l-vec)) 0)
      (else 1))))

(def (silicon-island-power-mw (isl : :s64vector) (island : :fixnum)) => :fixnum
  (cond ((##fx= island 0) (s64vector-ref isl 4))
        ((##fx= island 2) (s64vector-ref isl 14))
        (else             (s64vector-ref isl 9))))

(def (silicon-island-energy-slab-uj (isl : :s64vector) (island : :fixnum) (k-ops : :fixnum)) => :fixnum
  (cond ((##fx= island 0) (##fx+ (s64vector-ref isl 0)  (##fx* (s64vector-ref isl 1)  k-ops)))
        ((##fx= island 2) (##fx+ (s64vector-ref isl 10) (##fx* (s64vector-ref isl 11) k-ops)))
        (else             (##fx+ (s64vector-ref isl 5)  (##fx* (s64vector-ref isl 6)  k-ops)))))

(def (island-energy-microj wakeup-uj uj-per-kop k-ops) (##fx+ wakeup-uj (##fx* uj-per-kop k-ops)))
(def (island-latency-us setup-us us-per-kop k-ops)     (##fx+ setup-us (##fx* us-per-kop k-ops)))

(def (asymmetric-island-route
       k-ops thermal-limit-mw
       cpu-wake-uj cpu-uj-rate cpu-setup-us cpu-us-rate cpu-power-mw
       vec-wake-uj vec-uj-rate vec-setup-us vec-us-rate vec-power-mw
       cube-wake-uj cube-uj-rate cube-setup-us cube-us-rate cube-power-mw)
  (let* ((eff-cap (if (##fx< thermal-limit-mw +SILICON-TDP-CAP-MW+)
                    thermal-limit-mw +SILICON-TDP-CAP-MW+))
         (e-cpu  (##fx+ cpu-wake-uj  (##fx* cpu-uj-rate  k-ops)))
         (l-cpu  (##fx+ cpu-setup-us (##fx* cpu-us-rate  k-ops)))
         (e-vec  (##fx+ vec-wake-uj  (##fx* vec-uj-rate  k-ops)))
         (l-vec  (##fx+ vec-setup-us (##fx* vec-us-rate  k-ops)))
         (e-cube (##fx+ cube-wake-uj (##fx* cube-uj-rate k-ops)))
         (l-cube (##fx+ cube-setup-us (##fx* cube-us-rate k-ops))))
    (cond
      ((and (##fx<= cube-power-mw eff-cap) (##fx< e-cube e-vec) (##fx<= l-cube l-vec)) 2)
      ((and (##fx<= cpu-power-mw eff-cap)  (##fx< e-cpu e-vec)  (##fx<= l-cpu l-vec))  0)
      (else 1))))

(def (ub-fenced-read-bank stage-idx)  (##fxand stage-idx 1))
(def (ub-fenced-write-bank stage-idx) (##fxand (##fx+ stage-idx 1) 1))

(def (ub-pingpong-stage-admit? cube-read-bank vector-write-bank active-power-mw ub-used-kib)
  (and (not (##fx= cube-read-bank vector-write-bank))
       (##fx<= active-power-mw +SILICON-TDP-CAP-MW+)
       (##fx<= ub-used-kib +SILICON-UB-CAP-KIB+)))

(def (tile-backend-eval backend-id scale bias acc)
  (cond ((##fx= backend-id 0) (##fx+ (##fx* scale acc) bias))
        ((##fx= backend-id 1) (##fx+ (##fx* scale acc) bias))
        (else                 (##fx+ (##fx* scale acc) bias))))

;; Extensible CLOS-MOP silicon island policy
(.defgeneric silicon-island-policy (regime island m4-safe?))

(defmethod/tracked (silicon-island-policy (r (prototype ServingRegimeBase.)) island m4-safe?)
  (cond
    ((not m4-safe?) 'reject-m4-ub-or-tdp)
    ((##fx= island 2) 'dispatch-matrix-cube)
    ((##fx= island 0) 'dispatch-host-cpu)
    (else 'dispatch-vector-simd)))

(defmethod/tracked (silicon-island-policy (r (prototype EpistemicServingRegime.)) island m4-safe?)
  (if (not m4-safe?)
    'reject-slc-m4-violation
    (if (##fx= island 2) 'slc-cube-fused 'slc-vector-fused)))

;; Sealed Composable POO Pillar Schema, Contract & Mixin Prototype
(def AsymmetricSiliconPillarSchema
  (Record tdp-cap-mw: [Integer]
          ub-cap-kib: [Integer]
          asymmetric-island-route: [(.cc Function.
                                         inputs: [Integer Integer
                                                  Integer Integer Integer Integer Integer
                                                  Integer Integer Integer Integer Integer
                                                  Integer Integer Integer Integer Integer]
                                         outputs: [Integer])]
          ub-pingpong-stage-admit?: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [Bool])]
          tile-backend-eval: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [Integer])]))

(define-type AsymmetricSiliconPillarContract
  (.cc AsymmetricSiliconPillarSchema
       identity: 'std/lowmem-asymmetric-silicon-pillar
       sealed: #t))

(def AsymmetricSiliconPillar.
  (.o tdp-cap-mw: +SILICON-TDP-CAP-MW+
      ub-cap-kib: +SILICON-UB-CAP-KIB+
      (asymmetric-island-route := asymmetric-island-route)
      (ub-pingpong-stage-admit? := ub-pingpong-stage-admit?)
      (tile-backend-eval := tile-backend-eval)))

(def (derive-asymmetric-silicon-pillar overlay)
  (let ((derived (.mix overlay AsymmetricSiliconPillar.)))
    (unless (element? AsymmetricSiliconPillarContract derived)
      (error "derived asymmetric-silicon pillar violated sealed contract" derived))
    derived))
