;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0045 M16 True Gambit-Multicore Prefix-Block FNV-64 Merkle Hashing ABBA
;;; Benchmark (`benchmarks/fanout-prefix-hash-bench.ss`):
;;; Compares serial `w=1` vs persistent zero-alloc `w=4` Gambit-Multicore worker pool
;;; hashing `R=64` concurrent 4,096-token prompts (`16,384` KV blocks /
;;; `262,144` tokens per wave, `tpb=16`, 9 trials x 40 waves) with 100%
;;; bit-exact `u64vector` checksum parity.

(import :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool)
(export main)

(def (now-ms) => :number
  (* 1000.0 (time->seconds (current-time))))

(def (build-prompt-jobs (n-reqs : :fixnum) (n-toks : :fixnum)) => :vector
  (let ((jobs (make-vector n-reqs #f)))
    (let lp ((r 0))
      (when (fx< r n-reqs)
        (let ((toks (make-s32vector n-toks 0)))
          (let jlp ((j 0))
            (when (fx< j n-toks)
              (s32vector-set! toks j (fx+ (fx* r 1009) (fx* j 37) 13))
              (jlp (fx+ j 1))))
          (vector-set! jobs r (vector toks n-toks (+ 1000003 (* r 7919)))))
        (lp (fx+ r 1))))
    jobs))

(def (checksum-u64 (hv : :u64vector) (counts : :s32vector) (stride : :fixnum)) => :integer
  (let ((n (s32vector-length counts)))
    (let lp ((i 0) (acc 0))
      (if (fx= i n)
        acc
        (let* ((nb (s32vector-ref counts i))
               (base (fx* i stride))
               (acc2 (let blp ((b 0) (a acc))
                       (if (fx= b nb)
                         a
                         (blp (fx+ b 1)
                              (bitwise-xor a (u64vector-ref hv (fx+ base b))))))))
          (lp (fx+ i 1) acc2))))))

(def (run-bench (pool : fanout-worker-pool) (jobs : :vector) (tpb : :fixnum)
                (stride : :fixnum) (waves : :fixnum))
  (let* ((n (vector-length jobs))
         (hv (make-u64vector (fx* n stride) 0))
         (cv (make-s32vector n 0))
         (t0 (now-ms)))
    (let lp ((k 0))
      (when (fx< k waves)
        (fanout-pool-hash-prefix-blocks! pool jobs tpb hv cv stride)
        (lp (fx+ k 1))))
    (let ((dt (- (now-ms) t0)))
      (values dt (checksum-u64 hv cv stride)))))

(def (sort-nums (xs : :list)) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (let ((v (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (cond
               ((null? ys) (list v))
               ((<= v (car ys)) (cons v ys))
               (else (cons (car ys) (ins (cdr ys)))))))))))

(def (main . _args)
  (let* ((n-reqs 64)
         (n-toks 4096)
         (tpb 16)
         (stride (fxquotient n-toks tpb))
         (waves 40)
         (trials 9)
         (jobs (build-prompt-jobs n-reqs n-toks))
         (p1 (create-actor-worker-pool 1 16))
         (p4 (create-actor-worker-pool 4 16))
         (t1 '())
         (t4 '())
         (ck-ref #f)
         (exact? #t))
    ;; Warmup
    (let-values (((_ms1 c1) (run-bench p1 jobs tpb stride 4)))
      (set! ck-ref c1))
    (run-bench p4 jobs tpb stride 4)
    ;; Interleaved ABBA trials
    (let lp ((k 0))
      (when (fx< k trials)
        (if (fx= (fxand k 1) 0)
          (begin
            (let-values (((ms1 c1) (run-bench p1 jobs tpb stride waves)))
              (set! t1 (cons ms1 t1))
              (unless (= c1 ck-ref) (set! exact? #f)))
            (let-values (((ms4 c4) (run-bench p4 jobs tpb stride waves)))
              (set! t4 (cons ms4 t4))
              (unless (= c4 ck-ref) (set! exact? #f))))
          (begin
            (let-values (((ms4 c4) (run-bench p4 jobs tpb stride waves)))
              (set! t4 (cons ms4 t4))
              (unless (= c4 ck-ref) (set! exact? #f)))
            (let-values (((ms1 c1) (run-bench p1 jobs tpb stride waves)))
              (set! t1 (cons ms1 t1))
              (unless (= c1 ck-ref) (set! exact? #f)))))
        (lp (fx+ k 1))))
    (actor-worker-pool-close! p1)
    (actor-worker-pool-close! p4)
    (let* ((s1 (sort-nums t1))
           (s4 (sort-nums t4))
           (med1 (list-ref s1 (fxquotient trials 2)))
           (med4 (list-ref s4 (fxquotient trials 2)))
           (best1 (car s1))
           (best4 (car s4))
           (max1 (list-ref s1 (fx- trials 1)))
           (max4 (list-ref s4 (fx- trials 1))))
      (displayln "FANOUT_PREFIX_HASH_ABBA reqs=" n-reqs " toks=" n-toks " tpb=" tpb " waves=" waves
                 " | serial_w1_best_ms=" best1 " med_ms=" med1 " max_ms=" max1
                 " | pool_w4_best_ms=" best4 " med_ms=" med4 " max_ms=" max4
                 " | speedup_med=" (/ med1 med4)
                 " | ck=" ck-ref " bit_exact=" exact?)
      (unless exact? (exit 1)))))
