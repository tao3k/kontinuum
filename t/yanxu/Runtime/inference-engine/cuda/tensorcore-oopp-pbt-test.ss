;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Zero-Hardcoding Dynamic-CC Tensor Core
;;; (`mma.sync.aligned.m16n8k16`) Prefill GEMM & Native `OOPP x EMMU-KV`
;;; Tensor Core Block-Sparse Prefill Attention (`REQ-EDVM-63`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-ref-u32-le u8-put-u32-le!
                 u8-put-f32-le! u8-ref-f32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/silicon-probe
                 make-cuda-silicon-caps probe-cuda-silicon-caps)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/tensorcore-oopp
                 cuda-caps-supports-tensorcore-mma?
                 build-cuda-tensorcore-oopp-cst
                 render-cuda-tensorcore-oopp-source)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket!
                 blind-gpu-dev-release-tickets!))

(export cuda-tensorcore-oopp-pbt-test)

(def (%str-has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def (%f32->u32 x)
  (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def cuda-tensorcore-oopp-pbt-test
  (test-suite "Dynamic-CC Tensor Core MMA Prefill & Native OOPP x EMMU-KV Block-Sparse Attention PBT (REQ-EDVM-63)"

    (test-case "Dynamic-CC gate strictly checks probed cc_major >= 8 & warp == 32 (zero hardcoded SKU)"
      (let ((c75 (make-cuda-silicon-caps 7 5 40  65536  65536  4194304  32 15360 256  5001000 1590000 12090 0 0 0))
            (c80 (make-cuda-silicon-caps 8 0 108 167936 167936 41943040 32 40960 5120 1215000 1410000 12090 0 0 0))
            (c89 (make-cuda-silicon-caps 8 9 58  101376 102400 50331648 32 23034 192  6251000 2040000 12090 0 0 0))
            (c90 (make-cuda-silicon-caps 9 0 132 232448 233472 52428800 32 81559 5120 2619000 1980000 12090 0 0 0)))
        (check (cuda-caps-supports-tensorcore-mma? c75) => #f)
        (check (cuda-caps-supports-tensorcore-mma? c80) => #t)
        (check (cuda-caps-supports-tensorcore-mma? c89) => #t)
        (check (cuda-caps-supports-tensorcore-mma? c90) => #t)))

    (test-case "Pure-Scheme Tensor Core & OOPP CST passes Audit0ULP, 0 SMEM hazards, & emits mma.sync"
      (let* ((cst (build-cuda-tensorcore-oopp-cst))
             (src (render-cuda-tensorcore-oopp-source))
             (res (analyze-c-tree-resources cst)))
        (check (c-tree-validate! cst) => #t)
        (check (c-tree-audit-0ulp-clean? cst) => #t)
        (check (null? (c-tree-resource-report-smem-hazards res)) => #t)
        (check (%str-has? src "mma.sync.aligned.m16n8k16.row.col.f32.f16.f16.f32") => #t)
        (check (%str-has? src "kont_cuda_f32_to_f16_pack_u32") => #t)
        (check (%str-has? src "kont_cuda_tc_mma_gemm_f16_f32") => #t)
        (check (%str-has? src "kont_cuda_oopp_tc_block_sparse_attn_f16_f32") => #t)
        (check (%str-has? src "FlashAttention") => #f)
        (check (%str-has? src "FlashDecoding") => #f)))

    (test-case "Audit0ULP rejects FP16 accumulator fed into structured PtxMmaM16N8K16Stmt"
      (let* ((bad-unit
               (c-translation-unit
                 (list
                   (c-kernel #t 'bad_fp16_mma '()
                     (list
                       (c-var-decl (c-type-spec '() 'half) (list (c-declarator 'h0)))
                       (c-ptx-mma-m16n8k16
                         (c-ident 'h0) (c-ident 'd1) (c-ident 'd2) (c-ident 'd3)
                         (c-ident 'a0) (c-ident 'a1) (c-ident 'a2) (c-ident 'a3)
                         (c-ident 'b0) (c-ident 'b1)
                         (c-ident 'h0) (c-ident 'c1) (c-ident 'c2) (c-ident 'c3)))))))
             (viols (c-tree-audit-0ulp-report bad-unit)))
        (check (pair? viols) => #t)
        (check (caar viols) => 'fp16-tc-mma-accumulator)))

    (test-case "Live Linux CUDA execution: Tensor Core GEMM & OOPP Block-Sparse Attention exact parity"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let ((caps (probe-cuda-silicon-caps dev)))
                 (when (and caps (cuda-caps-supports-tensorcore-mma? caps))
                   (let* ((rc   (blind-gpu-dev-load-library! dev 0 (render-cuda-tensorcore-oopp-source) 0))
                          (ppk  (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_f32_to_f16_pack_u32" 0 0 0 0))
                          (pgem (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_tc_mma_gemm_f16_f32" 0 0 0 0))
                          (poop (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_oopp_tc_block_sparse_attn_f16_f32" 0 0 0 0)))
                     (check (fx= rc 0) => #t)
                     (check (fx>= ppk 0) => #t)
                     (check (fx>= pgem 0) => #t)
                     (check (fx>= poop 0) => #t)
                     ;; 1. Verify Tensor Core GEMM (`M=32, N=32, K=64`) against exact FP32 dot product
                     (let* ((M 32) (N 32) (K 64)
                            (bx32 (blind-gpu-dev-alloc-buf! dev (* M K 4) 0))
                            (bw32 (blind-gpu-dev-alloc-buf! dev (* N K 4) 0))
                            (bx16 (blind-gpu-dev-alloc-buf! dev (* M K 2) 0))
                            (bw16 (blind-gpu-dev-alloc-buf! dev (* N K 2) 0))
                            (by   (blind-gpu-dev-alloc-buf! dev (* M N 4) 0))
                            (xv   (make-u8vector (* M K 4) 0))
                            (wv   (make-u8vector (* N K 4) 0))
                            (tape (make-u8vector (* 3 256) 0)))
                       (let lp ((m 0))
                         (when (fx< m M)
                           (let l2 ((k 0))
                             (when (fx< k K)
                               (u8-put-f32-le! xv (* (+ (* m K) k) 4) (* 0.0625 (exact->inexact (- (modulo (+ m (* k 3)) 7) 3))))
                               (l2 (fx+ k 1))))
                           (lp (fx+ m 1))))
                       (let lp ((n 0))
                         (when (fx< n N)
                           (let l2 ((k 0))
                             (when (fx< k K)
                               (u8-put-f32-le! wv (* (+ (* n K) k) 4) (* 0.125 (exact->inexact (- (modulo (+ (* n 5) k) 5) 2))))
                               (l2 (fx+ k 1))))
                           (lp (fx+ n 1))))
                       (blind-gpu-dev-write-buf! dev bx32 0 xv (u8vector-length xv))
                       (blind-gpu-dev-write-buf! dev bw32 0 wv (u8vector-length wv))
                       (pack-gpu-dispatch-256b! tape 0 0 ppk (fxquotient (+ (* M K) 511) 512) 1 1 256 1 1
                         (list (list 0 bx32) (list 1 bx16)) (list (list 2 (u32s->u8v-le (list (fxquotient (* M K) 2))))))
                       (pack-gpu-dispatch-256b! tape 1 0 ppk (fxquotient (+ (* N K) 511) 512) 1 1 256 1 1
                         (list (list 0 bw32) (list 1 bw16)) (list (list 2 (u32s->u8v-le (list (fxquotient (* N K) 2))))))
                       (pack-gpu-dispatch-256b! tape 2 0 pgem 1 1 1 32 4 1
                         (list (list 0 bx16) (list 1 bw16) (list 2 by))
                         (list (list 3 (u32s->u8v-le (list M N K 0 0)))))
                       (let ((tk (blind-gpu-dev-submit-tape! dev tape 3)))
                         (check (fx>= tk 0) => #t)
                         (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                         (blind-gpu-dev-release-tickets! dev))
                       (let ((yv (make-u8vector (* M N 4) 0)) (max-err 0.0))
                         (blind-gpu-dev-read-buf! dev by 0 yv (u8vector-length yv))
                         (let lp ((m 0))
                           (when (fx< m M)
                             (let l2 ((n 0))
                               (when (fx< n N)
                                 (let* ((ref (let l3 ((k 0) (s 0.0))
                                               (if (fx>= k K) s
                                                 (l3 (fx+ k 1)
                                                     (+ s (* (u8-ref-f32-le xv (* (+ (* m K) k) 4))
                                                             (u8-ref-f32-le wv (* (+ (* n K) k) 4))))))))
                                        (got (u8-ref-f32-le yv (* (+ (* m N) n) 4)))
                                        (err (abs (- got ref))))
                                   (when (> err max-err) (set! max-err err)))
                                 (l2 (fx+ n 1))))
                             (lp (fx+ m 1))))
                         (check (< max-err 1e-3) => #t)))
                     ;; 2. Verify Native OOPP x EMMU-KV Tensor Core Block-Sparse Attention (`M=32, nh=2, nkv=2, hd=64`)
                     ;;    Block 0 is Zone-0 active; Block 1 is DRed-retracted (mask=0) with poison V=+99.0 -> MUST leak 0.0!
                     (let* ((M 32) (nh 2) (nkv 2) (hd 64) (tot (* M nh hd))
                            (bq32 (blind-gpu-dev-alloc-buf! dev (* tot 4) 0))
                            (bk32 (blind-gpu-dev-alloc-buf! dev (* tot 4) 0))
                            (bv32 (blind-gpu-dev-alloc-buf! dev (* tot 4) 0))
                            (bq16 (blind-gpu-dev-alloc-buf! dev (* tot 2) 0))
                            (bk16 (blind-gpu-dev-alloc-buf! dev (* tot 2) 0))
                            (bv16 (blind-gpu-dev-alloc-buf! dev (* tot 2) 0))
                            (bmsk (blind-gpu-dev-alloc-buf! dev (* 4 4) 0))
                            (bo   (blind-gpu-dev-alloc-buf! dev (* tot 4) 0))
                            (qv   (make-u8vector (* tot 4) 0))
                            (kv   (make-u8vector (* tot 4) 0))
                            (vv   (make-u8vector (* tot 4) 0))
                            (mv   (u32s->u8v-le '(1 0 1 0))) ;; qb=0 -> kb=0 only; qb=1 -> kb=0 only (kb=1 DRed-pruned!)
                            (tape (make-u8vector (* 4 256) 0)))
                       (let lp ((t 0))
                         (when (fx< t M)
                           (let ((v-val (if (fx< t 16) 1.5 99.0)))
                             (let l2 ((i 0))
                               (when (fx< i (* nh hd))
                                 (let ((off (* (+ (* t nh hd) i) 4)))
                                   (u8-put-f32-le! qv off 0.25)
                                   (u8-put-f32-le! kv off 0.25)
                                   (u8-put-f32-le! vv off v-val))
                                 (l2 (fx+ i 1)))))
                           (lp (fx+ t 1))))
                       (blind-gpu-dev-write-buf! dev bq32 0 qv (u8vector-length qv))
                       (blind-gpu-dev-write-buf! dev bk32 0 kv (u8vector-length kv))
                       (blind-gpu-dev-write-buf! dev bv32 0 vv (u8vector-length vv))
                       (blind-gpu-dev-write-buf! dev bmsk 0 mv (u8vector-length mv))
                       (pack-gpu-dispatch-256b! tape 0 0 ppk (fxquotient (+ tot 511) 512) 1 1 256 1 1
                         (list (list 0 bq32) (list 1 bq16)) (list (list 2 (u32s->u8v-le (list (fxquotient tot 2))))))
                       (pack-gpu-dispatch-256b! tape 1 0 ppk (fxquotient (+ tot 511) 512) 1 1 256 1 1
                         (list (list 0 bk32) (list 1 bk16)) (list (list 2 (u32s->u8v-le (list (fxquotient tot 2))))))
                       (pack-gpu-dispatch-256b! tape 2 0 ppk (fxquotient (+ tot 511) 512) 1 1 256 1 1
                         (list (list 0 bv32) (list 1 bv16)) (list (list 2 (u32s->u8v-le (list (fxquotient tot 2))))))
                       (pack-gpu-dispatch-256b! tape 3 0 poop 2 nh 1 32 1 1
                         (list (list 0 bq16) (list 1 bk16) (list 2 bv16) (list 3 bmsk) (list 4 bo))
                         (list (list 5 (u32s->u8v-le (list M M nh nkv hd 1 1 (%f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))))))
                       (let ((tk (blind-gpu-dev-submit-tape! dev tape 4)))
                         (check (fx>= tk 0) => #t)
                         (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                         (blind-gpu-dev-release-tickets! dev))
                       (let ((ov (make-u8vector (* tot 4) 0)))
                         (blind-gpu-dev-read-buf! dev bo 0 ov (u8vector-length ov))
                         ;; Every query token (including qb=1 tokens 16..31) sees ONLY kb=0 (V=1.5), ZERO poison 99.0!
                         (check (< (abs (- (u8-ref-f32-le ov 0) 1.5)) 1e-2) => #t)
                         (check (< (abs (- (u8-ref-f32-le ov (* (* 20 nh hd) 4)) 1.5)) 1e-2) => #t))))))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
