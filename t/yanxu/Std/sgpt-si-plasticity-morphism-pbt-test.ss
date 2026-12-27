;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Property-Based Test Suite for:
;;;   1. `SGPT` `Zone-0`-Pinned Lossless Tier Demotion & Outward `Super32`
;;;      Interval Bounding (`0` delayed-query false negatives across 300 random
;;;      signed queries + `FLFS-1a / FLFS-2a`),
;;;   2. Cauchy-Schwarz `Gramian` SRAM Fast-Path (`0` KV faults) & `DRed`
;;;      Zero-Zombie Retraction Fence + `L1`-Spine Keyframe Reuse (`APF-1 / EVM-1..2`),
;;;   3. `SRFI-226` Cone-Isolated `SI-Plasticity` (`LoRA-WY` `0-ULP` isolation
;;;      eliminating second-order Hessian rollback taint `FLFS-3a`) + 3-Tap
;;;      `Short-Conv1D+mHC` Causal Seam Surgery + Live `FormalProofKernelCap.`
;;;      (`LeanPoo` AOT `closePending`) Quiescent `SkillCartridge` Consolidation,
;;;   4. `L0` Epistemic Morphism TLB `plasticityEpoch` / `dredEpoch` / `FWHT`
;;;      Hamming Fence (`0` GPU wakes on hit, fail-closed after plasticity commit
;;;      or `DRed` defeat),
;;;   5. 5-Backend Portable `S-Tile-Lang` AST Emission (`Metal / CUDA / Ascend`)
;;;      & `(emmu +sgpt-plasticity)` POO Feature Contract Composition.

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-entry-page-id
                 sgpt-page-entry-tier
                 sgpt-gramian-fastpath-certified?
                 sgpt-outward-interval-dot-upper
                 sgpt-exact-dot-fvec
                 sgpt-page-table-create
                 sgpt-page-table-rectification-epoch
                 sgpt-page-table-l1-spine-reusable?
                 sgpt-page-table-insert-block!
                 sgpt-page-table-demote-cold-block!
                 sgpt-page-table-dred-defeat!
                 sgpt-page-table-rebuild-balls!
                 sgpt-page-table-resolve-query
                 sgpt-page-table-stats)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 +si-plasticity-full-obl-mask+
                 +si-plasticity-slot-mask+
                 si-plasticity-cone-accumulated-q
                 si-plasticity-bank-create
                 si-plasticity-bank-epoch
                 si-plasticity-fork-cone!
                 si-plasticity-stage-update!
                 si-plasticity-abort-cone!
                 si-plasticity-apply-lora-wy-fvec
                 si-plasticity-surgical-refold-cone
                 si-plasticity-quiescent-consolidate!
                 l0-morphism-tlb-create
                 l0-morphism-tlb-install!
                 l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/types
                 EmmuSgptPlasticityFeatureContract)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/sgpt-plasticity/objects
                 reset-sgpt-plasticity-metrics!
                 sgpt-plasticity-metrics
                 sgpt-plasticity-runtime-create
                 sgpt-plasticity-runtime-page-table
                 sgpt-plasticity-runtime-plasticity-bank
                 sgpt-plasticity-runtime-install-morphism!
                 sgpt-plasticity-runtime-resolve-or-short-circuit!
                 sgpt-plasticity-runtime-dred-defeat!
                 sgpt-plasticity-runtime-fork-cone!
                 sgpt-plasticity-runtime-stage-cone!
                 sgpt-plasticity-runtime-abort-cone!
                 sgpt-plasticity-runtime-apply-cone-lora-wy
                 sgpt-plasticity-runtime-consolidate-cone!
                 EnableEmmuSgptPlasticity)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
                 install-native-leanpoo-proof-kernel-capability!)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sgpt-plasticity-tiles
                 emit-sgpt-plasticity-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects
                 MetalTileLowering.
                 CudaTileLowering.
                 AscendTileLowering.))

