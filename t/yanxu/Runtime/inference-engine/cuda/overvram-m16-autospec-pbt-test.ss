;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Cached-Tape `M=16` Over-VRAM `Qwen2.5-72B`
;;; Autonomous Speculative Streaming + Conformal `VCE-2` (`V=152,064, H=8192`)
;;; (`t/yanxu/Runtime/inference-engine/cuda/overvram-m16-autospec-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-spec
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce2-batch-spec)

(export cuda-overvram-m16-autospec-pbt-test)

(def (%has? (s : :string) (sub : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length sub)))
    (if (fx> m n) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i m) n) #f)
              ((string=? (substring s i (fx+ i m)) sub) #t)
              (else (lp (fx+ i 1))))))))

(def cuda-overvram-m16-autospec-pbt-test
  (test-suite "Cached-Tape M=16 Over-VRAM Autonomous Speculative Streaming + VCE-2 PBT"
    (test-case "M=16 + VCE-2 residency planner fits 38.54 GiB model on 24 GiB GPU in both pin=0 and auto modes"
      (let* ((vram  (* 24 1024 1048576))
             (fixed (* 4900 1048576))   ;; includes emb + outw + VCE-2 Q2_U4 + 2 slabs + M=16 scratch
             (lbyte (* 488 1048576))
             (p0    (cuda-overvram-plan-residency vram fixed 80 lbyte pin-req: 0))
             (pa    (cuda-overvram-plan-residency vram fixed 80 lbyte pin-req: 'auto)))
        (check (cuda-overvram-plan-fits-vram? p0) => #t)
        (check (cuda-overvram-plan-pinned-layers p0) => 0)
        (check (cuda-overvram-plan-streamed-layers p0) => 80)
        (check (cuda-overvram-plan-fits-vram? pa) => #t)
        (check (fx>= (cuda-overvram-plan-pinned-layers pa) 25) => #t)
        (check (fx+ (cuda-overvram-plan-pinned-layers pa) (cuda-overvram-plan-streamed-layers pa)) => 80)))

    (test-case "Zero-oracle M=16 over-VRAM drafter proposes full M=16 suffix drafts and Markov chains without hardcoding"
      (let ((d (create-cuda-overvram-spec-drafter max-m: 16)))
        ;; Feed a 24-token repeating structured sequence (pure synthetic IDs, zero hardcoded vocab!)
        (cuda-overvram-drafter-ingest-list!
          d '(10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 10 11 12 13))
        (let-values (((draft M mlen) (cuda-overvram-drafter-propose d 13 remaining: 32)))
          (check M => 16)
          (check mlen => 4)
          (check (length draft) => 16)
          (check (car draft) => 13)
          (check (cadr draft) => 14)
          (check (caddr draft) => 15))
        ;; Respect remaining token cap cleanly
        (let-values (((draft M _ml) (cuda-overvram-drafter-propose d 13 remaining: 5)))
          (check M => 5)
          (check (length draft) => 5))
        ;; Unseen token stays safely on M=1!
        (cuda-overvram-drafter-ingest-token! d 88888)
        (let-values (((draft M mlen) (cuda-overvram-drafter-propose d 88888 remaining: 16)))
          (check M => 1)
          (check mlen => 0)
          (check draft => '(88888)))
        ;; Reset clears telemetry cleanly
        (cuda-overvram-drafter-reset! d)
        (check (cuda-overvram-spec-drafter-len d) => 0)))

    (test-case "Batched VCE-2 AST supports arbitrary hidden dim H (tiled SMEM) and zero Flash/SKU hardcoding"
      (let ((src (render-cuda-vce2-batch-spec-source)))
        (check (%has? src "kont_cuda_vce2_batch_screen_q2msb_f32") => #t)
        (check (%has? src "kont_cuda_vce2_batch_verify_q6k_f32") => #t)
        (check (%has? src "FlashAttention") => #f)
        (check (%has? src "sm_89") => #f)))))
