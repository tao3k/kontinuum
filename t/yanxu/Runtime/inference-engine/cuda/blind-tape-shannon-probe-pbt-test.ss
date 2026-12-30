;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live NVIDIA CUDA Verification Suite for Zero-Graph Blind
;;; `256B` Dispatch-Tape Actuator (`CBT-1`) & Zero-Hardcoding Dynamic CUDA
;;; Silicon Register Shannon Probe (`DSP-1`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-capabilities EpistemicServingRegime. engine-specialize)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 make-blind-gpu-device-capability with-blind-gpu-device-capability)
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
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch)

(export cuda-blind-tape-and-shannon-probe-pbt-test)

(def (%tget snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (%make-mock-cuda-cap caps-u8)
  (let ((loaded-srcs '()))
    (cons
      (make-blind-gpu-device-capability
        'hermetic-cuda-probe-mock
        (lambda () '(mock-cuda-dev . 1))
        (lambda (_d) (void))
        (lambda (_d _nb _k) 1)
        (lambda (_d _p _o _l) 0)
        (lambda (_d _b _o _s _n) 0)
        (lambda (_d bid off dst nb)
          (if (and (= bid +cuda-caps-buf-sentinel+)
                   (u8vector? dst)
                   (fx<= (fx+ off nb) (u8vector-length caps-u8)))
            (begin
              (let lp ((i 0))
                (when (fx< i nb)
                  (u8vector-set! dst i (u8vector-ref caps-u8 (fx+ off i)))
                  (lp (fx+ i 1))))
              0)
            -1))
        (lambda (_sd _sb _so _dd _db _do _nb) 0)
        (lambda (_d slot src _fm)
          (set! loaded-srcs (cons (cons slot src) loaded-srcs))
          0)
        (lambda (_d _s _fn _hc0 _c0 _hc1 _c1) 0)
        (lambda (_d _t _nd) 0)
        (lambda (_d _tk) 1)
        (lambda (_d _tk) 0)
        (lambda (_d) (void)))
      (lambda () loaded-srcs))))

(def cuda-blind-tape-and-shannon-probe-pbt-test
  (test-suite "NVIDIA CUDA Blind 256B Dispatch-Tape & Zero-Hardcoding Shannon Probe (CBT/DSP)"

    (test-case "CBT-1: All 4 resident shader units (20 kernels) emit Audit0ULP-clean CUDA C++ (0 SRAM, 0 MSL leaks)"
      (let ((csts (list (build-resident-uma-kernels-cst #t)
                        (build-resident-attention-kernels-cst #t)
                        (build-resident-fp16-weights-cst #t)
                        (build-resident-moe-and-tiled-cst #t)))
            (srcs (list (render-resident-uma-kernels-source #t)
                        (render-resident-attention-kernels-source #t)
                        (render-resident-fp16-weights-source #t)
                        (render-resident-moe-and-tiled-source #t))))
        (for-each
          (lambda (cst src)
            (check (c-tree-audit-0ulp-clean? cst) => #t)
            (check (c-tree-static-sram-bytes cst) => 0)
            (check (not (not (str-find-sub src "__global__ void"))) => #t)
            (check (not (not (str-find-sub src "const dim3 tid = threadIdx;"))) => #t)
            (check (not (not (str-find-sub src "const dim3 gid = blockIdx;"))) => #t)
            (check (str-find-sub src "thread_position_in_threadgroup") => #f)
            (check (str-find-sub src "threadgroup_position_in_grid") => #f)
            (check (str-find-sub src "as_type<half4>") => #f)
            (check (str-find-sub src "simd_shuffle_down") => #f))
          csts srcs)
        (check (not (not (str-find-sub (list-ref srcs 2) "__half22float2"))) => #t)
        (check (not (not (str-find-sub (list-ref srcs 3) "__shfl_down_sync"))) => #t)))

    (test-case "DSP-1: Zero-hardcoding 64B register probe derives checked POO Shannon channel across Turing/Ada/Hopper + 32 PBT configs"
      (let* ((c-t4   (make-cuda-silicon-caps 7 5 40  65536  65536  4194304  32 15360 256  5001000 1590000 12090 4 0 12))
             (c-l4   (make-cuda-silicon-caps 8 9 58  101376 102400 50331648 32 23034 192  6251000 2040000 12090 4 4 99))
             (c-h100 (make-cuda-silicon-caps 9 0 132 232448 233472 52428800 32 81559 5120 2619000 1980000 12090 0 4 512))
             (p-t4   (derive-cuda-physical-shannon-channel-proto c-t4))
             (p-l4   (derive-cuda-physical-shannon-channel-proto c-l4))
             (p-h100 (derive-cuda-physical-shannon-channel-proto c-h100)))
        (check (shannon-source-channel-contract-valid? p-t4) => #t)
        (check (shannon-source-channel-contract-valid? p-l4) => #t)
        (check (shannon-source-channel-contract-valid? p-h100) => #t)
        (check (cuda-caps-peak-mem-bw-gbps c-t4) => 320)
        (check (cuda-caps-peak-mem-bw-gbps c-l4) => 300)
        (check (cuda-caps-peak-mem-bw-gbps c-h100) => 3352)
        (check (< (.@ p-t4 sram-budget-bytes) (.@ p-l4 sram-budget-bytes)) => #t)
        (check (< (.@ p-l4 sram-budget-bytes) (.@ p-h100 sram-budget-bytes)) => #t)
        (check (.@ p-l4 tile-row-granularity) => 16)
        ;; Post-Shannon wakeup-knee routing & 2-bank Ping-Pong Super-Wave zero-HBM law on L4 registers
        (check (silicon-channel-verdict-compute-channel (silicon-route-compute-channel p-l4 1))
               => 'asymmetric-vector-or-amx)
        (check (silicon-channel-verdict-compute-channel (silicon-route-compute-channel p-l4 32))
               => 'ping-pong-matrix-or-cube)
        (let ((pp (silicon-plan-pingpong-superwave p-l4 6 8192 32768 65536)))
          (check (pingpong-sram-plan-admissible-zero-hbm? pp) => #t)
          (check (pingpong-sram-plan-superwave-hbm-bytes pp) => 0))
        ;; Fail-closed rejection on bad magic or zero SM count
        (check (decode-cuda-hw-caps-u8 (encode-cuda-hw-caps-u8 c-l4 #xDEADBEEF)) => #f)
        (check (decode-cuda-hw-caps-u8
                 (encode-cuda-hw-caps-u8 (make-cuda-silicon-caps 8 9 0 101376 102400 1024 32 1024 192 1000 1000 1 0 0 0)))
               => #f)
        ;; 32 deterministic PBT register trials
        (let lp ((t 1))
          (when (fx<= t 32)
            (let* ((cc-maj (fx+ 7 (fxmodulo t 4)))
                   (cc-min (fxmodulo (fx* t 3) 10))
                   (sms    (fx+ 8 (fx* t 4)))
                   (smem   (fx* (fx+ 32 (fx* t 6)) 1024))
                   (bus    (fx* 64 (fx+ 1 (fxmodulo t 16))))
                   (mclk   (fx* 1000 (fx+ 1200 (fx* t 150))))
                   (sclk   (fx* 1000 (fx+ 1100 (fx* t 30))))
                   (caps   (make-cuda-silicon-caps cc-maj cc-min sms smem smem
                             (fx* t 1048576) 32 (fx* t 1024) bus mclk sclk 12090 0 0 0))
                   (pair   (%make-mock-cuda-cap (encode-cuda-hw-caps-u8 caps))))
              (with-blind-gpu-device-capability (car pair)
                (lambda ()
                  (let-values (((rd-caps rd-proto) (probe-live-cuda-shannon-channel-proto)))
                    (check (cuda-silicon-caps? rd-caps) => #t)
                    (check (.@ rd-proto sram-budget-bytes) => smem)
                    (check (shannon-source-channel-contract-valid? rd-proto) => #t)))))
            (lp (fx+ t 1))))))

    (test-case "CBT-2: POO CudaExecutionEngineProto. CLOS-MOP capabilities, auto-resolution & CUDA shader routing"
      (check (engine-actuator-placeholder? CudaExecutionEngineProto.) => #f)
      (check (engine-actuator-dir CudaExecutionEngineProto.) => "csrc/backends/cuda")
      (check (not (not (memq 'cuda-blind-actuator (engine-capabilities CudaExecutionEngineProto.)))) => #t)
      (let ((sp (engine-specialize CudaExecutionEngineProto. EpistemicServingRegime.)))
        (check (cdr (assq 'backend sp)) => 'cuda)
        (check (cdr (assq 'dispatch sp)) => 'forced-first-cuda-blind-actuator))
      (check (linear-active-provider-name "cuda" "f16" 0) => "cuda-blind-tape-0ulp")
      (check (attn-active-provider-name "cuda" "gqa" 0 128) => "cuda-flash-gqa")
      (let* ((caps (make-cuda-silicon-caps 8 9 58 101376 102400 50331648 32 23034 192 6251000 2040000 12090 0 0 0))
             (pair (%make-mock-cuda-cap (encode-cuda-hw-caps-u8 caps))))
        (parameterize ((current-resident-gpu-target-cuda? #t))
          (with-blind-gpu-device-capability (car pair)
            (lambda ()
              (check (cuda-available) => 1)
              (check (metal-available) => 0)
              (check (.@ (resolve-execution-engine-proto "auto") backend-name) => "cuda")
              (let ((ctx (metal-resident-acquire-for-owner! (gensym 'hermetic-cuda-owner))))
                (check (metal-resident-ctx? ctx) => #t)
                (let ((srcs ((cdr pair))))
                  (check (length srcs) => 4)
                  (for-each
                    (lambda (entry)
                      (check (not (not (str-find-sub (cdr entry) "__global__ void"))) => #t))
                    srcs))))))))

    (test-case "CBT-3: Live physical NVIDIA CUDA silicon 0-ULP FNV-64 batch invariance, MoE, FP16, 2-Stage Argmax & COW KV"
      (if (fx= (cuda-available) 0)
        (displayln "[CBT-SKIP] Physical NVIDIA CUDA GPU not active on this host")
        (let-values (((caps proto) (probe-live-cuda-shannon-channel-proto)))
          (check (cuda-silicon-caps? caps) => #t)
          (check (shannon-source-channel-contract-valid? proto) => #t)
          (check (>= (cuda-silicon-caps-cc-major caps) 7) => #t)
          (check (> (cuda-silicon-caps-sm-count caps) 0) => #t)
          (check (> (cuda-silicon-caps-max-smem-per-block-optin caps) 0) => #t)
          ;; 1. Whole-model 1-CB GQA-MoE exact M=1 == 4 == 8 == 16 0-ULP FNV-64 parity (F32 & F16) + CPU winner parity + FP64 firewall
          (let* ((model  (model-create-gqa-moe 2 256 4 2 1 8 2 256 256 512 16 303))
                 (arena  (emmu-arena-create 128 (model-kv-block-bytes model)))
                 (ecpu   (engine-create "cpu"  model arena 32 128))
                 (ecuda  (engine-create "cuda" model arena 32 128))
                 (old-fl (metal-resident-roofline-mac-floor))
                 (old-dt (metal-resident-weight-dtype)))
            (unwind-protect
              (begin
                (metal-resident-set-roofline-mac-floor! 0)
                (for-each
                  (lambda (dt)
                    (metal-resident-set-weight-dtype! dt)
                    (metal-resident-telemetry-reset!)
                    (let ((h-ref #f) (cpu-tok #f))
                      (let ((sc (emmu-seq-create arena 8))
                            (bc (batch-ctx-create model 1 64)))
                        (unwind-protect
                          (begin
                            (batch-reset! bc) (batch-push-unmasked-ex! bc sc 0 42 1)
                            (check (engine-batch-exec! ecpu bc 1 1) => 1)
                            (set! cpu-tok (batch-result-token bc 0)))
                          (batch-ctx-destroy! bc) (emmu-seq-release-all! sc)))
                      (for-each
                        (lambda (m-sz)
                          (let* ((seqs (let lp ((i 0) (acc '()))
                                         (if (fx>= i m-sz) (reverse acc)
                                           (lp (fx+ i 1) (cons (emmu-seq-create arena 8) acc)))))
                                 (bc   (batch-ctx-create model m-sz 64)))
                            (unwind-protect
                              (begin
                                (batch-reset! bc)
                                (for-each (lambda (s) (batch-push-unmasked-ex! bc s 0 42 1)) seqs)
                                (check (engine-batch-exec! ecuda bc 1 1) => m-sz)
                                (check (batch-result-token bc 0) => cpu-tok)
                                (let ((h0 (engine-batch-logits-fnv64 ecuda 0)))
                                  (if (not h-ref) (set! h-ref h0) (check h0 => h-ref))
                                  (let vl ((i 1))
                                    (when (fx< i m-sz)
                                      (check (engine-batch-logits-fnv64 ecuda i) => h-ref)
                                      (vl (fx+ i 1))))))
                              (batch-ctx-destroy! bc)
                              (for-each emmu-seq-release-all! seqs))))
                        '(1 4 8 16)))
                    (let ((snap (metal-resident-telemetry-snapshot)))
                      (check (> (%tget snap 'prefill_m8_dispatches) 0) => #t)
                      (check (> (%tget snap 'moe_1cb_waves) 0) => #t)
                      (check (%tget snap 'kv_sync_flushes) => 0)))
                  '(f32 f16))
                ;; FP64 firewall bypass
                (let* ((s-fw (emmu-seq-create arena 8))
                       (mf   (create-edvm-seq-manifold 16 2))
                       (bc   (batch-ctx-create model 2 32)))
                  (unwind-protect
                    (begin
                      (edvm-manifold-set-force-exact-precision! mf #t)
                      (attach-edvm-manifold! s-fw mf)
                      (metal-resident-telemetry-reset!)
                      (batch-reset! bc) (batch-push-unmasked-ex! bc s-fw 0 9 1)
                      (check (engine-batch-exec! ecuda bc 1 1) => 1)
                      (check (%tget (metal-resident-telemetry-snapshot) 'moe_1cb_waves) => 0))
                    (batch-ctx-destroy! bc) (emmu-seq-release-all! s-fw))))
              (metal-resident-set-weight-dtype! old-dt)
              (metal-resident-set-roofline-mac-floor! old-fl)
              (engine-destroy! ecpu) (engine-destroy! ecuda)
              (emmu-arena-destroy! arena) (model-destroy! model)))
          ;; 2. V=16387 Two-Stage P=32 Multi-Block Argmax + Deferred KV COW fork hydration
          (let* ((vsz    16387)
                 (model  (model-create 1 128 4 2 256 vsz 16 404))
                 (arena  (emmu-arena-create 64 (model-kv-block-bytes model)))
                 (ecpu   (engine-create "cpu"  model arena 16 64))
                 (ecuda  (engine-create "cuda" model arena 16 64))
                 (sc     (emmu-seq-create arena 16))
                 (sg     (emmu-seq-create arena 16))
                 (bc-c   (batch-ctx-create model 4 64))
                 (bc-g   (batch-ctx-create model 4 64))
                 (old-fl (metal-resident-roofline-mac-floor)))
            (unwind-protect
              (begin
                (metal-resident-set-roofline-mac-floor! 0)
                (metal-resident-telemetry-reset!)
                (batch-reset! bc-c) (batch-push-unmasked-ex! bc-c sc 0 19 0)
                (batch-reset! bc-g) (batch-push-unmasked-ex! bc-g sg 0 19 0)
                (check (engine-batch-exec! ecpu bc-c 1 1) => 1)
                (check (engine-batch-exec! ecuda bc-g 1 1) => 1)
                (check (batch-result-token bc-g 0) => (batch-result-token bc-c 0))
                (check (> (%tget (metal-resident-telemetry-snapshot) 'argmax_2stage_dispatches) 0) => #t)
                (let ((fc (emmu-seq-fork sc)) (fg (emmu-seq-fork sg)))
                  (unwind-protect
                    (begin
                      (batch-reset! bc-c) (batch-push-unmasked-ex! bc-c fc 1 23 0)
                      (batch-reset! bc-g) (batch-push-unmasked-ex! bc-g fg 1 23 0)
                      (check (engine-batch-exec! ecpu bc-c 1 1) => 1)
                      (check (engine-batch-exec! ecuda bc-g 1 1) => 1)
                      (check (batch-result-token bc-g 0) => (batch-result-token bc-c 0)))
                    (emmu-seq-release-all! fc) (emmu-seq-release-all! fg))))
              (metal-resident-set-roofline-mac-floor! old-fl)
              (batch-ctx-destroy! bc-c) (batch-ctx-destroy! bc-g)
              (emmu-seq-release-all! sc) (emmu-seq-release-all! sg)
              (engine-destroy! ecpu) (engine-destroy! ecuda)
              (emmu-arena-destroy! arena) (model-destroy! model))))))))
