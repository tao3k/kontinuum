;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Dynamic Chunked-WY Gated DeltaNet (GDN) Wave Compiler
;;; (`runtime/framework/gdn-chunk-wave-compiler.ss`, ADR-0094).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; Targets `Qwen4-35B-A3B`'s 30/40 Gated DeltaNet layers (`n_heads=32`,
;;; `d_k=d_v=128`, `64 KiB/head` = `2 MiB/layer`, `60 MiB/seq` across 30 layers):
;;;   1. Dynamic Chunk-Wave Planner (`compile-gdn-chunk-wave-plan`): selects
;;;      L1-resident chunking (`T <= 32`, Gram <= `8 KiB`), computes exact state
;;;      sweep reduction (`4*T -> 2`, `32x` at `T=16`), COW snapshot bytes saved
;;;      (`2 MiB/layer`), and balanced `(chain, head)` slices across Actor-Fanout.
;;;   2. Zero-Rollback Speculative Verification (`execute-gdn-wy-eval-fanout!` +
;;;      `execute-gdn-wy-commit-prefix-fanout!`): evaluates all `T` draft tokens
;;;      against immutable `S_0`, then commits ONLY the accepted prefix
;;;      `commit_len in [0, T]` in ONE write sweep (zero 60 MiB COW copy!).
;;;   3. Parallel Chunked Prefill/Multi-Token (`execute-gdn-wy-fused-fanout!`):
;;;      dispatches disjoint head slices across Chase-Lev workers (`1W == 8W`
;;;      literal `0-ULP` bit-identity).
;;; Strictly ZERO dynamic Any types, ZERO blocking thread sleeps, ZERO env overrides.

