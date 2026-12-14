;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Dynamic Grammar/Speculative Vocab-Wave & Fused-Norm Compiler
;;; (`runtime/framework/vocab-wave-compiler.ss`, ADR-0093).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; Eliminates the two largest non-MoE memory walls for `Qwen4-35B-A3B`
;;; (`V=151,665`, `H=2048`) and `Gemma-4-26B/31B` (`V=262,144`, `H=3840/5376`):
;;;   1. Fused `RMSNorm -> Q8_0` (`execute-rmsnorm-to-q8-fanout!`): eliminates the
;;;      intermediate `[B, H]` FP32 write+read round-trip on every norm boundary.
;;;   2. Dynamic Vocab-Wave Compiler (`compile-vocab-wave-plan`):
;;;      - `'sparse-candidate`: evaluates ONLY the `|C|` active grammar/speculative
;;;        candidate rows via indexed-row `Q6_K` `I8MM` (`37x-1,024x` speedup).
;;;      - `'streaming-full-topk`: streams disjoint vocab shards into tiny
;;;        `[B, K_top]` shard summaries (ZERO `[B, V]` logits DRAM write-back),
;;;        deferring strictly monotone softcap (`Gemma-4` `30.0`) to the `K_top`
;;;        epilogue, then performs deterministic canonical tie-breaking merge
;;;        in Gerbil-Scheme (`1W == 8W` exact `0-ULP` bit-identity).
;;; Strictly ZERO dynamic Any types, ZERO blocking thread sleeps, ZERO env overrides.

(import
 :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler)

(export +vocab-topk-max+
        vocab-wave-plan
        make-vocab-wave-plan
        vocab-wave-plan?
        vocab-wave-plan-strategy
        vocab-wave-plan-c-mode
        vocab-wave-plan-batch
        vocab-wave-plan-vocab-size
        vocab-wave-plan-hidden-dim
        vocab-wave-plan-k-top
        vocab-wave-plan-cand-count
        vocab-wave-plan-softcap
        vocab-wave-plan-workers
        vocab-wave-plan-dram-saved-bytes
        vocab-wave-plan-norm-saved-bytes
        vocab-topk-better?
        compile-vocab-wave-plan/caps
        compile-vocab-wave-plan
        execute-rmsnorm-to-q8-fanout!
        merge-vocab-topk-shards!
        execute-vocab-stream-topk-fanout!
        execute-vocab-sparse-rows-fanout!)

(def +vocab-topk-max+ 64)

