;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Residency Test Suite for
;;;   - `std/lease/memory-floor-governor.ss`
;;;   - `std/lease/memory-floor-reclaim.ss`
;;; Verifies RT-10..RT-14 7D quota conservation, anti-pinning-deadlock reserve,
;;; 4-stage reclamation ladder, RAII wave-borrow pinning, aux hibernation &
;;; nominal-only rehydration, and fail-closed OS pressure/close fences.

(import :std/test
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/std/lease/memory-floor-reclaim)

(export memory-floor-residency-pbt-test)

(def memory-floor-residency-pbt-test
  (test-suite "Std.Lease Single-Machine Memory-Floor Residency Governor & Reclaim PBT"

    (test-case "1. 5 GiB floor co-residency, 4-stage reclaim ladder, aux hibernate & primary admission"
      (let* ((gov (make-memory-floor-governor 16384 SingleMachineFiveGigFloorPolicy.
                                              live-avail-mib: 14000))
             (hib-calls 0)
             (reh-calls 0)
             (ev-calls  0))
        (check (memory-floor-governor? gov) => #t)
        (check (floor-governor-closed? gov) => #f)
        (check (floor-governor-admit-allowed? gov) => #t)
        ;; Explicit init live-avail-mib MUST be honored instead of defaulting to total-ram-mib
        (check (hash-get (floor-governor-snapshot gov) "live_avail_mib") => 14000)
        ;; Register evictable DELC-KV liquid slab (800 MiB) + overclock pool (400 MiB)
        (check (floor-governor-register-delc-slab! gov 'kv-slab-1 'liquid 800 #f #f) => #t)
        (check (floor-governor-register-delc-slab! gov 'kv-slab-1 'liquid 800 #f #f) => #f)
        (check (floor-governor-register-delc-slab! gov 'kv-bad 'invalid 100 #f #f) => #f)
        ;; DELC-slab wave borrow acquire, release, and double-release rejection
        (check (floor-governor-acquire-wave-borrow! gov 'delc-slab 'kv-slab-1) => #t)
        (check (floor-governor-release-wave-borrow! gov 'delc-slab 'kv-slab-1) => #t)
        (check (floor-governor-release-wave-borrow! gov 'delc-slab 'kv-slab-1) => #f)
        (check (floor-governor-register-overclock-pool! gov 'oc-pool-1 400 128) => #t)
        (check (floor-governor-register-overclock-pool! gov 'oc-pool-1 400 128) => #f)
        ;; Admit aux-decision model (1600 spine + 600 slice + 200 scratch = 2400 <= 2800 aux cap)
        (let* ((aux-spec (make-floor-model-spec 'aux-judge 'aux-decision 1600 600 200 4000))
               (v-aux    (floor-governor-admit-model! gov aux-spec)))
          (check (floor-admission-verdict-admitted? v-aux) => #t)
          (check (floor-admission-verdict-reason v-aux) => 'admitted)
          (check (floor-governor-model-state gov 'aux-judge) => 'active))
        ;; Register physical hibernate/rehydrate/evict actuators
        (check (floor-governor-register-model-actuator!
                 gov 'aux-judge
                 hibernate-fn: (lambda () (set! hib-calls (+ hib-calls 1)) #t)
                 rehydrate-fn: (lambda () (set! reh-calls (+ reh-calls 1)) #t)
                 evict-slices-fn: (lambda (need) (set! ev-calls (+ ev-calls 1)) (fxmin need 600)))
               => #t)
        ;; Active wave borrow pins aux against release & hibernation until released
        (check (floor-governor-acquire-wave-borrow! gov 'model 'aux-judge) => #t)
        (check (floor-governor-model-borrows gov 'aux-judge) => 1)
        (check (floor-governor-release-model! gov 'aux-judge) => #f)
        (check (floor-governor-request-aux-hibernate! gov 'aux-judge) => #f)
        (check (floor-governor-release-wave-borrow! gov 'model 'aux-judge) => #t)
        (check (floor-governor-model-borrows gov 'aux-judge) => 0)
        ;; Small deficit (200 MiB) satisfied by Stage 1 DELC-KV condense MUST NOT spuriously hibernate aux!
        (let-values (((f-small _tr-small) (floor-governor-run-reclaim-ladder! gov 200 #t)))
          (check (>= f-small 200) => #t)
          (check (floor-governor-model-state gov 'aux-judge) => 'active)
          (check hib-calls => 0))
        ;; Admit streaming primary (2400 spine + 800 slice + 256 scratch = 3456 MiB):
        ;; requires reclaiming DELC-KV + overclock + hibernating aux so floor & pinning stay safe!
        (let* ((pri-spec (make-floor-model-spec 'pri-main 'primary 2400 800 256 28000))
               (v-pri    (floor-governor-admit-model! gov pri-spec)))
          (check (floor-admission-verdict-admitted? v-pri) => #t)
          (check (> (floor-admission-verdict-reclaimed-mib v-pri) 0) => #t)
          (check (floor-governor-model-state gov 'pri-main) => 'active)
          (check (floor-governor-model-state gov 'aux-judge) => 'hibernated)
          (check (> hib-calls 0) => #t))
        ;; Release primary -> nominal rehydration of aux succeeds!
        (check (floor-governor-release-model! gov 'pri-main) => #t)
        (check (floor-governor-model-state gov 'pri-main) => 'unmounted)
        ;; Under warn pressure, aux rehydration MUST be blocked fail-closed!
        (check (floor-governor-update-telemetry! gov 12000 'warn) => 'warn)
        (check (floor-governor-rehydrate-aux! gov 'aux-judge) => #f)
        ;; Return to nominal pressure -> aux rehydrates cleanly!
        (check (floor-governor-update-telemetry! gov 14000 'nominal) => 'nominal)
        (check (floor-governor-rehydrate-aux! gov 'aux-judge) => #t)
        (check (floor-governor-model-state gov 'aux-judge) => 'active)
        (check (> reh-calls 0) => #t)
        (let ((snap (floor-governor-snapshot gov)))
          (check (hash-table? snap) => #t)
          (check (hash-get snap "closed") => #f)
          (check (hash-get snap "effective_floor_mib") => 5120)
          (check (> (hash-get snap "headroom_mib") 0) => #t))
        ;; Release aux and close governor
        (check (floor-governor-release-model! gov 'aux-judge) => #t)
        (check (floor-governor-close! gov) => 0)
        (check (floor-governor-closed? gov) => #t)
        (check (floor-governor-admit-allowed? gov) => #f)))

    (test-case "2. Fail-closed admission denials: oversize floor, aux cap, pinning deadlock & critical pressure"
      (let ((gov (make-memory-floor-governor 16384 SingleMachineFiveGigFloorPolicy.
                                             live-avail-mib: 14000)))
        ;; Exceeds hard 5120 MiB floor
        (let ((v-big (floor-governor-admit-model!
                       gov (make-floor-model-spec 'too-big 'primary 4000 1000 500 32000))))
          (check (floor-admission-verdict-admitted? v-big) => #f)
          (check (floor-admission-verdict-reason v-big) => 'exceeds-hard-memory-floor))
        ;; Exceeds aux cap (2800 MiB)
        (let ((v-aux-big (floor-governor-admit-model!
                           gov (make-floor-model-spec 'aux-huge 'aux-decision 2200 600 200 6000))))
          (check (floor-admission-verdict-admitted? v-aux-big) => #f)
          (check (floor-admission-verdict-reason v-aux-big) => 'aux-cap-exceeded))
        ;; Exceeds anti-pinning-deadlock reserve (75% of 5120 = 3840 MiB max pinned)
        (let ((v-pin (floor-governor-admit-model!
                       gov (make-floor-model-spec 'pin-bomb 'primary 4200 200 256 16000))))
          (check (floor-admission-verdict-admitted? v-pin) => #f)
          (check (floor-admission-verdict-reason v-pin) => 'pinning-deadlock-reserve-breached))
        ;; Warn pressure denies new aux model
        (check (floor-governor-update-telemetry! gov 12000 'warn) => 'warn)
        (let ((v-warn (floor-governor-admit-model!
                        gov (make-floor-model-spec 'aux-warn 'aux-decision 800 200 100 2000))))
          (check (floor-admission-verdict-admitted? v-warn) => #f)
          (check (floor-admission-verdict-reason v-warn) => 'os-pressure-warn-deny-aux))
        ;; Critical pressure opens circuit breaker for all models
        (check (floor-governor-update-telemetry! gov 6000 'critical) => 'critical)
        (check (floor-governor-admit-allowed? gov) => #f)
        (let ((v-crit (floor-governor-admit-model!
                        gov (make-floor-model-spec 'pri-crit 'primary 1000 200 256 8000))))
          (check (floor-admission-verdict-admitted? v-crit) => #f)
          (check (floor-admission-verdict-reason v-crit) => 'os-pressure-critical-circuit-open))
        ;; Explicit manual reclaim ladder with pure floor deficit (pin-deficit=0) MUST reach Stage 4 aux hibernate!
        (let ((gov2 (make-memory-floor-governor 16384 SingleMachineFiveGigFloorPolicy. live-avail-mib: 14000)))
          (check (floor-admission-verdict-admitted?
                   (floor-governor-admit-model! gov2 (make-floor-model-spec 'aux-s4 'aux-decision 1200 200 200 3000)))
                 => #t)
          (let-values (((freed _trace) (floor-governor-run-reclaim-ladder! gov2 1500 #t)))
            (check (>= freed 1200) => #t)
            (check (floor-governor-model-state gov2 'aux-s4) => 'hibernated))
          (floor-governor-close! gov2))
        (floor-governor-close! gov)
        (let ((v-cl (floor-governor-admit-model!
                      gov (make-floor-model-spec 'pri-closed 'primary 500 100 100 2000))))
          (check (floor-admission-verdict-admitted? v-cl) => #f)
          (check (floor-admission-verdict-reason v-cl) => 'governor-closed))))

    (test-case "3. Pin-only reclaim, co-residency block telemetry, live-avail ceiling, C4 OC order & partial slice eviction"
      ;; (a) Pure pin-deficit reclaim (need-f=0, need-p>0) + second-primary co-residency block telemetry + live-avail credit cap
      (let ((gov3 (make-memory-floor-governor 16384 SingleMachineFiveGigFloorPolicy.
                                              live-avail-mib: 14000)))
        (check (floor-admission-verdict-admitted?
                 (floor-governor-admit-model! gov3 (make-floor-model-spec 'aux-pin 'aux-decision 1500 100 100 3000)))
               => #t)
        ;; Primary total 2700 + 1700 = 4400 <= 5120 (need-f=0), but pinned 1500+2500 = 4000 > 3840 (need-p=160 > 0)
        (let ((v-p (floor-governor-admit-model! gov3 (make-floor-model-spec 'pri-pin 'primary 2500 100 100 8000))))
          (check (floor-admission-verdict-admitted? v-p) => #t)
          (check (floor-governor-model-state gov3 'aux-pin) => 'hibernated))
        ;; Second primary denied by ledger while ecnt > 0 must increment co_residency_blocks
        (let* ((before-blocks (hash-get (floor-governor-snapshot gov3) "co_residency_blocks"))
               (v-dup-pri (floor-governor-admit-model!
                            gov3 (make-floor-model-spec 'pri-second 'primary 400 100 100 4000)))
               (after-blocks (hash-get (floor-governor-snapshot gov3) "co_residency_blocks")))
          (check (floor-admission-verdict-admitted? v-dup-pri) => #f)
          (check after-blocks => (fx+ before-blocks 1)))
        ;; Releasing primary credits live_avail back to 14000 (never falsely saturating to total-ram-mib 16384)
        (check (floor-governor-release-model! gov3 'pri-pin) => #t)
        (check (hash-get (floor-governor-snapshot gov3) "live_avail_mib") => 14000)
        (floor-governor-close! gov3))
      ;; (b) Overclock Stage-2 C4-rank descending shed priority & Stage-3 partial cold-layer slice eviction
      (let ((gov4 (make-memory-floor-governor 16384 SingleMachineFiveGigFloorPolicy.
                                              live-avail-mib: 14000)))
        (check (floor-governor-register-overclock-pool! gov4 'oc-low 200 10) => #t)
        (check (floor-governor-register-overclock-pool! gov4 'oc-high 200 90) => #t)
        (let-values (((f-oc tr-oc) (floor-governor-run-reclaim-ladder! gov4 150 #f)))
          (check f-oc => 200)
          ;; Higher c4-rank pool ('oc-high, rank 90) MUST be shed before 'oc-low (rank 10)
          (check (car tr-oc) => '(overclock-hot-pool-shed oc-high 200)))
        ;; Shed remaining oc-low so Stage 3 partial slice eviction runs cleanly
        (floor-governor-run-reclaim-ladder! gov4 200 #f)
        (check (floor-admission-verdict-admitted?
                 (floor-governor-admit-model! gov4 (make-floor-model-spec 'pri-sl 'primary 1000 600 200 4000)))
               => #t)
        (let-values (((f-sl _tr-sl) (floor-governor-run-reclaim-ladder! gov4 250 #f)))
          (let ((snap (floor-governor-snapshot gov4)))
            (check f-sl => 250)
            (check (hash-get snap "layer_slice_mib") => 350)
            (check (hash-get snap "reclaim_layer_slice_evicted_mib") => 250)))
        (floor-governor-close! gov4)))))
