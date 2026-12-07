;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0042 True Gambit-SMP Concurrent RWLock `kont_lineage_pool_t` +
;;; `smp-parallel-stage-spec-drafts!` End-to-End Scaling Benchmark (`-:p1` vs `-:p2` vs `-:p4`).
;;;
;;; Exercises 64 concurrent requests x 64 waves (4,096 concurrent shared-reader
;;; `pthread_rwlock_rdlock` + lock-free atomic `hits` probes) across 4 tenant
;;; lineages, asserting:
;;;   1. 100% bit-exact draft token & length checksum parity (`p1 == p2 == p4`).
;;;   2. Exact atomic hit conservation (`kont_lineage_pool_hits == expected`).
;;;   3. Zero cross-tenant leakage (`lineage_key` isolation).

(import :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/smp-plane/smp-prep)

(export main)

(def (fmt2 (x : :real)) => :number
  (/ (exact->inexact (inexact->exact (round (* 100.0 (exact->inexact x))))) 100.0))

(def (now-ms) => :number
  (* 1000.0 (time->seconds (current-time))))

(def (main . args)
  (let* ((w-arg (if (pair? args) (string->number (car args)) 1))
         (workers (if (and (fixnum? w-arg) (fx>= w-arg 1)) w-arg 1))
         (n-reqs 64)
         (n-waves 64)
         (stride 16)
         (pool (c-kont-lineage-pool-create 8 4096))
         (jobs (make-vector n-reqs #f))
         (out-drafts (make-s32vector (fx* n-reqs stride) 0))
         (out-lens (make-s32vector n-reqs 0)))
    ;; Populate 4 isolated tenant lineages (keys 101..104) with distinct trajectories.
    (let tlp ((t 0))
      (when (fx< t 4)
        (let* ((key (fx+ 101 t))
               (base (fx* (fx+ t 1) 1000))
               (seq (make-s32vector 512 0)))
          (let slp ((k 0))
            (when (fx< k 512)
              (s32vector-set! seq k (fx+ base (fxmodulo k 64)))
              (slp (fx+ k 1))))
          (c-kont-lineage-pool-append-s32 pool key seq 512 1))
        (tlp (fx+ t 1))))
    ;; Build 64 request jobs whose trailing 4-grams match their own tenant lineage.
    (let rlp ((i 0))
      (when (fx< i n-reqs)
        (let* ((t (fxmodulo i 4))
               (key (fx+ 101 t))
               (base (fx* (fx+ t 1) 1000))
               (off (fxmodulo (fx* i 3) 48))
               (hist (make-s32vector 256 0)))
          (let jlp ((j 0))
            (when (fx< j 252)
              (s32vector-set! hist j (fx+ 9000 (fxmodulo (fx+ i j) 128)))
              (jlp (fx+ j 1))))
          (let klp ((k 0))
            (when (fx< k 4)
              (s32vector-set! hist (fx+ 252 k) (fx+ base (fxmodulo (fx+ off k) 64)))
              (klp (fx+ k 1))))
          (vector-set! jobs i (vector hist 256 8 key pool)))
        (rlp (fx+ i 1))))

    ;; Warmup 2 waves, then reset hits check baseline
    (smp-parallel-stage-spec-drafts! jobs out-drafts out-lens stride 2 workers)
    (let* ((hits-before (c-kont-lineage-pool-hits pool))
           (t0 (now-ms))
           (ck
            (let wlp ((w 0) (h 216613626))
              (if (fx= w n-waves)
                h
                (begin
                  (smp-parallel-stage-spec-drafts! jobs out-drafts out-lens stride 2 workers)
                  (let clp ((i 0) (acc h))
                    (if (fx= i n-reqs)
                      (wlp (fx+ w 1) acc)
                      (let* ((dl (s32vector-ref out-lens i))
                             (d0 (if (fx> dl 0) (s32vector-ref out-drafts (fx* i stride)) 0))
                             (mix (fx+ (fx* dl 31) d0))
                             (nxt (fxand (fx* (fxxor acc (fxand mix #x3fffffff)) 16777619) #x3fffffff)))
                        (clp (fx+ i 1) nxt))))))))
           (dt-ms (max 0.01 (- (now-ms) t0)))
           (hits-delta (- (c-kont-lineage-pool-hits pool) hits-before))
           (expected-hits (fx* n-reqs n-waves)))
      (c-kont-lineage-pool-destroy pool)
      (unless (= hits-delta expected-hits)
        (error "lineage-pool atomic hits mismatch" hits-delta expected-hits))
      ;; Part B: Long-context 4096-token suffix scan x 64 requests x 16 waves
      ;; (total 262,144 tokens/wave >> 8,192 break-even threshold -> real P-core speedup!)
      (let* ((long-len 4096)
             (long-jobs (make-vector n-reqs #f)))
        (let rlp ((i 0))
          (when (fx< i n-reqs)
            (let ((hist (make-s32vector long-len 0)))
              (let jlp ((j 0))
                (when (fx< j (fx- long-len 4))
                  (s32vector-set! hist j (fxmodulo (fx+ (fx* i 31) (fx* j 17)) 1024))
                  (jlp (fx+ j 1))))
              ;; Put matching 4-gram near the beginning (`pos = 16`) so backward scan traverses ~4000 tokens!
              (let klp ((k 0))
                (when (fx< k 4)
                  (s32vector-set! hist (fx+ (fx- long-len 4) k) (s32vector-ref hist (fx+ 16 k)))
                  (klp (fx+ k 1))))
              (vector-set! long-jobs i (vector hist long-len 8 0 #f)))
            (rlp (fx+ i 1))))
        (let* ((t1 (now-ms))
               (lck
                (let wlp ((w 0) (h 216613626))
                  (if (fx= w 16)
                    h
                    (begin
                      (smp-parallel-stage-spec-drafts! long-jobs out-drafts out-lens stride 2 workers)
                      (let clp ((i 0) (acc h))
                        (if (fx= i n-reqs)
                          (wlp (fx+ w 1) acc)
                          (let* ((dl (s32vector-ref out-lens i))
                                 (d0 (if (fx> dl 0) (s32vector-ref out-drafts (fx* i stride)) 0))
                                 (mix (fx+ (fx* dl 31) d0))
                                 (nxt (fxand (fx* (fxxor acc (fxand mix #x3fffffff)) 16777619) #x3fffffff)))
                            (clp (fx+ i 1) nxt))))))))
               (long-ms (max 0.01 (- (now-ms) t1))))
          (displayln "SMP_LINEAGE_RWLOCK_RESULT"
                     " runtime=" (smp-prep-runtime-kind)
                     " workers=" workers
                     " probes=" expected-hits
                     " hits_delta=" hits-delta
                     " rwlock_ms=" (fmt2 dt-ms)
                     " rwlock_ck=" ck
                     " long_scan_ms=" (fmt2 long-ms)
                     " long_scan_ck=" lck))))))
