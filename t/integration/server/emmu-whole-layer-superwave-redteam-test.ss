;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Team & Integration Test Suite for ADR-0109:
;;; Whole-Layer EMMU Super-Wave Unification (`Runtime.emmu +superwave-unify`).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/superwave-unify
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn
        :tao3k/kontinuum/runtime/residency-guard/objects
        :tao3k/kontinuum/runtime/oopp-prefill/objects
        :tao3k/kontinuum/runtime/epistemic-attention/objects)

(export emmu-whole-layer-superwave-redteam-test)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%f32-bit-eq? a b)
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%make-synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* s 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def emmu-whole-layer-superwave-redteam-test
  (test-suite "ADR-0109 Whole-Layer EMMU Super-Wave Unification Red-Team Suite"

    (test-case "1. Explicit Yuanxu Runtime DI mounts Runtime.emmu +superwave-unify & unifies Plane-2 POO policies"
      (check (emmu-has-superwave-unify?) => #t)
      (check (object? DesktopEfficiencyTdpPolicy.) => #t)
      (check (object? OoppSuperwaveHeteroPolicy.) => #t)
      (check (object? HeadRoleSplitPolicy.) => #t)
      (let* ((em (.get Runtime emmu))
             (sw (.get em superwave-unify)))
        (check (eq? (.ref sw 'feature) 'superwave-unify) => #t)
        (check ((.get sw emmu-has-superwave-unify?)) => #t)))

    (test-case "2. RT-1/RT-2: Live Hardware Available-RAM probe & fail-closed admission"
      (let-values (((avail-mb total-mb pct psym) (probe-live-host-ram-headroom)))
        (check (> total-mb 0) => #t)
        (check (>= avail-mb 0) => #t)
        (check (and (>= pct 0) (<= pct 100)) => #t)
        (check (not (not (memq psym '(nominal warn critical)))) => #t)
        ;; Impossible 1 TiB model MUST fail closed!
        (check (admit-whole-layer-superwave-ram? 1048576 4096) => #f)
        (check (admit-whole-layer-superwave-ram? 0 4096) => #f)))

    (test-case "3. RT-3/RT-4: Exact 0-ULP Subgroup/Tree Radix Merkle Super-Wave Compaction & Tenant/Policy Isolation"
      ;; 16 requests x 64 tokens = 1,024 logical tokens:
      ;;   - Cohort A (reqs 0..7, dom=10, pol=1001): share 48 prefix tokens, 16 private suffix tokens
      ;;   - Cohort B (reqs 8..11, dom=10, pol=2002): SAME tenant + SAME 48 tokens, DIFFERENT LoRA policy!
      ;;   - Cohort C (reqs 12..15, dom=20, pol=1001): DIFFERENT tenant + SAME 48 tokens + SAME policy!
      ;; Exact expected unique tokens:
      ;;   Cohort A: 48 + 8*16 = 176
      ;;   Cohort B: 48 + 4*16 = 112 (MUST NOT merge with Cohort A!)
      ;;   Cohort C: 48 + 4*16 = 112 (MUST NOT merge with Cohort A or B!)
      ;;   Total B_unique = 400 (vs B_logical = 1024 -> 2.56x exact compaction, ZERO cross-tenant/LoRA aliasing!)
      (let* ((n-reqs 16) (seq-len 64) (b-log (* n-reqs seq-len))
             (toks (make-u32vector b-log 0))
             (doms (make-u32vector n-reqs 10))
             (pols (make-u64vector n-reqs 1001)))
        (let rlp ((r 0))
          (when (fx< r n-reqs)
            (cond ((fx>= r 12) (u32vector-set! doms r 20) (u64vector-set! pols r 1001))
                  ((fx>= r 8)  (u32vector-set! doms r 10) (u64vector-set! pols r 2002)))
            (let plp ((p 0))
              (when (fx< p seq-len)
                (u32vector-set! toks (fx+ (fx* r seq-len) p)
                                (if (fx< p 48) (fx+ 1000 p) (fx+ 50000 (fx* r 100) p)))
                (plp (fx+ p 1))))
            (rlp (fx+ r 1))))
        (let ((comp (compact-emmu-merkle-superwave! toks doms pols n-reqs seq-len)))
          (check (emmu-superwave-compaction-b-logical comp) => 1024)
          (check (emmu-superwave-compaction-b-unique comp) => 400)
          (check (emmu-superwave-compaction-saved-tokens comp) => 624)
          ;; Cross-LoRA (req 0 vs req 8) and Cross-Tenant (req 0 vs req 12) MUST have disjoint unique indices!
          (let ((smap (emmu-superwave-compaction-scatter-map comp)))
            (check (= (u32vector-ref smap 0) (u32vector-ref smap seq-len)) => #t)           ;; same cohort A
            (check (not (= (u32vector-ref smap 0) (u32vector-ref smap (* 8 seq-len)))) => #t)  ;; diff LoRA!
            (check (not (= (u32vector-ref smap 0) (u32vector-ref smap (* 12 seq-len)))) => #t)) ;; diff tenant!
          ;; Exact 0-ULP Gather -> Row-wise Nonlinear Transform -> Scatter parity (`memcmp == 0`)!
          (let* ((H 64)
                 (x-log (make-f32vector (* b-log H) 0.0))
                 (y-ref (make-f32vector (* b-log H) 0.0))
                 (x-unq (make-f32vector (* 400 H) 0.0))
                 (y-unq (make-f32vector (* 400 H) 0.0))
                 (y-log (make-f32vector (* b-log H) 0.0))
                 (smap  (emmu-superwave-compaction-scatter-map comp)))
            ;; Populate logical activations deterministically by unique prefix identity,
            ;; then compute y-ref from the exact FP32 value stored in x-log!
            (let lp ((l 0))
              (when (fx< l b-log)
                (let ((u (u32vector-ref smap l)))
                  (let dlp ((d 0))
                    (when (fx< d H)
                      (let* ((idx (fx+ (fx* l H) d))
                             (v0  (fl* 0.01 (exact->inexact (+ (* u 7) d)))))
                        (f32vector-set! x-log idx v0)
                        (let ((v (f32vector-ref x-log idx)))
                          (f32vector-set! y-ref idx (fl+ (fl* v v) (fl* 0.5 v)))))
                      (dlp (fx+ d 1)))))
                (lp (fx+ l 1))))
            (superwave-gather-f32! x-log comp H x-unq)
            (let lp ((i 0))
              (when (fx< i (* 400 H))
                (let ((v (f32vector-ref x-unq i)))
                  (f32vector-set! y-unq i (fl+ (fl* v v) (fl* 0.5 v))))
                (lp (fx+ i 1))))
            (superwave-scatter-f32! y-unq comp H y-log)
            (check (%f32-bit-eq? y-log y-ref) => #t)))
        ;; Fail-closed on zero tenant or zero policy or overflow `> 1024`
        (let ((bad-doms (make-u32vector n-reqs 10)))
          (u32vector-set! bad-doms 3 0)
          (check (%raises? (lambda () (compact-emmu-merkle-superwave! toks bad-doms pols n-reqs seq-len))) => #t))
        (let ((bad-pols (make-u64vector n-reqs 1001)))
          (u64vector-set! bad-pols 5 0)
          (check (%raises? (lambda () (compact-emmu-merkle-superwave! toks doms bad-pols n-reqs seq-len))) => #t))
        (check (%raises? (lambda () (compact-emmu-merkle-superwave! toks doms pols 32 64))) => #t)))

    (test-case "4. RT-5: Live C11 ATTN-3 Head-Role Split (poisoned interior immune + 1W==8W 0-ULP + TDP E-Core paced)"
      (let* ((B 8) (nqh 16) (nkvh 2) (nb 16) (bt 32) (hd 128) (dom 77)
             (nsink 2) (nloc 2)
             (q-vec (%make-synth-f32 (* B nqh hd) 11 0.35))
             (kf32  (%make-synth-f32 (* nkvh nb bt hd) 23 0.25))
             (vf32  (%make-synth-f32 (* nkvh nb bt hd) 37 0.25))
             (kmin  (make-u16vector (* nkvh nb hd) 0))
             (kmax  (make-u16vector (* nkvh nb hd) 0))
             (bdom  (make-u32vector (* nkvh nb) dom))
             (bseq  (make-u32vector (* nkvh nb) 0))
             (btier (make-u8vector  (* nkvh nb) +emmu-kv-tier-q4-warm+))
             (rdoms (make-u32vector B dom))
             (k8    (make-u8vector  (* nkvh nb bt hd) 0))
             (k8s   (make-f32vector (* nkvh nb bt) 0.0))
             (v8    (make-u8vector  (* nkvh nb bt hd) 0))
             (v8s   (make-f32vector (* nkvh nb bt) 0.0))
             (k4    (make-u8vector  (* nkvh nb bt (fxarithmetic-shift-right hd 1)) 0))
             (k4s   (make-f32vector (* nkvh nb bt) 0.0))
             (v4    (make-u8vector  (* nkvh nb bt (fxarithmetic-shift-right hd 1)) 0))
             (v4s   (make-f32vector (* nkvh nb bt) 0.0))
             (out-e (make-f32vector (* B nqh hd) 0.0))
             (out-p (make-f32vector (* B nqh hd) 0.0))
             (pool  (create-worker-slab-pool 8)))
        ;; Mark sink & local anchor blocks as mandatory Q8_0 Hot
        (let khlp ((kh 0))
          (when (fx< kh nkvh)
            (let blp ((blk 0))
              (when (fx< blk nb)
                (when (or (fx< blk nsink) (fx>= (fx+ blk nloc) nb))
                  (u8vector-set! btier (fx+ (fx* kh nb) blk) +emmu-kv-tier-q8-hot+))
                (blp (fx+ blk 1))))
            (khlp (fx+ kh 1))))
        ;; Quantize both hot Q8_0 and warm Q4_0 slabs via real C11 ADR-0102/0103 quantizers
        (let ((nvecs (* nkvh nb bt)))
          (quantize-emmu-int8-kv-slab! kf32 nvecs hd k8 k8s)
          (quantize-emmu-int8-kv-slab! vf32 nvecs hd v8 v8s)
          (quantize-emmu-q4-kv-slab!   kf32 nvecs hd k4 k4s)
          (quantize-emmu-q4-kv-slab!   vf32 nvecs hd v4 v4s))
        ;; Retrieval mask = 0x0003 (heads 0..1 retrieval, heads 2..15 local-induction!)
        ;; Poison interior block 5's Q4 scales with +nan.0 on KV head 1 (owned ONLY by local heads 8..15!):
        ;; local heads MUST completely ignore interior block 5 -> ZERO NaNs in output!
        (let lp ((t 0))
          (when (fx< t bt)
            (let ((idx (fx+ (fx* (fx+ (fx* 1 nb) 5) bt) t)))
              (f32vector-set! k4s idx +nan.0)
              (f32vector-set! v4s idx +nan.0))
            (lp (fx+ t 1))))
        (let-values (((rh1 lh1 be1)
                      (execute-emmu-attn3-head-role-smp!
                        q-vec kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms
                        B nqh nkvh nb bt hd dom nsink nloc 100.0 #x0003 out-e pool
                        tdp-qos-tier: 'efficiency-background e-core-cap: 4)))
          (check rh1 => 2)
          (check lh1 => 14)
          ;; 8 pairs x 4 anchor blocks = 32 block evals (ZERO interior blocks on local heads!)
          (check be1 => 32)
          (let-values (((rh2 lh2 be2)
                        (execute-emmu-attn3-head-role-smp!
                          q-vec kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms
                          B nqh nkvh nb bt hd dom nsink nloc 100.0 #x0003 out-p pool
                          tdp-qos-tier: 'interactive-performance e-core-cap: 8)))
            (check rh2 => 2)
            (check lh2 => 14)
            (check be2 => 32)
            ;; 4 E-Core BACKGROUND == 8 P-Core INTERACTIVE literally 0-ULP bit-identical!
            (check (%f32-bit-eq? out-e out-p) => #t))
          ;; Verify ZERO NaN leakage from poisoned interior block 5
          (let nlp ((i 0))
            (when (fx< i (f32vector-length out-e))
              (check (flfinite? (f32vector-ref out-e i)) => #t)
              (nlp (fx+ i 1)))))))

    (test-case "5. Whole-Layer Unified Plan & End-to-End Execution (ResidencyGuard x OoppPrefill x ATTN-3 x Merkle)"
      (let* ((n-reqs 8) (seq-len 16) (b-log 128) (H 64)
             (toks (make-u32vector b-log 0))
             (doms (make-u32vector n-reqs 77))
             (pols (make-u64vector n-reqs 9001)))
        (let rlp ((r 0))
          (when (fx< r n-reqs)
            (let plp ((p 0))
              (when (fx< p seq-len)
                (u32vector-set! toks (fx+ (fx* r seq-len) p)
                                (if (fx< p 12) (fx+ 500 p) (fx+ 9000 (fx* r 32) p)))
                (plp (fx+ p 1))))
            (rlp (fx+ r 1))))
        (let* ((comp (compact-emmu-merkle-superwave! toks doms pols n-reqs seq-len))
               (bu   (emmu-superwave-compaction-b-unique comp))
               ;; 12 shared + 8*4 private = 44 unique rows out of 128!
               (plan (plan-whole-layer-superwave-execution
                       b-log bu 8 256 2048 512 16 2 256 2 2 #x000F
                       35000 90000 16 64 0 2)))
          (check bu => 44)
          (check (whole-layer-superwave-plan-tdp-qos-tier plan) => 'efficiency-background)
          (check (not (= (whole-layer-superwave-plan-gpu-slot plan)
                         (whole-layer-superwave-plan-cpu-slot plan))) => #t)
          (let ((x-log (%make-synth-f32 (* b-log H) 99 0.5))
                (x-unq (make-f32vector (* bu H) 0.0))
                (y-unq (make-f32vector (* bu H) 0.0))
                (y-log (make-f32vector (* b-log H) 0.0))
                (gpu-ran? #f)
                (cpu-ran? #f))
            (let-values (((bl bu2 sv qos)
                          (execute-whole-layer-superwave-unified!
                            plan comp x-log x-unq y-unq y-log H
                            (lambda (gslot xu n)
                              (set! gpu-ran? (and (= gslot 0) (= n bu)))
                              (let lp ((i 0))
                                (when (fx< i (* n H))
                                  (f32vector-set! y-unq i (fl* 2.0 (f32vector-ref xu i)))
                                  (lp (fx+ i 1)))))
                            (lambda (cslot tier ecw mask)
                              (set! cpu-ran? (and (= cslot 1)
                                                  (eq? tier 'efficiency-background)
                                                  (= ecw 4)
                                                  (= mask #x000F))))
                            (lambda (_gslot _yu _n) (void)))))
              (check bl => 128)
              (check bu2 => 44)
              (check sv => 84)
              (check qos => 'efficiency-background)
              (check gpu-ran? => #t)
              (check cpu-ran? => #t))))))))
