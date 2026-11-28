;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Baseline Apples-to-Apples Comparison for SRFI-226 Multi-Shot COW Forks.
;;;
;;; Directly compares 3 branching architectures over the exact same binary tree
;;; workload (depth=2, 4 leaves/tree, exact-sum=66, 4-block 64 KB real KV prefix):
;;;   A. Kontinuum SRFI-226 Multi-Shot COW Fork (`resume-multishot` + O(1) `c-kont-seq-fork`)
;;;   B. Eager Full-KV-Copy Branching Baseline (`c-kont-seq-clone-eager` real memcpy of 64 KB KV)
;;;   C. Gambit Native Green-Thread Fork/Join Baseline (`make-thread` + `thread-join!` per branch)

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :kontinuum-substrate/ffi
        :kontinuum-bench/common
        :kontinuum-bench/adaptive-scheduler)

(export bench-multishot-cow-vs-baselines)

(def %eff-branch (make-effect 'kont-ms-branch))

(def (make-prefixed-root arena prefix-blocks)
  (let ((r (c-kont-seq-create arena (+ prefix-blocks 2))))
    (let loop ((k 0))
      (when (fx< k prefix-blocks)
        (c-kont-seq-append-new-block r)
        (loop (fx+ k 1))))
    r))

;;; Baseline A: Kontinuum SRFI-226 Multi-Shot COW Fork (O(1) atomic slab retain, 0 B copied)
(def (run-srfi226-cow-trees! my-root trees)
  (let tloop ((ti 0) (leaves 0))
    (if (fx< ti trees)
      (let ((sum
             (with-handler
               (((%eff-branch k pair)
                 (let* ((s1 (c-kont-seq-fork my-root))
                        (r1 (with-finally (lambda () (c-kont-seq-release-all s1))
                                          (lambda () (resume-multishot k (car pair)))))
                        (s2 (c-kont-seq-fork my-root))
                        (r2 (with-finally (lambda () (c-kont-seq-release-all s2))
                                          (lambda () (resume-multishot k (cdr pair))))))
                   (fx+ r1 r2)))
                (return: (v) v))
               (let* ((a (perform %eff-branch '(1 . 2)))
                      (b (perform %eff-branch '(10 . 20))))
                 (fx+ a b)))))
        (unless (fx= sum 66)
          (error "SRFI-226 multishot corruption!" sum))
        (tloop (fx+ ti 1) (fx+ leaves 4)))
      leaves)))

;;; Baseline B: Eager Full-KV-Copy Branching (real memcpy of prefix KV slabs per branch)
(def (run-eager-kv-copy-trees! my-root trees)
  (let tloop ((ti 0) (leaves 0))
    (if (fx< ti trees)
      (let ((sum
             (let branch-a ((a-vals '(1 2)) (acc-a 0))
               (if (null? a-vals)
                 acc-a
                 (let* ((a (car a-vals))
                        (sa (c-kont-seq-clone-eager my-root))
                        (sub (with-finally (lambda () (c-kont-seq-release-all sa))
                               (lambda ()
                                 (let branch-b ((b-vals '(10 20)) (acc-b 0))
                                   (if (null? b-vals)
                                     acc-b
                                     (let* ((b (car b-vals))
                                            (sb (c-kont-seq-clone-eager sa))
                                            (v (with-finally (lambda () (c-kont-seq-release-all sb))
                                                 (lambda () (fx+ a b)))))
                                       (branch-b (cdr b-vals) (fx+ acc-b v)))))))))
                   (branch-a (cdr a-vals) (fx+ acc-a sub)))))))
        (unless (fx= sum 66) (error "Eager KV copy baseline mismatch!" sum))
        (tloop (fx+ ti 1) (fx+ leaves 4)))
      leaves)))

;;; Baseline C: Gambit Native Green-Thread Fork/Join per Branch (over COW slabs)
(def (run-green-thread-fork-trees! my-root trees)
  (let tloop ((ti 0) (leaves 0))
    (if (fx< ti trees)
      (let* ((run-a
              (lambda (a)
                (let* ((sa (c-kont-seq-fork my-root))
                       (tb1 (thread-start!
                             (make-thread
                              (lambda ()
                                (let ((sb (c-kont-seq-fork sa)))
                                  (with-finally (lambda () (c-kont-seq-release-all sb))
                                    (lambda () (fx+ a 10))))))))
                       (tb2 (thread-start!
                             (make-thread
                              (lambda ()
                                (let ((sb (c-kont-seq-fork sa)))
                                  (with-finally (lambda () (c-kont-seq-release-all sb))
                                    (lambda () (fx+ a 20))))))))
                       (r (fx+ (thread-join! tb1) (thread-join! tb2))))
                  (c-kont-seq-release-all sa)
                  r)))
             (ta1 (thread-start! (make-thread (lambda () (run-a 1)))))
             (ta2 (thread-start! (make-thread (lambda () (run-a 2)))))
             (sum (fx+ (thread-join! ta1) (thread-join! ta2))))
        (unless (fx= sum 66) (error "Green-thread baseline mismatch!" sum))
        (tloop (fx+ ti 1) (fx+ leaves 4)))
      leaves)))

(def (bench-multishot-cow-vs-baselines hw workers budget-ms)
  (let* ((prefix-blocks 4)
         (block-bytes 16384) ;; 4 x 16 KB = 64 KB real KV prefix per sequence
         (arena (c-kont-arena-create (* workers 64) block-bytes))
         (roots (make-vector workers #f)))
    (let ri ((i 0))
      (when (fx< i workers)
        (vector-set! roots i (make-prefixed-root arena prefix-blocks))
        (ri (fx+ i 1))))

    ;; 1. Hardware-adaptive calibration probe (single core, ~15 ms)
    (let* ((probe-root (vector-ref roots 0))
           (rate-trees-1c (calibrate-workload-rate
                           (lambda (n) (run-srfi226-cow-trees! probe-root n))
                           256 65536))
           (plan (plan-adaptive-units hw workers (* rate-trees-1c 4.0) 256
                                      budget-ms 4 (* workers 4000) 2000000 (* workers 4)))
           (target-leaves (car plan))
           (trees-per-worker (max 100 (quotient target-leaves (* workers 4))))
           (expected-leaves (* workers trees-per-worker 4))
           (eager-trees-per-worker (max 50 (min trees-per-worker 1000)))
           (eager-leaves (* workers eager-trees-per-worker 4))
           (gt-trees-per-worker (max 10 (min trees-per-worker (if (fx> workers 1) 75 400))))
           (gt-leaves (* workers gt-trees-per-worker 4))
           (max-p 64)
           (hist (make-proc-hist max-p))
           (leaf-counter (make-atomic-fxbox 0))
           (gc0 (read-gc-stats))
           (t0 (now-s)))

      ;; Baseline A: Kontinuum SRFI-226 Multi-Shot COW Forks across `workers` SMP cores
      (run-fibers
       (lambda ()
         (with-nursery
          (lambda (n)
            (let wloop ((wi 0))
              (when (fx< wi workers)
                (let ((my-root (vector-ref roots wi)))
                  (fiber-spawn
                   (lambda ()
                     (atomic-fxbox-fetch-add! (vector-ref hist (current-proc-slot max-p)) 1 (memory-order relaxed))
                     (let ((l (run-srfi226-cow-trees! my-root trees-per-worker)))
                       (atomic-fxbox-fetch-add! leaf-counter l (memory-order relaxed))))
                   n))
                (wloop (fx+ wi 1)))))))
       workers: workers)
      (let* ((t1 (now-s))
             (gc1 (read-gc-stats))
             (kont-s (max 0.000001 (- t1 t0)))
             (kont-leaves (atomic-fxbox-ref leaf-counter (memory-order acquire)))
             (kont-m-s (/ (/ (exact->inexact kont-leaves) 1000000.0) kont-s))
             (active-p (proc-hist-count-active hist))
             (gc-ms (* (- (caddr gc1) (caddr gc0)) 1000.0))
             (nb-gc (- (cadddr gc1) (cadddr gc0)))
             ;; Baseline B: Eager Full-KV-Copy Branching across `workers` SMP cores (64 KB memcpy/branch)
             (eager-counter (make-atomic-fxbox 0))
             (te0 (now-s)))
        (run-fibers
         (lambda ()
           (with-nursery
            (lambda (n)
              (let wloop ((wi 0))
                (when (fx< wi workers)
                  (let ((my-root (vector-ref roots wi)))
                    (fiber-spawn
                     (lambda ()
                       (let ((l (run-eager-kv-copy-trees! my-root eager-trees-per-worker)))
                         (atomic-fxbox-fetch-add! eager-counter l (memory-order relaxed))))
                     n))
                  (wloop (fx+ wi 1)))))))
         workers: workers)
        (let* ((eager-s (max 0.000001 (- (now-s) te0)))
               (eager-m-s (/ (/ (exact->inexact (atomic-fxbox-ref eager-counter (memory-order acquire))) 1000000.0) eager-s))
               ;; Baseline C: Gambit Native Green-Thread Fork/Join across `workers` SMP cores
               (gt-counter (make-atomic-fxbox 0))
               (tg0 (now-s)))
          (run-fibers
           (lambda ()
             (with-nursery
              (lambda (n)
                (let wloop ((wi 0))
                  (when (fx< wi workers)
                    (let ((my-root (vector-ref roots wi)))
                      (fiber-spawn
                       (lambda ()
                         (let ((l (run-green-thread-fork-trees! my-root gt-trees-per-worker)))
                           (atomic-fxbox-fetch-add! gt-counter l (memory-order relaxed))))
                       n))
                    (wloop (fx+ wi 1)))))))
           workers: workers)
          (let* ((gt-s (max 0.000001 (- (now-s) tg0)))
                 (gt-m-s (/ (/ (exact->inexact (atomic-fxbox-ref gt-counter (memory-order acquire))) 1000000.0) gt-s))
                 (live-with-roots (c-kont-arena-live-blocks arena)))
            (let rf ((i 0)) (when (fx< i workers) (c-kont-seq-release-all (vector-ref roots i)) (rf (fx+ i 1))))
            (let ((live-after (c-kont-arena-live-blocks arena)))
              (c-kont-arena-destroy arena)
              (unless (and (fx= kont-leaves expected-leaves)
                           (fx= live-with-roots (* workers prefix-blocks))
                           (fx= live-after 0))
                (error "Multi-shot COW baseline invariant failed" kont-leaves expected-leaves live-with-roots live-after))
              (displayln "  [2] Adaptive Multi-Shot COW Forks vs. Baselines (" kont-leaves " leaves, "
                         workers "c, 64KB KV prefix):")
              (displayln "      [A] Kontinuum SRFI-226 COW Fork:  " (fmt-fixed kont-m-s 3)
                         " M forks/s (" (fmt-fixed (* kont-s 1000.0) 1) " ms, active-os=" active-p "/" workers
                         ", gc=" (fmt-fixed gc-ms 1) "ms/" nb-gc ", 0 B copied, zero-leak=#t)")
              (displayln "      [B] Eager Full-KV-Copy (64KB/br): " (fmt-fixed eager-m-s 3)
                         " M forks/s (" eager-leaves " leaves, 384KB/tree memcpy) -> Kontinuum "
                         (fmt-fixed (/ kont-m-s (max 0.0001 eager-m-s)) 2) "x faster, -100% KV copies")
              (displayln "      [C] Gambit Green-Thread Fork/Join:" (fmt-fixed gt-m-s 3)
                         " M forks/s (" gt-leaves " leaves) -> Kontinuum "
                         (fmt-fixed (/ kont-m-s (max 0.0001 gt-m-s)) 2) "x faster vs thread-fork"))))))))
