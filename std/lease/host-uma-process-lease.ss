;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/host-uma-process-lease
;;;
;;; Machine-Wide Cross-Process Unified Memory & WindowServer Anti-Swap Admission
;;; Guard (`HostUmaCrossProcessGuard.`).
;;;
;;; Formally verified in:
;;;   - `CrossProcessUmaWindowServerGuardSafety.lean`
;;;     (`UM-1a..1e`, `[RED-NEG-UM-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsCrossProcessUmaWindowServerGuardSpec.lean`
;;;     (`42/42`, `95/95` Lean, `97` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly Tier-1 `std/` (`STD_IMPORTS_HIGHER=0`): uses ONLY sanctioned
;;; Tier-1 ports (`HostStorageCap.` POSIX `flock` + atomic file rename,
;;; `HostProcessCap.` PID liveness `kill(pid, 0)`, `HostThreadCap.` zero-CPU
;;; `host-thread-receive`, `HostOsProbePortCap.` live kernel telemetry, and
;;; `HostEndpointsAndPathsCap.`). ZERO raw OS calls, ZERO `thread-sleep!`,
;;; ZERO hardcoded `/tmp` paths, ZERO raw `box`/mutex!

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard clos-dispatch-guard-coherent?)
        (only-in :tao3k/kontinuum/std/algorithms/serve-startup-budget-policy
                 uma-zero-ghost-wait-should-reject-now?)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
        "host-os-probe.ss"
        "host-uma-weight-profile.ss"
        "host-uma-process-lease-ledger.ss")

(export
  (import: :tao3k/kontinuum/std/lease/host-uma-weight-profile)
  +host-uma-default-primary-threshold-mib+
  +host-uma-default-wait-timeout-s+
  +host-uma-default-poll-interval-s+
  +host-uma-default-os-reserve-pct+
  +host-uma-default-os-reserve-floor-mib+
  (struct-out host-uma-process-reservation)
  (struct-out host-uma-fifo-waiter)
  (struct-out host-uma-admission-verdict)
  (struct-out host-uma-lease-handle)
  HostUmaCrossProcessGuard.
  host-uma-windowserver-reserve-mib
  host-uma-windowserver-reserve-mib$clos-generic
  host-uma-windowserver-reserve-mib-guarded
  host-uma-effective-cap-mib
  host-uma-effective-cap-mib$clos-generic
  host-uma-effective-cap-mib-guarded
  host-uma-classify-admission
  host-uma-classify-admission$clos-generic
  host-uma-classify-admission-guarded
  host-uma-classify-admission-with-profile
  host-uma-classify-admission-with-profile$clos-generic
  host-uma-classify-admission-with-profile-guarded
  host-uma-classify-admission-with-elastic-profile
  host-uma-bg-reload-pressure-safe?
  host-uma-estimate-session-profile
  host-uma-estimate-session-mib
  host-uma-lease-dir
  host-uma-pid-stat-zombie?
  host-uma-procfs-stat-zombie?
  host-uma-pid-alive?
  host-uma-acquire-model-lease!
  host-uma-release-model-lease!
  with-acquired-model-uma-lease
  host-uma-inspect-live-ledger
  host-uma-lease-fault-count
  reset-host-uma-lease-fault-count!
  host-uma-cross-process-slot-dependencies)

(def +host-uma-default-primary-threshold-mib+ 4096)  ;; >= 4 GiB weights -> 'primary
(def +host-uma-default-wait-timeout-s+       300.0)  ;; 5 min bounded multi-agent FIFO wait
(def +host-uma-default-poll-interval-s+        0.25) ;; 250 ms OS-parked zero-CPU poll
(def +host-uma-default-os-reserve-pct+          35)  ;; >= 35% WindowServer + OS floor
(def +host-uma-default-os-reserve-floor-mib+  4096)

;; ============================================================================
;; 1. Declarative Value Records (Fault Counters & Seq live in `-ledger.ss`)
;; ============================================================================

