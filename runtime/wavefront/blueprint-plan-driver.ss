;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-POO / Zero-MOP Decode Runtime Driver for Compiled Model Blueprint Plans
;;; (`runtime/wavefront/blueprint-plan-driver.ss`).
;;;
;;; Bridges:
;;;   1. `Models.Spec` x `Profiles.Platforms` -> `Kernel.tile-pipeline`
;;;      (`compile-model-spec->blueprint-plan`, POO + CLOS-MOP compile time)
;;;   2. `Runtime.emmu-kv` (`admit-blueprint-residency-budget`, fail-closed
;;;      per-tier residency admission & explicit migration whitelist)
;;;   3. Pre-bound flat `vector` of `compiled-tile-op-plan` + static
;;;      `DecodeBlueprintDriverIface` for O(1) zero-POO, zero-MOP hot-path
;;;      dispatch with exclusive DPS binding verification.
;;;
;;; Strictly ZERO `server/` imports, ZERO C/FFI, ZERO raw mutexes.

(import :std/interface
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/model-blueprint-compiler
        :tao3k/kontinuum/runtime/emmu-kv/blueprint-residency-admission)

(export
  (struct-out admitted-decode-blueprint-driver)
  (interface-out DecodeBlueprintDriverIface)
  prepare-admitted-decode-blueprint-driver
  make-decode-blueprint-driver-iface
  driver-op-at
  driver-verify-all-dps-bindings?)

(defstruct admitted-decode-blueprint-driver
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (model-name         : :string)
   (backend-id         : :symbol)
   (op-vector          : :vector)   ;; flat O(1) vector of `compiled-tile-op-plan` (0 POO / 0 MOP!)
   (migration-vector   : :vector)   ;; flat vector of `tier-migration-step`
   (saved-dispatches   : :fixnum)
   (vendor-blas-ops    : :fixnum)
   (portable-ast-ops   : :fixnum)
   (admission-receipt  : emmu-blueprint-admission-receipt))
  id: tao3k/kontinuum/runtime/decode#admitted-decode-blueprint-driver
  transparent: #t
  final: #t)

(interface DecodeBlueprintDriverIface
  (admitted?)
  (reason)
  (model-name)
  (backend-id)
  (op-count)
  (op-at idx)
  (migration-count)
  (saved-dispatches)
  (vendor-blas-ops)
  (portable-ast-ops)
  (verify-all-dps-bindings?))

(def (driver-op-at (drv : admitted-decode-blueprint-driver) (idx : :fixnum))
  => compiled-tile-op-plan
  (:- (vector-ref (admitted-decode-blueprint-driver-op-vector drv) idx)
      compiled-tile-op-plan))

(def (driver-verify-all-dps-bindings? (drv : admitted-decode-blueprint-driver)) => :boolean
  (let* ((v (admitted-decode-blueprint-driver-op-vector drv))
         (n (vector-length v)))
    (let lp ((i 0)) => :boolean
      (if (fx>= i n)
        #t
        (let ((op (:- (vector-ref v i) compiled-tile-op-plan)))
          (if (admit-dps-plan-bindings? op (compiled-tile-op-plan-port-slots op))
            (lp (fx+ i 1))
            #f))))))

(def (prepare-admitted-decode-blueprint-driver
       spec
       (backend       MetalBackendTarget.)
       (hw-or-profile UnifiedWorkstationProfile.)
       (budget        : emmu-tier-budget := (make-default-emmu-tier-budget))
       (quant-sym     : :symbol := 'q4_0)
       (batch-m       : :fixnum := 8))
  => admitted-decode-blueprint-driver
  (let* ((mplan   (compile-model-spec->blueprint-plan
                    spec backend hw-or-profile quant-sym batch-m))
         (migs    (compiled-model-plan-migration-steps mplan))
         (mig-eff (map tier-migration-step-effect-symbol migs))
         (rcpt    (admit-blueprint-residency-budget
                    budget
                    (compiled-model-plan-tier-bytes-alist mplan)
                    mig-eff))
         (ops-vec (if (emmu-blueprint-admission-receipt-admitted? rcpt)
                    (list->vector (compiled-model-plan-compiled-ops mplan))
                    '#()))
         (mig-vec (if (emmu-blueprint-admission-receipt-admitted? rcpt)
                    (list->vector migs)
                    '#()))
         (drv     (make-admitted-decode-blueprint-driver
                    (emmu-blueprint-admission-receipt-admitted? rcpt)
                    (emmu-blueprint-admission-receipt-reason rcpt)
                    (compiled-model-plan-model-name mplan)
                    (compiled-model-plan-backend-id mplan)
                    ops-vec
                    mig-vec
                    (compiled-model-plan-saved-dispatches mplan)
                    (compiled-model-plan-vendor-blas-ops mplan)
                    (compiled-model-plan-portable-ast-ops mplan)
                    rcpt)))
    (if (and (admitted-decode-blueprint-driver-admitted? drv)
             (not (driver-verify-all-dps-bindings? drv)))
      (make-admitted-decode-blueprint-driver
        #f
        'dps-binding-verification-failed
        (compiled-model-plan-model-name mplan)
        (compiled-model-plan-backend-id mplan)
        '#() '#() 0 0 0 rcpt)
      drv)))

(defstruct %decode-blueprint-driver-adapter
  ((drv : admitted-decode-blueprint-driver))
  final: #t)

(defmethod {admitted? %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-admitted? (%decode-blueprint-driver-adapter-drv self))))
(defmethod {reason %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-reason (%decode-blueprint-driver-adapter-drv self))))
(defmethod {model-name %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-model-name (%decode-blueprint-driver-adapter-drv self))))
(defmethod {backend-id %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-backend-id (%decode-blueprint-driver-adapter-drv self))))
(defmethod {op-count %decode-blueprint-driver-adapter}
  (lambda (self) (vector-length (admitted-decode-blueprint-driver-op-vector (%decode-blueprint-driver-adapter-drv self)))))
(defmethod {op-at %decode-blueprint-driver-adapter}
  (lambda (self idx) (driver-op-at (%decode-blueprint-driver-adapter-drv self) idx)))
(defmethod {migration-count %decode-blueprint-driver-adapter}
  (lambda (self) (vector-length (admitted-decode-blueprint-driver-migration-vector (%decode-blueprint-driver-adapter-drv self)))))
(defmethod {saved-dispatches %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-saved-dispatches (%decode-blueprint-driver-adapter-drv self))))
(defmethod {vendor-blas-ops %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-vendor-blas-ops (%decode-blueprint-driver-adapter-drv self))))
(defmethod {portable-ast-ops %decode-blueprint-driver-adapter}
  (lambda (self) (admitted-decode-blueprint-driver-portable-ast-ops (%decode-blueprint-driver-adapter-drv self))))
(defmethod {verify-all-dps-bindings? %decode-blueprint-driver-adapter}
  (lambda (self) (driver-verify-all-dps-bindings? (%decode-blueprint-driver-adapter-drv self))))

(def (make-decode-blueprint-driver-iface (drv : admitted-decode-blueprint-driver))
  (DecodeBlueprintDriverIface (make-%decode-blueprint-driver-adapter drv)))
