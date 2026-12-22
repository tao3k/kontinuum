;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Node Live Scheduler 4D `Stock` Credit Admission, `COLD-HIBERNATED`
;;; Tier Offload & Lock-Free Ingress Telemetry (`runtime/residency/features/scheduler-credit/credit.ss`).
;;;
;;; Attached to `server-state` via an `eq?` `ConcurrentTable` sidecar so the
;;; `make-server-state` positional ABI stays 100% unchanged. Directly backed by
;;; native `:std/sync/concurrent` (zero mutex fallback, zero umbrella FFI, zero
;;; `thread-sleep!`, zero `:Any`/`:t`). Grounded in:
;;;   - `dev/proofs/lean/CreditBackpressurePdSafety.lean` (4/4 theorems).
;;;   - `architecture invariant`, `architecture invariant`, `architecture invariant`.

(import "./types.ss"
        :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .mix .ref .slot? .call)
        (only-in :clan/poo/mop .defmethod)
        (only-in :tao3k/kontinuum/std/contracts/protocols policy-append)
        (only-in :tao3k/kontinuum/std/telemetry/types make-metric-entry)
        (only-in :tao3k/kontinuum/std/lease/objects
                 make-lease-stat-slot
                 lease-stat-slot?
                 lease-stat-slot-admitted
                 lease-stat-slot-deferred
                 lease-stat-slot-released
                 lease-stat-slot-hibernated
                 lease-stat-slot-rehydrated
                 lease-stat-slot-admitted-add!
                 lease-stat-slot-deferred-add!
                 lease-stat-slot-released-add!
                 lease-stat-slot-hibernated-add!
                 lease-stat-slot-rehydrated-add!)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 TelemetryCollectorBase.
                 telemetry-collect telemetry-collect$clos-generic
                 make-still-telemetry-sink
                 still-telemetry-sink?
                 telemetry-sink-record-slot!
                 telemetry-sink-read-slot
                 telemetry-sink-slot-index
                 telemetry-sink-snapshot)
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/std/lease/slice-residency-governor
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/records-surface)

(export
        (interface-out SchedulerCreditIface)
        make-scheduler-credit-iface server-credit-default-capacity
        server-credit-ensure!
        server-credit-configure!
        server-credit-ledger
        server-req-credit-need
        server-credit-admit-req!
        server-credit-release-req!
        server-credit-register-parked!
        server-credit-release-parked!
        server-credit-rehydrate-parked!
        server-credit-conserved?
        server-credit-metrics
        server-credit-telemetry-collector
        SchedulerCreditTelemetryCollector.
        SchedulerSteadyLaneTelemetryCollector.
        server-actor-ingress-metrics
        scheduler-steady-lane-record-mutex!
        scheduler-steady-lane-record-sweep!
        scheduler-steady-lane-record-shadow-drain!
        scheduler-steady-lane-record-cold-dfa-ws!
        scheduler-steady-lane-record-host-us!
        scheduler-steady-lane-record-decode-host-us!
        scheduler-steady-lane-record-plain-fast!
        scheduler-steady-lane-record-dag-skip!
        scheduler-steady-lane-record-tuner-skip!
        scheduler-steady-lane-reset!
        scheduler-steady-lane-metrics
        server-vsync-frame-bank
        server-vsync-admit-fg!
        server-vsync-admit-bg!
        server-vsync-reset-frame!
        server-vsync-metrics)

(def +LOCAL-CREDIT-NODE+ "local")
(def *credit-pressure-denials*   (make-atomic-fxbox 0))
(def *vsync-bg-pressure-denials* (make-atomic-fxbox 0))

