;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Adaptive Sizing Planner, POO Policy Prototype, Sealed Plan Structs,
;;; and 128B `still` Telemetry Collector for Kontinuum's Native Scheme
;;; Supervised `:std/actor` Protocol
;;; (`runtime/concurrency/features/adaptive-actor-plan/plan.ss`).
;;;
;;; Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex ops,
;;; ZERO hardcoded actor counts.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/telemetry/objects
        "./types.ss")

(export (import: "./types.ss")
        proto:/kontinuum-adaptive-actor-pool
        AdaptiveActorPolicy.
        AdaptiveActorTelemetryCollector.
        default-adaptive-actor-telemetry-sink
        adaptive-actor-telemetry-snapshot
        reset-adaptive-actor-telemetry!
        (struct-out adaptive-hardware-sample)
        (struct-out adaptive-actor-plan)
        (struct-out actor-fault-reply)
        (struct-out actor-backpressure-shed)
        probe-adaptive-actor-hardware
        compute-adaptive-actor-plan
        adaptive-actor-plan->alist
        make-adaptive-actor-plan-iface)

(def proto:/kontinuum-adaptive-actor-pool
  "/tao3k/kontinuum/adaptive-actor-pool/v1")

;; ============================================================================
;; 1. POO Policy Prototype & 128B `still` Telemetry Collector
;; ============================================================================

(.def (AdaptiveActorPolicy. self)
  namespace:             'runtime/concurrency
  feature:               'adaptive-actor-plan
  protocol-uri:          proto:/kontinuum-adaptive-actor-pool
  scheduler-tier:        'p-core-optimal
  overload-policy:       'reroute-least-loaded
  supervision-strategy:  'one-for-one
  max-restarts:          8
  restart-window-ms:     5000
  max-shards-cap:        64
  min-mailbox-cap:       8
  max-mailbox-cap:       2048
  min-reduction-quantum: 16
  max-reduction-quantum: 512
  wave-bytes-per-task:   2048)

;; Telemetry slots (128B cache-line-isolated `still` slab):
;;   0=calls-ok             1=tasks-ok        2=casts-admitted      3=fault-replies
;;   4=shard-restarts       5=escalations     6=bp-reroutes         7=bp-sheds
;;   8=reduction-yields     9=escape-unwinds 10=plan-rescales      11=nursery-waves
;;  12=telemetry-probe-faults 13=reply-delivery-faults
(def default-adaptive-actor-telemetry-sink
  (make-still-telemetry-sink
    16
    '(adaptive-actor-calls-ok
      adaptive-actor-tasks-ok
      adaptive-actor-casts-admitted
      adaptive-actor-fault-replies
      adaptive-actor-shard-restarts
      adaptive-actor-escalations
      adaptive-actor-bp-reroutes
      adaptive-actor-bp-sheds
      adaptive-actor-reduction-yields
      adaptive-actor-escape-unwinds
      adaptive-actor-plan-rescales
      adaptive-actor-nursery-waves
      adaptive-actor-telemetry-probe-faults
      adaptive-actor-reply-delivery-faults
      adaptive-actor-lifecycle-faults)))

