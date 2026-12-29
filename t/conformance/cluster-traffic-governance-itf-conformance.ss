;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/cluster_traffic_governance_sync_spec.qnt` directly to the
;;; REAL production Gerbil module:
;;;   - `server/http-plane/features/cluster-gateway/cluster-traffic-governance-state.ss`
;;;
;;; Replays every Quint-generated ITF trace against a live
;;; `cluster-traffic-governance-state` (`max-buckets: 3`), verifying inflight
;;; saturation at zero, monotonic proto/canary epochs, epoch-fenced Bresenham
;;; canary stepping, zero token burn on priority load-shed, lossless bounded
;;; FIFO bucket reclamation with shared overflow fallback, and fail-closed
;;; canary weight clamping; plus executes live boundary & multi-thread probes
;;; emitting structured `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        :std/sync/atomic
        (only-in :clan/poo/object .o .+ .@ .ref)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-state)

(include "itf-harness.ss")

(def (make-gov-router (max-buckets 3))
  (let* ((st (make-cluster-traffic-governance-state max-buckets: max-buckets))
         (r  (.o traffic-gov-state: st)))
    (.@ r traffic-gov-state)
    r))

(def (make-proto-with-burst burst-tokens max-rpm canary-w)
  (let ((base (cluster-traffic-governance-proto-default)))
    (.+ base
        (.o tenant-cluster-burst: burst-tokens
            tenant-cluster-max-rpm: max-rpm
            canary-weight-percent: canary-w))))

(def (snap-ref snap key)
  (cdr (assq key snap)))

