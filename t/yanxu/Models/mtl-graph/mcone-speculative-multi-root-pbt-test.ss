;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based & adversarial tests for the Yuanxu `(mtl-graph +mcone)`
;;; feature: `:clan/poo` policy prototypes, functional-first stdlib helpers
;;; (`models/mtl-graph/func.ss`), Multi-Root Depth-2 Speculative Tree Plans,
;;; Generalized Monotonic Dual-Commit (`n_acc in {1, 2}`), Online Draft Cache,
;;; and Tier-1 Native Lean 4 FFI 8-Bit Certification.

(import :std/test
        (only-in :clan/poo/object .@ .cc object?)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/models/mtl-graph/func
        :tao3k/kontinuum/models/mtl-graph/mcone-autonomous-search
        :tao3k/kontinuum/models/mtl-graph/features/mcone/interface)

(export mcone-speculative-multi-root-pbt-test)

(def mcone-speculative-multi-root-pbt-test
  (test-suite "mcone-speculative-multi-root-pbt"

    (test-case "yuanxu-feature-poo-prototypes-and-stdlib-func-helpers"
      (check (mcone-types-sealed?) => #t)
      (check (mcone-objects-sealed?) => #t)
      (check (object? Feature) => #t)
      (check (eq? (.@ Feature contract) MconeFeatureContract) => #t)
      (check (procedure? (.@ Feature refine)) => #t)
      (let ((custom (.cc MconeSpeculativeDepth2Policy. rounds: 4 root-width: 3)))
        (check (mcone-policy-valid? custom) => #t)
        (check (.@ custom rounds) => 4)
        (check (.@ custom root-width) => 3)
        (check (mcone-policy-slot-cap custom #t) => 8)
        (check (mcone-policy-slot-cap custom #f) => 16))
      ;; Shared functional-first stdlib helpers in `models/mtl-graph/func.ss`
      (check (take-up-to '(10 20 30 40) 2) => '(10 20))
      (check (tail-up-to '(10 20 30 40) 2) => '(30 40))
      (check (count-unique-fixnums '(1 2 1 3 2)) => 3)
      (check (all-nonneg-fixnums? '(0 1 2)) => #t)
      (check (all-nonneg-fixnums? '(0 -1 2)) => #f))

    (test-case "depth2-plan-saturates-gdn-8-and-attn-16-with-zero-cross-tree-leakage"
      (let-values (((ok? st tot xb)
                    (mcone-build-depth2-plan
                      '(101 202 303 404) '(501 502 503 504) 24 256 #t)))
        (check ok? => #t)
        (check tot => 8)
        (check xb => 0)
        (check (emmu-kv-tree-state-eff-n st) => 8)
        (let ((pars (emmu-kv-tree-state-eff-parents st))
              (deps (emmu-kv-tree-state-depths st))
              (ams  (emmu-kv-tree-state-ancestor-masks st)))
          (do ((r 0 (fx+ r 1))) ((fx= r 4))
            (check (s32vector-ref pars r) => -1)
            (check (u32vector-ref deps r) => 0)
            (check (u64vector-ref ams r) => (arithmetic-shift 1 r))
            (check (s32vector-ref pars (fx+ 4 r)) => r)
            (check (u32vector-ref deps (fx+ 4 r)) => 1)
            (check (u64vector-ref ams (fx+ 4 r))
                   => (bitwise-ior (arithmetic-shift 1 r) (arithmetic-shift 1 (fx+ 4 r)))))))
      (let-values (((ok16 _st16 tot16 xb16)
                    (mcone-build-depth2-plan
                      '(10 11 12 13 14 15 16 17) '(20 21 22 23 24 25 26 27) 32 512 #f)))
        (check ok16 => #t) (check tot16 => 16) (check xb16 => 0)))

    (test-case "depth2-plan-rejects-oversubscribed-duplicates-and-malformed-inputs"
      (let-values (((ok1 _s1 _t1 _x1)
                    (mcone-build-depth2-plan '(1 2 3 4 5) '(6 7 8 9 10) 16 256 #t)))
        (check ok1 => #f))
      (let-values (((ok2 _s2 _t2 _x2)
                    (mcone-build-depth2-plan '(1) '(2) 16 256 #t)))
        (check ok2 => #f))
      (let-values (((ok3 _s3 _t3 _x3)
                    (mcone-build-depth2-plan '(10 20 10 30) '(1 2 3 4) 16 256 #t)))
        (check ok3 => #f))
      (let-values (((ok4 _s4 _t4 _x4)
                    (mcone-build-depth2-plan '(10 20 30 40) '(1 2) 16 256 #t)))
        (check ok4 => #f))
      (let-values (((ok5 _s5 _t5 _x5)
                    (mcone-build-depth2-plan '(10 20) '(1 -5) 16 256 #t)))
        (check ok5 => #f)))

    (test-case "generalized-monotonic-dual-commit-hit-vs-lossless-miss"
      (let-values (((ok? st _tot _xb)
                    (mcone-build-depth2-plan '(100 200 300 400) '(101 201 301 401) 40 256 #t)))
        (check ok? => #t)
        (let-values (((pok0 n0 cmp0 path0) (mcone-prepare-depth2-promotion! st 4 0 #t 40)))
          (check pok0 => #t) (check n0 => 2) (check cmp0 => #t) (check path0 => '(0 4))
          (check (emmu-kv-tree-state-spine-len st) => 42))
        (let-values (((pok3 n3 cmp3 path3) (mcone-prepare-depth2-promotion! st 4 3 #t 40)))
          (check pok3 => #t) (check n3 => 2) (check cmp3 => #t) (check path3 => '(3 7)))
        (let-values (((pm0 nm0 cmpm0 pathm0) (mcone-prepare-depth2-promotion! st 4 0 #f 40)))
          (check pm0 => #t) (check nm0 => 1) (check cmpm0 => #f) (check pathm0 => '(0))
          (check (emmu-kv-tree-state-spine-len st) => 41))
        (let-values (((pm2 nm2 cmpm2 pathm2) (mcone-prepare-depth2-promotion! st 4 2 #f 40)))
          (check pm2 => #t) (check nm2 => 1) (check cmpm2 => #t) (check pathm2 => '(2)))
        (let-values (((pbad _nb _cb _pb) (mcone-prepare-depth2-promotion! st 4 4 #t 40)))
          (check pbad => #f))))

    (test-case "online-draft-cache-and-pure-functional-root-scorer"
      (let ((c (make-mcone-draft-cache)))
        (check (mcone-draft-cache-predict c 42 99) => 99)
        (mcone-draft-cache-learn! c 42 777)
        (check (mcone-draft-cache-predict c 42 99) => 777))
      ;; Root 0 is penalized by recent history; root 2 wins cleanly via `mcone-score-best-root`
      (let ((cout (s32vector 10 20 30 40))
            (vout (f32vector 5.0 4.0 6.0 3.0)))
        (check (mcone-score-best-root '(100 200 300 400) '(10.0 9.0 9.5 8.0) cout vout '(100 10) 0.5 2.0)
               => 2)))

    (test-case "native-lean4-ffi-8bit-certification-and-adversarial-rejections"
      (let ((gen (.@ MconeSpeculativeDepth2Policy. genesis-digest))
            (fm  (.@ MconeSpeculativeDepth2Policy. cert-mask)))
        (let-values (((ok0 cm0 d0)
                      (mcone-certify-speculative-round
                        0 4 4 8 #t 0 #t #f #t 0 0 0 0 2 #f 150 0 #t #t 20 2 22 0 1 gen)))
          (check ok0 => #t) (check cm0 => fm) (check (> (string-length d0) 0) => #t)
          (let-values (((ok1 cm1 d1)
                        (mcone-certify-speculative-round
                          1 4 4 8 #t 0 #t #t #t 0 0 0 0 2 #f 150 0 #t #f 22 1 23 0 2 d0)))
            (check ok1 => #t) (check cm1 => fm) (check (not (string=? d1 d0)) => #t))
          ;; 6 adversarial rejections
          (let-values (((r1 _c1 _d1) (mcone-certify-speculative-round 0 5 5 10 #t 0 #t #f #t 0 0 0 0 2 #f 150 0 #t #t 20 2 22 0 0 d0)))
            (check r1 => #f))
          (let-values (((r2 _c2 _d2) (mcone-certify-speculative-round 0 4 4 8 #t 1 #t #f #t 0 0 0 0 2 #f 150 0 #t #t 20 2 22 0 0 d0)))
            (check r2 => #f))
          (let-values (((r3 _c3 _d3) (mcone-certify-speculative-round 1 4 4 8 #t 0 #t #t #t 1 0 0 0 2 #f 150 0 #t #t 22 2 24 0 0 d0)))
            (check r3 => #f))
          (let-values (((r4 _c4 _d4) (mcone-certify-speculative-round 1 4 4 8 #t 0 #t #t #t 0 0 0 0 2 #f 150 0 #t #f 22 2 24 0 0 d0)))
            (check r4 => #f))
          (let-values (((r5 _c5 _d5) (mcone-certify-speculative-round 1 4 4 8 #t 0 #t #t #t 0 0 0 0 2 #f 150 0 #t #t 22 2 24 2 0 d0)))
            (check r5 => #f))
          (let-values (((r6 _c6 _d6) (mcone-certify-speculative-round 1 4 4 8 #t 0 #t #t #t 0 0 0 1 2 #t 150 2 #t #t 22 2 24 0 0 d0)))
            (check r6 => #f))
          ;; Adaptive depth-4 certification (`committed-len = 4 <= max-prefix-depth = 4`)
          (let-values (((ok4 cm4 d4)
                        (mcone-certify-speculative-round
                          2 4 4 8 #t 0 #t #t #t 0 0 0 0 2 #f 150 0 #t #t 24 4 28 0 0 d0
                          policy: MconeAdaptiveTreePolicy. max-prefix-depth: 4)))
            (check ok4 => #t) (check cm4 => fm) (check (> (string-length d4) 0) => #t))
          ;; Reject overcommitting beyond `max-prefix-depth`
          (let-values (((r7 _c7 _d7)
                        (mcone-certify-speculative-round
                          2 4 4 8 #t 0 #t #t #t 0 0 0 0 2 #f 150 0 #t #t 24 5 29 0 0 d0
                          policy: MconeAdaptiveTreePolicy. max-prefix-depth: 4)))
            (check r7 => #f)))))

    (test-case "hierarchical-draft-predictor-and-all-node-wave-learning"
      (let ((ds (new-mcone-draft-state)))
        (mcone-draft-seed-tokens! ds '(10 20 30 40 50 60))
        ;; 4-gram hit: (10 20 30) -> 40
        (let-values (((p1 s1) (mcone-draft-predict-next ds 10 20 30)))
          (check p1 => 40) (check s1 => 'quad))
        ;; Trigram hit when p2 differs: (99 20 30) -> 40
        (let-values (((p2 s2) (mcone-draft-predict-next ds 99 20 30)))
          (check p2 => 40) (check s2 => 'tri))
        ;; Multi-step chain rollout from (10, 20, 30) -> (40 50 60)
        (check (mcone-draft-propose-chain ds 10 20 30 3) => '(40 50 60))
        ;; Multi-candidate bigram fan-out keeps 2 distinct recent candidates
        (mcone-draft-learn-transition! ds -1 -1 30 44)
        (check (mcone-draft-propose-fanout ds -1 -1 30 99) => '(44 40))
        ;; All-node wave learning ingests all 4 roots in 1 wave
        (let ((ntoks (s32vector 100 200 300 400))
              (npars (s32vector -1 -1 -1 -1))
              (cout  (s32vector 101 201 301 401)))
          (mcone-draft-learn-wave! ds 10 20 ntoks npars cout 4)
          (check (mcone-draft-state-wave-learned ds) => 4)
          (let-values (((p3 _s3) (mcone-draft-predict-next ds 10 20 300)))
            (check p3 => 301)))))

    (test-case "entropy-adaptive-deep-spine-and-fanout-tree-verification"
      (let ((ds (new-mcone-draft-state))
            (rf-pol (.cc MconeAdaptiveTreePolicy. leading-spine?: #f)))
        (mcone-draft-seed-tokens! ds '(1 2 10 11 12 13))
        ;; High margin (3.5 >= 2.5) -> root-first deep-spine depth 4 inside <= 8 Hybrid-GDN slots
        (let-values (((ok? plan)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(9.5 6.0 5.0 4.0) 3.5 1 2 ds 24 256 #t
                        policy: rf-pol)))
          (check ok? => #t)
          (check (mcone-adaptive-tree-plan-mode-tag plan) => 'adaptive-deep-spine)
          (check (mcone-adaptive-tree-plan-root-count plan) => 4)
          (check (mcone-adaptive-tree-plan-primary-depth plan) => 4)
          (check (<= (mcone-adaptive-tree-plan-total-nodes plan) 8) => #t)
          (check (mcone-adaptive-tree-plan-cross-bits plan) => 0)
          ;; Full 4-token chain match: cout[0]=11, cout[4]=12, cout[5]=13, cout[6]=14
          (let ((cout (s32vector 11 21 31 41 12 13 14 22)))
            (let-values (((acc ptoks leaf nxt) (mcone-verify-winning-subtree-prefix plan 0 cout)))
              (check acc => '(0 4 5 6))
              (check ptoks => '(10 11 12 13))
              (check leaf => 6)
              (check nxt => 14)
              (let-values (((pok? nacc ncmp?) (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan) acc 24)))
                (check pok? => #t) (check nacc => 4) (check ncmp? => #t))))
          ;; Partial 2-token prefix match when depth-2 mismatches: cout[4]=999
          (let ((cout2 (s32vector 11 21 31 41 999 13 14 22)))
            (let-values (((acc2 ptoks2 leaf2 nxt2) (mcone-verify-winning-subtree-prefix plan 0 cout2)))
              (check acc2 => '(0 4))
              (check ptoks2 => '(10 11))
              (check leaf2 => 4)
              (check nxt2 => 999))))
        ;; Medium margin (1.5 in [1.2, 2.5)) -> 2-candidate fan-out under root 0
        (mcone-draft-learn-transition! ds -1 -1 10 99)
        (let-values (((okf planf)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(7.5 6.0 5.0 4.0) 1.5 -1 -1 ds 24 256 #t
                        policy: rf-pol)))
          (check okf => #t)
          (check (mcone-adaptive-tree-plan-mode-tag planf) => 'adaptive-fanout)
          (check (mcone-adaptive-tree-plan-primary-fanout planf) => 2)
          (check (mcone-adaptive-tree-plan-cross-bits planf) => 0)
          ;; Root 0 predicts 2nd fan-out child (11) -> still hits and commits 2 tokens!
          (let ((coutf (s32vector 11 21 31 41 88 77 66 55)))
            (let-values (((accf ptoksf _lf nxtf) (mcone-verify-winning-subtree-prefix planf 0 coutf)))
              (check (length accf) => 2)
              (check ptoksf => '(10 11))
              (check nxtf => 77))))))

    (test-case "leading-spine-zero-compaction-and-secondary-draft-learning"
      (let ((ds (new-mcone-draft-state)))
        (mcone-draft-seed-tokens! ds '(1 2 10 11 12 13))
        ;; Default `MconeAdaptiveTreePolicy.` (`leading-spine?: #t`):
        ;; primary spine occupies contiguous [0, 1, 2, 3], competing roots at [4, 5, 6]
        (let-values (((ok? plan)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(9.5 6.0 5.0 4.0) 3.5 1 2 ds 24 256 #t
                        policy: MconeAdaptiveTreePolicy.)))
          (check ok? => #t)
          (check (mcone-adaptive-tree-plan-root-indices plan) => '(0 4 5 6))
          (check (mcone-adaptive-tree-plan-primary-depth plan) => 4)
          (check (mcone-adaptive-tree-plan-cross-bits plan) => 0)
          ;; Full 4-token leading-spine hit => acc='(0 1 2 3) => ZERO compaction!
          (let ((cout (s32vector 11 12 13 14 21 31 41 22)))
            (let-values (((acc ptoks leaf nxt) (mcone-verify-winning-subtree-prefix plan 0 cout)))
              (check acc => '(0 1 2 3))
              (check ptoks => '(10 11 12 13))
              (check leaf => 3)
              (check nxt => 14)
              (let-values (((pok? nacc ncmp?) (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan) acc 24)))
                (check pok? => #t) (check nacc => 4) (check ncmp? => #f))))
          ;; Competing root 1 (at slot 4) wins => MANDATORY compaction!
          (let ((coutc (s32vector 99 12 13 14 22 31 41 88)))
            (let-values (((acc ptoks leaf nxt) (mcone-verify-winning-subtree-prefix plan 1 coutc)))
              (check (car acc) => 4)
              (check (car ptoks) => 20)
              (let-values (((pok? nacc ncmp?) (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan) acc 24)))
                (check pok? => #t) (check ncmp? => #t)))))
        ;; Balanced depth-2 leading spine: (r0, c0) at (0, 1) => `needs-compact? = #f`!
        (let-values (((okb planb)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(7.0 6.5 6.0 5.5) 0.5 1 2 ds 24 256 #t
                        policy: MconeAdaptiveTreePolicy.)))
          (check okb => #t)
          (check (mcone-adaptive-tree-plan-root-indices planb) => '(0 2 3 4))
          (check (mcone-adaptive-tree-plan-cross-bits planb) => 0)
          (let ((coutb (s32vector 11 99 21 31 41 51 61 71)))
            (let-values (((acc ptoks leaf nxt) (mcone-verify-winning-subtree-prefix planb 0 coutb)))
              (check acc => '(0 1))
              (check ptoks => '(10 11))
              (let-values (((pok? nacc ncmp?) (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st planb) acc 24)))
                (check pok? => #t) (check nacc => 2) (check ncmp? => #f)))))
        ;; Pluggable `spine-draft-fn:` populates leading spine `(0 1 2 3)` even on low margin
        (let-values (((oks plans)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(7.0 6.5 6.0 5.5) 0.3 -1 -1 ds 24 256 #t
                        policy: MconeAdaptiveTreePolicy.
                        spine-draft-fn: (lambda (_r0 _m _p2 _p1 _mg) '(77 88 99)))))
          (check oks => #t)
          (check (mcone-adaptive-tree-plan-primary-depth plans) => 4)
          (check (mcone-adaptive-tree-plan-root-indices plans) => '(0 4 5 6))
          (check (s32vector-ref (mcone-adaptive-tree-plan-node-tokens plans) 1) => 77)
          (check (s32vector-ref (mcone-adaptive-tree-plan-node-tokens plans) 2) => 88)
          (check (s32vector-ref (mcone-adaptive-tree-plan-node-tokens plans) 3) => 99))
        ;; Distinct secondary draft learning never overwrites primary
        (mcone-draft-learn-transition! ds -1 -1 500 501)
        (mcone-draft-learn-secondary! ds 500 501)
        (check (mcone-draft-propose-fanout ds -1 -1 500 999) => '(501 999))
        (mcone-draft-learn-secondary! ds 500 502)
        (check (mcone-draft-propose-fanout ds -1 -1 500 999) => '(501 502))))

    (test-case "confidence-adaptive-neural-spine-horizon-depth7-and-zero-compaction"
      (check (mcone-policy-valid? MconeNeuralSpinePolicy.) => #t)
      (check (mcone-policy-depth-cap MconeAdaptiveTreePolicy. #t) => 4)
      (check (mcone-policy-depth-cap MconeNeuralSpinePolicy. #t) => 7)
      (check (mcone-policy-depth-cap MconeNeuralSpinePolicy. #f) => 12)
      ;; High confidence + healthy EWMA -> expands up to depth 7 on Hybrid-GDN (leaving K = 2)
      (check (mcone-neural-spine-horizon-budget #t 8500 3200 6000 6) => 7)
      ;; Balanced regime -> caps at depth 5 (preserving all K = 4 roots on Hybrid-GDN)
      (check (mcone-neural-spine-horizon-budget #t 5500 1800 4000 6) => 5)
      ;; Uncertain regime -> guards at depth <= 4
      (check (mcone-neural-spine-horizon-budget #t 3000 900 2000 6) => 4)
      ;; Build deep depth-7 leading-spine plan inside 8-slot Hybrid-GDN cap
      (let ((ds (new-mcone-draft-state)))
        (let-values (((ok? plan)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(9.5 6.0 5.0 4.0) 3.5 -1 -1 ds 32 256 #t
                        policy: MconeNeuralSpinePolicy.
                        spine-draft-fn: (lambda (_r0 _m _p2 _p1 _mg) '(11 12 13 14 15 16)))))
          (check ok? => #t)
          (check (mcone-adaptive-tree-plan-primary-depth plan) => 7)
          (check (mcone-adaptive-tree-plan-root-count plan) => 2)
          (check (mcone-adaptive-tree-plan-root-indices plan) => '(0 7))
          (check (mcone-adaptive-tree-plan-total-nodes plan) => 8)
          (check (mcone-adaptive-tree-plan-cross-bits plan) => 0)
          ;; Full 7-token leading-spine hit -> acc = '(0 1 2 3 4 5 6), needs-compact? = #f!
          (let ((cout (s32vector 11 12 13 14 15 16 17 21)))
            (let-values (((acc ptoks leaf nxt) (mcone-verify-winning-subtree-prefix plan 0 cout)))
              (check acc => '(0 1 2 3 4 5 6))
              (check ptoks => '(10 11 12 13 14 15 16))
              (check leaf => 6)
              (check nxt => 17)
              (let-values (((pok? nacc ncmp?)
                            (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan) acc 32)))
                (check pok? => #t) (check nacc => 7) (check ncmp? => #f))))
          ;; Native Lean 4 round certification admits 7-token commit under MconeNeuralSpinePolicy.
          (let-values (((cok7 _m7 _d7)
                        (mcone-certify-speculative-round
                          0 2 2 8 #t 0 #t #f #t 0 0 0 0 0 #f 150 0 #t #t 32 7 39 0 0 "gen"
                          policy: MconeNeuralSpinePolicy. max-prefix-depth: 7))
                       ((cok-rej _mr _dr)
                        (mcone-certify-speculative-round
                          0 2 2 8 #t 0 #t #f #t 0 0 0 0 0 #f 150 0 #t #t 32 7 39 0 0 "gen"
                          policy: MconeAdaptiveTreePolicy. max-prefix-depth: 7)))
            (check cok7 => #t)
            (check cok-rej => #f)))))

    (test-case "unboxed-threshold-pruned-topk-bit-exact-equivalence"
      (let ((vals (f32vector -3.5 1.2 4.8 4.8 9.1 2.0 9.1 7.3 -0.1 8.5 7.3 10.2 3.3))
            (idxs (u32vector   10  20  30  31  40  50  40  60   70  80  60   90  10))
            (bt   (make-s32vector 16 -1))
            (bv   (make-f32vector 16 -1.0e30)))
        (for-each
         (lambda (excl)
           (let-values (((ok-r ts-r vs-r mg-r) (mtl-graph-select-topk-from-blocks vals idxs 13 200 4 excl))
                        ((ok-f ts-f vs-f mg-f) (mcone-select-topk-unboxed! vals idxs 13 200 4 excl bt bv)))
             (check ok-f => ok-r)
             (check ts-f => ts-r)
             (check vs-f => vs-r)
             (check (fl= mg-f mg-r) => #t)))
         (list '() '(90) '(40 80)))))

    (test-case "shannon-ewma-calibrator-bounded-regimes-and-workspace-reuse"
      ;; Bounded integer/bps EWMA closure on [0, 10000]
      (check (mcone-ewma-update-bps 0 0 3000) => 0)
      (check (mcone-ewma-update-bps 10000 10000 3000) => 10000)
      (check (mcone-ewma-update-bps 4000 10000 3000) => 5800)
      (let ((cal (new-mcone-calibrator-state)))
        (check (mcone-calibrator-regime cal) => 'balanced-adaptive)
        ;; High acceptance shifts to aggressive-deep (lower deep threshold, full depth)
        (mcone-calibrator-observe! cal 4 'adaptive-deep-spine)
        (check (mcone-calibrator-regime cal) => 'aggressive-deep)
        (let ((p-hi (mcone-calibrator-effective-policy cal MconeAdaptiveTreePolicy. #t)))
          (check (fl<= (.@ p-hi deep-margin-thresh) 1.8) => #t)
          (check (fx= (.@ p-hi max-spec-depth) 4) => #t))
        ;; Consecutive misses shift to fanout-guard (higher deep threshold, lower fanout, depth <= 3)
        (for-each (lambda (_) (mcone-calibrator-observe! cal 1 'adaptive-deep-spine)) '(1 2 3 4))
        (check (mcone-calibrator-regime cal) => 'fanout-guard)
        (let ((p-lo (mcone-calibrator-effective-policy cal MconeAdaptiveTreePolicy. #t)))
          (check (fl>= (.@ p-lo deep-margin-thresh) 3.8) => #t)
          (check (fl<= (.@ p-lo fanout-margin-thresh) 0.6) => #t)
          (check (fx<= (.@ p-lo max-spec-depth) 3) => #t)))
      ;; Dirty workspace `rof-buf` and `sm-buf` cleared cleanly with `cross-bits == 0`
      (let ((ds  (new-mcone-draft-state))
            (rof (make-s32vector 16 7))
            (sm  (make-u64vector 16 #xFFFFFFFF)))
        (mcone-draft-seed-tokens! ds '(1 2 10 11 12 13))
        (let-values (((ok? plan)
                      (mcone-build-adaptive-tree-plan
                        '(10 20 30 40) '(9.5 6.0 5.0 4.0) 3.5 1 2 ds 24 256 #t
                        policy: MconeAdaptiveTreePolicy. rof-buf: rof sm-buf: sm)))
          (check ok? => #t)
          (check (mcone-adaptive-tree-plan-cross-bits plan) => 0)))
      ;; Stream state initialization, reset & stats
      (let ((st (new-mcone-stream-state seed-tokens: '(10 20 30 40))))
        (check (mcone-stream-state? st) => #t)
        (check (mcone-stream-contiguous? st #f) => #f)
        (check (hash-ref (mcone-stream-stats st) "turns_executed") => 0)
        (mcone-stream-reset! st seed-tokens: '(5 6 7))
        (check (mcone-stream-state-rolling-history st) => '(5 6 7))))

    (test-case "dark-slot-neural-fork-grafting-preserves-zero-compact-and-rescues-misses"
      ;; 1. Extract Top-2 dark-slot forks from DFlash host-toks & host-meta
      (let ((ht (make-u32vector 16 0))
            (hm (make-f32vector 32 0.0)))
        ;; depth 1: top1=11 (p1=0.55), top2=91 (p2=0.28)
        (u32vector-set! ht 2 11) (u32vector-set! ht 3 91)
        (f32vector-set! hm 4 0.55) (f32vector-set! hm 5 0.28)
        ;; depth 2: top1=12 (p1=0.60), top2=92 (p2=0.22)
        (u32vector-set! ht 4 12) (u32vector-set! ht 5 92)
        (f32vector-set! hm 8 0.60) (f32vector-set! hm 9 0.22)
        ;; D = 5 (chain len 4) on 8-slot GDN: spare = 8 - 5 - 1 = 2 -> extracts both (0 . 91) & (1 . 92)
        (check (mcone-neural-spine-extract-forks ht hm '(11 12 13 14) 8 policy: MconeNeuralSpinePolicy.)
               => '((0 . 91) (1 . 92)))
        ;; D = 6 (chain len 5): spare = 1 -> extracts only (0 . 91)
        (check (mcone-neural-spine-extract-forks ht hm '(11 12 13 14 15) 8 policy: MconeNeuralSpinePolicy.)
               => '((0 . 91)))
        ;; D = 7 (chain len 6): spare = 0 -> extracts '() so competing root r_1 is strictly reserved
        (check (mcone-neural-spine-extract-forks ht hm '(11 12 13 14 15 16) 8 policy: MconeNeuralSpinePolicy.)
               => '())
        ;; Duplicate sibling (alt == primary) is rejected
        (u32vector-set! ht 3 11)
        (check (mcone-neural-spine-extract-forks ht hm '(11 12 13 14) 8 policy: MconeNeuralSpinePolicy.)
               => '((1 . 92))))
      ;; 2. Competing-roots-first true dark-slot fork grafting (`D = 4`, `K = 4`):
      ;;    slots 0..3 = leading spine, 4..6 = competing roots (K=4 preserved!), 7 = fork 91 (par=0)
      (let-values (((ok? plan)
                    (mcone-build-adaptive-tree-plan
                      '(10 20 30 40) '(9.0 6.0 5.0 4.0) 1.0 1 2 (new-mcone-draft-state) 24 256 #t
                      policy: MconeNeuralSpinePolicy.
                      spine-draft-fn: (lambda (_r0 _m _p2 _p1 _mg)
                                        (vector '(11 12 13) '((0 . 91) (1 . 92)))))))
        (check ok? => #t)
        (check (mcone-adaptive-tree-plan-primary-depth plan) => 4)
        (check (mcone-adaptive-tree-plan-primary-fanout plan) => 2)
        (check (mcone-adaptive-tree-plan-root-count plan) => 4)
        (check (mcone-adaptive-tree-plan-total-nodes plan) => 8)
        (check (mcone-adaptive-tree-plan-cross-bits plan) => 0)
        (check (mcone-adaptive-tree-plan-root-indices plan) => '(0 4 5 6))
        (let ((toks (mcone-adaptive-tree-plan-node-tokens plan))
              (pars (mcone-adaptive-tree-plan-node-parents plan)))
          (check (s32vector-ref toks 4) => 20) (check (s32vector-ref pars 4) => -1)
          (check (s32vector-ref toks 7) => 91) (check (s32vector-ref pars 7) => 0))
        ;; Case A: Primary spine hit (0 1 2) -> needs-compact? = #f
        (let ((cout-prim (s32vector 11 12 999 0 0 0 0 0)))
          (let-values (((acc _ct _fr _nt) (mcone-verify-winning-subtree-prefix plan 0 cout-prim)))
            (check acc => '(0 1 2))
            (let-values (((pok? na ncmp?)
                          (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan) acc 24)))
              (check pok? => #t) (check na => 3) (check ncmp? => #f))))
        ;; Case B: Depth-1 miss rescued by neural fork 91 at true dark slot 7 -> acc = (0 7), needs-compact? = #t
        (let ((cout-f1 (s32vector 91 0 0 0 0 0 0 777)))
          (let-values (((acc ctoks frow nt) (mcone-verify-winning-subtree-prefix plan 0 cout-f1)))
            (check acc => '(0 7)) (check ctoks => '(10 91)) (check frow => 7) (check nt => 777)
            (let-values (((pok? na ncmp?)
                          (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan) acc 24)))
              (check pok? => #t) (check na => 2) (check ncmp? => #t))
            (let-values (((cok? rcm _dig)
                          (mcone-certify-speculative-round
                            0 4 4 8 #t 0 #t #f #t 0 0 0 0 2 #f 150 0 #t #t 24 2 26 0 0 "gen"
                            policy: MconeNeuralSpinePolicy. max-prefix-depth: 4)))
              (check cok? => #t) (check rcm => #xFF)))))
      ;; 3. Two-fork dark-slot grafting when K = 2 (`D = 5`, slot 5 = r_1, slots 6..7 = forks 91, 92)
      (let-values (((ok2? plan2)
                    (mcone-build-adaptive-tree-plan
                      '(10 20) '(9.0 6.0) 2.0 1 2 (new-mcone-draft-state) 24 256 #t
                      policy: MconeNeuralSpinePolicy.
                      spine-draft-fn: (lambda (_r0 _m _p2 _p1 _mg)
                                        (vector '(11 12 13 14) '((0 . 91) (1 . 92)))))))
        (check ok2? => #t)
        (check (mcone-adaptive-tree-plan-root-count plan2) => 2)
        (check (mcone-adaptive-tree-plan-root-indices plan2) => '(0 5))
        (check (mcone-adaptive-tree-plan-cross-bits plan2) => 0)
        (let ((cout-f2 (s32vector 11 92 0 0 0 0 0 888)))
          (let-values (((acc ctoks frow nt) (mcone-verify-winning-subtree-prefix plan2 0 cout-f2)))
            (check acc => '(0 1 7)) (check ctoks => '(10 11 92)) (check frow => 7) (check nt => 888)
            (let-values (((pok? na ncmp?)
                          (mcone-prepare-adaptive-promotion! (mcone-adaptive-tree-plan-st plan2) acc 24)))
              (check pok? => #t) (check na => 3) (check ncmp? => #t))))))

    (test-case "session-coherent-resync-classifier-and-adaptive-root-compression"
      ;; 1. All 5 regimes of `mcone-neural-spine-sync-action`
      ;; Contiguous same-owner aligned non-external -> 'noop (0 GPU work, prefetch preserved)
      (check (mcone-neural-spine-sync-action #t #f #t 0 123 123) => 'noop)
      ;; External epoch shift on equal pos -> never 'noop
      (check (mcone-neural-spine-sync-action #t #t #t 0 114 114) => 'rollback-prefix)
      ;; Unsynced cross-session switch unconditionally purges regardless of pos ordering
      (check (mcone-neural-spine-sync-action #f #f #f 0 152 114) => 'purge-reset)
      (check (mcone-neural-spine-sync-action #f #f #f 0 114 114) => 'purge-reset)
      (check (mcone-neural-spine-sync-action #f #f #f 0 109 114) => 'purge-reset)
      ;; Fresh external prefill trailing-chunk grounding
      (check (mcone-neural-spine-sync-action #f #t #f 0 64 114) => 'sync-prefill)
      (check (mcone-neural-spine-sync-action #t #t #f 0 0 50) => 'sync-prefill)
      ;; Same-owner lineage rollback within [df-base .. df-abs] preserves valid prefix
      (check (mcone-neural-spine-sync-action #t #f #f 0 152 114) => 'rollback-prefix)
      (check (mcone-neural-spine-sync-action #t #f #f 32 128 64) => 'rollback-prefix)
      ;; Rollback below df-base must purge-reset
      (check (mcone-neural-spine-sync-action #t #f #f 64 128 32) => 'purge-reset)
      ;; 2. Parametric margin-adaptive competing-root compression
      (check (mcone-adaptive-root-width 4 2 8 5 3200 2500 2 #t) => 2)
      (check (mcone-adaptive-root-width 4 2 8 5 3200 2500 1 #t) => 3)
      (check (mcone-adaptive-root-width 4 2 8 5 1800 2500 2 #t) => 4)
      (check (mcone-adaptive-root-width 4 2 8 5 3200 2500 0 #t) => 4)
      (check (mcone-adaptive-root-width 4 2 8 5 3200 2500 2 #f) => 4)
      (check (mcone-adaptive-root-width 4 2 8 6 3200 2500 1 #t) => 2)
      (check (mcone-adaptive-root-width 4 2 8 5 3200 2500 5 #t) => 2)
      (check (mcone-adaptive-root-width 8 2 16 10 3200 2500 2 #t) => 5)
      ;; 3. High-margin D=5, K=4 wave reclaims 2 tail roots for validated neural forks;
      ;;    low-margin D=5, K=4 wave keeps all K=4 competing roots intact.
      (let-values (((ok-hi? p-hi)
                    (mcone-build-adaptive-tree-plan
                      '(10 20 30 40) '(9.5 6.0 5.0 4.0) 3.5 1 2 (new-mcone-draft-state) 24 256 #t
                      policy: MconeNeuralSpinePolicy.
                      spine-draft-fn: (lambda (_r0 _m _p2 _p1 _mg)
                                        (vector '(11 12 13 14) '((0 . 91) (1 . 92)))))))
        (check ok-hi? => #t)
        (check (mcone-adaptive-tree-plan-primary-depth p-hi) => 5)
        (check (mcone-adaptive-tree-plan-root-count p-hi) => 2)
        (check (mcone-adaptive-tree-plan-root-indices p-hi) => '(0 5))
        (check (mcone-adaptive-tree-plan-total-nodes p-hi) => 8)
        (check (mcone-adaptive-tree-plan-cross-bits p-hi) => 0)
        (let ((toks (mcone-adaptive-tree-plan-node-tokens p-hi)))
          (check (s32vector-ref toks 6) => 91)
          (check (s32vector-ref toks 7) => 92)))
      (let-values (((ok-lo? p-lo)
                    (mcone-build-adaptive-tree-plan
                      '(10 20 30 40) '(9.5 7.7 5.0 4.0) 1.8 1 2 (new-mcone-draft-state) 24 256 #t
                      policy: MconeNeuralSpinePolicy.
                      spine-draft-fn: (lambda (_r0 _m _p2 _p1 _mg)
                                        (vector '(11 12 13 14) '((0 . 91) (1 . 92)))))))
        (check ok-lo? => #t)
        (check (mcone-adaptive-tree-plan-primary-depth p-lo) => 5)
        (check (mcone-adaptive-tree-plan-root-count p-lo) => 4)
        (check (mcone-adaptive-tree-plan-root-indices p-lo) => '(0 5 6 7))
        (check (mcone-adaptive-tree-plan-cross-bits p-lo) => 0)))))