(export sgpt-si-plasticity-morphism-pbt-test)

;; Deterministic PRNG for reproducible signed float32 fuzzing
(def (%lcg-next (st : :fixnum)) => :fixnum
  (bitwise-and (+ (* st 1103515245) 12345) #x3fffffff))

(def (%f32vec-equal-exact? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond
             ((fx>= i n) #t)
             ((= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
             (else #f))))))

(def (%make-fvec lst) => :f32vector
  (let* ((n (length lst))
         (v (make-f32vector n 0.0)))
    (let lp ((i 0) (xs lst))
      (if (null? xs)
        v
        (begin
          (f32vector-set! v i (exact->inexact (car xs)))
          (lp (fx+ i 1) (cdr xs)))))))

(def sgpt-si-plasticity-morphism-pbt-test
  (test-suite "SGPT Attention-as-Page-Fault, SI-Plasticity Cone Isolation & L0 Morphism TLB"

    (test-case "1. Outward Super32 interval bound: 300 signed trials, 0 delayed-query drops (FLFS-2a)"
      (let lp ((trial 0) (seed 42))
        (when (fx< trial 300)
          (let* ((d 8)
                 (q (make-f32vector d 0.0))
                 (kmin (make-f32vector d 0.0))
                 (kmax (make-f32vector d 0.0))
                 (ktrue (make-f32vector d 0.0)))
            (let fill ((i 0) (s seed))
              (if (fx>= i d)
                (let ((exact-dot (sgpt-exact-dot-fvec q ktrue))
                      (upper-dot (sgpt-outward-interval-dot-upper q kmin kmax)))
                  (check (>= upper-dot exact-dot) => #t)
                  (lp (fx+ trial 1) s))
                (let* ((s1 (%lcg-next s))
                       (s2 (%lcg-next s1))
                       (s3 (%lcg-next s2))
                       (s4 (%lcg-next s3))
                       (qv (fl* 0.125 (exact->inexact (- (fxmodulo s1 257) 128))))
                       (lo (fl* 0.125 (exact->inexact (- (fxmodulo s2 129) 64))))
                       (span (fl* 0.125 (exact->inexact (fxmodulo s3 65))))
                       (hi (fl+ lo span))
                       (frac (fl/ (exact->inexact (fxmodulo s4 101)) 100.0))
                       (kt (fl+ lo (fl* frac span))))
                  (f32vector-set! q i qv)
                  (f32vector-set! kmin i lo)
                  (f32vector-set! kmax i hi)
                  (f32vector-set! ktrue i kt)
                  (fill (fx+ i 1) s4))))))))

    (test-case "2. SGPT Zone-0 pinning, lossless tier demotion, Gramian SRAM hit & DRed zero-zombie fence"
      (let ((tbl (sgpt-page-table-create 4 spine-digest: 991 ball-leaf-cap: 2)))
        ;; Page 0: Zone-0 anchor; Page 10: L1 spine; Page 42: leaf (will be DRed defeated);
        ;; Page 77: cold middle clause demoted to S2 matching negative delayed query (FLFS-1a/2a).
        (sgpt-page-table-insert-block! tbl 0
          (%make-fvec '(0.1 0.1 0.1 0.1)) (%make-fvec '(0.2 0.2 0.2 0.2))
          zone0-anchor?: #t l1-spine?: #t payload: 'sink-anchor)
        (sgpt-page-table-insert-block! tbl 10
          (%make-fvec '(1.0 0.0 0.0 0.0)) (%make-fvec '(2.0 0.5 0.5 0.5))
          l1-spine?: #t payload: 'l1-spine-fact)
        (sgpt-page-table-insert-block! tbl 42
          (%make-fvec '(-12.0 -4.0 -1.0 -5.0)) (%make-fvec '(-10.0 -3.0 1.0 -4.0))
          l1-spine?: #f payload: 'superseded-zombie)
        (sgpt-page-table-insert-block! tbl 77
          (%make-fvec '(-12.0 -5.0 -2.0 -6.0)) (%make-fvec '(-11.0 -4.0 2.0 -5.0))
          l1-spine?: #f payload: 'delayed-needle-middle)
        ;; Insert 12 unrelated distant blocks to exercise hierarchical ball pruning
        (let fill ((id 100))
          (when (fx< id 112)
            (sgpt-page-table-insert-block! tbl id
              (%make-fvec '(0.0 0.0 0.0 0.0)) (%make-fvec '(0.1 0.1 0.1 0.1))
              payload: 'cold-noise)
            (fill (fx+ id 1))))

        ;; Zone-0 MUST refuse demotion; cold middle clause 77 demotes losslessly to 's2-demoted
        (check (sgpt-page-table-demote-cold-block! tbl 0) => 'zone0-pinned-immune)
        (check (sgpt-page-table-demote-cold-block! tbl 77 target-tier: 's2-demoted) => 's2-demoted)
        ;; DRed defeat of leaf sediment page 42 bumps epoch while keeping L1-spine keyframe reusable!
        (let ((ep-before (sgpt-page-table-rectification-epoch tbl)))
          (let ((ep-after (sgpt-page-table-dred-defeat! tbl 42)))
            (check (fx> ep-after ep-before) => #t)
            (check (sgpt-page-table-l1-spine-reusable? tbl 991) => #t)))
        (sgpt-page-table-rebuild-balls! tbl)

        (let ((q-neg (%make-fvec '(-8.0 -3.5 2.0 -4.0))))
          ;; Certified Gramian fast-path: 2 * 3 <= 10 -> 0 KV faults!
          (let-values (((mode pages _pruned scanned zombies)
                        (sgpt-page-table-resolve-query tbl q-neg 2 3 10 64.0 4)))
            (check mode => 'sram-fastpath)
            (check (null? pages) => #t)
            (check scanned => 0)
            (check zombies => 0))
          ;; Rank-saturated APF-F1a (30 * 3 > 10): triggers selective SGPT fault
          ;; Must mount Zone-0 (0) + demoted delayed-needle (77), block zombie (42), prune noise!
          (let-values (((mode pages pruned _scanned zombies)
                        (sgpt-page-table-resolve-query tbl q-neg 30 3 10 64.0 4)))
            (let ((ids (map sgpt-page-entry-page-id pages)))
              (check mode => 'sgpt-page-fault)
              (check (if (memv 0 ids) #t #f) => #t)
              (check (if (memv 77 ids) #t #f) => #t)
              (check (if (memv 42 ids) #t #f) => #f)
              (check (fx>= zombies 1) => #t)
              (check (fx> pruned 0) => #t))))))

    (test-case "3. SI-Plasticity cone isolation (0 Hessian taint), 3-tap seam surgery & live LeanPoo consolidation"
      ;; Dock live Lake-locked LeanPoo FFI capability in-process
      (install-native-leanpoo-proof-kernel-capability!)
      (check (if (active-formal-proof-kernel-capability) #t #f) => #t)

      (let* ((bank (si-plasticity-bank-create 4 2 trust-radius-q: 25 tau-cert-mnats: 105))
             (cone1 (si-plasticity-fork-cone! bank 1))
             (cone2 (si-plasticity-fork-cone! bank 2))
             (y-base (%make-fvec '(1.5 -0.75 2.25 0.5)))
             (x-in   (%make-fvec '(0.5 -1.0 0.25 1.5)))
             (du1 (%make-fvec '(0.9 -0.8 0.7 -0.6 0.5 -0.4 0.3 -0.2)))
             (dv1 (%make-fvec '(0.8 0.7 -0.6 0.5 -0.4 0.3 0.2 -0.1)))
             (du2 (%make-fvec '(0.25 -0.5 0.5 0.25 -0.25 0.75 0.125 -0.25)))
             (dv2 (%make-fvec '(1.0 0.5 -0.5 1.0 0.25 -0.5 0.5 0.25))))
        ;; Stage cone 2 first and capture clean LoRA-WY reference output
        (si-plasticity-stage-update! bank cone2 du2 dv2 8)
        (let ((y-cone2-before (si-plasticity-apply-lora-wy-fvec cone2 y-base x-in)))
          ;; Mutate cone 1 aggressively (saturating trust ball at 25) and then abort cone 1!
          (let ((clamped-q (si-plasticity-stage-update! bank cone1 du1 dv1 999)))
            (check clamped-q => 25))
          (check (si-plasticity-abort-cone! bank 1) => #t)
          ;; Cone 2 must remain BITWISE 0-ULP identical (zero Hessian cross-target taint FLFS-3a!)
          (let ((y-cone2-after (si-plasticity-apply-lora-wy-fvec cone2 y-base x-in)))
            (check (%f32vec-equal-exact? y-cone2-before y-cone2-after) => #t))

          ;; 3-Tap Short-Conv1D+mHC surgical refold rejects dependent suffix & succeeds on disjoint cone
          (let ((s0 (%make-fvec '(1.0 2.0 3.0 4.0)))
                (r0 (%make-fvec '(0.5 0.5 0.5 0.5)))
                (r1 (%make-fvec '(0.25 0.25 0.25 0.25)))
                (r2 (%make-fvec '(0.125 0.125 0.125 0.125)))
                (b  (%make-fvec '(0.1 0.2 0.3 0.4)))
                (tk (%make-fvec '(1.0 -1.0 0.5 -0.5))))
            ;; Disjoint cone1 mutated + suffix reads uncommitted -> MUST fail closed (#f)
            (check (si-plasticity-surgical-refold-cone cone1 #t #t 10 5 s0 r0 r1 r2 0.9 b tk 1.0) => #f)
            ;; Disjoint cone1 mutated + suffix does NOT read uncommitted -> clean 0-ULP refold
            (let ((refolded (si-plasticity-surgical-refold-cone cone1 #t #f 10 5 s0 r0 r1 r2 0.9 b tk 1.0)))
              (check (f32vector? refolded) => #t)))

          ;; High-risk consolidation (140 > 105 mnats, EDVM-F1b) MUST be rejected!
          (let-values (((ok-bad? ep-bad _mask)
                        (si-plasticity-quiescent-consolidate! bank cone2 #t #t #t 140)))
            (check ok-bad? => #f)
            (check ep-bad => 1))
          ;; Incomplete LeanPoo closePending recertification (mask=0) MUST be rejected!
          (let-values (((ok-inc? ep-inc _mask)
                        (si-plasticity-quiescent-consolidate! bank cone2 #t #t #t 60 recertified-mask: 0)))
            (check ok-inc? => #f)
            (check ep-inc => 1))
          ;; Certified quiescent consolidation (risk 60 <= 105, LeanPoo closePending=#b1111) commits & bumps epoch!
          (let-values (((ok-good? ep-good cert-mask)
                        (si-plasticity-quiescent-consolidate! bank cone2 #t #t #t 60
                          recertified-mask: +si-plasticity-slot-mask+)))
            (check ok-good? => #t)
            (check ep-good => 2)
            (check cert-mask => +si-plasticity-full-obl-mask+)
            (check (si-plasticity-bank-epoch bank) => 2)))))

    (test-case "4. Runtime (emmu +sgpt-plasticity) L0 Morphism TLB epoch fence & 0 GPU wakes"
      (reset-sgpt-plasticity-metrics!)
      ;; Check POO Feature Contract compliance
      (let ((emmu-obj (EnableEmmuSgptPlasticity (.o))))
        (check (element? EmmuSgptPlasticityFeatureContract emmu-obj) => #t))

      (let* ((rt (sgpt-plasticity-runtime-create 4 2 spine-digest: 55))
             (lanes-base (vector #x1111 #x2222 #x3333 #x4444 #x0055))
             (lanes-near (vector #x1113 #x2222 #x3333 #x4444 #x0055)) ;; Hamming dist = 1 <= 16
             (lanes-far  (vector #xFFFF #xFFFF #xFFFF #xFFFF #xFFFF)) ;; Hamming dist >> 16
             (q-vec (%make-fvec '(1.0 0.0 0.0 0.0))))
        (sgpt-page-table-insert-block! (sgpt-plasticity-runtime-page-table rt) 1
          (%make-fvec '(0.5 0.0 0.0 0.0)) (%make-fvec '(1.5 0.5 0.5 0.5))
          zone0-anchor?: #t payload: 'anchor)
        (sgpt-page-table-rebuild-balls! (sgpt-plasticity-runtime-page-table rt))

        ;; Install certified L0 deterministic morphism (risk 42 <= 105 mnats)
        (sgpt-plasticity-runtime-install-morphism! rt 'algebraic-reduce lanes-base 42
          (lambda (x) (fx* x 2)))

        ;; Certified hit within Hamming ceiling -> 0 GPU wakes!
        (let-values (((mode res gpu-wakes _pr _z)
                      (sgpt-plasticity-runtime-resolve-or-short-circuit!
                        rt 'algebraic-reduce lanes-near 21 q-vec 1 1 10 0.5 4)))
          (check mode => 'l0-morphism-hit)
          (check res => 42)
          (check gpu-wakes => 0))

        ;; Hamming ceiling breach -> fails closed to neural SGPT path (gpu-wakes = 1)!
        (let-values (((mode _res gpu-wakes _pr _z)
                      (sgpt-plasticity-runtime-resolve-or-short-circuit!
                        rt 'algebraic-reduce lanes-far 21 q-vec 1 1 10 0.5 4)))
          (check mode => 'sram-fastpath)
          (check gpu-wakes => 1))

        ;; Quiescent plasticity consolidation bumps plasticityEpoch -> invalidates stale L0 entry!
        (let ((cone (sgpt-plasticity-runtime-fork-cone! rt 9)))
          (sgpt-plasticity-runtime-stage-cone! rt cone
            (%make-fvec '(0.1 0.0 0.0 0.0 0.0 0.0 0.0 0.0))
            (%make-fvec '(0.1 0.0 0.0 0.0 0.0 0.0 0.0 0.0))
            4)
          (let-values (((ok? ep _mask)
                        (sgpt-plasticity-runtime-consolidate-cone! rt cone #t #t #t 50)))
            (check ok? => #t)
            (check ep => 2)))
        (let-values (((mode _res gpu-wakes _pr _z)
                      (sgpt-plasticity-runtime-resolve-or-short-circuit!
                        rt 'algebraic-reduce lanes-base 21 q-vec 1 1 10 0.5 4)))
          (check mode => 'sram-fastpath)
          (check gpu-wakes => 1))
        (let ((m (sgpt-plasticity-metrics)))
          (check (cdr (assq 'l0-morphism-hits m)) => 1)
          (check (cdr (assq 'l0-gpu-wakes-avoided m)) => 1)
          (check (cdr (assq 'l0-stale-epoch-fenced m)) => 1)
          (check (cdr (assq 'plasticity-commits m)) => 1))))

    (test-case "5. 5-Backend S-Tile-Lang SGPT & LoRA-WY AST emission across Metal / CUDA / Ascend"
      (let ((metal-ast  (emit-sgpt-plasticity-tiles-ast MetalTileLowering.))
            (cuda-ast   (emit-sgpt-plasticity-tiles-ast CudaTileLowering.))
            (ascend-ast (emit-sgpt-plasticity-tiles-ast AscendTileLowering.)))
        (check (length metal-ast) => 2)
        (check (length cuda-ast) => 2)
        (check (length ascend-ast) => 2)
        (check (every pair? metal-ast) => #t)
        (check (every pair? cuda-ast) => #t)
        (check (every pair? ascend-ast) => #t)))))
