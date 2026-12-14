;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-thread regression stress suite for:
;;;   1. Exact CAS return-value comparisons (`eq?` / `fx=`) across COW registries,
;;;      generational handle pools, tier block pools, lock-free arena directories,
;;;      and event-driven wire guards;
;;;   2. Unified single-CAS generational handle pool double-release exclusion;
;;;   3. SpinLock-free `runtime/` coordinators (`quiescent-catalog-coordinator`
;;;      CLH FIFO gate) and wait-free/lock-free bounded `federated-tile-catalog-inbox`.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-platforms
        :tao3k/kontinuum/runtime/substrate-bridge/execution-residency-governor
        :tao3k/kontinuum/runtime/recurrent-state/features/tier-block-pool/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/lockfree-arena-directory/objects
        :tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/gossip)

(export cas-return-value-and-runtime-spinlock-free-test)

(def (%run-parallel-workers n-threads thunk-for-tid)
  (let* ((start-b (make-atomic-fxbox 0))
         (ths (let lp ((t 0) (acc '()))
                (if (fx>= t n-threads)
                  (reverse acc)
                  (let ((tid t))
                    (lp (fx+ t 1)
                        (cons (spawn
                                (lambda ()
                                  (let spin ()
                                    (unless (fx= (atomic-fxbox-ref start-b (memory-order acquire)) 1)
                                      (thread-yield!)
                                      (spin)))
                                  (thunk-for-tid tid)))
                              acc)))))))
    (atomic-fxbox-set! start-b 1 (memory-order release))
    (map thread-join! ths)))

(def cas-return-value-and-runtime-spinlock-free-test
  (test-suite "Exact CAS return-value safety & SpinLock-free runtime coordinators"

    (test-case "cow-registry-put! preserves all 320 concurrent writes under 8 threads"
      (let ((reg (make-cow-registry '())))
        (%run-parallel-workers 8
          (lambda (tid)
            (let lp ((i 0))
              (when (fx< i 40)
                (let ((k (fx+ (fx* tid 100) i)))
                  (cow-registry-put! reg k (fx+ k 7)))
                (lp (fx+ i 1))))))
        (check (length (cow-registry-keys reg)) => 320)
        (let lp ((t 0))
          (when (fx< t 8)
            (let lp2 ((i 0))
              (when (fx< i 40)
                (let ((k (fx+ (fx* t 100) i)))
                  (check (cow-registry-get reg k #f) => (fx+ k 7)))
                (lp2 (fx+ i 1))))
            (lp (fx+ t 1))))))

    (test-case "device-handle-pool single-CAS release excludes concurrent double-release"
      (let* ((pool (new-device-handle-pool))
             (tok  (device-handle-pool-acquire-buf! pool 4096)))
        (check (device-handle-token? tok) => #t)
        (check (device-handle-pool-valid-token? pool tok) => #t)
        (let* ((wins-b (make-atomic-fxbox 0))
               (_res   (%run-parallel-workers 8
                         (lambda (_tid)
                           (when (device-handle-pool-release-buf! pool tok)
                             (atomic-fxbox-fetch-add! wins-b 1 (memory-order relaxed))))))
               (stats  (device-handle-pool-stats pool)))
          (check (atomic-fxbox-ref wins-b (memory-order acquire)) => 1)
          (check (device-handle-pool-valid-token? pool tok) => #f)
          (check (cdr (assq 'allocated-bufs stats)) => 1)
          (check (cdr (assq 'live-bufs stats)) => 0)
          (check (cdr (assq 'free-bufs stats)) => 1)))
      ;; 8 threads acquiring & releasing concurrently preserve live + free == allocated
      (let ((pool (new-device-handle-pool)))
        (%run-parallel-workers 8
          (lambda (_tid)
            (let lp ((i 0))
              (when (fx< i 25)
                (let ((t (device-handle-pool-acquire-buf! pool 2048)))
                  (when (device-handle-token? t)
                    (check (device-handle-pool-release-buf! pool t) => #t)))
                (lp (fx+ i 1))))))
        (let* ((stats (device-handle-pool-stats pool))
               (alloc (cdr (assq 'allocated-bufs stats)))
               (free  (cdr (assq 'free-bufs stats)))
               (live  (cdr (assq 'live-bufs stats))))
          (check live => 0)
          (check (fx= (fx+ live free) alloc) => #t))))

    (test-case "tier-block-pool 8-thread alloc/dedup/migrate/release preserves exact counts"
      (let ((box (create-tier-pool-box 16)))
        (let ((results
                (%run-parallel-workers 8
                  (lambda (tid)
                    (let lp ((i 0) (ids '()))
                      (if (fx>= i 15)
                        ids
                        (let* ((key (string-append "blk-" (number->string tid) "-" (number->string i)))
                               (id  (tier-pool-alloc-or-reuse! box key 4096)))
                          (when (fx= (fxmodulo i 3) 0)
                            (tier-pool-set-tier! box id 'dram))
                          (lp (fx+ i 1) (cons id ids)))))))))
          (let ((st (tier-pool-snapshot-ref box)))
            (check (tier-pool-snapshot-live-blocks st) => 120)
            (check (tier-pool-snapshot-alloc-count st) => 120)
            (check (fx+ (tier-pool-snapshot-hbm-blocks st)
                        (fx+ (tier-pool-snapshot-dram-blocks st)
                             (tier-pool-snapshot-rdma-blocks st)))
                   => 120))
          ;; Release all 120 concurrently across 8 threads
          (let ((freed-list
                  (%run-parallel-workers 8
                    (lambda (tid)
                      (tier-pool-release-blocks! box (list-ref results tid))))))
            (check (apply + freed-list) => 120)
            (let ((st2 (tier-pool-snapshot-ref box)))
              (check (tier-pool-snapshot-live-blocks st2) => 0)
              (check (tier-pool-snapshot-hbm-blocks st2) => 0)
              (check (tier-pool-snapshot-dram-blocks st2) => 0)
              (check (tier-pool-snapshot-rdma-blocks st2) => 0)
              (check (tier-pool-snapshot-reclaimed-count st2) => 120))))))

    (test-case "lockfree-arena-directory 8-thread register/unregister has zero drift"
      (let ((dir (create-arena-directory)))
        (%run-parallel-workers 8
          (lambda (tid)
            (let lp ((i 0))
              (when (fx< i 40)
                (let ((id (fx+ (fx* tid 100) i)))
                  (arena-dir-register! dir id (fx+ id 1000)))
                (lp (fx+ i 1))))))
        (check (arena-dir-live-count dir) => 320)
        (let ((removed-counts
                (%run-parallel-workers 8
                  (lambda (tid)
                    (let lp ((i 0) (acc 0))
                      (if (fx>= i 40)
                        acc
                        (let ((id (fx+ (fx* tid 100) i)))
                          (lp (fx+ i 1)
                              (if (arena-dir-unregister! dir id) (fx+ acc 1) acc)))))))))
          (check (apply + removed-counts) => 320)
          (check (arena-dir-live-count dir) => 0))))

    (test-case "evolution-wire-guard 8-thread same-DID disconnect deduplicates to 1"
      (let* ((g      (create-evolution-wire-guard 15 250 50))
             (wins-b (make-atomic-fxbox 0)))
        (%run-parallel-workers 8
          (lambda (_tid)
            (when (wire-guard-schedule-disconnect! g "did:kontinuum:peer-dup" (lambda () (void)))
              (atomic-fxbox-fetch-add! wins-b 1 (memory-order relaxed)))))
        (let ((wins (atomic-fxbox-ref wins-b (memory-order acquire)))
              (coal (wire-guard-coalesced-disconnects g)))
          (wire-guard-stop! g)
          (check wins => 1)
          (check (fx>= coal 7) => #t))))

    (test-case "quiescent-catalog-coordinator CLH FIFO gate runs 8 concurrent turns cleanly"
      (let* ((mach  (active-machine-profile))
             (coord (make-quiescent-catalog-coordinator
                      initial-machine: mach
                      publish-process-wide?: #f)))
        (%run-parallel-workers 8
          (lambda (tid)
            (let lp ((i 0))
              (when (fx< i 10)
                (with-quiescent-serving-turn coord
                  (lambda (snap)
                    (check (fx>= (.@ snap epoch-id) 1) => #t)))
                (when (and (fx= tid 0) (fx= i 5))
                  (quiescent-coord-stage-or-commit!
                    coord mach
                    artifact-digest: "sha256:clh-gate-concurrent-commit"))
                (lp (fx+ i 1))))))
        (check (quiescent-coord-quiescent? coord) => #t)
        (let ((tel (quiescent-coord-telemetry coord)))
          (check (.@ tel torn-reads) => 0)
          (check (.@ tel weight-reloads) => 0))))

    (test-case "federated-tile-catalog-inbox lock-free CAS enqueue + swap drain conserves items"
      (let* ((inbox     (make-federated-tile-catalog-inbox "did:kontinuum:test-local" 16))
             (drained-b (make-atomic-fxbox 0))
             (enq-ok-b  (make-atomic-fxbox 0))
             (enq-drp-b (make-atomic-fxbox 0)))
        (%run-parallel-workers 8
          (lambda (tid)
            (if (fx< tid 6)
              (let lp ((i 0))
                (when (fx< i 40)
                  (if (federated-catalog-inbox-enqueue! inbox (cons tid i))
                    (atomic-fxbox-fetch-add! enq-ok-b 1 (memory-order relaxed))
                    (atomic-fxbox-fetch-add! enq-drp-b 1 (memory-order relaxed)))
                  (lp (fx+ i 1))))
              (let lp ((i 0))
                (when (fx< i 50)
                  (let ((xs (federated-catalog-inbox-drain! inbox)))
                    (when (pair? xs)
                      (atomic-fxbox-fetch-add! drained-b (length xs) (memory-order relaxed))))
                  (thread-yield!)
                  (lp (fx+ i 1)))))))
        ;; Final drain to collect remaining queued items
        (let* ((rem   (federated-catalog-inbox-drain! inbox))
               (d-tot (fx+ (atomic-fxbox-ref drained-b (memory-order acquire)) (length rem)))
               (ok    (atomic-fxbox-ref enq-ok-b (memory-order acquire)))
               (drop  (atomic-fxbox-ref enq-drp-b (memory-order acquire)))
               (st    (federated-catalog-inbox-stats inbox)))
          (check (fx+ ok drop) => 240)
          (check d-tot => ok)
          (check (hash-ref st "queued") => 0)
          (check (hash-ref st "enqueued_total") => ok)
          (check (hash-ref st "dropped_total") => drop)
          (check (hash-ref st "drained_total") => ok))))))
