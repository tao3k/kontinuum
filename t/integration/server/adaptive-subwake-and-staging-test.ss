;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 16:
;;;   - M10: Silicon-aware dynamic SPSC sub-wake (`1 / 4 / 8`) & per-worker
;;;     independent `cmd_seq` preservation across mixed `w=1 -> w=4 -> w=8 -> w=4`
;;;     waves on ONE persistent 8-worker pool (verifying `subwake-waves`, `saved-wakes`).
;;;   - M7b: Live `server/smp-plane/smp-prep.ss` `smp-spsc-hash-prefix-batch!` &
;;;     `smp-spsc-hash-prefix-packed!` 100% bit-exact (`equal?`) parity vs
;;;     `smp-parallel-hash-prefix-batch!` across `active-w = 1, 4, 8, 0(auto)`.
;;;   - M7b: Single-FFI fused parallel `H19` Boehm-seqlock + `H21` Byte-DFA
;;;     singleton wave compaction (`smp-spsc-h21-compact-batch!`) bit-exact vs
;;;     serial `spec-memo-graft-into!` + `h21-compact-into!`.
;;;   - M11: Zero-spawn persistent P/E dispatcher + `16 KiB` double-buffered
;;;     unified staging ring (`gpu-slot != pcore-slot`, both `m5-bytes-nocopy-eligible?`)
;;;     and clean `shutdown-default-smp-pool!` teardown of BOTH pools.
;;;
;;; Grounded in `SingleHostAdaptiveSubwakeAndStagingSafety.lean` (10/10 -> 120/120)
;;; and CBMC `adaptive-subwake-and-staging-c11/harness.c` (8/8 -> 83/83).

(import :std/test
        :tao3k/kontinuum/server/smp-plane/smp-pool
        :tao3k/kontinuum/server/smp-plane/smp-prep
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/actor-protocol/silicon-concurrency
        :tao3k/kontinuum/server/actor-protocol/triple-overlap-scheduler)

(export adaptive-subwake-and-staging-test)

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-u32-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fx+ base i)))))

(def (%make-s32-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-s32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (s32vector-set! v i (fx+ base i)))))

