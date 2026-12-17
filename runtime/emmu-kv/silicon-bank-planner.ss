;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0159: Pure-Scheme Pressure-Resumable Dual-Substrate Silicon Bank &
;;; Streaming Silicon Fabric Planners (`runtime/emmu-kv/silicon-bank-planner.ss`).
;;;
;;; Strictly ZERO FFI imports and ZERO C/H planner dependencies:
;;;   Replaces excised `substrate_resumable_silicon_bank.c`,
;;;   `kont_emmu_resumable_silicon_bank.h`, `csrc/ffi-resumable-silicon-bank.ss`,
;;;   `substrate_streaming_silicon_fabric.c`,
;;;   `kont_emmu_streaming_silicon_fabric.h`, and
;;;   `csrc/ffi-streaming-silicon-fabric.ss` with zero-marshaling pure
;;;   Gerbil-Scheme exact arithmetic while preserving 100% formal equivalence
;;;   with ADR-0118 / ADR-0119 Lean 4 and SysML v2 invariants.

(export rsb-plan-residency-action-pure
        rsb-select-tdp-qos-tier-pure
        rsb-plan-pressure-eviction-raw
        rsb-plan-wave-lifecycle-pure
        rsb-plan-resume-decision-pure
        ssf-estimate-dual-slot-bytes-pure
        ssf-effective-byte-budget-pure
        ssf-plan-byte-eviction-pure
        ssf-validate-cursor-pure
        ssf-plan-stream-start-pure
        ssf-plan-stream-resume-pure
        rsb-residency-action-valid?
        ssf-segment-action-valid?
        ssf-cursor-status-valid?
        silicon-bank-planner-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def +u32-max+ 4294967295)
(def +u64-max+ 18446744073709551615)
(def +bytes-per-mib+ 1048576)
(def +ctx-gov-min-avail-floor-mib+ 2048)
(def +rsb-max-parked-waves+ 256)
(def +rsb-max-ttl-ms+ 600000)

(def +ssf-bps-denom+ 10000)
(def +ssf-max-headroom-bps+ 8000)
(def +ssf-q6k-block-elems+ 256)
(def +ssf-q6k-block-elems-m1+ 255)
(def +ssf-q6k-block-bytes+ 210)
(def +ssf-q4k-block-bytes+ 144)
(def +ssf-scratch-act-bytes+ 5)
(def +ssf-scratch-cand-bytes+ 12)
(def +ssf-max-chunk-tokens+ 256)
(def +ssf-max-total-tokens+ 65536)

(def +rsb-residency-action-count+ 5)
(def +ssf-segment-action-count+ 9)
(def +ssf-cursor-status-count+ 5)

;; Residency action codes (exact match with ADR-0117 / ADR-0118 / ADR-0119):
;;   0 = STEADY_FULL, 1 = MIGRATE_COLD, 2 = STEADY_TIERED,
;;   3 = RESTORE_FULL, 4 = SUSPEND_HOST
(def +erw-res-steady-full+   0)
(def +erw-res-migrate-cold+  1)
(def +erw-res-steady-tiered+ 2)
(def +erw-res-restore-full+  3)
(def +erw-res-suspend-host+  4)

;; Wave action codes:
;;   0 = EXEC_ACCEL, 1 = EXEC_QUARANTINE, 2 = PARK_PRESSURE,
;;   3 = REJECT_TENANT, 4 = REJECT_CAPACITY
(def +rsb-wave-exec-accel+      0)
(def +rsb-wave-exec-quarantine+ 1)
(def +rsb-wave-park-pressure+   2)
(def +rsb-wave-reject-tenant+   3)
(def +rsb-wave-reject-capacity+ 4)

