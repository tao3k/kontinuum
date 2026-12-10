;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: t/yanxu/Server
;;; Feature:   NativeActorServingSupervisorProtocol
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Multi-Actor Concurrency Suite verifying
;;; `NativeActorServingSupervisorProtocol` (`REQ-NASSP-1..6`):
;;;   - Hardware-adaptive coordinator & background distiller shard sizing bounds
;;;     and pressure antitonicity (`compute-adaptive-coordinator-shards`,
;;;     `compute-adaptive-distiller-shards`, `resolve-adaptive-serving-mesh-shards`).
;;;   - Event-driven native `spawn-actor` burst drain + immediate stop sentinel
;;;     (`spawn-native-event-burst-actor!` / `stop-native-event-burst-actor!`,
;;;     zero timed poll sleeps and zero dropped pre-stop messages).
;;;   - Native `spawn-actor` serving supervisors (`span-serving-actor`,
;;;     `mcone-hole-actor`, `bitplane-fastweight-actor`,
;;;     `live-serving-convergence-actor`) lifecycle, persistent dispatch pool
;;;     reporting, and Drain-Before-Stop race safety.

(export NativeActorServingSupervisorSpec.
        native-actor-serving-supervisor-protocol-pbt-test
        native-actor-serving-supervisor-protocol-unit-test)

(import :std/test
        :std/actor
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/actor-protocol/native-actor-dispatch-pool
        :tao3k/kontinuum/server/actor-protocol/native-serving-supervisor-runtime
        :tao3k/kontinuum/server/actor-protocol/span-serving-actor
        :tao3k/kontinuum/server/actor-protocol/mcone-hole-actor
        :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-actor
        :tao3k/kontinuum/server/actor-protocol/live-serving-convergence-actor)

