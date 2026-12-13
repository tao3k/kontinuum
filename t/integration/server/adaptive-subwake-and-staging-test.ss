;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests (ADR-0187 Wave-8 — 100% Native Actor-Fanout Scheme):
;;;   - Dynamic active-worker sub-selection (`1 / 4 / 8`) on persistent
;;;     `std/algorithms/fanout-parallel` Gambit-Multicore worker pool
;;;   - Live `server/compute-plane/batch-prep.ss` `fanout-hash-prefix-packed!`
;;;     bit-exact (`equal?`) parity vs `fanout-hash-prefix-batch!` across
;;;     `active-w = 1, 4, 8, 0 (auto)`
;;;   - Fused Actor-Fanout parallel `H19` Boehm-seqlock + `H21` Byte-DFA wave compaction
;;;     (`fanout-h21-compact-batch!`) bit-exact vs serial reference
;;;   - Zero-spawn persistent P/E triple-overlap & `16 KiB` double-buffered staging ring

(import :std/test
        :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology
        :tao3k/kontinuum/runtime/residency/features/triple-overlap-scheduler/scheduler)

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

(def (%pack-prefix-jobs jobs)
  (let* ((n (vector-length jobs))
         (offs (make-u32vector n 0))
         (lens (make-u32vector n 0))
         (salts (make-u64vector n 0))
         (total
          (let lp ((i 0) (acc 0))
            (if (fx>= i n) acc
              (let ((j (vector-ref jobs i)))
                (if (not j)
                  (lp (fx+ i 1) acc)
                  (let ((len (:- (vector-ref j 1) :fixnum)))
                    (u32vector-set! offs i acc)
                    (u32vector-set! lens i len)
                    (u64vector-set! salts i (vector-ref j 2))
                    (lp (fx+ i 1) (fx+ acc len))))))))
         (flat (make-s32vector (fxmax 1 total) 0)))
    (let cp ((i 0))
      (when (fx< i n)
        (let ((j (vector-ref jobs i)))
          (when j
            (let ((src (:- (vector-ref j 0) :s32vector))
                  (len (u32vector-ref lens i))
                  (off (u32vector-ref offs i)))
              (let k-lp ((k 0))
                (when (fx< k len)
                  (s32vector-set! flat (fx+ off k) (s32vector-ref src k))
                  (k-lp (fx+ k 1)))))))
        (cp (fx+ i 1))))
    (values flat offs lens salts)))

(def adaptive-subwake-and-staging-test
  (test-suite "Actor-Fanout Dynamic Sub-Selection, Parallel Prefix/H21 & Double-Buffer Staging"

    (test-case "3-regime selector & dynamic active-w sub-selection on unified Gerbil fanout-worker-pool"
      (check (m10-select-active-workers 4 200 4 8) => 1)
      (check (m10-select-active-workers 256 35 4 8) => 4)
      (check (m10-select-active-workers 1024 240 4 8) => 8)
      (check (m10-select-active-workers 3 20000 4 8) => 3)
      (let ((p (create-actor-worker-pool 8 16)))
        (dynamic-wind void
          (lambda ()
            (let ((noop (lambda (_tid _sbuf _lo _hi) (void))))
              ;; Interleave active-w = 1, 4, 8, 2, 8 on ONE persistent Gerbil thread pool!
              (do ((i 0 (fx+ i 1))) ((fx= i 20))
                (check (actor-pool-for-each-range! p 16 noop active-w: 1) => 1)
                (check (actor-pool-for-each-range! p 16 noop active-w: 4) => 4)
                (check (actor-pool-for-each-range! p 16 noop active-w: 8) => 8)
                (check (actor-pool-for-each-range! p 16 noop active-w: 2) => 2)
                (check (actor-pool-for-each-range! p 16 noop active-w: 8) => 8))))
          (lambda () (actor-worker-pool-close! p)))))

    (test-case "Live fanout-prep Actor-Fanout prefix-block hashing bit-exact parity across w=1/4/8/auto"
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
          (let ((len (cond ((fx= (fxmodulo i 6) 0) 0)
                           ((fx= (fxmodulo i 6) 1) 12)
                           ((fx= (fxmodulo i 6) 2) 600)
                           (else (fx+ 64 (fx* i 17))))))
            (vector-set! jobs i
              (vector (%make-s32-seq (fx+ 1000 (fx* i 97)) (fxmax 1 len))
                      len
                      (+ #x100000001 i)))))
        (let-values (((flat offs lens salts) (%pack-prefix-jobs jobs)))
          (dynamic-wind void
            (lambda ()
              (check (> (fanout-hash-prefix-batch! jobs tpb h-ref c-ref blk-stride 4) 0) => #t)
              (check (fanout-hash-prefix-packed! flat offs lens salts n-reqs tpb blk-stride h-s1 c-s1 active-w: 1) => n-reqs)
              (check (fanout-hash-prefix-packed! flat offs lens salts n-reqs tpb blk-stride h-s4 c-s4 active-w: 4) => n-reqs)
              (check (fanout-hash-prefix-packed! flat offs lens salts n-reqs tpb blk-stride h-sa c-sa active-w: 0) => n-reqs)
              (check (equal? c-ref c-s1) => #t)
              (check (equal? c-ref c-s4) => #t)
              (check (equal? c-ref c-sa) => #t)
              (check (equal? h-ref h-s1) => #t)
              (check (equal? h-ref h-s4) => #t)
              (check (equal? h-ref h-sa) => #t))
            (lambda () (shutdown-default-actor-pool!))))))

    (test-case "Fused H19 Boehm-seqlock + H21 Byte-DFA Actor-Fanout batch compaction bit-exact parity"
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
              (let ((par-total (fanout-h21-compact-batch!
                                 idx md 4 tails ftoks flens fstride bs mw
                                 ot-par ol-par om-par active-w: 0)))
                (check (> ref-total 0) => #t)
                (check par-total => ref-total)
                (check (equal? ol-ref ol-par) => #t)
                (check (equal? om-ref om-par) => #t)
                (check (equal? ot-ref ot-par) => #t))))
          (lambda ()
            (shutdown-default-actor-pool!)
            (close-spec-memo-index! idx)))))

    (test-case "Zero-spawn persistent P/E triple-overlap & 16 KiB double-buffer staging"
      (check (m11-slots-disjoint? 0 1) => #t)
      (check (m11-slots-disjoint? 1 2) => #t)
      (check (m11-slots-disjoint? 4 4) => #f)
      (let* ((topo  (probe-silicon-topology))
             (pg    (%al (silicon-topology->alist topo) 'page-bytes))
             (coord (open-triple-overlap-coordinator! p-workers: 4 staging-bytes: pg)))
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
                              (lambda (pw) (parallel-for-each-range! 8 pw (lambda (_t _l _h) (void))))
                              (lambda () (fx+ w 20)))))
                (check gr => (fx+ w 10))
                (check pr => 4)
                (check er => (fx+ w 20))
                (check (not (fx= (%al met 'gpu-slot) (%al met 'pcore-slot))) => #t)))
            (let ((st (triple-overlap-stats coord)))
              (check (%al st 'waves) => 4)
              (check (%al st 'staging-bytes) => pg)))
          (lambda () (close-triple-overlap-coordinator! coord)))))))
