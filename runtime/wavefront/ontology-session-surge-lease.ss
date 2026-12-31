;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/ontology-session-surge-lease
;;;
;;; Session-Coherent Ontology-Memory Elastic Surge Lease Controller (`< 180 LOC`,
;;; ZERO C/FFI edits, ZERO hardcoded RAM caps, ZERO hardcoded domain keywords).
;;;
;;; Extends `ewm.SessionOntologySurgePolicy.` via Yuanxu POO composition and
;;; enforces `SplitSurgeAndSessionOntologyLaw.lean` (`sso-adaptive-lease-ttl-sec`,
;;; `sso-session-surge-lease-action`) across turn-begin, turn-end, quiescent-tick,
;;; ontology-invalidate, and session/slot close lifecycles.

(import :std/sync/concurrent
        (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "ontology-intent-hot-loader.ss")

(export
  OntologySessionSurgeLease.
  (struct-out ontology-session-lease-state)
  ontology-session-lease-for-bank
  ontology-session-surge-begin-turn!
  ontology-session-surge-end-turn!
  ontology-session-surge-quiescent-tick!
  ontology-session-surge-invalidate!
  ontology-session-surge-close!
  ontology-session-surge-stats
  ontology-session-surge-stats-for-driver)

(declare (block) (standard-bindings) (extended-bindings))

(.def (OntologySessionSurgeLease. self [ewm.SessionOntologySurgePolicy.])
  feature-name:                  'wavefront-ontology-session-surge-lease
  implementation-name:           'calm-session-coherent-ontology-surge-lease-controller
  zero-redundant-same-concept?:  #t
  zero-zombie-pressure-drop?:    #t)

(force-object OntologySessionSurgeLease.)

(def +ontology-session-leases+ (make-concurrent-table 16 eq? eq?-hash))

(defstruct ontology-session-lease-state
  ((bk                : ontology-intent-residency-bank)
   (retained-concepts : :list)
   (last-activity-s   : :flonum)
   (lease-retains     : :fixnum)
   (lease-mounts      : :fixnum)
   (lease-contracts   : :fixnum)
   (lease-expirations : :fixnum)
   (incremental-loads : :fixnum)
   (lease-expands     : :fixnum)
   (last-ttl-sec      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ontology-session-lease-state)

(def (ontology-session-lease-for-bank (bk : ontology-intent-residency-bank))
  => ontology-session-lease-state
  (or (concurrent-table-ref +ontology-session-leases+ bk #f)
      (let ((ls (make-ontology-session-lease-state
                  bk '() (exact->inexact (host-clock-now-s)) 0 0 0 0 0 0 0)))
        (concurrent-table-set! +ontology-session-leases+ bk ls)
        ls)))

(def (%bank-surge-active? (bk : ontology-intent-residency-bank)) => :boolean
  (let* ((drv   (ontology-intent-residency-bank-drv bk))
         (stg   (pre-wired-expert-slab-driver-staging drv))
         (lslab (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging)))))
    (and (lumi-nocache-slab? lslab)
         (let ((s (:- lslab lumi-nocache-slab)))
           (or (fx> (lumi-nocache-slab-surge-cap s) 0)
               (fx> (lumi-nocache-slab-q2-surge-cap s) 0))))))

(def (%live-host-lease-params)
  (let* ((tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (avail (host-memory-telemetry-effective-avail-mib tel))
         (prs   (host-memory-telemetry-kernel-pressure-level tel))
         (swp   (host-memory-telemetry-swapout-pages-per-s tel))
         (ttl   (ewm.sso-adaptive-lease-ttl-sec avail tram prs swp))
         (now-s (exact->inexact (host-clock-now-s))))
    (values prs swp ttl now-s)))

;; Event 0 (`turn-begin`, strictly BEFORE prefill):
;; retains warm Surge on same concept (`0` redundant reloads), contracts stale
;; concept on topic/concept shift or OS pressure, or mounts if affinities learned.
(def (ontology-session-surge-begin-turn!
       (bk : ontology-intent-residency-bank)
       (focal-concepts : :list)
       same-topic?: (same-topic? : :boolean := #t)
       demand-bps:  (demand-bps : :fixnum := 9000)) => :fixnum
  (let-values (((prs swp ttl now-s) (%live-host-lease-params)))
    (let* ((ls        (ontology-session-lease-for-bank bk))
           (ret       (ontology-session-lease-state-retained-concepts ls))
           (active?   (%bank-surge-active? bk))
           (same-c?   (and same-topic? (pair? ret) (equal? focal-concepts ret)))
           (learn?    (ontology-intent-has-learned-affinity? bk focal-concepts))
           (calm?     (and (fx= prs 0) (fx= swp 0)))
           (full-now? (and active? calm? (ontology-intent-full-pyramid-mounted? bk)))
           (can-full? (and (not active?) calm? (ontology-intent-can-full-pyramid? bk demand-bps: demand-bps)))
           (eff-same? (or same-c? full-now?))
           (eff-lrn?  (or learn? can-full?))
           (idle-s    (inexact->exact (floor (flmax 0.0 (fl- now-s (ontology-session-lease-state-last-activity-s ls))))))
           (act       (ewm.sso-session-surge-lease-action 0 eff-same? prs swp idle-s ttl active? eff-lrn?)))
      (set! (ontology-session-lease-state-last-ttl-sec ls) ttl)
      (set! (ontology-session-lease-state-last-activity-s ls) now-s)
      (cond
        ((fx= act 1)
         (set! (ontology-session-lease-state-lease-retains ls)
           (fx+ (ontology-session-lease-state-lease-retains ls) 1))
         (when (and full-now? (not same-c?))
           (set! (ontology-session-lease-state-retained-concepts ls) focal-concepts)
           (ontology-intent-set-focals! bk focal-concepts))
         (let-values (((inc exp?) (ontology-intent-maybe-expand-surge! bk focal-concepts demand-bps: demand-bps)))
           (set! (ontology-session-lease-state-incremental-loads ls)
             (fx+ (ontology-session-lease-state-incremental-loads ls) inc))
           (when exp?
             (set! (ontology-session-lease-state-lease-expands ls)
               (fx+ (ontology-session-lease-state-lease-expands ls) 1))))
         (ontology-intent-decay-concept-affinity! bk focal-concepts))
        ((fx= act 2)
         (ontology-intent-activate! bk focal-concepts demand-bps: demand-bps)
         (when (%bank-surge-active? bk)
           (set! (ontology-session-lease-state-retained-concepts ls) focal-concepts)
           (set! (ontology-session-lease-state-lease-mounts ls)
             (fx+ (ontology-session-lease-state-lease-mounts ls) 1))))
        ((fx= act 3)
         (ontology-intent-retract-or-close! bk close-all?: #t)
         (set! (ontology-session-lease-state-retained-concepts ls) '())
         (set! (ontology-session-lease-state-lease-contracts ls)
           (fx+ (ontology-session-lease-state-lease-contracts ls) 1))
         (when (and (fx= prs 0) (fx= swp 0))
           (if learn?
             (begin
               (ontology-intent-activate! bk focal-concepts demand-bps: demand-bps)
               (when (%bank-surge-active? bk)
                 (set! (ontology-session-lease-state-retained-concepts ls) focal-concepts)
                 (set! (ontology-session-lease-state-lease-mounts ls)
                   (fx+ (ontology-session-lease-state-lease-mounts ls) 1))))
             (ontology-intent-set-focals! bk focal-concepts))))
        (else
         (ontology-intent-set-focals! bk focal-concepts)))
      act)))

;; Event 1 (`turn-end`, right AFTER response flush):
;; retains and incrementally refreshes warm Surge when calm (or warm-mounts
;; after Turn 1 learned affinities so Turn 2 prefill + decode start 100% warm),
;; and contracts immediately if OS pressure or swapout appeared.
(def (ontology-session-surge-end-turn!
       (bk : ontology-intent-residency-bank)
       (focal-concepts : :list)
       demand-bps: (demand-bps : :fixnum := 9000)) => :fixnum
  (let-values (((prs swp ttl now-s) (%live-host-lease-params)))
    (let* ((ls      (ontology-session-lease-for-bank bk))
           (active? (%bank-surge-active? bk))
           (learn?  (ontology-intent-has-learned-affinity? bk focal-concepts))
           (act     (ewm.sso-session-surge-lease-action 1 #t prs swp 0 ttl active? learn?)))
      (set! (ontology-session-lease-state-last-ttl-sec ls) ttl)
      (set! (ontology-session-lease-state-last-activity-s ls) now-s)
      (cond
        ((fx= act 1)
         (let-values (((inc exp?) (ontology-intent-maybe-expand-surge! bk focal-concepts demand-bps: demand-bps)))
           (set! (ontology-session-lease-state-incremental-loads ls)
             (fx+ (ontology-session-lease-state-incremental-loads ls) inc))
           (when exp?
             (set! (ontology-session-lease-state-lease-expands ls)
               (fx+ (ontology-session-lease-state-lease-expands ls) 1)))))
        ((fx= act 2)
         (ontology-intent-activate! bk focal-concepts demand-bps: demand-bps)
         (when (%bank-surge-active? bk)
           (set! (ontology-session-lease-state-retained-concepts ls) focal-concepts)
           (set! (ontology-session-lease-state-lease-mounts ls)
             (fx+ (ontology-session-lease-state-lease-mounts ls) 1))))
        ((fx= act 3)
         (ontology-intent-retract-or-close! bk close-all?: #t)
         (set! (ontology-session-lease-state-retained-concepts ls) '())
         (set! (ontology-session-lease-state-lease-contracts ls)
           (fx+ (ontology-session-lease-state-lease-contracts ls) 1))))
      act)))

;; Event 2 (`quiescent-tick`): contracts on OS pressure/swapout or idle > adaptive TTL.
(def (ontology-session-surge-quiescent-tick!
       (bk : ontology-intent-residency-bank)
       now-s-opt: (now-s-opt : :t := #f)) => :boolean
  (let-values (((prs swp ttl now-live) (%live-host-lease-params)))
    (let* ((ls      (ontology-session-lease-for-bank bk))
           (now-s   (if (real? now-s-opt) (exact->inexact now-s-opt) now-live))
           (active? (%bank-surge-active? bk))
           (idle-s  (inexact->exact (floor (flmax 0.0 (fl- now-s (ontology-session-lease-state-last-activity-s ls))))))
           (act     (ewm.sso-session-surge-lease-action 2 #t prs swp idle-s ttl active? #f)))
      (set! (ontology-session-lease-state-last-ttl-sec ls) ttl)
      (if (fx= act 3)
        (begin
          (ontology-intent-retract-or-close! bk close-all?: #t)
          (set! (ontology-session-lease-state-retained-concepts ls) '())
          (if (and (fx= prs 0) (fx= swp 0) (fx> idle-s ttl))
            (set! (ontology-session-lease-state-lease-expirations ls)
              (fx+ (ontology-session-lease-state-lease-expirations ls) 1))
            (set! (ontology-session-lease-state-lease-contracts ls)
              (fx+ (ontology-session-lease-state-lease-contracts ls) 1)))
          #t)
        #f))))

;; Event 4 (`ontology-invalidate`): zero-zombie causal unload for retracted concepts.
(def (ontology-session-surge-invalidate!
       (bk : ontology-intent-residency-bank) (retracted-concepts : :list)) => :fixnum
  (let* ((ls (ontology-session-lease-for-bank bk))
         (n  (ontology-intent-retract-or-close! bk retracted-concepts: retracted-concepts)))
    (when (not (%bank-surge-active? bk))
      (set! (ontology-session-lease-state-retained-concepts ls) '()))
    (when (fx> n 0)
      (set! (ontology-session-lease-state-lease-contracts ls)
        (fx+ (ontology-session-lease-state-lease-contracts ls) 1)))
    n))

;; Event 3 (`close-or-slot-switch`): unconditional zero-zombie Surge contraction.
(def (ontology-session-surge-close! (bk : ontology-intent-residency-bank)) => :fixnum
  (let* ((ls (ontology-session-lease-for-bank bk))
         (n  (ontology-intent-retract-or-close! bk close-all?: #t)))
    (set! (ontology-session-lease-state-retained-concepts ls) '())
    (when (fx> n 0)
      (set! (ontology-session-lease-state-lease-contracts ls)
        (fx+ (ontology-session-lease-state-lease-contracts ls) 1)))
    n))

(def (ontology-session-surge-stats (bk : :t)) => :list
  (if (not (ontology-intent-residency-bank? bk))
    '()
    (let ((ls (concurrent-table-ref +ontology-session-leases+ bk #f)))
      (if (not (ontology-session-lease-state? ls))
        '()
        (let ((s (:- ls ontology-session-lease-state)))
          `((oeh-lease-retains     . ,(ontology-session-lease-state-lease-retains s))
            (oeh-lease-mounts      . ,(ontology-session-lease-state-lease-mounts s))
            (oeh-lease-contracts   . ,(ontology-session-lease-state-lease-contracts s))
            (oeh-lease-expirations . ,(ontology-session-lease-state-lease-expirations s))
            (oeh-incremental-loads . ,(ontology-session-lease-state-incremental-loads s))
            (oeh-lease-expands     . ,(ontology-session-lease-state-lease-expands s))
            (oeh-lease-ttl-sec     . ,(ontology-session-lease-state-last-ttl-sec s))))))))

(def (ontology-session-surge-stats-for-driver drv) => :list
  (let ((bk (and (pre-wired-expert-slab-driver? drv)
                 (ontology-intent-loader-for-driver drv))))
    (if bk (ontology-session-surge-stats bk) '())))
