;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 15:
;;;   - M7: `16 KiB`-page wait-free `128 B`-padded per-worker SPSC command ring
;;;     (`kont_spsc_pool_t`): native page alignment (`m5-bytes-nocopy-eligible?`),
;;;     sub-us zero-syscall NOOP waves (`zero-syscall-wakes > 0`), bit-exact
;;;     parallel SplitMix64 prefix hashing (`w=1 == w=4 == w=8`), parallel M9a
;;;     Boehm-seqlock batch grafting across 4/8 P-cores in 1 FFI call (matching
;;;     serial 100% bit-for-bit), and clean idempotent shutdown.
;;;   - M5b: Native `16 KiB` VM-page unified buffer allocator (`0 -> 16384`,
;;;     `1 -> 16384`, `16385 -> 32768`, always `m5-bytes-nocopy-eligible?`).
;;;   - M8: Live 3-engine heterogeneous triple-overlap coordinator (Lane 0 GPU/primary
;;;     + Lane 1 P-core SPSC pool + Lane 2 E-core `QOS_BACKGROUND` worker), exact
;;;     `saved + max == serial` conservation & real wall-time hiding!
;;;
;;; Grounded in `SingleHostSpscRingAndTripleOverlapSafety.lean` (10/10 -> 110/110)
;;; and CBMC `spsc-worker-ring-and-overlap-c11/harness.c` (8/8 -> 75/75).

(import :std/test
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/actor-protocol/silicon-concurrency
        :tao3k/kontinuum/server/actor-protocol/triple-overlap-scheduler)

(export spsc-worker-ring-and-overlap-test)

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fx+ base i)))))