(defstruct host-uma-process-reservation
  ((lease-id    : :string)
   (pid         : :fixnum)
   (role        : :symbol)   ;; 'primary | 'aux
   (model-mib   : :fixnum)
   (kv-mib      : :fixnum)
   (total-mib   : :fixnum)
   (tag         : :string)
   (acquired-s  : :integer))
  transparent: #t final: #t)

(defstruct host-uma-fifo-waiter
  ((ticket-id   : :string)
   (pid         : :fixnum)
   (role        : :symbol)
   (total-mib   : :fixnum)
   (tag         : :string)
   (enqueued-s  : :integer))
  transparent: #t final: #t)

(defstruct host-uma-admission-verdict
  ((action              : :symbol)   ;; 'admit-now | 'queue-fifo-wait | 'reject-static | 'reject-timeout
   (reason              : :symbol)
   (projected-used-mib  : :fixnum)
   (effective-cap-mib   : :fixnum)
   (os-reserve-mib      : :fixnum)
   (active-reserved-mib : :fixnum)
   (active-primaries    : :fixnum)
   (wait-queue-depth    : :fixnum))
  transparent: #t final: #t)

(defstruct host-uma-lease-handle
  ((lease-id     : :string)
   (lease-dir    : :string)
   (pid          : :fixnum)
   (role         : :symbol)
   (total-mib    : :fixnum)
   (waited-ms    : :flonum)
   (released-box : :t))   ;; atomic-box: 'held | 'released
  transparent: #t final: #t)

;; ============================================================================
;; 2. Pure POO Prototype & CLOS-MOP Admission Algebra (`UM-1a..1e`)
;; ============================================================================

(.def HostUmaCrossProcessGuard.
  policy-id:                 'host-uma-cross-process-windowserver-guard
  min-os-reserve-pct:        +host-uma-default-os-reserve-pct+
  min-os-reserve-floor-mib:  +host-uma-default-os-reserve-floor-mib+
  discrete-os-reserve-pct:   15
  primary-threshold-mib:     +host-uma-default-primary-threshold-mib+
  max-active-primaries:      1
  default-wait-timeout-s:    +host-uma-default-wait-timeout-s+
  poll-interval-s:           +host-uma-default-poll-interval-s+
  forbid-admit-on-swapout?:  #t
  forbid-bg-reload-on-warn?: #t)

(.defgeneric host-uma-windowserver-reserve-mib (policy total-ram-mib unified?))
(.defgeneric host-uma-effective-cap-mib (policy telemetry))
(.defgeneric host-uma-classify-admission
  (policy telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s))
(.defgeneric host-uma-classify-admission-with-profile
  (policy telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s))

(def (%host-uma-windowserver-reserve-mib-core p total-ram-mib unified?) => :fixnum
  (let ((ram (fxmax 0 total-ram-mib)))
    (if unified?
      (let* ((pct (fxquotient (fx* ram (.@ p min-os-reserve-pct)) 100))
             (flr (.@ p min-os-reserve-floor-mib)))
        (if (fx>= ram 12288) (fxmax pct flr) pct))
      (fxquotient (fx* ram (.@ p discrete-os-reserve-pct)) 100))))

(def (%host-uma-effective-cap-mib-core p telemetry) => :fixnum
  (using (t telemetry :- host-memory-telemetry)
    (let* ((res   (host-uma-windowserver-reserve-mib-guarded p t.total-ram-mib t.unified-memory?))
           (flcap (fxmax 0 (fx- t.total-ram-mib res))))
      (if (fx> t.gpu-working-set-cap-mib 0)
        (fxmin flcap t.gpu-working-set-cap-mib)
        flcap))))

(def (%host-uma-classify-admission-core
       p telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s)
  (let* ((rm (if (fixnum? req-mib) (:- req-mib :fixnum) 0))
         (wp (make-host-uma-weight-profile rm 0 rm rm rm #f #f #f 0 0 "")))
    (host-uma-classify-admission-with-profile-guarded
      p telemetry alive-leases role wp at-fifo-head? remaining-wait-s)))

;; Profile-aware admission enforcing ALL FOUR orthogonal inequalities:
;;   (A) Cross-process committed pool cap (`aliveReserved + committedPool <= cap`)
;;       + Single-Primary cross-process mutex (`activePrimaries == 0`) — ZERO weakening!
;;   (B) Live active working-set headroom (`activeWorkingSet + margin <= effectiveAvail`)
;;   (C) Zero-swap dirty KV/scratch cushion (`kvScratch + margin <= zeroSwapAvail`)
;;   (D) Kernel pressure / active swap circuit breaker (`pressure < 2`, `swapout == 0`, `pageout == 0`).
(def (%host-uma-classify-admission-with-profile-core
       p telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s)
  (using ((t telemetry :- host-memory-telemetry)
          (wp weight-profile :- host-uma-weight-profile))
    (let* ((res-mib   (host-uma-windowserver-reserve-mib-guarded p t.total-ram-mib t.unified-memory?))
           (cap-mib   (host-uma-effective-cap-mib-guarded p telemetry))
           (margin    (let ((pct (fxquotient (fx* (fxmax 0 t.total-ram-mib) 5) 100)))
                        (if (fx>= t.total-ram-mib 12288) (fxmin 2048 (fxmax 512 pct)) pct)))
           (al-res    (let lp ((xs alive-leases) (acc 0))
                        (if (null? xs) acc
                          (lp (cdr xs) (fx+ acc (host-uma-process-reservation-total-mib
                                                  (:- (car xs) host-uma-process-reservation)))))))
           (al-prim   (let lp ((xs alive-leases) (acc 0))
                        (if (null? xs) acc
                          (lp (cdr xs)
                              (fx+ acc (if (eq? (host-uma-process-reservation-role
                                                  (:- (car xs) host-uma-process-reservation))
                                                'primary) 1 0))))))
           (comm-mib  (if (and wp.verified-sparse-moe? (fx> wp.committed-pool-mib cap-mib))
                        wp.active-working-set-mib
                        wp.committed-pool-mib))
           (pool-proj (fx+ al-res comm-mib))
           (live-need (fx+ wp.active-working-set-mib margin))
           (kv-need   (fx+ wp.kv-scratch-mib margin))
           (swap-bad? (and (.@ p forbid-admit-on-swapout?)
                           (or (fx> t.swapout-pages-per-s 0)
                               (fx> t.pageout-pages-per-s 0))))
           (pres-bad? (fx>= t.kernel-pressure-level 2))
           (prim-blk? (and (eq? role 'primary) (fx>= al-prim (.@ p max-active-primaries))))
           (pool-blk? (fx> pool-proj cap-mib))
           (live-blk? (fx> live-need t.effective-avail-mib))
           (kv-blk?   (fx> kv-need t.zero-swap-avail-mib))
           (can-wait? (fl> (exact->inexact remaining-wait-s) 0.0)))
      (cond
        ((or (fx<= comm-mib 0) (fx<= t.total-ram-mib 0))
         (make-host-uma-admission-verdict
           'reject-static 'reject-invalid-request-or-ram pool-proj cap-mib res-mib al-res al-prim 0))
        ((fx> comm-mib cap-mib)
         (make-host-uma-admission-verdict
           'reject-static 'reject-model-exceeds-host-uma-cap pool-proj cap-mib res-mib al-res al-prim 0))
        ((and at-fifo-head? (not pres-bad?) (not swap-bad?) (not prim-blk?)
              (not pool-blk?) (not live-blk?) (not kv-blk?))
         (make-host-uma-admission-verdict
           'admit-now 'admit-within-windowserver-floor pool-proj cap-mib res-mib al-res al-prim 0))
        (else
         (let* ((rsn (cond
                       (pres-bad?           'kernel-pressure-critical)
                       (swap-bad?           'active-host-swapout-detected)
                       (prim-blk?           'cross-process-primary-slot-occupied)
                       (pool-blk?           'windowserver-uma-budget-contended)
                       (live-blk?           'live-host-avail-below-anti-swap-margin)
                       (kv-blk?             'dirty-kv-exceeds-zero-swap-cushion)
                       ((not at-fifo-head?) 'awaiting-fifo-queue-turn)
                       (else                'transient-uma-contention)))
                (no-peer-headroom?
                  (uma-zero-ghost-wait-should-reject-now?
                    at-fifo-head? pres-bad? swap-bad? al-res al-prim live-blk? kv-blk?)))
           (make-host-uma-admission-verdict
             (if (and can-wait? (not no-peer-headroom?)) 'queue-fifo-wait 'reject-timeout)
             rsn pool-proj cap-mib res-mib al-res al-prim 0)))))))

(.defmethod (host-uma-windowserver-reserve-mib
              (p (prototype HostUmaCrossProcessGuard.))
              total-ram-mib unified?)
  (%host-uma-windowserver-reserve-mib-core p total-ram-mib unified?))

(.defmethod (host-uma-effective-cap-mib
              (p (prototype HostUmaCrossProcessGuard.))
              telemetry)
  (%host-uma-effective-cap-mib-core p telemetry))

(.defmethod (host-uma-classify-admission
              (p (prototype HostUmaCrossProcessGuard.))
              telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s)
  (%host-uma-classify-admission-core
    p telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s))

(.defmethod (host-uma-classify-admission-with-profile
              (p (prototype HostUmaCrossProcessGuard.))
              telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s)
  (%host-uma-classify-admission-with-profile-core
    p telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s))

(def %host-uma-ws-reserve-guard
  (make-clos-revision-guard host-uma-windowserver-reserve-mib$clos-generic))
(def %host-uma-eff-cap-guard
  (make-clos-revision-guard host-uma-effective-cap-mib$clos-generic))
(def %host-uma-classify-admit-guard
  (make-clos-revision-guard host-uma-classify-admission$clos-generic))
(def %host-uma-classify-profile-guard
  (make-clos-revision-guard host-uma-classify-admission-with-profile$clos-generic))

(def (host-uma-windowserver-reserve-mib-guarded p total-ram-mib unified?)
  (if (and (object? p) (clos-dispatch-guard-coherent? %host-uma-ws-reserve-guard))
    (%host-uma-windowserver-reserve-mib-core p total-ram-mib unified?)
    (host-uma-windowserver-reserve-mib p total-ram-mib unified?)))

(def (host-uma-effective-cap-mib-guarded p telemetry)
  (if (and (object? p)
           (clos-dispatch-guard-coherent? %host-uma-eff-cap-guard)
           (clos-dispatch-guard-coherent? %host-uma-ws-reserve-guard))
    (%host-uma-effective-cap-mib-core p telemetry)
    (host-uma-effective-cap-mib p telemetry)))

(def (host-uma-classify-admission-guarded
       p telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s)
  (if (and (object? p)
           (clos-dispatch-guard-coherent? %host-uma-classify-admit-guard)
           (clos-dispatch-guard-coherent? %host-uma-classify-profile-guard)
           (clos-dispatch-guard-coherent? %host-uma-eff-cap-guard)
           (clos-dispatch-guard-coherent? %host-uma-ws-reserve-guard))
    (%host-uma-classify-admission-core
      p telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s)
    (host-uma-classify-admission
      p telemetry alive-leases role req-mib at-fifo-head? remaining-wait-s)))

(def (host-uma-classify-admission-with-profile-guarded
       p telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s)
  (if (and (object? p)
           (clos-dispatch-guard-coherent? %host-uma-classify-profile-guard)
           (clos-dispatch-guard-coherent? %host-uma-eff-cap-guard)
           (clos-dispatch-guard-coherent? %host-uma-ws-reserve-guard))
    (%host-uma-classify-admission-with-profile-core
      p telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s)
    (host-uma-classify-admission-with-profile
      p telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s)))

;; Scale-invariant elastic admission for `PreWiredExpertSlabDriver` Sparse-MoE
;; sessions (`pre-wired-elastic? = #t`): schedules `inram-full` / `elastic-warm` /
;; `elastic-compact` / `elastic-min` strictly against `remaining-cap = max(0, cap-mib - al-res)`
;; and live headroom so co-resident peers never trigger false contention stalls.
;; Returns `(values verdict regime eff-reserved-mib)`.
(def (host-uma-classify-admission-with-elastic-profile
       policy telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s
       (pre-wired-elastic? : :boolean := #t))
  (using ((t telemetry :- host-memory-telemetry)
          (wp weight-profile :- host-uma-weight-profile))
    (if (not (and pre-wired-elastic? wp.verified-sparse-moe?))
      (let* ((v   (host-uma-classify-admission-with-profile-guarded
                    policy telemetry alive-leases role weight-profile at-fifo-head? remaining-wait-s))
             (cap (host-uma-effective-cap-mib-guarded policy telemetry))
             (rm  (if (and wp.verified-sparse-moe? (fx> wp.committed-pool-mib cap))
                    wp.active-working-set-mib
                    wp.committed-pool-mib)))
        (values v 'standard rm))
      (let* ((res-mib (host-uma-windowserver-reserve-mib-guarded policy t.total-ram-mib t.unified-memory?))
             (cap-mib (host-uma-effective-cap-mib-guarded policy telemetry))
             (margin  (let ((pct (fxquotient (fx* (fxmax 0 t.total-ram-mib) 5) 100)))
                        (if (fx>= t.total-ram-mib 12288) (fxmin 2048 (fxmax 512 pct)) pct)))
             (al-res  (let lp ((xs alive-leases) (acc 0))
                        (if (null? xs) acc
                          (lp (cdr xs) (fx+ acc (host-uma-process-reservation-total-mib
                                                  (:- (car xs) host-uma-process-reservation)))))))
             (al-prim (let lp ((xs alive-leases) (acc 0))
                        (if (null? xs) acc
                          (lp (cdr xs)
                              (fx+ acc (if (eq? (host-uma-process-reservation-role
                                                  (:- (car xs) host-uma-process-reservation))
                                                'primary) 1 0))))))
             (rem-cap (fxmax 0 (fx- cap-mib al-res))))
        (let-values (((regime _burst eff-ws)
                      (host-uma-select-elastic-residency
                        wp rem-cap t.effective-avail-mib margin
                        t.kernel-pressure-level t.swapout-pages-per-s)))
          (let* ((pool-proj (fx+ al-res eff-ws))
                 (live-need (fx+ eff-ws margin))
                 (kv-need   (fx+ wp.kv-scratch-mib margin))
                 (swap-bad? (and (.@ policy forbid-admit-on-swapout?)
                                 (or (fx> t.swapout-pages-per-s 0)
                                     (fx> t.pageout-pages-per-s 0))))
                 (pres-bad? (fx>= t.kernel-pressure-level 2))
                 (prim-blk? (and (eq? role 'primary) (fx>= al-prim (.@ policy max-active-primaries))))
                 (pool-blk? (fx> pool-proj cap-mib))
                 (live-blk? (or (and (eq? regime 'reject-insufficient) (not pool-blk?))
                                (fx> live-need t.effective-avail-mib)))
                 (kv-blk?   (fx> kv-need t.zero-swap-avail-mib))
                 (can-wait? (fl> (exact->inexact remaining-wait-s) 0.0)))
            (cond
              ((or (fx<= eff-ws 0) (fx<= t.total-ram-mib 0))
               (values (make-host-uma-admission-verdict
                         'reject-static 'reject-invalid-request-or-ram pool-proj cap-mib res-mib al-res al-prim 0)
                       regime eff-ws))
              ((fx> eff-ws cap-mib)
               (values (make-host-uma-admission-verdict
                         'reject-static 'reject-model-exceeds-host-uma-cap pool-proj cap-mib res-mib al-res al-prim 0)
                       regime eff-ws))
              ((and at-fifo-head? (not pres-bad?) (not swap-bad?) (not prim-blk?)
                    (not pool-blk?) (not live-blk?) (not kv-blk?))
               (values (make-host-uma-admission-verdict
                         'admit-now 'admit-within-windowserver-floor pool-proj cap-mib res-mib al-res al-prim 0)
                       regime eff-ws))
              (else
               (let* ((rsn (cond
                             (pres-bad?           'kernel-pressure-critical)
                             (swap-bad?           'active-host-swapout-detected)
                             (prim-blk?           'cross-process-primary-slot-occupied)
                             (pool-blk?           'windowserver-uma-budget-contended)
                             (live-blk?           'live-host-avail-below-anti-swap-margin)
                             (kv-blk?             'dirty-kv-exceeds-zero-swap-cushion)
                             ((not at-fifo-head?) 'awaiting-fifo-queue-turn)
                             (else                'transient-uma-contention)))
                      (no-peer-headroom?
                        (uma-zero-ghost-wait-should-reject-now?
                          at-fifo-head? pres-bad? swap-bad? al-res al-prim live-blk? kv-blk?)))
                 (values (make-host-uma-admission-verdict
                           (if (and can-wait? (not no-peer-headroom?)) 'queue-fifo-wait 'reject-timeout)
                           rsn pool-proj cap-mib res-mib al-res al-prim 0)
                         regime eff-ws))))))))))

;; Live pressure gate for background Host-RAM cold reloads!
(def (host-uma-bg-reload-pressure-safe?
       telemetry: (tel-opt : :t := #f)
       policy:    (policy  : :t := HostUmaCrossProcessGuard.)) => :boolean
  (let* ((t   (if (host-memory-telemetry? tel-opt)
                (:- tel-opt host-memory-telemetry)
                (host-os-detailed-memory-telemetry)))
         (res (host-uma-windowserver-reserve-mib-guarded
                policy
                (host-memory-telemetry-total-ram-mib t)
                (host-memory-telemetry-unified-memory? t)))
         (trip (fxquotient res 2)))
    (and (fx> (host-memory-telemetry-total-ram-mib t) 0)
         (or (not (.@ policy forbid-bg-reload-on-warn?))
             (fx= (host-memory-telemetry-kernel-pressure-level t) 0))
         (fx= (host-memory-telemetry-swapout-pages-per-s t) 0)
         (fx= (host-memory-telemetry-pageout-pages-per-s t) 0)
         (fx>= (host-memory-telemetry-effective-avail-mib t) trip))))

;; ============================================================================
;; 3. Ledger Record Adapters (Codec, PID Liveness & `flock` live in `-ledger.ss`)
;; ============================================================================

(def (%active->fields (r-raw : :t))
  (using (r r-raw :- host-uma-process-reservation)
    (values r.lease-id r.pid r.role r.model-mib r.kv-mib r.total-mib r.tag r.acquired-s)))

(def (%waiter->fields (w-raw : :t))
  (using (w w-raw :- host-uma-fifo-waiter)
    (values w.ticket-id w.pid w.role w.total-mib w.tag w.enqueued-s)))

(def (%reap-dead-entries (acts : :list) (waits : :list) (self-pid : :fixnum) (probe-fn : :t))
  (%reap-uma-dead-entries acts waits self-pid probe-fn
    host-uma-process-reservation-pid host-uma-fifo-waiter-pid))

(def (%read-ledger-locked (ledger-path : :string))
  (%read-uma-ledger-locked ledger-path make-host-uma-process-reservation make-host-uma-fifo-waiter))

(def (%write-ledger-locked! (ledger-path : :string) (pid : :fixnum) (acts : :list) (waits : :list)) => :void
  (%write-uma-ledger-locked! ledger-path pid acts waits %active->fields %waiter->fields))

;; ============================================================================
;; 4. Public Model Session Estimation, Bounded FIFO Acquire, Release & Inspection
;; ============================================================================

;; Probe verified GGUF read-only `mmap` weight & KV/scratch residency profile (`UM-2a`).
;; Default `per-expert-sliced-gpu?: #f` (fail-closed for packed-3D `MTLBuffer` wiring!).
(def (host-uma-estimate-session-profile
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       read-only-mmap?:        (mmap?   : :boolean := #t)
       per-expert-sliced-gpu?: (sliced? : :boolean := #f)
       policy:                 (policy  : :t       := HostUmaCrossProcessGuard.)
       estimator:              (est     : :t       := HostUmaWeightResidencyEstimator.))
  (let* ((dense-kv-mib (fxmax 256 (fx+ (fxquotient (fxmax 512 max-seq-len) 8) 128)))
         (prof0  (host-uma-probe-gguf-weight-profile
                   gguf-path dense-kv-mib
                   read-only-mmap?: mmap?
                   per-expert-sliced-gpu?: sliced?
                   estimator: est))
         ;; Hybrid SWA/GDN sparse-MoE architectures keep fixed-window/recurrent layers O(1)
         ;; in sequence length; scale KV projection at ~32 KiB/tok (+384 MiB base) so 32K..128K
         ;; physical KV rings admit cleanly without false dense-KV UMA rejection.
         (prof   (if (host-uma-weight-profile-verified-sparse-moe? prof0)
                   (let ((hyb-kv-mib (fxmax 256 (fx+ (fxquotient (fxmax 512 max-seq-len) 32) 384))))
                     (if (fx< hyb-kv-mib dense-kv-mib)
                       (host-uma-probe-gguf-weight-profile
                         gguf-path hyb-kv-mib
                         read-only-mmap?: mmap?
                         per-expert-sliced-gpu?: sliced?
                         estimator: est)
                       prof0))
                   prof0))
         (role   (if (fx>= (host-uma-weight-profile-file-mib prof)
                           (.@ policy primary-threshold-mib))
                   'primary 'aux)))
    (values role prof)))

;; Estimate model weights + KV/scratch MiB cleanly from GGUF file size + `max-seq-len`.
(def (host-uma-estimate-session-mib
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       policy: (policy : :t := HostUmaCrossProcessGuard.))
  (let-values (((role prof)
                (host-uma-estimate-session-profile gguf-path max-seq-len read-only-mmap?: #f policy: policy)))
    (values role
            (host-uma-weight-profile-file-mib prof)
            (host-uma-weight-profile-kv-scratch-mib prof)
            (host-uma-weight-profile-committed-pool-mib prof))))

(def (%resolve-wait-timeout-s (explicit-opt : :t) (policy : :t)) => :flonum
  (cond
    ((number? explicit-opt) (flmax 0.0 (exact->inexact explicit-opt)))
    (else
     (let ((ev (host-env-get "KONTINUUM_UMA_WAIT_TIMEOUT_S" #f)))
       (if (and (string? ev) (fx> (string-length (:- ev :string)) 0))
         (let ((n (string->number (:- ev :string))))
           (if (number? n) (flmax 0.0 (exact->inexact n))
               (exact->inexact (.@ policy default-wait-timeout-s))))
         (exact->inexact (.@ policy default-wait-timeout-s)))))))

(def (%fifo-head-for-role? (waiters : :list) (ticket-id : :string) (role : :symbol)) => :boolean
  (cond
    ((null? waiters) #t)
    ((eq? role 'primary)
     (let lp ((r waiters))
       (cond
         ((null? r) #t)
         ((string=? (host-uma-fifo-waiter-ticket-id (:- (car r) host-uma-fifo-waiter)) ticket-id) #t)
         ((eq? (host-uma-fifo-waiter-role (:- (car r) host-uma-fifo-waiter)) 'primary) #f)
         (else (lp (cdr r))))))
    (else #t)))

(def (%remove-waiter-by-id (waiters : :list) (tid : :string)) => :list
  (let lp ((r waiters) (acc '()))
    (if (null? r) (reverse acc)
      (let ((w (:- (car r) host-uma-fifo-waiter)))
        (lp (cdr r) (if (string=? (host-uma-fifo-waiter-ticket-id w) tid) acc (cons w acc)))))))

(def (%has-waiter-id? (waiters : :list) (tid : :string)) => :boolean
  (let lp ((r waiters))
    (and (pair? r)
         (or (string=? (host-uma-fifo-waiter-ticket-id (:- (car r) host-uma-fifo-waiter)) tid)
             (lp (cdr r))))))

;; Acquire a machine-wide cross-process UMA lease with TWO-PHASE semantics:
;;   - Static impossibility (`req-mib > effective-cap-mib`) -> IMMEDIATE fail-closed!
;;   - Transient contention (peer holding primary/budget or transient swap) ->
;;     zero-GPU-memory bounded FIFO queue wait (`wait-timeout-s`, default 300s;
;;     `0.0` = instant non-blocking fail-closed)!
(def (host-uma-acquire-model-lease!
       (gguf-path : :string)
       (max-seq-len : :fixnum := 2048)
       lease-dir:       (dir-opt : :t := #f)
       wait-timeout-s:  (wait-opt : :t := #f)
       poll-interval-s: (poll-opt : :t := #f)
       role-override:   (role-ov : :t := #f)
       total-mib-override: (tot-ov : :t := #f)
       telemetry-fn:    (tel-fn : :t := #f)
       pid-alive-fn:    (alive-fn : :t := #f)
       peer-scan-fn:    (peer-fn : :t := #f)
       per-expert-sliced-gpu?: (sliced? : :boolean := #f)
       pre-wired-elastic?:     (elastic? : :boolean := #f)
       policy:          (policy : :t := HostUmaCrossProcessGuard.))
  => host-uma-lease-handle
  (let-values (((est-role est-prof)
                (host-uma-estimate-session-profile
                  gguf-path max-seq-len
                  read-only-mmap?: #t
                  per-expert-sliced-gpu?: sliced?
                  policy: policy)))
    (let* ((role      (if (symbol? role-ov) role-ov est-role))
           (wprof     (if (fixnum? tot-ov)
                        (host-uma-compute-weight-profile
                          HostUmaWeightResidencyEstimator. (:- tot-ov :fixnum) 0 #f #f 0 0 "")
                        est-prof))
           (total-mib (host-uma-weight-profile-committed-pool-mib wprof))
           (model-mib (host-uma-weight-profile-file-mib wprof))
           (kv-mib    (host-uma-weight-profile-kv-scratch-mib wprof))
           (dir       (if (string? dir-opt) (:- dir-opt :string) (host-uma-lease-dir)))
           (lpath     (string-append dir "/uma-ledger.dat"))
           (pid       (host-process-current-pid))
           (lid       (string-append "uma-" (number->string pid) "-" (number->string (%next-lease-seq!))))
           (wait-s    (%resolve-wait-timeout-s wait-opt policy))
           (poll-s    (if (number? poll-opt) (flmax 0.005 (exact->inexact poll-opt))
                          (exact->inexact (.@ policy poll-interval-s))))
           (t-start   (host-clock-now-s))
           (deadline  (fl+ t-start wait-s))
           (tag       (%clean-tag gguf-path)))
      (let poll-loop ()
        (let* ((now-s (host-clock-now-s))
               (rem-s (flmax 0.0 (fl- deadline now-s)))
               (tel   (if (procedure? tel-fn) (tel-fn) (host-os-detailed-memory-telemetry)))
               (outcome
                 (%with-uma-flock dir
                   (lambda ()
                     (let-values (((raw-a raw-w) (%read-ledger-locked lpath)))
                       (let-values (((acts waits) (%reap-dead-entries raw-a raw-w pid alive-fn)))
                         (let* ((waits1 (if (and (fl> rem-s 0.0) (not (%has-waiter-id? waits lid)))
                                          (append waits
                                                  (list (make-host-uma-fifo-waiter
                                                          lid pid role total-mib tag
                                                          (inexact->exact (floor now-s)))))
                                          waits))
                                (head?  (%fifo-head-for-role? waits1 lid role))
                                ;; System-level memory accounting comes strictly from kernel telemetry
                                ;; (`host-os-detailed-memory-telemetry`) + shared `flock` ledger (`acts`);
                                ;; zero `ps` argv string scraping or hardcoded model/tool filters.
                                (extra  (if (procedure? peer-fn)
                                          (peer-fn pid (append (map host-uma-process-reservation-pid acts)
                                                               (map host-uma-fifo-waiter-pid waits1)))
                                          '()))
                                (all-a  (if (null? extra) acts (append acts extra))))
                           (let-values (((verd _regime eff-res-m)
                                         (host-uma-classify-admission-with-elastic-profile
                                           policy tel all-a role wprof head? rem-s elastic?)))
                             (let ((act (host-uma-admission-verdict-action verd)))
                               (cond
                                 ((eq? act 'admit-now)
                                  (let* ((waits2 (%remove-waiter-by-id waits1 lid))
                                         (entry  (make-host-uma-process-reservation
                                                   lid pid role model-mib kv-mib eff-res-m tag
                                                   (inexact->exact (floor now-s))))
                                         (acts2  (append acts (list entry))))
                                    (%write-ledger-locked! lpath pid acts2 waits2)
                                    (cons 'admitted
                                          (make-host-uma-lease-handle
                                            lid dir pid role eff-res-m
                                            (fl* 1000.0 (flmax 0.0 (fl- (host-clock-now-s) t-start)))
                                            (make-atomic-box 'held)))))
                                 ((eq? act 'queue-fifo-wait)
                                  (%write-ledger-locked! lpath pid acts waits1)
                                  (cons 'wait verd))
                                 (else
                                  (%write-ledger-locked! lpath pid acts (%remove-waiter-by-id waits1 lid))
                                  (cons 'reject verd))))))))))))
          (cond
            ((eq? (car outcome) 'admitted)
             (:- (cdr outcome) host-uma-lease-handle))
            ((eq? (car outcome) 'wait)
             ;; Zero-GPU-memory, zero-CPU OS park until next FIFO poll tick!
             (host-thread-receive (flmin poll-s (flmax 0.005 (fl- deadline (host-clock-now-s)))) 'uma-fifo-tick)
             (poll-loop))
            (else
             (let ((v (:- (cdr outcome) host-uma-admission-verdict)))
               (error "host-uma-acquire-model-lease!: fail-closed WindowServer UMA guard rejected admission"
                      (host-uma-admission-verdict-reason v) role total-mib
                      'active-ws-mib: (host-uma-weight-profile-active-working-set-mib wprof)
                      'sparse-moe?: (host-uma-weight-profile-verified-sparse-moe? wprof)
                      'projected-mib: (host-uma-admission-verdict-projected-used-mib v)
                      'cap-mib: (host-uma-admission-verdict-effective-cap-mib v)
                      'os-reserve-mib: (host-uma-admission-verdict-os-reserve-mib v)
                      'active-reserved-mib: (host-uma-admission-verdict-active-reserved-mib v)
                      'active-primaries: (host-uma-admission-verdict-active-primaries v))))))))))

;; Idempotent, lock-free-once RAII lease release (call AFTER `gpu-prog-close!`!).
(def (host-uma-release-model-lease!
       hdl
       pid-alive-fn: (alive-fn : :t := #f)) => :boolean
  (if (not (host-uma-lease-handle? hdl))
    #f
    (let ((h (:- hdl host-uma-lease-handle)))
      (if (not (eq? (atomic-box-compare-and-swap!
                      (host-uma-lease-handle-released-box h)
                      'held 'released (memory-order acquire-release))
                    'held))
        #f
        (let* ((dir   (host-uma-lease-handle-lease-dir h))
               (lpath (string-append dir "/uma-ledger.dat"))
               (lid   (host-uma-lease-handle-lease-id h))
               (pid   (host-process-current-pid)))
          (%with-uma-flock dir
            (lambda ()
              (let-values (((raw-a raw-w) (%read-ledger-locked lpath)))
                (let-values (((acts waits) (%reap-dead-entries raw-a raw-w pid alive-fn)))
                  (let ((acts2 (let lp ((r acts) (acc '()))
                                 (if (null? r) (reverse acc)
                                   (let ((e (:- (car r) host-uma-process-reservation)))
                                     (lp (cdr r)
                                         (if (string=? (host-uma-process-reservation-lease-id e) lid)
                                           acc (cons e acc))))))))
                    (%write-ledger-locked! lpath pid acts2 (%remove-waiter-by-id waits lid))
                    #t))))))))))

;; Unwind-safe RAII helper for `open-model-session` (acquires BEFORE mmap/Metal!).
(def (with-acquired-model-uma-lease (gguf-path : :string) (max-seq-len : :fixnum) body-fn
       per-expert-sliced-gpu?: (sliced? : :boolean := #f) pre-wired-elastic?: (elastic? : :boolean := #f))
  (let ((hdl (host-uma-acquire-model-lease! gguf-path max-seq-len per-expert-sliced-gpu?: sliced? pre-wired-elastic?: elastic?)))
    (with-catch (lambda (e) (host-uma-release-model-lease! hdl) (raise e)) (lambda () (body-fn hdl)))))

(def (host-uma-inspect-live-ledger lease-dir: (dir-opt : :t := #f) pid-alive-fn: (alive-fn : :t := #f))
  (let* ((dir (if (string? dir-opt) (:- dir-opt :string) (host-uma-lease-dir)))
         (lpath (string-append dir "/uma-ledger.dat")) (pid (host-process-current-pid)))
    (%with-uma-flock dir
      (lambda ()
        (let-values (((raw-a raw-w) (%read-ledger-locked lpath)))
          (%reap-dead-entries raw-a raw-w pid alive-fn))))))

(def (host-uma-cross-process-slot-dependencies (policy : :t := HostUmaCrossProcessGuard.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id) (.@ policy min-os-reserve-pct) (.@ policy min-os-reserve-floor-mib)
                          (.@ policy primary-threshold-mib) (.@ policy max-active-primaries) (.@ policy default-wait-timeout-s)
                          (.@ policy forbid-admit-on-swapout?) (.@ policy forbid-bg-reload-on-warn?))))))
    deps))
