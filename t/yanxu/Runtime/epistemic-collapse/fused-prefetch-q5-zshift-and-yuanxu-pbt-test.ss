;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Verification Suite for:
;;;   1. 1-CB Fused Async Ground + Block-Diffusion Prefetch across ALL waves (`n-acc >= 1`)
;;;      including RoPE rebase, cooldown zero-waste guard, and tap-hamming readback coherence.
;;;   2. 5-Backend Portable `Q5_0` Zero-Shift Hoisted GEMV (`M in {1, 2, 4}`) solver selection,
;;;      MSL AST emission, and bit-exact 5-bit `0x6400 - 1040` reconstruction.
;;;   3. `Yuanxu` Feature Ownership Convergence on `FullRtWorkerFeatures. jacobi-lookahead`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-stability-stepper)

(export fused-prefetch-q5-zshift-and-yuanxu-pbt-test)

(def (%q5-magic-unpack q4 h)
  (- (+ 1024 q4 (* 16 h)) 1040))

(def (%q5-ref-unpack q4 h)
  (- (+ q4 (* 16 h)) 16))

(def fused-prefetch-q5-zshift-and-yuanxu-pbt-test
  (test-suite "Fused 1-CB Ground+Diffusion Prefetch, Q5_0 Hoisted GEMV & Yuanxu Convergence"

    (test-case "1. 1-CB fused ground+diffusion admits n-acc=1..16 including rebase and rejects cooldown/veto"
      ;; Active outside cooldown: admits both n-acc=1 (pure-b1 / 1-accept spec) and n-acc=8
      (check (dflash-fused-ground-diffusion-admissible? #t #t 1 64 42 0 0 #f 32 16 1024) => #t)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 8 64 42 0 0 #f 32 16 1024) => #t)
      ;; RoPE rebase boundary (`1012 + 4 + 16 > 1024`): post-rebase `eff-ctx = 0` STILL admits 1-CB fusion
      (check (dflash-fused-ground-diffusion-admissible? #t #t 4 64 42 0 0 #f 1012 16 1024) => #t)
      ;; Active ROI cooldown or veto cooldown strictly blocks fused diffusion (zero wasted GPU work)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 1 64 42 0 0 #t 32 16 1024) => #f)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 4 64 42 0 3 #f 32 16 1024) => #f)
      ;; Pending stash > 0 or invalid anchor < 0 rejects single-chunk fusion
      (check (dflash-fused-ground-diffusion-admissible? #t #t 1 64 42 2 0 #f 32 16 1024) => #f)
      (check (dflash-fused-ground-diffusion-admissible? #t #t 1 64 -1 0 0 #f 32 16 1024) => #f))

    (test-case "2. Tap-hamming in-flight coherence: healthy skips with 0 stall, periodic drains before read"
      (check (dflash-tap-hamming-in-flight-action #f #f #t) => 'skip)
      (check (dflash-tap-hamming-in-flight-action #f #t #f) => 'skip)
      (check (dflash-tap-hamming-in-flight-action #t #f #t) => 'drain-then-read)
      (check (dflash-tap-hamming-in-flight-action #t #t #f) => 'drain-then-read)
      (check (dflash-tap-hamming-in-flight-action #f #f #f) => 'read-direct)
      (check (dflash-tap-hamming-in-flight-action #t #f #f) => 'read-direct))

    (test-case "3. Q5_0 bit-exact 0x6400-1040 identity across all 32 5-bit encodings"
      (do ((h 0 (fx+ h 1))) ((fx>= h 2))
        (do ((q4 0 (fx+ q4 1))) ((fx>= q4 16))
          (let ((w (%q5-magic-unpack q4 h))
                (r (%q5-ref-unpack q4 h)))
            (check w => r)
            (check (and (>= w -16) (<= w 15)) => #t)))))

    (test-case "4. Q5_0 zero-shift hoisted GEMV solver dispatch & portable MSL AST emission"
      ;; Gemma-4-26B ffn_down shape: Q5_0 (6), N=2816, K=2112
      (let ((p1 (spec-qmm-plan 6 1 #t 2816 2112))
            (p2 (spec-qmm-plan 6 2 #t 2816 2112))
            (p4 (spec-qmm-plan 6 4 #t 2816 2112))
            (p8 (spec-qmm-plan 6 8 #t 2816 2112)))
        (check (pair? p1) => #t)
        (check (plan-name p1) => "mg_qmm_zshift_q5_0_m1")
        (check (plan-rpt p1) => 4)
        (check (plan-tg p1) => 64)
        (check (pair? p2) => #t)
        (check (plan-name p2) => "mg_qmm_zshift_q5_0_m2")
        (check (plan-tm p2) => 2)
        (check (pair? p4) => #t)
        (check (plan-name p4) => "mg_qmm_pk_v8_f16_q5_0_w4")
        (check (pair? p8) => #t)
        (check (plan-name p8) => "mg_qmm_pk_v8_f16_q5_0_w4"))
      ;; Verify portable AST emission contains Q5_0 hoisted M=1,2 kernels
      (let* ((ast (emit-zero-shift-hoisted-tiles-ast MetalTileLowering.))
             (names (filter symbol? (map (lambda (f) (and (pair? f) (eq? (car f) 'kernel) (cadr f))) ast))))
        (check (and (memq 'mg_qmm_zshift_q5_0_m1 names) #t) => #t)
        (check (and (memq 'mg_qmm_zshift_q5_0_m2 names) #t) => #t)))

    (test-case "5. Yuanxu FullRtWorkerFeatures. jacobi-lookahead owns canonical DFlash & hoisted stability dispatch"
      (let* ((jl   (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (ds   (.@ FullRtWorkerFeatures. dynamical-stability))
             (cjkf (.@ FullRtWorkerFeatures. cjk-stability))
             (cac  (.@ FullRtWorkerFeatures. causal-anti-collapse))
             (disp (build-turn-stability-dispatch jl ds cjkf cac)))
        (check (procedure? (.@ jl dflash-engine?)) => #t)
        (check (procedure? (.@ jl dflash-create)) => #t)
        (check (procedure? (.@ jl dflash-load-safetensors!)) => #t)
        (check (procedure? (.@ jl dflash-propose-tree!)) => #t)
        (check (procedure? (.@ jl dflash-sample-tap-hamming-dist!)) => #t)
        (check (procedure? (.@ jl dflash-veto-periodic-loop!)) => #t)
        (check (procedure? (.@ jl stability-loop-evidence-sound?)) => #t)
        (check (turn-stability-dispatch? disp) => #t)
        (check (procedure? (turn-stability-dispatch-df-engine? disp)) => #t)
        (check (procedure? (turn-stability-dispatch-df-sample-tap-hamming! disp)) => #t)
        (check (procedure? (turn-stability-dispatch-df-veto-periodic-loop! disp)) => #t)
        (check (procedure? (turn-stability-dispatch-loop-evidence-sound? disp)) => #t)))))