(def (replay-itf-trace! path)
  (let* ((txt    (read-file-string path))
         (doc    (call-with-input-string txt read-json))
         (states (let ((s (jref doc "states")))
                   (if (vector? s) (vector->list s) (if (list? s) s '())))))
    (when (null? states)
      (fail! "empty-itf-states" path))
    (let* ((r (make-gov-router 3))
           (prev-inf 0)
           (prev-pe  1)
           (prev-ce  1)
           (prev-sa  0)
           (prev-fw  0)
           (prev-acc 0))
      ;; Initialize proto burst to 2 tokens (2000 milli-tokens) to match Quint init
      (traffic-governance-install-proto! r (make-proto-with-burst 2 600 0) reset-buckets?: #t)
      ;; Note: install-proto! bumps proto-epoch from 1 -> 2, track offset = 1
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-inf   (jint (jref st "inflight")))
                 (q-bm    (jint (jref st "burstMilli")))
                 (q-ov    (jint (jref st "overflowMilli")))
                 (q-pe    (jint (jref st "protoEpoch")))
                 (q-ce    (jint (jref st "canaryEpoch")))
                 (q-cact  (if (jref st "canaryTargetActive") #t #f))
                 (q-cw    (jint (jref st "canaryWeight")))
                 (q-cacc  (jint (jref st "canaryAcc")))
                 (q-sa    (jint (jref st "staleAborts")))
                 (q-fw    (jint (jref st "firewallRejects")))
                 (q-lost  (if (jref st "throttledVictimLost") #t #f)))
            ;; Core formal invariants checked on every state
            (assert-eq! 'inflight-non-neg (fx>= q-inf 0) #t)
            (assert-eq! 'overflow-bounded (and (fx>= q-ov 0) (fx<= q-ov q-bm)) #t)
            (assert-eq! 'canary-weight-bounded (and (fx>= q-cw 0) (fx<= q-cw 100)) #t)
            (assert-eq! 'canary-acc-bounded (and (fx>= q-cacc 0) (fx< q-cacc 100)) #t)
            (assert-eq! 'no-throttled-eviction q-lost #f)
            (when (fx> idx 0)
              ;; 1. Single-step inflight enter / leave differential check (catches inflight + 2 fault!)
              (cond
               ((fx> q-inf prev-inf)
                (cluster-traffic-governance-enter-inflight! r)
                (assert-eq! 'inflight-enter-exact
                            (snap-ref (traffic-governance-telemetry-snapshot r) 'active-inflight)
                            q-inf))
               ((fx< q-inf prev-inf)
                (cluster-traffic-governance-leave-inflight! r)
                (assert-eq! 'inflight-leave-exact
                            (snap-ref (traffic-governance-telemetry-snapshot r) 'active-inflight)
                            q-inf))
               ((and (fx= q-inf 0) (fx= prev-inf 0))
                ;; Saturating leave at 0 must stay at 0
                (assert-eq! 'inflight-floor-zero (cluster-traffic-governance-leave-inflight! r) 0)))
              ;; 2. Firewall rejection counter
              (when (fx> q-fw prev-fw)
                (traffic-governance-bump-firewall-reject! r))
              ;; 3. Proto reload + optional canary weight sync
              (when (fx> q-pe prev-pe)
                (let ((burst-toks (fxmax 1 (fxquotient q-bm +traffic-governance-token-unit-milli+))))
                  (traffic-governance-install-proto!
                    r
                    (make-proto-with-burst burst-toks 600 q-cw)
                    reset-buckets?: #f
                    sync-canary-weight?: (fx> q-ce prev-ce))))
              ;; 4. Direct canary install (when canaryEpoch advanced without protoEpoch advancing)
              (when (and (fx> q-ce prev-ce) (fx= q-pe prev-pe))
                (let ((tgt (if q-cact "http://canary:8080" "")))
                  (traffic-governance-install-canary! r tgt q-cw)))
              ;; 5. Stale canary step abort vs live Bresenham step
              (when (fx> q-sa prev-sa)
                (let ((cur-ep (vector-ref (traffic-governance-canary-snapshot r) 0)))
                  (assert-eq! 'stale-canary-abort
                              (traffic-governance-step-canary-bresenham! r (fx- cur-ep 1))
                              'stale-epoch)))
              (when (and (fx= q-ce prev-ce) (fx= q-sa prev-sa) (not (fx= q-cacc prev-acc)))
                (let ((cur-ep (vector-ref (traffic-governance-canary-snapshot r) 0)))
                  (traffic-governance-step-canary-bresenham! r cur-ep))))
            ;; Check live real router snapshot parity
            (let ((snap (traffic-governance-telemetry-snapshot r)))
              (assert-eq! 'snap-inflight (snap-ref snap 'active-inflight) q-inf)
              (assert-eq! 'snap-proto-epoch (snap-ref snap 'proto-epoch) (fx+ q-pe 1))
              (assert-eq! 'snap-canary-epoch (snap-ref snap 'canary-epoch) q-ce)
              (assert-eq! 'snap-canary-weight (snap-ref snap 'canary-weight-percent) q-cw)
              (assert-eq! 'snap-canary-acc (traffic-governance-canary-acc r) q-cacc)
              (assert-eq! 'snap-stale-aborts (snap-ref snap 'stale-canary-aborts) q-sa)
              (assert-eq! 'snap-firewall-rejects (snap-ref snap 'firewall-rejects) q-fw))
            (set! prev-inf q-inf)
            (set! prev-pe q-pe)
            (set! prev-ce q-ce)
            (set! prev-sa q-sa)
            (set! prev-fw q-fw)
            (set! prev-acc q-cacc)
            (loop (cdr xs) (fx+ idx 1))))))))

;; Live Red-Team Boundary Probe:
;; Exercises canary weight clamping `[0, 100]`, lossless FIFO bucket reclamation,
;; saturated shared overflow fallback (never evicting throttled tenants), and
;; zero token burn on 503 priority load-shed.
(def (run-canary-clamp-and-lossless-reclaim-probe!)
  (let ((r (make-gov-router 3)))
    (traffic-governance-install-proto! r (make-proto-with-burst 2 60 0) reset-buckets?: #t)
    ;; 0. Exact inflight decrement from >= 2 (distinguishes `cur - 1` from clamping to 0) + floor at 0
    (assert-eq! 'inf-enter-0 (cluster-traffic-governance-enter-inflight! r) 0)
    (assert-eq! 'inf-enter-1 (cluster-traffic-governance-enter-inflight! r) 1)
    (assert-eq! 'inf-leave-2-to-1 (cluster-traffic-governance-leave-inflight! r) 1)
    (assert-eq! 'inf-leave-1-to-0 (cluster-traffic-governance-leave-inflight! r) 0)
    (assert-eq! 'inf-leave-floor-0 (cluster-traffic-governance-leave-inflight! r) 0)
    ;; 1. Canary weight clamp `[0, 100]` guarantees `0 <= canary-acc < 100`
    (let ((s1 (traffic-governance-install-canary! r "http://canary:8080" 150)))
      (assert-eq! 'canary-clamp-hi (vector-ref s1 2) 100)
      (assert-eq! 'canary-step-hi (traffic-governance-step-canary-bresenham! r (vector-ref s1 0)) 'canary)
      (assert-eq! 'canary-acc-hi (traffic-governance-canary-acc r) 0))
    (let ((s2 (traffic-governance-install-canary! r "http://canary:8080" -25)))
      (assert-eq! 'canary-clamp-lo (vector-ref s2 2) 0)
      (assert-eq! 'canary-step-lo (traffic-governance-step-canary-bresenham! r (vector-ref s2 0)) 'stable)
      (assert-eq! 'canary-acc-lo (traffic-governance-canary-acc r) 0))
    ;; 2. Zero token burn on 503 priority load-shed protects critical traffic
    (assert-eq! 't1-admit-1 (traffic-governance-admit-token! r "t1" #f now-ms: 1000) 'admitted)
    (assert-eq! 't1-shed-503 (traffic-governance-admit-token! r "t1" #t now-ms: 1000) 'priority-shed)
    (assert-eq! 't1-crit-ok (traffic-governance-admit-token! r "t1" #f now-ms: 1000) 'admitted)
    (assert-eq! 't1-now-429 (traffic-governance-admit-token! r "t1" #f now-ms: 1000) 'rate-limited)
    ;; 3. Saturate all 3 buckets with actively throttled tenants -> t4 uses overflow (t1 preserved!)
    (assert-eq! 't2-admit (traffic-governance-admit-token! r "t2" #f now-ms: 1000) 'admitted)
    (assert-eq! 't3-admit (traffic-governance-admit-token! r "t3" #f now-ms: 1000) 'admitted)
    (assert-eq! 't4-overflow (traffic-governance-admit-token! r "t4" #f now-ms: 1000) 'admitted)
    (let ((snap (traffic-governance-telemetry-snapshot r)))
      (assert-eq! 'overflow-hit-1 (snap-ref snap 'overflow-hits) 1)
      (assert-eq! 'bucket-cap-3 (snap-ref snap 'bucket-count) 3))
    ;; t1 must STILL be throttled (not evicted & reset to full burst!)
    (assert-eq! 't1-still-429 (traffic-governance-admit-token! r "t1" #f now-ms: 1000) 'rate-limited)
    ;; 4. After full refill time (+2000ms at 60 rpm = 1000 mt/s -> +2000 mt), lossless reclaim admits t5 without overflow!
    (assert-eq! 't5-reclaim (traffic-governance-admit-token! r "t5" #f now-ms: 3500) 'admitted)
    (let ((snap (traffic-governance-telemetry-snapshot r)))
      (assert-eq! 'overflow-still-1 (snap-ref snap 'overflow-hits) 1)
      (assert-eq! 'bucket-still-3 (snap-ref snap 'bucket-count) 3))
    ;; 5. Exact remainder refill under sub-ms polling (max-rpm=30 => 0.5 mt/ms):
    ;;    polling every 1ms for 2000ms must earn 1000 mt (1 full token), zero starvation!
    (let ((r-sub (make-gov-router 2)))
      (traffic-governance-install-proto! r-sub (make-proto-with-burst 1 30 0) reset-buckets?: #t)
      (assert-eq! 'sub-init-admit (traffic-governance-admit-token! r-sub "slow" #f now-ms: 10000) 'admitted)
      (assert-eq! 'sub-empty-429  (traffic-governance-admit-token! r-sub "slow" #f now-ms: 10000) 'rate-limited)
      ;; Backwards timestamp must NEVER grant free refill or regress last-ms
      (assert-eq! 'sub-backwards-429 (traffic-governance-admit-token! r-sub "slow" #f now-ms: 5000) 'rate-limited)
      ;; 1999 individual 1ms polls -> 999.5 mt (< 1000 -> still 429)
      (let lp ((dt 1))
        (when (fx< dt 2000)
          (assert-eq! 'sub-poll-429 (traffic-governance-admit-token! r-sub "slow" #f now-ms: (fx+ 10000 dt)) 'rate-limited)
          (lp (fx+ dt 1))))
      ;; At +2000ms exact remainder reaches 1000 mt -> MUST admit!
      (assert-eq! 'sub-poll-2000ms-admit (traffic-governance-admit-token! r-sub "slow" #f now-ms: 12000) 'admitted)))
  (displayln "[REFUTE-PROBE] kind=boundary id=cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim"))

;; Live Red-Team Concurrency Probe:
;; 4 concurrent threads racing `traffic-governance-install-proto!`,
;; `traffic-governance-admit-token!`, `traffic-governance-telemetry-snapshot`,
;; and wait-free inflight enter/leave.
(def (run-concurrent-proto-clamp-and-snapshot-probe!)
  (let ((r (make-gov-router 4)))
    (traffic-governance-install-proto! r (make-proto-with-burst 4 600 25) reset-buckets?: #t)
    (let* ((t1 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 64)
                       (traffic-governance-install-proto!
                         r (make-proto-with-burst (if (fx= (fxand i 1) 0) 2 6) 600 25)
                         reset-buckets?: #f)
                       (lp (fx+ i 1)))))))
           (t2 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 96)
                       (traffic-governance-admit-token!
                         r (string-append "ten-" (number->string (fxand i 7))) #f now-ms: (fx+ 1000 i))
                       (lp (fx+ i 1)))))))
           (t3 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 64)
                       (cluster-traffic-governance-enter-inflight! r)
                       (cluster-traffic-governance-leave-inflight! r)
                       (cluster-traffic-governance-leave-inflight! r)
                       (lp (fx+ i 1)))))))
           (t4 (make-thread
                 (lambda ()
                   (let lp ((i 0))
                     (when (fx< i 64)
                       (let ((snap (traffic-governance-telemetry-snapshot r)))
                         (unless (fx>= (snap-ref snap 'active-inflight) 0)
                           (fail! 'race-inflight-neg snap))
                         (unless (fx<= (snap-ref snap 'bucket-count) 4)
                           (fail! 'race-bucket-overflow snap)))
                       (lp (fx+ i 1))))))))
      (for-each thread-start! (list t1 t2 t3 t4))
      (for-each thread-join! (list t1 t2 t3 t4))
      (let ((snap (traffic-governance-telemetry-snapshot r)))
        (assert-eq! 'post-race-inflight-nonneg (fx>= (snap-ref snap 'active-inflight) 0) #t)
        (assert-eq! 'post-race-buckets-bounded (fx<= (snap-ref snap 'bucket-count) 4) #t))))
  ;; Verify atomic read-modify-install (`traffic-governance-update-proto!`) loses zero disjoint updates
  (let* ((r2 (make-gov-router 4))
         (u1 (make-thread
               (lambda ()
                 (traffic-governance-update-proto!
                   r2 (lambda (base) (.+ base (.o tenant-cluster-burst: 17)))))))
         (u2 (make-thread
               (lambda ()
                 (traffic-governance-update-proto!
                   r2 (lambda (base) (.+ base (.o tenant-cluster-max-rpm: 777))))))))
    (thread-start! u1)
    (thread-start! u2)
    (thread-join! u1)
    (thread-join! u2)
    (let ((cur (traffic-governance-current-proto r2)))
      (assert-eq! 'atomic-update-kept-burst (.ref cur 'tenant-cluster-burst) 17)
      (assert-eq! 'atomic-update-kept-rpm (.ref cur 'tenant-cluster-max-rpm) 777))
    ;; Sync canary weight with non-empty vs empty live canary target
    (traffic-governance-install-canary! r2 "b-canary" 10)
    (traffic-governance-update-proto! r2
      (lambda (cur) (.+ cur (.o canary-weight-percent: 40)))
      sync-canary-weight?: #t)
    (assert-eq! 'canary-nonempty-target (cdr (assq 'canary-weight-percent (traffic-governance-telemetry-snapshot r2))) 40)
    (traffic-governance-install-canary! r2 "" 0)
    (traffic-governance-update-proto! r2
      (lambda (cur) (.+ cur (.o canary-weight-percent: 40)))
      sync-canary-weight?: #t)
    (assert-eq! 'canary-empty-target-zeroed (cdr (assq 'canary-weight-percent (traffic-governance-telemetry-snapshot r2))) 0))
  (emit-refute-probe! "concurrency" "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot"))

(def (main . args)
  (run-itf-batch!
    args
    replay-itf-trace!
    (lambda ()
      (run-canary-clamp-and-lossless-reclaim-probe!)
      (run-concurrent-proto-clamp-and-snapshot-probe!))))
