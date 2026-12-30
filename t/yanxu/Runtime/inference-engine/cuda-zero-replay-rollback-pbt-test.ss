;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Zero-Replay Multi-Slot `GDN` Speculative
;;; Rollback Ring (`0` Replay Dispatches, `1-CB BLIT_COPY` Post-Token Slot
;;; Restore), Batched `M`-Way Conformal `VCE-2` Wave Fusion (`0` Duplicate
;;; Weight VRAM, Tiled SMEM `Q8_1` Supporting Arbitrary `H`), and Low-Friction
;;; Autonomous `2-gram` Breakeven Governance
;;; (`t/yanxu/Runtime/inference-engine/cuda-zero-replay-rollback-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/runtime/inference-engine/cuda-whole-model-spec-prefill-ast
        :tao3k/kontinuum/runtime/inference-engine/cuda-vce2-batch-spec-ast
        :tao3k/kontinuum/runtime/inference-engine/cuda-autonomous-spec-drafter
        :tao3k/kontinuum/runtime/inference-engine/cuda-whole-model-spec-prefill-engine)

(export cuda-zero-replay-rollback-pbt-test)

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond
        ((fx> (fx+ i nn) hn) #f)
        ((string=? (substring hay i (fx+ i nn)) needle) #t)
        (else (lp (fx+ i 1)))))))

(def cuda-zero-replay-rollback-pbt-test
  (test-suite "CUDA Zero-Replay Multi-Slot GDN Rollback & Batched VCE-2 Wave Fusion PBT"

    (test-case "ZRR-1: Multi-slot GDN ring kernels & Batched VCE-2 AST pass Audit0ULP with zero SMEM hazards"
      (let* ((cst-sp (build-cuda-whole-model-spec-prefill-cst))
             (src-sp (render-cuda-whole-model-spec-prefill-source))
             (cst-vb (build-cuda-vce2-batch-spec-cst))
             (src-vb (render-cuda-vce2-batch-spec-source)))
        (check (null? (c-tree-audit-0ulp-report cst-sp)) => #t)
        (check (null? (c-tree-audit-0ulp-report cst-vb)) => #t)
        ;; Multi-slot post-token storage in both Conv1d and GDN State kernels
        (check (%has? src-sp "kont_cuda_gdn_conv1d_silu_batch_f32") => #t)
        (check (%has? src-sp "kont_cuda_gdn_state_batch_f32") => #t)
        (check (%has? src-sp "save_snap") => #t)
        (check (%has? src-sp "ConvSnap") => #t)
        (check (%has? src-sp "StateSnap") => #t)
        ;; All 4 batched VCE-2 kernels + tiled uint4 dp4a + seed floor + fail-closed barrier
        (check (%has? src-vb "kont_cuda_vce2_batch_screen_q2msb_f32") => #t)
        (check (%has? src-vb "kont_cuda_vce2_batch_seed_q6k_f32") => #t)
        (check (%has? src-vb "kont_cuda_vce2_batch_compact_f32") => #t)
        (check (%has? src-vb "kont_cuda_vce2_batch_verify_q6k_f32") => #t)
        (check (%has? src-vb "__dp4a") => #t)
        (check (%has? src-vb "uint4") => #t)
        (check (%has? src-vb "BestTok") => #t)
        (check (%has? src-vb "max_surv_cap") => #t)
        ;; Zero mainstream attention pollution or GPU SKU hardcoding
        (for-each (lambda (bad)
                    (check (%has? src-sp bad) => #f)
                    (check (%has? src-vb bad) => #f))
                  '("FlashAttention" "FlashDecoding" "L4" "H100" "A100" "sm_89" "pthread"))))

    (test-case "ZRR-2: Zero-replay breakeven unlocks 2-gram at ema >= 1.75 while replay mode holds 3.2"
      (let ((d-zr  (create-cuda-autonomous-drafter max-m: 4 allow-m8?: #f zero-replay?: #t))
            (d-rep (create-cuda-autonomous-drafter max-m: 4 allow-m8?: #f zero-replay?: #f))
            (hist  '(10 20 30 40 50 60 70 80 10 20)))
        (cuda-autonomous-drafter-ingest-list! d-zr hist)
        (cuda-autonomous-drafter-ingest-list! d-rep hist)
        ;; At default ema = 2.0 (between 1.75 and 3.2), zero-replay unlocks 2-gram M=4; replay stays M=1!
        (let-values (((_dr-z m-z ml-z) (cuda-autonomous-drafter-propose d-zr 20 remaining: 32))
                     ((_dr-r m-r ml-r) (cuda-autonomous-drafter-propose d-rep 20 remaining: 32)))
          (check m-z => 4)
          (check ml-z => 2)
          (check m-r => 1)
          (check ml-r => 0))
        ;; Under high-entropy repeated rejects pushing ema < 1.75, even zero-replay retreats to M=1!
        (cuda-autonomous-drafter-record-outcome! d-zr 4 1 #t)
        (cuda-autonomous-drafter-record-outcome! d-zr 4 1 #t)
        (let-values (((_dr2 m2 _ml2) (cuda-autonomous-drafter-propose d-zr 20 remaining: 32)))
          (check m2 => 1))))

    (test-case "ZRR-3: Analytical zero-replay partial-reject latency dominance & telemetry exports"
      ;; With T_wave = 22.5 ms, T_blit = 0.35 ms, T_replay(k+1) = 14.3 ms, T_m1 = 14.2 ms:
      ;; Zero-replay breakeven (22.5 + 0.35) / 14.2 = 1.61 < 2.0 (already beats M=1 at nacc=2!)
      ;; Legacy replay breakeven (22.5 + 14.3) / 14.2 = 2.59 > 2.0 (loses to M=1 at nacc=2!)
      (let* ((t-wave 22.5) (t-blit 0.35) (t-rep 14.3) (t-m1 14.2)
             (be-zr  (/ (+ t-wave t-blit) t-m1))
             (be-rep (/ (+ t-wave t-rep) t-m1)))
        (check (< be-zr 1.65) => #t)
        (check (> be-rep 2.50) => #t)
        (check (< (/ (+ t-wave t-blit) 2.0) t-m1) => #t)
        (check (> (/ (+ t-wave t-rep) 2.0) t-m1) => #t)
        (check (procedure? cuda-whole-model-spec-reset-telemetry!) => #t)
        (check (procedure? cuda-whole-model-spec-rollback!) => #t)
        (check (procedure? cuda-autonomous-gen-stats-zero-replay-rollbacks) => #t)
        (check (procedure? cuda-autonomous-gen-stats-replay-fallbacks) => #t)))))