(defstruct %server-credit-state
  ((ledger           : credit-ledger)
   (frame-bank       : frame-quantum-bank)
   (admit-mu         : AtomicBox) ;; serializes deduplicated lease table insert/delete
   (vsync-mu         : AtomicBox) ;; serializes frame-quantum-bank mutations & reads
   (req-leases-ct    : :object)   ;; ConcurrentTable[req-id -> credit-lease]
   (parked-leases-ct : :object)   ;; ConcurrentTable[cont-id -> credit-lease]
   (stat-slab        : :object))  ;; Compiled 128B `still` `lease-stat-slot` (`Std.Lease`)
  final: #t)

(def %server-credit-ct (new-eq-concurrent-table 32))

;; Compute conservative default 4D `Stock` from `server-state` arena & batch bounds.
;; Includes `+ max-batch` MB rounding slack so per-request `ceil(pages*bpb / 1MiB)`
;; never spuriously defers a request whose `kv-pages` and `batch-slots` fit.
(def (server-credit-default-capacity (st : server-state)) => stock-4d
  (using (s st :- server-state)
    (let* ((slots (fxmax 1 s.max-batch))
           (pages (fxmax 1 s.arena-blocks))
           (bpb   (fxmax 1024 s.bytes-per-block))
           ;; Use integer arithmetic safely (avoid fixnum overflow on huge arenas).
           (raw-dev-mb (inexact->exact (quotient (+ (* pages bpb) 1048575) 1048576)))
           (dev-mb (fxmax (fx+ 64 slots) (fx+ raw-dev-mb slots)))
           (host-mb (fxmax 256 (fx* 2 dev-mb))))
      (make-stock-4d host-mb dev-mb slots pages))))

(def (%get-credit-state (st : server-state)) => %server-credit-state
  (:- (eq-ct-get-or-create!
        %server-credit-ct st
        (lambda ()
          (let ((lg (new-credit-ledger 16)))
            (credit-ledger-set-capacity! lg +LOCAL-CREDIT-NODE+ (server-credit-default-capacity st))
            (make-%server-credit-state
              lg
              (frame-quantum-bank-create)
              (make-completion-fifo-gate 'server-credit-admit)
              (make-completion-fifo-gate 'server-credit-vsync)
              (make-concurrent-table 128 equal? equal?-hash)
              (new-eq-concurrent-table 128)
              (make-lease-stat-slot)))))
      %server-credit-state))

(def (server-credit-ensure! (st : server-state)) => credit-ledger
  (%server-credit-state-ledger (%get-credit-state st)))

(def (server-credit-ledger (st : server-state)) => credit-ledger
  (server-credit-ensure! st))

(def (server-credit-configure! (st : server-state) cap) => :boolean
  (let ((lg (server-credit-ensure! st)))
    (credit-ledger-set-capacity! lg +LOCAL-CREDIT-NODE+ (alist->stock-4d cap))))

;; Derive conserved 4D `Stock` quote for an incoming `gen-req`.
(def (server-req-credit-need (st : server-state) (req : gen-req)) => stock-4d
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb   (fxmax 1 s.tokens-per-block))
           (max-p (fxmax 1 s.arena-blocks))
           (raw-p (fxquotient (fx+ (fxmax 1 r.plen) (fx- tpb 1)) tpb))
           (pages (fxmax 1 (fxmin max-p raw-p)))
           (bpb   (fxmax 1024 s.bytes-per-block))
           (dev-mb (fxmax 1 (inexact->exact (quotient (+ (* pages bpb) 1048575) 1048576)))))
      (make-stock-4d 1 dev-mb 1 pages))))

