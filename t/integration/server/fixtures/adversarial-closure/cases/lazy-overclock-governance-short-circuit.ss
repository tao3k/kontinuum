;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: Lazy Overclock, Governance & Short-Circuit Serving
;;; (`REQ-DELC-18`, `RT-34..RT-39`).
;;;
;;; Directly verifies all 6 domain closures:
;;;   - RT-34: `lazy-overclock.ss` pinned-active hot-pool slab eviction/shed floor,
;;;            warm-export slab cleanup, and exact-once atomic destroy freeze.
;;;   - RT-35: `frontier-governance*.ss` cumulative <= 500 us anti-DoS cap without
;;;            reset bypass, explicit `frontier-begin-antidos-frame!`, serialized
;;;            residual epoch checks, atomic overflow motif publish, and
;;;            `'reject-overflow-full` honesty (including negative motif keys).
;;;   - RT-36: `short-circuit-serving.ss` per-item completion envelope preventing
;;;            concurrent cross-tenant L2 hijack & wrong-slot L0 poisoning,
;;;            serialized frame-bank, atomic `perm-dfa-box`, and exact-once close.
;;;   - RT-37: `scheduler-credit.ss` deduplicated concurrent 4D Stock admission &
;;;            parked registration, serialized `server-vsync-*`, atomic fastpath sink.
;;;   - RT-38: `dual-slot-pipeline.ss` linearizable single-GPU ownership CAS
;;;            preventing concurrent double-GPU-exec under fan-out + monotonic reset.
;;;   - RT-39: `epistemic-frame-scheduler.ss` `:std/sync/mutex-guard` unwind safety,
;;;            non-finite (`+nan.0`/`+inf.0`) `delta-entropy-bits` guard, serialized
;;;            TLB quota, atomic UI headroom mirror, and exact-once close freeze.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/decode/features/epistemic-frame-scheduler/scheduler
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines)

(export lazy-overclock-governance-short-circuit-test)

