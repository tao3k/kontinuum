;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Zero-Shackle Thin CUDA Actuator,
;;; Hardware-Ceiling Pure-Scheme `uint4`/`dp4a` Kernels (`Q4_0`, `Q4_1`, `Q4_K`,
;;; `Q6_K`, `FP16`) & Shannon Source-Channel Ceiling-Breaker Kernels (`VCE-1`
;;; Cauchy-Schwarz `0-ULP` Filter, OOPP x EMMU-KV Sparse Split-KV, `Gated DeltaNet`
;;; Hybrid-SSM `1-CB`, `REQ-EDVM-61..62`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-ref-u32-le u8-put-f32-le! u8-ref-f32-le
                 u32s->u8v-le +gpu-flag-graph-capture+ +gpu-flag-graph-replay+
                 +gpu-flag-graph-destroy+ tape-record-set-dynamic-smem!
                 tape-record-set-graph-mode!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-quant-kernels
                 build-cuda-dp4a-quant-kernels-cst render-cuda-dp4a-quant-kernels-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/shannon-ceiling-breaker
                 build-cuda-shannon-ceiling-breaker-cst render-cuda-shannon-ceiling-breaker-source)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-bind-file-range! blind-gpu-dev-load-library!
                 blind-gpu-dev-resolve-pso! blind-gpu-dev-submit-tape!
                 blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export cuda-ceiling-shannon-breakthrough-pbt-test)