;; Resume decision codes:
;;   0 = EXEC_ACCEL, 1 = EXEC_QUARANTINE, 2 = STAY_PARKED,
;;   3 = REJECT_TENANT, 4 = REJECT_STATE, 5 = REJECT_EXPIRED
(def +rsb-resume-exec-accel+      0)
(def +rsb-resume-exec-quarantine+ 1)
(def +rsb-resume-stay-parked+     2)
(def +rsb-resume-reject-tenant+   3)
(def +rsb-resume-reject-state+    4)
(def +rsb-resume-reject-expired+  5)

;; Streaming segment action codes:
;;   0 = EMIT_ACCEL, 1 = EMIT_QUARANTINE, 2 = PARK_PRESSURE, 3 = COMPLETE,
;;   4 = REJECT_TENANT, 5 = REJECT_CURSOR, 6 = REJECT_STATE,
;;   7 = REJECT_EXPIRED, 8 = REJECT_CAPACITY
(def +ssf-seg-emit-accel+      0)
(def +ssf-seg-emit-quarantine+ 1)
(def +ssf-seg-park-pressure+   2)
(def +ssf-seg-complete+        3)
(def +ssf-seg-reject-tenant+   4)
(def +ssf-seg-reject-cursor+   5)
(def +ssf-seg-reject-state+    6)
(def +ssf-seg-reject-expired+  7)
(def +ssf-seg-reject-capacity+ 8)

;; Cursor status codes:
;;   0 = OK, 1 = DONE, 2 = REPLAY, 3 = AHEAD, 4 = INVALID
(def +ssf-cursor-ok+      0)
(def +ssf-cursor-done+    1)
(def +ssf-cursor-replay+  2)
(def +ssf-cursor-ahead+   3)
(def +ssf-cursor-invalid+ 4)

(def (%valid-tenant? t)
  (and (integer? t) (exact? t) (>= t 1) (<= t +u32-max+)))

(def (rsb-residency-action-valid? code)
  (and (fixnum? code) (fx>= code 0) (fx< code +rsb-residency-action-count+)))

(def (ssf-segment-action-valid? code)
  (and (fixnum? code) (fx>= code 0) (fx< code +ssf-segment-action-count+)))

(def (ssf-cursor-status-valid? code)
  (and (fixnum? code) (fx>= code 0) (fx< code +ssf-cursor-status-count+)))

(def (silicon-bank-planner-sealed?)
  (and (rsb-residency-action-valid? +erw-res-steady-full+)
       (rsb-residency-action-valid? +erw-res-suspend-host+)
       (ssf-segment-action-valid? +ssf-seg-emit-accel+)
       (ssf-segment-action-valid? +ssf-seg-reject-capacity+)
       (ssf-cursor-status-valid? +ssf-cursor-ok+)
       (ssf-cursor-status-valid? +ssf-cursor-invalid+)))

(def (%sat-mul-u64 a b)
  (if (or (<= a 0) (<= b 0)) 0 (min +u64-max+ (* a b))))

(def (%sat-add-u64 a b)
  (let ((aa (if (< a 0) 0 a))
        (bb (if (< b 0) 0 b)))
    (min +u64-max+ (+ aa bb))))

(def (rsb-select-tdp-qos-tier-pure cpu-e-core-us gpu-ffn-us reserve-p-cores?)
  (cond
    ((<= gpu-ffn-us 0) 1)
    ((and reserve-p-cores? (<= cpu-e-core-us gpu-ffn-us)) 0)
    ((<= cpu-e-core-us (+ gpu-ffn-us (quotient gpu-ffn-us 2))) 1)
    (else 2)))