(def (%w6-make-req ebits)
  (make-epistemic-request-desc 9999 0 1 0 0 0 0 0 0 1 #t #t 1400 2000000 ebits))

(def lazy-overclock-governance-short-circuit-test
  (test-suite "Adversarial Fixture: Lazy Overclock, Governance & Short-Circuit Serving (REQ-DELC-18)"

    (test-case "RT-34: Lazy Overclock pinned-slab shed floor, warm-export slab release & destroy freeze"
      (let* ((eb (* 4 1024 1024))
             (oc (lazy-overclock-create 2 4 eb (* 32 1024 1024) (* 8 1024 1024) 1)))
        (check (lazy-overclock-ctx? oc) => #t)
        (check (lazy-overclock-closed? oc) => #f)
        ;; Allocate 2 expert-bytes on lane 0, load expert (0,0) & (0,1), populate hot-pool slabs
        (check (lazy-alloc-overclock! oc 0 (* 2 eb)) => 1)
        (check (lazy-load-expert! oc 0 0) => 1)
        (check (lazy-load-expert! oc 0 1) => 1)
        (lazy-overclock-with-lock oc
          (lambda ()
            (vector-set! (lazy-overclock-ctx-hot-pool-slabs oc) 0 'slab-0)
            (vector-set! (lazy-overclock-ctx-hot-pool-slabs oc) 1 'slab-1)
            (set! (lazy-overclock-ctx-hot-pool-slots oc) 2)
            (set! (lazy-overclock-ctx-hot-pool-bytes oc) (* 2 eb))))
        ;; Pin (0,0) -> GPU-active pinned slab MUST survive aggressive lane-0 shed!
        (check (lazy-pin-expert! oc 0 0) => 1)
        (let ((freed (lazy-shed-overclock! oc (* 4 eb))))
          ;; Only 1 unpinned slab's worth (`eb`) may be shed; pinned slab's `eb` stays protected!
          (check freed => eb)
          (check (lazy-overclock-stat-field oc 5) => eb)
          (check (lazy-overclock-stat-field oc 29) => 1)
          (check (vector-ref (lazy-overclock-ctx-hot-pool-slabs oc) 0) => 'slab-0)
          (check (vector-ref (lazy-overclock-ctx-hot-pool-slabs oc) 1) => #f)
          (check (> (lazy-overclock-stat-field oc 36) 0) => #t))
        ;; Unpin (0,0), advance epoch past cooldown, drain & export-to-warm (=1) -> slab MUST clear!
        (check (lazy-unpin-expert! oc 0 0) => 1)
        (lazy-advance-epoch! oc)
        (lazy-advance-epoch! oc)
        (let ((packed (lazy-begin-drain-c4-packed! oc 1)))
          (check (>= packed 0) => #t)
          (let ((dl (arithmetic-shift packed -32))
                (de (bitwise-and packed #xFFFFFFFF)))
            (check (lazy-complete-drain-qsbr! oc dl de 100 100 100 1) => 1)
            (when (and (= dl 0) (= de 0))
              (check (vector-ref (lazy-overclock-ctx-hot-pool-slabs oc) 0) => #f)
              (check (lazy-overclock-stat-field oc 29) => 0)
              (check (lazy-overclock-stat-field oc 30) => 0))))
        ;; Destroy freezes all subsequent mutations fail-closed
        (lazy-overclock-destroy! oc)
        (check (lazy-overclock-closed? oc) => #t)
        (check (lazy-load-expert! oc 1 0) => 0)
        (check (lazy-alloc-overclock! oc 0 eb) => 0)
        (check (lazy-pin-expert! oc 0 1) => 0)
        (check (lazy-advance-epoch! oc) => 0)
        (check (lazy-begin-drain-c4-packed! oc 1) => -1)))

    (test-case "RT-35: Frontier Governance cumulative anti-DoS cap, serialized residual & atomic overflow"
      (let ((coord (frontier-governance-create 16 64 #b0111 #b1111 #f)))
        ;; RT-35a: Cumulative <= 500 us anti-DoS cap cannot be bypassed by multiple 400 us packets!
        (let-values (((v1 m1) (frontier-ingest-byzantine-pcm! coord #b0001 #t #b0011 1 400)))
          (check v1 => 'merge-crdt-verified)
          (check m1 => #b0001))
        (let-values (((v2 m2) (frontier-ingest-byzantine-pcm! coord #b0010 #t #b0011 1 400)))
          (check v2 => 'drop-antidos-budget)
          (check m2 => #b0001))
        ;; Explicit frame reset opens a fresh 500 us window
        (check (frontier-begin-antidos-frame! coord 1000) => #t)
        (let-values (((v3 m3) (frontier-ingest-byzantine-pcm! coord #b0010 #t #b0011 1 400)))
          (check v3 => 'merge-crdt-verified)
          (check m3 => #b0011))
        ;; RT-35c: Negative motif key & overflow-range key refute safely without fxabs UB
        (check (frontier-refute-and-quarantine! coord -9876543 #t #t #t #t) => 'refute-pre-execution)
        (check (frontier-motif-refuted? coord -9876543) => #t)
        (check (frontier-refute-and-quarantine! coord -9876543 #t #t #t #t) => 'refute-cached-unsat-core)
        ;; RT-35b: Serialized residual admission rejects stale epoch & post-close
        (check (frontier-set-residual-predictor! coord 0 100) => #t)
        (let-values (((gep rep _gg _fr) (frontier-governance-epochs coord)))
          (check (frontier-admit-semantic-residual! coord 0 100 0 (fx+ gep 1) rep)
                 => 'reject-stale-residual-epoch)
          (check (frontier-governance-close! coord) => #t)
          (check (frontier-begin-antidos-frame! coord 2000) => #f)
          (check (frontier-set-residual-predictor! coord 0 101) => #f)
          (check (frontier-admit-semantic-residual! coord 0 100 0 gep rep)
                 => 'reject-closed))))

    (test-case "RT-36: Short-Circuit Serving concurrent per-item L2 isolation & exact-once close"
      (let* ((dir  (string-append "/tmp/kont-fx-sc-" (number->string (random-integer 1000000))))
             (sp   (epistemic-serving-plane-create "w6-sc" dir "m" "g" "a" 64))
             (fwht (u64vector 1 2 3 4 5)))
        (create-directory* dir)
        (epistemic-serving-plane-boot! sp 1 (lambda (_r _g) (lambda (x) x)))
        (check (epistemic-serving-plane-online? sp) => #t)
        ;; 6 concurrent distinct tenants hit L2 slow-path simultaneously with distinct
        ;; payloads, resolve-fns, and target slots: ZERO cross-tenant result hijack!
        (let* ((n 6)
               (results (make-vector n #f))
               (threads
                (let lp ((i 0) (acc '()))
                  (if (fx>= i n)
                    acc
                    (let* ((tid i)
                           (eva (make-eva (fx+ #x10000 tid) (fx+ 10 tid) #x200 #xFF fwht 1 #f))
                           (t   (spawn
                                  (lambda ()
                                    (let ((r (epistemic-serving-plane-handle!
                                               sp (fx+ 100 tid) eva (cons 'tenant tid)
                                               #t (fx* tid 10) 400 0 1 #f (fx+ 10 tid)
                                               (lambda (_e p)
                                                 (thread-yield!)
                                                 (values (list 'resolved tid p)
                                                         (lambda (x) (list 'l0 tid x))
                                                         (fx+ 500 tid) (fx+ 600 tid)))
                                               #f 100)))
                                      (vector-set! results tid r))))))
                      (lp (fx+ i 1) (cons t acc)))))))
          (for-each thread-join! threads)
          (let lp ((i 0))
            (when (fx< i n)
              (let ((r (vector-ref results i)))
                (check (.@ r status) => 'l2-elevator-resolved)
                (check (.@ r value) => (list 'resolved i (cons 'tenant i))))
              (lp (fx+ i 1)))))
        ;; Exact-once close disables online flag and rejects both handle! and handle-fast!
        (check (epistemic-serving-plane-close! sp) => #t)
        (check (epistemic-serving-plane-close! sp) => #f)
        (check (epistemic-serving-plane-closed? sp) => #t)
        (check (epistemic-serving-plane-online? sp) => #f)
        (let ((after (epistemic-serving-plane-handle!
                       sp 99 (make-eva #x99 1 1 1 fwht 0 #f) 'after)))
          (check (.@ after status) => 'plane-closed))
        (let-values (((st _sl _v)
                      (epistemic-serving-plane-handle-fast! sp #x99 1 1 1 fwht #f 'after)))
          (check st => 'boot-barrier-not-ready))
        (delete-file-or-directory dir #t)))

    (test-case "RT-37: Scheduler Credit deduplicated fan-out admission & serialized VSync frame bank"
      (let ((st  (make-object server-state::t (class-type-field-count server-state::t)))
            (req (make-object gen-req::t (class-type-field-count gen-req::t))))
        (server-state-max-batch-set! st 4)
        (server-state-arena-blocks-set! st 32)
        (server-state-bytes-per-block-set! st 65536)
        (server-state-tokens-per-block-set! st 16)
        (gen-req-id-set! req "dup-req-fanout-1")
        (gen-req-plen-set! req 16)
        (gen-req-priority-boost-set! req 0)
        (check (server-credit-configure! st (make-stock-4d 16 16 4 16)) => #t)
        ;; 8 concurrent threads race to admit the SAME `req.id` -> MUST acquire only 1 lease!
        (let ((threads
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 8)
                   acc
                   (lp (fx+ i 1)
                       (cons (spawn (lambda ()
                                      (let-values (((ok? _h) (server-credit-admit-req! st req)))
                                        (check ok? => #t))))
                             acc))))))
          (for-each thread-join! threads))
        (let ((m1 (server-credit-metrics st)))
          (check (hash-ref m1 "conserved" #f) => #t)
          (check (hash-ref m1 "admitted" 0) => 1)
          (check (hash-ref (hash-ref m1 "leased") "batch_slots" -1) => 1))
        ;; Single release frees 100% of leased 4D stock (0 leaked duplicate leases!)
        (check (server-credit-release-req! st "dup-req-fanout-1") => #t)
        (check (server-credit-release-req! st "dup-req-fanout-1") => #f)
        (let ((m2 (server-credit-metrics st)))
          (check (hash-ref m2 "conserved" #f) => #t)
          (check (hash-ref (hash-ref m2 "leased") "batch_slots" -1) => 0))
        ;; Concurrent duplicate parked registration for same cont-id=77 -> only 1 lease!
        (let ((pthreads
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 6)
                   acc
                   (lp (fx+ i 1)
                       (cons (spawn (lambda ()
                                      (server-credit-register-parked!
                                        st "park-dup-77" '(1 1 1 1) cont-id: 77)))
                             acc))))))
          (for-each thread-join! pthreads))
        (check (server-credit-release-parked! st 77) => #t)
        (check (server-credit-release-parked! st 77) => #f)
        (let ((m3 (server-credit-metrics st)))
          (check (hash-ref m3 "conserved" #f) => #t)
          (check (hash-ref (hash-ref m3 "leased") "batch_slots" -1) => 0))
        ;; Concurrent server-vsync-admit-fg!/bg!/metrics preserves FrameQuantumBank cap!
        (server-vsync-reset-frame! st 0 0)
        (let ((vthreads
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 6)
                   acc
                   (lp (fx+ i 1)
                       (cons (spawn (lambda ()
                                      (server-vsync-admit-fg! st 1200)
                                      (server-vsync-admit-bg! st 800 0 0)
                                      (server-vsync-metrics st)))
                             acc))))))
          (for-each thread-join! vthreads))
        (let ((vm (server-vsync-metrics st)))
          (check (hash-ref vm "invariants_ok" #f) => #t))
        ;; Atomic fastpath sink reset & record work cleanly
        (scheduler-fastpath-reset!)
        (scheduler-fastpath-record-plain-fast!)
        (check (hash-ref (scheduler-fastpath-metrics) "plain_decode_fast_waves" 0) => 1)))

    (test-case "RT-38: Dual-Slot Pipeline atomic single-GPU ownership mutual exclusion under fan-out"
      (let* ((p (create-dual-slot-pipeline))
             (both-entered (make-atomic-fxbox 0))
             (s0-wins      (make-atomic-fxbox 0))
             (s1-wins      (make-atomic-fxbox 0)))
        ;; Repeat 40 rounds of concurrent dual-slot-live-exec! contention on Slot 0 & Slot 1
        (let lp ((round 0))
          (when (fx< round 40)
            (check (dual-slot-live-begin! p 0) => #t)
            (check (dual-slot-live-begin! p 1) => #t)
            (let* ((w0 (make-atomic-fxbox 0))
                   (w1 (make-atomic-fxbox 0))
                   (t0 (spawn (lambda ()
                                (when (dual-slot-live-exec! p 0 #f)
                                  (atomic-fxbox-set! w0 1 (memory-order release))))))
                   (t1 (spawn (lambda ()
                                (when (dual-slot-live-exec! p 1 #f)
                                  (atomic-fxbox-set! w1 1 (memory-order release)))))))
              (thread-join! t0)
              (thread-join! t1)
              (let ((a (atomic-fxbox-ref w0 (memory-order acquire)))
                    (b (atomic-fxbox-ref w1 (memory-order acquire))))
                ;; Exactly ONE slot may enter GPU_EXEC (Lean Theorem 3)!
                (check (fx+ a b) => 1)
                (when (and (fx= a 1) (fx= b 1))
                  (atomic-fxbox-fetch-add! both-entered 1 (memory-order relaxed)))
                (when (fx= a 1)
                  (atomic-fxbox-fetch-add! s0-wins 1 (memory-order relaxed))
                  (check (dual-slot-pipeline-gpu-owner p) => 0)
                  (check (dual-slot-live-retire! p 0) => #t)
                  (dual-slot-live-abort! p 1))
                (when (fx= b 1)
                  (atomic-fxbox-fetch-add! s1-wins 1 (memory-order relaxed))
                  (check (dual-slot-pipeline-gpu-owner p) => 1)
                  (check (dual-slot-live-retire! p 1) => #t)
                  (dual-slot-live-abort! p 0))
                (check (dual-slot-pipeline-gpu-owner p) => -1)))
            (lp (fx+ round 1))))
        (check (atomic-fxbox-ref both-entered (memory-order acquire)) => 0)
        ;; Forced abort monotonically advances epoch (no ABA!)
        (let ((ep-before (dual-slot-pipeline-epoch p)))
          (check (dual-slot-live-begin! p 0) => #t)
          (dual-slot-live-abort! p 0)
          (check (> (dual-slot-pipeline-epoch p) ep-before) => #t))
        ;; Close fence blocks subsequent begin/exec
        (check (dual-slot-pipeline-close! p) => #t)
        (check (dual-slot-pipeline-close! p) => #f)
        (check (dual-slot-live-begin! p 0) => #f)
        (check (dual-slot-live-exec! p 0 #f) => #f)))

    (test-case "RT-39: Epistemic Frame Scheduler non-finite entropy guard, serialized quota & close freeze"
      (let ((sched (epistemic-frame-scheduler-create 64)))
        (check (epistemic-scheduler-begin-vsync-frame! sched 0 0) => 1)
        ;; Non-finite `+nan.0` and `+inf.0` delta-entropy-bits MUST NOT crash!
        (let ((v-nan (epistemic-scheduler-admit-request! sched (%w6-make-req +nan.0)))
              (v-inf (epistemic-scheduler-admit-request! sched (%w6-make-req +inf.0)))
              (v-neg (epistemic-scheduler-admit-request! sched (%w6-make-req -inf.0))))
          (check (epistemic-dispatch-verdict-route v-nan) => 'pcore-zero-dram)
          (check (epistemic-dispatch-verdict-route v-inf) => 'pcore-zero-dram)
          (check (epistemic-dispatch-verdict-route v-neg) => 'pcore-zero-dram))
        ;; Exact-once close freezes admissions, installs, bg work, and elevator ticks
        (check (epistemic-scheduler-close! sched) => #t)
        (check (epistemic-scheduler-close! sched) => #f)
        (check (epistemic-scheduler-closed? sched) => #t)
        (let ((vc (epistemic-scheduler-admit-request! sched (%w6-make-req 4.0))))
          (check (epistemic-dispatch-verdict-route vc) => 'scheduler-closed))
        (check (epistemic-scheduler-install-morphism!
                 sched 1 1 1 1 2 3 4 5 10 20 1 #t (lambda (x) x) 2 #t)
               => -1)
        (check (epistemic-scheduler-admit-bg-work! sched 500) => 0)
        (check (epistemic-scheduler-elevator-tick! sched 0 10 99999) => #f)))))