(.def (AdaptiveActorTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'adaptive-supervised-actor-protocol-telemetry
  implementation-name: 'still-slab-backed-adaptive-actor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-adaptive-actor-telemetry-sink)

;; Eagerly materialize static control-plane POO prototypes at module load.
(for-each force-object
          (list AdaptiveActorPolicy. AdaptiveActorTelemetryCollector.))

(def (reset-adaptive-actor-telemetry!) => :void
  (telemetry-sink-reset! default-adaptive-actor-telemetry-sink)
  (void))

(def (adaptive-actor-telemetry-snapshot)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-adaptive-actor-telemetry-sink idx)))
                s))))
    (list (cons 'calls-ok               (rd 0))
          (cons 'tasks-ok               (rd 1))
          (cons 'casts-admitted         (rd 2))
          (cons 'fault-replies          (rd 3))
          (cons 'shard-restarts         (rd 4))
          (cons 'escalations            (rd 5))
          (cons 'bp-reroutes            (rd 6))
          (cons 'bp-sheds               (rd 7))
          (cons 'reduction-yields       (rd 8))
          (cons 'escape-unwinds         (rd 9))
          (cons 'plan-rescales          (rd 10))
          (cons 'nursery-waves          (rd 11))
          (cons 'telemetry-probe-faults (rd 12))
          (cons 'reply-delivery-faults  (rd 13))
          (cons 'lifecycle-faults       (rd 14)))))

;; ============================================================================
;; 2. Sealed Value Structs (`final: #t`)
;; ============================================================================

(defstruct adaptive-hardware-sample
  ((pcores          : :fixnum)
   (ecores          : :fixnum)
   (total-cores     : :fixnum)
   (avail-mib       : :fixnum)
   (total-ram-mib   : :fixnum)
   (cache-kb        : :fixnum)
   (cacheline-bytes : :fixnum)
   (pressure-level  : :fixnum))
  transparent: #t
  final: #t)

(defstruct adaptive-actor-plan
  ((gen               : :fixnum)
   (pcores            : :fixnum)
   (ecores            : :fixnum)
   (avail-mib         : :fixnum)
   (cache-kb          : :fixnum)
   (pressure-level    : :fixnum)
   (active-cores      : :fixnum)
   (shard-count       : :fixnum)
   (mailbox-capacity  : :fixnum)
   (max-inflight      : :fixnum)
   (reduction-quantum : :fixnum)
   (wave-size         : :fixnum)
   (scheduler-tier    : :symbol)
   (overload-policy   : :symbol)
   (strategy          : :symbol))
  transparent: #t
  final: #t)

(defstruct actor-fault-reply
  ((shard-index : :fixnum)
   (shard-epoch : :fixnum)
   (reason      : :t))
  transparent: #t
  final: #t)

(defstruct actor-backpressure-shed
  ((reason      : :symbol)
   (shard-index : :fixnum)
   (depth       : :fixnum)
   (capacity    : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 3. Hardware-Adaptive Sizing Engine (Matches Lean 4 Section F Laws Exactly)
;; ============================================================================

(def (%clamp-fx (lo : :fixnum) (hi : :fixnum) (x : :fixnum)) => :fixnum
  (fxmax lo (fxmin hi x)))

(def (%pressure-scale-num (p : :fixnum)) => :fixnum
  (cond
   ((fx<= p 0) 4)
   ((fx= p 1)  2)
   (else       1)))

(def (probe-adaptive-actor-hardware) => adaptive-hardware-sample
  (let* ((mem    (host-os-detailed-memory-telemetry))
         (uvec   (make-u64vector 16 0))
         (_      (with-catch
                   (lambda (_e)
                     (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 12 1))
                   (lambda () (host-os-telemetry-u64! uvec))))
         (tot-c  (fxmax 1 (host-memory-telemetry-ncpu mem)))
         (pc     (fxmax 1 (host-memory-telemetry-pcores mem)))
         (ec     (fxmax 0 (host-memory-telemetry-ecores mem)))
         (avail  (fxmax 256 (host-memory-telemetry-effective-avail-mib mem)))
         (tram   (fxmax avail (host-memory-telemetry-total-ram-mib mem)))
         (cl-raw (u64vector-ref uvec 7))
         (cl     (if (> cl-raw 0) (fxmax 64 (fxmin 256 (inexact->exact cl-raw))) 64))
         (c-raw  (u64vector-ref uvec 8))
         (c-kb   (if (> c-raw 0)
                   (fxmax 256 (inexact->exact c-raw))
                   (fxmax 1024 (fx* pc 1024))))
         (press  (%clamp-fx 0 2 (host-memory-telemetry-kernel-pressure-level mem))))
    (make-adaptive-hardware-sample pc ec tot-c avail tram c-kb cl press)))

(def (compute-adaptive-actor-plan
       (pcores : :fixnum)
       (ecores : :fixnum)
       (avail-mib : :fixnum)
       (cache-kb : :fixnum)
       (pressure-level : :fixnum)
       gen:      (gen : :fixnum := 1)
       policy:   (pol : :t := AdaptiveActorPolicy.)
       tier:     (tier-opt :? :symbol := #f)
       strategy: (strat-opt :? :symbol := #f)
       overload: (ov-opt :? :symbol := #f))
  => adaptive-actor-plan
  (let* ((tier     (or tier-opt  (.@ pol scheduler-tier)))
         (strat    (or strat-opt (.@ pol supervision-strategy)))
         (overload (or ov-opt    (.@ pol overload-policy)))
         (max-sh   (fxmax 1 (:- (.@ pol max-shards-cap) :fixnum)))
         (min-mb   (fxmax 1 (:- (.@ pol min-mailbox-cap) :fixnum)))
         (max-mb   (fxmax min-mb (:- (.@ pol max-mailbox-cap) :fixnum)))
         (min-q    (fxmax 1 (:- (.@ pol min-reduction-quantum) :fixnum)))
         (max-q    (fxmax min-q (:- (.@ pol max-reduction-quantum) :fixnum)))
         (bpt      (fxmax 64 (:- (.@ pol wave-bytes-per-task) :fixnum)))
         (pc       (fxmax 1 pcores))
         (ec       (fxmax 0 ecores))
         (amib     (fxmax 1 avail-mib))
         (ckb      (fxmax 64 cache-kb))
         (press    (%clamp-fx 0 2 pressure-level))
         (pscale   (%pressure-scale-num press))
         (acores   (if (eq? tier 'full-heterogeneous) (fxmax 1 (fx+ pc ec)) pc))
         (raw-sh   (fxquotient (fx* (fx* acores 2) pscale) 4))
         (shards   (%clamp-fx 1 max-sh raw-sh))
         (ram-cap  (fxquotient (fx* amib pscale) 16))
         (c-cap    (fxquotient (fx* ckb pscale) 64))
         (mb-cap   (%clamp-fx min-mb max-mb (fxmin ram-cap c-cap)))
         (max-inf  (fx* shards mb-cap))
         (raw-q    (fxquotient (fx* ckb pscale) 16))
         (quantum  (%clamp-fx min-q max-q raw-q))
         (per-core-c-bytes (fxmax 65536 (fxquotient (fx* ckb 1024) (fxmax 1 (fxmin acores 8)))))
         (wave-raw (fxquotient (fxquotient per-core-c-bytes 4) bpt))
         (wave-sz  (%clamp-fx 4 4096 wave-raw)))
    (make-adaptive-actor-plan
      (fxmax 1 gen) pc ec amib ckb press acores
      shards mb-cap max-inf quantum wave-sz
      tier overload strat)))

(def (adaptive-actor-plan->alist (p : adaptive-actor-plan)) => :list
  (using (pl p :- adaptive-actor-plan)
    `((gen . ,pl.gen)
      (pcores . ,pl.pcores)
      (ecores . ,pl.ecores)
      (avail-mib . ,pl.avail-mib)
      (cache-kb . ,pl.cache-kb)
      (pressure-level . ,pl.pressure-level)
      (active-cores . ,pl.active-cores)
      (shard-count . ,pl.shard-count)
      (mailbox-capacity . ,pl.mailbox-capacity)
      (max-inflight . ,pl.max-inflight)
      (reduction-quantum . ,pl.reduction-quantum)
      (wave-size . ,pl.wave-size)
      (scheduler-tier . ,pl.scheduler-tier)
      (overload-policy . ,pl.overload-policy)
      (strategy . ,pl.strategy))))

(defstruct adaptive-actor-plan-adapter () final: #t)

(defmethod {probe-hardware adaptive-actor-plan-adapter}
  (lambda (_self) (probe-adaptive-actor-hardware)))

(defmethod {compute-plan adaptive-actor-plan-adapter}
  (lambda (_self pcores ecores avail-mib cache-kb pressure-level)
    (compute-adaptive-actor-plan pcores ecores avail-mib cache-kb pressure-level)))

(defmethod {plan->alist adaptive-actor-plan-adapter}
  (lambda (_self plan) (adaptive-actor-plan->alist plan)))

(defmethod {telemetry-snapshot adaptive-actor-plan-adapter}
  (lambda (_self) (adaptive-actor-telemetry-snapshot)))

(defmethod {reset-telemetry! adaptive-actor-plan-adapter}
  (lambda (_self) (reset-adaptive-actor-telemetry!)))

(def (make-adaptive-actor-plan-iface)
  (AdaptiveActorPlanIface (make-adaptive-actor-plan-adapter)))
