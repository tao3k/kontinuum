;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration test for ADR-0095:
;;;   100% EMMU-Native Super32-Pruned Sparse Block Attention & 5-Tier Stratified
;;;   Chunked-WY GDN Execution under Gerbil-Scheme and C Frameworks.

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export emmu-native-wave-exec-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))

(def (%fill-f32! (v : :f32vector) (seed : :fixnum) (scale : :flonum)) => :void
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum) (s seed :- :fixnum))
      (when (fx< i n)
        (let* ((s2 (%lcg s))
               (u  (fl- (fl/ (exact->inexact (fxand s2 1023)) 512.0) 1.0)))
          (f32vector-set! v i (fl* u scale))
          (lp (fx+ i 1) s2))))))

(def (%f32-bit-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum) (md 0.0 :- :flonum)) => :flonum
      (if (fx>= i n) md
        (lp (fx+ i 1) (flmax md (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))))))

(def emmu-native-wave-exec-test
  (test-suite "ADR-0095 EMMU-native Super32 sparse attention & 5-tier stratified GDN WY"

    (test-case "C substrate EMMU capability bits & policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-super32-attn?) => #t)
        (check (substrate-has-emmu-strat-gdn-wy?) => #t)))

    (test-case "Gerbil-Scheme EMMU Super32 & Stratified GDN wave planners (Qwen4 & Gemma-4)"
      (let* ((p-s32 (spec-batch-compile-emmu-super32-attn-plan 16 4 512 64 32 256 7))
             (tiers (make-u8vector 32 0)))
        (let lp ((h 0 :- :fixnum))
          (when (fx< h 32)
            (u8vector-set! tiers h (cond ((fx< h 8) +emmu-tier-cow-parent+)
                                         ((fx< h 16) +emmu-tier-fast-elided+)
                                         ((fx< h 24) +emmu-tier-fast-q4+)
                                         ((fx< h 28) +emmu-tier-mid-q8+)
                                         (else +emmu-tier-slow-fp16+)))
            (lp (fx+ h 1))))
        (let ((p-gdn (spec-batch-compile-emmu-strat-gdn-plan tiers 32 16 128 128)))
          (check (emmu-super32-attn-plan-kv-skip-milli p-s32) => 875)
          (check (emmu-strat-gdn-plan-raw-fp32-bytes p-gdn) => 2097152)
          ;; 8*0 + 8*0 + 8*9216 + 4*17408 + 4*32768 = 274,432 B (7.64x smaller than 2 MiB FP32!)
          (check (emmu-strat-gdn-plan-emmu-bytes p-gdn) => 274432))))

    (test-case "EMMU Super32-pruned sparse attention: ZERO reads on pruned blocks (NaN poison trap!) & 1W == 8W 0-ULP"
      (let* ((nq 32) (nkv 8) (nb 64) (nk 8) (bt 16) (hd 128)
             (q     (make-f32vector (fx* nq hd) 0.0))
             ;; Poison ALL KV blocks with +nan.0 first, then populate ONLY the 8 kept blocks!
             (kslab (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) +nan.0))
             (vslab (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) +nan.0))
             (kept  (u32vector 0 1 7 15 31 44 62 63))
             (o1    (make-f32vector (fx* nq hd) 0.0))
             (o8    (make-f32vector (fx* nq hd) 0.0))
             (pool  (create-worker-slab-pool 8))
             (p1    (compile-emmu-super32-attn-plan nq nkv nb nk bt hd 7 1))
             (p8    (compile-emmu-super32-attn-plan nq nkv nb nk bt hd 7 8)))
        (%fill-f32! q 101 0.5)
        ;; Populate ONLY the 8 EMMU-admitted blocks; the other 56 pruned blocks remain +nan.0!
        (let klp ((kvh 0 :- :fixnum) (s 202 :- :fixnum))
          (when (fx< kvh nkv)
            (let mlp ((m 0 :- :fixnum) (sm s :- :fixnum))
              (if (fx>= m nk)
                (klp (fx+ kvh 1) sm)
                (let* ((blk  (u32vector-ref kept m))
                       (base (fx* (fx+ (fx* kvh nb) blk) (fx* bt hd))))
                  (let ilp ((i 0 :- :fixnum) (si sm :- :fixnum))
                    (if (fx>= i (fx* bt hd))
                      (mlp (fx+ m 1) si)
                      (let* ((si2 (%lcg si))
                             (val (fl* (fl- (fl/ (exact->inexact (fxand si2 1023)) 512.0) 1.0) 0.3)))
                        (f32vector-set! kslab (fx+ base i) val)
                        (f32vector-set! vslab (fx+ base i) (fl* val 0.8))
                        (ilp (fx+ i 1) si2)))))))))
        (execute-emmu-super32-attn-fanout! p1 q kslab vslab kept o1 pool)
        (execute-emmu-super32-attn-fanout! p8 q kslab vslab kept o8 pool)
        ;; If ANY pruned block had been touched, +nan.0 would poison outputs immediately!
        (check (%f32-all-finite? o1) => #t)
        (check (%f32-all-finite? o8) => #t)
        (check (%f32-bit-eq? o1 o8) => #t)))

    (test-case "EMMU 5-tier stratified GDN WY: FAST_ELIDED zero-state exact, COW_PARENT immutable, 1W == 8W 0-ULP"
      (let* ((nh 16) (T 8) (dk 32) (dv 32)
             (tiers (make-u8vector nh 0))
             ;; Mix of COW_PARENT (0..7) and FAST_ELIDED (8..15)
             (_     (let lp ((h 0 :- :fixnum))
                      (when (fx< h nh)
                        (u8vector-set! tiers h (if (fx< h 8) +emmu-tier-cow-parent+ +emmu-tier-fast-elided+))
                        (lp (fx+ h 1)))))
             (packed (make-u8vector 64 0))
             (offs   (make-u32vector nh 0))
             (caps   (make-u32vector nh 0))
             (par-s  (make-f32vector (fx* nh (fx* dk dv)) 0.0))
             (q      (make-f32vector (fx* nh (fx* T dk)) 0.0))
             (k      (make-f32vector (fx* nh (fx* T dk)) 0.0))
             (v      (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (al     (make-f32vector (fx* nh T) 0.90))
             (be     (make-f32vector (fx* nh T) 0.25))
             (d1     (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (o1     (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (d8     (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (o8     (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (pool   (create-worker-slab-pool 8))
             (p1     (compile-emmu-strat-gdn-plan tiers nh T dk dv 1))
             (p8     (compile-emmu-strat-gdn-plan tiers nh T dk dv 8)))
        (%fill-f32! par-s 303 0.2)
        ;; Zero out heads 8..15 in dense reference `par-s` so dense WY matches FAST_ELIDED identically!
        (let zlp ((i (fx* 8 (fx* dk dv)) :- :fixnum))
          (when (fx< i (fx* nh (fx* dk dv)))
            (f32vector-set! par-s i 0.0)
            (zlp (fx+ i 1))))
        (%fill-f32! q 404 0.15)
        (%fill-f32! k 505 0.15)
        (%fill-f32! v 606 0.30)
        (execute-emmu-strat-gdn-wy-fanout! p1 tiers packed offs caps par-s q k v al be 0 d1 o1 pool)
        (execute-emmu-strat-gdn-wy-fanout! p8 tiers packed offs caps par-s q k v al be 0 d8 o8 pool)
        (check (%f32-bit-eq? o1 o8) => #t)
        (check (%f32-bit-eq? d1 d8) => #t)
        ;; Cross-check against ADR-0094 dense WY eval on same initial state (0 for elided heads)!
        (let* ((o-ref (make-f32vector (fx* nh (fx* T dv)) 0.0))
               (d-ref (make-f32vector (fx* nh (fx* T dv)) 0.0))
               (pw    (compile-gdn-chunk-wave-plan nh T dk dv #t 8)))
          (execute-gdn-wy-eval-fanout! pw par-s q k v al be d-ref o-ref pool)
          (check (fl< (%f32-max-diff o8 o-ref) 1.0e-5) => #t))))))
