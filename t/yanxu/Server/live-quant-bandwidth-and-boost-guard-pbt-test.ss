;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based, Refutation & Performance-Guard Suite for Live Q4_K_M Bandwidth,
;;; B=1 Shift-Boost Zero-IOMMU Guard, Mixed-Quant Avg Slab Sizing, Bounded Pruner
;;; Overflow Cap, and OpenAI/vLLM `chat_template_kwargs.enable_thinking` Parity
;;; (`t/yanxu/Server/live-quant-bandwidth-and-boost-guard-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/macros
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
                 spec-qmm-plan spec-glu-plan)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-b1-promotion-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor
                 WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 lmhead-pruner-bounded-ovf-cap
                 slab-pool-warm-stage-amx?))

(export live-quant-bandwidth-and-boost-guard-pbt-test
        live-quant-bandwidth-and-boost-guard-spec-test)

(def (%mixed-quant-avg-slab-bytes tot-slb nl)
  (if (<= nl 0) 0 (quotient (+ tot-slb (- nl 1)) nl)))

(def (%resolve-enable-thinking req default-val)
  (let ((ctk (and (hash-table? req) (hash-get req "chat_template_kwargs"))))
    (cond
      ((and (hash-table? req) (hash-key? req "enable_thinking"))
       (let ((v (hash-get req "enable_thinking")))
         (if (boolean? v) v default-val)))
      ((and (hash-table? ctk) (hash-key? ctk "enable_thinking"))
       (let ((v (hash-get ctk "enable_thinking")))
         (if (boolean? v) v default-val)))
      (else default-val))))

(.def (LiveQuantBandwidthAndBoostGuardEngine. self [AlgorithmEngineBase.])
  feature-name: 'live-quant-bandwidth-and-boost-guard
  implementation-name: 'live-quant-bandwidth-and-boost-guard-policy
  zero-ffi?: #t
  zero-ulp-exact?: #t)

(define-algorithm-spec LiveQuantBandwidthAndBoostGuardSpec. [AlgorithmVerificationSpec.]
  (engine: LiveQuantBandwidthAndBoostGuardEngine.)
  (feature: 'live-quant-bandwidth-and-boost-guard)
  (zero-ffi?: #t)
  (zero-ulp?: #t)
  (properties
    (property "QBG-1: shift-boost NEVER bypasses B=1 zero-promote cap on active decode" (spec)
      (trials: 128) (seed: 9101)
      ((wp (gen-fixnum-range 0 8))
       (dw (gen-fixnum-range 0 64))
       (md (gen-fixnum-range 1 8)))
      (and (not (wave-gov-b1-promotion-admissible? #f 1 wp dw 0 md))
           (wave-gov-b1-promotion-admissible? #t 16 wp dw 0 md)))

    (property "QBG-2: mixed-quant ceiling average strictly covers total bytes and <= max-sum" (spec)
      (trials: 128) (seed: 9102)
      ((nl    (gen-fixnum-range 1 64))
       (n-hi  (gen-fixnum-range 0 64))
       (lo-b  (gen-fixnum-range 1000000 4000000))
       (delta (gen-fixnum-range 0 2000000)))
      (let* ((nh  (min nl n-hi))
             (nlo (- nl nh))
             (hi-b (+ lo-b delta))
             (tot (+ (* nh hi-b) (* nlo lo-b)))
             (avg (%mixed-quant-avg-slab-bytes tot nl)))
        (and (>= (* avg nl) tot)
             (<= avg hi-b))))

    (property "QBG-4: lmhead-pruner-bounded-ovf-cap is 256 iff BoundedKl greedy B in 1..4, else 0" (spec)
      (trials: 128) (seed: 9103)
      ((b     (gen-fixnum-range 1 16))
       (ex?   (gen-bool))
       (st?   (gen-bool)))
      (let ((cap (lmhead-pruner-bounded-ovf-cap b ex? st?)))
        (if (and (>= b 1) (<= b 4) (not ex?) (not st?))
          (= cap 256)
          (= cap 0))))

    (property "QBG-6: chat_template_kwargs.enable_thinking precedence holds across all combinations" (spec)
      (trials: 64) (seed: 9104)
      ((top-set? (gen-bool))
       (top-val  (gen-bool))
       (kw-set?  (gen-bool))
       (kw-val   (gen-bool))
       (def-val  (gen-bool)))
      (let ((req (make-hash-table)))
        (when top-set? (hash-put! req "enable_thinking" top-val))
        (when kw-set?
          (let ((ctk (make-hash-table)))
            (hash-put! ctk "enable_thinking" kw-val)
            (hash-put! req "chat_template_kwargs" ctk)))
        (eq? (%resolve-enable-thinking req def-val)
             (cond (top-set? top-val)
                   (kw-set?  kw-val)
                   (else     def-val))))))
  (complexity
    (complexity-law "QBG guards and tile-plan resolution are O(1)" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (and (not (wave-gov-b1-promotion-admissible? #f 1 0 n 0 3))
             (= (lmhead-pruner-bounded-ovf-cap 1 #f #f) 256)
             (= (lmhead-pruner-bounded-ovf-cap 1 #t #f) 0)))))
  (benchmarks
    (benchmark "QBG policy + Q4_K B=1 tile-plan hot path" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: () #f)
      (op: (_fx)
        (let ((qp (spec-qmm-plan 12 1))
              (gp (spec-glu-plan 12 1)))
          (and (pair? qp) (pair? gp)
               (not (wave-gov-b1-promotion-admissible? #f 1 0 10 0 3))))))))

(define-algorithm-test-suite
  live-quant-bandwidth-and-boost-guard-spec-test
  "Live Q4_K_M Bandwidth, Shift-Boost Guard & Bounded Pruner PBT + Complexity + Perf Guards"
  LiveQuantBandwidthAndBoostGuardSpec.)

(def live-quant-bandwidth-and-boost-guard-pbt-test
  (test-suite "live-quant-bandwidth-and-boost-guard-pbt"

    (test-case "RED-NEG-QBG-1: WaveExecutionGovernorSpec b1-max-promotes-per-wave blocks shift-boost IOMMU storm"
      (let ((max-b1 (.@ WaveExecutionGovernorSpec. b1-max-promotes-per-wave))
            (min-dw (.@ WaveExecutionGovernorSpec. b1-promote-min-dwaves)))
        (check (= max-b1 0) => #t)
        (check (wave-gov-b1-promotion-admissible? #f 1 0 100 max-b1 min-dw) => #f)
        (check (wave-gov-b1-promotion-admissible? #t 16 0 1 max-b1 min-dw) => #t)))

    (test-case "RED-NEG-QBG-2: Gemma-4-26B-A4B Q4_K_M mixed-quant avg slab reclaims 10.1% UMA bloat"
      (let* ((tot (+ (* 14 4336640) (* 16 3593216)))
             (avg (%mixed-quant-avg-slab-bytes tot 30)))
        (check avg => 3940148)
        (check (>= (* avg 30) tot) => #t)
        (check (< avg 4336640) => #t)))

    (test-case "RED-NEG-QBG-3: Q4_K B=1 selects 64t hoisted 2-SB/warp linear and GLU kernels"
      (check (spec-qmm-plan 12 1) => '("mg_qmm_zshift_q4_k_m1" 4 1 64 1))
      (check (spec-glu-plan 12 1) => '("mg_glu_zshift_q4_k_m1" 4 1 64 1)))

    (test-case "RED-NEG-QBG-4: pre-wired MoE skips .stage-all! and pruner ovf-cap enforces ZeroUlp fail-closed"
      (check (slab-pool-warm-stage-amx? #t #t) => #f)
      (check (lmhead-pruner-bounded-ovf-cap 1 #f #f) => 256)
      (check (lmhead-pruner-bounded-ovf-cap 1 #t #f) => 0)
      (check (lmhead-pruner-bounded-ovf-cap 1 #f #t) => 0)
      (check (lmhead-pruner-bounded-ovf-cap 8 #f #f) => 0))))
