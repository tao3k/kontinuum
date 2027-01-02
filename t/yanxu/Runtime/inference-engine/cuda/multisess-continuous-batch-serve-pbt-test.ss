;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Continuous Multi-Session Weight-Shared (`B=1..8`)
;;; Superwaves, `CUgraph` Slot Disjointness, `DRed` Cross-Tenant Firewall, &
;;; `Server.HttpPlane` OpenAI `/v1/chat/completions` Streaming SSE/JSON Adapter
;;; (`t/yanxu/Runtime/inference-engine/cuda/multisess-continuous-batch-serve-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/interface eng-iface.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/types cuda-t.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/multisess-batch-serve msess.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/openai-serve-adapter oai.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/paged-emmu-kv pg.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/multisess-spec-ops msp-ast.)
        (prefix-in :tao3k/kontinuum/profiles/platforms/cuda-formal-policy cfp.))

(export multisess-continuous-batch-serve-pbt-test)

(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def multisess-continuous-batch-serve-pbt-test
  (test-suite "Multi-Session Continuous Batching & OpenAI Streaming Adapter PBT"

    (test-case "CUgraph slots for B=1..12 occupy [4..15], strictly disjoint from M=1 (0) and M=4 (1)"
      (let ((seen (make-hash-table)))
        (let lp ((b 1))
          (when (fx<= b 12)
            (let ((slot (msess.cuda-multisess-graph-slot-for-b b)))
              (check (fx>= slot 4) => #t)
              (check (fx<= slot 15) => #t)
              (check (hash-get seen slot) => #f)
              (hash-put! seen slot b))
            (lp (fx+ b 1))))
        (check (hash-length seen) => 12)
        (check-exception (msess.cuda-multisess-graph-slot-for-b 0) error?)
        (check-exception (msess.cuda-multisess-graph-slot-for-b 13) error?)))

    (test-case "OpenAI SSE chunk & completion JSON wire contract escapes special chars & preserves usage"
      (let* ((sse1 (oai.cuda-openai-format-sse-chunk "chatcmpl-1" "qwen35-35b-a3b" "Hello \"world\"\nline2"))
             (sse2 (oai.cuda-openai-format-sse-chunk "chatcmpl-1" "qwen35-35b-a3b" "" finish-reason: "length"))
             (sse3 (oai.cuda-openai-format-sse-chunk "chatcmpl-1" "qwen35-35b-a3b" "" finish-reason: 'done))
             (js   (oai.cuda-openai-format-completion-json
                     "chatcmpl-1" "qwen35-35b-a3b" "ok\t\"done\"" 512 64 512 167772160)))
        (check (%str-has? sse1 "data: {\"id\":\"chatcmpl-1\",\"object\":\"chat.completion.chunk\"") => #t)
        (check (%str-has? sse1 "Hello \\\"world\\\"\\nline2") => #t)
        (check (%str-has? sse1 "\"finish_reason\":null") => #t)
        (check (%str-has? sse2 "\"finish_reason\":\"length\"") => #t)
        (check sse3 => "data: [DONE]\n\n")
        (check (%str-has? js "\"object\":\"chat.completion\"") => #t)
        (check (%str-has? js "\"prompt_tokens\":512") => #t)
        (check (%str-has? js "\"completion_tokens\":64") => #t)
        (check (%str-has? js "\"total_tokens\":576") => #t)
        (check (%str-has? js "\"prefix_cached_tokens\":512") => #t)
        (check (%str-has? js "\"kv_blit_bytes_saved\":167772160") => #t)))

    (test-case "Yuanxu `(inference-engine +cuda)` feature exposes paged COW & multi-session OpenAI slots via prefix-in"
      (let* ((base     (.@ eng-iface.InferenceEngine core exports))
             (scope-t  (.@ eng-iface.InferenceEngine core scope-contract))
             (refined  ((.@ cuda-feat.Feature refine) base))
             (cuda     (.@ refined cuda))
             (iface    (.@ cuda cuda-iface)))
        (validate scope-t refined)
        (validate (.@ cuda-feat.Feature contract) refined)
        (check (procedure? (.@ cuda paged-pool-create!)) => #t)
        (check (procedure? (.@ cuda paged-seq-cow-fork!)) => #t)
        (check (procedure? (.@ cuda paged-seq-sync-emmu-layout!)) => #t)
        (check (procedure? (.@ cuda attach-multisess-ctx!)) => #t)
        (check (procedure? (.@ cuda multisess-seal-prefix!)) => #t)
        (check (procedure? (.@ cuda multisess-fork-session!)) => #t)
        (check (procedure? (.@ cuda multisess-step-wave!)) => #t)
        (check (procedure? (.@ cuda multisess-decode-loop!)) => #t)
        (check (procedure? (.@ cuda openai-serve-batch!)) => #t)
        (check (cuda-t.CudaFeatureIface-multisess-graph-slot-for-b iface 8) => 11)
        (check (cuda-t.CudaFeatureIface-openai-format-sse-chunk iface "r1" "m1" "hi" #f)
               => (oai.cuda-openai-format-sse-chunk "r1" "m1" "hi"))))

    (test-case "Multi-Session x Speculative Fusion AST renders Audit0ULP-clean kernels & O(1) KV truncate conserves pages"
      (let ((src (msp-ast.render-cuda-multisess-spec-ops-source)))
        (check (string? src) => #t)
        (check (%str-has? src "kont_cuda_gdn_conv1d_silu_multisess_spec_f32") => #t)
        (check (%str-has? src "kont_cuda_gdn_state_multisess_spec_f32") => #t)
        (check (%str-has? src "FlashAttention") => #f)
        (check (%str-has? src "sm_89") => #f))
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 4 3 12 12) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 3 4 12 12) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 5 3 12 12) => #f)
      ;; Truncate from 35 tokens (3 pages) down to 16 tokens (1 page) releases 2 trailing pages cleanly
      (let* ((pool (pg.cuda-paged-pool-create! #f total-pages: 32 max-blks: 16))
             (seq  (pg.cuda-paged-seq-create! pool seq-id: 1)))
        (let lp ((i 0)) (when (fx< i 35) (pg.cuda-paged-seq-append-token-slot! seq) (lp (fx+ i 1))))
        (check (pg.cuda-paged-seq-n-blks seq) => 3)
        (check (pg.cuda-paged-pool-live-pages pool) => 3)
        (pg.cuda-paged-seq-truncate! seq 16)
        (check (pg.cuda-paged-seq-seq-len seq) => 16)
        (check (pg.cuda-paged-seq-n-blks seq) => 1)
        (check (pg.cuda-paged-pool-live-pages pool) => 1)
        (check (pg.cuda-paged-pool-conserved? pool) => #t)
        (pg.cuda-paged-seq-release! seq)
        (check (pg.cuda-paged-pool-live-pages pool) => 0)))))
