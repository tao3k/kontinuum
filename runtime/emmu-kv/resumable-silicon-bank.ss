;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Runtime Feature:
;;;   Pressure-Resumable Resident Dual-Substrate Silicon Bank
;;;   (`runtime/emmu-kv/resumable-silicon-bank.ss`, open-cardinality semantic naming).
;;;
;;; Pure-Scheme planner (`runtime/emmu-kv/silicon-bank-planner.ss`, ADR-0159)
;;; paired ONLY with the `darwin-mach-vm` native sidecar (`c-kont-probe-uma-headroom`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/silicon-bank-planner
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/silicon-bank-governor/interface Feature)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s) (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export +rsb-cap-dual-resident-bank+ +rsb-cap-pressure-evict+
        +rsb-cap-pressure-autopark+ +rsb-cap-firewall-resume+
        +rsb-cap-closed-loop-exec+ +rsb-cap-all+
        +rsb-max-slots+ +rsb-default-max-slots+
        +rsb-max-parked-waves+ +rsb-default-max-parked+
        +rsb-default-ttl-ms+ +rsb-max-ttl-ms+
        +rsb-min-avail-floor-mib+ +rsb-max-tenant-domain+
        rsb-continuous-floor-mib rsb-continuous-max-slots
        DualSiliconSlot DualSiliconSlot?
        DualSiliconLease DualSiliconLease?
        DualSiliconLease-slot-id DualSiliconLease-gen
        DualSiliconLease-tenant-domain DualSiliconLease-ring-handle
        DualSiliconLease-head-handle DualSiliconLease-cache-hit?
        DualSiliconBank DualSiliconBank?
        ResumableWaveCheckpoint ResumableWaveCheckpoint?
        ResumableWaveCheckpoint-checkpoint-id ResumableWaveCheckpoint-owner-tenant
        ResumableWaveCheckpoint-created-ms ResumableWaveCheckpoint-ttl-ms
        ResumableWaveCheckpoint-state ResumableWaveCheckpoint-pinned-leases
        ResumableWaveCheckpoint-payload
        ResumableWaveRegistry ResumableWaveRegistry?
        resumable-silicon-bank-caps emmu-has-resumable-silicon-bank?
        rsb-valid-tenant-domain? rsb-bank-conservation-ok?
        plan-pressure-eviction plan-wave-lifecycle plan-resume-decision
        make-dual-silicon-bank dual-silicon-bank-acquire! dual-silicon-bank-release!
        dual-silicon-bank-evict-under-pressure! dual-silicon-bank-drain!
        dual-silicon-bank-telemetry
        make-resumable-wave-registry park-pressure-wave!
        resumable-wave-registry-try-resume! reap-expired-checkpoints!
        resumable-wave-registry-telemetry
        execute-resident-resumable-wave! resume-parked-silicon-wave! resumable-silicon-bank-fault-count reset-resumable-silicon-bank-fault-count!)
(def *resumable-silicon-bank-fault-count* (make-atomic-fxbox 0)) (def (resumable-silicon-bank-fault-count) => :fixnum (atomic-fxbox-ref *resumable-silicon-bank-fault-count* (memory-order acquire)))
(def (reset-resumable-silicon-bank-fault-count!) => :void (atomic-fxbox-set! *resumable-silicon-bank-fault-count* 0 (memory-order release)) (void)) (def (%resumable-silicon-bank-record-fault! _e) (atomic-fxbox-fetch-add! *resumable-silicon-bank-fault-count* 1 (memory-order relaxed)) (void))
(def +rsb-cap-dual-resident-bank+ 1)
(def +rsb-cap-pressure-evict+     2)
(def +rsb-cap-pressure-autopark+  4)
(def +rsb-cap-firewall-resume+    8)
(def +rsb-cap-closed-loop-exec+   16)
(def +rsb-cap-all+                31)
(def +rsb-max-slots+              +silicon-bank-max-slots-ceiling+)
(def +rsb-default-max-slots+      8)
(def +rsb-max-parked-waves+       256)
(def +rsb-default-max-parked+     64)
(def +rsb-default-ttl-ms+         60000)
(def +rsb-max-ttl-ms+             600000)
(def +rsb-min-avail-floor-mib+    (silicon-bank-floor-mib 16384))
(def +rsb-max-tenant-domain+      4294967295)
(def (rsb-continuous-floor-mib (host-mib : :fixnum)) => :fixnum
  (silicon-bank-floor-mib host-mib))

(def (rsb-continuous-max-slots (host-mib : :fixnum)) => :fixnum
  (silicon-bank-max-slots host-mib))

