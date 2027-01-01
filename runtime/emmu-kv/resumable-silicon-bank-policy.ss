;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Policy Constants, UMA Headroom Probe, Conservation Predicates,
;;; & Zero-Marshaling Lifecycle Planners for `resumable-silicon-bank.ss`
;;; (`runtime/emmu-kv/resumable-silicon-bank-policy.ss`).
;;;
;;; Extracted from `resumable-silicon-bank.ss` per Vyzo `26.02` modular style
;;; while preserving 100% export and binary `.o1` struct ABI parity.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/silicon-bank-planner
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/silicon-bank-governor/interface Feature)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +rsb-cap-dual-resident-bank+ +rsb-cap-pressure-evict+
  +rsb-cap-pressure-autopark+ +rsb-cap-firewall-resume+
  +rsb-cap-closed-loop-exec+ +rsb-cap-all+
  +rsb-max-slots+ +rsb-default-max-slots+
  +rsb-max-parked-waves+ +rsb-default-max-parked+
  +rsb-default-ttl-ms+ +rsb-max-ttl-ms+
  +rsb-min-avail-floor-mib+ +rsb-max-tenant-domain+
  rsb-continuous-floor-mib rsb-continuous-max-slots
  resumable-silicon-bank-fault-count reset-resumable-silicon-bank-fault-count!
  %resumable-silicon-bank-record-fault!
  %rsb-now-ms %mono-ms %with-mutex %probe-uma-headroom
  resumable-silicon-bank-caps emmu-has-resumable-silicon-bank?
  rsb-valid-tenant-domain? rsb-bank-conservation-ok?
  %wave-action-code->sym %resume-decision-code->sym %residency-code->sym %qos-code->sym
  plan-pressure-eviction plan-wave-lifecycle plan-resume-decision)

(def *resumable-silicon-bank-fault-count* (make-atomic-fxbox 0))
(def (resumable-silicon-bank-fault-count) => :fixnum
  (atomic-fxbox-ref *resumable-silicon-bank-fault-count* (memory-order acquire)))
(def (reset-resumable-silicon-bank-fault-count!) => :void
  (atomic-fxbox-set! *resumable-silicon-bank-fault-count* 0 (memory-order release)) (void))
(def (%resumable-silicon-bank-record-fault! _e)
  (atomic-fxbox-fetch-add! *resumable-silicon-bank-fault-count* 1 (memory-order relaxed)) (void))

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

(def (%rsb-now-ms) (inexact->exact (floor (* (host-clock-now-s) 1000.0))))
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