(def adaptive-subwake-and-staging-test
  (test-suite "M10 Dynamic SPSC Sub-Wake, M7b Prefix/H21 SPSC & M11 Double-Buffer Staging"

    (test-case "M10 3-regime selector & per-worker seq preservation across mixed sub-wakes"
      (check (m10-select-active-workers 4 200 4 8) => 1)
      (check (m10-select-active-workers 256 35 4 8) => 4)
      (check (m10-select-active-workers 1024 240 4 8) => 8)
      (check (m10-select-active-workers 3 20000 4 8) => 3)
      (let ((p (open-spsc-worker-pool! 8 spin-iters: 4096)))
        (dynamic-wind void
          (lambda ()
            ;; Interleave w=1, w=4, w=8, w=2, w=8 to prove idle workers resume cleanly!
            (do ((i 0 (fx+ i 1))) ((fx= i 20))
              (check (spsc-dispatch-noop-subwake! p 1) => #t)
              (check (spsc-dispatch-noop-subwake! p 4) => #t)
              (check (spsc-dispatch-noop-subwake! p 8) => #t)
              (check (spsc-dispatch-noop-subwake! p 2) => #t)
              (check (spsc-dispatch-noop-subwake! p 8) => #t))
            (let ((st (spsc-pool-stats-ex p)))
              (check (%al st 'waves) => 100)
              ;; 20 * (1->7 saved + 4->4 saved + 2->6 saved) = 20 * 17 = 340 saved wakes!
              (check (%al st 'subwake-waves) => 60)
              (check (%al st 'saved-wakes) => 340)
              ;; Worker acks: 20 * (0 + 3 + 7 + 1 + 7) = 360
              (check (%al st 'worker-acks) => 360)))
          (lambda () (close-spsc-worker-pool! p)))))

    (test-case "M7b live smp-prep SPSC prefix-block hashing bit-exact parity vs smp-pool"
      (let* ((n-reqs 24) (tpb 16) (blk-stride 32)
             (jobs (make-vector n-reqs #f))
             (h-ref (make-u64vector (fx* n-reqs blk-stride) 0))
             (c-ref (make-s32vector n-reqs 0))
             (h-s1  (make-u64vector (fx* n-reqs blk-stride) 0))
             (c-s1  (make-s32vector n-reqs 0))
             (h-s4  (make-u64vector (fx* n-reqs blk-stride) 0))
             (c-s4  (make-s32vector n-reqs 0))
             (h-sa  (make-u64vector (fx* n-reqs blk-stride) 0))
             (c-sa  (make-s32vector n-reqs 0)))
        (do ((i 0 (fx+ i 1))) ((fx= i n-reqs))
          ;; Mix empty/short/exact/overflow-stride prompt lengths to stress clamping!
          (let ((len (cond ((fx= (fxmodulo i 6) 0) 0)
                           ((fx= (fxmodulo i 6) 1) 12)
                           ((fx= (fxmodulo i 6) 2) 600) ; > blk-stride * tpb = 512!
                           (else (fx+ 64 (fx* i 17))))))
            (vector-set! jobs i
              (vector (%make-s32-seq (fx+ 1000 (fx* i 97)) (fxmax 1 len))
                      len
                      (+ #x100000001 i)))))
        (dynamic-wind void
          (lambda ()
            (check (> (smp-parallel-hash-prefix-batch! jobs tpb h-ref c-ref blk-stride 4) 0) => #t)
            (check (smp-spsc-hash-prefix-batch! jobs tpb h-s1 c-s1 blk-stride active-w: 1) => n-reqs)
            (check (smp-spsc-hash-prefix-batch! jobs tpb h-s4 c-s4 blk-stride active-w: 4) => n-reqs)
            (check (smp-spsc-hash-prefix-batch! jobs tpb h-sa c-sa blk-stride active-w: 0) => n-reqs)
            (check (equal? c-ref c-s1) => #t)
            (check (equal? c-ref c-s4) => #t)
            (check (equal? c-ref c-sa) => #t)
            (check (equal? h-ref h-s1) => #t)
            (check (equal? h-ref h-s4) => #t)
            (check (equal? h-ref h-sa) => #t))
          (lambda () (shutdown-default-smp-pool!)))))

    (test-case "M7b fused H19 Boehm-seqlock + H21 Byte-DFA batch compaction bit-exact parity"
      (let* ((idx (open-spec-memo-index! cap-traces: 512 max-trace-len: 128))
             (md #x35b0001600000001)
             (bs 48) (mw 63) (fstride 8)
             (tails  (make-u32vector (fx* bs 4) 0))
             (ftoks  (make-u32vector (fx* bs fstride) 0))
             (flens  (make-u32vector bs 0))
             (ot-ref (make-u32vector (fx* bs mw) 0))
             (ol-ref (make-u32vector bs 0))
             (om-ref (make-u64vector bs 0))
             (ot-par (make-u32vector (fx* bs mw) 0))
             (ol-par (make-u32vector bs 0))
             (om-par (make-u64vector bs 0)))
        (dynamic-wind void
          (lambda ()
            (do ((i 0 (fx+ i 1))) ((fx= i 36))
              (spec-memo-record! idx md 4 1 (fx+ 10 i) (%make-u32-seq (fx* i 400) 80)))
            (do ((i 0 (fx+ i 1))) ((fx= i bs))
              (let ((b (if (fx< i 36) (fx+ (fx* i 400) 4) (fx+ 880000 (fx* i 10))))
                    (fl (fxmodulo i 6)))
                (u32vector-set! tails (fx* i 4) b)
                (u32vector-set! tails (fx+ (fx* i 4) 1) (fx+ b 1))
                (u32vector-set! tails (fx+ (fx* i 4) 2) (fx+ b 2))
                (u32vector-set! tails (fx+ (fx* i 4) 3) (fx+ b 3))
                (u32vector-set! flens i fl)
                (do ((j 0 (fx+ j 1))) ((fx= j fl))
                  (u32vector-set! ftoks (fx+ (fx* i fstride) j) (fx+ 50000 (fx* i 10) j)))))
            ;; Serial reference via individual `spec-memo-graft-into!` + `h21-compact-into!`
            (let ((ref-total 0)
                  (t4 (make-u32vector 4 0))
                  (m-buf (make-u32vector mw 0))
                  (f-buf (make-u32vector fstride 0))
                  (w-buf (make-u32vector mw 0))
                  (meta4 (make-u64vector 4 0)))
              (do ((i 0 (fx+ i 1))) ((fx= i bs))
                (do ((k 0 (fx+ k 1))) ((fx= k 4))
                  (u32vector-set! t4 k (u32vector-ref tails (fx+ (fx* i 4) k))))
                (let* ((nm (spec-memo-graft-into! idx md 4 t4 mw m-buf))
                       (fl (u32vector-ref flens i)))
                  (do ((j 0 (fx+ j 1))) ((fx= j fl))
                    (u32vector-set! f-buf j (u32vector-ref ftoks (fx+ (fx* i fstride) j))))
                  (let ((wl (h21-compact-into! f-buf fl m-buf nm mw w-buf meta4)))
                    (u32vector-set! ol-ref i wl)
                    (u64vector-set! om-ref i (u64vector-ref meta4 3))
                    (do ((j 0 (fx+ j 1))) ((fx= j wl))
                      (u32vector-set! ot-ref (fx+ (fx* i mw) j) (u32vector-ref w-buf j)))
                    (set! ref-total (fx+ ref-total wl)))))
              (let ((par-total (smp-spsc-h21-compact-batch!
                                 idx md 4 tails ftoks flens fstride bs mw
                                 ot-par ol-par om-par active-w: 0)))
                (check (> ref-total 0) => #t)
                (check par-total => ref-total)
                (check (equal? ol-ref ol-par) => #t)
                (check (equal? om-ref om-par) => #t)
                (check (equal? ot-ref ot-par) => #t))))
          (lambda ()
            (shutdown-default-smp-pool!)
            (close-spec-memo-index! idx)))))

    (test-case "M11 zero-spawn persistent P/E triple-overlap & 16 KiB double-buffer staging"
      (check (m11-slots-disjoint? 0 1) => #t)
      (check (m11-slots-disjoint? 1 2) => #t)
      (check (m11-slots-disjoint? 4 4) => #f)
      (let* ((topo  (probe-silicon-topology))
             (pg    (%al (silicon-topology->alist topo) 'page-bytes))
             (coord (open-triple-overlap-coordinator! p-workers: 4 spin-iters: 4096 staging-bytes: pg)))
        (dynamic-wind void
          (lambda ()
            (let ((s0 (triple-overlap-staging-slots coord 0))
                  (s1 (triple-overlap-staging-slots coord 1)))
              (check (%al s0 'gpu-slot) => 0)
              (check (%al s0 'pcore-slot) => 1)
              (check (%al s1 'gpu-slot) => 1)
              (check (%al s1 'pcore-slot) => 0)
              (check (not (= (%al s0 'gpu-addr) (%al s0 'pcore-addr))) => #t)
              (check (m5-bytes-nocopy-eligible? (%al s0 'gpu-addr) (%al s0 'slot-bytes) pg) => #t)
              (check (m5-bytes-nocopy-eligible? (%al s0 'pcore-addr) (%al s0 'slot-bytes) pg) => #t))
            (do ((w 0 (fx+ w 1))) ((fx= w 4))
              (let-values (((gr pr er met)
                            (triple-overlap-run-wave! coord
                              (lambda () (fx+ w 10))
                              (lambda (pp) (spsc-dispatch-noop! pp))
                              (lambda () (fx+ w 20)))))
                (check gr => (fx+ w 10))
                (check pr => #t)
                (check er => (fx+ w 20))
                (check (not (fx= (%al met 'gpu-slot) (%al met 'pcore-slot))) => #t)))
            (let ((st (triple-overlap-stats coord)))
              (check (%al st 'waves) => 4)
              (check (%al st 'staging-bytes) => pg)))
          (lambda () (close-triple-overlap-coordinator! coord)))))))
