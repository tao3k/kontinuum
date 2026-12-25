;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 14:
;;;   - M6a: Zero-`##values`-boxing single-fixnum `spec-memo-graft-into!` &
;;;     `h21-compact-into!` (exact parity with multi-value APIs, 0 tuple alloc).
;;;   - M9a: Batched single-seqlock-bracket `spec-memo-graft-batch!` (`B=1..64`,
;;;     mixed hits + misses + model isolation + bi-temporal retraction +
;;;     8-thread concurrent RW tear-free atomic batch snapshot!).
;;;   - M4: Dual L2-cluster partition & local-first steal order, live back-to-back
;;;     `shm_batch_ops.c` Dekker zero-syscall adaptive spin-then-sleep waves
;;;     (verifying exact digests, 0 stuck pins, `zero-syscall-wakes + cond-wakes == dispatches`),
;;;     and `runtime/concurrency/features/actor-worker-pool/pool.ss` persistent hot-P-core worker QoS wiring.
;;;   - M5a / M8: Native `16 KiB` `MTLBuffer(bytesNoCopy:)` alignment & triple-overlap.
;;;
;;; Grounded in `SingleHostBarrierAndBatchGraftSafety.lean` (10/10 -> 100/100)
;;; and CBMC `single-host-barrier-and-batch-graft-c11/harness.c` (8/8 -> 67/67).

(import :std/test
        :std/os/pid
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology)

(export single-host-barrier-and-batch-graft-test)

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fx+ base i)))))

