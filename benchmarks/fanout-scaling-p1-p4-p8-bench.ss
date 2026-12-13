;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True Gambit-Multicore Multi-Core Scaling Benchmark (`-:p1` vs `-:p4` vs `-:p8`)
;;; for ADR-0040 & `REQ-ACTOR-FANOUT-CONCURRENT-COMPUTE`.
;;;
;;; Benchmarks three real production host-preparation workloads running across
;;; genuine Gambit-Multicore OS threads (`:std/sync/nursery` on `gerbil-smp-pr12`):
;;;   1. Multi-request Pure-Scheme Reference Oracle Evaluation (RMSNorm +
;;;      NeoX RoPE + SwiGLU + Softmax + MXFP4 block decode, 1024 requests).
;;;   2. Multi-request Speculative N-Gram Proposal + Scheme DAG Policy Lowering
;;;      (2048 requests x 512-token histories).
;;;   3. Multi-request 152k-Vocab Off-Heap `kont_bitset_t` Compilation &
;;;      Intersection (256 requests x 152,064 vocab via C11 FFI).
;;;
;;; Every workload verifies exact bit-for-bit checksum parity between
;;; single-worker (`W=1`) and multi-worker (`W=P`) execution!

(import :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/core-oracles)

(export main)

(def (fmt2 (x : :real)) => :number
  (/ (exact->inexact (inexact->exact (round (* 100.0 (exact->inexact x))))) 100.0))

(def (now-ms) => :number
  (* 1000.0 (time->seconds (current-time))))

