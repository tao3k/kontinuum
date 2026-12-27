;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime `SGPT` Attention-as-Page-Fault, `SRFI-226` `SI-Plasticity` Cone Store,
;;; and `plasticityEpoch`-Fenced `L0` Epistemic Morphism TLB Orchestrator
;;; (`runtime/emmu-kv/features/sgpt-plasticity/objects.ss`).
;;;
;;; Closes the live runtime loop over:
;;;   1. `L0` Epistemic Morphism TLB (`0` GPU wakes on certified hit, fail-closed on
;;;      stale `plasticityEpoch`, stale `rectificationEpoch`, or `FWHT` Hamming breach),
;;;   2. `SGPT` `Zone-0`-pinned outward-interval page table (`0` delayed-query drops,
;;;      `Gramian` SRAM fast-path with `0` KV page faults, `DRed` zero-zombie mounts),
;;;   3. `SRFI-226` cone-isolated `LoRA-WY` `SI-Plasticity` bank with live
;;;      `FormalProofKernelCap.` (`LeanPoo`) `closePending` quiescent consolidation,
;;;   4. Lock-free 128B `still` telemetry sink (`still-telemetry-sink`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/sgpt-page-table
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism)

(export
  (struct-out sgpt-plasticity-runtime)
  default-sgpt-plasticity-telemetry-sink
  sgpt-plasticity-metrics
  reset-sgpt-plasticity-metrics!
  sgpt-plasticity-runtime-create
  sgpt-plasticity-runtime-install-morphism!
  sgpt-plasticity-runtime-resolve-or-short-circuit!
  sgpt-plasticity-runtime-dred-defeat!
  sgpt-plasticity-runtime-fork-cone!
  sgpt-plasticity-runtime-stage-cone!
  sgpt-plasticity-runtime-abort-cone!
  sgpt-plasticity-runtime-apply-cone-lora-wy
  sgpt-plasticity-runtime-consolidate-cone!
  EmmuSgptPlasticityExports
  EnableEmmuSgptPlasticity)

(declare (block) (standard-bindings) (extended-bindings))

;; Lock-free 128B `still` telemetry sink (zero OS mutexes, zero GC pointers).
(def +sgpt-telemetry-slots+
  '((l0-morphism-hits        . 0)
    (l0-gpu-wakes-avoided    . 1)
    (l0-stale-epoch-fenced   . 2)
    (sgpt-sram-hits          . 3)
    (sgpt-page-faults        . 4)
    (sgpt-dred-zombies-cut   . 5)
    (plasticity-cones-forked . 6)
    (plasticity-cones-abort  . 7)
    (plasticity-commits      . 8)))

(def default-sgpt-plasticity-telemetry-sink
  (make-still-telemetry-sink
    9
    '(sgpt-l0-morphism-hits
      sgpt-l0-gpu-wakes-avoided
      sgpt-l0-stale-epoch-fenced
      sgpt-sram-hits
      sgpt-page-faults
      sgpt-dred-zombies-cut
      sgpt-plasticity-cones-forked
      sgpt-plasticity-cones-abort
      sgpt-plasticity-commits)))

(def (%inc-sgpt-metric! (slot : :fixnum) (delta : :fixnum)) => :void
  (when (and (fx>= slot 0) (fx< slot 9) (fx> delta 0))
    (telemetry-sink-record-slot! default-sgpt-plasticity-telemetry-sink slot delta))
  (void))

(def (%ref-sgpt-metric (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-sgpt-plasticity-telemetry-sink slot)))
    s))

(def (sgpt-plasticity-metrics) => :list
  (map (lambda (kv)
         (cons (car kv) (%ref-sgpt-metric (cdr kv))))
       +sgpt-telemetry-slots+))

(def (reset-sgpt-plasticity-metrics!) => :void
  (telemetry-sink-reset! default-sgpt-plasticity-telemetry-sink)
  (void))

