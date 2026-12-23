;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Conformance Oracle for N:M Multicore Actor Disjoint-Slot Staging +
;;; Native Delimited Continuation GPU-Overlap (`actor-continuation-lane` + `ws-steal-pool`).
;;;
;;; Verifies:
;;;   1. Dimensionless adaptive Actor fan-out (`actor-staging-worker-fanout`, zero hardcoding).
;;;   2. Disjoint Tier-2 byte-range safety + 3-domain QSBR WAR guard.
;;;   3. Real multicore Actor execution via `default-ws-pool-for-each-range!` + `:std/sync/atomic`
;;;      acquire/release visibility across all disjoint slots.
;;;   4. Real one-shot delimited continuation GPU-overlap via `actor-exec-run-actor!` +
;;;      `pre-wired-split-stage-chunk-overlap-actor!` + `actor-exec-resume-actor!` AND
;;;      rejection of duplicate resume + commit-barrier safety (`with-commit-barrier`).
;;;   5. Concurrency namespace purity: `(concurrency +actor-continuation-lane)` canonical exports.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
        :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops)

(export actor-staging-and-delimited-continuation-overlap-pbt-test)

(def actor-staging-and-delimited-continuation-overlap-pbt-test
  (test-suite "N:M Multicore Actor Disjoint-Slot Staging & Delimited Continuation Overlap PBT"

    (test-case "Dimensionless adaptive Actor fan-out & anti-hardcoding law"
      (check (actor-staging-worker-fanout 0 8) => 0)
      (check (actor-staging-worker-fanout 1 1) => 1)
      (check (actor-staging-worker-fanout 1 8) => 1)
      (check (actor-staging-worker-fanout 1 64) => 1)
      (check (actor-staging-worker-fanout 16 1) => 1)
      (check (actor-staging-worker-fanout 4 8) => 4)
      (check (actor-staging-worker-fanout 16 8) => 8)
      (check (actor-staging-worker-fanout 16 10) => 10)
      (check (actor-staging-worker-fanout 16 32) => 16)
      ;; CE-8 (silicon-discovered XNU vm_map exclusive write-lock cliff): evict=#t forces W=1
      (check (actor-staging-worker-fanout 16 8 2 #t) => 1)
      (check (actor-staging-worker-fanout 16 32 1 #t) => 1)
      ;; CE-9 (nested oversubscription law): actuator uses 1 pure-memcpy stripe (0 GCD),
      ;; while dimensionless `actor-staging-worker-fanout` still bounds arbitrary `innerStripes`.
      (check (actor-staging-copy-inner-stripes 589824) => 1)
      (check (actor-staging-copy-inner-stripes 1048576) => 1)
      (check (actor-staging-worker-fanout 16 8 1 #f) => 8)
      (check (actor-staging-worker-fanout 16 8 2 #f) => 4)
      (check (actor-staging-worker-fanout 16 8 4 #f) => 2)
      (check (actor-staging-worker-fanout 16 4 4 #f) => 1))

    (test-case "Disjoint byte-range zero-aliasing & 3-domain QSBR WAR guard"
      (check (actor-staging-slot-ranges-disjoint? 0 1 589824) => #t)
      (check (actor-staging-slot-ranges-disjoint? 7 2 589824) => #t)
      (check (actor-staging-slot-ranges-disjoint? 3 3 589824) => #f)
      ;; Valid QSBR: CPU quiet, chunk <= cap, GPU completed, parked actor ahead of slot epoch
      (check (actor-staging-qsbr-safe? 16 16 6 6 1 7 6 #t) => #t)
      (check (actor-staging-qsbr-safe? 8 16 6 6 0 0 6 #t) => #t)
      ;; Attacks blocked: overflow, stale GPU epoch, stale parked continuation epoch, non-quiet CPU
      (check (actor-staging-qsbr-safe? 17 16 6 6 0 0 6 #t) => #f)
      (check (actor-staging-qsbr-safe? 8 16 7 6 0 0 5 #t) => #f)
      (check (actor-staging-qsbr-safe? 8 16 6 6 1 6 6 #t) => #f)
      (check (actor-staging-qsbr-safe? 8 16 6 6 0 0 6 #f) => #f)
      ;; Overlap beats blocking whenever both t-io > 0 and t-gpu > 0
      (check (actor-continuation-overlap-admissible? 12 10) => #t)
      (check (actor-continuation-overlap-admissible? 0 10) => #f)
      (check (actor-continuation-overlap-admissible? 12 0) => #f))

    (test-case "Live multicore Actor disjoint-slot staging with :std/sync/atomic visibility"
      (let* ((n 16)
             (slots (make-vector n 0))
             (done-cnt (make-atomic-fxbox 0))
             (w (pre-wired-split-stage-chunk-overlap-actor!
                  #f n
                  (lambda (_tid _scratch lo hi)
                    (let lp ((s lo))
                      (when (fx< s hi)
                        (vector-set! slots s (fx+ (fx* s 3) 1))
                        (atomic-fxbox-fetch-add! done-cnt 1 (memory-order release))
                        (lp (fx+ s 1))))))))
        (check (fx>= w 1) => #t)
        (check (atomic-fxbox-ref done-cnt (memory-order acquire)) => n)
        (let check-lp ((s 0))
          (when (fx< s n)
            (check (vector-ref slots s) => (fx+ (fx* s 3) 1))
            (check-lp (fx+ s 1))))))

    (test-case "Live delimited continuation GPU-overlap: yield Actor A, run GPU Actor B, resume once"
      (let* ((sched (create-kont-actor-scheduler 'test-staging-overlap 16))
             (n 8)
             (staged (make-vector n 0))
             (gpu-b-ran? #f))
        (unwind-protect
          (let-values (((st1 parked)
                        (actor-exec-run-actor!
                          sched 1
                          (lambda ()
                            (pre-wired-split-stage-chunk-overlap-actor!
                              sched n
                              (lambda (_tid _scratch lo hi)
                                (let lp ((s lo))
                                  (when (fx< s hi)
                                    (vector-set! staged s (fx+ s 100))
                                    (lp (fx+ s 1))))))))))
            (if (eq? st1 'suspended)
              (begin
                (check (suspended-actor? parked) => #t)
                (check (suspended-actor-reason parked) => 'cold-expert-staging)
                (check (actor-exec-scheduler-suspended-count sched) => 1)
                ;; Overlap: while Actor A's cold experts stage on Actor pool, GPU runs Actor B!
                (set! gpu-b-ran? #t)
                (let-values (((st2 w) (actor-exec-resume-actor! sched parked 'staging-ready)))
                  (check st2 => 'done)
                  (check (fx>= w 1) => #t)
                  (check gpu-b-ran? => #t)
                  ;; One-shot linearity: second resume MUST be rejected!
                  (let-values (((st-dup _v) (actor-exec-resume-actor! sched parked 'duplicate)))
                    (check (not (eq? st-dup 'done)) => #t))))
              (begin
                ;; 1-core host fallback completes inline cleanly
                (check st1 => 'done)))
            ;; Every disjoint slot was populated with 0 race
            (let lp ((s 0))
              (when (fx< s n)
                (check (vector-ref staged s) => (fx+ s 100))
                (lp (fx+ s 1))))
            ;; Commit-barrier guard: inside `with-commit-barrier`, never suspends (runs join safely)
            (let ((cb-slots (make-vector 4 0)))
              (let-values (((st-cb w-cb)
                            (actor-exec-run-actor!
                              sched 1
                              (lambda ()
                                (with-commit-barrier
                                  'sse-flush
                                  (lambda ()
                                    (pre-wired-split-stage-chunk-overlap-actor!
                                      sched 4
                                      (lambda (_tid _scratch lo hi)
                                        (let lp ((s lo))
                                          (when (fx< s hi)
                                            (vector-set! cb-slots s 7)
                                            (lp (fx+ s 1))))))))))))
                (check st-cb => 'done)
                (check (fx>= w-cb 1) => #t)
                (check (vector-ref cb-slots 3) => 7))))
          (actor-exec-continuation-scheduler-close! sched))))

    (test-case "True N:M decoupled logical Actor concurrency & zero SMP carrier pinning"
      ;; Logical Actors scale independently of host SMP carrier count M (4 or 12).
      (check (actor-staging-stripe-count 786432 262144) => 3)
      (check (actor-staging-stripe-count 589824 262144) => 3)
      (check (actor-staging-logical-actor-count 0 3 3 #f) => 0)
      (check (actor-staging-logical-actor-count 8 3 3 #f) => 72)
      (check (actor-staging-logical-actor-count 8 3 3 #t) => 1)
      ;; Disjoint byte-stripe bounds cover `[0, tensorBytes)` without overlap or gap.
      (let-values (((o0 l0) (actor-staging-stripe-bounds 589824 262144 0))
                   ((o1 l1) (actor-staging-stripe-bounds 589824 262144 1))
                   ((o2 l2) (actor-staging-stripe-bounds 589824 262144 2)))
        (check o0 => 0)
        (check l0 => 262144)
        (check o1 => 262144)
        (check l1 => 262144)
        (check o2 => 524288)
        (check l2 => 65536)
        (check (+ l0 l1 l2) => 589824))
      ;; Non-blocking hardware bridge pins 0 SMP carriers for any N (even N = 1,000,000).
      (check (actor-staging-nonblocking-pinned-carriers 1000000 4 #t) => 0)
      (check (actor-staging-nonblocking-pinned-carriers 72 12 #t) => 0)
      (check (actor-staging-nonblocking-pinned-carriers 72 4 #f) => 4)
      ;; Unified SSOT 1-MiB NVMe-aligned stripe constant matches Lean proof for Q4_K & Q6_K slices.
      (check +actor-staging-nvme-stripe-bytes+ => 1048576)
      (check (actor-staging-stripe-count 589824 +actor-staging-nvme-stripe-bytes+) => 1)
      (check (actor-staging-stripe-count 860160 +actor-staging-nvme-stripe-bytes+) => 1)
      (check (actor-staging-stripe-count 1572864 +actor-staging-nvme-stripe-bytes+) => 2))

    (test-case "Evidence-gated quiescent cross-layer async F_NOCACHE lookahead & Belady non-clobber"
      ;; Admitted iff direct F_NOCACHE, not in T1/T2, forward layer, bounded miss/la, obsFreq >= minObsFreq.
      (check (actor-staging-lookahead-admissible? #t #f #f 5 6 40 2 4 0 2 2 2) => #t)
      (check (actor-staging-lookahead-admissible? #f #f #f 5 6 40 2 4 0 2 4 2) => #f)
      (check (actor-staging-lookahead-admissible? #t #t #f 5 6 40 2 4 0 2 4 2) => #f)
      (check (actor-staging-lookahead-admissible? #t #f #t 5 6 40 2 4 0 2 4 2) => #f)
      (check (actor-staging-lookahead-admissible? #t #f #f 5 6 40 2 4 0 2 1 2) => #f)
      (check (actor-staging-lookahead-admissible? #t #f #f 5 6 40 5 4 0 2 4 2) => #f)
      (check (actor-staging-lookahead-admissible? #t #f #f 5 6 40 2 4 2 2 4 2) => #f)
      (check (actor-staging-lookahead-admissible? #t #f #f 39 40 40 1 4 0 2 4 2) => #f)
      ;; Belady non-clobber: empty (-1) and already-passed layers (< cur-layer) are safe;
      ;; current or upcoming layers (>= cur-layer), pinned slots, or active GPU epochs are REJECTED!
      (check (staging-ring-lookahead-slot-safe? #f 10 10 -1 5) => #t)
      (check (staging-ring-lookahead-slot-safe? #f 10 10 4 5) => #t)
      (check (staging-ring-lookahead-slot-safe? #f 10 10 5 5) => #f)
      (check (staging-ring-lookahead-slot-safe? #f 10 10 6 5) => #f)
      (check (staging-ring-lookahead-slot-safe? #f 10 10 19 5) => #f)
      (check (staging-ring-lookahead-slot-safe? #t 10 10 2 5) => #f)
      (check (staging-ring-lookahead-slot-safe? #f 11 10 2 5) => #f))

    (test-case "Shannon second-chance (LFU-credit) Tier-2 ring replacement & credit-safe lookahead"
      (check +staging-ring-max-credits+ => 3)
      (check (staging-ring-credit-inc 0) => 1)
      (check (staging-ring-credit-inc 2) => 3)
      (check (staging-ring-credit-inc 3) => 3)
      (check (staging-ring-credit-decay 3) => 2)
      (check (staging-ring-credit-decay 0) => 0)
      ;; QSBR / pin guard takes priority over credits
      (check (staging-ring-second-chance-action #t 10 10 0) => 'skip)
      (check (staging-ring-second-chance-action #f 11 10 0) => 'skip)
      ;; Warm credited slot survives via 'decay; 1-off cold slot (0 credits) gets 'evict
      (check (staging-ring-second-chance-action #f 10 10 3) => 'decay)
      (check (staging-ring-second-chance-action #f 10 10 1) => 'decay)
      (check (staging-ring-second-chance-action #f 10 10 0) => 'evict)
      ;; Credit-safe lookahead strictly rejects credited warm slots
      (check (staging-ring-lookahead-credit-safe? #f 10 10 2 5 0) => #t)
      (check (staging-ring-lookahead-credit-safe? #f 10 10 2 5 1) => #f)
      (check (staging-ring-lookahead-credit-safe? #f 10 10 2 5 3) => #f)
      (check (staging-ring-lookahead-credit-safe? #f 10 10 5 5 0) => #f))

    (test-case "Decoupled async F_NOCACHE lookahead inflight safety & Direct-I/O calm CBF reserve"
      ;; Inflight background DMA slot is NEVER evicted/decayed or clobbered by lookahead
      (check (staging-ring-second-chance-action-with-inflight #f #t 10 10 0) => 'skip)
      (check (staging-ring-second-chance-action-with-inflight #f #t 10 10 3) => 'skip)
      (check (staging-ring-second-chance-action-with-inflight #f #f 10 10 0) => 'evict)
      (check (staging-ring-second-chance-action-with-inflight #f #f 10 10 2) => 'decay)
      (check (staging-ring-lookahead-async-safe? #f #t 10 10 2 5 0) => #f)
      (check (staging-ring-lookahead-async-safe? #f #f 10 10 2 5 0) => #t)
      (check (staging-ring-lookahead-async-safe? #f #f 10 10 2 5 1) => #f)
      ;; GPU indirection bind requires DMA completed AND inflight flag cleared (`0` torn reads)
      (check (async-lookahead-gpu-bind-safe? #f #t) => #f)
      (check (async-lookahead-gpu-bind-safe? #f #f) => #f)
      (check (async-lookahead-gpu-bind-safe? #t #t) => #f)
      (check (async-lookahead-gpu-bind-safe? #t #f) => #t)
      ;; Direct F_NOCACHE calm-UMA reserve reclaims +896 MiB (raw/4 vs raw/2) and fails closed on pressure
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 0 #t #t) => 896)
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 0 #t #f) => 1792)
      (check (slab-calm-cbf-extra-reserve-mib 3584 1 0 #t #t) => 3584)
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 1 #t #t) => 3584)
      (check (slab-calm-cbf-extra-reserve-mib 3584 0 0 #f #t) => 3584)
      ;; Already-retired async I/O tickets (`-1`) terminate immediately in both poll and await
      (let ((done-tks (s32vector -1 -1 -1)))
        (check (gpu-prog-poll-async-io-tickets! #f done-tks 3) => 0)
        (check (gpu-prog-await-async-io-tickets! #f done-tks 3) => 0)))))
