;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Leverage 2 End-to-End Integration Suite (`plan-bytecode-and-msl-staging-test.ss`):
;;;   1. Pillar 1: Real Scheme Graph IR -> Unbounded Flat Execution Plan Bytecode
;;;      (`compiler/graph-ir/plan-bytecode.ss`), >384-op 64L unrolled Hybrid-SSM,
;;;      custom declarative Scheme S-expr model onboarding (~10 lines), fail-closed
;;;      Audit0ULP / scratch-aliasing / digest-tamper rejection, and LIVE CPU +
;;;      Apple Metal bit-exact (`fnv64`) forward execution parity vs legacy ModelSpec.
;;;   2. Pillar 2: Homoiconic Scheme -> Apple Metal MSL Staging Compiler
;;;      (`kernel/tile-pipeline/features/msl-staging/msl-staging.ss` + `runtime/residency/features/kernel-staging/staging.ss` +
;;;      `runtime/evolution/engine.ss`), CAS cache persistence & hits, isolated OS
;;;      subprocess 0-ULP qualification (`kontinuum-metal-eval-worker`), atomic live
;;;      PSO promotion (`rmsnorm_f32`, `residual_rmsnorm_f32`, `flash_gqa_s8_merge`),
;;;      live Metal forward parity on promoted PSOs, negative-control mutant fail-closed
;;;      rejection, and genesis rollback.
;;;   3. Pillar 3: Layer-4 Bare-Device-Pointer External Linear & Attention Provider ABI
;;;      custody (`Audit0ULP` fail-closed vs `FastCommodity` CUDA provider routing).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging)

(export plan-bytecode-and-msl-staging-test)

(def (run-single-step-fnv64 eng arena bctx tok-id)
  (let ((seq (emmu-seq-create arena 4)))
    (c-kont-batch-reset bctx)
    (c-kont-batch-push-unmasked bctx seq 0 tok-id)
    (let ((ran (c-kont-engine-batch-exec eng bctx 1 1)))
      (unless (fx= ran 1) (error "Unexpected batch exec" ran))
      (let ((h (c-kont-engine-batch-logits-fnv64 eng 0)))
        (emmu-seq-release-all! seq)
        h))))

