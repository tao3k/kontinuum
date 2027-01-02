;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Model-Per-Process Full 6-Stage End-to-End 4D Pipeline Proof (`REQ-IDWR-65`):
;;;   UTF-8 Prompt -> GGUF BPE Encode -> Zero-Copy Row Embd (32 KiB) ->
;;;   Metal 3 AMX 4D Early-Exit MoE + Analytic L2-LDA + Elastic Spine Breathing +
;;;   Whole-Model `:gerbil-ascent` (Lean Thm 16) Hot-Reload -> Per-Token RMSNorm ->
;;;   Fused ARM64 NEON 16 MiB Tiled LM-Head + V_short=4096 -> GGUF BPE Decode ->
;;;   Real Decoded UTF-8 Pieces + 4-Metric Honest Darwin Memory Audit!
;;;
;;;   Usage (strictly ONE big model per OS process, `active_big <= 1`):
;;;     gxi t/yanxu/Server/idwr-epistemic-pipeline-test.ss qwen35b
;;;     gxi t/yanxu/Server/idwr-epistemic-pipeline-test.ss gemma26b

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/epistemic-pipeline)

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%bench-e2e-4d! label gguf-path kidx-path n-layers n-experts k-max min-exit)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, 6-Stage Real-Text-to-Real-Text 4D Zero-Copy)")
  (force-output)
  (let ((pipe (open-epistemic-pipeline! label gguf-path kidx-path n-layers n-experts k-max 32 min-exit)))
    (try
      (let* ((prompt "Verify zero-copy 4D epistemic MoE inference with formal SysML and CBMC proofs.")
             (res    (run-epistemic-4d-prompt-wave! pipe prompt))
             (aud    (cdr (assq 'end-audit res)))
             (req65  (idwr-e2e-4d-pipeline-admitted?
                       (cdr (assq 'anon-bytes res))
                       (cdr (assq 'mtl-2l-mb res))
                       (cdr (assq 'lm-tile-mb res))
                       (cdr (assq 'prompt-tokens res))
                       (cdr (assq 'decoded-nonempty res))
                       (cdr (assq 'moe-layers-skip res))
                       (if (cdr (assq 'ascent-thm16 res)) 1 0)
                       (cdr (assq 'breath-leak-mb res))
                       1
                       (cdr (assq 'nan-inf res)))))
        (displayln "  [Stage 1: GGUF Native BPE Encode]  vocab=" (cdr (assq 'vocab-size res))
                   " prompt_tokens=" (cdr (assq 'prompt-tokens res)))
        (displayln "  [Stage 2: Zero-Copy Row Embd]      peakWindow=" (cdr (assq 'embd-window-kb res)) "KiB"
                   " wall=" (%r2 (cdr (assq 'embd-ms res))) "ms (0 B MAP_ANON)")
        (displayln "  [Stage 3: 4D MoE + Breath + ASCENT] layers=" (cdr (assq 'moe-layers-exec res)) "/" n-layers
                   " (skipped=" (cdr (assq 'moe-layers-skip res)) "L!) wall=" (%r2 (cdr (assq 'moe-wall-ms res))) "ms"
                   " tok/s=" (%r2 (cdr (assq 'moe-tok-per-sec res)))
                   " | breath=" (cdr (assq 'mtl-2l-mb res)) "->" (cdr (assq 'mtl-1l-mb res)) "->" (cdr (assq 'mtl-reexp-mb res)) "MiB"
                   " (leak=" (cdr (assq 'breath-leak-mb res)) "MiB)"
                   " | ascent=" (%r2 (cdr (assq 'ascent-ms res))) "ms thm16=" (cdr (assq 'ascent-thm16 res))
                   " migrated=" (cdr (assq 'ascent-migrated res)))
        (displayln "  [Stage 5: NEON 16MiB LM-Head]      Full-Vocab=" (%r2 (cdr (assq 'lm-full-ms-tok res))) "ms/tok"
                   " (" (%r2 (cdr (assq 'lm-full-tok-s res))) " tok/s, tile=" (cdr (assq 'lm-tile-mb res)) "MiB)"
                   " | V_short=4096=" (%r2 (cdr (assq 'lm-short-ms-tok res))) "ms/tok"
                   " (" (%r2 (cdr (assq 'lm-short-tok-s res))) " tok/s)")
        (displayln "  [Stage 6: BPE Decode + 4M Audit]   decoded_nonempty=" (cdr (assq 'decoded-nonempty res)) "/8"
                   " sample=" (cdr (assq 'decoded-pieces res)))
        (displayln "    [4-Metric Darwin Audit]          phys_footprint=" (cdr (assq 'phys-footprint-mb aud)) "MiB"
                   " | total_resident=" (cdr (assq 'resident-mb aud)) "MiB"
                   " | mtlAlloc=" (cdr (assq 'mtl-alloc-mb aud)) "MiB"
                   " | anon=0B req65=" req65)
        (force-output)
        (unless req65
          (error "REQ-IDWR-65 verification failed!" label res)))
      (finally (close-epistemic-pipeline! pipe)))))

(def (run-e2e-4d-live!)
  (let* ((argv (command-line))
         (sel  (if (member "gemma26b" argv) "gemma26b" "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-65: Full 6-Stage End-to-End 4D Zero-Copy Pipeline (" sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-e2e-4d!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 16)
      (%bench-e2e-4d!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 24))
    (displayln "HARNESS-OK")))

(run-e2e-4d-live!)