(def (rsb-plan-residency-action-pure audit-exact? firewall-quarantined?
                                     os-pressure live-avail-mib
                                     min-avail-floor-mib tier-trigger-avail-mib
                                     cold-tier-active? auto-tier-requested?
                                     n-experts n-hot-pinned min-hot-floor bank-count)
  (let ((eff-floor (max min-avail-floor-mib +ctx-gov-min-avail-floor-mib+)))
    (cond
      ((or audit-exact? firewall-quarantined?)
       (if cold-tier-active? +erw-res-restore-full+ +erw-res-steady-full+))
      ((or (>= os-pressure 2) (< live-avail-mib eff-floor))
       +erw-res-suspend-host+)
      (cold-tier-active?
       +erw-res-steady-tiered+)
      ((and (or (>= os-pressure 1) (< live-avail-mib tier-trigger-avail-mib) auto-tier-requested?)
            (> n-experts 1)
            (>= min-hot-floor 1)
            (>= n-hot-pinned min-hot-floor)
            (< n-hot-pinned n-experts)
            (>= bank-count 2))
       +erw-res-migrate-cold+)
      (else
       +erw-res-steady-full+))))

(def (rsb-plan-pressure-eviction-raw os-pressure live-avail-mib
                                     min-avail-floor-mib tier-trigger-avail-mib
                                     idle-slots)
  (let ((eff-floor (max min-avail-floor-mib +ctx-gov-min-avail-floor-mib+))
        (idle (max 0 idle-slots)))
    (cond
      ((or (>= os-pressure 2) (< live-avail-mib eff-floor))
       (values idle #t 2))
      ((or (= os-pressure 1) (< live-avail-mib tier-trigger-avail-mib))
       (values (if (= idle 0) 0 (quotient (+ idle 1) 2)) #f 1))
      (else
       (values 0 #f 0)))))

;; Returns 7 values:
;;   wave-action-code residency-code eff-audit? pinned-leases evict-idle admit-accel? qos-code
(def (rsb-plan-wave-lifecycle-pure tenant-domain req-audit-exact? firewall-quarantined?
                                   os-pressure live-avail-mib
                                   min-avail-floor-mib tier-trigger-avail-mib
                                   cold-tier-active? auto-tier-requested?
                                   n-experts n-hot-pinned min-hot-floor vpt-bank-count
                                   idle-slots parked-count max-parked
                                   cpu-prep-us gpu-wave-us reserve-p-cores?)
  (if (not (%valid-tenant? tenant-domain))
    (values +rsb-wave-reject-tenant+ +erw-res-suspend-host+ #t 0 0 #f 2)
    (let-values (((evict-target _fd _pr)
                  (rsb-plan-pressure-eviction-raw
                    os-pressure live-avail-mib min-avail-floor-mib
                    tier-trigger-avail-mib idle-slots)))
      (let* ((res-act (rsb-plan-residency-action-pure
                        req-audit-exact? firewall-quarantined?
                        os-pressure live-avail-mib min-avail-floor-mib
                        tier-trigger-avail-mib cold-tier-active? auto-tier-requested?
                        n-experts n-hot-pinned min-hot-floor vpt-bank-count))
             (eff-audit? (or req-audit-exact? firewall-quarantined?))
             (qos-tier (rsb-select-tdp-qos-tier-pure cpu-prep-us gpu-wave-us reserve-p-cores?)))
        (cond
          ((= res-act +erw-res-suspend-host+)
           (let ((cap (min max-parked +rsb-max-parked-waves+)))
             (values (if (and (> cap 0) (< parked-count cap))
                       +rsb-wave-park-pressure+
                       +rsb-wave-reject-capacity+)
                     res-act eff-audit? 0 evict-target #f qos-tier)))
          (eff-audit?
           (values +rsb-wave-exec-quarantine+ res-act #t 1 evict-target #f qos-tier))
          (else
           (values +rsb-wave-exec-accel+ res-act #f 1 evict-target #t qos-tier)))))))

;; Returns 7 values:
;;   resume-decision-code residency-code eff-audit? force-full-restore?
;;   allow-escape-compaction? pinned-leases evict-idle
(def (rsb-plan-resume-decision-pure caller-tenant owner-tenant is-parked?
                                    created-ms now-ms ttl-ms
                                    req-audit-exact? live-firewall-quarantined?
                                    os-pressure live-avail-mib
                                    min-avail-floor-mib tier-trigger-avail-mib
                                    cold-tier-active? auto-tier-requested?
                                    n-experts n-hot-pinned min-hot-floor vpt-bank-count
                                    idle-slots)
  (cond
    ((or (not (%valid-tenant? caller-tenant))
         (not (%valid-tenant? owner-tenant))
         (not (= caller-tenant owner-tenant)))
     (values +rsb-resume-reject-tenant+ +erw-res-suspend-host+ #t #f #f 0 0))
    ((not is-parked?)
     (values +rsb-resume-reject-state+ +erw-res-suspend-host+ #t #f #f 0 0))
    ((or (< ttl-ms 0)
         (let ((clamped-ttl (min ttl-ms +rsb-max-ttl-ms+)))
           (or (< now-ms created-ms) (> (- now-ms created-ms) clamped-ttl))))
     (values +rsb-resume-reject-expired+ +erw-res-suspend-host+ #t #f #f 0 0))
    (else
     (let-values (((evict-target _fd _pr)
                   (rsb-plan-pressure-eviction-raw
                     os-pressure live-avail-mib min-avail-floor-mib
                     tier-trigger-avail-mib idle-slots)))
       (let* ((res-act (rsb-plan-residency-action-pure
                         req-audit-exact? live-firewall-quarantined?
                         os-pressure live-avail-mib min-avail-floor-mib
                         tier-trigger-avail-mib cold-tier-active? auto-tier-requested?
                         n-experts n-hot-pinned min-hot-floor vpt-bank-count))
              (eff-audit? (or req-audit-exact? live-firewall-quarantined?)))
         (cond
           ((= res-act +erw-res-suspend-host+)
            (values +rsb-resume-stay-parked+ res-act eff-audit? #f #f 0 evict-target))
           (eff-audit?
            (values +rsb-resume-exec-quarantine+ res-act #t (if cold-tier-active? #t #f) #f 1 evict-target))
           (else
            (values +rsb-resume-exec-accel+ res-act #f #f #t 1 evict-target))))))))

;;; =========================================================================
;;; Streaming Silicon Fabric Pure-Scheme Planners (ADR-0119 / ADR-0159)
;;; =========================================================================

(def (ssf-estimate-dual-slot-bytes-pure n-layers n-experts hidden-dim
                                        sffn shffn vocab-size max-reqs max-cands)
  (let* ((h      (if (< hidden-dim 0) 0 hidden-dim))
         (blocks (quotient (+ h +ssf-q6k-block-elems-m1+) +ssf-q6k-block-elems+))
         (head-w (%sat-mul-u64 (%sat-mul-u64 vocab-size blocks) +ssf-q6k-block-bytes+))
         (scratch-act (%sat-mul-u64 (%sat-mul-u64 max-reqs h) +ssf-scratch-act-bytes+))
         (scratch-cand (%sat-mul-u64 (%sat-mul-u64 max-reqs max-cands) +ssf-scratch-cand-bytes+))
         (expert-rows (%sat-add-u64 (%sat-mul-u64 n-experts sffn) shffn))
         (moe-w (%sat-mul-u64 (%sat-mul-u64 n-layers expert-rows)
                              (%sat-mul-u64 blocks +ssf-q4k-block-bytes+))))
    (%sat-add-u64 (%sat-add-u64 head-w moe-w)
                  (%sat-add-u64 scratch-act scratch-cand))))

(def (ssf-effective-byte-budget-pure static-cap-bytes uma-avail-bytes
                                     headroom-bps min-reserve-bytes
                                     probe-ok? fallback-bytes)
  (let ((sc (max 0 static-cap-bytes))
        (fb (max 0 fallback-bytes))
        (mr (max 0 min-reserve-bytes)))
    (cond
      ((not probe-ok?)
       (min sc fb))
      ((<= uma-avail-bytes mr)
       0)
      (else
       (let* ((eff-bps (max 0 (min headroom-bps +ssf-max-headroom-bps+)))
              (free-above (- uma-avail-bytes mr))
              (q (quotient free-above +ssf-bps-denom+))
              (r (remainder free-above +ssf-bps-denom+))
              (uma-cap (%sat-add-u64 (%sat-mul-u64 q eff-bps)
                                     (quotient (* r eff-bps) +ssf-bps-denom+))))
         (min sc uma-cap))))))

;; Returns 4 values: effective-byte-budget need-evict-bytes byte-admit-ok? byte-pressure-active?
(def (ssf-plan-byte-eviction-pure active-bytes idle-bytes incoming-bytes effective-byte-budget)
  (if (or (< active-bytes 0) (< idle-bytes 0) (< incoming-bytes 0) (< effective-byte-budget 0))
    (values (max 0 effective-byte-budget) (max 0 idle-bytes) #f #t)
    (let ((remaining (- effective-byte-budget active-bytes)))
      (if (or (< remaining 0) (> incoming-bytes remaining))
        (values effective-byte-budget idle-bytes #f #t)
        (let ((max-idle-keep (- remaining incoming-bytes)))
          (if (<= idle-bytes max-idle-keep)
            (values effective-byte-budget 0 #t #f)
            (values effective-byte-budget (- idle-bytes max-idle-keep) #t #t)))))))

;; Returns 4 values: cursor-status emit-start emit-end emit-count
(def (ssf-validate-cursor-pure committed-seq resume-cursor total-tokens chunk-tokens)
  (cond
    ((or (< committed-seq 0) (< resume-cursor 0)
         (<= total-tokens 0) (> total-tokens +ssf-max-total-tokens+)
         (<= chunk-tokens 0) (> chunk-tokens +ssf-max-chunk-tokens+)
         (> committed-seq total-tokens))
     (values +ssf-cursor-invalid+ committed-seq committed-seq 0))
    ((< resume-cursor committed-seq)
     (values +ssf-cursor-replay+ committed-seq committed-seq 0))
    ((> resume-cursor committed-seq)
     (values +ssf-cursor-ahead+ committed-seq committed-seq 0))
    ((= committed-seq total-tokens)
     (values +ssf-cursor-done+ total-tokens total-tokens 0))
    (else
     (let ((step (min (- total-tokens committed-seq) chunk-tokens)))
       (values +ssf-cursor-ok+ committed-seq (+ committed-seq step) step)))))

(def (%make-ssf-plan seg-act cstat res-act eff-audit? force-full? allow-esc?
                     pinned es ee ec next-seq evict-idle byte-ok?
                     avail-mib press-lvl probe-ok? eff-budget need-evict)
  (values seg-act cstat res-act eff-audit? force-full? allow-esc?
          pinned es ee ec next-seq evict-idle byte-ok?
          avail-mib press-lvl probe-ok? eff-budget need-evict))

(def (ssf-plan-stream-start-pure tenant-domain req-audit-exact? firewall-quarantined?
                                 live-avail-mib min-avail-floor-mib tier-trigger-avail-mib
                                 os-pressure probe-ok?
                                 cold-tier-active? auto-tier-requested?
                                 n-experts n-hot-pinned min-hot-floor vpt-bank-count
                                 idle-slots parked-count max-parked
                                 total-tokens chunk-tokens
                                 active-bytes idle-bytes incoming-bytes
                                 static-cap-bytes headroom-bps min-reserve-bytes fallback-bytes)
  (let ((init-eff-audit? (or req-audit-exact? firewall-quarantined?))
        (init-force? (if firewall-quarantined? #t #f)))
    (if (not (%valid-tenant? tenant-domain))
      (%make-ssf-plan +ssf-seg-reject-tenant+ +ssf-cursor-invalid+ +erw-res-suspend-host+
                      init-eff-audit? init-force? #f 0 0 0 0 0 0 #f
                      live-avail-mib os-pressure probe-ok? 0 0)
      (let-values (((cstat es ee ec) (ssf-validate-cursor-pure 0 0 total-tokens chunk-tokens)))
        (if (not (= cstat +ssf-cursor-ok+))
          (%make-ssf-plan +ssf-seg-reject-cursor+ cstat +erw-res-suspend-host+
                          init-eff-audit? init-force? #f 0 0 0 0 0 0 #f
                          live-avail-mib os-pressure probe-ok? 0 0)
          (let* ((uma-bytes (* (max 0 live-avail-mib) +bytes-per-mib+))
                 (eff-budget (ssf-effective-byte-budget-pure
                               static-cap-bytes uma-bytes headroom-bps
                               min-reserve-bytes probe-ok? fallback-bytes)))
            (let-values (((b-eff b-evict byte-ok? byte-press?)
                          (ssf-plan-byte-eviction-pure active-bytes idle-bytes incoming-bytes eff-budget)))
              (let ((eff-avail (if probe-ok? live-avail-mib 0))
                    (eff-press (if probe-ok? os-pressure 2)))
                (let-values (((w-act res-act w-eff-audit? _w-pin w-evict _w-adm _w-qos)
                              (rsb-plan-wave-lifecycle-pure
                                tenant-domain req-audit-exact? firewall-quarantined?
                                eff-press eff-avail min-avail-floor-mib tier-trigger-avail-mib
                                cold-tier-active? auto-tier-requested?
                                n-experts n-hot-pinned min-hot-floor vpt-bank-count
                                idle-slots parked-count max-parked 250 3900 #t)))
                  (let ((evict-tgt (if (and byte-press? (not byte-ok?) (> idle-slots w-evict))
                                     idle-slots w-evict))
                        (eff-cap (min max-parked +rsb-max-parked-waves+)))
                    (cond
                      (firewall-quarantined?
                       (%make-ssf-plan +ssf-seg-emit-quarantine+ cstat res-act #t #t #f
                                       1 es ee ec ee evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict))
                      ((= w-act +rsb-wave-reject-capacity+)
                       (%make-ssf-plan +ssf-seg-reject-capacity+ cstat res-act w-eff-audit? init-force? #f
                                       0 0 0 0 0 evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict))
                      ((or (= w-act +rsb-wave-park-pressure+)
                           (and (not byte-ok?) (not req-audit-exact?)))
                       (%make-ssf-plan (if (or (<= eff-cap 0) (>= parked-count eff-cap))
                                         +ssf-seg-reject-capacity+
                                         +ssf-seg-park-pressure+)
                                       cstat res-act w-eff-audit? init-force? #f
                                       0 0 0 0 0 evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict))
                      (else
                       (%make-ssf-plan (if (= w-act +rsb-wave-exec-quarantine+)
                                         +ssf-seg-emit-quarantine+
                                         +ssf-seg-emit-accel+)
                                       cstat res-act w-eff-audit? init-force? (not w-eff-audit?)
                                       1 es ee ec ee evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict)))))))))))))

(def (ssf-plan-stream-resume-pure owner-tenant req-tenant is-parked-state?
                                  created-ms ttl-ms now-ms
                                  committed-seq resume-cursor total-tokens chunk-tokens
                                  req-audit-exact? live-firewall-quarantined?
                                  live-avail-mib min-avail-floor-mib tier-trigger-avail-mib
                                  os-pressure probe-ok?
                                  cold-tier-active? auto-tier-requested?
                                  n-experts n-hot-pinned min-hot-floor vpt-bank-count
                                  idle-slots
                                  active-bytes idle-bytes incoming-bytes
                                  static-cap-bytes headroom-bps min-reserve-bytes fallback-bytes)
  (let ((eff-avail (if probe-ok? live-avail-mib 0))
        (eff-press (if probe-ok? os-pressure 2))
        (eff-ttl (min ttl-ms +rsb-max-ttl-ms+)))
    (let-values (((r-dec res-act r-eff-audit? r-force? r-allow-esc? _r-pin r-evict)
                  (rsb-plan-resume-decision-pure
                    req-tenant owner-tenant is-parked-state?
                    created-ms now-ms eff-ttl
                    req-audit-exact? live-firewall-quarantined?
                    eff-press eff-avail min-avail-floor-mib tier-trigger-avail-mib
                    cold-tier-active? auto-tier-requested?
                    n-experts n-hot-pinned min-hot-floor vpt-bank-count idle-slots)))
      (cond
        ((= r-dec +rsb-resume-reject-tenant+)
         (%make-ssf-plan +ssf-seg-reject-tenant+ +ssf-cursor-invalid+ res-act r-eff-audit? r-force? #f
                         0 committed-seq committed-seq 0 committed-seq r-evict #f
                         live-avail-mib os-pressure probe-ok? 0 0))
        ((= r-dec +rsb-resume-reject-state+)
         (%make-ssf-plan +ssf-seg-reject-state+ +ssf-cursor-invalid+ res-act r-eff-audit? r-force? #f
                         0 committed-seq committed-seq 0 committed-seq r-evict #f
                         live-avail-mib os-pressure probe-ok? 0 0))
        ((= r-dec +rsb-resume-reject-expired+)
         (%make-ssf-plan +ssf-seg-reject-expired+ +ssf-cursor-invalid+ res-act r-eff-audit? r-force? #f
                         0 committed-seq committed-seq 0 committed-seq r-evict #f
                         live-avail-mib os-pressure probe-ok? 0 0))
        (else
         (let-values (((cstat es ee ec)
                       (ssf-validate-cursor-pure committed-seq resume-cursor total-tokens chunk-tokens)))
           (cond
             ((or (= cstat +ssf-cursor-replay+)
                  (= cstat +ssf-cursor-ahead+)
                  (= cstat +ssf-cursor-invalid+))
              (%make-ssf-plan +ssf-seg-reject-cursor+ cstat res-act r-eff-audit? r-force? #f
                              0 committed-seq committed-seq 0 committed-seq r-evict #f
                              live-avail-mib os-pressure probe-ok? 0 0))
             ((= cstat +ssf-cursor-done+)
              (%make-ssf-plan +ssf-seg-complete+ cstat res-act r-eff-audit? r-force? #f
                              0 total-tokens total-tokens 0 total-tokens r-evict #f
                              live-avail-mib os-pressure probe-ok? 0 0))
             (else
              (let* ((uma-bytes (* (max 0 live-avail-mib) +bytes-per-mib+))
                     (eff-budget (ssf-effective-byte-budget-pure
                                   static-cap-bytes uma-bytes headroom-bps
                                   min-reserve-bytes probe-ok? fallback-bytes)))
                (let-values (((b-eff b-evict byte-ok? byte-press?)
                              (ssf-plan-byte-eviction-pure active-bytes idle-bytes incoming-bytes eff-budget)))
                  (let ((evict-tgt (if (and byte-press? (not byte-ok?) (> idle-slots r-evict))
                                     idle-slots r-evict)))
                    (cond
                      ((or live-firewall-quarantined? (= r-dec +rsb-resume-exec-quarantine+))
                       (%make-ssf-plan +ssf-seg-emit-quarantine+ cstat res-act #t #t #f
                                       1 es ee ec ee evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict))
                      ((or (= r-dec +rsb-resume-stay-parked+)
                           (and (not byte-ok?) (not req-audit-exact?)))
                       (%make-ssf-plan +ssf-seg-park-pressure+ cstat res-act r-eff-audit? r-force? #f
                                       0 committed-seq committed-seq 0 committed-seq evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict))
                      (else
                       (%make-ssf-plan +ssf-seg-emit-accel+ cstat res-act r-eff-audit? r-force?
                                       (and r-allow-esc? (not r-eff-audit?))
                                       1 es ee ec ee evict-tgt byte-ok?
                                       live-avail-mib os-pressure probe-ok? b-eff b-evict))))))))))))))