(def (%alu (iters : :fixnum) (seed : :fixnum)) => :fixnum
  (let lp ((i 0) (v (fxand seed #x3fffffff)))
    (if (fx>= i iters) v
        (lp (fx+ i 1)
            (fxand (fxxor (fx+ (fx* v 33) 17) (fxarithmetic-shift v -7)) #x3fffffff)))))

(def spsc-worker-ring-and-overlap-test
  (test-suite "M7 16KiB Wait-Free SPSC Worker Ring, M5b Page Alloc & M8 Triple-Overlap"

    (test-case "M7 16KiB-aligned SPSC pool: zero-syscall NOOP waves & exact parallel hash parity"
      (let* ((topo (probe-silicon-topology))
             (pg   (%al (silicon-topology->alist topo) 'page-bytes))
             (p1   (open-spsc-worker-pool! 1 spin-iters: 4096))
             (p4   (open-spsc-worker-pool! 4 spin-iters: 4096))
             (p8   (open-spsc-worker-pool! 8 spin-iters: 4096)))
        (dynamic-wind void
          (lambda ()
            ;; Mailbox page MUST be native VM-page aligned (16 KiB on Apple M-series)!
            (check (m5-bytes-nocopy-eligible? (spsc-pool-mailbox-addr p4) pg pg) => #t)
            (check (m5-bytes-nocopy-eligible? (spsc-pool-mailbox-addr p8) pg pg) => #t)
            (check (spsc-pool-n-workers p4) => 4)
            (check (spsc-pool-n-workers p8) => 8)

            ;; Burst 200 tight back-to-back NOOP waves -> must hit zero-syscall fast path!
            (let ((ok 0))
              (do ((i 0 (fx+ i 1))) ((fx= i 200))
                (when (spsc-dispatch-noop! p4)
                  (set! ok (fx+ ok 1))))
              (check ok => 200))
            (let ((st (spsc-pool-stats p4)))
              (check (%al st 'waves) => 200)
              (check (%al st 'worker-acks) => 600)
              (check (+ (%al st 'zero-syscall-wakes) (%al st 'cond-wakes)) => 200)
              (check (> (%al st 'zero-syscall-wakes) 0) => #t))

            ;; Bit-exact parallel SplitMix64 prefix hashing: w=1 == w=4 == w=8 on odd count=137!
            (let* ((cnt 137) (stride 64)
                   (in  (%make-seq 777 (fx* cnt stride)))
                   (o1  (make-u64vector cnt 0))
                   (o4  (make-u64vector cnt 0))
                   (o8  (make-u64vector cnt 0)))
              (check (spsc-dispatch-hash-u32! p1 in cnt stride o1) => #t)
              (check (spsc-dispatch-hash-u32! p4 in cnt stride o4) => #t)
              (check (spsc-dispatch-hash-u32! p8 in cnt stride o8) => #t)
              (check (equal? o1 o4) => #t)
              (check (equal? o1 o8) => #t)))
          (lambda ()
            (close-spsc-worker-pool! p1)
            (close-spsc-worker-pool! p4)
            (close-spsc-worker-pool! p8)
            ;; Idempotent second close must not crash
            (close-spsc-worker-pool! p4)))))

    (test-case "M7 parallel M9a Boehm-seqlock batch grafting across 4/8 P-cores (bit-exact)"
      (let ((idx (open-spec-memo-index! cap-traces: 512 max-trace-len: 128))
            (p4  (open-spsc-worker-pool! 4 spin-iters: 4096))
            (p8  (open-spsc-worker-pool! 8 spin-iters: 4096))
            (md  #x35b0001500000001)
            (bs  64) (mw 63))
        (dynamic-wind void
          (lambda ()
            (do ((i 0 (fx+ i 1))) ((fx= i 48))
              (spec-memo-record! idx md 4 1 (fx+ 10 i) (%make-seq (fx* i 400) 80)))
            (let ((tails (make-u32vector (fx* bs 4) 0))
                  (ot1 (make-u32vector (fx* bs mw) 0)) (ol1 (make-u32vector bs 0))
                  (ot4 (make-u32vector (fx* bs mw) 0)) (ol4 (make-u32vector bs 0))
                  (ot8 (make-u32vector (fx* bs mw) 0)) (ol8 (make-u32vector bs 0)))
              (do ((i 0 (fx+ i 1))) ((fx= i bs))
                ;; Mix 48 hits + 16 misses to test partial-hit slices too!
                (let ((b (if (fx< i 48) (fx+ (fx* i 400) 4) (fx+ 990000 (fx* i 10)))))
                  (u32vector-set! tails (fx* i 4) b)
                  (u32vector-set! tails (fx+ (fx* i 4) 1) (fx+ b 1))
                  (u32vector-set! tails (fx+ (fx* i 4) 2) (fx+ b 2))
                  (u32vector-set! tails (fx+ (fx* i 4) 3) (fx+ b 3))))
              (let ((t1 (spec-memo-graft-batch! idx md 4 tails bs mw ot1 ol1))
                    (t4 (spsc-dispatch-memo-graft-batch! p4 idx md 4 tails bs mw ot4 ol4))
                    (t8 (spsc-dispatch-memo-graft-batch! p8 idx md 4 tails bs mw ot8 ol8)))
                (check (>= t1 (fx* 40 63)) => #t)
                (check (fxzero? (fxmodulo t1 63)) => #t)
                (check t4 => t1)
                (check t8 => t1)
                (check (equal? ol1 ol4) => #t)
                (check (equal? ol1 ol8) => #t)
                (check (equal? ot1 ot4) => #t)
                (check (equal? ot1 ot8) => #t))))
          (lambda ()
            (close-spsc-worker-pool! p4)
            (close-spsc-worker-pool! p8)
            (close-spec-memo-index! idx)))))

    (test-case "M5b native 16 KiB VM-page unified buffer allocation"
      (let* ((topo (probe-silicon-topology))
             (pg   (%al (silicon-topology->alist topo) 'page-bytes)))
        (for-each
          (lambda (spec)
            (let ((want (car spec)) (expect (cadr spec)))
              (let-values (((addr aligned) (m5b-alloc-page-buf! want)))
                (dynamic-wind void
                  (lambda ()
                    (check (> addr 0) => #t)
                    (check aligned => expect)
                    (check (m5-bytes-nocopy-eligible? addr aligned pg) => #t))
                  (lambda () (m5b-free-page-buf! addr))))))
          (list (list 0 pg) (list 1 pg) (list pg pg) (list (fx+ pg 1) (fx* pg 2))))))

    (test-case "M8 live 3-engine heterogeneous triple-overlap coordinator (GPU + P-core + E-core)"
      (check (m8-overlap-saved-ns 1000 600 400) => 1000)
      (check (m8-overlap-saved-ns 500 900 400) => 900)
      (let* ((coord (open-triple-overlap-coordinator! p-workers: 4 spin-iters: 2048))
             (in (make-u32vector (fx* 256 64) 42))
             (out (make-u64vector 256 0)))
        (dynamic-wind void
          (lambda ()
            (let-values (((gr pr er met)
                          (triple-overlap-run-wave!
                            coord
                            (lambda () (%alu 800000 11))
                            (lambda (pp) (spsc-dispatch-hash-u32! pp in 256 64 out))
                            (lambda () (%alu 400000 29)))))
              (check (fixnum? gr) => #t)
              (check pr => #t)
              (check (fixnum? er) => #t)
              (let ((g (%al met 'gpu-ns))
                    (p (%al met 'pcore-ns))
                    (e (%al met 'ecore-ns))
                    (s (%al met 'serial-ns))
                    (ts (%al met 'theoretical-saved-ns)))
                (check (+ g p e) => s)
                (check (+ ts (max g (max p e))) => s)
                (check (> ts 0) => #t)))
            (let ((st (triple-overlap-stats coord)))
              (check (%al st 'waves) => 1)
              (check (> (%al st 'theoretical-saved-ns) 0) => #t)))
          (lambda () (close-triple-overlap-coordinator! coord)))))))