(defstruct DualSiliconSlot
  (slot-id state gen tenant-domain
   n-layers n-experts hidden-dim sffn shffn max-logical top-k
   vocab-size max-reqs max-cands
   ring-handle head-handle last-used-ms use-count)
  final: #t)

(defstruct DualSiliconLease
  (slot-id gen tenant-domain
   n-layers n-experts hidden-dim sffn shffn max-logical top-k
   vocab-size max-reqs max-cands
   ring-handle head-handle cache-hit? released-box)
  final: #t)

(defstruct DualSiliconBank
  (mu max-slots slots open-pair-fn close-pair-fn clock-fn
   opened closed hits misses evictions pressure-evictions
   reject-tenant reject-capacity open-errors draining?
   atomic-metrics)
  final: #t)

(defstruct ResumableWaveCheckpoint
  (checkpoint-id owner-tenant created-ms ttl-ms state pinned-leases payload)
  final: #t)

(defstruct ResumableWaveRegistry
  (mu max-parked next-seq checkpoints
   parked-total resumed-total expired-total
   rejected-tenant rejected-capacity rejected-state)
  final: #t)

(def (%now-ms) (inexact->exact (floor (* (host-clock-now-s) 1000.0))))
(def (%mono-ms) (* (host-clock-now-s) 1000.0))

(def (%with-mutex mu thunk)
  (with-completion-fifo-gate mu (thunk)))

(def (%probe-uma-headroom ov-uma? ov-avail ov-press)
  (if ov-uma?
    (values (max 0 ov-avail) (max 0 ov-press) #t)
    (let ((uma (make-u32vector 4 0)))
      (if (= (host-probe-uma-headroom! uma) 0)
        (values (u32vector-ref uma 0) (u32vector-ref uma 2) #t)
        (values 0 2 #f)))))

(def (resumable-silicon-bank-caps) +rsb-cap-all+)
(def (emmu-has-resumable-silicon-bank?)
  (> (bitwise-and (resumable-silicon-bank-caps) +rsb-cap-dual-resident-bank+) 0))

(def (rsb-valid-tenant-domain? tenant)
  (and (integer? tenant) (exact? tenant) (>= tenant 1) (<= tenant +rsb-max-tenant-domain+)))

(def (rsb-bank-conservation-ok? active opening idle empty max-slots opened closed)
  (and (integer? max-slots) (exact? max-slots)
       (>= max-slots 1) (<= max-slots +rsb-max-slots+)
       (>= active 0) (>= opening 0) (>= idle 0) (>= empty 0) (>= opened 0) (>= closed 0)
       (= (+ active opening idle empty) max-slots)
       (= opened (+ active idle closed))))

(def (%wave-action-code->sym c)
  (cond ((= c 0) 'exec-accel) ((= c 1) 'exec-quarantine) ((= c 2) 'park-pressure)
        ((= c 3) 'reject-tenant) (else 'reject-capacity)))

(def (%resume-decision-code->sym c)
  (cond ((= c 0) 'resume-exec-accel) ((= c 1) 'resume-exec-quarantine)
        ((= c 2) 'stay-parked-pressure) ((= c 3) 'reject-tenant)
        ((= c 4) 'reject-state) (else 'reject-expired)))

(def (%residency-code->sym c)
  (cond ((= c 0) 'steady-full) ((= c 1) 'migrate-cold) ((= c 2) 'steady-tiered)
        ((= c 3) 'restore-full) (else 'suspend-host)))

(def (%qos-code->sym c)
  (cond ((= c 0) 'efficiency-bg) ((= c 1) 'utility-paced) (else 'interactive-p)))

;;; =========================================================================
;;; 1. Pure-Scheme Zero-Marshaling Policy Planners (ADR-0159)
;;; =========================================================================

(def (plan-pressure-eviction os-pressure live-avail-mib min-avail-floor-mib
                             tier-trigger-avail-mib idle-slots)
  (let* ((eff-floor (max min-avail-floor-mib +rsb-min-avail-floor-mib+))
         (idle (max 0 idle-slots)))
    (cond
     ((or (>= os-pressure 2) (< live-avail-mib eff-floor))
      `((pressure-regime . 2) (force-drain-idle? . #t) (evict-target-count . ,idle)))
     ((or (= os-pressure 1) (< live-avail-mib tier-trigger-avail-mib))
      `((pressure-regime . 1) (force-drain-idle? . #f)
        (evict-target-count . ,(if (= idle 0) 0 (quotient (+ idle 1) 2)))))
     (else
      '((pressure-regime . 0) (force-drain-idle? . #f) (evict-target-count . 0))))))

(def (plan-wave-lifecycle tenant
                          audit-exact?: (audit-exact? #f) firewall-quarantined?: (fw-q? #f)
                          override-uma?: (ov-uma? #f) override-avail-mib: (ov-avail 16384)
                          override-pressure-level: (ov-press 0) min-avail-floor-mib: (min-floor 4096)
                          tier-trigger-avail-mib: (tier-trig 10240) cold-tier-active?: (cold-act? #f)
                          auto-tier-requested?: (auto-tier? #f) n-experts: (n-exp 64)
                          n-hot-pinned: (n-hot 16) min-hot-floor: (min-hot 4)
                          vpt-bank-count: (vpt-banks 2) idle-slots: (idle-slots 0)
                          parked-count: (parked-cnt 0) max-parked: (max-parked +rsb-default-max-parked+)
                          cpu-prep-us: (cpu-us 200) gpu-wave-us: (gpu-us 3000)
                          reserve-p-cores?: (res-p? #t))
  (let-values (((live-avail live-press probe-ok?)
                (%probe-uma-headroom ov-uma? ov-avail ov-press)))
    (let-values (((w-act res-act eff-audit? pinned evict-idle admit-accel? qos-tier)
                  (rsb-plan-wave-lifecycle-pure
                    (if (and (integer? tenant) (>= tenant 0)) tenant 0)
                    (if audit-exact? #t #f) (if fw-q? #t #f)
                    live-press live-avail
                    (max +rsb-min-avail-floor-mib+ min-floor) (max 0 tier-trig)
                    (if cold-act? #t #f) (if auto-tier? #t #f)
                    (max 0 n-exp) (max 0 n-hot) (max 0 min-hot) (max 0 vpt-banks)
                    (max 0 idle-slots) (max 0 parked-cnt) (max 0 max-parked)
                    (max 0 cpu-us) (max 0 gpu-us) (if res-p? #t #f))))
      `((wave-action . ,(%wave-action-code->sym w-act))
        (residency-action . ,(%residency-code->sym res-act))
        (effective-audit-exact? . ,eff-audit?)
        (pinned-leases-required . ,pinned)
        (evict-idle-target . ,evict-idle)
        (admit-accel-wave? . ,admit-accel?)
        (tdp-qos-tier . ,(%qos-code->sym qos-tier))
        (live-avail-mib . ,live-avail)
        (live-pressure-level . ,live-press)
        (live-probe-ok? . ,probe-ok?)))))

(def (plan-resume-decision caller-tenant owner-tenant is-parked? created-ms now-ms ttl-ms
                           audit-exact?: (audit-exact? #f) live-firewall-quarantined?: (fw-q? #f)
                           override-uma?: (ov-uma? #f) override-avail-mib: (ov-avail 16384)
                           override-pressure-level: (ov-press 0) min-avail-floor-mib: (min-floor 4096)
                           tier-trigger-avail-mib: (tier-trig 10240) cold-tier-active?: (cold-act? #f)
                           auto-tier-requested?: (auto-tier? #f) n-experts: (n-exp 64)
                           n-hot-pinned: (n-hot 16) min-hot-floor: (min-hot 4)
                           vpt-bank-count: (vpt-banks 2) idle-slots: (idle-slots 0))
  (let-values (((live-avail live-press probe-ok?)
                (%probe-uma-headroom ov-uma? ov-avail ov-press)))
    (let-values (((r-dec res-act eff-audit? force-full? allow-esc? pinned evict-idle)
                  (rsb-plan-resume-decision-pure
                    (if (and (integer? caller-tenant) (>= caller-tenant 0)) caller-tenant 0)
                    (if (and (integer? owner-tenant) (>= owner-tenant 0)) owner-tenant 0)
                    (if is-parked? #t #f)
                    (max 0 created-ms) (max 0 now-ms) (max 0 ttl-ms)
                    (if audit-exact? #t #f) (if fw-q? #t #f)
                    live-press live-avail
                    (max +rsb-min-avail-floor-mib+ min-floor) (max 0 tier-trig)
                    (if cold-act? #t #f) (if auto-tier? #t #f)
                    (max 0 n-exp) (max 0 n-hot) (max 0 min-hot) (max 0 vpt-banks)
                    (max 0 idle-slots))))
      `((resume-decision . ,(%resume-decision-code->sym r-dec))
        (residency-action . ,(%residency-code->sym res-act))
        (effective-audit-exact? . ,eff-audit?)
        (force-full-restore? . ,force-full?)
        (allow-escape-compaction? . ,allow-esc?)
        (pinned-leases-required . ,pinned)
        (evict-idle-target . ,evict-idle)
        (live-avail-mib . ,live-avail)
        (live-pressure-level . ,live-press)
        (live-probe-ok? . ,probe-ok?)))))

;;; =========================================================================
;;; 2. Bounded Exclusive-Lease Resident Dual-Substrate Silicon Bank
;;; =========================================================================

(def (%default-open-pair n-layers n-experts hdim sffn shffn max-log top-k
                         vocab-size max-reqs max-cands)
  (let ((rh (czw-open n-layers n-experts hdim sffn shffn
                             max-log top-k 2 2048 256)))
    (if (not (and (integer? rh) (> rh 0)))
        (values 0 0)
        (let ((hh (e2e-head-open vocab-size hdim max-reqs max-cands)))
          (if (not (and (integer? hh) (> hh 0)))
              (begin (with-catch %resumable-silicon-bank-record-fault! (lambda () (czw-close! rh))) (values 0 0))
              (values rh hh))))))

(def (%default-close-pair rh hh)
  (when (and (integer? hh) (> hh 0)) (with-catch %resumable-silicon-bank-record-fault! (lambda () (e2e-head-close! hh))))
  (when (and (integer? rh) (> rh 0)) (with-catch %resumable-silicon-bank-record-fault! (lambda () (czw-close! rh)))))

(def (%reset-dual-slot! (s : DualSiliconSlot))
  (set! s.state 'empty) (set! s.tenant-domain 0) (set! s.n-layers 0) (set! s.n-experts 0)
  (set! s.hidden-dim 0) (set! s.sffn 0) (set! s.shffn 0) (set! s.max-logical 0)
  (set! s.top-k 0) (set! s.vocab-size 0) (set! s.max-reqs 0) (set! s.max-cands 0)
  (set! s.ring-handle 0) (set! s.head-handle 0) (set! s.last-used-ms 0) (set! s.use-count 0))

(def (%slot-covers? (s : DualSiliconSlot) tenant n-layers n-experts hdim sffn shffn
                    req-log top-k vocab-size req-n req-cands)
  (and (eq? s.state 'idle) (= s.tenant-domain tenant)
       (= s.n-layers n-layers) (= s.n-experts n-experts) (= s.hidden-dim hdim)
       (= s.sffn sffn) (= s.shffn shffn) (= s.top-k top-k) (= s.vocab-size vocab-size)
       (>= s.max-logical req-log) (>= s.max-reqs req-n) (>= s.max-cands req-cands)))

(def (make-dual-silicon-bank max-slots: (max-slots +rsb-default-max-slots+)
                             open-pair-fn: (open-fn #f)
                             close-pair-fn: (close-fn #f)
                             clock-fn: (clock-fn #f))
  (unless (and (integer? max-slots) (exact? max-slots) (>= max-slots 1) (<= max-slots +rsb-max-slots+))
    (error "make-dual-silicon-bank: max-slots out of bounds" max-slots))
  (let ((vec (make-vector max-slots #f)))
    (let lp ((i 0))
      (when (fx< i max-slots)
        (vector-set! vec i (make-DualSiliconSlot i 'empty 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))
        (lp (fx+ i 1))))
    (make-DualSiliconBank
      (make-completion-fifo-gate 'dual-silicon-bank) max-slots vec
      (or open-fn %default-open-pair) (or close-fn %default-close-pair) (or clock-fn %now-ms)
      0 0 0 0 0 0 0 0 0 #f
      (create-silicon-bank-atomic-metrics))))

(def (%count-dual-slots (slots : :vector))
  (let ((n (vector-length slots)))
    (let lp ((i 0) (act 0) (opn 0) (idl 0) (emp 0))
      (if (fx>= i n) (values act opn idl emp)
          (let ((st (DualSiliconSlot-state (vector-ref slots i))))
            (cond ((eq? st 'active)  (lp (fx+ i 1) (fx+ act 1) opn idl emp))
                  ((eq? st 'opening) (lp (fx+ i 1) act (fx+ opn 1) idl emp))
                  ((eq? st 'idle)    (lp (fx+ i 1) act opn (fx+ idl 1) emp))
                  (else              (lp (fx+ i 1) act opn idl (fx+ emp 1)))))))))

(def (%find-lru-idle-idx (slots : :vector))
  (let ((n (vector-length slots)))
    (let lp ((i 0) (best #f) (best-ts #f))
      (if (fx>= i n) best
          (let ((s (vector-ref slots i)))
            (if (eq? (DualSiliconSlot-state s) 'idle)
                (let ((ts (DualSiliconSlot-last-used-ms s)))
                  (if (or (not best) (< ts best-ts)) (lp (fx+ i 1) i ts) (lp (fx+ i 1) best best-ts)))
                (lp (fx+ i 1) best best-ts)))))))

(def (dual-silicon-bank-acquire! (bk : DualSiliconBank)
                                 tenant n-layers n-experts hdim sffn shffn
                                 req-logical top-k vocab-size req-n-reqs req-cands)
  (cond
   ((not (rsb-valid-tenant-domain? tenant))
    ;; REQ-DELC-71: Lock-free atomic increment for stateless tenant rejections (ZERO bk.mu acquisition!).
    (sbm-inc-reject-tenant! bk.atomic-metrics)
    (values #f 403 "forbidden-invalid-tenant-domain"))
   ((or (< n-layers 1) (< n-experts 2) (< hdim 256) (not (= (modulo hdim 256) 0))
        (< req-logical 1) (< top-k 1) (< vocab-size 1) (< req-n-reqs 1) (< req-cands 1))
    (values #f 400 "invalid-dual-silicon-geometry"))
   (else
    (let* ((now ((DualSiliconBank-clock-fn bk)))
           (decision
            (%with-mutex bk.mu
              (lambda ()
                (if bk.draining?
                    (begin (set! bk.reject-capacity (fx+ bk.reject-capacity 1))
                           (list 'reject 503 "silicon-bank-draining"))
                    (let* ((n (vector-length bk.slots))
                           (hit-idx (let lp ((i 0))
                                      (cond ((fx>= i n) #f)
                                            ((%slot-covers? (vector-ref bk.slots i)
                                                            tenant n-layers n-experts hdim sffn shffn
                                                            req-logical top-k vocab-size req-n-reqs req-cands) i)
                                            (else (lp (fx+ i 1)))))))
                      (if hit-idx
                          (let* ((s (vector-ref bk.slots hit-idx))
                                 (g (fx+ (DualSiliconSlot-gen s) 1)))
                            (DualSiliconSlot-state-set! s 'active)
                            (DualSiliconSlot-gen-set! s g)
                            (DualSiliconSlot-last-used-ms-set! s now)
                            (DualSiliconSlot-use-count-set! s (fx+ (DualSiliconSlot-use-count s) 1))
                            (set! bk.hits (fx+ bk.hits 1))
                            (list 'hit
                                  (make-DualSiliconLease
                                    hit-idx g tenant n-layers n-experts hdim sffn shffn
                                    (DualSiliconSlot-max-logical s) top-k vocab-size
                                    (DualSiliconSlot-max-reqs s) (DualSiliconSlot-max-cands s)
                                    (DualSiliconSlot-ring-handle s) (DualSiliconSlot-head-handle s)
                                    #t (make-atomic-fxbox 0))))
                          (let ((emp-idx (let lp ((i 0))
                                           (cond ((fx>= i n) #f)
                                                 ((eq? (DualSiliconSlot-state (vector-ref bk.slots i)) 'empty) i)
                                                 (else (lp (fx+ i 1)))))))
                            (if emp-idx
                                (let* ((s (vector-ref bk.slots emp-idx))
                                       (g (fx+ (DualSiliconSlot-gen s) 1)))
                                  (DualSiliconSlot-state-set! s 'opening)
                                  (DualSiliconSlot-gen-set! s g)
                                  (list 'open emp-idx g 0 0))
                                (let ((lru-idx (%find-lru-idle-idx bk.slots)))
                                  (if lru-idx
                                      (let* ((s (vector-ref bk.slots lru-idx))
                                             (old-r (DualSiliconSlot-ring-handle s))
                                             (old-h (DualSiliconSlot-head-handle s))
                                             (g (fx+ (DualSiliconSlot-gen s) 1)))
                                        (%reset-dual-slot! s)
                                        (DualSiliconSlot-state-set! s 'opening)
                                        (DualSiliconSlot-gen-set! s g)
                                        (set! bk.closed (fx+ bk.closed 1))
                                        (set! bk.evictions (fx+ bk.evictions 1))
                                        (list 'open lru-idx g old-r old-h))
                                      (begin
                                        (set! bk.reject-capacity (fx+ bk.reject-capacity 1))
                                        (list 'reject 503 "silicon-bank-all-slots-active")))))))))))))
      (case (car decision)
        ((reject) (values #f (cadr decision) (caddr decision)))
        ((hit)    (values #t 200 (cadr decision)))
        ((open)
         (let ((sid (list-ref decision 1)) (gen (list-ref decision 2))
               (old-r (list-ref decision 3)) (old-h (list-ref decision 4)))
           (when (or (> old-r 0) (> old-h 0))
             (with-catch %resumable-silicon-bank-record-fault! (lambda () ((DualSiliconBank-close-pair-fn bk) old-r old-h))))
           (let-values (((new-r new-h)
                         (with-catch
                           (lambda (e)
                             (display "[resumable-silicon-bank] open-pair-fn failed: " (host-console-error-port))
                             (display-exception e (host-console-error-port))
                             (values 0 0))
                           (lambda () ((DualSiliconBank-open-pair-fn bk) n-layers n-experts hdim sffn shffn
                                                                         req-logical top-k vocab-size req-n-reqs req-cands)))))
             (if (not (and (integer? new-r) (> new-r 0) (integer? new-h) (> new-h 0)))
                 (begin
                   (%with-mutex bk.mu
                     (lambda ()
                       (let ((s (vector-ref bk.slots sid)))
                         (when (and (eq? (DualSiliconSlot-state s) 'opening)
                                    (= (DualSiliconSlot-gen s) gen))
                           (%reset-dual-slot! s)))
                       (set! bk.open-errors (fx+ bk.open-errors 1))))
                   (values #f 503 "silicon-bank-open-failed"))
                 (let ((post
                        (%with-mutex bk.mu
                          (lambda ()
                            (let ((s (vector-ref bk.slots sid)))
                              (if bk.draining?
                                  (begin (when (and (eq? (DualSiliconSlot-state s) 'opening)
                                                    (= (DualSiliconSlot-gen s) gen))
                                           (%reset-dual-slot! s))
                                         (set! bk.opened (fx+ bk.opened 1))
                                         (set! bk.closed (fx+ bk.closed 1))
                                         (set! bk.reject-capacity (fx+ bk.reject-capacity 1))
                                         (list 'drain-abort))
                                  (begin
                                    (DualSiliconSlot-state-set! s 'active)
                                    (DualSiliconSlot-tenant-domain-set! s tenant)
                                    (DualSiliconSlot-n-layers-set! s n-layers)
                                    (DualSiliconSlot-n-experts-set! s n-experts)
                                    (DualSiliconSlot-hidden-dim-set! s hdim)
                                    (DualSiliconSlot-sffn-set! s sffn)
                                    (DualSiliconSlot-shffn-set! s shffn)
                                    (DualSiliconSlot-max-logical-set! s req-logical)
                                    (DualSiliconSlot-top-k-set! s top-k)
                                    (DualSiliconSlot-vocab-size-set! s vocab-size)
                                    (DualSiliconSlot-max-reqs-set! s req-n-reqs)
                                    (DualSiliconSlot-max-cands-set! s req-cands)
                                    (DualSiliconSlot-ring-handle-set! s new-r)
                                    (DualSiliconSlot-head-handle-set! s new-h)
                                    (DualSiliconSlot-last-used-ms-set! s ((DualSiliconBank-clock-fn bk)))
                                    (DualSiliconSlot-use-count-set! s 1)
                                    (set! bk.opened (fx+ bk.opened 1))
                                    (set! bk.misses (fx+ bk.misses 1))
                                    (list 'ok
                                          (make-DualSiliconLease
                                            sid gen tenant n-layers n-experts hdim sffn shffn
                                            req-logical top-k vocab-size req-n-reqs req-cands
                                            new-r new-h #f (make-atomic-fxbox 0))))))))))
                   (if (eq? (car post) 'ok)
                       (values #t 200 (cadr post))
                       (begin (with-catch %resumable-silicon-bank-record-fault! (lambda () ((DualSiliconBank-close-pair-fn bk) new-r new-h)))
                              (values #f 503 "silicon-bank-draining")))))))))))))

(def (dual-silicon-bank-release! (bk : DualSiliconBank) (lease : DualSiliconLease))
  (if (not (fx= (atomic-fxbox-compare-and-swap! lease.released-box 0 1 (memory-order acquire-release)) 0))
    #t
    (let* ((now ((DualSiliconBank-clock-fn bk)))
           (close-pair
            (%with-mutex bk.mu
              (lambda ()
                (let ((s (vector-ref bk.slots lease.slot-id)))
                  (if (and (eq? (DualSiliconSlot-state s) 'active)
                           (= (DualSiliconSlot-gen s) lease.gen))
                    (if bk.draining?
                      (let ((rh (DualSiliconSlot-ring-handle s)) (hh (DualSiliconSlot-head-handle s)))
                        (%reset-dual-slot! s)
                        (set! bk.closed (fx+ bk.closed 1))
                        (cons rh hh))
                      (begin (DualSiliconSlot-state-set! s 'idle)
                             (DualSiliconSlot-last-used-ms-set! s now) #f))
                    #f))))))
      (when close-pair
        (with-catch %resumable-silicon-bank-record-fault! (lambda () ((DualSiliconBank-close-pair-fn bk) (car close-pair) (cdr close-pair)))))
      #t)))

(def (dual-silicon-bank-evict-under-pressure! (bk : DualSiliconBank) target-count)
  (let ((to-close
         (%with-mutex bk.mu
           (lambda ()
             (let lp ((rem (max 0 target-count)) (acc '()))
               (if (<= rem 0) acc
                   (let ((idx (%find-lru-idle-idx bk.slots)))
                     (if (not idx) acc
                         (let* ((s (vector-ref bk.slots idx))
                                (p (cons (DualSiliconSlot-ring-handle s) (DualSiliconSlot-head-handle s))))
                           (%reset-dual-slot! s)
                           (set! bk.closed (fx+ bk.closed 1))
                           (set! bk.evictions (fx+ bk.evictions 1))
                           (set! bk.pressure-evictions (fx+ bk.pressure-evictions 1))
                           (lp (fx- rem 1) (cons p acc)))))))))))
    (for-each (lambda (p) (with-catch %resumable-silicon-bank-record-fault! (lambda () ((DualSiliconBank-close-pair-fn bk) (car p) (cdr p))))) to-close)
    (length to-close)))

(def (dual-silicon-bank-drain! (bk : DualSiliconBank))
  (let ((to-close
         (%with-mutex bk.mu
           (lambda ()
             (set! bk.draining? #t)
             (let ((n (vector-length bk.slots)))
               (let lp ((i 0) (acc '()))
                 (if (fx>= i n) acc
                     (let ((s (vector-ref bk.slots i)))
                       (if (eq? (DualSiliconSlot-state s) 'idle)
                           (let ((p (cons (DualSiliconSlot-ring-handle s) (DualSiliconSlot-head-handle s))))
                             (%reset-dual-slot! s)
                             (set! bk.closed (fx+ bk.closed 1))
                             (lp (fx+ i 1) (cons p acc)))
                           (lp (fx+ i 1) acc))))))))))
    (for-each (lambda (p) (with-catch %resumable-silicon-bank-record-fault! (lambda () ((DualSiliconBank-close-pair-fn bk) (car p) (cdr p))))) to-close)
    (length to-close)))

(def (dual-silicon-bank-telemetry (bk : DualSiliconBank))
  (%with-mutex bk.mu
    (lambda ()
      (let-values (((act opn idl emp) (%count-dual-slots bk.slots)))
        `((max-slots . ,bk.max-slots) (active-slots . ,act) (opening-slots . ,opn)
          (idle-slots . ,idl) (empty-slots . ,emp)
          (opened-total . ,bk.opened) (closed-total . ,bk.closed)
          (conservation-ok? . ,(rsb-bank-conservation-ok? act opn idl emp bk.max-slots bk.opened bk.closed))
          (hits . ,bk.hits) (misses . ,bk.misses)
          (evictions . ,bk.evictions) (pressure-evictions . ,bk.pressure-evictions)
          (reject-tenant . ,(fx+ bk.reject-tenant
                                 (cdr (assq 'reject-tenant (sbm-snapshot bk.atomic-metrics)))))
          (reject-capacity . ,bk.reject-capacity)
          (open-errors . ,bk.open-errors) (draining? . ,bk.draining?))))))

;;; =========================================================================
;;; 3. Zero-Pin WATCH-ONLY Resumable Wave Checkpoint Registry
;;; =========================================================================

(def (make-resumable-wave-registry max-parked: (max-parked +rsb-default-max-parked+))
  (unless (and (integer? max-parked) (exact? max-parked) (>= max-parked 1) (<= max-parked +rsb-max-parked-waves+))
    (error "make-resumable-wave-registry: max-parked out of bounds" max-parked))
  (make-ResumableWaveRegistry (make-completion-fifo-gate 'resumable-wave-registry) max-parked 1 (make-hash-table) 0 0 0 0 0 0))

(def (%count-parked-checkpoints (reg : ResumableWaveRegistry))
  (let ((cnt 0))
    (hash-for-each (lambda (_k cp) (when (eq? (ResumableWaveCheckpoint-state cp) 'parked) (set! cnt (fx+ cnt 1)))) reg.checkpoints)
    cnt))

(def (park-pressure-wave! (reg : ResumableWaveRegistry) owner-tenant payload
                          ttl-ms: (ttl-ms +rsb-default-ttl-ms+) now-ms: (now-ms #f))
  (if (not (rsb-valid-tenant-domain? owner-tenant))
      (begin (%with-mutex reg.mu (lambda () (set! reg.rejected-tenant (fx+ reg.rejected-tenant 1))))
             (values #f 403 "forbidden-invalid-tenant-domain"))
      (let ((now (or now-ms (%now-ms))) (eff-ttl (min +rsb-max-ttl-ms+ (max 1 ttl-ms))))
        (%with-mutex reg.mu
          (lambda ()
            (if (>= (%count-parked-checkpoints reg) reg.max-parked)
                (begin (set! reg.rejected-capacity (fx+ reg.rejected-capacity 1))
                       (values #f 503 "resumable-wave-registry-full"))
                (let* ((seq reg.next-seq)
                       (cid (string-append "rsb-wave-" (number->string seq)))
                       (cp (make-ResumableWaveCheckpoint cid owner-tenant now eff-ttl 'parked 0 payload)))
                  (set! reg.next-seq (fx+ seq 1))
                  (set! reg.parked-total (fx+ reg.parked-total 1))
                  (hash-put! reg.checkpoints cid cp)
                  (values #t 202 cp))))))))

(def (resumable-wave-registry-try-resume! (reg : ResumableWaveRegistry)
                                          checkpoint-id caller-tenant idle-slots
                                          live-firewall-quarantined?: (fw-q? #f)
                                          override-uma?: (ov-uma? #f)
                                          override-avail-mib: (ov-avail 16384)
                                          override-pressure-level: (ov-press 0)
                                          now-ms: (now-ms #f))
  (let ((now (or now-ms (%now-ms))))
    (%with-mutex reg.mu
      (lambda ()
        (let ((cp (hash-get reg.checkpoints checkpoint-id)))
          (if (not cp) (list 'missing)
              (let* ((owner (ResumableWaveCheckpoint-owner-tenant cp))
                     (is-pk? (eq? (ResumableWaveCheckpoint-state cp) 'parked))
                     (pay (ResumableWaveCheckpoint-payload cp))
                     (rplan (plan-resume-decision
                              caller-tenant owner is-pk?
                              (ResumableWaveCheckpoint-created-ms cp) now
                              (ResumableWaveCheckpoint-ttl-ms cp)
                              audit-exact?: (cdr (assq 'audit-exact? pay))
                              live-firewall-quarantined?: fw-q?
                              override-uma?: ov-uma? override-avail-mib: ov-avail
                              override-pressure-level: ov-press
                              auto-tier-requested?: (cdr (assq 'auto-tier-requested? pay))
                              n-experts: (cdr (assq 'n-experts pay))
                              idle-slots: idle-slots))
                     (dec (cdr (assq 'resume-decision rplan))))
                (cond
                 ((eq? dec 'reject-tenant)
                  (set! reg.rejected-tenant (fx+ reg.rejected-tenant 1)) (list 'reject 403 dec rplan))
                 ((eq? dec 'reject-state)
                  (set! reg.rejected-state (fx+ reg.rejected-state 1)) (list 'reject 409 dec rplan))
                 ((eq? dec 'reject-expired)
                  (when is-pk?
                    (ResumableWaveCheckpoint-state-set! cp 'expired)
                    (set! reg.expired-total (fx+ reg.expired-total 1)))
                  (list 'reject 410 dec rplan))
                 ((eq? dec 'stay-parked-pressure) (list 'stay 202 dec rplan))
                 (else
                  (ResumableWaveCheckpoint-state-set! cp 'resumed)
                  (set! reg.resumed-total (fx+ reg.resumed-total 1))
                  (list 'exec dec rplan pay))))))))))

(def (reap-expired-checkpoints! (reg : ResumableWaveRegistry) now-ms: (now-ms #f))
  (let ((now (or now-ms (%now-ms))))
    (%with-mutex reg.mu
      (lambda ()
        (let ((reaped 0))
          (hash-for-each
            (lambda (_k cp)
              (when (and (eq? (ResumableWaveCheckpoint-state cp) 'parked)
                         (or (< now (ResumableWaveCheckpoint-created-ms cp))
                             (> (- now (ResumableWaveCheckpoint-created-ms cp))
                                (ResumableWaveCheckpoint-ttl-ms cp))))
                (ResumableWaveCheckpoint-state-set! cp 'expired)
                (set! reg.expired-total (fx+ reg.expired-total 1))
                (set! reaped (fx+ reaped 1))))
            reg.checkpoints)
          reaped)))))

(def (resumable-wave-registry-telemetry (reg : ResumableWaveRegistry))
  (%with-mutex reg.mu
    (lambda ()
      `((max-parked . ,reg.max-parked) (active-parked . ,(%count-parked-checkpoints reg))
        (parked-total . ,reg.parked-total) (resumed-total . ,reg.resumed-total)
        (expired-total . ,reg.expired-total) (rejected-tenant . ,reg.rejected-tenant)
        (rejected-capacity . ,reg.rejected-capacity) (rejected-state . ,reg.rejected-state)))))

;;; =========================================================================
;;; 4. Live Resident Dual-Substrate Metal 3 + ARM64 I8MM Execution & Resume
;;; =========================================================================

(def (%run-dual-silicon-pair! (lease : DualSiliconLease)
                                   x-logical tokens req-domains req-seals spine-bits surprise
                                   cand-ids-u32 n-reqs seq-len n-waves ctx-tokens-len n-experts
                                   audit-exact? firewall-quarantined? auto-tier-requested?
                                   override-uma? override-avail-mib override-pressure-level
                                   total-task-tokens cand-think-elide cand-jump-fwd
                                   allow-plane-b? allow-plane-a? verified-milestone? dred-clean?
                                   draft-window k-top)
  (let* ((b-log (* n-reqs seq-len))
         (cc (u32vector-length cand-ids-u32))
         (y-out (make-f32vector (* b-log lease.hidden-dim) 0.0))
         (eff-flags (if (or audit-exact? firewall-quarantined?) 511 503))
         (n-hot (min 8 (max 1 (quotient n-experts 4))))
         (min-hot (min 4 (max 1 (- n-experts 1))))
         (cfg (u32vector n-waves 2 n-reqs seq-len 0 lease.n-layers
                         2 10 2500 4 16 4 256 3000 1500 eff-flags
                         lease.tenant-domain n-hot 32 200 2 ctx-tokens-len
                         8500 2 8500 1 1 1 2 1500 32768 131072 7500 7500))
         (erw (u32vector (max 1 total-task-tokens) (max 0 cand-think-elide) (max 0 cand-jump-fwd)
                         (if allow-plane-b? 1 0) (if allow-plane-a? 1 0)
                         (if verified-milestone? 1 0) (if dred-clean? 1 0)
                         (max 1 draft-window) (if firewall-quarantined? 1 0)
                         (if auto-tier-requested? 1 0) 10240 min-hot
                         (if override-uma? 1 0) (max 0 override-avail-mib)
                         (max 0 override-pressure-level) 1))
         (out-f64 (make-f64vector 8 0.0))
         (out-u32 (make-u32vector 20 0))
         (t0 (%mono-ms))
         (rc1 (erw-execute-closed-loop!
                lease.ring-handle x-logical tokens req-domains req-seals
                spine-bits surprise cfg erw 1 y-out out-f64 out-u32)))
    (if (not (= rc1 0)) `((ok? . #f) (rc . ,rc1) (stage . ring))
        (let* ((eff-aud? (not (= (u32vector-ref out-u32 16) 0)))
               (t1-id (make-u32vector n-reqs 0)) (t1-s (make-f32vector n-reqs 0.0))
               (t2-s (make-f32vector n-reqs 0.0)) (dmask (make-u32vector 8 0))
               (head-f3 (make-f64vector 3 0.0)) (head-u4 (make-u32vector 4 0))
               (hcfg (u32vector n-reqs seq-len lease.tenant-domain cc (max 1 k-top) 250 (if eff-aud? 1 0)))
               (rc2 (e2e-proj-sparse!
                      lease.head-handle y-out req-domains cand-ids-u32
                      hcfg 0.0 t1-id t1-s t2-s dmask head-f3 head-u4))
               (wall-ms (max 0.001 (- (%mono-ms) t0)))
               (raw-tps (/ (* (exact->inexact (* b-log n-waves)) 1000.0) wall-ms))
               (resid (max 1 (u32vector-ref out-u32 19)))
               (esc-x (f64vector-ref out-f64 7)))
          (if (not (= rc2 0)) `((ok? . #f) (rc . ,rc2) (stage . head))
              `((ok? . #t) (cache-hit? . ,lease.cache-hit?) (slot-id . ,lease.slot-id)
                (wall-ms . ,wall-ms) (ring-gpu-ms . ,(f64vector-ref out-f64 0))
                (head-ms . ,(f64vector-ref head-f3 0))
                (raw-e2e-tok-s . ,raw-tps) (effective-task-tok-s . ,(* raw-tps esc-x))
                (escape-multiplier-x . ,esc-x) (migration-gpu-ms . ,(f64vector-ref out-f64 5))
                (ram-savings-pct . ,(f64vector-ref out-f64 6)) (residency-action . ,(%residency-code->sym (u32vector-ref out-u32 15)))
                (effective-audit-exact? . ,eff-aud?) (think-elided-tokens . ,(u32vector-ref out-u32 17))
                (jump-fwd-tokens . ,(u32vector-ref out-u32 18)) (residual-tokens . ,resid)
                (prot-bypass . ,(u32vector-ref out-u32 3)) (nan-count . ,(+ (u32vector-ref out-u32 5) (u32vector-ref head-u4 2)))
                (q2-active-after? . ,(not (= (erw-engine-q2-active lease.ring-handle) 0)))))))))

(def (execute-resident-resumable-wave! (bk : DualSiliconBank) (reg : ResumableWaveRegistry)
                                       tenant n-layers n-experts hdim sffn shffn top-k vocab-size
                                       x-logical tokens req-domains req-seals spine-bits surprise
                                       cand-ids-u32 n-reqs seq-len n-waves
                                       ctx-tokens-len: (ctx-len 65536) audit-exact?: (audit-exact? #f)
                                       firewall-quarantined?: (fw-q? #f) auto-tier-requested?: (auto-tier? #t)
                                       override-uma?: (ov-uma? #f) override-avail-mib: (ov-avail 16384)
                                       override-pressure-level: (ov-press 0)
                                       total-task-tokens: (tot-toks 256) cand-think-elide: (c-think 160)
                                       cand-jump-fwd: (c-jump 48) allow-plane-b?: (allow-b? #t)
                                       allow-plane-a?: (allow-a? #t) verified-milestone?: (ver-ms? #t)
                                       dred-clean?: (dred-ok? #t) draft-window: (draft-w 16)
                                       k-top: (k-top 1) ttl-ms: (ttl-ms +rsb-default-ttl-ms+)
                                       now-ms: (now-ms #f))
  (let* ((tel (dual-silicon-bank-telemetry bk))
         (rtel (resumable-wave-registry-telemetry reg))
         (plan (plan-wave-lifecycle tenant audit-exact?: audit-exact? firewall-quarantined?: fw-q?
                 override-uma?: ov-uma? override-avail-mib: ov-avail override-pressure-level: ov-press
                 auto-tier-requested?: auto-tier? n-experts: n-experts
                 n-hot-pinned: (min 16 (max 4 (quotient n-experts 4)))
                 min-hot-floor: (min 4 (max 1 (- n-experts 1))) vpt-bank-count: 2
                 idle-slots: (cdr (assq 'idle-slots tel)) parked-count: (cdr (assq 'active-parked rtel))
                 max-parked: (ResumableWaveRegistry-max-parked reg)))
         (wact (cdr (assq 'wave-action plan)))
         (ev-want (cdr (assq 'evict-idle-target plan)))
         (ev-now (if (> ev-want 0) (dual-silicon-bank-evict-under-pressure! bk ev-want) 0)))
    (cond
     ((eq? wact 'reject-tenant)
      `((ok? . #f) (http-code . 403) (wave-action . ,wact) (evicted-idle-slots . ,ev-now)))
     ((eq? wact 'reject-capacity)
      `((ok? . #f) (http-code . 503) (wave-action . ,wact) (pinned-leases . 0) (evicted-idle-slots . ,ev-now)))
     ((eq? wact 'park-pressure)
      (let ((payload
             `((n-layers . ,n-layers) (n-experts . ,n-experts) (hidden-dim . ,hdim) (sffn . ,sffn) (shffn . ,shffn)
               (top-k . ,top-k) (vocab-size . ,vocab-size) (x-logical . ,x-logical) (tokens . ,tokens)
               (req-domains . ,req-domains) (req-seals . ,req-seals) (spine-bits . ,spine-bits) (surprise . ,surprise)
               (cand-ids-u32 . ,cand-ids-u32) (n-reqs . ,n-reqs) (seq-len . ,seq-len) (n-waves . ,n-waves)
               (ctx-tokens-len . ,ctx-len) (audit-exact? . ,audit-exact?) (auto-tier-requested? . ,auto-tier?)
               (total-task-tokens . ,tot-toks) (cand-think-elide . ,c-think) (cand-jump-fwd . ,c-jump)
               (allow-plane-b? . ,allow-b?) (allow-plane-a? . ,allow-a?) (verified-milestone? . ,ver-ms?)
               (dred-clean? . ,dred-ok?) (draft-window . ,draft-w) (k-top . ,k-top))))
        (let-values (((pok? pcode cp-or-err) (park-pressure-wave! reg tenant payload ttl-ms: ttl-ms now-ms: now-ms)))
          (if (not pok?)
              `((ok? . #f) (http-code . ,pcode) (error . ,cp-or-err) (pinned-leases . 0) (evicted-idle-slots . ,ev-now))
              `((ok? . #t) (http-code . 202) (wave-action . park-pressure)
                (checkpoint-id . ,(ResumableWaveCheckpoint-checkpoint-id cp-or-err)) (pinned-leases . 0)
                (evicted-idle-slots . ,ev-now) (live-avail-mib . ,(cdr (assq 'live-avail-mib plan)))
                (live-pressure-level . ,(cdr (assq 'live-pressure-level plan))))))))
     (else
      (let-values (((aok? acode lease-or-err)
                    (dual-silicon-bank-acquire!
                      bk tenant n-layers n-experts hdim sffn shffn
                      (* n-reqs seq-len) top-k vocab-size n-reqs (u32vector-length cand-ids-u32))))
        (if (not aok?)
            `((ok? . #f) (http-code . ,acode) (error . ,lease-or-err) (evicted-idle-slots . ,ev-now))
            (dynamic-wind
              void
              (lambda ()
                (let ((res (%run-dual-silicon-pair!
                             lease-or-err x-logical tokens req-domains req-seals
                             spine-bits surprise cand-ids-u32 n-reqs seq-len n-waves
                             ctx-len n-experts audit-exact? fw-q? auto-tier?
                             ov-uma? ov-avail ov-press tot-toks c-think c-jump
                             allow-b? allow-a? ver-ms? dred-ok? draft-w k-top)))
                  (append `((http-code . ,(if (cdr (assq 'ok? res)) 200 500))
                            (wave-action . ,wact) (evicted-idle-slots . ,ev-now)) res)))
              (lambda () (dual-silicon-bank-release! bk lease-or-err)))))))))

(def (%rsb-rollback-resume! (reg : ResumableWaveRegistry) checkpoint-id)
  (%with-mutex reg.mu
    (lambda ()
      (let ((cp (hash-get reg.checkpoints checkpoint-id)))
        (when (and cp (eq? (ResumableWaveCheckpoint-state cp) 'resumed))
          (ResumableWaveCheckpoint-state-set! cp 'parked)
          (when (fx> reg.resumed-total 0) (set! reg.resumed-total (fx- reg.resumed-total 1))))))))

(def (resume-parked-silicon-wave! (bk : DualSiliconBank) (reg : ResumableWaveRegistry)
                                  checkpoint-id caller-tenant
                                  live-firewall-quarantined?: (fw-q? #f)
                                  override-uma?: (ov-uma? #f) override-avail-mib: (ov-avail 16384)
                                  override-pressure-level: (ov-press 0) now-ms: (now-ms #f))
  (let* ((idle-now (cdr (assq 'idle-slots (dual-silicon-bank-telemetry bk))))
         (lookup (resumable-wave-registry-try-resume!
                   reg checkpoint-id caller-tenant idle-now
                   live-firewall-quarantined?: fw-q? override-uma?: ov-uma?
                   override-avail-mib: ov-avail override-pressure-level: ov-press
                   now-ms: now-ms)))
    (case (car lookup)
      ((missing) '((ok? . #f) (http-code . 404) (error . "checkpoint-not-found")))
      ((reject)  `((ok? . #f) (http-code . ,(list-ref lookup 1)) (resume-decision . ,(list-ref lookup 2))))
      ((stay)
       (let* ((ev-want (cdr (assq 'evict-idle-target (list-ref lookup 3))))
              (ev-now (if (> ev-want 0) (dual-silicon-bank-evict-under-pressure! bk ev-want) 0)))
         `((ok? . #t) (http-code . 202) (resume-decision . stay-parked-pressure)
           (checkpoint-id . ,checkpoint-id) (pinned-leases . 0) (evicted-idle-slots . ,ev-now))))
      ((exec)
       (let* ((dec (list-ref lookup 1)) (rplan (list-ref lookup 2)) (pay (list-ref lookup 3))
              (pf (lambda (k) (cdr (assq k pay))))
              (ev-want (cdr (assq 'evict-idle-target rplan)))
              (ev-now (if (> ev-want 0) (dual-silicon-bank-evict-under-pressure! bk ev-want) 0))
              (n-reqs (pf 'n-reqs)) (seq-len (pf 'seq-len)) (cand-ids (pf 'cand-ids-u32)))
         (let-values (((aok? acode lease-or-err)
                       (dual-silicon-bank-acquire!
                         bk caller-tenant (pf 'n-layers) (pf 'n-experts) (pf 'hidden-dim)
                         (pf 'sffn) (pf 'shffn) (* n-reqs seq-len) (pf 'top-k) (pf 'vocab-size)
                         n-reqs (u32vector-length cand-ids))))
           (if (not aok?)
               (begin (%rsb-rollback-resume! reg checkpoint-id)
                      `((ok? . #f) (http-code . ,acode) (error . ,lease-or-err)
                        (resume-decision . ,dec) (evicted-idle-slots . ,ev-now)))
               (let ((done? (make-atomic-box #f)))
                 (dynamic-wind
                   void
                   (lambda ()
                     (let ((res (%run-dual-silicon-pair!
                                  lease-or-err (pf 'x-logical) (pf 'tokens) (pf 'req-domains) (pf 'req-seals)
                                  (pf 'spine-bits) (pf 'surprise) cand-ids n-reqs seq-len (pf 'n-waves)
                                  (pf 'ctx-tokens-len) (pf 'n-experts) (pf 'audit-exact?) fw-q?
                                  (pf 'auto-tier-requested?) ov-uma? ov-avail ov-press
                                  (pf 'total-task-tokens) (pf 'cand-think-elide) (pf 'cand-jump-fwd)
                                  (pf 'allow-plane-b?) (pf 'allow-plane-a?) (pf 'verified-milestone?)
                                  (pf 'dred-clean?) (pf 'draft-window) (pf 'k-top))))
                       (atomic-box-set! done? #t)
                       (append `((http-code . ,(if (cdr (assq 'ok? res)) 200 500))
                                 (resume-decision . ,dec) (checkpoint-id . ,checkpoint-id)
                                 (evicted-idle-slots . ,ev-now)) res)))
                   (lambda ()
                     (unless (atomic-box-ref done?) (%rsb-rollback-resume! reg checkpoint-id))
                     (dual-silicon-bank-release! bk lease-or-err)))))))))))