(defstruct vocab-wave-plan
  ((strategy         : :symbol)   ; 'sparse-candidate or 'streaming-full-topk
   (c-mode           : :fixnum)   ; 0=scalar, 1=sdot, 2=smmla
   (batch            : :fixnum)
   (vocab-size       : :fixnum)
   (hidden-dim       : :fixnum)
   (k-top            : :fixnum)
   (cand-count       : :fixnum)
   (softcap          : :flonum)
   (workers          : :fixnum)
   (dram-saved-bytes : :integer)
   (norm-saved-bytes : :integer))
  final: #t)

;; Canonical strict preference order matching Lean 4 `topkBetter` & C `kont_vocab_topk_better`.
(def (vocab-topk-better? (sa : :flonum) (ida : :fixnum)
                         (sb : :flonum) (idb : :fixnum)) => :boolean
  (or (fl> sa sb)
      (and (fl= sa sb) (fx< ida idb))))

(def (%select-vocab-c-mode (caps : substrate-caps) (batch : :fixnum)) => :fixnum
  (cond
   ((and (fx>= batch 4)
         (substrate-caps-has-isa? caps +cap-arm-i8mm+)
         (substrate-caps-has-isa? caps +cap-stream-sparse-lmhead+))
    +i8mm-mode-smmla+)
   ((substrate-caps-has-isa? caps +cap-arm-sdot+)
    +i8mm-mode-sdot+)
   (else
    +i8mm-mode-scalar+)))

(def (compile-vocab-wave-plan/caps (caps : substrate-caps)
                                   (batch : :fixnum)
                                   (vocab-size : :fixnum)
                                   (hidden-dim : :fixnum)
                                   (k-top : :fixnum := 16)
                                   (cand-count : :fixnum := 0)
                                   (softcap : :flonum := 0.0)
                                   (desired-workers : :fixnum := 0)) => vocab-wave-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-vocab-wave-plan/caps: C substrate boundary failed validation"))
  (unless (and (fx> batch 0) (fx> vocab-size 0)
               (fx>= hidden-dim 256) (fx= (fxand hidden-dim 255) 0))
    (error "compile-vocab-wave-plan/caps: invalid dimensions" batch vocab-size hidden-dim))
  (unless (and (fx>= k-top 1) (fx<= k-top +vocab-topk-max+) (fx<= k-top vocab-size))
    (error "compile-vocab-wave-plan/caps: invalid k-top" k-top vocab-size))
  (unless (and (fx>= cand-count 0) (fx<= cand-count vocab-size))
    (error "compile-vocab-wave-plan/caps: invalid cand-count" cand-count vocab-size))
  (let* ((hw-thr   (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers  (if (fx> desired-workers 0)
                     (fxmin desired-workers hw-thr)
                     hw-thr))
         ;; Dynamic Gerbil-Scheme strategy selection:
         ;; Use `'sparse-candidate` whenever an active grammar/speculative candidate
         ;; set covers <= 25% of V; otherwise `'streaming-full-topk` (zero [B, V] DRAM).
         (use-sparse? (and (fx> cand-count 0)
                           (fx<= (fx* cand-count 4) vocab-size)))
         (strategy    (if use-sparse? 'sparse-candidate 'streaming-full-topk))
         (c-mode      (%select-vocab-c-mode caps batch))
         (full-bytes  (* batch vocab-size 4))
         (out-bytes   (if use-sparse?
                        (* batch cand-count 4)
                        (* batch k-top 8)))
         (dram-saved  (if (> full-bytes out-bytes) (- full-bytes out-bytes) 0))
         ;; Fused RMSNorm->Q8_0 eliminates writing + reading `[B, H]` FP32 intermediate
         (norm-saved  (* batch hidden-dim 8)))
    (make-vocab-wave-plan
      strategy c-mode batch vocab-size hidden-dim k-top cand-count
      softcap workers dram-saved norm-saved)))

(def (compile-vocab-wave-plan (batch : :fixnum)
                              (vocab-size : :fixnum)
                              (hidden-dim : :fixnum)
                              (k-top : :fixnum := 16)
                              (cand-count : :fixnum := 0)
                              (softcap : :flonum := 0.0)
                              (desired-workers : :fixnum := 0)) => vocab-wave-plan
  (compile-vocab-wave-plan/caps (active-substrate-caps)
                                batch vocab-size hidden-dim
                                k-top cand-count softcap desired-workers))

;; Execute stateless fused `RMSNorm(x, w_norm, eps) -> Q8_0 (+ pairs)` across Actor-Fanout workers.
;; Even-aligns batch slices so each worker packs its own `kont_q8_act_pair_t` slice in L1 cache.
(def (execute-rmsnorm-to-q8-fanout! (x-f32 : :f32vector)
                                 (w-norm-f32 : :f32vector)
                                 (batch : :fixnum)
                                 (hidden-dim : :fixnum)
                                 (eps : :flonum)
                                 (prepack-u8 : :u8vector)
                                 (slab-pool : worker-slab-pool)
                                 (workers : :fixnum := 0)) => :fixnum
  (let* ((hw-thr  (fxmax 1 (substrate-caps-pool-threads (active-substrate-caps))))
         (w-eff   (if (fx> workers 0) (fxmin workers hw-thr) hw-thr))
         (pairs   (fxquotient batch 2))
         (slices  (if (and (fx>= pairs 2) (fx= (fxand batch 1) 0))
                    (fxmin w-eff pairs)
                    1)))
    (if (fx= slices 1)
      (let ((ok (simd-rmsnorm-to-q8-prepack-range!
                  x-f32 w-norm-f32 batch hidden-dim eps 0 batch prepack-u8)))
        (unless (fx= ok 1)
          (error "execute-rmsnorm-to-q8-fanout!: C fused norm->q8 failed" batch hidden-dim))
        1)
      (let ((pairs-per-slice (fxquotient (fx+ pairs (fx- slices 1)) slices)))
        (dynamic-wave-execute-fanout!
          slices slab-pool
          (lambda (_wid _slab sidx)
            (let* ((blo (fx* (fx* sidx pairs-per-slice) 2))
                   (bhi (fxmin batch (fx* (fx* (fx+ sidx 1) pairs-per-slice) 2))))
              (when (fx< blo bhi)
                (let ((ok (simd-rmsnorm-to-q8-prepack-range!
                            x-f32 w-norm-f32 batch hidden-dim eps blo bhi prepack-u8)))
                  (unless (fx= ok 1)
                    (error "execute-rmsnorm-to-q8-fanout!: C slice failed" blo bhi))))))
          slices 1)
        slices))))

;; Deterministic canonical Top-K merge across `n-shards` disjoint shard summaries.
;; Guaranteed associative & commutative -> exact `1W == 8W` bit-identity.
(def (merge-vocab-topk-shards! (batch : :fixnum)
                               (k-top : :fixnum)
                               (shard-ids-vec : :vector)
                               (shard-scores-vec : :vector)
                               (out-ids : :u32vector)
                               (out-scores : :f32vector)) => :fixnum
  (let ((n-shards (vector-length shard-ids-vec)))
    (let blp ((b 0 :- :fixnum))
      (when (fx< b batch)
        (let ((base (fx* b k-top))
              (cnt  0))
          ;; Initialize destination slots
          (let ilp ((k 0 :- :fixnum))
            (when (fx< k k-top)
              (u32vector-set! out-ids (fx+ base k) #xFFFFFFFF)
              (f32vector-set! out-scores (fx+ base k) -3.4028235e38)
              (ilp (fx+ k 1))))
          ;; Merge every shard's top-K into sorted canonical destination
          (let slp ((s 0 :- :fixnum))
            (when (fx< s n-shards)
              (let ((s-ids (:- (vector-ref shard-ids-vec s) :u32vector))
                    (s-sc  (:- (vector-ref shard-scores-vec s) :f32vector)))
                (let klp ((k 0 :- :fixnum))
                  (when (fx< k k-top)
                    (let ((tid (u32vector-ref s-ids (fx+ base k)))
                          (sc  (f32vector-ref s-sc  (fx+ base k))))
                      (when (not (= tid #xFFFFFFFF))
                        (let ((tail-pos (fx+ base (fx- k-top 1))))
                          (when (or (fx< cnt k-top)
                                    (vocab-topk-better? sc tid
                                      (f32vector-ref out-scores tail-pos)
                                      (u32vector-ref out-ids tail-pos)))
                            (let ((ins-end (if (fx< cnt k-top)
                                             (begin (set! cnt (fx+ cnt 1)) (fx- cnt 1))
                                             (fx- k-top 1))))
                              (let shift ((p ins-end :- :fixnum))
                                (if (and (fx> p 0)
                                         (vocab-topk-better? sc tid
                                           (f32vector-ref out-scores (fx+ base (fx- p 1)))
                                           (u32vector-ref out-ids    (fx+ base (fx- p 1)))))
                                  (begin
                                    (f32vector-set! out-scores (fx+ base p)
                                      (f32vector-ref out-scores (fx+ base (fx- p 1))))
                                    (u32vector-set! out-ids (fx+ base p)
                                      (u32vector-ref out-ids (fx+ base (fx- p 1))))
                                    (shift (fx- p 1)))
                                  (begin
                                    (f32vector-set! out-scores (fx+ base p) sc)
                                    (u32vector-set! out-ids    (fx+ base p) tid))))))))
                      (klp (fx+ k 1))))))
              (slp (fx+ s 1))))
          (blp (fx+ b 1)))))
    n-shards))

(def (%apply-epilogue-softcap! (ids : :u32vector) (scores : :f32vector)
                               (n : :fixnum) (cap : :flonum)) => :void
  (when (fl> cap 0.0)
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (when (not (= (u32vector-ref ids i) #xFFFFFFFF))
          (let* ((z (f32vector-ref scores i))
                 (e (flexp (fl* -2.0 (flabs (fl/ z cap)))))
                 (t (fl/ (fl- 1.0 e) (fl+ 1.0 e)))
                 (s (if (fl< z 0.0) (fl- 0.0 t) t)))
            (f32vector-set! scores i (fl* cap s))))
        (lp (fx+ i 1))))))

;; Zero-logit-DRAM streaming Q6_K vocab-head Top-K over Actor-Fanout Chase-Lev shards.
;; Merges all shards in raw logit space and applies strictly monotone softcap ONCE
;; on the final `B * k-top` global winners -> unconditional `1W == 8W` 0-ULP parity.
(def (execute-vocab-stream-topk-fanout! (plan : vocab-wave-plan)
                                     (prepack-u8 : :u8vector)
                                     (w-q6k-u8 : :u8vector)
                                     (out-ids : :u32vector)
                                     (out-scores : :f32vector)
                                     (slab-pool : worker-slab-pool)
                                     (override-mode : :fixnum := -1)) => :fixnum
  (using (p plan :- vocab-wave-plan)
    (let* ((B       p.batch)
           (V       p.vocab-size)
           (K       p.hidden-dim)
           (k-top   p.k-top)
           (cap     p.softcap)
           (mode    (if (fx>= override-mode 0) override-mode p.c-mode))
           (shards  (fxmin p.workers (fxmax 1 (fxquotient V 64))))
           ;; Align shard size to even rows so every shard maximizes 2-row SMMLA pairing
           (raw-sh  (fxquotient (fx+ V (fx- shards 1)) shards))
           (sh-rows (fx+ raw-sh (fxand raw-sh 1)))
           (n-act   (fxquotient (fx+ V (fx- sh-rows 1)) sh-rows))
           (bk      (fx* B k-top)))
      (if (fx= n-act 1)
        (let ((ok (simd-lmhead-q6k-stream-topk-range!
                    prepack-u8 B w-q6k-u8 V K 0 V k-top 0.0 mode out-ids out-scores)))
          (unless (fx= ok 1)
            (error "execute-vocab-stream-topk-fanout!: single-shard C kernel failed" V K mode))
          (%apply-epilogue-softcap! out-ids out-scores bk cap)
          1)
        (let ((sh-ids (make-vector n-act))
              (sh-sc  (make-vector n-act)))
          (let alloc-lp ((s 0 :- :fixnum))
            (when (fx< s n-act)
              (vector-set! sh-ids s (make-u32vector bk #xFFFFFFFF))
              (vector-set! sh-sc  s (make-f32vector bk -3.4028235e38))
              (alloc-lp (fx+ s 1))))
          (dynamic-wave-execute-fanout!
            n-act slab-pool
            (lambda (_wid _slab sidx)
              (let* ((vlo (fx* sidx sh-rows))
                     (vhi (fxmin V (fx+ vlo sh-rows)))
                     (ok  (simd-lmhead-q6k-stream-topk-range!
                            prepack-u8 B w-q6k-u8 V K vlo vhi k-top 0.0 mode
                            (:- (vector-ref sh-ids sidx) :u32vector)
                            (:- (vector-ref sh-sc  sidx) :f32vector))))
                (unless (fx= ok 1)
                  (error "execute-vocab-stream-topk-fanout!: C shard failed" vlo vhi mode))))
            n-act 1)
          (merge-vocab-topk-shards! B k-top sh-ids sh-sc out-ids out-scores)
          (%apply-epilogue-softcap! out-ids out-scores bk cap)
          n-act)))))

;; Sparse-candidate indexed-row Q6_K vocab-head over Actor-Fanout Chase-Lev slices.
(def (execute-vocab-sparse-rows-fanout! (plan : vocab-wave-plan)
                                     (prepack-u8 : :u8vector)
                                     (w-q6k-u8 : :u8vector)
                                     (cand-ids : :u32vector)
                                     (out-f32 : :f32vector)
                                     (slab-pool : worker-slab-pool)
                                     (override-mode : :fixnum := -1)) => :fixnum
  (using (p plan :- vocab-wave-plan)
    (let* ((B       p.batch)
           (V       p.vocab-size)
           (K       p.hidden-dim)
           (C       p.cand-count)
           (cap     p.softcap)
           (mode    (if (fx>= override-mode 0) override-mode p.c-mode))
           (shards  (fxmin p.workers (fxmax 1 (fxquotient C 16))))
           (raw-sh  (fxquotient (fx+ C (fx- shards 1)) shards))
           (sh-rows (fxmax 2 (fx+ raw-sh (fxand raw-sh 1))))
           (n-act   (fxquotient (fx+ C (fx- sh-rows 1)) sh-rows)))
      (dynamic-wave-execute-fanout!
        n-act slab-pool
        (lambda (_wid _slab sidx)
          (let* ((clo (fx* sidx sh-rows))
                 (chi (fxmin C (fx+ clo sh-rows)))
                 (ok  (simd-lmhead-q6k-sparse-rows-range!
                        prepack-u8 B w-q6k-u8 V K cand-ids C clo chi cap mode out-f32)))
            (unless (fx= ok 1)
              (error "execute-vocab-sparse-rows-fanout!: C sparse slice failed" clo chi mode))))
        n-act 1)
      n-act)))
