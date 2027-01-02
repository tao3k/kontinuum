;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Same-Process Actor-Fanout A/B Benchmark (`ADR-0089`):
;;;   Gerbil-Scheme Dynamic Concurrency Framework (Chase-Lev `ws-steal-pool` +
;;;   per-worker zero-alloc `cascade-worker-slab`) vs. Serial Global-Scratch
;;;   Baseline (`W=1`) across `R = 16, 32, 64` heterogeneous concurrent waves
;;;   (Qwen4 / Gemma-4 4K..16K history + Seqlock Memo-Tree + NEON CopySpec).

(import :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade)

(export main)

(def (now-us) => :flonum
  (fl* (exact->inexact (time->seconds (current-time))) 1000000.0))

(def (make-bench-hist (seed : :fixnum) (len : :fixnum) (period : :fixnum)) => :s32vector
  (let ((v (make-s32vector len 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i len)
        (let ((tok (if (fx> period 0)
                     (fx+ 100 (fxmodulo (fx+ seed (fxmodulo i period)) 4096))
                     (fx+ 10000 (fxmodulo (fx+ (fx* i 131) (fx* seed 977)) 131072)))))
          (s32vector-set! v i tok))
        (lp (fx+ i 1))))
    v))

(def (median-fl (xs : :list)) => :flonum
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    ;; Insertion sort tiny sample vector
    (let lp ((i 1 :- :fixnum))
      (when (fx< i n)
        (let ((key (:- (vector-ref v i) :flonum)))
          (let sh ((j (fx- i 1) :- :fixnum))
            (if (and (fx>= j 0) (> (:- (vector-ref v j) :flonum) key))
              (begin
                (vector-set! v (fx+ j 1) (vector-ref v j))
                (sh (fx- j 1)))
              (vector-set! v (fx+ j 1) key))))
        (lp (fx+ i 1))))
    (:- (vector-ref v (fxquotient n 2)) :flonum)))

