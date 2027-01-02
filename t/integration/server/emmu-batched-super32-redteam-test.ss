;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Team / Blue-Team Adversarial Integration Test for ADR-0096:
;;;   Batched Multi-Query Shared-Prefix EMMU Super32 Sparse Attention +
;;;   Zero-Stack-Probe ARM64 NEON/FP16 5-Tier EMMU Stratified Chunked-WY GDN.

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch)

(export emmu-batched-super32-redteam-test)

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

(def (%f32-prefix-bit-eq? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0 :- :fixnum)) => :boolean
    (cond ((fx>= i n) #t)
          ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def (%f32-all-finite? (v : :f32vector)) => :boolean
  (let ((n (f32vector-length v)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((flfinite? (f32vector-ref v i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%raises? (thunk : :procedure)) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def emmu-batched-super32-redteam-test
  (test-suite "ADR-0096 Red-Team/Blue-Team EMMU Batched Super32 & NEON Strat GDN"

    (test-case "C substrate advertises ADR-0096 capabilities with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-batched-super32?) => #t)
        (check (substrate-has-emmu-neon-strat-codec?) => #t)))

    (test-case "Red-Team #1 & #2: cross-tenant & zero-domain waves fail closed in Scheme AND C"
      (let* ((B 8) (nq 16) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 64)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.1))
             (ks    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.05))
             (vs    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.05))
             (out   (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (kept  (make-u32vector nk 0))
             (vis   (make-u8vector (fx* B nk) 1))
             (rdoms (make-u32vector B 42)))
        (let lp ((m 0 :- :fixnum)) (when (fx< m nk) (u32vector-set! kept m (fx* m 3)) (lp (fx+ m 1))))
        ;; Attack 1: inject rogue tenant 99 at slot 3
        (u32vector-set! rdoms 3 99)
        (check (%raises? (lambda () (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 rdoms))) => #t)
        (check (emmu-super32-batched-attn-range!
                 q ks vs B nq nkv 0 nq nb bt hd 42 rdoms kept nk vis 0.125 out)
               => 0)
        ;; Attack 2: zero domain
        (u32vector-set! rdoms 3 42)
        (check (%raises? (lambda () (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 0 rdoms))) => #t)
        (check (emmu-super32-batched-attn-range!
                 q ks vs B nq nkv 0 nq nb bt hd 0 rdoms kept nk vis 0.125 out)
               => 0)
        (u32vector-set! rdoms 0 0)
        (check (emmu-super32-batched-attn-range!
                 q ks vs B nq nkv 0 nq nb bt hd 42 rdoms kept nk vis 0.125 out)
               => 0)))

    (test-case "Red-Team #3: NaN-poisoned hidden sibling block via vis_mask causes ZERO leak"
      (let* ((B 8) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 64)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (ks    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (vs    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (out   (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (kept  (make-u32vector nk 0))
             (rdoms (make-u32vector B 77))
             (vis   (make-u8vector (fx* B nk) 1))
             (pool  (create-worker-slab-pool 8)))
        (%fill-f32! q 11 0.25)
        (%fill-f32! ks 23 0.2)
        (%fill-f32! vs 37 0.3)
        (u32vector-set! kept 0 1)
        (u32vector-set! kept 1 5)
        (u32vector-set! kept 2 9)
        (u32vector-set! kept 3 13)
        ;; Poison kept block m=2 (block id 9) with +nan.0 across ALL KV heads
        (let ((blk-sz (fx* bt hd)))
          (let kh-lp ((kh 0 :- :fixnum))
            (when (fx< kh nkv)
              (let ((base (fx* (fx+ (fx* kh nb) 9) blk-sz)))
                (let i-lp ((i 0 :- :fixnum))
                  (when (fx< i blk-sz)
                    (f32vector-set! ks (fx+ base i) +nan.0)
                    (f32vector-set! vs (fx+ base i) +nan.0)
                    (i-lp (fx+ i 1)))))
              (kh-lp (fx+ kh 1)))))
        ;; Hide m=2 from every query in wave via vis_mask -> MUST touch 0 NaNs
        (let b-lp ((b 0 :- :fixnum))
          (when (fx< b B)
            (u8vector-set! vis (fx+ (fx* b nk) 2) 0)
            (b-lp (fx+ b 1))))
        (let ((plan (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 77 rdoms 8)))
          (execute-emmu-super32-batched-attn-fanout! plan q ks vs rdoms kept vis out pool)
          (check (%f32-all-finite? out) => #t))))

    (test-case "Blue-Team #1 & #2: Qwen4 & Gemma-4 0-ULP batch invariance (B=1 == B=16 slot 0) & 1W == 8W"
      (let* ((B 16) (nq 16) (nkv 2) (nb 32) (nk 4) (bt 16) (hd 128)
             (q     (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (q1    (make-f32vector (fx* nq hd) 0.0))
             (ks    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (vs    (make-f32vector (fx* nkv (fx* nb (fx* bt hd))) 0.0))
             (o-1w  (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (o-8w  (make-f32vector (fx* B (fx* nq hd)) 0.0))
             (o-b1  (make-f32vector (fx* nq hd) 0.0))
             (kept  (make-u32vector nk 0))
             (rdoms (make-u32vector B 55))
             (rdom1 (make-u32vector 1 55))
             (vis   (make-u8vector (fx* B nk) 1))
             (vis1  (make-u8vector nk 1))
             (pool  (create-worker-slab-pool 8)))
        (%fill-f32! q 101 0.3)
        (%fill-f32! ks 202 0.25)
        (%fill-f32! vs 303 0.35)
        (let lp ((i 0 :- :fixnum))
          (when (fx< i (fx* nq hd))
            (f32vector-set! q1 i (f32vector-ref q i))
            (lp (fx+ i 1))))
        (u32vector-set! kept 0 2)
        (u32vector-set! kept 1 9)
        (u32vector-set! kept 2 18)
        (u32vector-set! kept 3 27)
        (let* ((p1   (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 55 rdoms 1))
               (p8   (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 55 rdoms 8))
               (pb1  (compile-emmu-batched-super32-plan 1 nq nkv nb nk bt hd 55 rdom1 8))
               (psrv (spec-batch-compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 55 rdoms)))
          (check (emmu-batched-super32-plan-kv-load-groups psrv) => 4)
          (check (> (emmu-batched-super32-plan-compound-saving-milli psrv) 950) => #t)
          (execute-emmu-super32-batched-attn-fanout! p1 q ks vs rdoms kept vis o-1w pool)
          (execute-emmu-super32-batched-attn-fanout! p8 q ks vs rdoms kept vis o-8w pool)
          (execute-emmu-super32-batched-attn-fanout! pb1 q1 ks vs rdom1 kept vis1 o-b1 pool)
          (check (%f32-bit-eq? o-1w o-8w) => #t)
          (check (%f32-prefix-bit-eq? o-8w o-b1 (fx* nq hd)) => #t))))

    (test-case "Red-Team #4 & Blue-Team #3: NEON 5-tier EMMU strat GDN 1W == 8W 0-ULP & truncated-buffer reject"
      (let* ((nh 8) (T 8) (dk 128) (dv 128) (s-elems (fx* dk dv))
             (tiers (make-u8vector nh 0))
             (offs  (make-u32vector nh 0))
             (caps  (make-u32vector nh 0))
             (par   (make-f32vector (fx* nh s-elems) 0.0))
             (q     (make-f32vector (fx* nh (fx* T dk)) 0.0))
             (k     (make-f32vector (fx* nh (fx* T dk)) 0.0))
             (v     (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (a     (make-f32vector (fx* nh T) 0.92))
             (b     (make-f32vector (fx* nh T) 0.15))
             (d1    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (o1    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (d8    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (o8    (make-f32vector (fx* nh (fx* T dv)) 0.0))
             (pool  (create-worker-slab-pool 8)))
        (%fill-f32! par 7 0.1)
        (%fill-f32! q 13 0.2)
        (%fill-f32! k 19 0.2)
        (%fill-f32! v 29 0.25)
        ;; Cover all 5 EMMU tiers across 8 heads
        (u8vector-set! tiers 0 +emmu-tier-cow-parent+)
        (u8vector-set! tiers 1 +emmu-tier-fast-elided+)
        (u8vector-set! tiers 2 +emmu-tier-fast-q4+)
        (u8vector-set! tiers 3 +emmu-tier-mid-q8+)
        (u8vector-set! tiers 4 +emmu-tier-slow-fp16+)
        (u8vector-set! tiers 5 +emmu-tier-cow-parent+)
        (u8vector-set! tiers 6 +emmu-tier-fast-elided+)
        (u8vector-set! tiers 7 +emmu-tier-fast-q4+)
        (let ((total
               (let lp ((h 0 :- :fixnum) (off 0 :- :fixnum)) => :fixnum
                 (if (fx>= h nh) off
                   (let ((cb (emmu-tier-serialized-bytes (u8vector-ref tiers h))))
                     (u32vector-set! offs h off)
                     (u32vector-set! caps h cb)
                     (lp (fx+ h 1) (fx+ off cb)))))))
          (let ((slab1 (make-u8vector (fxmax 1 total) 0))
                (slab8 (make-u8vector (fxmax 1 total) 0))
                (p1    (compile-emmu-strat-gdn-plan tiers nh T dk dv 1))
                (p8    (compile-emmu-strat-gdn-plan tiers nh T dk dv 8)))
            (execute-emmu-strat-gdn-wy-fanout! p1 tiers slab1 offs caps par q k v a b 4 d1 o1 pool)
            (execute-emmu-strat-gdn-wy-fanout! p8 tiers slab8 offs caps par q k v a b 4 d8 o8 pool)
            (check (%f32-all-finite? o8) => #t)
            (check (%f32-bit-eq? o1 o8) => #t)
            (check (%f32-bit-eq? d1 d8) => #t)
            ;; Red-Team Attack #4: truncate FAST_Q4 cap on head 2 (9216 -> 100 bytes) -> MUST reject!
            (u32vector-set! caps 2 100)
            (check (%raises? (lambda ()
                               (execute-emmu-strat-gdn-wy-fanout! p1 tiers slab1 offs caps par q k v a b 4 d1 o1 pool)))
                   => #t)))))))
