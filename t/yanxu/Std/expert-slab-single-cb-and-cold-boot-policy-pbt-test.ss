;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Property-Based, Refutation, JSON-Contract, Complexity (`O-const`)
;;; & Performance-Guard Suite for `expert-slab-single-cb-and-cold-boot-policy`
;;; (`t/yanxu/Std/expert-slab-single-cb-and-cold-boot-policy-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .def .o .@ .+)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 ExpertSlabHotReloadDefaultSpec.
                 validate-expert-slab-hot-reload-spec!))

(export expert-slab-single-cb-and-cold-boot-policy-pbt-test
        expert-slab-single-cb-and-cold-boot-perf-spec-test)

(.def (ExpertSlabSingleCbAndColdBootEngine. self [AlgorithmEngineBase.])
  feature-name: 'expert-slab-single-cb-and-cold-boot
  implementation-name: 'expert-slab-single-cb-and-cold-boot-policy
  zero-ffi?: #t
  zero-ulp-exact?: #t)

(define-algorithm-spec ExpertSlabSingleCbAndColdBootSpec. [AlgorithmVerificationSpec.]
  (engine: ExpertSlabSingleCbAndColdBootEngine.)
  (feature: 'expert-slab-single-cb-and-cold-boot)
  (zero-ffi?: #t)
  (zero-ulp?: #t)
  (properties
    (property "R1: OS safety margin < 4096 MiB NEVER qualifies as calm headroom" (spec)
      (trials: 128) (seed: 8101)
      ((avail  (gen-fixnum-range 0 65536))
       (swps   (gen-fixnum-range 0 4))
       (pres   (gen-fixnum-range 0 2))
       (margin (gen-fixnum-range 0 4095)))
      (not (uma-expert-slab-calm-headroom? avail swps pres margin)))

    (property "R1/R2/R3: active swapout or critical pressure ALWAYS collapses adaptive budget to floor" (spec)
      (trials: 128) (seed: 8102)
      ((fl     (gen-fixnum-range 1024 8192))
       (full   (gen-fixnum-range 4096 32768))
       (avail  (gen-fixnum-range 1024 65536))
       (swps   (gen-fixnum-range 1 64))
       (margin (gen-fixnum-range 2048 8192))
       (oc     (gen-fixnum-range 0 8192)))
      (let ((b-swp (uma-expert-slab-adaptive-budget fl full avail swps 0 margin oc 0))
            (b-cr  (uma-expert-slab-adaptive-budget fl full avail 0    2 margin oc 0)))
        (and (= b-swp fl)
             (= b-cr  fl)
             (not (uma-expert-slab-prefetch-admissible? avail swps 0))
             (not (uma-expert-slab-prefetch-admissible? avail 0    2)))))

    (property "Adaptive budget is ALWAYS conserved inside [max(1, floor), max(floor, full)]" (spec)
      (trials: 200) (seed: 8103)
      ((fl     (gen-fixnum-range 1 8192))
       (full   (gen-fixnum-range 1 32768))
       (avail  (gen-fixnum-range 0 65536))
       (swps   (gen-fixnum-range 0 2))
       (pres   (gen-fixnum-range 0 2))
       (margin (gen-fixnum-range 1024 8192))
       (oc     (gen-fixnum-range 0 8192))
       (exreq  (gen-fixnum-range 0 16384)))
      (let ((b (uma-expert-slab-adaptive-budget fl full avail swps pres margin oc exreq)))
        (and (>= b fl) (<= b (max fl full)))))

    (property "R4/R7: low-cap (< 44%), recurrent GDN, closed table, or active cooldown NEVER speculates" (spec)
      (trials: 200) (seed: 8104)
      ((cap  (gen-fixnum-range 0 128))
       (E    (gen-fixnum-range 1 128))
       (cd   (gen-fixnum-range 0 6))
       (rec? (gen-bool))
       (cls? (gen-bool)))
      (let ((ok? (single-cb-speculation-admissible? cls? rec? cap E cd)))
        (if ok?
          (and (not cls?) (not rec?) (> cap 0) (= cd 0) (>= (* cap 100) (* E 44)))
          (or cls? rec? (<= cap 0) (> cd 0) (< (* cap 100) (* E 44))))))

    (property "Mode A shallow miss (L < split) demotes without burning ROI or tripping cooldown" (spec)
      (trials: 128) (seed: 8105)
      ((split (gen-fixnum-range 1 8))
       (off   (gen-fixnum-range 0 7))
       (roi   (gen-fixnum-range 0 24))
       (cc    (gen-fixnum-range 0 10)))
      (let ((mf (+ 1 (modulo off split))))
        (let-values (((ncc nroi ncd dem?) (single-cb-mode-a-outcome mf split roi cc)))
          (and (= ncc 0)
               (= nroi (min +single-cb-roi-max+ roi))
               (= ncd 0)
               dem?))))

    (property "Mode B miss ALWAYS mandates checkpointed b-x restore and bounded ROI" (spec)
      (trials: 128) (seed: 8106)
      ((mf  (gen-fixnum-range 1 32))
       (roi (gen-fixnum-range 0 24)))
      (let-values (((nroi ncd rst?) (single-cb-mode-b-block-outcome mf roi)))
        (and rst?
             (>= nroi 0) (<= nroi +single-cb-roi-max+)
             (if (<= nroi +single-cb-roi-cooldown-floor+) (= ncd +single-cb-cooldown-waves+) (= ncd 0)))))

    (property "ZeroUlpExact (>= 65536) resident-mass guard rejects ANY missing active expert" (spec)
      (trials: 128) (seed: 8107)
      ((act-k (gen-fixnum-range 1 16))
       (res-k (gen-fixnum-range 0 16))
       (kmin  (gen-fixnum-range 1 4))
       (rw    (gen-fixnum-range 0 65536))
       (tw    (gen-fixnum-range 1 65536)))
      (eq? (single-cb-gpu-hr-mass-admissible? 65536 res-k act-k kmin rw tw)
           (= res-k act-k)))

    (property "R5/R6/R9/R10: unbind order, zero-CB ticket reap, and slab-pool isolation hold universally" (spec)
      (trials: 128) (seed: 8108)
      ((zeroed? (gen-bool))
       (unbind? (gen-bool))
       (use-amx? (gen-bool))
       (slab?   (gen-bool)))
      (and (eq? (single-cb-unbind-order-safe? zeroed? unbind?) (or (not unbind?) zeroed?))
           (not (single-cb-ticket-reap-safe? 0 #t #f #t))
           (single-cb-ticket-reap-safe? 0 #t #t #t)
           (if slab?
             (and (not (slab-pool-warm-stage-amx? use-amx? #t))
                  (not (slab-pool-allow-lmhead-pruner? #t))
                  (not (slab-pool-allow-full-file-willneed? #t)))
             (and (eq? (slab-pool-warm-stage-amx? use-amx? #f) use-amx?)
                  (slab-pool-allow-lmhead-pruner? #f)
                  (slab-pool-allow-full-file-willneed? #f)))))

    (property "R11: prefill B>16 fails closed, row-floor clamped [39322,65536], ZeroUlp Top-m & ovf-cap=0" (spec)
      (trials: 128) (seed: 8109)
      ((b     (gen-fixnum-range 17 64))
       (row   (gen-fixnum-range 0 8))
       (flr   (gen-fixnum-range 0 90000))
       (fls   (gen-fixnum-range 0 90000))
       (cap   (gen-fixnum-range 64 128))
       (keptk (gen-fixnum-range 0 7))
       (ms    (gen-fixnum-range 1 8)))
      (let ((rf (single-cb-row-floor-q16 2 row flr fls)))
        (and (not (single-cb-batch-admissible? #f #f b cap 128 0))
             (= (single-cb-row-floor-q16 b row flr fls) 65536)
             (>= rf 39322) (<= rf 65536)
             (not (single-cb-topm-cutoff-compliant? 65536 keptk 8 8 3 60000 65536))
             (= (lmhead-pruner-bounded-ovf-cap 1 #t #f) 0)
             (= (lmhead-pruner-bounded-ovf-cap 1 #f #t) 0)
             (= (lmhead-pruner-bounded-ovf-cap b #f #f) 0)
             (= (lmhead-pruner-bounded-ovf-cap 4 #f #f) 256)
             (not (slab-pool-synced-pruner-admissible? #t #f cap 14800))
             (not (micro-suffix-b2-admissible? #t #f #f 4 ms))))))

  (complexity
    (complexity-law "UMA adaptive budget, Single-CB ROI gate, and GPU HR-1b check are O(1)" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (let ((b  (uma-expert-slab-adaptive-budget 4901 (+ 14400 n) (+ 14800 n) 0 0 4096 2000 0))
              (ok (single-cb-speculation-admissible? #f #f 94 128 0))
              (hr (single-cb-gpu-hr-mass-admissible? 52428 6 8 2 59000 65536)))
          (and (> b 4901) ok hr)))))

  (benchmarks
    (benchmark "UMA adaptive + Single-CB ROI + HR-1b + slab isolation hot path < 25 us/op" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: () #f)
      (op: (_fx)
        (let-values (((cc roi cd dem?) (single-cb-mode-a-outcome 0 4 8 2)))
          (and (= (uma-expert-slab-adaptive-budget 4901 14400 14800 0 0 4096 2000 0) 10704)
               (single-cb-speculation-admissible? #f #f 94 128 0)
               (= cc 3) (= roi 10) (= cd 0) (not dem?)
               (not (slab-pool-warm-stage-amx? #t #t))
               (not (natural-fork-prompt-might-enumerate? "asd"))))))
    (benchmark "zero-load Trigger A/B prose pre-filter scan (256-char prompt) < 25 us/op" (spec)
      (iters: 2000) (warmup: 200) (samples: 5)
      (max-us-per-op: 25.0)
      (setup: ()
        (make-string 256 #\a))
      (op: (s)
        (and (not (natural-fork-prompt-might-enumerate? s))
             (not (natural-fork-stream-might-have-headings? s)))))))

(define-algorithm-test-suite
  expert-slab-single-cb-and-cold-boot-perf-spec-test
  "Expert-Slab Single-CB & Cold-Boot SSOT PBT + Complexity + Perf Guards"
  ExpertSlabSingleCbAndColdBootSpec.)

(def expert-slab-single-cb-and-cold-boot-policy-pbt-test
  (test-suite "expert-slab-single-cb-and-cold-boot-policy-edge-and-json-contract"

    (test-case "L1 json-proto default spec validates and rejects tampered regressions"
      (check (eq? (validate-expert-slab-hot-reload-spec! ExpertSlabHotReloadDefaultSpec.)
                  ExpertSlabHotReloadDefaultSpec.) => #t)
      (check (.@ ExpertSlabHotReloadDefaultSpec. pool-safety-margin-mib) => 4096)
      (check (.@ ExpertSlabHotReloadDefaultSpec. single-cb-min-cap-pct) => 25)
      ;; R1 regression: margin 2560 < 4096 MUST raise contract violation!
      (check-exception
        (validate-expert-slab-hot-reload-spec!
          (.+ ExpertSlabHotReloadDefaultSpec. (.o pool-safety-margin-mib: 2560)))
        true)
      ;; R4 regression: min-cap-pct 20 < 25 MUST raise contract violation!
      (check-exception
        (validate-expert-slab-hot-reload-spec!
          (.+ ExpertSlabHotReloadDefaultSpec. (.o single-cb-min-cap-pct: 20)))
        true)
      ;; Non-positive cooldown MUST raise contract violation!
      (check-exception
        (validate-expert-slab-hot-reload-spec!
          (.+ ExpertSlabHotReloadDefaultSpec. (.o single-cb-cooldown-waves: 0)))
        true))

    (test-case "R1..R10 concrete regression counterexample matrix"
      ;; R1: 32 GiB Mac with 14.8 GiB avail, margin 2560 rejected by calm? & clamped to 4096 by budget
      (check (uma-expert-slab-calm-headroom? 14800 0 0 2560) => #f)
      (check (uma-expert-slab-adaptive-budget 4901 14400 14800 0 0 2560 2000 0) => 10704)
      ;; R2/R3: Zero 5 GiB ceiling — budget reaches 10,704 MiB (> 5,120 MiB) & unlocks burst=16
      (check (> (uma-expert-slab-adaptive-budget 4901 14400 14800 0 0 4096 2000 0) 5120) => #t)
      (check (uma-expert-slab-burst-factor 10704 4901 0 128 8) => 16)
      ;; R4: Gemma-4-26B E=128 exact threshold: cap=31 -> 3100 < 3200 (#f), cap=32 -> 3200 >= 3200 (#t)
      (check (single-cb-speculation-admissible? #f #f 31 128 0) => #f)
      (check (single-cb-speculation-admissible? #f #f 32 128 0) => #t)
      ;; R8: Plain prompts return #f (0 dlopen); lists/headings return #t
      (for-each
        (lambda (plain)
          (check (natural-fork-prompt-might-enumerate? plain) => #f))
        '("" "asd" "hello" "给我念一首诗1000字左右" "Write a Gerbil Scheme fibonacci function."))
      (for-each
        (lambda (enum-s)
          (check (natural-fork-prompt-might-enumerate? enum-s) => #t))
        '("1. A\n2. B" "1) First 2) Second" "## Heading" "- item one" "* star item" "line1\nline2"))
      ;; R9: `.kmsl` fast path requires both base & batch hits while full objects are unloaded
      (check (kmsl-fast-proxy-use-disk-cache? #f #t #t) => #t)
      (check (kmsl-fast-proxy-use-disk-cache? #f #t #f) => #f)
      (check (kmsl-fast-proxy-use-disk-cache? #t #t #t) => #f)
      ;; R11: Batch Single-CB, B1..B16 ROI, Top-m Cutoff, Synced Pruner & Micro-Suffix
      (check (.@ ExpertSlabHotReloadDefaultSpec. mono-safety-margin-mib) => 1536)
      (check (single-cb-b1-roi-admissible? 1 63 128) => #f)
      (check (single-cb-b1-roi-admissible? 1 95 128) => #f)
      (check (single-cb-b1-roi-admissible? 1 96 128) => #t)
      (check (single-cb-b1-roi-admissible? 2 32 128) => #t)
      (check (single-cb-b1-roi-admissible? 17 128 128) => #f)
      (check (bounded-kl-b1-effective-floor-q16 'zero-ulp-exact 40960) => 65536)
      (check (bounded-kl-b1-effective-floor-q16 'argmax-invariant 40960) => 52429)
      (check (bounded-kl-b1-effective-floor-q16 'bounded-kl 45430) => 39322)
      (check (bounded-kl-effective-k-min 8 40960) => 3)
      (check (bounded-kl-effective-k-min 8 52431) => 4)
      (check (slab-pool-synced-pruner-admissible? #t #t 94 14800) => #t)
      (check (slab-pool-synced-pruner-admissible? #t #f 94 14800) => #f)
      (check (micro-suffix-b2-admissible? #t #f #f 4 0) => #t)
      (check (micro-suffix-b2-admissible? #t #f #f 4 1) => #f))))
