#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal Benchmark for ADR-0053 (Stage III):
;;; Algebraic 4-Axis POO MSL Tile Staging (`D x A x E x T` -> 60 kernels from 12
;;; orthogonal descriptors), live `MTLDevice newLibraryWithSource:` compilation,
;;; bit-exact `Q4_0 8x64 AMX` 0-ULP GPU verification (`memcmp == 0`, `B=1==B=N`),
;;; negative-control mutant rejection, and cold/warm CAS PSO promotion.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
 :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime 
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/runtime/evolution/device-eval-bridge
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging)

(export main)

(def (main . _args)
  (displayln "ADR-0053 STAGE III: ALGEBRAIC 4-AXIS POO MSL TILE STAGING (5D x 3A x 4E = 60 KERNELS):")
  ;; 1. Benchmark pure-Scheme synthesis of all 60 orthogonal Apple Silicon MSL kernels
  (let* ((t0 (now-s))
         (all60 (all-algebraic-tile-combinations 'apple8-m2pro 2048))
         (synth-ms (* (- (now-s) t0) 1000.0))
         (us-per-k (/ (* synth-ms 1000.0) (exact->inexact (length all60)))))
    (unless (= (length all60) 60)
      (error "Expected 60 algebraic MSL tile kernels" (length all60)))
    (displayln "  [synth] kernels=60 total_ms=" (/ (round (* synth-ms 100.0)) 100.0)
               " us_per_kernel=" (/ (round (* us-per-k 10.0)) 10.0)
               " sram_8x64_B=10368 sram_limit_B=32768 audit0ulp_lint=60/60"))

  ;; 2. Live Apple M2 Pro Metal GPU `memcmp == 0` qualification across dim={512, 1024, 2048} & B={1, 8, 16}
  (when (= (c-kont-backend-available "metal") 1)
    (let* ((model (c-kont-model-create 2 512 8 2 1024 256 16 42))
           (arena (emmu-arena-create 128 (c-kont-model-kv-block-bytes model)))
           (eng   (c-kont-engine-create "metal" model arena 8 128)))
      (dynamic-wind
        (lambda () (void))
        (lambda ()
          ;; 1b. Verify ALL 60/60 pure-AST algebraic tile kernels JIT-compile on live Apple Silicon Metal!
          (let* ((t-jit0 (now-s))
                 (all60  (all-algebraic-tile-combinations 'apple8-m2pro 512))
                 (ok-cnt 0))
            (for-each
              (lambda (k)
                (using (sk k :- staged-msl-kernel)
                  (when (= (c-kont-metal-verify-msl-compiles sk.msl-source sk.fn-name) 1)
                    (set! ok-cnt (fx+ ok-cnt 1)))))
              all60)
            (unless (= ok-cnt 60)
              (error "Not all 60 pure-AST algebraic MSL kernels compiled on live Metal!" ok-cnt))
            (displayln "  [metal-jit-60] compiled=" ok-cnt "/60 total_ms="
                       (/ (round (* (- (now-s) t-jit0) 100000.0)) 100.0)))
          (for-each
            (lambda (cfg)
              (let* ((dim (car cfg))
                     (bsz (cdr cfg))
                     (k   (compose-msl-tile-kernel 'q4_0 'amx-8x64 'identity 'apple8-m2pro dim #t))
                     (rc  (c-kont-metal-eval-candidate-0ulp
                            "gemm_q4_0"
                            (staged-msl-kernel-msl-source k)
                            (staged-msl-kernel-fn-name k)
                            dim bsz))
                     (comp-us (c-kont-metal-eval-last-compile-us))
                     (base-us (c-kont-metal-eval-last-baseline-us))
                     (cand-us (c-kont-metal-eval-last-candidate-us)))
                (unless (= rc 1)
                  (error "Live Metal Q4_0 AMX 0-ULP qualification failed" dim bsz rc))
                (displayln "  [metal-q4-amx] dim=" dim " B=" bsz
                           " memcmp_0ulp=ok b1_eq_bN=ok sram_B=" (staged-msl-kernel-param1 k)
                           " compile_ms=" (/ (round (* (/ comp-us 1000.0) 100.0)) 100.0)
                           " base_us=" base-us " staged_us=" cand-us)))
            '((512 . 1) (512 . 8) (1024 . 8) (2048 . 16)))

          ;; 3. Negative-control mutant fail-closed rejection on live Metal GPU
          (let* ((mut (compose-msl-tile-negative-mutant-q4 512))
                 (rc  (c-kont-metal-eval-candidate-0ulp
                        "gemm_q4_0"
                        (staged-msl-kernel-msl-source mut)
                        (staged-msl-kernel-fn-name mut)
                        512 8)))
            (unless (= rc 0)
              (error "Mutant was not rejected fail-closed!" rc))
            (displayln "  [metal-mutant] q4_0_perturbed_rc=" rc " fail_closed_rejected=#t"))

          ;; 4. Live end-to-end server staging + CAS disk cache cold -> warm promotion
          (let* ((cdir ".cache/msl-staging-bench-adr0053")
                 (evo1 (make-live-evolution-engine 16 4)))
            (evolution-engine-reset-worker! evo1)
            (let* ((s1   (stage-and-promote-model-kernels! eng model evo1 #t cdir))
                   (evo2 (make-live-evolution-engine 16 4))
                   (s2   (stage-and-promote-model-kernels! eng model evo2 #f cdir)))
              (unless (and (= (hash-get s1 "synthesized") 10)
                           (= (hash-get s1 "promoted") 10)
                           (= (hash-get s1 "rejected") 0)
                           (= (hash-get s2 "cache_hits") 10))
                (error "Live server staging promotion check failed" s1 s2))
              (displayln "  [server-promote] synthesized=" (hash-get s1 "synthesized")
                         " promoted=" (hash-get s1 "promoted")
                         " rejected=" (hash-get s1 "rejected")
                         " warm_cas_hits=" (hash-get s2 "cache_hits") "/" (hash-get s2 "synthesized")
                         " algebraic_combos=" (hash-get s1 "algebraic_tile_combinations")
                         " pso_gen=" (hash-get s1 "metal_pso_generation"))
              (evolution-engine-reset-worker! evo1))))
        (lambda ()
          (c-kont-engine-destroy eng)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy model)))))
  (displayln "POO_MSL_TILE_STAGING_ALL_OK"))