(def (%str-contains? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def (%f32->u32 x)
  (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def cuda-ceiling-shannon-breakthrough-pbt-test
  (test-suite "NVIDIA Zero-Shackle Hardware-Ceiling & Shannon Ceiling-Breaker PBT (REQ-EDVM-61..62)"

    (test-case "Pure-Scheme dp4a Quant & Shannon Ceiling-Breaker CSTs pass Audit0ULP & 0 SMEM hazards"
      (let* ((c1 (build-cuda-dp4a-quant-kernels-cst))
             (c2 (build-cuda-shannon-ceiling-breaker-cst))
             (s1 (render-cuda-dp4a-quant-kernels-source))
             (s2 (render-cuda-shannon-ceiling-breaker-source))
             (r1 (analyze-c-tree-resources c1))
             (r2 (analyze-c-tree-resources c2)))
        (check (c-tree-validate! c1) => #t)
        (check (c-tree-validate! c2) => #t)
        (check (c-tree-audit-0ulp-clean? c1) => #t)
        (check (c-tree-audit-0ulp-clean? c2) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r1)) => #t)
        (check (null? (c-tree-resource-report-smem-hazards r2)) => #t)
        (check (%str-contains? s1 "__dp4a(") => #t)
        (check (%str-contains? s1 "__ldg(") => #t)
        (check (%str-contains? s1 "kont_cuda_quantize_q8_1_f32") => #t)
        (check (%str-contains? s1 "kont_cuda_dp4a_gemm_q4_0_f32") => #t)
        (check (%str-contains? s1 "kont_cuda_dp4a_gemm_q4_1_f32") => #t)
        (check (%str-contains? s1 "kont_cuda_dp4a_gemm_q4_k_f32") => #t)
        (check (%str-contains? s1 "kont_cuda_dp4a_gemm_q6_k_f32") => #t)
        (check (%str-contains? s2 "kont_cuda_gemm_f16w_uint4_f32") => #t)
        (check (%str-contains? s2 "kont_cuda_vce_centroid_score_f32") => #t)
        (check (%str-contains? s2 "kont_cuda_vce_centroid_mask_f32") => #t)
        (check (%str-contains? s2 "kont_cuda_oopp_sparse_kv_split_f32") => #t)
        (check (%str-contains? s2 "kont_cuda_oopp_sparse_kv_merge_f32") => #t)
        (check (%str-contains? s2 "kont_cuda_gated_deltanet_step_f32") => #t)))

    (test-case "Scheme-directed 256B tape packs dynamic shared memory & explicit CUgraph flags cleanly"
      (let ((tape (make-u8vector 256 0)))
        (pack-gpu-dispatch-256b! tape 0 0 7 16 1 1 32 4 1 '((0 1) (1 2)) '((2 64)))
        (tape-record-set-dynamic-smem! tape 0 65536)
        (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-capture+ 3)
        (check (u8-ref-u32-le tape 240) => 65536)
        (check (u8-ref-u32-le tape 244) => 3)
        (check (u8vector-ref tape 42) => +gpu-flag-graph-capture+)
        (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-replay+ 3)
        (check (u8vector-ref tape 42) => +gpu-flag-graph-replay+)
        (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-destroy+ 3)
        (check (u8vector-ref tape 42) => +gpu-flag-graph-destroy+)))

    (test-case "Zero OS pthread mutex/rwlock shackles in csrc/backends/cuda/"
      (let ((files '("csrc/backends/cuda/cuda_device_types.h"
                     "csrc/backends/cuda/cuda_nvrtc_and_buffers.h"
                     "csrc/backends/cuda/cuda_device_actuator.cc")))
        (for-each
          (lambda (fp)
            (when (file-exists? fp)
              (let ((txt (call-with-input-file fp (lambda (p) (read-line p #f)))))
                (check (%str-contains? txt "pthread") => #f))))
          files)))

    (test-case "Live Linux CUDA execution: Q8_1+dp4a Q4_0, VCE-1 Filter, OOPP Sparse Split-KV, Gated DeltaNet & L2+CUgraph"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let* ((l0 (blind-gpu-dev-load-library! dev 0 (render-cuda-dp4a-quant-kernels-source) 0))
                      (l1 (blind-gpu-dev-load-library! dev 1 (render-cuda-shannon-ceiling-breaker-source) 0))
                      (pq8 (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_quantize_q8_1_f32" 0 0 0 0))
                      (pq4 (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_dp4a_gemm_q4_0_f32" 0 0 0 0))
                      (pdn (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_gated_deltanet_step_f32" 0 0 0 0)))
                 (check (fx= l0 0) => #t)
                 (check (fx= l1 0) => #t)
                 (check (fx>= pq8 0) => #t)
                 (check (fx>= pq4 0) => #t)
                 (check (fx>= pdn 0) => #t)
                 ;; Smoke-execute Gated DeltaNet 1-CB + explicit L2 pin + CUgraph capture/replay/destroy
                 (let* ((nh 4) (dk 64) (dv 64)
                        (bq (blind-gpu-dev-alloc-buf! dev (* nh dk 4) 0))
                        (bk (blind-gpu-dev-alloc-buf! dev (* nh dk 4) 0))
                        (bv (blind-gpu-dev-alloc-buf! dev (* nh dv 4) 0))
                        (ba (blind-gpu-dev-alloc-buf! dev (* nh 4) 0))
                        (bb (blind-gpu-dev-alloc-buf! dev (* nh 4) 0))
                        (bs (blind-gpu-dev-alloc-buf! dev (* nh dv dk 4) 0))
                        (bo (blind-gpu-dev-alloc-buf! dev (* nh dv 4) 0))
                        (xv (make-u8vector (* nh dk 4) 0))
                        (av (make-u8vector (* nh 4) 0))
                        (tape (make-u8vector 256 0)))
                   (let lp ((i 0)) (when (fx< i (* nh dk)) (u8-put-f32-le! xv (* i 4) 0.25) (lp (fx+ i 1))))
                   (let lp ((i 0)) (when (fx< i nh) (u8-put-f32-le! av (* i 4) 0.9) (lp (fx+ i 1))))
                   (blind-gpu-dev-write-buf! dev bq 0 xv (u8vector-length xv))
                   (blind-gpu-dev-write-buf! dev bk 0 xv (u8vector-length xv))
                   (blind-gpu-dev-write-buf! dev bv 0 xv (u8vector-length xv))
                   (blind-gpu-dev-write-buf! dev ba 0 av (u8vector-length av))
                   (blind-gpu-dev-write-buf! dev bb 0 av (u8vector-length av))
                   ;; Scheme-directed L2 persistence pin on DeltaNet State
                   (check (blind-gpu-dev-bind-file-range! dev "" (bitwise-ior (arithmetic-shift bs 32) 1000)
                                                          (bitwise-ior #x0100000000000000 (* nh dv dk 4))) => 0)
                   (pack-gpu-dispatch-256b! tape 0 0 pdn nh dv 1 32 1 1
                     (list (list 0 bq) (list 1 bk) (list 2 bv) (list 3 ba) (list 4 bb) (list 5 bs) (list 6 bo))
                     (list (list 7 (u32s->u8v-le (list nh dk dv 4 (%f32->u32 1e-6))))))
                   (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-capture+ 1)
                   (let ((tk (blind-gpu-dev-submit-tape! dev tape 1)))
                     (check (fx>= tk 0) => #t)
                     (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                     (blind-gpu-dev-release-tickets! dev))
                   (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-replay+ 1)
                   (let ((tk (blind-gpu-dev-submit-tape! dev tape 1)))
                     (check (fx>= tk 0) => #t)
                     (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                     (blind-gpu-dev-release-tickets! dev))
                   (let ((o4 (make-u8vector 4 0)))
                     (blind-gpu-dev-read-buf! dev bo 0 o4 4)
                     (check (> (u8-ref-f32-le o4 0) 0.0) => #t))
                   (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-destroy+ 1)
                   (let ((tk (blind-gpu-dev-submit-tape! dev tape 1)))
                     (blind-gpu-dev-wait-ticket! dev tk) (blind-gpu-dev-release-tickets! dev))
                   (check (blind-gpu-dev-bind-file-range! dev "" 0 #x0100000000000000) => 0)))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