;; Atomically debit 4D `Stock` for `req` (strictly idempotent under Actor contention: ).
;; Under overload, offloads minimal lower-priority `WARM-PINNED` parked continuations
;; to `COLD-HIBERNATED` (detaching QSBR epoch pins outside `sl.mu`, keeping watches live).
;; Returns `(values admitted? hibernated-ticket-ids)`.
(def (server-credit-admit-req! (st : server-state) (req : gen-req)
                               auto-hibernate?: (auto-hib? : :boolean := #t))
  (using (r req :- gen-req)
    (let ((cs (%get-credit-state st)))
      (using (c cs :- %server-credit-state)
        (with-completion-fifo-gate c.admit-mu
          (if (concurrent-table-ref c.req-leases-ct r.id #f)
            (values #t '())
            ;; runtime invariant: Fail closed before debiting 4D stock or hibernating parked
            ;; continuations when ResidencyWaveGuard breaker is OPEN / critical!
            (let-values (((adm? plvl madm?) (slice-residency-state)))
              (if (not (slice-residency-credit-admissible? adm? plvl madm?))
                (begin
                  (atomic-fxbox-fetch-add! *credit-pressure-denials* 1 (memory-order relaxed))
                  (.call (default-slice-residency-governor) record-credit-deny!)
                  (lease-stat-slot-deferred-add! c.stat-slab 1)
                  (values #f '()))
                (let* ((need (server-req-credit-need st req))
                       (prio (fx+ 10 (fxmax 0 r.priority-boost))))
                  (let-values (((ls hibs)
                                (credit-lease-acquire!
                                  c.ledger +LOCAL-CREDIT-NODE+ r.id need
                                  priority: prio hibernatable?: #f auto-hibernate?: auto-hib?)))
                    (if ls
                      (begin
                        (concurrent-table-update! c.req-leases-ct r.id (lambda (_f _o) ls))
                        (lease-stat-slot-admitted-add! c.stat-slab 1)
                        (when (pair? hibs)
                          (lease-stat-slot-hibernated-add! c.stat-slab (length hibs)))
                        (values #t hibs))
                      (begin
                        (lease-stat-slot-deferred-add! c.stat-slab 1)
                        (values #f '())))))))))))))

;; Idempotent single-release CAS invoked on every `finish-req!` exit path.
(def (server-credit-release-req! (st : server-state) (req-id : :string)) => :boolean
  (let ((raw (eq-ct-ref %server-credit-ct st)))
    (if (not (%server-credit-state? raw))
      #f
      (using (c (:- raw %server-credit-state) :- %server-credit-state)
        (let ((ls (with-completion-fifo-gate c.admit-mu
                    (let ((cur (concurrent-table-ref c.req-leases-ct req-id #f)))
                      (when (credit-lease? cur)
                        (concurrent-table-delete! c.req-leases-ct req-id))
                      cur))))
          (if (not (credit-lease? ls))
            #f
            (let ((ok? (credit-lease-release! c.ledger (:- ls credit-lease))))
              (when ok? (lease-stat-slot-released-add! c.stat-slab 1))
              ok?)))))))

;; Bind a parked `WARM-PINNED` continuation (in `continuation-registry`) to a hibernatable
;; 4D `Stock` lease so scheduler admission can offload it to `COLD-HIBERNATED` under pressure.
;; Deduplicated under `c.admit-mu` so concurrent registration for the same `cont-id`
;; never overwrites and leaks an active 4D `credit-lease`.
(def (server-credit-register-parked! (st : server-state) (req-id : :string) need
                                     priority: (priority : :fixnum := 1)
                                     cont-id: (cont-id : :fixnum := -1)
                                     reg: (reg :? continuation-registry := #f)
                                     descriptor: (desc #f))
  (let ((cs (%get-credit-state st)))
    (using (c cs :- %server-credit-state)
      (with-completion-fifo-gate c.admit-mu
        (let ((existing (and (fx>= cont-id 0)
                             (concurrent-table-ref c.parked-leases-ct cont-id #f))))
          (if (credit-lease? existing)
            existing
            (let-values (((ls _h)
                          (credit-lease-acquire!
                            c.ledger +LOCAL-CREDIT-NODE+ req-id (alist->stock-4d need)
                            priority: priority hibernatable?: #t auto-hibernate?: #f
                            cont-id: cont-id reg: reg descriptor: desc)))
              (when (and ls (fx>= cont-id 0))
                (concurrent-table-update! c.parked-leases-ct cont-id (lambda (_f _o) ls)))
              ls)))))))

(def (server-credit-release-parked! (st : server-state) (cont-id : :fixnum)) => :boolean
  (let ((raw (eq-ct-ref %server-credit-ct st)))
    (if (not (%server-credit-state? raw))
      #f
      (using (c (:- raw %server-credit-state) :- %server-credit-state)
        (let ((ls (with-completion-fifo-gate c.admit-mu
                    (let ((cur (concurrent-table-ref c.parked-leases-ct cont-id #f)))
                      (when (credit-lease? cur)
                        (concurrent-table-delete! c.parked-leases-ct cont-id))
                      cur))))
          (if (not (credit-lease? ls))
            #f
            (credit-lease-release! c.ledger (:- ls credit-lease))))))))

(def (server-credit-rehydrate-parked! (st : server-state) (cont-id : :fixnum) (new-epoch : :fixnum))
  => :boolean
  (let ((raw (eq-ct-ref %server-credit-ct st)))
    (if (not (%server-credit-state? raw))
      #f
      (using (c (:- raw %server-credit-state) :- %server-credit-state)
        (let ((ls (concurrent-table-ref c.parked-leases-ct cont-id #f)))
          (if (not (credit-lease? ls))
            #f
            (let ((ok? (credit-lease-rehydrate! c.ledger (:- ls credit-lease) new-epoch)))
              (when ok? (lease-stat-slot-rehydrated-add! c.stat-slab 1))
              ok?)))))))

(def (server-credit-conserved? (st : server-state)) => :boolean
  (let ((raw (eq-ct-ref %server-credit-ct st)))
    (if (not (%server-credit-state? raw))
      #t
      (credit-ledger-all-conserved? (%server-credit-state-ledger (:- raw %server-credit-state))))))

(def (%al-get al k (defv 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defv)))

(def (%stock-al->hash al)
  (hash ("host_mb" (%al-get al 'host-mb 0))
        ("device_mb" (%al-get al 'device-mb 0))
        ("batch_slots" (%al-get al 'batch-slots 0))
        ("kv_pages" (%al-get al 'kv-pages 0))))

;; JSON-ready hash-table for `GET /metrics` (`credit_stock`).
(def (server-credit-metrics (st : server-state))
  (let ((cs (%get-credit-state st)))
    (using (c cs :- %server-credit-state)
      (let ((ns (or (credit-ledger-node-stats c.ledger +LOCAL-CREDIT-NODE+) '())))
        (hash ("enabled" #t)
              ("native_concurrent_table" +CREDIT-STOCK-CONCURRENT-TABLE+)
              ("conserved" (and (%al-get ns 'conserved #t) #t))
              ("admitted" (lease-stat-slot-admitted c.stat-slab))
              ("deferred" (lease-stat-slot-deferred c.stat-slab))
              ("pressure_denials" (atomic-fxbox-ref *credit-pressure-denials* (memory-order acquire)))
              ("released" (lease-stat-slot-released c.stat-slab))
              ("hibernations" (%al-get ns 'hibernations 0))
              ("rehydrations" (%al-get ns 'rehydrations 0))
              ("warm_hibernatable" (%al-get ns 'warm-hibernatable 0))
              ("double_releases_blocked" (%al-get ns 'double-releases-blocked 0))
              ("freed_device_mb" (%al-get ns 'freed-device-mb 0))
              ("freed_kv_pages" (%al-get ns 'freed-kv-pages 0))
              ("total" (%stock-al->hash (%al-get ns 'total '())))
              ("free" (%stock-al->hash (%al-get ns 'free '())))
              ("leased" (%stock-al->hash (%al-get ns 'leased '()))))))))

;; JSON-ready hash-table for `GET /metrics` (`actor_ingress`: LFQueue two-queue merger).
(def (server-actor-ingress-metrics (st : server-state))
  (let ((al (server-ingress-stats st))
        (h (make-hash-table)))
    (hash-put! h "enabled" (pair? al))
    (for-each
      (lambda (kv)
        (when (pair? kv)
          (let ((k (if (symbol? (car kv)) (symbol->string (car kv)) (car kv)))
                (v (cdr kv)))
            (hash-put! h k (if (symbol? v) (symbol->string v) v)))))
      al)
    h))

;; Compiled 128B `still-telemetry-sink` for steady-state scheduler direct path
;; telemetry (`T_sync` per GPU wave, replacing 13 loose global atomic boxes).
(def %sched-fp-tags
  '(q-mutex-skipped q-mutex-taken sweeps-skipped sweeps-run
    shadow-ingress-drained cold-dfa-ws-waves host-step-us-total
    host-step-count decode-host-us-total decode-host-step-count
    plain-decode-fast-waves dag-sync-skipped tuner-ticks-skipped))

(def (%make-sched-fp-sink)
  (make-still-telemetry-sink 16 %sched-fp-tags))

(def %sched-fp-sink-box (make-atomic-box (%make-sched-fp-sink)))
(def %slot-q-skipped    0)
(def %slot-q-taken      1)
(def %slot-sweep-skip   2)
(def %slot-sweep-run    3)
(def %slot-shadow-drain 4)
(def %slot-cold-dfa-ws  5)
(def %slot-host-us      6)
(def %slot-host-steps   7)
(def %slot-dec-us       8)
(def %slot-dec-steps    9)
(def %slot-plain-fast   10)
(def %slot-dag-skip     11)
(def %slot-tuner-skip   12)

(def (%sched-fp-sink)
  (atomic-box-ref %sched-fp-sink-box (memory-order acquire)))

(def (%sched-fp-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot (%sched-fp-sink) slot)))
    (fxmax 0 sum)))

(def (scheduler-steady-lane-record-mutex! (skipped? : :boolean)) => :void
  (telemetry-sink-record-slot! (%sched-fp-sink)
                               (if skipped? %slot-q-skipped %slot-q-taken) 1)
  (void))

(def (scheduler-steady-lane-record-sweep! (skipped? : :boolean)) => :void
  (telemetry-sink-record-slot! (%sched-fp-sink)
                               (if skipped? %slot-sweep-skip %slot-sweep-run) 1)
  (void))

(def (scheduler-steady-lane-record-shadow-drain! (n : :fixnum)) => :void
  (when (fx> n 0)
    (telemetry-sink-record-slot! (%sched-fp-sink) %slot-shadow-drain n))
  (void))

(def (scheduler-steady-lane-record-cold-dfa-ws!) => :void
  (telemetry-sink-record-slot! (%sched-fp-sink) %slot-cold-dfa-ws 1)
  (void))

(def (scheduler-steady-lane-record-host-us! (us : :fixnum)) => :void
  (let ((sk (%sched-fp-sink)))
    (telemetry-sink-record-slot! sk %slot-host-us (fxmax 0 us))
    (telemetry-sink-record-slot! sk %slot-host-steps 1))
  (void))

(def (scheduler-steady-lane-record-decode-host-us! (us : :fixnum)) => :void
  (let ((sk (%sched-fp-sink)))
    (telemetry-sink-record-slot! sk %slot-dec-us (fxmax 0 us))
    (telemetry-sink-record-slot! sk %slot-dec-steps 1))
  (void))

(def (scheduler-steady-lane-record-plain-fast!) => :void
  (telemetry-sink-record-slot! (%sched-fp-sink) %slot-plain-fast 1)
  (void))

(def (scheduler-steady-lane-record-dag-skip!) => :void
  (telemetry-sink-record-slot! (%sched-fp-sink) %slot-dag-skip 1)
  (void))

(def (scheduler-steady-lane-record-tuner-skip!) => :void
  (telemetry-sink-record-slot! (%sched-fp-sink) %slot-tuner-skip 1)
  (void))

(def (scheduler-steady-lane-reset!) => :void
  (atomic-box-set! %sched-fp-sink-box (%make-sched-fp-sink) (memory-order release))
  (void))

(def (scheduler-steady-lane-metrics)
  (let* ((us  (%sched-fp-sum %slot-host-us))
         (st  (%sched-fp-sum %slot-host-steps))
         (dus (%sched-fp-sum %slot-dec-us))
         (dst (%sched-fp-sum %slot-dec-steps))
         (avg  (if (fx> st 0) (/ (exact->inexact us) (exact->inexact st)) 0.0))
         (davg (if (fx> dst 0) (/ (exact->inexact dus) (exact->inexact dst)) 0.0)))
    (hash ("q_mutex_skipped" (%sched-fp-sum %slot-q-skipped))
          ("q_mutex_taken" (%sched-fp-sum %slot-q-taken))
          ("sweeps_skipped" (%sched-fp-sum %slot-sweep-skip))
          ("sweeps_run" (%sched-fp-sum %slot-sweep-run))
          ("shadow_ingress_drained" (%sched-fp-sum %slot-shadow-drain))
          ("cold_dfa_ws_waves" (%sched-fp-sum %slot-cold-dfa-ws))
          ("plain_decode_fast_waves" (%sched-fp-sum %slot-plain-fast))
          ("dag_sync_skipped" (%sched-fp-sum %slot-dag-skip))
          ("tuner_ticks_skipped" (%sched-fp-sum %slot-tuner-skip))
          ("host_step_us_total" us)
          ("host_step_count" st)
          ("avg_host_step_us" avg)
          ("decode_host_us_total" dus)
          ("decode_host_step_count" dst)
          ("avg_decode_host_step_us" davg))))

;; `Std.Telemetry` collectors for Scheduler Credit (`lease-stat-slot`) & direct path (`still-telemetry-sink`).
(.def (SchedulerCreditTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'scheduler-credit-telemetry-collector
  implementation-name: 'still-lease-slab-scheduler-credit-collector
  collector-name: 'scheduler-credit
  metric-prefix: "kontinuum_scheduler_credit_"
  credit-stat-slab: #f)

(.defmethod (telemetry-collect (c (prototype SchedulerCreditTelemetryCollector.)))
  (qualifier policy-append)
  (let ((slab (and (.slot? c 'credit-stat-slab) (.ref c 'credit-stat-slab))))
    (if (lease-stat-slot? slab)
      (map (lambda (kv)
             (let ((v (cdr kv)))
               (make-metric-entry (car kv) 1 v v v)))
           (list (cons 'scheduler-credit-admitted   (lease-stat-slot-admitted slab))
                 (cons 'scheduler-credit-deferred   (lease-stat-slot-deferred slab))
                 (cons 'scheduler-credit-released   (lease-stat-slot-released slab))
                 (cons 'scheduler-credit-hibernated (lease-stat-slot-hibernated slab))
                 (cons 'scheduler-credit-rehydrated (lease-stat-slot-rehydrated slab))))
      '())))

(def (server-credit-telemetry-collector (st : server-state))
  (let ((cs (%get-credit-state st)))
    (.mix (.o credit-stat-slab: (%server-credit-state-stat-slab cs))
          SchedulerCreditTelemetryCollector.)))

(.def (SchedulerSteadyLaneTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'scheduler-steady-lane-telemetry-collector
  implementation-name: 'still-slab-scheduler-steady-lane-collector
  collector-name: 'scheduler-steady-lane
  metric-prefix: "kontinuum_scheduler_steady_lane_")

(.defmethod (telemetry-collect (_c (prototype SchedulerSteadyLaneTelemetryCollector.)))
  (qualifier policy-append)
  (let ((sk (%sched-fp-sink)))
    (if (still-telemetry-sink? sk)
      (telemetry-sink-snapshot sk)
      '())))

;; ============================================================================
;; next-generation 120Hz Global FrameQuantumBank (`+epistemic-governor`)
;; Attached to `%server-credit-state` sidecar (preserves `make-server-state` ABI).
;; Serialized under `c.vsync-mu` (`with-completion-fifo-gate`).
;; ============================================================================

(def (server-vsync-frame-bank (st : server-state)) => frame-quantum-bank
  (%server-credit-state-frame-bank (%get-credit-state st)))

(def (server-vsync-admit-fg! (st : server-state) (requested-us : :fixnum)) => :fixnum
  (let ((cs (%get-credit-state st)))
    (using (c cs :- %server-credit-state)
      (with-completion-fifo-gate c.vsync-mu
        (frame-bank-admit-fg! c.frame-bank requested-us)))))

(def (server-vsync-admit-bg! (st : server-state)
                             (requested-us : :fixnum)
                             (fg-waiting : :fixnum)
                             (host-pressure : :fixnum)) => :fixnum
  (let ((cs (%get-credit-state st)))
    (using (c cs :- %server-credit-state)
      (:- (with-completion-fifo-gate c.vsync-mu
            (let-values (((adm? plvl madm?) (slice-residency-state)))
              (let ((eff-p (fxmax (fxmax 0 host-pressure) plvl))
                    (fg-w  (fxmax 0 fg-waiting)))
                (frame-quantum-bank-fg-waiting-set! c.frame-bank fg-w)
                (frame-quantum-bank-host-pressure-set! c.frame-bank eff-p)
                ;; runtime invariant: Deny background VSync quantum whenever live breaker is OPEN,
                ;; MemoryGovernor denied, live pressure >= 2, or foreground waiters exist.
                (if (not (slice-residency-bg-vsync-admissible? adm? eff-p madm? fg-w))
                  (begin
                    (atomic-fxbox-fetch-add! *vsync-bg-pressure-denials* 1 (memory-order relaxed))
                    (.call (default-slice-residency-governor) record-bg-vsync-deny!)
                    0)
                  (frame-bank-admit-bg! c.frame-bank requested-us)))))
          :fixnum))))

(def (server-vsync-reset-frame! (st : server-state)
                                (fg-waiting 0)
                                (host-pressure 0)) => :void
  (let ((cs (%get-credit-state st)))
    (using (c cs :- %server-credit-state)
      (with-completion-fifo-gate c.vsync-mu
        (frame-bank-reset-tick! c.frame-bank fg-waiting host-pressure))))
  (void))

(def (server-vsync-metrics (st : server-state))
  (let ((cs (%get-credit-state st)))
    (using (c cs :- %server-credit-state)
      (with-completion-fifo-gate c.vsync-mu
        (let* ((fb c.frame-bank)
               (fg (frame-quantum-bank-fg-used-us fb))
               (bg (frame-quantum-bank-bg-used-us fb))
               (hd (frame-bank-ui-headroom-us fb)))
          (hash ("frame_budget_us" +vsync-frame-us+)
                ("frame_epoch" (frame-quantum-bank-frame-epoch fb))
                ("fg_used_us" fg)
                ("bg_used_us" bg)
                ("remaining_us" (frame-bank-remaining-us fb))
                ("ui_headroom_us" hd)
                ("fg_deferred" (frame-quantum-bank-fg-deferred fb))
                ("bg_denials" (frame-quantum-bank-bg-denied-cnt fb))
                ("bg_pressure_denials" (atomic-fxbox-ref *vsync-bg-pressure-denials* (memory-order acquire)))
                ("invariants_ok" (and (fx<= (fx+ fg bg) +vsync-frame-bank-cap-us+)
                                      (fx>= hd (fx+ +vsync-ui-reserve-us+ +vsync-slc-guard-us+))))))))))

(defstruct %scheduler-credit-adapter () final: #t)

(defmethod {default-capacity %scheduler-credit-adapter}
  (lambda (_self st) (server-credit-default-capacity st)))
(defmethod {ensure-ledger! %scheduler-credit-adapter}
  (lambda (_self st) (server-credit-ensure! st)))
(defmethod {conserved? %scheduler-credit-adapter}
  (lambda (_self st) (server-credit-conserved? st)))
(defmethod {credit-metrics %scheduler-credit-adapter}
  (lambda (_self st) (server-credit-metrics st)))
(defmethod {actor-ingress-metrics %scheduler-credit-adapter}
  (lambda (_self st) (server-actor-ingress-metrics st)))
(defmethod {steady-lane-reset! %scheduler-credit-adapter}
  (lambda (_self) (scheduler-steady-lane-reset!)))
(defmethod {steady-lane-metrics %scheduler-credit-adapter}
  (lambda (_self) (scheduler-steady-lane-metrics)))
(defmethod {record-plain-fast! %scheduler-credit-adapter}
  (lambda (_self) (scheduler-steady-lane-record-plain-fast!)))
(defmethod {record-dag-skip! %scheduler-credit-adapter}
  (lambda (_self) (scheduler-steady-lane-record-dag-skip!)))
(defmethod {record-tuner-skip! %scheduler-credit-adapter}
  (lambda (_self) (scheduler-steady-lane-record-tuner-skip!)))
(defmethod {vsync-metrics %scheduler-credit-adapter}
  (lambda (_self st) (server-vsync-metrics st)))

(def (make-scheduler-credit-iface)
  (SchedulerCreditIface (make-%scheduler-credit-adapter)))