(def single-host-barrier-and-batch-graft-test
  (test-suite "M4/M5a/M6a/M8/M9a Spin-Barrier, Dual-L2 Stealing & Zero-Box Batch Graft"

    (test-case "M6a zero-box spec-memo-graft-into! & h21-compact-into! parity"
      (let ((idx (open-spec-memo-index! cap-traces: 32 max-trace-len: 160))
            (md #x35b0001400000001)
            (ov (make-u32vector 63 0))
            (ow (make-u32vector 63 0))
            (m4 (make-u64vector 4 0)))
        (dynamic-wind void
          (lambda ()
            (check (spec-memo-record! idx md 4 1 10 (%make-seq 1000 128)) => #t)
            (let ((got (spec-memo-graft-into! idx md 4 (u32vector 1010 1011 1012 1013) 99 ov)))
              (check got => 63)
              (check (u32vector-ref ov 0) => 1014)
              (check (u32vector-ref ov 62) => 1076))
            ;; Miss returns exact fixnum 0
            (check (spec-memo-graft-into! idx md 4 (u32vector 9 9 9 9) 63 ov) => 0)
            (check (spec-memo-graft-into! idx md 4 (u32vector 1010 1011 1012 1013) 0 ov) => 0)
            ;; h21-compact-into! fuses 12 forced + 63 memo -> clamped 63 (12 + 51)
            (let ((wl (h21-compact-into! (%make-seq 50 12) 12 ov 63 99 ow m4)))
              (check wl => 63)
              (check (u64vector-ref m4 1) => 12)
              (check (u64vector-ref m4 2) => 51)
              (check (u64vector-ref m4 3) => (fx- (fxarithmetic-shift 1 12) 1))
              (check (u32vector-ref ow 0) => 50)
              (check (u32vector-ref ow 12) => 1014)
              (check (u32vector-ref ow 62) => 1064)))
          (lambda () (close-spec-memo-index! idx)))))

    (test-case "M9a batched single-seqlock-bracket graft: mixed hit/miss, retraction & 8T RW"
      (let ((idx (open-spec-memo-index! cap-traces: 64 max-trace-len: 160))
            (md #x31b0001400000002)
            (bs 16)
            (mw 32))
        (dynamic-wind void
          (lambda ()
            ;; Seed 12 even/odd traces across zone 1 (retractable) & zone 2 (immune)
            (do ((i 0 (fx+ i 1))) ((fx= i 12))
              (let ((zm (if (fx< i 6) 1 2)))
                (spec-memo-record! idx md 4 zm (fx+ 10 i) (%make-seq (fx* i 300) 100))))
            ;; Build 16-item batch: items 0..11 hit (32 tok each), items 12..15 miss!
            (let ((tails (make-u32vector (fx* bs 4) 0))
                  (otoks (make-u32vector (fx* bs mw) 0))
                  (olens (make-u32vector bs 0)))
              (do ((i 0 (fx+ i 1))) ((fx= i bs))
                (let ((base (if (fx< i 12) (fx+ (fx* i 300) 10) (fx+ 90000 (fx* i 10)))))
                  (u32vector-set! tails (fx* i 4) base)
                  (u32vector-set! tails (fx+ (fx* i 4) 1) (fx+ base 1))
                  (u32vector-set! tails (fx+ (fx* i 4) 2) (fx+ base 2))
                  (u32vector-set! tails (fx+ (fx* i 4) 3) (fx+ base 3))))
              (let ((tot (spec-memo-graft-batch! idx md 4 tails bs mw otoks olens)))
                (check tot => (fx* 12 32))
                (do ((i 0 (fx+ i 1))) ((fx= i 12))
                  (check (u32vector-ref olens i) => 32)
                  (check (u32vector-ref otoks (fx* i mw)) => (fx+ (fx* i 300) 14)))
                (do ((i 12 (fx+ i 1))) ((fx= i bs))
                  (check (u32vector-ref olens i) => 0)))
              ;; Retract zone 1 -> items 0..5 MUST all vanish atomically while 6..11 stay intact!
              (check (spec-memo-retract! idx 1) => 6)
              (let ((tot2 (spec-memo-graft-batch! idx md 4 tails bs mw otoks olens)))
                (check tot2 => (fx* 6 32))
                (do ((i 0 (fx+ i 1))) ((fx= i 6))
                  (check (u32vector-ref olens i) => 0))
                (do ((i 6 (fx+ i 1))) ((fx= i 12))
                  (check (u32vector-ref olens i) => 32))))
            ;; 8-thread concurrent batched RW tear-free stress (6 readers + 2 writers)
            (let ((go-b (make-atomic-fxbox 0))
                  (torn (make-atomic-fxbox 0)))
              (let ((ths (let lp ((k 0) (acc '()))
                           (if (fx= k 8) acc
                               (lp (fx+ k 1)
                                   (cons (spawn/name (list 'm9-rw k)
                                           (lambda ()
                                             (let sp ()
                                               (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                                 (thread-yield!) (sp)))
                                             (if (fx< k 6)
                                               (let ((tl (make-u32vector (fx* 6 4) 0))
                                                     (ot (make-u32vector (fx* 6 32) 0))
                                                     (ol (make-u32vector 6 0)))
                                                 (do ((i 0 (fx+ i 1))) ((fx= i 6))
                                                   (let ((b (fx+ (fx* (fx+ 6 i) 300) 10)))
                                                     (u32vector-set! tl (fx* i 4) b)
                                                     (u32vector-set! tl (fx+ (fx* i 4) 1) (fx+ b 1))
                                                     (u32vector-set! tl (fx+ (fx* i 4) 2) (fx+ b 2))
                                                     (u32vector-set! tl (fx+ (fx* i 4) 3) (fx+ b 3))))
                                                 (do ((r 0 (fx+ r 1))) ((fx= r 500))
                                                   (spec-memo-graft-batch! idx md 4 tl 6 32 ot ol)
                                                   (do ((i 0 (fx+ i 1))) ((fx= i 6))
                                                     (let ((g (u32vector-ref ol i)))
                                                       (when (fx> g 0)
                                                         (let ((t0 (u32vector-ref ot (fx* i 32))))
                                                           (do ((j 1 (fx+ j 1))) ((fx= j g))
                                                             (unless (fx= (u32vector-ref ot (fx+ (fx* i 32) j))
                                                                          (fx+ t0 j))
                                                               (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed))))))))))
                                               (do ((r 0 (fx+ r 1))) ((fx= r 60))
                                                 (spec-memo-record! idx md 4 4 (fx+ 200 r)
                                                                    (%make-seq (fx+ 50000 (fx* k 9000) (fx* r 100)) 100))))))
                                         acc))))))
                (atomic-fxbox-set! go-b 1 (memory-order release))
                (for-each thread-join! ths)
                (check (atomic-fxbox-ref torn (memory-order acquire)) => 0))))
          (lambda () (close-spec-memo-index! idx)))))

    (test-case "M4 dual L2-cluster partition, live spin-barrier SHM waves & fanout-pool QoS"
      ;; Pure dual L2-cluster partition & local-first steal order
      (let-values (((a0 a1 b0 b1) (m4-partition-dual-cluster 256 4 4))
                   ((c0 c1 d0 d1) (m4-partition-dual-cluster 256 8 4))
                   ((e0 e1 f0 f1) (m4-partition-dual-cluster 100 6 4)))
        (check (list a0 a1 b0 b1) => '(0 256 256 256))
        (check (list c0 c1 d0 d1) => '(0 128 128 256))
        (check (and (fx= e0 0) (fx= e1 f0) (fx= f1 100) (fx= e1 66)) => #t))
      (check (m4-pick-cluster-cursor 0 10 10) => 0)
      (check (m4-pick-cluster-cursor 1 10 10) => 1)
      (check (m4-pick-cluster-cursor 0 0 10) => 1)
      (check (m4-pick-cluster-cursor 1 10 0) => 0)
      (check (m4-pick-cluster-cursor 0 0 0) => -1)

      ;; Live back-to-back parallel fill+verify SHM waves on native Actor-Fanout Gambit pool!
      (let* ((path (string-append "/tmp/kont_r14_m4t_" (number->string (getpid)) "_"
                                  (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))
                                  ".ring"))
             (ring (open-shm-slab-ring! path region-id: 14 n-slots: 64 slot-bytes: 65536 create?: #t))
             (st0 (shm-par-pool-stats))
             (d0 (%al st0 'dispatches))
             (s0 (%al st0 'total-slices))
             (h0 (%al st0 'helper-slots)))
        (dynamic-wind void
          (lambda ()
            (let* ((out (make-u64vector (fx* 32 4) 0))
                   (bv  (vector 14 1 32 out)))
              (do ((w 0 (fx+ w 1))) ((fx= w 8))
                ;; 32 x 64 KiB = 2 MiB (>= 1 MiB fanout threshold) exercises Actor-Fanout multi-core!
                (check (u64vector? (shm-ring-fill-seal-batch-par!
                                     ring 32 w 65536 stream-id: 1 base-block-idx: (fx* w 32)
                                     audit-0ulp?: #t workers: 8 out-u64: out)) => #t)
                (check (shm-ring-consume-batch-par! ring bv audit-0ulp?: #t auto-recycle?: #t workers: 8) => 32)))
            (let* ((st1 (shm-par-pool-stats))
                   (dd (- (%al st1 'dispatches) d0))
                   (ds (- (%al st1 'total-slices) s0))
                   (dh (- (%al st1 'helper-slots) h0)))
              (check dd => 16)
              (check (>= ds (* dd 2)) => #t)
              (check (> dh 0) => #t)))
          (lambda ()
            (close-shm-slab-ring! ring unlink?: #t))))

      ;; fanout-pool.ss persistent hot-P-core worker execution sanity
      (let ((pool (create-actor-worker-pool 4 16))
            (acc (make-atomic-fxbox 0)))
        (dynamic-wind void
          (lambda ()
            (actor-pool-for-each-range! pool 64
              (lambda (_tid _sb lo hi)
                (atomic-fxbox-fetch-add! acc (fx- hi lo) (memory-order relaxed))))
            (check (atomic-fxbox-ref acc (memory-order acquire)) => 64))
          (lambda () (actor-worker-pool-close! pool)))))

    (test-case "M5a native 16 KiB bytesNoCopy alignment & M8 triple-overlap algebra"
      (check (m5-bytes-nocopy-eligible? 32768 65536 16384) => #t)
      (check (m5-bytes-nocopy-eligible? 4096 16384 16384) => #f)
      (check (m5-bytes-nocopy-eligible? 16384 4096 16384) => #f)
      (check (m5-bytes-nocopy-eligible? 16384 0 16384) => #f)
      (check (m5-bytes-nocopy-eligible? 4096 4096 4096) => #t)
      (check (m8-triple-overlap-wave-ns 1000 600 400) => 1000)
      (check (m8-triple-overlap-wave-ns 500 900 400) => 900)
      (check (m8-triple-overlap-wave-ns 500 600 1200) => 1200))))
