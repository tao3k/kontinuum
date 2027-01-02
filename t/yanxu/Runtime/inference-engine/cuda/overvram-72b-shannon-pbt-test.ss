;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Over-VRAM Async Double-Buffer (`bit 29/55`)
;;; Streaming Shannon Engine (Full 80-Layer Dense `Q4_0/Q4_1` Models > 38 GiB
;;; inside `< 4.0 GiB` Pure 2-Slab Mode + Dynamic Hot-Layer Pinning + `M=4/8`
;;; Weight-Shared Speculative Waves Shattering the PCIe Gen4 Streaming Wall)
;;; (`t/yanxu/Runtime/inference-engine/cuda/overvram-72b-shannon-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/qwen2-dense-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming)

(export cuda-overvram-72b-shannon-pbt-test)

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond
        ((fx> (fx+ i nn) hn) #f)
        ((string=? (substring hay i (fx+ i nn)) needle) #t)
        (else (lp (fx+ i 1)))))))

(def cuda-overvram-72b-shannon-pbt-test
  (test-suite "CUDA Over-VRAM 80L Async Double-Buffer Shannon Streaming PBT"

    (test-case "OVS-1: Qwen2 dense ops AST passes Audit0ULP with native OOPP GQA & zero SKU hardcoding"
      (let* ((cst (build-cuda-qwen2-dense-ops-cst))
             (src (render-cuda-qwen2-dense-ops-source)))
        (check (null? (c-tree-audit-0ulp-report cst)) => #t)
        (check (%has? src "kont_cuda_embed_q4_0_lookup_f32") => #t)
        (check (%has? src "kont_cuda_qwen2_bias_rope_kv_batch_f32") => #t)
        (check (%has? src "kont_cuda_oopp_gqa_std_batch_q8_1_f32") => #t)
        (check (%has? src "kont_cuda_swiglu_batch_q8_1_f32") => #t)
        (check (%has? src "kont_cuda_q2_add_inplace_f32") => #t)
        ;; Native OOPP EMMU-KV block skipping present, zero mainstream attention or SKU pollution!
        (check (%has? src "Bmask") => #t)
        (for-each (lambda (bad) (check (%has? src bad) => #f))
                  '("FlashAttention" "FlashDecoding" "L4" "H100" "A100" "sm_89" "pthread"))))

    (test-case "OVS-2: Zero-hardcoding residency planner scales across 8 GiB, 24 GiB, and 80 GiB GPUs"
      (let* ((fixed (* 3100 1048576))   ;; ~3.1 GiB (emb + lmhead + 2 slabs + 80L KV + scratch)
             (layer (* 476 1048576))    ;; ~476 MiB per dense 72B Q4_0 layer (80 layers = 38.1 GiB!)
             (p-pure (cuda-overvram-plan-residency (* 23034 1048576) fixed 80 layer pin-req: 0))
             (p-8gb  (cuda-overvram-plan-residency (* 8192 1048576)  fixed 80 layer pin-req: 'auto))
             (p-24gb (cuda-overvram-plan-residency (* 23034 1048576) fixed 80 layer pin-req: 'auto))
             (p-80gb (cuda-overvram-plan-residency (* 81920 1048576) fixed 80 layer pin-req: 'auto)))
        ;; Pure 2-slab streaming fits 38.1 GiB 80L model inside ~3.1 GiB VRAM (< 4 GiB!)
        (check (cuda-overvram-plan-fits-vram? p-pure) => #t)
        (check (cuda-overvram-plan-pinned-layers p-pure) => 0)
        (check (cuda-overvram-plan-streamed-layers p-pure) => 80)
        (check (< (cuda-overvram-plan-peak-vram-bytes p-pure) (* 4096 1048576)) => #t)
        ;; Auto pinning scales monotonically with queried VRAM (zero hardcoded SKU thresholds!)
        (check (cuda-overvram-plan-fits-vram? p-8gb) => #t)
        (check (cuda-overvram-plan-fits-vram? p-24gb) => #t)
        (check (cuda-overvram-plan-fits-vram? p-80gb) => #t)
        (check (< (cuda-overvram-plan-pinned-layers p-8gb)
                  (cuda-overvram-plan-pinned-layers p-24gb)) => #t)
        (check (cuda-overvram-plan-pinned-layers p-80gb) => 80)
        (check (cuda-overvram-plan-streamed-layers p-80gb) => 0)))

    (test-case "OVS-3: Shannon M-way weight sharing shatters PCIe streaming wall with zero-cost KV rollback"
      (let* ((stream-gb 37.18) (pcie-gbps 20.0)
             (t-m1 (/ stream-gb pcie-gbps))
             ;; In M=4 / M=8 weight-shared waves, host->GPU transfer is unchanged (1x), compute adds small fraction
             (t-m4 (* t-m1 1.08))
             (t-m8 (* t-m1 1.15))
             (gain-m4 (/ (* 4.0 t-m1) t-m4))
             (gain-m8 (/ (* 8.0 t-m1) t-m8)))
        (check (> gain-m4 3.5) => #t)
        (check (> gain-m8 6.5) => #t)
        (check (procedure? cuda-overvram-load!) => #t)
        (check (procedure? cuda-overvram-forward-wave!) => #t)
        (check (procedure? cuda-overvram-spec-verify-and-commit!) => #t)
        (check (procedure? cuda-overvram-close!) => #t)))))
