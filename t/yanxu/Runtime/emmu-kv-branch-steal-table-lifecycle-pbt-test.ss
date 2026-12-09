;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/t/yanxu/Runtime/emmu-kv-branch-steal-table-lifecycle-pbt-test`
;;; File: `t/yanxu/Runtime/emmu-kv-branch-steal-table-lifecycle-pbt-test.ss`
;;;
;;; Feature Scope — Declarative `Std.Testing` PBT, Complexity, Benchmark &
;;; Adversarial Suite for `:tao3k/kontinuum/runtime/emmu-kv/branch-steal-table`:
;;;   1. Two-step generation-ceiling headroom (`gen = 65532 -> 65533 -> 65534 -> 65535`):
;;;      proves real public API cycles never deadlock in `STOLEN_REMOTE`,
;;;      `RUNNING_LOCAL`, or `PARKED` and never leak four-domain QSBR pins.
;;;   2. Exact four-domain QSBR pin conservation (`local-qsbr-pins == count(PARKED)`)
;;;      across randomized multi-slot transitions and exact-once atomic destroy.
;;;   3. Exact 44-bit epoch, 16-bit generation, and 32-bit result firewalls
;;;      blocking wraparound attacks (`epoch = 2^44`, negative `result-val`,
;;;      overflow `result-val`, invalid `claim-gen`).
;;;   4. Symmetric local completion (`bs-slot-complete-local!`) and lock-consistent
;;;      result inspection (`bs-slot-result`) with dirty/stale rejection.
;;;   5. Tracked CLOS-MOP `BranchStealTableEngine.` contract admissibility,
;;;      capabilities, and regime specialization.

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible? engine-capabilities engine-specialize
                 PostBandwidthServingRegime. ColdNoveltyServingRegime.)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/emmu-kv/branch-steal-table)

(export emmu-kv-branch-steal-table-spec-pbt-test
        emmu-kv-branch-steal-table-lifecycle-pbt-test)

(def (%al al k (d 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%count-live-parked tbl)
  (let ((n (bs-table-n-slots tbl)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        acc
        (let ((st (bs-word-state (bs-slot-word tbl i))))
          (lp (fx+ i 1) (if (fx= st +bs-state-parked+) (fx+ acc 1) acc)))))))

;; Drive slot `slot` from fresh `FREE (gen=0)` to `ABORTED` at exact `target-gen`
;; using only public API transitions.
(def (%advance-slot-to-aborted-gen! tbl slot target-gen r32)
  (let ((ep 1))
    (if (fx= (fxand target-gen 1) 0)
      (begin
        (let-values (((rc1 _w1) (bs-slot-park! tbl slot 1 ep 10 0 4 r32)))
          (unless (fx= rc1 +bs-st-ok+) (error "init park failed" rc1)))
        (let-values (((rc2 _w2 _b _k _m _c _r) (bs-slot-try-steal! tbl slot ep 1000)))
          (unless (fx= rc2 +bs-st-ok+) (error "init steal failed" rc2)))
        (let-values (((rc3 _w3) (bs-slot-accept-result! tbl slot 1 ep ep 7 99)))
          (unless (fx= rc3 +bs-st-ok+) (error "init accept failed" rc3))))
      (begin
        (let-values (((rc1 _w1) (bs-slot-park! tbl slot 1 ep 10 0 4 r32)))
          (unless (fx= rc1 +bs-st-ok+) (error "init park failed" rc1)))
        (let ((rc2 (bs-slot-cancel-race! tbl slot (+ ep 1))))
          (unless (fx= rc2 +bs-st-ok+) (error "init cancel failed" rc2)))))
    (let lp ((cur-gen (bs-word-gen (bs-slot-word tbl slot))) (cur-ep (+ ep 2)))
      (when (fx< cur-gen target-gen)
        (let-values (((rcp _wp) (bs-slot-park! tbl slot 1 cur-ep 10 0 4 r32)))
          (unless (fx= rcp +bs-st-ok+) (error "loop park failed" cur-gen rcp)))
        (let ((rcc (bs-slot-cancel-race! tbl slot (+ cur-ep 1))))
          (unless (fx= rcc +bs-st-ok+) (error "loop cancel failed" cur-gen rcc)))
        (lp (fx+ cur-gen 2) (+ cur-ep 2))))))

(define-algorithm-spec BranchStealTableLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: BranchStealTableEngine.)
  (feature: 'emmu-kv-branch-steal-table)

  (properties
    (property "packed-lease-word-bijective-roundtrip-across-valid-fields" (spec)
      (trials: 24)
      (seed: 45001)
      ((st (gen-fixnum-range 0 5))
       (dirty (gen-fixnum-range 0 1))
       (gen (gen-fixnum-range 0 65535))
       (ep (gen-fixnum-range 0 1048575)))
      (let ((w (bs-pack-word st dirty gen ep)))
        (and (= (bs-word-state w) st)
             (= (bs-word-dirty w) dirty)
             (= (bs-word-gen w) gen)
             (= (bs-word-epoch w) ep))))

    (property "randomized-lifecycle-preserves-qsbr-pins-and-headroom" (spec)
      (trials: 20)
      (seed: 45002)
      ((ops (gen-fixnum-range 12 48))
       (seed-v (gen-fixnum-range 1 997)))
      (let* ((tbl (bs-table-create 8))
             (r32 (make-u8vector 32 (fxand seed-v #xFF))))
        (unwind-protect
          (let lp ((k 0) (acc seed-v) (ok? #t))
            (if (or (not ok?) (fx>= k ops))
              (and ok?
                   (fx= (%al (bs-table-stats tbl) 'local-qsbr-pins -1)
                        (%count-live-parked tbl)))
              (let* ((nxt (bitwise-and (+ (* acc 1103515245) 12345) #x7FFFFFFF))
                     (slot (fxmodulo nxt 8))
                     (act  (fxmodulo (fxarithmetic-shift-right nxt 3) 7))
                     (ep   (fx+ 1 (fxmodulo (fxarithmetic-shift-right nxt 7) 12)))
                     (w    (bs-slot-word tbl slot))
                     (cg   (bs-word-gen w))
                     (cep  (bs-word-epoch w)))
                (cond
                 ((fx= act 0) (bs-slot-park! tbl slot (+ 100 k) ep (+ 500 k) 0 8 r32))
                 ((fx= act 1) (bs-slot-mark-dirty! tbl slot))
                 ((fx= act 2) (bs-slot-try-local-resume! tbl slot ep))
                 ((fx= act 3) (bs-slot-try-steal! tbl slot ep (+ 1000 k)))
                 ((fx= act 4) (bs-slot-accept-result! tbl slot cg cep ep (fxand nxt #xFFFF) (+ 700 k)))
                 ((fx= act 5) (bs-slot-complete-local! tbl slot cg cep ep (fxand nxt #xFFFF) (+ 900 k)))
                 (else        (bs-slot-cancel-race! tbl slot (+ ep 2))))
                (let* ((w2 (bs-slot-word tbl slot))
                       (st2 (bs-word-state w2))
                       (g2  (bs-word-gen w2))
                       (pins (%al (bs-table-stats tbl) 'local-qsbr-pins -1))
                       (live (%count-live-parked tbl))
                       (headroom-ok?
                         (and (<= g2 #xFFFF)
                              (or (not (fx= st2 +bs-state-parked+))
                                  (<= g2 +bs-park-max-gen+))
                              (or (and (not (fx= st2 +bs-state-running-local+))
                                       (not (fx= st2 +bs-state-stolen-remote+)))
                                  (<= g2 +bs-claim-max-gen+)))))
                  (lp (fx+ k 1) nxt (and ok? headroom-ok? (fx= pins live)))))))
          (bs-table-destroy! tbl)))))

  (complexity
    (law "table-stats-and-slot-word-lookup-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((tbl (bs-table-create n))
              (r32 (make-u8vector 32 #x2A)))
          (bs-slot-park! tbl 0 42 5 99 0 8 r32)
          tbl))
      (op: (tbl _n)
        (let lp ((k 0) (acc 0))
          (if (fx>= k 200)
            acc
            (let ((st (bs-table-stats tbl))
                  (w  (bs-slot-word tbl 0)))
              (lp (fx+ k 1)
                  (fx+ acc (fx+ (if (bs-table-destroyed? tbl) 0 1)
                                (fx+ (bs-word-state w)
                                     (%al st 'local-qsbr-pins 0)))))))))))

  (benchmarks
    (benchmark "park-steal-accept-full-lifecycle-hot" (spec)
      (iters: 500)
      (warmup: 50)
      (samples: 3)
      (setup: ()
        (vector (bs-table-create 32) (make-u8vector 32 #x55) (box 0)))
      (op: (env)
        (let* ((tbl  (vector-ref env 0))
               (r32  (vector-ref env 1))
               (cntb (vector-ref env 2))
               (slot (fxand (unbox cntb) 31)))
          (set-box! cntb (fx+ (unbox cntb) 1))
          (let-values (((rc1 _w1) (bs-slot-park! tbl slot 100 5 200 0 16 r32)))
            (when (fx= rc1 +bs-st-ok+)
              (let-values (((rc2 w2 _b _k _m _c _r) (bs-slot-try-steal! tbl slot 5 999999)))
                (when (fx= rc2 +bs-st-ok+)
                  (bs-slot-accept-result! tbl slot (bs-word-gen w2) 5 5 77 #xABCD))))))))))

(define-algorithm-test-suite emmu-kv-branch-steal-table-spec-pbt-test
  "EMMU KV Branch-Steal Lease Table Declarative PBT/Complexity/Bench Suite"
  BranchStealTableLifecycleSpec.)

(def emmu-kv-branch-steal-table-lifecycle-pbt-test
  (test-suite "Runtime EMMU-KV Branch-Steal Lease Table Adversarial Lifecycle & Firewalls"

    (test-case "Generation-ceiling headroom prevents terminal deadlock and QSBR pin leaks at 65533..65535"
      (let ((tbl (bs-table-create 4))
            (r32 (make-u8vector 32 #x3C)))
        (unwind-protect
          (begin
            ;; Slot 0: remote steal + accept across 65532 -> 65533 -> 65534 -> 65535
            (%advance-slot-to-aborted-gen! tbl 0 65532 r32)
            (check (bs-word-gen (bs-slot-word tbl 0)) => 65532)
            (let-values (((rc-p w-p) (bs-slot-park! tbl 0 1000 50 900 0 8 r32)))
              (check rc-p => +bs-st-ok+)
              (check (bs-word-gen w-p) => +bs-park-max-gen+)
              (check (%al (bs-table-stats tbl) 'local-qsbr-pins -1) => 1))
            (let-values (((rc-s w-s _b _k _m _c _r) (bs-slot-try-steal! tbl 0 50 5000)))
              (check rc-s => +bs-st-ok+)
              (check (bs-word-gen w-s) => +bs-claim-max-gen+)
              (check (%al (bs-table-stats tbl) 'local-qsbr-pins -1) => 0))
            (let-values (((rc-a w-a) (bs-slot-accept-result! tbl 0 +bs-claim-max-gen+ 50 50 321 #xBEEF)))
              (check rc-a => +bs-st-ok+)
              (check (bs-word-state w-a) => +bs-state-completed+)
              (check (bs-word-gen w-a) => 65535))
            ;; Next re-park cleanly fails with +bs-st-gen-exhausted+ and zero QSBR pin leak.
            (let-values (((rc-ex _w) (bs-slot-park! tbl 0 1001 51 901 0 8 r32)))
              (check rc-ex => +bs-st-gen-exhausted+)
              (check (%al (bs-table-stats tbl) 'local-qsbr-pins -1) => 0))

            ;; Slot 1: local resume + complete-local across 65532 -> 65533 -> 65534 -> 65535
            (%advance-slot-to-aborted-gen! tbl 1 65532 r32)
            (let-values (((rc-p _wp) (bs-slot-park! tbl 1 2000 60 910 0 8 r32)))
              (check rc-p => +bs-st-ok+))
            (let-values (((rc-l w-l) (bs-slot-try-local-resume! tbl 1 60)))
              (check rc-l => +bs-st-ok+)
              (check (bs-word-gen w-l) => +bs-claim-max-gen+))
            (let-values (((rc-c w-c) (bs-slot-complete-local! tbl 1 +bs-claim-max-gen+ 60 60 654 #xCAFE)))
              (check rc-c => +bs-st-ok+)
              (check (bs-word-state w-c) => +bs-state-completed+)
              (check (bs-word-gen w-c) => 65535))
            (let-values (((st rv rd) (bs-slot-result tbl 1)))
              (check st => +bs-state-completed+)
              (check rv => 654)
              (check rd => #xCAFE))

            ;; Slot 2: expiry reclaim at gen 65534 -> 65535 (never deadlocks)
            (%advance-slot-to-aborted-gen! tbl 2 65532 r32)
            (let-values (((rc-p _wp) (bs-slot-park! tbl 2 3000 70 920 0 8 r32)))
              (check rc-p => +bs-st-ok+))
            (let-values (((rc-s w-s _b _k _m _c _r) (bs-slot-try-steal! tbl 2 70 100)))
              (check rc-s => +bs-st-ok+)
              (check (bs-word-gen w-s) => +bs-claim-max-gen+))
            (check (bs-table-reclaim-expired! tbl 100) => 1)
            (check (bs-word-state (bs-slot-word tbl 2)) => +bs-state-aborted+)
            (check (bs-word-gen (bs-slot-word tbl 2)) => 65535)

            ;; Slot 3: re-park rejected cleanly when current gen == 65533 (nextGen 65534 > parkMaxGen)
            (%advance-slot-to-aborted-gen! tbl 3 65533 r32)
            (let-values (((rc-ex _w) (bs-slot-park! tbl 3 4000 80 930 0 8 r32)))
              (check rc-ex => +bs-st-gen-exhausted+)
              (check (%al (bs-table-stats tbl) 'local-qsbr-pins -1) => 0)))
          (bs-table-destroy! tbl))))

    (test-case "Exact 44-bit epoch, 16-bit gen and 32-bit result firewalls block wraparound attacks"
      (let* ((tbl (bs-table-create 4))
             (r32 (make-u8vector 32 #x77))
             (ep-overflow (+ +bs-max-epoch+ 1)))
        (unwind-protect
          (begin
            ;; Park rejects >= 2^44 and negative epochs
            (let-values (((rc1 _w1) (bs-slot-park! tbl 0 10 ep-overflow 1 0 1 r32)))
              (check rc1 => +bs-st-not-found+))
            (let-values (((rc2 _w2) (bs-slot-park! tbl 0 10 -1 1 0 1 r32)))
              (check rc2 => +bs-st-not-found+))
            ;; Valid epoch succeeds
            (let-values (((rc-ok w-ok) (bs-slot-park! tbl 0 10 5 1 0 1 r32)))
              (check rc-ok => +bs-st-ok+)
              (check (bs-word-epoch w-ok) => 5))
            ;; Wraparound attacks on cancel, local-resume, and try-steal fail closed
            (check (bs-slot-cancel-race! tbl 0 ep-overflow) => +bs-st-not-found+)
            (let-values (((rc-lr _w) (bs-slot-try-local-resume! tbl 0 ep-overflow)))
              (check rc-lr => +bs-st-not-found+))
            (let-values (((rc-st _w _b _k _m _c _r) (bs-slot-try-steal! tbl 0 ep-overflow 999)))
              (check rc-st => +bs-st-not-found+))
            ;; Steal legitimately, then attack accept-result! with negative/overflow result-val & bad gen/epoch
            (let-values (((rc-s w-s _b _k _m _c _r) (bs-slot-try-steal! tbl 0 5 999)))
              (check rc-s => +bs-st-ok+)
              (let ((g (bs-word-gen w-s)))
                (let-values (((rc-neg _w) (bs-slot-accept-result! tbl 0 g 5 5 -1 #x11)))
                  (check rc-neg => +bs-st-not-found+))
                (let-values (((rc-ovf _w) (bs-slot-accept-result! tbl 0 g 5 5 (+ #xFFFFFFFF 1) #x11)))
                  (check rc-ovf => +bs-st-not-found+))
                (let-values (((rc-bg _w) (bs-slot-accept-result! tbl 0 -1 5 5 1 #x11)))
                  (check rc-bg => +bs-st-not-found+))
                (let-values (((rc-bep _w) (bs-slot-accept-result! tbl 0 g ep-overflow 5 1 #x11)))
                  (check rc-bep => +bs-st-not-found+))
                ;; Slot remains STOLEN_REMOTE and accepts valid u32 result
                (let-values (((rc-ok _w) (bs-slot-accept-result! tbl 0 g 5 5 #xFFFFFFFF #x123456789ABCDEF0)))
                  (check rc-ok => +bs-st-ok+))
                (let-values (((st rv rd) (bs-slot-result tbl 0)))
                  (check st => +bs-state-completed+)
                  (check rv => #xFFFFFFFF)
                  (check rd => #x123456789ABCDEF0)))))
          (bs-table-destroy! tbl))))

    (test-case "Destroy scrubs parked QSBR pins to zero and enforces post-destroy firewall"
      (let ((tbl (bs-table-create 8))
            (r32 (make-u8vector 32 #xAA)))
        (do ((i 0 (fx+ i 1))) ((fx= i 5))
          (let-values (((rc _w) (bs-slot-park! tbl i (+ 10 i) 3 77 0 4 r32)))
            (check rc => +bs-st-ok+)))
        (check (%al (bs-table-stats tbl) 'local-qsbr-pins -1) => 5)
        (check (bs-table-destroyed? tbl) => #f)
        (bs-table-destroy! tbl)
        ;; Repeat destroy is exact-once idempotent
        (bs-table-destroy! tbl)
        (check (bs-table-destroyed? tbl) => #t)
        (check (%al (bs-table-stats tbl) 'local-qsbr-pins -1) => 0)
        (do ((i 0 (fx+ i 1))) ((fx= i 8))
          (check (bs-slot-word tbl i) => 0)
          (let-values (((st rv rd) (bs-slot-result tbl i)))
            (check st => +bs-state-free+)
            (check rv => 0)
            (check rd => 0)))
        ;; Post-destroy mutations fail closed
        (let-values (((rc _w) (bs-slot-park! tbl 0 99 4 10 0 1 r32)))
          (check rc => +bs-st-not-found+))
        (let-values (((rc _w) (bs-slot-complete-local! tbl 0 1 3 3 1 1)))
          (check rc => +bs-st-not-found+))
        (check (bs-slot-cancel-race! tbl 0 10) => +bs-st-not-found+)
        (check (bs-table-reclaim-expired! tbl 999999) => 0)))

    (test-case "Local completion dirty firewall and tracked CLOS-MOP engine specialization"
      (let ((tbl (bs-table-create 4))
            (r32 (make-u8vector 32 #x5B)))
        (unwind-protect
          (begin
            (bs-slot-park! tbl 0 500 9 10 0 2 r32)
            (let-values (((rc w) (bs-slot-try-local-resume! tbl 0 9)))
              (check rc => +bs-st-ok+)
              (check (bs-slot-mark-dirty! tbl 0) => +bs-st-ok+)
              ;; Dirty local slot rejects completion
              (let-values (((rc-d _w) (bs-slot-complete-local! tbl 0 (bs-word-gen w) 9 9 88 123)))
                (check rc-d => +bs-st-dirty+))
              ;; Cancelled cleanly
              (check (bs-slot-cancel-race! tbl 0 10) => +bs-st-ok+)
              (let-values (((rc-e _w) (bs-slot-complete-local! tbl 0 (bs-word-gen w) 9 9 88 123)))
                (check rc-e => +bs-st-lease-expired+))))
          (bs-table-destroy! tbl)))
      ;; Tracked CLOS-MOP BranchStealTableEngine.
      (check (engine-contract-admissible?
               BranchStealTableEngine.
               '((n-slots . 256) (race-epoch . 10) (table-open? . #t) (enforce-gen-headroom? . #t)))
             => #t)
      (check (engine-contract-admissible?
               BranchStealTableEngine.
               `((n-slots . 256) (race-epoch . ,(+ +bs-max-epoch+ 1))
                 (table-open? . #t) (enforce-gen-headroom? . #t)))
             => #f)
      (check (engine-contract-admissible?
               BranchStealTableEngine.
               '((n-slots . 0) (race-epoch . 1) (table-open? . #t) (enforce-gen-headroom? . #t)))
             => #f)
      (let ((caps (engine-capabilities BranchStealTableEngine.))
            (spec-pb (engine-specialize BranchStealTableEngine. PostBandwidthServingRegime.))
            (spec-cn (engine-specialize BranchStealTableEngine. ColdNoveltyServingRegime.)))
        (check (and (memq 'two-step-generation-headroom-liveness caps) #t) => #t)
        (check (and (memq 'four-domain-qsbr-pin-conservation caps) #t) => #t)
        (check (and (memq 'exact-once-atomic-destroy-scrub caps) #t) => #t)
        (check (%al spec-pb 'enforce-gen-headroom? #f) => #t)
        (check (%al spec-cn 'detach-qsbr-pin-on-claim? #f) => #t)))))
