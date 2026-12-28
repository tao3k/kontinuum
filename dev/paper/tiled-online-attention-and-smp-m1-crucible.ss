;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for 2D Block-Tiled Online-Softmax Attention (`TOA-1`),
;;; Split-KV Parallel Online Decode (`SKV-1`), and Unified Multi-Core SMP `M=1`
;;; Decode & Hoisted Parallel-Head Hybrid-SSM (`SMP-M1`)
;;; (`dev/paper/tiled-online-attention-and-smp-m1-crucible.ss`).
;;;
;;; Strictly `< 110` LOC, zero hardcoded colloquial names, zero C/FFI.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/tiled-online-attention
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-tiled-online-attention-and-smp-m1-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%ts snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-tiled-online-attention-and-smp-m1-crucible!)
  (tiled-attn-telemetry-reset!)
  ;; 1. GQA-MoE: M=16 2D block-tiled prefill == forward-row-step! (0-ULP) + det=0 Split-KV decode.
  (let* ((m-gqa (model-create-gqa-moe 2 128 8 4 1 8 4 64 32 128 8 6101))
         (ar-g  (emmu-arena-create 48 (model-kv-block-bytes m-gqa)))
         (eng-g (engine-create "cpu" m-gqa ar-g 32 64))
         (bc-g  (batch-ctx-create m-gqa 32 64))
         (s-ref (emmu-seq-create ar-g 16))
         (s-chk (emmu-seq-create ar-g 16))
         (s-skv (emmu-seq-create ar-g 16))
         (ref-t -1) (ref-f 0))
    (set! (batch-context-smp-workers bc-g) 4)
    (let lp ((i 0))
      (when (fx< i 16)
        (let ((tok (fxmodulo (fx+ 7 (fx* i 13)) 128)) (last? (fx= i 15)))
          (let-values (((rt _rl rf) (forward-row-step! m-gqa s-ref i tok 0 last? 0 2 #f)))
            (when last? (set! ref-t rt) (set! ref-f rf))))
        (lp (fx+ i 1))))
    (batch-reset! bc-g)
    (let lp ((i 0))
      (when (fx< i 16)
        (batch-push-unmasked-ex! bc-g s-chk i (fxmodulo (fx+ 7 (fx* i 13)) 128) (if (fx= i 15) 1 0))
        (lp (fx+ i 1))))
    (let* ((ran-g  (engine-batch-exec! eng-g bc-g 1 2))
           (chk-t  (batch-result-token bc-g 15))
           (chk-f  (engine-batch-logits-fnv64 eng-g 15)))
      ;; Seed second sequence for Split-KV `det=0` vs `det=1` argmax equivalence (`2` blocks = 16 tok).
      (batch-reset! bc-g)
      (let lp ((i 0))
        (when (fx< i 16)
          (batch-push-unmasked-ex! bc-g s-skv i (fxmodulo (fx+ 7 (fx* i 13)) 128) 0)
          (lp (fx+ i 1))))
      (engine-batch-exec! eng-g bc-g 1 0)
      (batch-reset! bc-g) (batch-push-unmasked-ex! bc-g s-chk 16 chk-t 1)
      (engine-batch-exec! eng-g bc-g 1 1)
      (let ((d1-t (batch-result-token bc-g 0)))
        (batch-reset! bc-g) (batch-push-unmasked-ex! bc-g s-skv 16 chk-t 1)
        (engine-batch-exec! eng-g bc-g 0 1)
        (let* ((d0-t   (batch-result-token bc-g 0))
               ;; 2. Hybrid-SSM-MoE: M=1 SMP decode == forward-row-step! (0-ULP) + hoisted scratch + head-par.
               (m-ssm  (model-create-hybrid-ssm 2 128 8 4 1 8 16 16 4 "SG" 4 2 32 16 128 8 6202))
               (_s1    (model-set-ssm-pool-config! m-ssm 0 1))
               (ar-s   (emmu-arena-create 32 (model-kv-block-bytes m-ssm)))
               (_s2    (emmu-arena-attach-ssm-pool! ar-s 16 (model-ssm-pool-slot-bytes m-ssm)))
               (eng-s  (engine-create "cpu" m-ssm ar-s 16 64))
               (bc-s   (batch-ctx-create m-ssm 16 64))
               (ss-ref (emmu-seq-create ar-s 16))
               (ss-m1  (emmu-seq-create ar-s 16))
               (ssm-ok? #t))
          (set! (batch-context-smp-workers bc-s) 4)
          (let lp ((i 0))
            (when (and ssm-ok? (fx< i 4))
              (let ((tok (fx+ 5 (fx* i 11))))
                (let-values (((rt _rl rf) (forward-row-step! m-ssm ss-ref i tok 0 #t 0 2 #f)))
                  (batch-reset! bc-s) (batch-push-unmasked-ex! bc-s ss-m1 i tok 1)
                  (engine-batch-exec! eng-s bc-s 1 1)
                  (unless (and (fx= (batch-result-token bc-s 0) rt)
                               (= (engine-batch-logits-fnv64 eng-s 0) rf))
                    (set! ssm-ok? #f))))
              (lp (fx+ i 1))))
          (let* ((snap   (tiled-attn-telemetry-snapshot))
                 (read-b (%ts snap 'tiled_kv_blocks_read))
                 (save-b (%ts snap 'tiled_kv_blocks_saved))
                 (all-ok? (and (fx= ran-g 16) (fx= chk-t ref-t) (= chk-f ref-f)
                               (fx= d0-t d1-t) ssm-ok?
                               (fx>= (%ts snap 'tiled_attn_waves) 2)
                               (fx>= (%ts snap 'splitk_decode_waves) 2)
                               (fx>= (%ts snap 'smp_m1_decode_waves) 6)
                               (fx>= (%ts snap 'ssm_head_par_waves) 4)
                               (fx>= (%ts snap 'ssm_scratch_reuses) 3)
                               (fx> save-b 0)))
                 (gain   (if (and all-ok? (fx> read-b 0))
                           (fl/ (exact->inexact (fx+ read-b save-b)) (exact->inexact read-b))
                           1.0)))
            (emmu-seq-release-all! s-ref) (emmu-seq-release-all! s-chk) (emmu-seq-release-all! s-skv)
            (emmu-seq-release-all! ss-ref) (emmu-seq-release-all! ss-m1)
            (batch-ctx-destroy! bc-g) (batch-ctx-destroy! bc-s)
            (engine-destroy! eng-g) (engine-destroy! eng-s)
            (emmu-arena-destroy! ar-g) (emmu-arena-destroy! ar-s)
            (values all-ok? gain save-b)))))))
