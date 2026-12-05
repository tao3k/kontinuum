;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Round 14 Concurrency Benchmark:
;;;   - M6a: Zero-`##values`-boxing `spec-memo-graft-into!` across t = 1, 2, 4, 6, 8
;;;     (eliminating R13's `t=8 gc=1` tuple boxing!).
;;;   - M9a: Batched single-seqlock-bracket `spec-memo-graft-batch!` (B = 1, 8, 16,
;;;     32, 64 on t = 1 and t = 8) measuring BILLIONS of draft-tokens/s at gc=0.
;;;   - M6a: Zero-box `h21-compact-into!` (`W = 63`).
;;;   - M4: Back-to-back `64 MiB` (`256 x 256 KiB`) parallel `fill+2xCRC32C-64`
;;;     waves exercising Dekker zero-syscall adaptive spin-barrier & dual L2 stealing.

(import :std/os/pid
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/server/actor-protocol/shm-slab-lane
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/actor-protocol/silicon-concurrency)

(export main)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))
(def (%fmt2 x) (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (%al al k (d 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-trace (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fxand (fx+ base i) #x3ffff)))))

(def (%bench-m6a-zerobox-seqlock)
  (let ((idx (open-spec-memo-index! cap-traces: 256 max-trace-len: 256))
        (md #x1122334455667788)
        (qm 4)
        (base-mops 0.0))
    (dynamic-wind void
      (lambda ()
        (do ((tr 0 (fx+ tr 1))) ((fx= tr 64))
          (spec-memo-record! idx md qm 1 (fx+ 100 tr) (%make-trace (fx* tr 512) 160)))
        (let ((tl (u32vector 524 525 526 527)) (ov (make-u32vector 63 0)))
          (do ((i 0 (fx+ i 1))) ((fx= i 2000))
            (spec-memo-graft-into! idx md qm tl 63 ov)))
        (for-each
          (lambda (nth)
            (let* ((per-th 50000)
                   (go-b (make-atomic-fxbox 0))
                   (ready (make-atomic-fxbox 0))
                   (tot-toks (make-atomic-fxbox 0))
                   (gc0 (%gc-count))
                   (ths (let lp ((k 0) (acc '()))
                          (if (fx= k nth) acc
                              (lp (fx+ k 1)
                                  (cons (spawn/name (list 'm6a-rd k)
                                          (lambda ()
                                            (silicon-pin-hot-p-core!)
                                            (let* ((tb (fx+ (fx* (fxmodulo (fx* k 7) 64) 512) 12))
                                                   (tl (u32vector tb (fx+ tb 1) (fx+ tb 2) (fx+ tb 3)))
                                                   (ov (make-u32vector 63 0))
                                                   (acc-t 0))
                                              (atomic-fxbox-fetch-add! ready 1 (memory-order release))
                                              (let sp ()
                                                (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                                  (thread-yield!) (sp)))
                                              (do ((i 0 (fx+ i 1))) ((fx= i per-th))
                                                (set! acc-t (fx+ acc-t
                                                                 (spec-memo-graft-into! idx md qm tl 63 ov))))
                                              (atomic-fxbox-fetch-add! tot-toks acc-t (memory-order relaxed)))))
                                        acc))))))
              (let rw ()
                (when (fx< (atomic-fxbox-ref ready (memory-order acquire)) nth)
                  (thread-yield!) (rw)))
              (let ((t0 (%now-ns)))
                (atomic-fxbox-set! go-b 1 (memory-order release))
                (for-each thread-join! ths)
                (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                       (gc-d (- (%gc-count) gc0))
                       (tot-ops (fx* nth per-th))
                       (got-toks (atomic-fxbox-ref tot-toks (memory-order acquire)))
                       (m-ops (/ (* (exact->inexact tot-ops) 1e3) (exact->inexact dt-ns)))
                       (b-tok (/ (exact->inexact got-toks) (exact->inexact dt-ns))))
                  (unless (fx= got-toks (fx* tot-ops 63)) (error "bad m6a count" got-toks))
                  (when (fx= nth 1) (set! base-mops m-ops))
                  (for-each display
                    (list "BENCH_M6A_ZEROBOX threads=" nth
                          " ops=" tot-ops
                          " m_grafts_per_s=" (%fmt2 m-ops)
                          " b_tok_per_s=" (%fmt2 b-tok)
                          " scale_vs_1t=" (%fmt2 (if (> base-mops 0.0) (/ m-ops base-mops) 1.0))
                          " gc=" gc-d "\n"))
                  (force-output)))))
          '(1 2 4 6 8))

        ;; M9a: Single-seqlock-bracket batched multi-anchor graft (1T & 8T)
        (for-each
          (lambda (spec)
            (let* ((nth (car spec))
                   (bs  (cadr spec))
                   (batches-per-th (caddr spec))
                   (go-b (make-atomic-fxbox 0))
                   (ready (make-atomic-fxbox 0))
                   (tot-toks (make-atomic-fxbox 0))
                   (gc0 (%gc-count))
                   (ths (let lp ((k 0) (acc '()))
                          (if (fx= k nth) acc
                              (lp (fx+ k 1)
                                  (cons (spawn/name (list 'm9a k bs)
                                          (lambda ()
                                            (silicon-pin-hot-p-core!)
                                            (let ((tl (make-u32vector (fx* bs 4) 0))
                                                  (ot (make-u32vector (fx* bs 63) 0))
                                                  (ol (make-u32vector bs 0))
                                                  (acc-t 0))
                                              (do ((i 0 (fx+ i 1))) ((fx= i bs))
                                                (let ((b (fx+ (fx* (fxmodulo (fx+ (fx* k 7) i) 64) 512) 12)))
                                                  (u32vector-set! tl (fx* i 4) b)
                                                  (u32vector-set! tl (fx+ (fx* i 4) 1) (fx+ b 1))
                                                  (u32vector-set! tl (fx+ (fx* i 4) 2) (fx+ b 2))
                                                  (u32vector-set! tl (fx+ (fx* i 4) 3) (fx+ b 3))))
                                              (atomic-fxbox-fetch-add! ready 1 (memory-order release))
                                              (let sp ()
                                                (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                                  (thread-yield!) (sp)))
                                              (do ((r 0 (fx+ r 1))) ((fx= r batches-per-th))
                                                (set! acc-t (fx+ acc-t
                                                                 (spec-memo-graft-batch! idx md qm tl bs 63 ot ol))))
                                              (atomic-fxbox-fetch-add! tot-toks acc-t (memory-order relaxed)))))
                                        acc))))))
              (let rw ()
                (when (fx< (atomic-fxbox-ref ready (memory-order acquire)) nth)
                  (thread-yield!) (rw)))
              (let ((t0 (%now-ns)))
                (atomic-fxbox-set! go-b 1 (memory-order release))
                (for-each thread-join! ths)
                (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                       (gc-d (- (%gc-count) gc0))
                       (tot-items (fx* nth (fx* bs batches-per-th)))
                       (got-toks (atomic-fxbox-ref tot-toks (memory-order acquire)))
                       (m-ops (/ (* (exact->inexact tot-items) 1e3) (exact->inexact dt-ns)))
                       (b-tok (/ (exact->inexact got-toks) (exact->inexact dt-ns))))
                  (unless (fx= got-toks (fx* tot-items 63)) (error "bad m9a count" got-toks))
                  (for-each display
                    (list "BENCH_M9A_BATCH threads=" nth
                          " batch=" bs
                          " items=" tot-items
                          " m_grafts_per_s=" (%fmt2 m-ops)
                          " b_tok_per_s=" (%fmt2 b-tok)
                          " ns_per_item=" (%fmt2 (/ (exact->inexact dt-ns) (exact->inexact tot-items)))
                          " gc=" gc-d "\n"))
                  (force-output)))))
          '((1 1 50000) (1 16 10000) (1 64 5000) (6 64 5000) (8 64 5000))))
      (lambda () (close-spec-memo-index! idx)))))

(def (%bench-m6a-h21-into)
  (let* ((forced (%make-trace 100 15))
         (memo   (%make-trace 500 48))
         (ow     (make-u32vector 63 0))
         (m4     (make-u64vector 4 0))
         (iters  200000)
         (gc0    (%gc-count))
         (t0     (%now-ns))
         (sum-w  0))
    (do ((i 0 (fx+ i 1))) ((fx= i iters))
      (set! sum-w (fx+ sum-w (h21-compact-into! forced 15 memo 48 63 ow m4))))
    (let ((ns-op (/ (exact->inexact (max 1 (- (%now-ns) t0))) (exact->inexact iters)))
          (gc-d (- (%gc-count) gc0)))
      (unless (fx= sum-w (fx* iters 63)) (error "bad h21-into" sum-w))
      (for-each display
        (list "BENCH_M6A_H21_INTO iters=" iters
              " ns_per_wave=" (%fmt2 ns-op)
              " gc=" gc-d "\n"))
      (force-output))))

(def (%bench-m4-spin-barrier-shm)
  ;; Back-to-back 64 MiB (256 x 256 KiB) fill+2xCRC32C-64 waves measuring GB/s + zero-syscall wake %!
  (let* ((path (string-append "/tmp/kont_r14_m4b_" (number->string (getpid)) "_"
                              (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))
                              ".ring"))
         (ring (open-shm-slab-ring! path region-id: 140 n-slots: 256 slot-bytes: 262144 create?: #t))
         (out  (make-u64vector (fx* 256 4) 0))
         (bv   (vector 140 1 256 out)))
    (dynamic-wind void
      (lambda ()
        ;; Warmup worker spawn
        (shm-ring-fill-seal-batch-par! ring 256 0 262144 stream-id: 1 base-block-idx: 0 audit-0ulp?: #t workers: 8 out-u64: out)
        (shm-ring-consume-batch-par! ring bv audit-0ulp?: #t auto-recycle?: #t workers: 8)
        (for-each
          (lambda (nw)
            (let* ((waves 6)
                   (st0 (shm-par-barrier-stats))
                   (gc0 (%gc-count))
                   (t0  (%now-ns)))
              (do ((w 0 (fx+ w 1))) ((fx= w waves))
                (unless (shm-ring-fill-seal-batch-par! ring 256 w 262144 stream-id: 1 base-block-idx: 0 audit-0ulp?: #t workers: nw out-u64: out)
                  (error "fill failed"))
                (unless (fx= (shm-ring-consume-batch-par! ring bv audit-0ulp?: #t auto-recycle?: #t workers: nw) 256)
                  (error "consume failed")))
              (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                     (gc-d (- (%gc-count) gc0))
                     (st1 (shm-par-barrier-stats))
                     (dd (- (%al st1 'dispatches) (%al st0 'dispatches)))
                     (dz (- (%al st1 'zero-syscall-wakes) (%al st0 'zero-syscall-wakes)))
                     (dr (- (%al st1 'remote-steals) (%al st0 'remote-steals)))
                     (bytes (* (exact->inexact waves) 67108864.0))
                     (gbs (/ bytes (exact->inexact dt-ns)))
                     (zpct (if (> dd 0) (* 100.0 (/ (exact->inexact dz) (exact->inexact dd))) 0.0)))
                (for-each display
                  (list "BENCH_M4_SHM_PAR workers=" nw
                        " waves=" waves
                        " gb_s=" (%fmt2 gbs)
                        " zero_sys_pct=" (%fmt2 zpct)
                        " zero_sys=" dz "/" dd
                        " remote_steals=" dr
                        " gc=" gc-d "\n"))
                (force-output))))
          '(4 8)))
      (lambda () (close-shm-slab-ring! ring unlink?: #t)))))

(def (main . _args)
  (%bench-m6a-zerobox-seqlock)
  (%bench-m6a-h21-into)
  (%bench-m4-spin-barrier-shm))