(def (run-wave-case (label : :string) (R : :fixnum) (max-w : :fixnum)
                    (trials : :fixnum) (par-workers : :fixnum))
  (let* ((stride (fx+ max-w 1))
         (mdig   9912345)
         (qmode  1)
         (jobs   (make-vector R #f))
         (out1   (make-s32vector (fx* R stride) 0))
         (len1   (make-s32vector R 0))
         (outP   (make-s32vector (fx* R stride) 0))
         (lenP   (make-s32vector R 0)))
    ;; Build skewed heterogeneous wave: 25% 16K cold CopySpec, 25% 8K periodic,
    ;; 25% 4K periodic, 25% memo-hit suffix (realistic multi-actor decode wave).
    (let init ((i 0 :- :fixnum))
      (when (fx< i R)
        (let* ((kind (fxmodulo i 4))
               (hlen (cond ((fx= kind 0) 16384)
                           ((fx= kind 1) 8192)
                           ((fx= kind 2) 4096)
                           (else 2048)))
               (per  (cond ((fx= kind 0) 0)     ;; cold scan (worst-case 16K NEON scan)
                           ((fx= kind 1) 64)    ;; mid-history hit
                           ((fx= kind 2) 32)    ;; periodic hit
                           (else 16)))          ;; memo-tree hit
               (seed (if (fx= kind 3) 7 (fx+ 100 i)))
               (h    (make-bench-hist seed hlen per)))
          (vector-set! jobs i (vector (string-append "req-" (number->string i)) #f -1 42 max-w 0 h hlen)))
        (init (fx+ i 1))))
    ;; Warmup & bit-exact parity check (1W == par-workers)
    (spec-cascade-propose-wave-fanout! jobs #f #f 0 2 #f mdig qmode out1 len1 stride 1)
    (spec-cascade-propose-wave-fanout! jobs #f #f 0 2 #f mdig qmode outP lenP stride par-workers)
    (let ((tot-drafts 0))
      (let ck ((i 0 :- :fixnum))
        (when (fx< i R)
          (let ((n1 (s32vector-ref len1 i))
                (nP (s32vector-ref lenP i)))
            (unless (fx= n1 nP)
              (error "PARITY_FAIL_LEN" label i n1 nP))
            (set! tot-drafts (fx+ tot-drafts nP))
            (let ((base (fx* i stride)))
              (let c2 ((k 0 :- :fixnum))
                (when (fx< k n1)
                  (unless (fx= (s32vector-ref out1 (fx+ base k))
                               (s32vector-ref outP (fx+ base k)))
                    (error "PARITY_FAIL_TOK" label i k))
                  (c2 (fx+ k 1))))))
          (ck (fx+ i 1))))
      ;; Timed A/B trials (10 waves per trial to amortize clock granularity)
      (let ((t1s '()) (tPs '()))
        (let lp ((t 0 :- :fixnum))
          (when (fx< t trials)
            (let ((a0 (now-us)))
              (let rep ((k 0 :- :fixnum))
                (when (fx< k 10)
                  (spec-cascade-propose-wave-fanout! jobs #f #f 0 2 #f mdig qmode out1 len1 stride 1)
                  (rep (fx+ k 1))))
              (set! t1s (cons (/ (- (now-us) a0) 10.0) t1s)))
            (let ((b0 (now-us)))
              (let rep ((k 0 :- :fixnum))
                (when (fx< k 10)
                  (spec-cascade-propose-wave-fanout! jobs #f #f 0 2 #f mdig qmode outP lenP stride par-workers)
                  (rep (fx+ k 1))))
              (set! tPs (cons (/ (- (now-us) b0) 10.0) tPs)))
            (lp (fx+ t 1))))
        (let* ((m1 (median-fl t1s))
               (mP (median-fl tPs))
               (sp (/ m1 mP)))
          (displayln "FANOUT_CASCADE " label
                     "  R=" R " maxW=" max-w " W=" par-workers
                     "  serial_1W=" (/ (round (* m1 10.0)) 10.0) " us"
                     "  fanout_" par-workers "W=" (/ (round (* mP 10.0)) 10.0) " us"
                     "  speedup=" (/ (round (* sp 100.0)) 100.0) "x"
                     "  drafts=" tot-drafts "  EXACT_1W_EQ_NW_OK"))))))

(def (main . _args)
  (let ((caps (query-substrate-caps)))
    (unless (substrate-framework-boundary-admissible?)
      (error "SUBSTRATE_BOUNDARY_FAIL"))
    (reset-spec-memo-index!)
    (let ((seed-hist (make-bench-hist 7 32 16)))
      (spec-cascade-record-committed! 9912345 1 seed-hist 32))
    (let ((w (substrate-caps-pool-threads caps)))
      (displayln "SUBSTRATE_CAPS_VERIFIED pool_threads=" w
                 " policy_bits=" (substrate-caps-policy-bits caps)
                 " k_tile=" (substrate-caps-k-tile-blks caps)
                 " r_panel=" (substrate-caps-r-panel-rows caps)
                 " gdn_col=" (substrate-caps-deltanet-col-tile caps))
      (run-wave-case "Skewed_16R_W32" 16 32 11 w)
      (run-wave-case "Skewed_64R_W64" 64 64  9 w)
      ;; Heavy skewed multi-actor dynamic Scheme pipeline wave (models Byte-DFA
      ;; token-mask evaluation + long-context 64K history + Ascent stage work)
      (let* ((R 32)
             (spool (create-worker-slab-pool w))
             (out1  (make-s32vector R 0))
             (outP  (make-s32vector R 0))
             (work-fn
              (lambda (dst)
                (lambda (_wid slab idx)
                  ;; Heavy skew: every 4th request does 8x deeper dynamic analysis
                  ;; (~0.8 ms heavy vs ~0.1 ms light in compiled AOT, modeling Byte-DFA + Ascent)
                  (let* ((iters (if (fx= (fxmodulo idx 4) 0) 32000 4000))
                         (buf   (cascade-worker-slab-vhist-s32 slab))
                         (acc   (fx+ idx 1)))
                    (let lp ((k 0 :- :fixnum) (a acc :- :fixnum))
                      (if (fx>= k iters)
                        (s32vector-set! dst idx a)
                        (let ((slot (fxand k 511)))
                          (s32vector-set! buf slot (fxand (fx+ a k) #xFFFF))
                          (lp (fx+ k 1)
                              (fxand (fx+ (fx* a 33) (s32vector-ref buf slot)) #xFFFFFF))))))))))
        (dynamic-wave-execute-fanout! R spool (work-fn out1) 1 1)
        (dynamic-wave-execute-fanout! R spool (work-fn outP) w 1)
        (let ck ((i 0 :- :fixnum))
          (when (fx< i R)
            (unless (fx= (s32vector-ref out1 i) (s32vector-ref outP i))
              (error "PARITY_FAIL_DYNAMIC_STAGE" i))
            (ck (fx+ i 1))))
        (let ((t1s '()) (tPs '()))
          (let lp ((t 0 :- :fixnum))
            (when (fx< t 11)
              (let ((a0 (now-us)))
                (dynamic-wave-execute-fanout! R spool (work-fn out1) 1 1)
                (set! t1s (cons (- (now-us) a0) t1s)))
              (let ((b0 (now-us)))
                (dynamic-wave-execute-fanout! R spool (work-fn outP) w 1)
                (set! tPs (cons (- (now-us) b0) tPs)))
              (lp (fx+ t 1))))
          (let* ((m1 (median-fl t1s))
                 (mP (median-fl tPs))
                 (sp (/ m1 mP)))
            (displayln "FANOUT_DYNAMIC_PIPELINE Skewed_32R_8xImbalance  W=" w
                       "  serial_1W=" (/ (round (* m1 10.0)) 10.0) " us"
                       "  fanout_" w "W=" (/ (round (* mP 10.0)) 10.0) " us"
                       "  speedup=" (/ (round (* sp 100.0)) 100.0) "x  EXACT_1W_EQ_NW_OK"))))
      (displayln "ALL_ADR0089_BENCH_AND_PARITY_OK"))))
