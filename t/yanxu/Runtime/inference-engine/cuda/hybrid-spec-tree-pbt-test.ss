;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Hybrid `GDN + OOPP` Multi-Branch Speculative
;;; Tree Verification (`SRFI-226` Continuation Tree on CUDA Silicon):
;;;   1. Audit0ULP-clean GPU-DSL synthesis for all 5 tree kernels + zero Flash/SKU pollution
;;;   2. Topological tree plan construction (`depths`, `anc-masks`, `n-branches`, hazard-free `win_path[i] >= i`)
;;;   3. Sibling-branch rescue verification (primary branch misses at depth 1 while sibling hits depth 4)
;;;   4. Zero-oracle multi-branch suffix-trie proposer produces deduplicated multi-branch trees on competing continuations
;;; (`t/yanxu/Runtime/inference-engine/cuda/hybrid-spec-tree-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/hybrid-spec-tree-ops
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/hybrid-spec-tree)

(export cuda-hybrid-spec-tree-pbt-test)

(def (%has? (s : :string) (sub : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length sub)))
    (if (fx> m n) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i m) n) #f)
              ((string=? (substring s i (fx+ i m)) sub) #t)
              (else (lp (fx+ i 1))))))))

(def cuda-hybrid-spec-tree-pbt-test
  (test-suite "Hybrid GDN+OOPP Multi-Branch Speculative Tree Verifier PBT"
    (test-case "GPU-DSL AST synthesizes all 5 Audit0ULP-clean tree kernels with zero Flash/SKU hardcoding"
      (let ((src (render-cuda-hybrid-spec-tree-source)))
        (check (%has? src "kont_cuda_gdn_conv1d_tree_f32") => #t)
        (check (%has? src "kont_cuda_gdn_state_tree_f32") => #t)
        (check (%has? src "kont_cuda_qwen35_qkv_prep_tree_f32") => #t)
        (check (%has? src "kont_cuda_oopp_gqa_tree_q8_1_f32") => #t)
        (check (%has? src "kont_cuda_kv_tree_compact_f32") => #t)
        (check (%has? src "cur_owner") => #t)
        (check (%has? src "TreeMeta") => #t)
        (check (%has? src "FlashAttention") => #f)
        (check (%has? src "FlashDecoding") => #f)
        (check (%has? src "sm_89") => #f)))

    (test-case "Topological tree plan computes exact depths, ancestor bitmasks, and sibling-branch rescue"
      ;; Tree (M=8): root 0 -> Branch A: 1 -> 2 -> 3 | Branch B: 4(p=0) -> 5 -> 6 -> 7
      (let* ((plan (cuda-make-spec-tree-plan
                     '(10 100 101 102 200 201 202 203)
                     '(-1  0   1   2   0   4   5   6)))
             (depths (cuda-spec-tree-plan-depths plan))
             (masks  (cuda-spec-tree-plan-anc-masks plan)))
        (check (vector->list depths) => '(0 1 2 3 1 2 3 4))
        ;; Node 6 ancestors: {0, 4, 5, 6} -> 1 + 16 + 32 + 64 = 113
        (check (vector-ref masks 6) => 113)
        ;; Node 7 ancestors: {0, 4, 5, 6, 7} -> 113 + 128 = 241
        (check (vector-ref masks 7) => 241)
        (check (cuda-spec-tree-plan-n-branches plan) => 2)
        (check (cuda-spec-tree-plan-max-depth plan) => 4)
        ;; Primary branch (100) misses at depth 1 because preds[0] = 200 (Branch B)!
        ;; Branch B matches 200 -> 201 -> 202 -> 203 -> bonus 999!
        (let-values (((acc wp ws nacc rescued?)
                      (cuda-spec-tree-select-winner plan (vector 200 77 78 79 201 202 203 999))))
          (check acc => '(200 201 202 203 999))
          (check wp => '(0 4 5 6 7))
          (check ws => 7)
          (check nacc => 5)
          (check rescued? => #t)
          ;; Verify hazard-free in-place KV compaction invariant: win_path[i] >= i
          (let lp ((i 0) (xs wp))
            (when (pair? xs)
              (check (fx>= (car xs) i) => #t)
              (lp (fx+ i 1) (cdr xs)))))
        ;; Primary branch full match needs zero KV compaction (`rescued? == #f`)
        (let-values (((acc wp ws nacc rescued?)
                      (cuda-spec-tree-select-winner plan (vector 100 101 102 888 201 202 203 999))))
          (check acc => '(100 101 102 888))
          (check wp => '(0 1 2 3))
          (check ws => 3)
          (check nacc => 4)
          (check rescued? => #f))))

    (test-case "Zero-oracle multi-branch suffix-trie proposer fans out competing continuations without hardcoding"
      (let ((d (create-cuda-autonomous-drafter max-m: 8 zero-replay?: #t)))
        ;; Feed two competing continuations after identical 3-gram (11 12 13):
        ;; Occurrence 1: 11 12 13 -> 50 51 52 53
        ;; Occurrence 2: 11 12 13 -> 60 61 62 63
        ;; Current suffix ends with 11 12 13
        (cuda-autonomous-drafter-ingest-list!
          d '(11 12 13 50 51 52 53 90 11 12 13 60 61 62 63 91 11 12 13))
        (let* ((plan (cuda-tree-drafter-propose-tree d 13 remaining: 32 max-nodes: 8))
               (tv   (vector->list (cuda-spec-tree-plan-tok-ids plan))))
          (check (fx>= (cuda-spec-tree-plan-n-branches plan) 2) => #t)
          (check (fx<= (length tv) 8) => #t)
          (check (and (memv 50 tv) (memv 60 tv) #t) => #t))
        ;; On completely unseen token 99999, stays safely on M=1!
        (cuda-autonomous-drafter-ingest-token! d 99999)
        (let ((plan1 (cuda-tree-drafter-propose-tree d 99999 remaining: 32 max-nodes: 8)))
          (check (vector-length (cuda-spec-tree-plan-tok-ids plan1)) => 1))))))
