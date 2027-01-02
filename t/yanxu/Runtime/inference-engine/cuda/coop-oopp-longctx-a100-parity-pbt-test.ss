;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for 8-Warp Cooperative `128-bit float4` `OOPP` Long-Context
;;; Decode, Causal Batch, and Bit-Exact `(pos0 + depth[j]) & 7` Tree Attention
;;; (`REQ-EDVM-76`, `0` C Edits, `Audit0ULP` Clean, `0` SMEM Hazards)
;;; (`t/yanxu/Runtime/inference-engine/cuda/coop-oopp-longctx-a100-parity-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-fused-ops fused.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/spec-prefill-ops spec.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/hybrid-spec-tree-ops tree-ast.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/hybrid-spec-tree tree-eng.))

(export cuda-coop-oopp-longctx-a100-parity-pbt-test)

(def (%next-rng s) (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

;; Pure mathematical verifier: `(pos0 + depth[j]) mod 8` along any topological tree ancestor chain
;; partitions logical positions identically to sequential `M=1` `t mod 8 == wid`!
(def (%tree-warp-partition-exact? plan pos0)
  (let* ((dv (tree-eng.cuda-spec-tree-plan-depths plan))
         (mv (tree-eng.cuda-spec-tree-plan-anc-masks plan))
         (M  (vector-length dv)))
    (let lp-m ((m 0))
      (if (fx>= m M) #t
        (let* ((anc   (vector-ref mv m))
               (dm    (vector-ref dv m))
               (total (fx+ (fx+ pos0 dm) 1))
               (ok-w?
                (let lp-w ((wid 0))
                  (if (fx>= wid 8) #t
                    (let* ((seq-pos
                            (let s ((t wid) (acc '()))
                              (if (fx>= t total) (reverse acc) (s (fx+ t 8) (cons t acc)))))
                           (tree-pos
                            (let* ((pfx (let p ((t wid) (acc '()))
                                          (if (fx>= t pos0) (reverse acc) (p (fx+ t 8) (cons t acc)))))
                                   (anc-l (let a ((j 0) (acc '()))
                                            (if (fx>= j M) (reverse acc)
                                              (if (and (fx= (bitwise-and (arithmetic-shift anc (fx- j)) 1) 1)
                                                       (fx= (fxand (fx+ pos0 (vector-ref dv j)) 7) wid))
                                                (a (fx+ j 1) (cons (fx+ pos0 (vector-ref dv j)) acc))
                                                (a (fx+ j 1) acc))))))
                              (append pfx anc-l))))
                      (and (equal? seq-pos tree-pos) (lp-w (fx+ wid 1))))))))
          (and ok-w? (lp-m (fx+ m 1))))))))

(def cuda-coop-oopp-longctx-a100-parity-pbt-test
  (test-suite "8-Warp Cooperative float4 OOPP Long-Context & Tree 0-ULP Parity"

    (test-case "All 3 cooperative float4 OOPP ASTs pass Audit0ULP, 0 SMEM hazards, and zero Flash pollution"
      (let* ((c1 (fused.build-cuda-whole-model-fused-ops-cst))
             (s1 (fused.render-cuda-whole-model-fused-ops-source))
             (c2 (spec.build-cuda-whole-model-spec-prefill-cst))
             (s2 (spec.render-cuda-whole-model-spec-prefill-source))
             (c3 (tree-ast.build-cuda-hybrid-spec-tree-cst))
             (s3 (tree-ast.render-cuda-hybrid-spec-tree-source)))
        (for-each (lambda (c s)
                    (check (c-tree-validate! c) => #t)
                    (check (c-tree-audit-0ulp-clean? c) => #t)
                    (check (null? (c-tree-resource-report-smem-hazards (analyze-c-tree-resources c))) => #t)
                    (check (not (not (str-find-sub s "float4"))) => #t)
                    (check (not (not (str-find-sub s "osh[2048]"))) => #t)
                    (check (not (str-find-sub s "FlashAttention")) => #t))
                  (list c1 c2 c3) (list s1 s2 s3))))

    (test-case "Randomized bit-exact 8-warp partition identity across 64 tree topologies and long contexts"
      (let lp ((i 0) (st 20270102))
        (when (fx< i 64)
          (let* ((s1   (%next-rng st))
                 (M    (fx+ 2 (fxmodulo s1 7)))
                 (pos0 (fx+ 1 (fxmodulo (fxquotient s1 7) 2048)))
                 (pars (let mk ((m 1) (acc '(-1)) (r s1))
                         (if (fx>= m M) (reverse acc)
                           (let ((nr (%next-rng r)))
                             (mk (fx+ m 1) (cons (fxmodulo nr m) acc) nr)))))
                 (toks (let mk ((m 0) (acc '())) (if (fx>= m M) (reverse acc) (mk (fx+ m 1) (cons (fx+ 10 m) acc)))))
                 (plan (tree-eng.cuda-make-spec-tree-plan toks pars)))
            (check (%tree-warp-partition-exact? plan pos0) => #t)
            (lp (fx+ i 1) s1)))))

    (test-case "Live NVRTC compilation of all 3 8-warp cooperative float4 OOPP kernels on physical CUDA"
      (if (fx= (cuda-available) 0)
        (check #t => #t)
        (begin
          (dock-blind-gpu-device-capability!)
          (let ((dev (blind-gpu-dev-create)))
            (check (not (not dev)) => #t)
            (unwind-protect
              (begin
                (check (blind-gpu-dev-load-library! dev 3 (fused.render-cuda-whole-model-fused-ops-source) 0) => 0)
                (check (fx>= (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_oopp_gqa_decode_q8_1_f32" 0 0 0 0) 0) => #t)
                (check (blind-gpu-dev-load-library! dev 5
                         (string-append (spec.render-cuda-whole-model-spec-prefill-source) "\n"
                                        (tree-ast.render-cuda-hybrid-spec-tree-source)) 0) => 0)
                (check (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_oopp_gqa_causal_batch_q8_1_f32" 0 0 0 0) 0) => #t)
                (check (fx>= (blind-gpu-dev-resolve-pso! dev 5 "kont_cuda_oopp_gqa_tree_q8_1_f32" 0 0 0 0) 0) => #t))
              (blind-gpu-dev-close! dev))))))))
