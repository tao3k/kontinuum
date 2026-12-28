;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Live Server Dataplane PBT:
;;; Verifies that live serving waves through `c-kont-engine-create` /
;;; `c-kont-batch-exec` automatically engage 2D Block-Tiled Causal Attention
;;; (`TOA-1`), Split-KV Parallel Online Decode (`SKV-1`), Unified Multi-Core
;;; SMP `M=1` Decode, and Hoisted Parallel-Head Hybrid-SSM (`SMP-M1`), and
;;; export accurate non-zero telemetry via `tiled-online-dataplane-metrics-hash`
;;; (mounted on `GET /metrics`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export tiled-dataplane-serving-pbt-test)

(def tiled-dataplane-serving-pbt-test
  (test-suite "Stage II Live Server Tiled Online Attention & SMP M=1 Dataplane Serving PBT"

    (test-case "Live /metrics tiled_online_dataplane reflects GQA-MoE & Hybrid-SSM prefill + M=1 decode"
      (c-kont-tiled-attn-telemetry-reset!)
      ;; 1. GQA-MoE (Gemma-4 style): 32-token causal prefill + det=1 & det=0 M=1 decode.
      (let* ((m   (model-create-gqa-moe 2 128 8 4 1 8 4 64 32 256 16 5101))
             (ar  (emmu-arena-create 64 (model-kv-block-bytes m)))
             (eng (c-kont-engine-create "cpu" m ar 64 128))
             (bc  (c-kont-batch-ctx-create m 64 128))
             (seq (emmu-seq-create ar 32)))
        (c-kont-batch-reset bc)
        (let lp ((i 0))
          (when (fx< i 32)
            (c-kont-batch-push-unmasked-ex bc seq i (fx+ 3 (fxmodulo (fx* i 13) 240)) (if (fx= i 31) 1 0))
            (lp (fx+ i 1))))
        (check (c-kont-engine-batch-exec eng bc 1 2) => 32)
        (let ((t0 (c-kont-batch-result-token bc 31)))
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked-ex bc seq 32 t0 1)
          (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
          (let ((t1 (c-kont-batch-result-token bc 0)))
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked-ex bc seq 33 t1 1)
            (check (c-kont-engine-batch-exec eng bc 0 1) => 1)))
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! ar))
      ;; 2. Hybrid-SSM-MoE (Qwen3.5 style): 16-token causal prefill + 4 M=1 decode steps.
      (let* ((m   (model-create-hybrid-ssm 4 128 8 4 1 8 16 16 4 "SSSG" 8 4 64 32 256 16 5202))
             (_   (model-set-ssm-pool-config! m 0 1))
             (ar  (emmu-arena-create 64 (model-kv-block-bytes m)))
             (_   (emmu-arena-attach-ssm-pool! ar 64 (model-ssm-pool-slot-bytes m)))
             (eng (c-kont-engine-create "cpu" m ar 32 128))
             (bc  (c-kont-batch-ctx-create m 32 128))
             (seq (emmu-seq-create ar 32)))
        (c-kont-batch-reset bc)
        (let lp ((i 0))
          (when (fx< i 16)
            (c-kont-batch-push-unmasked-ex bc seq i (fx+ 5 (fxmodulo (fx* i 7) 240)) (if (fx= i 15) 1 0))
            (lp (fx+ i 1))))
        (check (c-kont-engine-batch-exec eng bc 1 2) => 16)
        (let lp ((step 0) (tok (c-kont-batch-result-token bc 15)))
          (when (fx< step 4)
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked-ex bc seq (fx+ 16 step) tok 1)
            (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
            (lp (fx+ step 1) (c-kont-batch-result-token bc 0))))
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! ar))
      ;; 3. Verify live `/metrics` hash table reports every dataplane acceleration counter.
      (let ((h (tiled-online-dataplane-metrics-hash)))
        (check (hash-table? h) => #t)
        (check (>= (hash-ref h "tiled_attn_waves" 0) 3) => #t)
        (check (>= (hash-ref h "tiled_kv_blocks_read" 0) 5) => #t)
        (check (>= (hash-ref h "tiled_kv_blocks_saved" 0) 124) => #t)
        (check (>= (hash-ref h "splitk_decode_waves" 0) 2) => #t)
        (check (>= (hash-ref h "smp_m1_decode_waves" 0) 6) => #t)
        (check (>= (hash-ref h "ssm_scratch_reuses" 0) 10) => #t)
        (check (>= (hash-ref h "ssm_head_par_waves" 0) 12) => #t)))))
