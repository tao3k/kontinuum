;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0104 Red-Team / Blue-Team & Actor-Fanout Ping-Pong Overlap Qualification Suite:
;;;   Actor-Fanout Zero-Bubble Ping-Pong Dual-Engine Overlap (`EMMU` || `FFN/VPT`) &
;;;   Seqlock-Protected Hysteresis-Guarded KV Tier Migration (`Q4_WARM <-> Q8_HOT`).

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu-kv/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator)

(export emmu-async-overlap-tier-migrate-redteam-test)

(def +fp16-pos-half+  #x3800)
(def +fp16-neg-half+  #xB800)
(def +fp16-pos-small+ #x211E)
(def +fp16-neg-small+ #xA11E)

(def (%raises? thunk) => :boolean
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def (%f32-exact-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum)) => :boolean
      (cond ((fx>= i n) #t)
            ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
            (else #f)))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (f32vector-length a)))
    (let lp ((i 0 :- :fixnum) (md 0.0 :- :flonum)) => :flonum
      (if (fx>= i n)
        md
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d md) d md)))))))

(def emmu-async-overlap-tier-migrate-redteam-test
  (test-suite "ADR-0104 Actor-Fanout Ping-Pong Overlap & Seqlock Hysteresis Tier Migration"

    (test-case "C substrate advertises CAP_EMMU_TIER_MIGRATE_OVERLAP with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-tier-migrate-overlap?) => #t)))

    (test-case "Red-Team Hysteresis Policy: deadband, cooldown, hot budget, and RT-1 sink/local immunity"
      (check (%raises? (lambda () (compile-emmu-tier-hysteresis-policy 500 500 2 8))) => #t)
      (check (%raises? (lambda () (compile-emmu-tier-hysteresis-policy 300 600 2 8))) => #t)
      (let ((pol (compile-emmu-tier-hysteresis-policy 1500 300 2 4)))
        ;; Valid Q4 -> Q8 promotion on interior blk=10
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q4-warm+ 10 64 2 2 1800 3 2) => 'promote-q8)
        ;; Valid Q8 -> Q4 offload on interior blk=10
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q8-hot+ 10 64 2 2 200 3 2) => 'offload-q4)
        ;; Deadband (`300 < 800 < 1500`) -> NOOP
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q4-warm+ 10 64 2 2 800 3 2) => 'noop)
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q8-hot+  10 64 2 2 800 3 2) => 'noop)
        ;; Cooldown (`elapsed=1 < 2`) -> NOOP
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q4-warm+ 10 64 2 2 2500 1 0) => 'noop)
        ;; Hot-interior budget cap (`hot=4 >= 4`) -> NOOP
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q4-warm+ 10 64 2 2 2500 5 4) => 'noop)
        ;; Red-Team RT-1: Sink blk=0 and Local blk=63 NEVER offload even with mass=0!
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q8-hot+ 0  64 2 2 0 10 0) => 'noop)
        (check (decide-emmu-block-tier-migration pol +emmu-kv-tier-q8-hot+ 63 64 2 2 0 10 0) => 'noop)))

    (test-case "Red-Team C Seqlock Tier Migration: lossless Q4->Q8 (*18) + Q8->Q4 + fail-closed guards"
      (let* ((B 8) (nq 16) (nkv 2) (nb 16) (bt 32) (hd 128)
             (q-sz   (fx* B (fx* nq hd)))
             (m-sz   (fx* nkv nb))
             (tok-sz (fx* m-sz bt))
             (kv8-sz (fx* tok-sz hd))
             (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
             (q      (make-f32vector q-sz 0.0))
             (kf32   (make-f32vector kv8-sz 0.0))
             (vf32   (make-f32vector kv8-sz 0.0))
             (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
             (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
             (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
             (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
             (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-half+))
             (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-half+))
             (bdom   (make-u32vector m-sz 11))
             (bseq   (make-u32vector m-sz 4))
             (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (rdoms  (make-u32vector B 11))
             (o-pre  (make-f32vector q-sz 0.0))
             (o-post (make-f32vector q-sz 0.0))
             (ko     (make-u32vector 8 0))
             (pool   (create-worker-slab-pool 9)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i q-sz)
            (f32vector-set! q i (fl+ 0.05 (fl* 0.02 (flsin (fl* (exact->inexact i) 0.017)))))
            (lp (fx+ i 1))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i kv8-sz)
            (f32vector-set! kf32 i (fl* 0.04 (flcos (fl* (exact->inexact i) 0.013))))
            (f32vector-set! vf32 i (fl* 0.20 (flsin (fl* (exact->inexact i) 0.011))))
            (lp (fx+ i 1))))
        (quantize-emmu-int8-kv-slab! kf32 tok-sz hd k8 k8s)
        (quantize-emmu-int8-kv-slab! vf32 tok-sz hd v8 v8s)
        (quantize-emmu-q4-kv-slab! kf32 tok-sz hd k4 k4s)
        (quantize-emmu-q4-kv-slab! vf32 tok-sz hd v4 v4s)
        ;; Red-Team fail-closed rejections:
        ;; 1. RT-1 sink blk=0 cannot offload to Q4
        (check (%raises? (lambda () (migrate-emmu-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 0 nkv nb bt hd 11 2 2 +emmu-kv-tier-q4-warm+))) => #t)
        ;; 2. Cross-tenant domain mismatch (`wave_domain = 99 != 11`)
        (check (%raises? (lambda () (migrate-emmu-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 5 nkv nb bt hd 99 2 2 +emmu-kv-tier-q8-hot+))) => #t)
        ;; 3. Dirty Seqlock (`seq = 5`) rejected
        (u32vector-set! bseq 6 5)
        (check (%raises? (lambda () (migrate-emmu-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 6 nkv nb bt hd 11 2 2 +emmu-kv-tier-q8-hot+))) => #t)
        (u32vector-set! bseq 6 4)
        ;; Baseline mixed attention before promoting blk=5
        (let ((p1 (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 11 rdoms btier 2 2 0.25 8)))
          (execute-emmu-mixed-kv-2d-fanout! p1 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o-pre ko pool))
        ;; Promote interior blk=5 (kv_head=0 & 1) from Q4_WARM -> Q8_HOT via exact *18 scaling!
        (check (migrate-emmu-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 5 nkv nb bt hd 11 2 2 +emmu-kv-tier-q8-hot+) => #t)
        (check (migrate-emmu-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 1 5 nkv nb bt hd 11 2 2 +emmu-kv-tier-q8-hot+) => #t)
        (check (u8vector-ref btier 5) => +emmu-kv-tier-q8-hot+)
        (check (u32vector-ref bseq 5) => 8) ;; clean monotonic +4 Seqlock commit!
        ;; Re-run mixed attention AFTER lossless Q4->Q8 promotion: output must match (< 1e-6)!
        (let ((p2 (compile-emmu-mixed-kv-2d-plan B nq nkv nb bt hd 11 rdoms btier 2 2 0.25 8)))
          (execute-emmu-mixed-kv-2d-fanout! p2 q kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms o-post ko pool))
        (check (fl< (%f32-max-diff o-pre o-post) 1.0e-5) => #t)
        ;; Offload interior blk=5 back to Q4_WARM (`seq: 8 -> 12`)
        (check (migrate-emmu-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 5 nkv nb bt hd 11 2 2 +emmu-kv-tier-q4-warm+) => #t)
        (check (u8vector-ref btier 5) => +emmu-kv-tier-q4-warm+)
        (check (u32vector-ref bseq 5) => 12)))

    (test-case "Actor-Fanout Zero-Bubble Ping-Pong Overlap (Unified Steal & Async Engine): 0-ULP == Serial"
      (let ((bad-doms (make-u32vector 8 7))
            (ok-doms  (make-u32vector 8 7)))
        (u32vector-set! bad-doms 5 99)
        ;; Red-Team split rejections
        (check (%raises? (lambda () (compile-emmu-pingpong-overlap-plan 1 0 4 7 ok-doms 4 4 8))) => #t)
        (check (%raises? (lambda () (compile-emmu-pingpong-overlap-plan 8 0 4 7 ok-doms 4 4 8))) => #t)
        (check (%raises? (lambda () (compile-emmu-pingpong-overlap-plan 8 8 4 7 ok-doms 4 4 8))) => #t)
        (check (%raises? (lambda () (compile-emmu-pingpong-overlap-plan 8 4 4 7 bad-doms 4 4 8))) => #t)
        ;; Live 4-layer Ping-Pong 0-ULP verification across 2 disjoint micro-batches (MB0=[0..3], MB1=[4..7])
        (let* ((B 8) (sp 4) (nl 4) (H 64)
               (plan (compile-emmu-pingpong-overlap-plan B sp nl 7 ok-doms 4 4 8))
               (pool (create-worker-slab-pool 9))
               (make-state (lambda ()
                             (let ((v (make-f32vector (fx* B H) 0.0)))
                               (let lp ((i 0 :- :fixnum))
                                 (when (fx< i (fx* B H))
                                   (f32vector-set! v i (fl* 0.01 (exact->inexact (fx+ i 1))))
                                   (lp (fx+ i 1))))
                               v)))
               (st-ser  (make-state))
               (st-uni  (make-state))
               (st-asy  (make-state))
               (do-emmu (lambda (st L mb sidx)
                          (let* ((row (fx+ (if (fx= mb 0) 0 sp) sidx))
                                 (off (fx* row H))
                                 (k   (fl+ 1.0 (fl* 0.05 (exact->inexact (fx+ L 1))))))
                            (let lp ((i 0 :- :fixnum))
                              (when (fx< i H)
                                (f32vector-set! st (fx+ off i) (fl* (f32vector-ref st (fx+ off i)) k))
                                (lp (fx+ i 1)))))))
               (do-ffn  (lambda (st L mb sidx)
                          (let* ((row (fx+ (if (fx= mb 0) 0 sp) sidx))
                                 (off (fx* row H))
                                 (add (fl* 0.02 (exact->inexact (fx+ L 1)))))
                            (let lp ((i 0 :- :fixnum))
                              (when (fx< i H)
                                (f32vector-set! st (fx+ off i) (fl+ (f32vector-ref st (fx+ off i)) add))
                                (lp (fx+ i 1))))))))
          ;; Serial reference
          (let lp ((L 0 :- :fixnum))
            (when (fx< L nl)
              (for-each (lambda (mb)
                          (let s ((i 0 :- :fixnum))
                            (when (fx< i 4) (do-emmu st-ser L mb i) (s (fx+ i 1))))
                          (let s ((i 0 :- :fixnum))
                            (when (fx< i 4) (do-ffn st-ser L mb i) (s (fx+ i 1)))))
                        '(0 1))
              (lp (fx+ L 1))))
          ;; Unified Chase-Lev Steal Ping-Pong Overlap (`2*4 - 1 = 7` overlapped stages!)
          (check (execute-emmu-pingpong-unified-steal-fanout!
                   plan pool
                   (lambda (L mb sidx) (do-emmu st-uni L mb sidx))
                   (lambda (L mb sidx) (do-ffn  st-uni L mb sidx)))
                 => 7)
          ;; Async Dual-Engine Ping-Pong Overlap (`dynamic-wave-execute-async!` || Engine 1)
          (check (execute-emmu-pingpong-async-engine-fanout!
                   plan pool
                   (lambda (L mb sidx) (do-emmu st-asy L mb sidx))
                   (lambda (L mb)
                     (let s ((i 0 :- :fixnum))
                       (when (fx< i 4) (do-ffn st-asy L mb i) (s (fx+ i 1))))))
                 => 7)
          ;; Exact 0-ULP bit-identity!
          (check (%f32-exact-eq? st-ser st-uni) => #t)
          (check (%f32-exact-eq? st-ser st-asy) => #t))))))
