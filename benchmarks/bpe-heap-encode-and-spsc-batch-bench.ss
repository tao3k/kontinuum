;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Round 20 (`M16b`) Wait-Free 16 KiB SPSC Parallel Batch BPE Tokenization
;;; vs Gambit-SMP Persistent-Pool (`smp-parallel-tokenize-u8-batch!`) Benchmark
;;; (`benchmarks/bpe-heap-encode-and-spsc-batch-bench.ss`).

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/smp-plane/smp-prep)

(export main)

(def (%repeat-str s n)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n) (apply string-append acc)
      (lp (fx+ i 1) (cons s acc)))))

(def (%now-us)
  (* (fl/ (real-time) 1.0) 1000000.0))

(def (%fmt1 x)
  (let ((n (inexact->exact (round (* x 10.0)))))
    (string-append (number->string (quotient n 10)) "." (number->string (abs (remainder n 10))))))

(def (%make-batch kind n)
  (let* ((unit (cond
                 ((eq? kind 'english-4k)
                  (%repeat-str "The quick brown fox jumps over the lazy dog in distributed actor inference systems. " 48))
                 ((eq? kind 'cjk-2k)
                  (%repeat-str "单机多核零拷贝推理引擎并发优化词表编码微秒调度" 30))
                 (else
                  (%repeat-str "def decode_step(logits_f32, hist_ids, temp=0.7): return sample_neon(logits_f32) " 45))))
         (bv (string->utf8 unit))
         (bl (u8vector-length bv))
         (buf (make-u8vector (fx* n bl) 0))
         (offs (make-u32vector n 0))
         (lens (make-u32vector n bl))
         (spans (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((off (fx* i bl)))
          (subu8vector-move! bv 0 bl buf off)
          (u32vector-set! offs i off)
          (vector-set! spans i (cons off bl)))
        (lp (fx+ i 1))))
    (values buf offs lens spans bl)))

(def (%median xs)
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (let lp1 ((i 0))
      (when (fx< i n)
        (let lp2 ((j (fx+ i 1)))
          (when (fx< j n)
            (when (> (vector-ref v i) (vector-ref v j))
              (let ((tmp (vector-ref v i)))
                (vector-set! v i (vector-ref v j))
                (vector-set! v j tmp)))
            (lp2 (fx+ j 1))))
        (lp1 (fx+ i 1))))
    (vector-ref v (quotient n 2))))

(def (%run-case tok kind n reps)
  (let-values (((buf offs lens spans bl) (%make-batch kind n)))
    (let* ((stride 8192)
           (ref-ids (make-s32vector (fx* n stride) 0))
           (ref-lens (make-s32vector n 0))
           (s1-ids (make-s32vector (fx* n stride) 0))
           (s1-lens (make-s32vector n 0))
           (s4-ids (make-s32vector (fx* n stride) 0))
           (s4-lens (make-s32vector n 0))
           (s8-ids (make-s32vector (fx* n stride) 0))
           (s8-lens (make-s32vector n 0)))
      ;; Warmup
      (smp-parallel-tokenize-u8-batch! tok buf spans ref-ids ref-lens stride 8)
      (smp-spsc-tokenize-u8-batch! tok buf offs lens n stride s1-ids s1-lens active-w: 1)
      (smp-spsc-tokenize-u8-batch! tok buf offs lens n stride s4-ids s4-lens active-w: 4)
      (smp-spsc-tokenize-u8-batch! tok buf offs lens n stride s8-ids s8-lens active-w: 8)
      (let* ((exact? (and (equal? ref-lens s1-lens) (equal? ref-lens s4-lens) (equal? ref-lens s8-lens)
                          (equal? ref-ids s1-ids) (equal? ref-ids s4-ids) (equal? ref-ids s8-ids)))
             (bench
              (lambda (fn)
                (let lp ((t 0) (acc '()) (gc-sum 0))
                  (if (fx>= t 5)
                    (values (%median acc) (apply min acc) gc-sum)
                    (let* ((st0 (##process-statistics))
                           (gc0 (inexact->exact (f64vector-ref st0 6)))
                           (t0 (%now-us)))
                      (let rl ((r 0))
                        (when (fx< r reps) (fn) (rl (fx+ r 1))))
                      (let* ((dt (/ (- (%now-us) t0) (exact->inexact reps)))
                             (st1 (##process-statistics))
                             (gc1 (inexact->exact (f64vector-ref st1 6))))
                        (lp (fx+ t 1) (cons dt acc) (fx+ gc-sum (fx- gc1 gc0))))))))))
        (let-values (((med-p8 min-p8 gc-p8)
                      (bench (lambda () (smp-parallel-tokenize-u8-batch! tok buf spans ref-ids ref-lens stride 8))))
                     ((med-s1 min-s1 gc-s1)
                      (bench (lambda () (smp-spsc-tokenize-u8-batch! tok buf offs lens n stride s1-ids s1-lens active-w: 1))))
                     ((med-s4 min-s4 gc-s4)
                      (bench (lambda () (smp-spsc-tokenize-u8-batch! tok buf offs lens n stride s4-ids s4-lens active-w: 4))))
                     ((med-s8 min-s8 gc-s8)
                      (bench (lambda () (smp-spsc-tokenize-u8-batch! tok buf offs lens n stride s8-ids s8-lens active-w: 8)))))
          (let ((tot-kb (/ (exact->inexact (* n bl)) 1024.0)))
            (displayln "CASE=" kind " R=" n " bytes/req=" bl " total_KiB=" (%fmt1 tot-kb)
                       " exact=" exact?
                       " | smp_pool_w8=" (%fmt1 med-p8) "/" (%fmt1 min-p8) "us(gc=" gc-p8 ")"
                       " | spsc_w1=" (%fmt1 med-s1) "/" (%fmt1 min-s1) "us(gc=" gc-s1 ")"
                       " | spsc_w4=" (%fmt1 med-s4) "/" (%fmt1 min-s4) "us(gc=" gc-s4 ")"
                       " | spsc_w8=" (%fmt1 med-s8) "/" (%fmt1 min-s8) "us(gc=" gc-s8 ")"
                       " | w8_vs_w1=" (%fmt1 (/ med-s1 med-s8)) "x"
                       " | spsc_vs_pool=" (%fmt1 (/ med-p8 med-s8)) "x")))))))

(def (main)
  (let ((tok (c-kont-tok-create-synthetic-bpe)))
    (%run-case tok 'english-4k 16 20)
    (%run-case tok 'code-4k 16 20)
    (%run-case tok 'cjk-2k 16 20)
    (c-kont-tok-destroy tok)
    (shutdown-default-spsc-pool!)))
