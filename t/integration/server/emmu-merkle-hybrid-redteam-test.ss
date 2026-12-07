;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0105 Red-Team / Blue-Team & Parameterized Hybrid Layer-Graph Qualification Suite:
;;;   Tenant-Bound Merkle-Sealed Super32 Prefix Deduplication + Parameterized Hybrid
;;;   GDN + GQA Layer-Graph Ping-Pong Dual-Engine Overlap (`+merkle-hybrid`).

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/wave-executor
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/merkle-hybrid-graph)

(export emmu-merkle-hybrid-redteam-test)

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

(def (%make-identical-tokens (B : :fixnum) (nb : :fixnum) (bt : :fixnum)) => :u32vector
  (let* ((per-b (fx* nb bt))
         (v     (make-u32vector (fx* B per-b) 0)))
    (let b-lp ((b 0 :- :fixnum))
      (when (fx< b B)
        (let ((base (fx* b per-b)))
          (let i-lp ((i 0 :- :fixnum))
            (when (fx< i per-b)
              (u32vector-set! v (fx+ base i) (fx+ 1000 (fxmodulo (fx* i 37) 65521)))
              (i-lp (fx+ i 1)))))
        (b-lp (fx+ b 1))))
    v))

(def emmu-merkle-hybrid-redteam-test
  (test-suite "ADR-0105 Tenant-Bound Merkle Prefix Dedup & Parameterized Hybrid Graph"

    (test-case "C substrate advertises CAP_EMMU_MERKLE_HYBRID with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-has-emmu-merkle-hybrid?) => #t)))

    (test-case "Red-Team RT-1: Cross-tenant identical tokens produce distinct seals & lcp == 0; dom==0 rejected"
      (let* ((B 4) (nb 16) (bt 32)
             (toks (%make-identical-tokens B nb bt))
             (doms-mixed (u32vector 7 7 8 7))
             (doms-zero  (u32vector 7 0 7 7))
             (doms-same  (u32vector 7 7 7 7)))
        ;; Zero domain must fail closed
        (check (%raises? (lambda ()
                           (seal-and-dedup-emmu-merkle-prefix!
                             toks doms-zero B nb bt +emmu-layer-kind-gqa-mix1024x+))) => #t)
        ;; Cross-tenant identical tokens: tenant 8 seal != tenant 7 seal, and LCP == 0!
        (let* ((r-mix (seal-and-dedup-emmu-merkle-prefix!
                        toks doms-mixed B nb bt +emmu-layer-kind-gqa-mix1024x+))
               (hs    (emmu-merkle-prefix-receipt-hashes r-mix))
               (h-b0  (u64vector-ref hs 0))
               (h-b2  (u64vector-ref hs (fx* 2 nb))))
          (check (> h-b0 0) => #t)
          (check (> h-b2 0) => #t)
          (check (= h-b0 h-b2) => #f)
          (check (emmu-merkle-prefix-receipt-lcp-blocks r-mix) => 0)
          (check (emmu-merkle-prefix-receipt-saved-blocks r-mix) => 0)
          (check (emmu-merkle-prefix-receipt-dedup-blocks r-mix) => (fx* B nb)))
        ;; Same tenant, identical tokens: full prefix shared, layer-kind separation holds
        (let* ((r-gqa (seal-and-dedup-emmu-merkle-prefix!
                        toks doms-same B nb bt +emmu-layer-kind-gqa-mix1024x+))
               (r-gdn (seal-and-dedup-emmu-merkle-prefix!
                        toks doms-same B nb bt +emmu-layer-kind-gdn-5tier+)))
          (check (emmu-merkle-prefix-receipt-lcp-blocks r-gqa) => nb)
          (check (emmu-merkle-prefix-receipt-dedup-blocks r-gqa) => nb)
          (check (emmu-merkle-prefix-receipt-saved-blocks r-gqa) => (fx* (fx- B 1) nb))
          (check (= (u64vector-ref (emmu-merkle-prefix-receipt-hashes r-gqa) 0)
                    (u64vector-ref (emmu-merkle-prefix-receipt-hashes r-gdn) 0)) => #f))))

    (test-case "Red-Team RT-2 & RT-3: Single-token gap stops LCP strictly; suffix slots are pairwise disjoint"
      (let* ((B 8) (nb 16) (bt 32)
             (toks (%make-identical-tokens B nb bt))
             (doms (make-u32vector B 42))
             (per-b (fx* nb bt)))
        ;; Mutate a single token inside block 5 of branch 3; blocks 6..15 remain identical!
        (let ((mut-idx (fx+ (fx* 3 per-b) (fx+ (fx* 5 bt) 11))))
          (u32vector-set! toks mut-idx (fx+ (u32vector-ref toks mut-idx) 1)))
        (let* ((r    (seal-and-dedup-emmu-merkle-prefix!
                       toks doms B nb bt +emmu-layer-kind-gqa-mix1024x+))
               (lcp  (emmu-merkle-prefix-receipt-lcp-blocks r))
               (pmap (emmu-merkle-prefix-receipt-phys-slot-map r))
               (ded  (emmu-merkle-prefix-receipt-dedup-blocks r))
               (sav  (emmu-merkle-prefix-receipt-saved-blocks r))
               (nai  (emmu-merkle-prefix-receipt-naive-blocks r)))
          ;; RT-2: LCP must stop strictly at 5 (blocks 6..15 poisoned by chaining!)
          (check lcp => 5)
          (check (fx+ ded sav) => nai)
          (check sav => (fx* (fx- B 1) 5))
          ;; RT-3: Verify shared prefix [0, lcp) maps to blk, and ALL suffix slots [lcp, nb) are strictly unique
          (let ((seen (make-u8vector ded 0)))
            (let b-lp ((b 0 :- :fixnum))
              (when (fx< b B)
                (let ((row (fx* b nb)))
                  (let k-lp ((blk 0 :- :fixnum))
                    (when (fx< blk nb)
                      (let ((slot (u32vector-ref pmap (fx+ row blk))))
                        (if (fx< blk lcp)
                          (check slot => blk)
                          (begin
                            (check (and (fx>= slot lcp) (fx< slot ded)) => #t)
                            (check (u8vector-ref seen slot) => 0)
                            (u8vector-set! seen slot 1))))
                      (k-lp (fx+ blk 1)))))
                (b-lp (fx+ b 1))))))))

    (test-case "Parameterized Hybrid Layer Schedules (zero hardcoded layer counts) & fail-closed validation"
      (let* ((q4-sched (make-periodic-hybrid-layer-schedule 40 3))
             (g4-sched (make-periodic-hybrid-layer-schedule 30 0))
             (rdoms    (make-u32vector 8 11))
             (p-q4     (compile-emmu-hybrid-layer-graph-plan q4-sched 8 4 11 rdoms 4 4 8))
             (p-g4     (compile-emmu-hybrid-layer-graph-plan g4-sched 8 4 11 rdoms 4 4 8)))
        ;; Qwen4-style (40, 3) -> 30 GDN + 10 GQA
        (check (emmu-hybrid-graph-plan-n-layers p-q4) => 40)
        (check (emmu-hybrid-graph-plan-n-gdn-layers p-q4) => 30)
        (check (emmu-hybrid-graph-plan-n-gqa-layers p-q4) => 10)
        ;; Gemma-4-style (30, 0) -> 0 GDN + 30 GQA
        (check (emmu-hybrid-graph-plan-n-layers p-g4) => 30)
        (check (emmu-hybrid-graph-plan-n-gdn-layers p-g4) => 0)
        (check (emmu-hybrid-graph-plan-n-gqa-layers p-g4) => 30)
        ;; Unknown layer kind rejected fail-closed
        (let ((bad (u8vector 0 1 2 0)))
          (check (%raises? (lambda ()
                             (compile-emmu-hybrid-layer-graph-plan bad 8 4 11 rdoms 4 4 8))) => #t))
        ;; Invalid layer count rejected fail-closed
        (check (%raises? (lambda () (make-periodic-hybrid-layer-schedule 0 3))) => #t)
        (check (%raises? (lambda () (make-periodic-hybrid-layer-schedule 129 3))) => #t)))

    (test-case "Live Hybrid 8-Layer (6 GDN + 2 GQA) True-SMP Ping-Pong 0-ULP Bit-Identity"
      (let* ((B 8) (B2 4) (nq 8) (nkv 2) (nb 16) (bt 32) (hd 64)
             (nh-gdn 8) (dk 64) (dv 64) (M-ffn 256) (K (fx* nq hd))
             (sched  (make-periodic-hybrid-layer-schedule 8 3)) ;; 6 GDN + 2 GQA
             (q2-sz  (fx* B2 K))
             (f2-sz  (fx* B2 M-ffn))
             (m-sz   (fx* nkv nb))
             (tok-sz (fx* m-sz bt))
             (kv8-sz (fx* tok-sz hd))
             (kv4-sz (fx* tok-sz (fxarithmetic-shift-right hd 1)))
             (q0     (make-f32vector q2-sz 0.21)) (q1 (make-f32vector q2-sz 0.23))
             (kmin   (make-u16vector (fx* m-sz hd) +fp16-neg-half+))
             (kmax   (make-u16vector (fx* m-sz hd) +fp16-pos-half+))
             (bdom   (make-u32vector m-sz 11))
             (bseq   (make-u32vector m-sz 4))
             (btier  (make-emmu-mixed-kv-tier-table nkv nb 2 2))
             (ks32   (make-f32vector kv8-sz 0.15)) (vs32 (make-f32vector kv8-sz 0.11))
             (k8     (make-u8vector kv8-sz 0)) (v8 (make-u8vector kv8-sz 0))
             (k8s    (make-f32vector tok-sz 0.0)) (v8s (make-f32vector tok-sz 0.0))
             (k4     (make-u8vector kv4-sz 0)) (v4 (make-u8vector kv4-sz 0))
             (k4s    (make-f32vector tok-sz 0.0)) (v4s (make-f32vector tok-sz 0.0))
             ;; 5-Tier Stratified GDN buffers
             (tiers  (make-u8vector nh-gdn +emmu-tier-cow-parent+))
             (pack   (make-u8vector 64 0))
             (offs   (make-u32vector nh-gdn 0))
             (caps   (make-u32vector nh-gdn 0))
             (par-s  (make-f32vector (fx* nh-gdn (fx* dk dv)) 0.05))
             (gq0    (make-f32vector (fx* nh-gdn (fx* B2 dk)) 0.07))
             (gq1    (make-f32vector (fx* nh-gdn (fx* B2 dk)) 0.09))
             (gk     (make-f32vector (fx* nh-gdn (fx* B2 dk)) 0.06))
             (gv     (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.12))
             (gal    (make-f32vector (fx* nh-gdn B2) 0.90))
             (gbe    (make-f32vector (fx* nh-gdn B2) 0.25))
             (gd0    (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (gd1    (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             ;; FFN buffers
             (w-sz   (fx* M-ffn (fx* (fxquotient K 256) 144)))
             (w-gate (make-u8vector w-sz 13)) (w-up (make-u8vector w-sz 19))
             (pre-b  (:- (c-kont-substrate-q8k-prepack-bytes B2 K) :fixnum))
             (pre0   (make-u8vector pre-b 0)) (pre1 (make-u8vector pre-b 0))
             (rdom-h (make-u32vector B2 11)) (rdom-f (make-u32vector B 11))
             (inv-sd (fl/ 1.0 (flsqrt (exact->inexact hd))))
             (npairs (fxarithmetic-shift-right nq 1))
             (ko0    (make-u32vector npairs 0)) (ko1 (make-u32vector npairs 0))
             ;; Serial vs Unified vs Async output buffers
             (g0-s   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (g1-s   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (a0-s   (make-f32vector q2-sz 0.0)) (a1-s (make-f32vector q2-sz 0.0))
             (f0-s   (make-f32vector f2-sz 0.0)) (f1-s (make-f32vector f2-sz 0.0))
             (g0-u   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (g1-u   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (a0-u   (make-f32vector q2-sz 0.0)) (a1-u (make-f32vector q2-sz 0.0))
             (f0-u   (make-f32vector f2-sz 0.0)) (f1-u (make-f32vector f2-sz 0.0))
             (g0-a   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (g1-a   (make-f32vector (fx* nh-gdn (fx* B2 dv)) 0.0))
             (a0-a   (make-f32vector q2-sz 0.0)) (a1-a (make-f32vector q2-sz 0.0))
             (f0-a   (make-f32vector f2-sz 0.0)) (f1-a (make-f32vector f2-sz 0.0))
             (pool   (create-worker-slab-pool 9))
             (plan   (compile-emmu-hybrid-layer-graph-plan sched B B2 11 rdom-f 4 4 8)))
        (quantize-emmu-int8-kv-slab! ks32 tok-sz hd k8 k8s)
        (quantize-emmu-int8-kv-slab! vs32 tok-sz hd v8 v8s)
        (quantize-emmu-q4-kv-slab! ks32 tok-sz hd k4 k4s)
        (quantize-emmu-q4-kv-slab! vs32 tok-sz hd v4 v4s)
        (c-kont-substrate-q8k-prepack-acts q0 B2 K pre0)
        (c-kont-substrate-q8k-prepack-acts q1 B2 K pre1)
        (let* ((gdn-fn
                 (lambda (g0 g1 _L mb sidx)
                   (let ((lo (fx* sidx 2))
                         (hi (fx+ (fx* sidx 2) 2)))
                     (c-kont-substrate-emmu-strat-gdn-wy-range
                       tiers pack offs caps par-s (if (fx= mb 0) gq0 gq1)
                       gk gv gal gbe nh-gdn lo hi B2 0 dk dv
                       (if (fx= mb 0) gd0 gd1) (if (fx= mb 0) g0 g1)))))
               (gqa-fn
                 (lambda (a0 a1 _L mb sidx)
                   (let ((lo sidx)
                         (hi (fx+ sidx 1)))
                     (c-kont-substrate-emmu-s32-mixed-kv-2d-range
                       (if (fx= mb 0) q0 q1) kmin kmax bdom bseq btier
                       k8 k8s v8 v8s k4 k4s v4 v4s
                       B2 nq nkv lo hi nb bt hd 11 rdom-h 2 2 0.25 inv-sd
                       (if (fx= mb 0) a0 a1) (if (fx= mb 0) ko0 ko1)))))
               (ffn-slice
                 (lambda (f0 f1 _L mb sidx)
                   (let ((rlo (fx* sidx 64))
                         (rhi (fx+ (fx* sidx 64) 64)))
                     (c-kont-substrate-fused-glu-q4k-prepacked-range
                       (if (fx= mb 0) pre0 pre1) B2 w-gate w-up M-ffn K rlo rhi 0 0
                       (if (fx= mb 0) f0 f1))))))
          ;; Serial baseline
          (let lp ((L 0 :- :fixnum))
            (when (fx< L 8)
              (let ((fn (if (fx= (u8vector-ref sched L) +emmu-layer-kind-gdn-5tier+)
                          (lambda (mb i) (gdn-fn g0-s g1-s L mb i))
                          (lambda (mb i) (gqa-fn a0-s a1-s L mb i)))))
                (let s-lp ((i 0 :- :fixnum)) (when (fx< i 4) (fn 0 i) (fn 1 i) (s-lp (fx+ i 1)))))
              (let s-lp ((i 0 :- :fixnum))
                (when (fx< i 4)
                  (ffn-slice f0-s f1-s L 0 i)
                  (ffn-slice f0-s f1-s L 1 i)
                  (s-lp (fx+ i 1))))
              (lp (fx+ L 1))))
          ;; Unified-steal True-SMP
          (execute-emmu-hybrid-graph-pingpong-smp!
            plan pool
            (lambda (L mb i) (gdn-fn g0-u g1-u L mb i))
            (lambda (L mb i) (gqa-fn a0-u a1-u L mb i))
            (lambda (L mb i) (ffn-slice f0-u f1-u L mb i))
            'unified-steal)
          ;; Async-dual True-SMP
          (execute-emmu-hybrid-graph-pingpong-smp!
            plan pool
            (lambda (L mb i) (gdn-fn g0-a g1-a L mb i))
            (lambda (L mb i) (gqa-fn a0-a a1-a L mb i))
            (lambda (_L mb)
              (c-kont-substrate-fused-glu-q4k-prepacked-range
                (if (fx= mb 0) pre0 pre1) B2 w-gate w-up M-ffn K 0 M-ffn 0 0
                (if (fx= mb 0) f0-a f1-a)))
            'async-dual)
          (check (%f32-exact-eq? g0-s g0-u) => #t)
          (check (%f32-exact-eq? g1-s g1-u) => #t)
          (check (%f32-exact-eq? a0-s a0-u) => #t)
          (check (%f32-exact-eq? a1-s a1-u) => #t)
          (check (%f32-exact-eq? f0-s f0-u) => #t)
          (check (%f32-exact-eq? f1-s f1-u) => #t)
          (check (%f32-exact-eq? g0-s g0-a) => #t)
          (check (%f32-exact-eq? g1-s g1-a) => #t)
          (check (%f32-exact-eq? a0-s a0-a) => #t)
          (check (%f32-exact-eq? a1-s a1-a) => #t)
          (check (%f32-exact-eq? f0-s f0-a) => #t)
          (check (%f32-exact-eq? f1-s f1-a) => #t))))))
