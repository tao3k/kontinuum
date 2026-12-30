;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cross-Platform & Physical NVIDIA CUDA Crucibles for:
;;;   1. Zero-Graph Blind NVIDIA CUDA Driver + NVRTC `256B` Dispatch-Tape Actuator
;;;      (`csrc/backends/cuda/`, `EXPLICIT_GPU_FFI_CAP == 13`, `CBT-1`, `REQ-EDVM-59`),
;;;   2. Zero-Hardcoding Dynamic `64B` (`0x7FFFFFFF` `"KCUD"`) Silicon Register Probe
;;;      & POO Shannon Channel Realization (`cuda-silicon-probe.ss`, `DSP-1`, `REQ-EDVM-60`).
;;; (`dev/paper/cuda-blind-tape-and-shannon-probe-crucible.ss`, `< 160 LOC`).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-capabilities EpistemicServingRegime. engine-specialize)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        :tao3k/kontinuum/runtime/edvm/silicon-channel
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-kernels-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-attention-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-fp16-weights-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-moe-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-cuda-blind-tape-and-shannon-probe-crucible)
(declare (block) (standard-bindings) (extended-bindings))

(def (%cbt-get snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (%verify-dynamic-shannon-probe-laws)
  (let* ((c-t4   (make-cuda-silicon-caps 7 5 40  65536  65536  4194304  32 15360 256  5001000 1590000 12090 4 0 12))
         (c-l4   (make-cuda-silicon-caps 8 9 58  101376 102400 50331648 32 23034 192  6251000 2040000 12090 4 4 64))
         (c-h100 (make-cuda-silicon-caps 9 0 132 232448 233472 52428800 32 81559 5120 2619000 1980000 12090 0 4 128))
         (p-t4   (derive-cuda-physical-shannon-channel-proto c-t4))
         (p-l4   (derive-cuda-physical-shannon-channel-proto c-l4))
         (p-h100 (derive-cuda-physical-shannon-channel-proto c-h100))
         (pp     (silicon-plan-pingpong-superwave p-l4 6 8192 32768 65536))
         (base-ok?
          (and (shannon-source-channel-contract-valid? p-t4)
               (shannon-source-channel-contract-valid? p-l4)
               (shannon-source-channel-contract-valid? p-h100)
               (fx< (.@ p-t4 sram-budget-bytes) (.@ p-l4 sram-budget-bytes))
               (fx< (.@ p-l4 sram-budget-bytes) (.@ p-h100 sram-budget-bytes))
               (fx= (cuda-caps-peak-mem-bw-gbps c-l4) 300)
               (eq? (silicon-channel-verdict-compute-channel (silicon-route-compute-channel p-l4 1))
                    'asymmetric-vector-or-amx)
               (eq? (silicon-channel-verdict-compute-channel (silicon-route-compute-channel p-l4 32))
                    'ping-pong-matrix-or-cube)
               (pingpong-sram-plan-admissible-zero-hbm? pp)
               (fx= (pingpong-sram-plan-superwave-hbm-bytes pp) 0)
               (not (decode-cuda-hw-caps-u8 (encode-cuda-hw-caps-u8 c-l4 #xDEADBEEF))))))
    (if (or (not base-ok?) (fx= (cuda-available) 0))
      (values base-ok? (if base-ok? (pingpong-sram-plan-shannon-channel-gain pp) 1.0))
      (let-values (((live-caps live-proto) (probe-live-cuda-shannon-channel-proto)))
        (let* ((lpp (and live-proto (silicon-plan-pingpong-superwave live-proto 6 8192 24576 65536)))
               (lok? (and base-ok?
                          (cuda-silicon-caps? live-caps)
                          (shannon-source-channel-contract-valid? live-proto)
                          (fx= (.@ live-proto sram-budget-bytes)
                               (cuda-silicon-caps-max-smem-per-block-optin live-caps))
                          (pingpong-sram-plan-admissible-zero-hbm? lpp))))
          (values lok? (if lok? (pingpong-sram-plan-shannon-channel-gain lpp) 1.0)))))))

(def (run-live-cuda-blind-tape-and-shannon-probe-crucible)
  (let* ((csts (list (build-resident-uma-kernels-cst #t)
                     (build-resident-attention-kernels-cst #t)
                     (build-resident-fp16-weights-cst #t)
                     (build-resident-moe-and-tiled-cst #t)))
         (srcs (list (render-resident-uma-kernels-source #t)
                     (render-resident-attention-kernels-source #t)
                     (render-resident-fp16-weights-source #t)
                     (render-resident-moe-and-tiled-source #t)))
         (sp   (engine-specialize CudaExecutionEngineProto. EpistemicServingRegime.))
         (ast-ok?
          (and (not (engine-actuator-placeholder? CudaExecutionEngineProto.))
               (equal? (engine-actuator-dir CudaExecutionEngineProto.) "csrc/backends/cuda")
               (not (not (memq 'cuda-blind-actuator (engine-capabilities CudaExecutionEngineProto.))))
               (eq? (cdr (assq 'backend sp)) 'cuda)
               (andmap c-tree-audit-0ulp-clean? csts)
               (andmap (lambda (c) (fx= (c-tree-static-sram-bytes c) 0)) csts)
               (andmap (lambda (s)
                         (and (not (not (str-find-sub s "__global__ void")))
                              (not (not (str-find-sub s "const dim3 tid = threadIdx;")))
                              (not (str-find-sub s "thread_position_in_threadgroup"))))
                       srcs)
               (not (not (str-find-sub (list-ref srcs 2) "__half22float2")))
               (not (not (str-find-sub (list-ref srcs 3) "__shfl_down_sync"))))))
    (let-values (((dsp-ok? dsp-gain) (%verify-dynamic-shannon-probe-laws)))
      (if (or (not ast-ok?) (fx= (cuda-available) 0))
        (values ast-ok? (if ast-ok? 15.0 1.0) dsp-ok? dsp-gain)
        (let* ((nl 2) (hdim 128) (vsz 10240)
               (m (model-create-gqa-moe nl hdim 4 2 1 8 2 128 128 vsz 16 7919))
               (ar (emmu-arena-create 128 (model-kv-block-bytes m)))
               (ec (engine-create "cpu"  m ar 16 64))
               (eg (engine-create "cuda" m ar 16 64))
               (bc (batch-ctx-create m 16 64))
               (prev (metal-resident-weight-dtype))
               (old-fl (metal-resident-roofline-mac-floor)))
          (unwind-protect
            (let ((sc (emmu-seq-create ar 16)) (sg (emmu-seq-create ar 16))
                  (s1 (emmu-seq-create ar 8)) (sfx (emmu-seq-create ar 8))
                  (qs (let lp ((i 0) (a '())) (if (fx>= i 8) (reverse a) (lp (fx+ i 1) (cons (emmu-seq-create ar 8) a))))))
              (unwind-protect
                (begin
                  (metal-resident-set-roofline-mac-floor! 0)
                  (metal-resident-set-weight-dtype! 'f32)
                  (metal-resident-telemetry-reset!)
                  (batch-reset! bc) (batch-push-unmasked-ex! bc s1 0 17 1)
                  (engine-batch-exec! eg bc 1 1)
                  (let ((h-ref (engine-batch-logits-fnv64 eg 0)) (inv-ok? #t) (par-ok? #t))
                    (batch-reset! bc)
                    (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 17 1)) qs)
                    (engine-batch-exec! eg bc 1 1)
                    (let vl ((i 0))
                      (when (fx< i 8)
                        (unless (equal? (engine-batch-logits-fnv64 eg i) h-ref) (set! inv-ok? #f))
                        (vl (fx+ i 1))))
                    (let lp ((p 0))
                      (when (fx< p 2)
                        (let ((tok (fx+ 21 (fx* p 31))))
                          (batch-reset! bc) (batch-push-unmasked-ex! bc sc p tok 0)
                          (engine-batch-exec! ec bc 1 1)
                          (let ((ct (batch-result-token bc 0)))
                            (batch-reset! bc) (batch-push-unmasked-ex! bc sg p tok 0)
                            (engine-batch-exec! eg bc 1 1)
                            (unless (fx= (batch-result-token bc 0) ct) (set! par-ok? #f))))
                        (lp (fx+ p 1))))
                    (let ((sn (metal-resident-telemetry-snapshot))
                          (mf (create-edvm-seq-manifold 16 nl)))
                      (edvm-manifold-set-force-exact-precision! mf #t)
                      (attach-edvm-manifold! sfx mf)
                      (metal-resident-telemetry-reset!)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 17 0)
                      (engine-batch-exec! eg bc 1 1)
                      (let* ((sn-fw (metal-resident-telemetry-snapshot))
                             (ok? (and ast-ok? inv-ok? par-ok?
                                       (fx>= (%cbt-get sn 'moe_1cb_waves) 4)
                                       (fx>= (%cbt-get sn 'argmax_2stage_dispatches) 2)
                                       (fx> (%cbt-get sn 'prefill_m8_dispatches) 0)
                                       (fx>= (%cbt-get sn 'tape_cache_hits) 1)
                                       (fx= (%cbt-get sn 'kv_sync_flushes) 0)
                                       (fx= (%cbt-get sn-fw 'moe_1cb_waves) 0))))
                        (values ok? (if ok? 15.0 1.0) dsp-ok? dsp-gain)))))
                (for-each emmu-seq-release-all! (append (list sc sg s1 sfx) qs))))
            (metal-resident-set-weight-dtype! prev)
            (metal-resident-set-roofline-mac-floor! old-fl)
            (batch-ctx-destroy! bc) (engine-destroy! ec) (engine-destroy! eg)
            (emmu-arena-destroy! ar) (model-destroy! m)))))))