(import
 :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(export +gdn-wy-max-chunk+
        gdn-chunk-wave-plan
        make-gdn-chunk-wave-plan
        gdn-chunk-wave-plan?
        gdn-chunk-wave-plan-mode
        gdn-chunk-wave-plan-n-heads
        gdn-chunk-wave-plan-chunk-len
        gdn-chunk-wave-plan-dk
        gdn-chunk-wave-plan-dv
        gdn-chunk-wave-plan-workers
        gdn-chunk-wave-plan-sweeps-saved
        gdn-chunk-wave-plan-cow-saved-bytes
        gdn-chunk-wave-plan-gram-bytes
        compile-gdn-chunk-wave-plan/caps
        compile-gdn-chunk-wave-plan
        execute-gdn-wy-eval-fanout!
        execute-gdn-wy-commit-prefix-fanout!
        execute-gdn-wy-fused-fanout!)

(def +gdn-wy-max-chunk+ 32)

(defstruct gdn-chunk-wave-plan
  ((mode            : :symbol)   ; 'speculative-readonly-verify or 'chunked-prefill-fused
   (n-heads         : :fixnum)
   (chunk-len       : :fixnum)
   (dk              : :fixnum)
   (dv              : :fixnum)
   (workers         : :fixnum)
   (sweeps-saved    : :fixnum)
   (cow-saved-bytes : :integer)
   (gram-bytes      : :fixnum))
  final: #t)

(def (compile-gdn-chunk-wave-plan/caps (caps : substrate-caps)
                                       (n-heads : :fixnum)
                                       (chunk-len : :fixnum)
                                       (dk : :fixnum := 128)
                                       (dv : :fixnum := 128)
                                       (speculative-verify? : :boolean := #f)
                                       (desired-workers : :fixnum := 0)) => gdn-chunk-wave-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-gdn-chunk-wave-plan/caps: C substrate boundary failed validation"))
  (unless (and (fx>= n-heads 1)
               (fx>= chunk-len 1) (fx<= chunk-len +gdn-wy-max-chunk+)
               (fx>= dk 16) (fx<= dk 256) (fx= (fxand dk 15) 0)
               (fx>= dv 16) (fx<= dv 256) (fx= (fxand dv 15) 0))
    (error "compile-gdn-chunk-wave-plan/caps: invalid GDN dimensions" n-heads chunk-len dk dv))
  (let* ((hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers (fxmin n-heads
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr)))
         (mode    (if speculative-verify?
                    'speculative-readonly-verify
                    'chunked-prefill-fused))
         (sw-save (fx- (fx* 4 chunk-len) 2))
         (cow-b   (* n-heads dk dv 4))
         (gram-b  (fx* (fx* 2 chunk-len) (fx* chunk-len 4))))
    (make-gdn-chunk-wave-plan
      mode n-heads chunk-len dk dv workers sw-save cow-b gram-b)))

(def (compile-gdn-chunk-wave-plan (n-heads : :fixnum)
                                  (chunk-len : :fixnum)
                                  (dk : :fixnum := 128)
                                  (dv : :fixnum := 128)
                                  (speculative-verify? : :boolean := #f)
                                  (desired-workers : :fixnum := 0)) => gdn-chunk-wave-plan
  (compile-gdn-chunk-wave-plan/caps (active-substrate-caps)
                                    n-heads chunk-len dk dv
                                    speculative-verify? desired-workers))

;; Read-only speculative evaluation: computes all `T` outputs & deltas across
;; disjoint head slices without mutating `s-f32` (`S_0` remains bit-exact).
(def (execute-gdn-wy-eval-fanout! (plan : gdn-chunk-wave-plan)
                               (s-f32 : :f32vector)
                               (q-f32 : :f32vector)
                               (k-f32 : :f32vector)
                               (v-f32 : :f32vector)
                               (alpha-f32 : :f32vector)
                               (beta-f32 : :f32vector)
                               (delta-f32 : :f32vector)
                               (out-f32 : :f32vector)
                               (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- gdn-chunk-wave-plan)
    (let* ((nh      p.n-heads)
           (T       p.chunk-len)
           (dk      p.dk)
           (dv      p.dv)
           (workers p.workers)
           (per     (fxquotient (fx+ nh (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nh (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (simd-gdn-wy-eval-heads-range!
                    s-f32 q-f32 k-f32 v-f32 alpha-f32 beta-f32
                    nh 0 nh T dk dv delta-f32 out-f32)))
          (unless (fx= ok 1)
            (error "execute-gdn-wy-eval-fanout!: C GDN WY eval failed" nh T dk dv))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((hlo (fx* sidx per))
                     (hhi (fxmin nh (fx+ hlo per)))
                     (ok  (simd-gdn-wy-eval-heads-range!
                            s-f32 q-f32 k-f32 v-f32 alpha-f32 beta-f32
                            nh hlo hhi T dk dv delta-f32 out-f32)))
                (unless (fx= ok 1)
                  (error "execute-gdn-wy-eval-fanout!: C slice failed" hlo hhi T))))
            slices 1)
          slices)))))

;; Single-sweep prefix commit: advances `s-f32` by exactly `commit-len in [0, T]` tokens.
;; When `commit-len == 0`, returns immediately with zero writes (zero-rollback reject!).
(def (execute-gdn-wy-commit-prefix-fanout! (plan : gdn-chunk-wave-plan)
                                        (s-f32 : :f32vector)
                                        (k-f32 : :f32vector)
                                        (delta-f32 : :f32vector)
                                        (alpha-f32 : :f32vector)
                                        (commit-len : :fixnum)
                                        (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- gdn-chunk-wave-plan)
    (unless (and (fx>= commit-len 0) (fx<= commit-len p.chunk-len))
      (error "execute-gdn-wy-commit-prefix-fanout!: invalid commit-len" commit-len p.chunk-len))
    (if (fx= commit-len 0)
      0
      (let* ((nh      p.n-heads)
             (T       p.chunk-len)
             (dk      p.dk)
             (dv      p.dv)
             (workers p.workers)
             (per     (fxquotient (fx+ nh (fx- workers 1)) workers))
             (slices  (fxquotient (fx+ nh (fx- per 1)) per)))
        (if (fx= slices 1)
          (let ((ok (simd-gdn-wy-commit-heads-range!
                      s-f32 k-f32 delta-f32 alpha-f32 nh 0 nh T commit-len dk dv)))
            (unless (fx= ok 1)
              (error "execute-gdn-wy-commit-prefix-fanout!: C GDN WY commit failed" nh commit-len))
            1)
          (begin
            (dynamic-wave-execute-fanout!
              slices slab-pool
              (lambda (_wid _slab sidx)
                (let* ((hlo (fx* sidx per))
                       (hhi (fxmin nh (fx+ hlo per)))
                       (ok  (simd-gdn-wy-commit-heads-range!
                              s-f32 k-f32 delta-f32 alpha-f32 nh hlo hhi T commit-len dk dv)))
                  (unless (fx= ok 1)
                    (error "execute-gdn-wy-commit-prefix-fanout!: C slice failed" hlo hhi commit-len))))
              slices 1)
            slices))))))

;; Fused parallel chunked prefill / multi-token GDN step (eval + commit in one wave).
(def (execute-gdn-wy-fused-fanout! (plan : gdn-chunk-wave-plan)
                                (s-f32 : :f32vector)
                                (q-f32 : :f32vector)
                                (k-f32 : :f32vector)
                                (v-f32 : :f32vector)
                                (alpha-f32 : :f32vector)
                                (beta-f32 : :f32vector)
                                (delta-f32 : :f32vector)
                                (out-f32 : :f32vector)
                                (slab-pool : worker-slab-pool)
                                (commit-len : :fixnum := -1)) => :fixnum
  (using (p plan :- gdn-chunk-wave-plan)
    (let* ((nh      p.n-heads)
           (T       p.chunk-len)
           (clen    (if (fx>= commit-len 0) commit-len T))
           (dk      p.dk)
           (dv      p.dv)
           (workers p.workers)
           (per     (fxquotient (fx+ nh (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nh (fx- per 1)) per)))
      (unless (and (fx>= clen 0) (fx<= clen T))
        (error "execute-gdn-wy-fused-fanout!: invalid commit-len" clen T))
      (if (fx= slices 1)
        (let ((ok (simd-gdn-wy-fused-heads-range!
                    s-f32 q-f32 k-f32 v-f32 alpha-f32 beta-f32
                    nh 0 nh T clen dk dv delta-f32 out-f32)))
          (unless (fx= ok 1)
            (error "execute-gdn-wy-fused-fanout!: C GDN WY fused failed" nh T clen))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((hlo (fx* sidx per))
                     (hhi (fxmin nh (fx+ hlo per)))
                     (ok  (simd-gdn-wy-fused-heads-range!
                            s-f32 q-f32 k-f32 v-f32 alpha-f32 beta-f32
                            nh hlo hhi T clen dk dv delta-f32 out-f32)))
                (unless (fx= ok 1)
                  (error "execute-gdn-wy-fused-fanout!: C slice failed" hlo hhi T clen))))
            slices 1)
          slices)))))