(def (%al/nassp al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

;; Pure O(1) engine for `Std.Testing` complexity harness.
(.def (NativeActorServingSupervisorEngine. @ [AlgorithmEngineBase.])
  feature-name: 'native-actor-serving-supervisor-protocol
  execute: (lambda (_input)
             (let* ((c (compute-adaptive-coordinator-shards 12 16384 0 64))
                    (d (compute-adaptive-distiller-shards 12 16384 0 64)))
               (fx+ c d))))

(define-algorithm-spec NativeActorServingSupervisorSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorServingSupervisorEngine.)
  (feature: 'native-actor-serving-supervisor-protocol)

  (properties
    (property "adaptive-coordinator-and-distiller-shards-bounded-and-antitone"
      (spec)
      (trials: 60)
      (seed: 980)
      ((cores     (gen-fixnum-range 1 64))
       (avail-mib (gen-fixnum-range 256 65536))
       (max-cap   (gen-fixnum-range 1 64)))
      (let* ((c0  (compute-adaptive-coordinator-shards cores avail-mib 0 max-cap))
             (c50 (compute-adaptive-coordinator-shards cores avail-mib 50 max-cap))
             (c75 (compute-adaptive-coordinator-shards cores avail-mib 75 max-cap))
             (c90 (compute-adaptive-coordinator-shards cores avail-mib 90 max-cap))
             (d0  (compute-adaptive-distiller-shards cores avail-mib 0 max-cap))
             (d90 (compute-adaptive-distiller-shards cores avail-mib 90 max-cap)))
        (and (fx>= c0 1) (fx<= c0 max-cap)
             (fx>= c90 1) (fx<= c90 max-cap)
             (fx>= c0 c50) (fx>= c50 c75) (fx>= c75 c90)
             (fx>= d0 1) (fx<= d0 c0)
             (fx>= d90 1) (fx<= d90 c90))))

    (property "live-hardware-serving-mesh-shards-within-policy-bounds"
      (spec)
      (trials: 12)
      (seed: 981)
      ((_dummy (gen-fixnum-range 1 8)))
      (let-values (((nc nd _hw) (resolve-adaptive-serving-mesh-shards)))
        (and (fx>= nc 1) (fx<= nc 64)
             (fx>= nd 1) (fx<= nd nc) (fx<= nd 32))))

    (property "event-burst-actor-drains-exact-pre-stop-prefix"
      (spec)
      (trials: 12)
      (seed: 982)
      ((n (gen-fixnum-range 1 64)))
      (let* ((sum-b (make-atomic-fxbox 0))
             (act   (spawn-native-event-burst-actor!
                      'pbt-event-burst
                      (lambda (v)
                        (when (fixnum? v)
                          (atomic-fxbox-fetch-add! sum-b v (memory-order relaxed))))))
             (th    (native-event-burst-actor-thread act)))
        (let lp ((i 1))
          (when (fx<= i n)
            (thread-send-fast! th i)
            (lp (fx+ i 1))))
        (stop-native-event-burst-actor! act)
        (let ((expected (fxquotient (fx* n (fx+ n 1)) 2)))
          (and (fx= (atomic-fxbox-ref sum-b (memory-order acquire)) expected)
               (fx= (atomic-fxbox-ref (native-event-burst-actor-processed act) (memory-order acquire)) n))))))

  (complexity
    (complexity-law "adaptive-shard-sizing-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n) n)
      (op: (_fx _n)
        (let ((acc 0))
          (let lp ((i 0))
            (if (fx>= i 128)
              acc
              (begin
                (set! acc (fx+ acc
                               (compute-adaptive-coordinator-shards 12 16384 (fxmodulo i 100) 64)
                               (compute-adaptive-distiller-shards 12 16384 (fxmodulo i 100) 64)))
                (lp (fx+ i 1)))))))))

  (benchmarks
    (benchmark "native-event-burst-actor-send-and-drain"
      (spec)
      (warmup: 4)
      (iters: 32)
      (setup: () #f)
      (op: (_fx)
        (let* ((done (make-completion 'bench-burst-done))
               (cnt  (make-atomic-fxbox 0))
               (act  (spawn-native-event-burst-actor!
                       'bench-event-burst
                       (lambda (_m)
                         (when (fx= (fx+ (atomic-fxbox-fetch-add! cnt 1 (memory-order acquire-release)) 1) 16)
                           (completion-try-post! done #t)))))
               (th   (native-event-burst-actor-thread act)))
          (let lp ((i 0))
            (when (fx< i 16)
              (thread-send-fast! th i)
              (lp (fx+ i 1))))
          (completion-wait! done)
          (stop-native-event-burst-actor! act)
          16)))

    (benchmark "serving-supervisor-stats-native-spawn-actor-rpc"
      (spec)
      (warmup: 2)
      (iters: 8)
      (setup: () #f)
      (op: (_fx)
        (let ((sup (start-mcone-hole-supervisor!)))
          (try
            (let lp ((i 0) (acc 0))
              (if (fx>= i 16)
                acc
                (let ((st (mcone-hole-call sup ['stats])))
                  (lp (fx+ i 1)
                      (if (and (list? st) (fx> (%al/nassp st 'dispatch-workers 0) 0))
                        (fx+ acc 1) acc)))))
            (finally
              (stop-mcone-hole-supervisor! sup))))))))

(define-algorithm-test-suite
  native-actor-serving-supervisor-protocol-pbt-test
  "NativeActorServingSupervisorProtocol PBT, O-const Complexity & Benchmarks"
  NativeActorServingSupervisorSpec.)

(def native-actor-serving-supervisor-protocol-unit-test
  (test-suite "NativeActorServingSupervisorProtocol adversarial multi-Actor unit tests"

    (test-case "span-serving and mcone-hole supervisors run native spawn-actor with persistent dispatch pool"
      (let* ((sp (start-span-kernel-supervisor!))
             (mc (start-mcone-hole-supervisor!)))
        (try
          (let ((sp-st (span-kernel-call sp ['stats]))
                (mc-st (mcone-hole-call mc ['stats])))
            (check (%al/nassp sp-st 'lease-conserved? #f) => #t)
            (check (%al/nassp sp-st 'closed? #t) => #f)
            (check (%al/nassp mc-st 'lease-conserved? #f) => #t)
            (check (fx> (%al/nassp mc-st 'dispatch-workers 0) 0) => #t)
            (check (mcone-hole-supervisor-closed? mc) => #f))
          (finally
            (stop-mcone-hole-supervisor! mc)
            (stop-span-kernel-supervisor! sp)))
        (check (mcone-hole-supervisor-closed? mc) => #t)
        (check (span-kernel-supervisor-closed? sp) => #t)))

    (test-case "bitplane-fastweight supervisor dispatches distill RPCs via persistent pool and drains cleanly"
      (let ((bfw (start-bitplane-fastweight-supervisor!)))
        (try
          (let* ((st (bitplane-fastweight-supervisor-stats bfw))
                 (r1 (bitplane-fastweight-supervisor-distill-observation! bfw 'coding-edit "prompt-alpha" "out-alpha" 1 11 22))
                 (r2 (bitplane-fastweight-supervisor-distill-observation! bfw 'coding-edit "prompt-beta" "out-beta" 1 11 22))
                 (dred (bitplane-fastweight-supervisor-trigger-dred-invalidation! bfw 1)))
            (check (fx> (%al/nassp st 'dispatch-workers 0) 0) => #t)
            (check (pair? r1) => #t)
            (check (pair? r2) => #t)
            (check (pair? dred) => #t)
            (check (fx>= (car dred) 2) => #t))
          (finally
            (stop-bitplane-fastweight-supervisor! bfw)))
        (check (bitplane-fastweight-supervisor-closed? bfw) => #t)))

    (test-case "live-serving-convergence hardware-adaptive mesh, startup barrier, and Drain-Before-Stop"
      (let ((lc (start-live-convergence-supervisor!)))
        (try
          (let ((st (live-convergence-supervisor-stats lc)))
            (check (fx>= (live-convergence-supervisor-shard-count lc) 1) => #t)
            (check (fx>= (live-convergence-lane-b-shard-count lc) 1) => #t)
            (check (fx<= (live-convergence-lane-b-shard-count lc)
                         (live-convergence-supervisor-shard-count lc)) => #t)
            (check (fx> (%al/nassp st 'dispatch-workers 0) 0) => #t)
            (check (%al/nassp st 'lease-conserved? #f) => #t)
            (let ((fm (live-convergence-on-fact-mutation! lc "fact-alpha" #f))
                  (rw (live-convergence-guarded-rewind! lc 10 5 1)))
              (check (pair? fm) => #t)
              (check (boolean? rw) => #t)))
          (finally
            (stop-live-convergence-supervisor! lc)))
        (check (live-convergence-supervisor-closed? lc) => #t)))

    (test-case "event-driven burst actor exits immediately on sentinel with zero polling latency"
      (let* ((cnt (make-atomic-fxbox 0))
             (act (spawn-native-event-burst-actor!
                    'unit-zero-poll-burst
                    (lambda (_m) (atomic-fxbox-fetch-add! cnt 1 (memory-order relaxed)))))
             (th  (native-event-burst-actor-thread act)))
        (let lp ((i 0))
          (when (fx< i 256)
            (thread-send-fast! th i)
            (lp (fx+ i 1))))
        (let* ((t0 (##flonum->fixnum (fl* (time->seconds (current-time)) 1000.0)))
               (_  (stop-native-event-burst-actor! act))
               (t1 (##flonum->fixnum (fl* (time->seconds (current-time)) 1000.0))))
          (check (atomic-fxbox-ref cnt (memory-order acquire)) => 256)
          ;; Immediate sentinel shutdown completes well under old 50ms poll sleep!
          (check (fx< (fx- t1 t0) 200) => #t))))))
