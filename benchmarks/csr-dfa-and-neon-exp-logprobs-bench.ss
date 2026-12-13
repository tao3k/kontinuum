;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Round 19 AOT M2 Pro Benchmark (`M15a` + `M15b` + `M15c`):
;;;   1. `M15b`: Pass-2 NEON FP64 Cody-Waite `vexpq_f64` + `-52.0` Tail Block-Skip
;;;      on `Qwen4-35B-A3B` (`V=151,665`) and `Gemma-4-26B/31B` (`V=262,144`)
;;;      `R=16` `logprobs=true` (`top_n=0`) waves — both dense uniform & peaked LLM logits!
;;;   2. `M15a + M15c`: First-Byte CSR + Wait-Free 16KiB SPSC Cold Byte-DFA
;;;      multi-state compilation (`64` JSON-like states, `w=1/4/8`).

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/csrc/ffi-verify
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging)

(export main)

(def (now-us) (* (time->seconds (current-time)) 1e6))
(def (gc-count) (inexact->exact (floor (f64vector-ref (##process-statistics) 6))))
(def (fmt1 x) (number->string (/ (round (* x 10.0)) 10.0)))
(def (fmt2 x) (number->string (/ (round (* x 100.0)) 100.0)))

(def (fill-row! v V seed peaked?)
  (let lp ((i 0) (st seed))
    (when (fx< i V)
      (let* ((nxt (bitwise-and (+ (* st 1103515245) 12345) #x7fffffff))
             (u (/ (exact->inexact (bitwise-and nxt #xffff)) 65535.0))
             (x (if peaked?
                  (if (fx< (bitwise-and nxt #xfff) 4) (+ 16.0 (* u 8.0)) (- (* u 10.0) 40.0))
                  (- (* u 14.0) 7.0))))
        (f32vector-set! v i x)
        (lp (fx+ i 1) nxt)))))

(def (bench-pass2-logprobs label V peaked?)
  (let* ((R 16) (H 256) (B 16) (iters 40) (trials 5)
         (jobs-lp   (make-vector R #f))
         (jobs-nolp (make-vector R #f)))
    (let lp ((r 0))
      (when (fx< r R)
        (let ((rv (make-f32vector V 0.0))
              (rbids (make-s32vector B 0))
              (rbvals (make-f64vector B 0.0))
              (hlist '()))
          (fill-row! rv V (+ 9000 (* r 137) V) peaked?)
          (let fh ((k 0))
            (when (fx< k H)
              (set! hlist (cons (modulo (fx+ (fx* r 37) (fx* k 593)) V) hlist))
              (fh (fx+ k 1))))
          (let fb ((k 0))
            (when (fx< k B)
              (s32vector-set! rbids k (modulo (fx+ (fx* r 19) (fx* k 977)) V))
              (f64vector-set! rbvals k (if (fx= (fxand k 1) 0) 0.5 -0.5))
              (fb (fx+ k 1))))
          (vector-set! jobs-lp r   (vector rv #f hlist #t 0.85 0.92 0.05 40 1.18 0.30 0.20 (+ 42 r) (+ 5 r)  0 rbids rbvals B))
          (vector-set! jobs-nolp r (vector rv #f hlist #t 0.85 0.92 0.05 40 1.18 0.30 0.20 (+ 42 r) (+ 5 r) -1 rbids rbvals B)))
        (lp (fx+ r 1))))
    (let ((o1 (make-s32vector R -1)) (o2 (make-s32vector R -1))
          (c1 (make-f64vector R 0.0)) (c2 (make-f64vector R 0.0))
          (t1 (make-s32vector R 0)) (t2 (make-s32vector R 0))
          (i1 (make-s32vector (fx* R 20) 0)) (l1 (make-f64vector (fx* R 20) 0.0)))
      (fanout-sample-logits-f32! V jobs-lp o1 c1 t1 i1 l1 2 8)
      (fanout-sample-logits-f32! V jobs-nolp o2 c2 t2 i1 l1 2 8)
      (displayln "=== " label " (V=" V " R=" R " peaked=" peaked? " exact=" (equal? o1 o2) " lp0=" (fmt2 (f64vector-ref c1 0)) ") ===")
      (let tr ((t 1))
        (when (fx<= t trials)
          (##gc)
          (let* ((g0 (gc-count))
                 (t0 (now-us))
                 (_ (let lp ((i 0))
                      (when (fx< i iters)
                        (fanout-sample-logits-f32! V jobs-lp o1 c1 t1 i1 l1 2 8)
                        (lp (fx+ i 1)))))
                 (t1 (now-us))
                 (g1 (gc-count))
                 (_ (let lp ((i 0))
                      (when (fx< i iters)
                        (fanout-sample-logits-f32! V jobs-nolp o2 c2 t2 i1 l1 2 8)
                        (lp (fx+ i 1)))))
                 (t2 (now-us))
                 (g2 (gc-count))
                 (us-lp (/ (- t1 t0) iters))
                 (us-nolp (/ (- t2 t1) iters))
                 (mb (/ (* R V 4.0) 1e6)))
            (displayln "  trial " t
                       ": M15b_logprobs_top0=" (fmt1 us-lp) "us (" (fmt2 (/ (* mb 1000.0) us-lp)) " GB/s, gc=" (fx- g1 g0) ")"
                       " | M14b_nolp_top-1=" (fmt1 us-nolp) "us (ratio=" (fmt2 (/ us-lp us-nolp)) "x, gc=" (fx- g2 g1) ")"))
          (tr (fx+ t 1)))))))

(def (make-bench-dfa N)
  (let ((dfa (emmu-dfa-create N 0)))
    (let lp ((s 0))
      (when (fx< s N)
        (let ((nxt (modulo (fx+ s 1) N)))
          (cond
           ((fx= (modulo s 4) 0) (byte-dfa-set-trans! dfa s (char->integer #\") nxt))
           ((fx= (modulo s 4) 1) (byte-dfa-set-trans-range! dfa s (char->integer #\0) (char->integer #\9) nxt))
           ((fx= (modulo s 4) 2) (byte-dfa-set-trans-range! dfa s (char->integer #\a) (char->integer #\z) nxt))
           (else (byte-dfa-set-trans-range! dfa s 32 126 nxt) (byte-dfa-set-accept! dfa s 1))))
        (lp (fx+ s 1))))
    dfa))

(def (bench-fanout-dfa-compile)
  (let* ((tok (c-kont-tok-create-synthetic-bpe))
         (V   (c-kont-tok-vocab-size tok))
         (N   64)
         (states (make-s32vector N 0))
         (p1 (make-u32vector N 0))
         (p8 (make-u32vector N 0)))
    (let lp ((i 0))
      (when (fx< i N) (s32vector-set! states i i) (lp (fx+ i 1))))
    ;; Warm M15a CSR once on `tok`
    (let ((dw (make-bench-dfa 4)))
      (emmu-dfa-get-state-mask dw tok V 0)
      (emmu-dfa-destroy! dw))
    (displayln "=== M15a+M15c Cold 64-State JSON Byte-DFA Compile (V=" V " N=" N ") ===")
    (let tr ((t 1))
      (when (fx<= t 5)
        (##gc)
        (let* ((d1 (make-bench-dfa N))
               (d8 (make-bench-dfa N))
               (g0 (gc-count))
               (t0 (now-us))
               (_ (fanout-compile-dfa-states! d1 tok V states N p1 active-w: 1))
               (t1 (now-us))
               (g1 (gc-count))
               (_ (fanout-compile-dfa-states! d8 tok V states N p8 active-w: 8))
               (t2 (now-us))
               (g2 (gc-count)))
          (displayln "  trial " t
                     ": M15c_w1=" (fmt1 (- t1 t0)) "us (gc=" (fx- g1 g0) ")"
                     " | M15c_w8=" (fmt1 (- t2 t1)) "us (" (fmt2 (/ (- t1 t0) (- t2 t1))) "x, exact=" (equal? p1 p8) ", gc=" (fx- g2 g1) ")")
          (emmu-dfa-destroy! d1)
          (emmu-dfa-destroy! d8))
        (tr (fx+ t 1))))
    (c-kont-tok-destroy tok)))

(def (main . _args)
  (bench-pass2-logprobs "Qwen4-35B-A3B Dense Logprobs (M15b NEON FP64 exp)" 151665 #f)
  (bench-pass2-logprobs "Qwen4-35B-A3B Peaked Logprobs (M15b Tail Skip + NEON)" 151665 #t)
  (bench-pass2-logprobs "Gemma-4-26B/31B Dense Logprobs (M15b NEON FP64 exp)" 262144 #f)
  (bench-pass2-logprobs "Gemma-4-26B/31B Peaked Logprobs (M15b Tail Skip + NEON)" 262144 #t)
  (bench-fanout-dfa-compile)
  (shutdown-default-actor-pool!)
  (displayln "BENCH_R19_M15_DONE"))
