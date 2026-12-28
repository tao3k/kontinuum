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
        :tao3k/kontinuum/models/mtl-graph/features/mcone/interface)

(export mcone-speculative-multi-root-pbt-test)

(def mcone-speculative-multi-root-pbt-test
  (test-suite "mcone-speculative-multi-root-pbt"

    (test-case "yuanxu-feature-poo-prototypes-and-stdlib-func-helpers"
      (check (mcone-types-sealed?) => #t)
      (check (mcone-objects-sealed?) => #t)
      (check (object? Feature) => #t)
      (check (.@ Feature identity) => 'mcone)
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
            (check r6 => #f)))))))
