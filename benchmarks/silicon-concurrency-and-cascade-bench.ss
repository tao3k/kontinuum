;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Single-Host Extreme Concurrency & H22 Cascade Benchmark:
;;;   - M1 (`H19b`): Wait-free Boehm C11 seqlock + 16x128B cacheline-padded
;;;     stat stripes scaling across t = 1, 2, 4, 6, 8 P-core QoS threads
;;;     (direct comparison vs Round 12 `pthread_rwlock`: 2.35M grafts/s @ t=8!).
;;;   - M2 (`H21`): `Byte-DFA x H19` single-wave 63-token compaction (`0` alloc).
;;;   - M3a: Simultaneous P-core (`QOS_USER_INTERACTIVE`) vs E-core
;;;     (`QOS_BACKGROUND`) asymmetric throughput & isolation measurement.
;;;   - H22: Live single-host 4-stage cascade dispatch (Stage 1 & Stage 2).

(import :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest
        :tao3k/kontinuum/runtime/residency/features/request-cascade/spec-memo-tree
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology
        :tao3k/kontinuum/runtime/residency/features/request-cascade/cascade)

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

;; Deterministic 30-bit masked ALU loop (zero fixnum overflow, zero alloc).
(def (%alu-work (iters : :fixnum) (seed : :fixnum)) => :fixnum
  (let lp ((i 0) (v (fxand seed #x3fffffff)))
    (if (fx>= i iters) v
        (lp (fx+ i 1)
            (fxand (fxxor (fx+ (fx* v 33) 17) (fxarithmetic-shift v -7)) #x3fffffff)))))

(def (%bench-topo)
  (let* ((t (probe-silicon-topology))
         (al (silicon-topology->alist t)))
    (for-each display
      (list "BENCH_M3A_TOPO platform=" (%al al 'platform)
            " total=" (%al al 'total-cores)
            " p=" (%al al 'p-cores)
            " e=" (%al al 'e-cores)
            " p_per_l2=" (%al al 'p-cpus-per-l2)
            " cacheline=" (%al al 'cacheline-bytes)
            " page=" (%al al 'page-bytes)
            " p_l2_mb=" (quotient (%al al 'p-l2-bytes) 1048576)
            " e_l2_mb=" (quotient (%al al 'e-l2-bytes) 1048576) "\n"))
    (force-output)))

(def (%bench-m1-seqlock-scaling)
  (let ((idx (open-spec-memo-index! cap-traces: 256 max-trace-len: 256))
        (md #x1122334455667788)
        (qm 4)
        (base-mops 0.0))
    (dynamic-wind void
      (lambda ()
        (do ((tr 0 (fx+ tr 1))) ((fx= tr 64))
          (spec-memo-record! idx md qm 1 (fx+ 100 tr) (%make-trace (fx* tr 512) 160)))
        ;; Warmup
        (let ((tl (u32vector 524 525 526 527))
              (ov (make-u32vector 63 0)))
          (do ((i 0 (fx+ i 1))) ((fx= i 1000))
            (spec-memo-graft! idx md qm tl 63 ov)))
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
                                  (cons (spawn/name (list 'm1-rd k)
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
                                                (let-values (((got _o) (spec-memo-graft! idx md qm tl 63 ov)))
                                                  (set! acc-t (fx+ acc-t got))))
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
                       (m-tok (/ (* (exact->inexact got-toks) 1e3) (exact->inexact dt-ns)))
                       (ns-op (/ (exact->inexact dt-ns) (exact->inexact tot-ops))))
                  (unless (fx= got-toks (fx* tot-ops 63))
                    (error "unexpected seqlock graft token count" got-toks))
                  (when (fx= nth 1) (set! base-mops m-ops))
                  (let ((scale (if (> base-mops 0.0) (/ m-ops base-mops) 1.0)))
                    (for-each display
                      (list "BENCH_M1_SEQLOCK threads=" nth
                            " ops=" tot-ops
                            " m_grafts_per_s=" (%fmt2 m-ops)
                            " m_tok_per_s=" (%fmt2 m-tok)
                            " ns_agg_per_op=" (%fmt2 ns-op)
                            " scale_vs_1t=" (%fmt2 scale)
                            " gc=" gc-d "\n"))
                    (force-output))))))
          '(1 2 4 6 8)))
      (lambda () (close-spec-memo-index! idx)))))

(def (%bench-m2-h21-and-h22)
  (let* ((forced (%make-trace 100 15))
         (memo   (%make-trace 500 48))
         (ow     (make-u32vector 63 0))
         (m4     (make-u64vector 4 0))
         (iters  100000)
         (gc0    (%gc-count))
         (t0     (%now-ns))
         (sum-w  0))
    (do ((i 0 (fx+ i 1))) ((fx= i iters))
      (let-values (((wl _fc _mc _fm _wv)
                    (h21-compact-draft-wave forced memo out-wave: ow meta4: m4)))
        (set! sum-w (fx+ sum-w wl))))
    (let* ((dt-ns (max 1 (- (%now-ns) t0)))
           (gc-d (- (%gc-count) gc0))
           (ns-op (/ (exact->inexact dt-ns) (exact->inexact iters))))
      (unless (fx= sum-w (fx* iters 63)) (error "bad h21 sum" sum-w))
      (for-each display
        (list "BENCH_M2_H21_COMPACT iters=" iters
              " ns_per_wave=" (%fmt2 ns-op)
              " wave_w=63 gc=" gc-d "\n"))
      (force-output)))

  ;; H22 live local cascade (Stage 1 H17 hit vs Stage 2 H19+H21 fused hit)
  (let ((f (new-single-flight-forest max-memo: 64))
        (idx (open-spec-memo-index! cap-traces: 32 max-trace-len: 160))
        (k32 (single-flight-compute-key (make-u8vector 32 #x33) 1 2 4 fact-kt: 10))
        (md #x26b00002)
        (tail (u32vector 10 11 12 13))
        (forced (u32vector 901 902 903 904))
        (om (make-u32vector 63 0))
        (ow (make-u32vector 63 0))
        (m4 (make-u64vector 4 0))
        (iters 50000))
    (dynamic-wind void
      (lambda ()
        (single-flight-run! f k32 1 10 (lambda () 42))
        (spec-memo-record! idx md 4 1 10 (%make-trace 0 120))
        (let ((gc0 (%gc-count)) (t0 (%now-ns)))
          (do ((i 0 (fx+ i 1))) ((fx= i iters))
            (cluster-cascade-dispatch-local! f idx k32 md 4 tail))
          (let ((ns1 (/ (exact->inexact (max 1 (- (%now-ns) t0))) (exact->inexact iters)))
                (g1 (- (%gc-count) gc0)))
            (let ((gc2 (%gc-count)) (t2 (%now-ns)))
              (do ((i 0 (fx+ i 1))) ((fx= i iters))
                (cluster-cascade-dispatch-local! f idx #f md 4 tail
                                                 forced-u32: forced opaque-top?: #t
                                                 out-memo: om out-wave: ow meta4: m4))
              (let ((ns2 (/ (exact->inexact (max 1 (- (%now-ns) t2))) (exact->inexact iters)))
                    (g2 (- (%gc-count) gc2)))
                (for-each display
                  (list "BENCH_H22_CASCADE_LOCAL iters=" iters
                        " s1_h17_ns=" (%fmt2 ns1) " s1_gc=" g1
                        " s2_h19_h21_ns=" (%fmt2 ns2) " s2_gc=" g2 "\n"))
                (force-output))))))
      (lambda () (close-spec-memo-index! idx)))))

(def (%bench-m3a-qos-isolation)
  ;; Simultaneous 4 hot-P-core workers + 4 bg-E-core workers doing identical ALU work.
  (let* ((iters 1500000)
         (go-b (make-atomic-fxbox 0))
         (hot-ns (make-vector 4 0))
         (bg-ns  (make-vector 4 0))
         (spawn-grp
           (lambda (hot? dst)
             (let lp ((k 0) (acc '()))
               (if (fx= k 4) acc
                   (lp (fx+ k 1)
                       (cons (spawn/name (list (if hot? 'p-hot 'e-bg) k)
                               (lambda ()
                                 (if hot? (silicon-pin-hot-p-core!) (silicon-pin-bg-e-core!))
                                 (let sp ()
                                   (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                     (thread-yield!) (sp)))
                                 (let* ((t0 (%now-ns))
                                        (r  (%alu-work iters (fx+ 7 k)))
                                        (dt (- (%now-ns) t0)))
                                   (unless hot? (silicon-pin-all-async!))
                                   (vector-set! dst k (if (fx>= r 0) dt dt)))))
                             acc))))))
         (th-h (spawn-grp #t hot-ns))
         (th-b (spawn-grp #f bg-ns)))
    (atomic-fxbox-set! go-b 1 (memory-order release))
    (for-each thread-join! th-h)
    (for-each thread-join! th-b)
    (let* ((h-max (/ (exact->inexact (apply max (vector->list hot-ns))) 1e6))
           (b-max (/ (exact->inexact (apply max (vector->list bg-ns))) 1e6))
           (ratio (/ b-max (max 0.01 h-max))))
      (for-each display
        (list "BENCH_M3A_QOS_ISOLATION iters=" iters
              " p_hot_4_ms=" (%fmt2 h-max)
              " e_bg_4_ms=" (%fmt2 b-max)
              " bg_over_hot_x=" (%fmt2 ratio) "\n"))
      (force-output))))

(def (main . _args)
  (%bench-topo)
  (%bench-m1-seqlock-scaling)
  (%bench-m2-h21-and-h22)
  (%bench-m3a-qos-isolation))