(defstruct sgpt-plasticity-runtime
  ((page-table      : sgpt-page-table)
   (plasticity-bank : si-plasticity-bank)
   (morphism-tlb    : l0-morphism-tlb))
  final: #t)

(def (sgpt-plasticity-runtime-create
       (dim : :fixnum)
       (rank : :fixnum)
       spine-digest:   (spine-digest : :fixnum := 1)
       tlb-capacity:   (tlb-capacity : :fixnum := 64)
       trust-radius-q: (trust-radius-q : :fixnum := 25)
       trust-ceiling:  (trust-ceiling : :fixnum := 16)
       tau-cert-mnats: (tau-cert-mnats : :fixnum := +si-plasticity-tau-cert-mnats+))
     => sgpt-plasticity-runtime
  (make-sgpt-plasticity-runtime
    (sgpt-page-table-create dim spine-digest: spine-digest)
    (si-plasticity-bank-create dim rank
      trust-radius-q: trust-radius-q
      tau-cert-mnats: tau-cert-mnats)
    (l0-morphism-tlb-create
      capacity: tlb-capacity
      trust-ceiling: trust-ceiling
      tau-cert-mnats: tau-cert-mnats)))

;; Install a graduated L0 epistemic morphism tagged with the runtime's live
;; `(plasticity-epoch, rectification-epoch)` fence pair.
(def (sgpt-plasticity-runtime-install-morphism!
       (rt : sgpt-plasticity-runtime)
       (key-sym : :symbol)
       (fwht-lanes : :vector)
       (risk-lcb-mnats : :fixnum)
       (morphism-fn : :procedure)
       graduated?: (graduated? : :boolean := #t)) => :fixnum
  (let ((p-ep (si-plasticity-bank-epoch (sgpt-plasticity-runtime-plasticity-bank rt)))
        (d-ep (sgpt-page-table-rectification-epoch (sgpt-plasticity-runtime-page-table rt))))
    (l0-morphism-tlb-install!
      (sgpt-plasticity-runtime-morphism-tlb rt)
      key-sym fwht-lanes p-ep d-ep risk-lcb-mnats graduated? morphism-fn)))

;; Unified L0 -> SGPT resolution:
;;   1. Probes `L0` Morphism TLB fenced by live `(plasticity-epoch, dred-epoch)`;
;;      on certified hit short-circuits with `0` GPU wakes (`'l0-morphism-hit`).
;;   2. On L0 miss/stale fence, routes to `SGPT` page table (`'sram-fastpath`
;;      with `0` KV page faults if Gramian-certified, else `'sgpt-page-fault`
;;      with `DRed`-fenced outward-interval `Super32` pages).
;; Returns `(values route-mode payload-or-pages gpu-wakes pruned-balls zombies-blocked)`.
(def (sgpt-plasticity-runtime-resolve-or-short-circuit!
       (rt : sgpt-plasticity-runtime)
       (key-sym : :symbol)
       (query-fwht-lanes : :vector)
       l0-input
       (q-fvec : :f32vector)
       (gram-residual : :fixnum)
       (v-max : :fixnum)
       (delta-tol : :fixnum)
       (tau-fault : :flonum)
       (fault-blocks-cap : :fixnum))
  (let* ((bank (sgpt-plasticity-runtime-plasticity-bank rt))
         (tbl  (sgpt-plasticity-runtime-page-table rt))
         (tlb  (sgpt-plasticity-runtime-morphism-tlb rt))
         (p-ep (si-plasticity-bank-epoch bank))
         (d-ep (sgpt-page-table-rectification-epoch tbl))
         (stale-before (cdr (assq 'stale-epoch-fenced (l0-morphism-tlb-stats tlb)))))
    (let-values (((hit? res gpu-wakes)
                  (l0-morphism-tlb-lookup-and-run tlb key-sym query-fwht-lanes p-ep d-ep l0-input)))
      (let ((stale-after (cdr (assq 'stale-epoch-fenced (l0-morphism-tlb-stats tlb)))))
        (when (fx> stale-after stale-before)
          (%inc-sgpt-metric! 2 (fx- stale-after stale-before))))
      (if hit?
        (begin
          (%inc-sgpt-metric! 0 1)
          (%inc-sgpt-metric! 1 1)
          (values 'l0-morphism-hit res 0 0 0))
        (let-values (((mode pages pruned _scanned zombies)
                      (sgpt-page-table-resolve-query
                        tbl q-fvec gram-residual v-max delta-tol tau-fault fault-blocks-cap)))
          (if (eq? mode 'sram-fastpath)
            (%inc-sgpt-metric! 3 1)
            (%inc-sgpt-metric! 4 1))
          (%inc-sgpt-metric! 5 zombies)
          (values mode pages gpu-wakes pruned zombies))))))

(def (sgpt-plasticity-runtime-dred-defeat!
       (rt : sgpt-plasticity-runtime)
       (page-id : :fixnum)) => :fixnum
  (sgpt-page-table-dred-defeat! (sgpt-plasticity-runtime-page-table rt) page-id))

(def (sgpt-plasticity-runtime-fork-cone!
       (rt : sgpt-plasticity-runtime)
       (cone-id : :fixnum)) => si-plasticity-cone
  (%inc-sgpt-metric! 6 1)
  (si-plasticity-fork-cone! (sgpt-plasticity-runtime-plasticity-bank rt) cone-id))

(def (sgpt-plasticity-runtime-stage-cone!
       (rt : sgpt-plasticity-runtime)
       (cone : si-plasticity-cone)
       (du : :f32vector)
       (dv : :f32vector)
       (step-delta-q : :fixnum)) => :fixnum
  (si-plasticity-stage-update!
    (sgpt-plasticity-runtime-plasticity-bank rt) cone du dv step-delta-q))

(def (sgpt-plasticity-runtime-abort-cone!
       (rt : sgpt-plasticity-runtime)
       (cone-id : :fixnum)) => :boolean
  (let ((ok? (si-plasticity-abort-cone! (sgpt-plasticity-runtime-plasticity-bank rt) cone-id)))
    (when ok? (%inc-sgpt-metric! 7 1))
    ok?))

(def (sgpt-plasticity-runtime-apply-cone-lora-wy
       (cone : si-plasticity-cone)
       (y-base : :f32vector)
       (x-in : :f32vector)) => :f32vector
  (si-plasticity-apply-lora-wy-fvec cone y-base x-in))

(def (sgpt-plasticity-runtime-consolidate-cone!
       (rt : sgpt-plasticity-runtime)
       (cone : si-plasticity-cone)
       (quiescent-epoch? : :boolean)
       (ascent-consistent? : :boolean)
       (shared-base-untouched? : :boolean)
       (risk-lcb-mnats : :fixnum)
       recertified-mask: (recertified-mask : :fixnum := +si-plasticity-slot-mask+))
  (let-values (((ok? new-ep cert-mask)
                (si-plasticity-quiescent-consolidate!
                  (sgpt-plasticity-runtime-plasticity-bank rt)
                  cone
                  quiescent-epoch?
                  ascent-consistent?
                  shared-base-untouched?
                  risk-lcb-mnats
                  recertified-mask: recertified-mask)))
    (when ok? (%inc-sgpt-metric! 8 1))
    (values ok? new-ep cert-mask)))

(def EmmuSgptPlasticityExports
  (.o (feature := 'sgpt-plasticity)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/interface)
      (page-table-proto := SgptPageTable.)
      (plasticity-proto := SiPlasticityMorphismEngine.)
      (create-runtime := sgpt-plasticity-runtime-create)
      (install-morphism! := sgpt-plasticity-runtime-install-morphism!)
      (resolve-or-short-circuit! := sgpt-plasticity-runtime-resolve-or-short-circuit!)
      (dred-defeat! := sgpt-plasticity-runtime-dred-defeat!)
      (fork-cone! := sgpt-plasticity-runtime-fork-cone!)
      (stage-cone! := sgpt-plasticity-runtime-stage-cone!)
      (abort-cone! := sgpt-plasticity-runtime-abort-cone!)
      (apply-cone-lora-wy := sgpt-plasticity-runtime-apply-cone-lora-wy)
      (consolidate-cone! := sgpt-plasticity-runtime-consolidate-cone!)
      (metrics := sgpt-plasticity-metrics)))

(def (EnableEmmuSgptPlasticity (inherited :~ object?))
  (.o (:: self inherited)
      (sgpt-plasticity := EmmuSgptPlasticityExports)))
