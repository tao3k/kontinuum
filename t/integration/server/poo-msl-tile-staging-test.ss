;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit & Live Apple Silicon Metal Verification for ADR-0053
;;; (Stage III): Algebraic 4-Axis MSL Tile Staging (`D x A x E x T`), Static
;;; 32 KiB TG SRAM & Audit0ULP AST Custody, Live `Q4_0 8x64 AMX` 0-ULP GPU
;;; Parity (`memcmp == 0`), Negative Mutant Rejection & Live Atomic PSO Promotion.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/runtime/evolution/device-eval-bridge
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging)

(export poo-msl-tile-staging-test)

(def poo-msl-tile-staging-test
  (test-suite "ADR-0053 Stage III: Algebraic 4-Axis MSL Tile Staging & Live Q4_0 AMX 0-ULP"
    (test-case "All 60 (5 Dequant x 3 Accum x 4 Epilogue) compositions synthesize cleanly within 32 KiB SRAM"
      (let* ((all60 (all-algebraic-tile-combinations 'apple8-m2pro 512))
             (digests (make-hash-table)))
        (check (length all60) => 60)
        (for-each
          (lambda (k)
            (using (sk k :- staged-msl-kernel)
              (check (fx> (string-length sk.msl-source) 200) => #t)
              (check (fx<= sk.param1 +apple-max-tg-sram-bytes+) => #t)
              (check (msl-sexpr-audit-0ulp-clean? sk.sexpr-ir) => #t)
              (hash-put! digests sk.digest-hex #t)))
          all60)
        ;; Every (D x A x E) combination produces a unique canonical FNV-64 digest.
        (check (hash-length digests) => 60)))

    (test-case "Static pre-compile gates fail closed on unaligned dim, >32 KiB SRAM & fast:: AST injection"
      (let* ((deq (lookup-tile-dequant 'q4_0))
             (acc (lookup-tile-accum 'amx-8x64))
             (epi (lookup-tile-epilogue 'identity))
             (tgt (lookup-tile-target 'apple8-m2pro))
             (v-unaligned (validate-tile-composition deq acc epi tgt 63 #t))
             ;; Construct an oversized tile (BM=64, BN=256, BK=64) exceeding 32 KiB TG SRAM.
             (huge-acc (make-tile-accum-desc 'huge "huge" 64 256 64 4 128 #t))
             (v-sram   (validate-tile-composition deq huge-acc epi tgt 512 #t))
             ;; Construct a non-0ULP epilogue violating Audit0ULP custody.
             (fast-epi (make-tile-epilogue-desc 'fast "fast" #f (lambda (v) v)))
             (v-cust   (validate-tile-composition deq acc fast-epi tgt 512 #t)))
        (check (tile-validation-ok? v-unaligned) => #f)
        (check (tile-validation-reason v-unaligned) => 'unaligned-dim)
        (check (tile-validation-ok? v-sram) => #f)
        (check (tile-validation-reason v-sram) => 'sram-budget-exceeded)
        (check (fx> (tile-validation-sram-bytes v-sram) +apple-max-tg-sram-bytes+) => #t)
        (check (tile-validation-ok? v-cust) => #f)
        (check (tile-validation-reason v-cust) => 'audit-0ulp-custody-violation)
        (check (msl-sexpr-audit-0ulp-clean? '(kernel bad () (decl float y (call fast::exp x)))) => #f)
        (check (msl-sexpr-audit-0ulp-clean? '(kernel bad () (decl simdgroup_half8x8 c0))) => #f)
        (check (msl-sexpr-audit-0ulp-clean? '(kernel "bad" () "float y = fast::exp(x);")) => #f)))

    (test-case "Live Apple Silicon Metal: ALL 60/60 pure-AST algebraic tile kernels JIT-compile cleanly, Q4_0 8x64 AMX passes memcmp==0 0-ULP, mutant fails closed & live PSO promotes"
      (when (= (c-kont-backend-available "metal") 1)
        (let* ((all60  (all-algebraic-tile-combinations 'apple8-m2pro 512))
               (k-good (compose-msl-tile-kernel 'q4_0 'amx-8x64 'identity 'apple8-m2pro 512 #t))
               (k-mut  (compose-msl-tile-negative-mutant-q4 512))
               (model  (c-kont-model-create 2 512 8 2 1024 256 16 42))
               (arena  (emmu-arena-create 128 (c-kont-model-kv-block-bytes model)))
               (eng    (c-kont-engine-create "metal" model arena 8 128)))
          (dynamic-wind
            (lambda () (void))
            (lambda ()
              ;; 0. Live Apple Metal `MTLDevice newLibraryWithSource:` JIT compile check on ALL 60/60 pure-AST tile kernels!
              (for-each
                (lambda (k)
                  (using (sk k :- staged-msl-kernel)
                    (check (c-kont-metal-verify-msl-compiles sk.msl-source sk.fn-name) => 1)))
                all60)
              ;; 1. Live GPU `memcmp == 0` 0-ULP qualification vs genesis `kont_msl_gemm_q4_0ulp_8x64`
              (check (c-kont-metal-eval-candidate-0ulp
                       "gemm_q4_0"
                       (staged-msl-kernel-msl-source k-good)
                       (staged-msl-kernel-fn-name k-good)
                       512 8)
                     => 1)
              ;; 2. Deliberate non-0ULP mutant MUST be rejected fail-closed (`rc == 0`)
              (check (c-kont-metal-eval-candidate-0ulp
                       "gemm_q4_0"
                       (staged-msl-kernel-msl-source k-mut)
                       (staged-msl-kernel-fn-name k-mut)
                       512 8)
                     => 0)
              ;; 3. End-to-end live server staging (`stage-and-promote-model-kernels!`) promotes `q4_gemm`
              ;; Reclaim the 120 transient AST/MSL token streams before entering POO slot-layout admission
              ;; so Gambit-Multicore does not trigger mid-layout copying GC under default initial heap.
              (##gc)
              (let* ((evo (make-live-evolution-engine 16 4)))
                (evolution-engine-reset-worker! evo)
                (let ((sum (stage-and-promote-model-kernels!
                             eng model evo #t ".cache/msl-staging-test-adr0053")))
                  (check (hash-get sum "algebraic_tile_combinations") => 60)
                  (check (hash-get sum "synthesized") => 10)
                  (check (hash-get sum "promoted") => 10)
                  (check (hash-get sum "rejected") => 0)
                  (check (hash-get sum "metal_pso_generation") => 10))
                (evolution-engine-reset-worker! evo)))
            (lambda ()
              (c-kont-engine-destroy eng)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy model))))))))