(def (make-oracle-jobs (n : :fixnum) (dim : :fixnum)) => :vector
  (let ((jobs (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((x (make-vector dim 0.0))
              (w (make-vector dim 1.0))
              (g (make-vector dim 0.0))
              (u (make-vector dim 0.0))
              (b17 (make-vector 17 0)))
          (let jlp ((j 0))
            (when (fx< j dim)
              (let ((v (* 0.01 (exact->inexact (fx- (fxmodulo (fx+ (fx* i 31) (fx* j 17)) 200) 100)))))
                (vector-set! x j v)
                (vector-set! w j (+ 0.5 (* 0.005 (exact->inexact (fxmodulo (fx+ i j) 100)))))
                (vector-set! g j (* 1.3 v))
                (vector-set! u j (* -0.7 v)))
              (jlp (fx+ j 1))))
          (vector-set! b17 0 (fx+ 120 (fxmodulo i 16)))
          (let klp ((k 1))
            (when (fx< k 17)
              (vector-set! b17 k (fxand (fx+ (fx* i 13) (fx* k 29)) #xff))
              (klp (fx+ k 1))))
          (vector-set! jobs i (vector x w g u b17 (fx+ 1 (fxmodulo i 128)))))
        (lp (fx+ i 1))))
    jobs))

(def (make-propose-plan-jobs (n : :fixnum) (hist-len : :fixnum)) => :vector
  (let ((jobs (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((hist (make-vector hist-len 0)))
          (let jlp ((j 0))
            (when (fx< j hist-len)
              (vector-set! hist j (fxmodulo (fx+ (fx* j 7) (fxmodulo i 19)) 64))
              (jlp (fx+ j 1))))
          ;; Inject a repeating 4-gram suffix at `hist-len - 4` matching `pos = 32`
          (let klp ((k 0))
            (when (fx< k 4)
              (vector-set! hist (fx+ (fx- hist-len 4) k) (vector-ref hist (fx+ 32 k)))
              (klp (fx+ k 1))))
          (vector-set! jobs i
                       (vector hist
                               (fxmodulo i 3)           ;; attn-kind: 0=GQA, 1=MLA, 2=SSM
                               (fxmodulo i 2)           ;; ffn-kind: 0=Dense, 1=MoE
                               32                       ;; n-layers
                               4096                     ;; hidden-dim
                               (if (fx= (fxmodulo i 2) 0) 2 143) ;; weight-dtype
                               (if (fx= (fxmodulo i 2) 0) "metal" "cpu")
                               (fx= (fxmodulo i 3) 0)   ;; require-0ulp?
                               (fx+ 8 (fxmodulo i 16))  ;; hw-b-ridge
                               (fxmodulo i 3)           ;; regime
                               (fx+ 1 i))))             ;; epoch
        (lp (fx+ i 1))))
    jobs))

(def (make-bitset-jobs (n : :fixnum)) => :vector
  (let ((jobs (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((allows (let alp ((k 0) (acc '()))
                        (if (fx= k 256) acc
                          (alp (fx+ k 1)
                               (cons (fxmodulo (fx+ (fx* i 131) (fx* k 577)) 152064) acc)))))
              (bans (let blp ((k 0) (acc '()))
                      (if (fx= k 64) acc
                        (blp (fx+ k 1)
                             (cons (fxmodulo (fx+ (fx* i 131) (fx* k 1154)) 152064) acc))))))
          (vector-set! jobs i (cons allows bans)))
        (lp (fx+ i 1))))
    jobs))

(def (plan-checksum (pairs : :vector)) => :fixnum
  (let ((n (vector-length pairs)))
    (let lp ((i 0) (h 216613626))
      (if (fx= i n) h
        (let* ((pr (vector-ref pairs i))
               (dr (car pr))
               (pol (cdr pr))
               (d0 (if (fx> (vector-length dr) 0) (vector-ref dr 0) 0))
               (mix (fx+ (fx* (vector-length dr) 1009)
                         (fx+ (fx* d0 37)
                              (fx+ (lowered-dag-flags pol)
                                   (fx* (lowered-dag-saved-dispatches pol) 17)))))
               (h2 (fxand (fx* (fxxor h (fxand mix #x3fffffff)) 16777619) #x3fffffff)))
          (lp (fx+ i 1) h2))))))

(def (main . args)
  (let* ((workers (if (pair? args) (string->number (car args)) 1))
         (w (if (and (fixnum? workers) (fx>= workers 1)) workers 1))
         (oracle-jobs (make-oracle-jobs 1024 128))
         (plan-jobs (make-propose-plan-jobs 2048 512))
         (bitset-jobs (make-bitset-jobs 256)))
    ;; Warmup once
    (fanout-eval-oracles (make-oracle-jobs 16 64) w)

    ;; 1. Pure-Scheme Reference Oracles (CPU-intensive FP64 math + MXFP4)
    (let* ((t0 (now-ms))
           (r-orc (fanout-eval-oracles oracle-jobs w))
           (dt-orc (max 0.01 (- (now-ms) t0)))
           (ck-orc (fanout-prep-result-checksum r-orc))
           ;; 2. Speculative N-Gram Proposal + Scheme DAG Lowering
           (t1 (now-ms))
           (r-pln (fanout-propose-and-plan plan-jobs 8 2 w))
           (dt-pln (max 0.01 (- (now-ms) t1)))
           (ck-pln (plan-checksum r-pln))
           ;; 3. 152k-Vocab Off-Heap Bitset Compilation & Intersection
           (t2 (now-ms))
           (r-bit (fanout-compile-bitsets 152064 bitset-jobs w))
           (dt-bit (max 0.01 (- (now-ms) t2)))
           (ck-bit (fanout-prep-result-checksum r-bit))
           (dt-tot (+ dt-orc dt-pln dt-bit)))
      (displayln "FANOUT_SCALING_RESULT"
                 " runtime=" (fanout-prep-runtime-kind)
                 " workers=" w
                 " oracle_ms=" (fmt2 dt-orc)
                 " oracle_ck=" ck-orc
                 " plan_ms=" (fmt2 dt-pln)
                 " plan_ck=" ck-pln
                 " bitset_ms=" (fmt2 dt-bit)
                 " bitset_ck=" ck-bit
                 " total_ms=" (fmt2 dt-tot)))))