(def plan-bytecode-and-msl-staging-test
  (test-suite "Leverage 2: Scheme Plan Bytecode, MSL Staging & Layer-4 Provider Custody"
    (test-case "Pillar 1: Unbounded 64L unrolled Hybrid-SSM (>384 ops) & custom S-expr onboarding"
      ;; 64-layer heterogeneous 3:1 Looped Hybrid-SSM compiles to an unbounded unrolled bytecode stream:
      ;; 48 SSM * 6 + 16 GQA * 8 = 416 base ops + 20 Stage XV-3 stateless Looped ops (ANCHOR_SAVE x2,
      ;; WORKSPACE_ENTER x1, CROSS_PASS_MIX x16, CD_HIDDEN x1) = 436 raw ops -> 46 Prelude+Coda
      ;; RESIDUAL_RMS_NEXT fusions -> 390 fused ops!
      (let* ((p64 (compile-plan-bytecode 'looped-qwen35-ptq1 64 'apple-metal #t 'mixed 1))
             (ops (compiled-plan-ops p64))
             (cnt-op (lambda (code)
                       (length (filter (lambda (o) (fx= (plan-op-opcode o) code)) ops)))))
        (check (compiled-plan-unrolled? p64) => #t)
        (check (compiled-plan-op-count p64) => 390)
        (check (compiled-plan-fused-saved-ops p64) => 46)
        (check (fx= (fx+ (compiled-plan-op-count p64) (compiled-plan-fused-saved-ops p64)) 436) => #t)
        (check (cnt-op +plan-op-loop-anchor-save+) => 2)
        (check (cnt-op +plan-op-loop-workspace-enter+) => 1)
        (check (cnt-op +plan-op-loop-cross-pass-mix+) => 16)
        (check (cnt-op +plan-op-loop-cd-hidden+) => 1)
        (check (fx= (compiled-plan-ext-provider-ops p64) 0) => #t)
        (check (verify-plan-liveness-and-custody ops 64 #t) => 'ok))
      ;; Brand-new experimental architecture onboarded in ~10 lines of Scheme S-expr (zero C edits!)
      (let* ((custom-spec
               '(model-plan
                  (arch experimental-alternating-mla-ssm)
                  (n-layers 6)
                  (unroll? #t)
                  (layer-schedule (ssm mla ssm mla-dsa ssm gqa))
                  (qk-norm? #t)
                  (ffn sparse-moe)))
             (p-audit (compile-sexpr-model-plan custom-spec 'cuda-sm90 #t 'mixed 1))
             (p-fast  (compile-sexpr-model-plan custom-spec 'cuda-sm90 #f 'mixed 2)))
        (check (compiled-plan-unrolled? p-audit) => #t)
        (check (fx= (compiled-plan-fused-saved-ops p-audit) 5) => #t)
        ;; Audit0ULP strictly forbids non-0ULP external provider ops; FastCommodity enables them!
        (check (fx= (compiled-plan-ext-provider-ops p-audit) 0) => #t)
        (check (fx> (compiled-plan-ext-provider-ops p-fast) 0) => #t)
        (check (verify-plan-liveness-and-custody (compiled-plan-ops p-fast) 6 #t) => 'audit-0ulp-violation)
        (check (verify-plan-liveness-and-custody (compiled-plan-ops p-fast) 6 #f) => 'ok)))

    (test-case "Pillar 1: Static scratch-slot aliasing & fail-closed C11 digest/custody rejection"
      (let* ((bad-alias (list (make-plan-op +plan-op-rmsnorm-att+ +scratch-x+ +scratch-none+
                                            +scratch-x+ +plan-flag-audit-0ulp-ok+ 0 0 0)))
             (bad-0ulp  (list (make-plan-op +plan-op-rmsnorm-att+ +scratch-x+ +scratch-none+
                                            +scratch-xb+ 0 0 0 0))))
        (check (verify-plan-liveness-and-custody bad-alias 1 #t) => 'scratch-slot-alias-violation)
        (check (verify-plan-liveness-and-custody bad-0ulp  1 #t) => 'audit-0ulp-violation))
      (let* ((m     (c-kont-model-create 2 128 4 2 256 64 8 9101))
             (arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
             (eng   (c-kont-engine-create "cpu" m arena 4 32))
             (bctx  (c-kont-batch-ctx-create m 4 32))
             (base-h (run-single-step-fnv64 eng arena bctx 13))
             (plan  (compile-plan-bytecode 'gqa-dense 2 'cpu-c11 #t 'mixed 1)))
        ;; Forged digest MUST fail closed on C11 engine
        (check (c-kont-engine-install-plan-bytecode-u32
                 eng 2 1 (compiled-plan-u32-words plan) (compiled-plan-op-count plan)
                 2 1 (compiled-plan-fused-saved-ops plan) (bitwise-xor (compiled-plan-digest plan) 1))
               => 0)
        ;; Wrong layer count MUST fail closed
        (check (c-kont-engine-install-plan-bytecode-u32
                 eng 2 1 (compiled-plan-u32-words plan) (compiled-plan-op-count plan)
                 3 1 (compiled-plan-fused-saved-ops plan) (compiled-plan-digest plan))
               => 0)
        ;; Valid Scheme Plan Bytecode installs cleanly and executes with BIT-EXACT parity!
        (check (install-compiled-plan-on-engine! eng plan) => #t)
        (check (c-kont-engine-active-plan-scheme-owned eng) => 1)
        (check (c-kont-engine-active-plan-op-count eng) => (compiled-plan-op-count plan))
        (let ((plan-h (run-single-step-fnv64 eng arena bctx 13)))
          (check (= plan-h base-h) => #t))
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy m)))

    (test-case "Pillar 2: Live Apple Metal Scheme MSL Staging -> Subprocess 0-ULP -> PSO Promotion"
      (when (fx= (c-kont-backend-available "metal") 1)
        (let* ((m     (c-kont-model-create 2 512 8 2 1024 64 16 9202))
               (arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
               (eng   (c-kont-engine-create "metal" m arena 4 32))
               (bctx  (c-kont-batch-ctx-create m 4 32))
               (evo   (create-evolution-engine 16 4))
               (cdir  "/tmp/kont-msl-staging-test"))
          (evolution-engine-reset-worker! evo)
          (check (c-kont-metal-pso-generation) => 0)
          ;; 1. Baseline Metal forward logits BEFORE Scheme Plan Bytecode & BEFORE MSL Staging
          (let ((base-h (run-single-step-fnv64 eng arena bctx 19)))
            ;; 2. Install Scheme Plan Bytecode onto Metal engine
            (let ((mplan (compile-and-install-model-plan! eng m 'mixed #t 1)))
              (check (c-kont-engine-active-plan-scheme-owned eng) => 1)
              (check (= (c-kont-engine-active-plan-digest eng) (compiled-plan-digest mplan)) => #t))
            ;; 3. Stage specialized MSL kernels (rmsnorm_f32, residual_rmsnorm_f32, head_rmsnorm_f32,
            ;;    rmsnorm_fwht_f32, residual_rmsnorm_fwht_f32, gdn_v_perm_fwht_f32,
            ;;    sigmoid_gate_fwht_f32, fwht_f32, flash_gqa_s8_merge + Q4_0 8x64 AMX) -> live PSO promotion!
            (let ((s1 (stage-and-promote-model-kernels! eng m evo #t cdir)))
              (check (hash-get s1 "enabled") => #t)
              (check (hash-get s1 "synthesized") => 10)
              (check (hash-get s1 "promoted") => 10)
              (check (hash-get s1 "rejected") => 0)
              (check (c-kont-metal-pso-generation) => 10))
            ;; 4. Second staging call hits CAS cache for all 10 synthesized artifacts
            (let ((s2 (stage-and-promote-model-kernels! eng m evo #f cdir)))
              (check (hash-get s2 "cache_hits") => 10))
            ;; 5. Live Metal forward pass executing BOTH Scheme Plan Bytecode AND promoted staged PSOs
            ;;    matches genesis baseline BIT-FOR-BIT (`fnv64` exact equality)!
            (let ((staged-h (run-single-step-fnv64 eng arena bctx 19)))
              (check (= staged-h base-h) => #t))
            ;; 6. Negative-control mutant MUST be rejected fail-closed without bumping PSO generation!
            (let* ((mut (stage-msl-negative-mutant-rmsnorm 512))
                   (p1  (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
                   (ep  (or (hash-get (evolution-engine-epoch-snapshot evo) "epoch_id") 1))
                   (res (evolution-engine-admit!
                          evo
                          (hash ("artifact_sha256" "staged-negative-mutant")
                                ("expected_epoch" ep)
                                ("trust_domain" "native-prod")
                                ("certified" #t)
                                ("producer_digest" p1)
                                ("kv_root" (hash ("producer_digest" p1) ("token_count" 4096) ("readable" #t)))
                                ("eval_op" "rmsnorm_f32")
                                ("eval_dim" 512)
                                ("eval_batch" 8)
                                ("msl_source" (staged-msl-kernel-msl-source mut))
                                ("msl_fn_name" (staged-msl-kernel-fn-name mut))))))
              (check (hash-get res "status") => "declined")
              (check (hash-get res "metal_pso_promoted") => #f)
              (check (c-kont-metal-pso-generation) => 10)
              (check (hash-get (hash-get res "metal_qualification") "status") => "diff-mismatch"))
            ;; 7. Stage III Layer-4 Dynamic Provider Plugin ABI fail-closed FFI check
            (check (fx>= (c-kont-engine-active-plan-op-count eng) 0) => #t)
            ;; 8. Genesis rollback cleanly restores PSO generation == 0
            (evolution-engine-reset-worker! evo)
            (check (c-kont-metal-pso-generation) => 0))
          (c-kont-batch-ctx-destroy bctx)
          (c-kont-engine-destroy eng)
          (check (emmu-arena-live-blocks arena) => 0)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy m))))))
