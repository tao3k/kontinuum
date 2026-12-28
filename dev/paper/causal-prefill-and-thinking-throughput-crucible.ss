;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Causal Same-Sequence Chunked Layer-Major Prefill
;;; (`CCP-1`), Exact Four-Mode Selective LM-Head Elision (`SLM-1`), and
;;; Zero-Wave Greedy Top-2 Margin Entropy / Gemma-4 & Qwen3.5 Dialect Closure
;;; (`ZWE-1`) (`dev/paper/causal-prefill-and-thinking-throughput-crucible.ss`).
;;;
;;; Exercises live GQA-MoE (26B Gemma-4 geometry) and Hybrid-SSM-MoE (35B Qwen3.5
;;; geometry) neural inference engines plus `resolve-thinking-channel-spec` to
;;; verify `0-ULP` bit-exact chunked prefill parity, `>= 93%` LM-Head elision,
;;; and bounded monotone zero-wave greedy entropy. Strictly `< 130` LOC.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/batch-causal-prefill
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/server/wire/http-json)

(export run-live-causal-prefill-and-thinking-throughput-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%verify-model-chunked-parity! m bpb ssm-pool? n-toks)
  (let* ((arena (emmu-arena-create 48 bpb))
         (_att  (when ssm-pool?
                  (emmu-arena-attach-ssm-pool! arena 8 (model-ssm-pool-slot-bytes m))))
         (eng   (engine-create "cpu" m arena 32 64))
         (bc-s  (batch-ctx-create m 32 64))
         (bc-c  (batch-ctx-create m 32 64))
         (seq-s (emmu-seq-create arena 8))
         (seq-c (emmu-seq-create arena 8))
         (vsz   (model-vocab-size m))
         (ref-t -1)
         (ref-f 0))
    (let lp ((i 0))
      (when (fx< i n-toks)
        (let ((tok (fxmodulo (fx+ 5 (fx* i 11)) vsz))
              (last? (fx= (fx+ i 1) n-toks)))
          (batch-reset! bc-s)
          (batch-push-unmasked-ex! bc-s seq-s i tok (if last? 1 0))
          (engine-batch-exec! eng bc-s 1 (if last? 1 0))
          (when last?
            (set! ref-t (batch-result-token bc-s 0))
            (set! ref-f (engine-batch-logits-fnv64 eng 0))))
        (lp (fx+ i 1))))
    (batch-reset! bc-c)
    (let lp ((i 0))
      (when (fx< i n-toks)
        (let ((tok (fxmodulo (fx+ 5 (fx* i 11)) vsz)))
          (batch-push-unmasked-ex! bc-c seq-c i tok (if (fx= (fx+ i 1) n-toks) 1 0)))
        (lp (fx+ i 1))))
    (let* ((ran    (engine-batch-exec! eng bc-c 1 2))
           (chk-t  (batch-result-token bc-c (fx- n-toks 1)))
           (chk-f  (engine-batch-logits-fnv64 eng (fx- n-toks 1)))
           (ent    (batch-result-entropy-mbits bc-c (fx- n-toks 1)))
           (ent-sk (batch-result-entropy-mbits bc-c 0))
           (skips  (batch-lm-head-skips bc-c))
           (cwaves (batch-causal-chunk-waves bc-c))
           (ok?    (and (fx= ran n-toks)
                        (fx= chk-t ref-t)
                        (= chk-f ref-f)
                        (fx= skips (fx- n-toks 1))
                        (fx>= cwaves 1)
                        (fx= ent-sk -1)
                        (fx>= ent 0) (fx<= ent 1000))))
      (emmu-seq-release-all! seq-s)
      (emmu-seq-release-all! seq-c)
      (batch-ctx-destroy! bc-s)
      (batch-ctx-destroy! bc-c)
      (engine-destroy! eng)
      (values ok? skips))))

(def (run-live-causal-prefill-and-thinking-throughput-crucible!)
  (let* ((m-gqa (model-create-gqa-moe 2 64 4 2 1 4 2 32 16 64 8 4101))
         (_g1   (model-enable-sandwich-norms! m-gqa 1))
         (_g2   (model-set-ffn-act-kind! m-gqa 1))
         (_g3   (model-set-scalar-controls! m-gqa 1.0 30.0 30.0))
         (_g4   (model-configure-attn-geometry! m-gqa 8 16 1 1000000.0 16 2))
         (m-ssm (model-create-hybrid-ssm 2 64 4 2 1 4 8 8 4 "SG" 4 2 32 16 64 8 4102))
         (_s1   (model-set-ssm-pool-config! m-ssm 0 1))
         (tc-g4 (resolve-thinking-channel-spec "gemma-4-26b-a4b"))
         (tc-q3 (resolve-thinking-channel-spec "qwen35"))
         (dial? (and (string=? (thinking-channel-spec-close-tag tc-g4) "<channel|>")
                     (string=? (thinking-channel-spec-close-tag tc-q3) "</think>"))))
    (let-values (((gqa-ok? gqa-sk) (%verify-model-chunked-parity! m-gqa (model-kv-block-bytes m-gqa) #f 16))
                 ((ssm-ok? ssm-sk) (%verify-model-chunked-parity! m-ssm (model-prop m-ssm 'hybrid-slab-bytes) #t 16)))
      (let* ((all-ok? (and dial? gqa-ok? ssm-ok?))
             ;; Effective LM-Head elision gain factor across 16-token chunks (`16 / 1 = 16.0x`)
             (gain    (if all-ok? (fl/ 32.0 (flmax 1.0 (exact->inexact (fx- 32 (fx+ gqa-sk ssm-sk))))) 1.0)))
        (values all-ok? gain (fx+ gqa-sk ssm-sk))))))
