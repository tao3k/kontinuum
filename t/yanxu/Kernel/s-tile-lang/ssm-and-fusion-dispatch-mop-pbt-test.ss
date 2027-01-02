;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for S-Tile-Lang 5-Backend Hybrid-SSM/GDN, Fused QK-RMSNorm+RoPE+SplitQG,
;;; and Sparse MoE Router CLOS-MOP Dispatch + Certified Super-Wave CST Emitters.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export ssm-and-fusion-dispatch-mop-pbt-test)

(def +all-5-dispatch-backends+
  (list MetalTileLowering.
        CudaTileLowering.
        RocmTileLowering.
        VulkanTileLowering.
        AscendPipeTileLowering.))

(def +all-5-simt-emit-backends+
  (list (cons "metal"  MetalTileLowering.)
        (cons "cuda"   CudaTileLowering.)
        (cons "rocm"   RocmTileLowering.)
        (cons "vulkan" VulkanTileLowering.)
        (cons "ascend" AscendTileLowering.)))

(def ssm-and-fusion-dispatch-mop-pbt-test
  (test-suite "S-Tile-Lang 5-Backend SSM/GDN, Norm+RoPE+SplitQG & MoE CLOS-MOP + CST PBT"
    (test-case "modular lowering split preserves all 5 backends + AscendPipe validity"
      (check (fx= (length (all-tile-lowerings)) 5) => #t)
      (for-each
        (lambda (L)
          (check (tile-lowering-valid? L) => #t))
        (cons AscendPipeTileLowering. (all-tile-lowerings)))
      (check (eq? (resolve-npu-tile-lowering "ascend-910c") AscendPipeTileLowering.) => #t)
      (check (eq? (resolve-tile-lowering "rocm") RocmTileLowering.) => #t))

    (test-case "CLOS-MOP Hybrid-SSM / GDN Chunked-WY dispatch invariants across all 5 backends"
      (let ((modes   (list GdnDecodeSingleStepMode. GdnPrefillChunkWyMode. Mamba2SsdChunkMode.))
            (regimes (list BatchSmallM8Regime. BatchMediumM16Regime. BatchPrefillRegime.))
            (shapes  '((1 1 24 128) (4 8 32 128) (1 64 24 128) (8 256 32 64) (16 512 40 128))))
        (for-each
          (lambda (B)
            (let ((npu? (eq? (.@ B execution-model) 'npu-bulk-pipe)))
              (for-each
                (lambda (M)
                  (for-each
                    (lambda (R)
                      (for-each
                        (lambda (sh)
                          (let* ((bs  (car sh)) (sl (cadr sh)) (nh (caddr sh)) (hd (cadddr sh))
                                 (p1  (plan-recurrent-dispatch B M R bs sl nh hd))
                                 (p2  ((.@ STileLang. .plan-recurrent) B M R bs sl nh hd)))
                            (check (equal? p1 p2) => #t)
                            (check (tile-recurrent-dispatch-plan-zero-ulp-safe? p1) => #t)
                            (check (fx> (tile-recurrent-dispatch-plan-grid-x p1) 0) => #t)
                            (check (fx> (tile-recurrent-dispatch-plan-grid-y p1) 0) => #t)
                            (check (fx> (tile-recurrent-dispatch-plan-threads-tg p1) 0) => #t)
                            (check (fx>= (fx* (tile-recurrent-dispatch-plan-num-chunks p1)
                                              (tile-recurrent-dispatch-plan-chunk-size p1))
                                         (fxmax 1 sl)) => #t)
                            (when npu?
                              (check (fx= (fxmodulo (tile-recurrent-dispatch-plan-chunk-size p1) 16) 0) => #t)
                              (check (fx= (tile-recurrent-dispatch-plan-threads-tg p1) 1) => #t))))
                        shapes))
                    regimes))
                modes)))
          +all-5-dispatch-backends+)))

    (test-case "CLOS-MOP Fused Split-QG + QK-RMSNorm + RoPE strict 3x HBM dominance across 5 backends"
      (let ((shapes '((1 24 256 4) (8 32 128 2) (64 40 128 4) (256 64 256 2))))
        (for-each
          (lambda (B)
            (for-each
              (lambda (sh)
                (let* ((bs (car sh)) (nh (cadr sh)) (hd (caddr sh)) (eb (cadddr sh))
                       (p1 ((.@ STileLang. .plan-norm-rope) B NormRopeUnfusedMode. bs nh hd eb))
                       (p2 ((.@ STileLang. .plan-norm-rope) B NormRopeFused2WayMode. bs nh hd eb))
                       (p3 ((.@ STileLang. .plan-norm-rope) B NormRopeSplitQgFused3WayMode. bs nh hd eb)))
                  (check (tile-norm-rope-dispatch-plan-zero-ulp-safe? p3) => #t)
                  (check (fx< (tile-norm-rope-dispatch-plan-hbm-bytes p3)
                              (tile-norm-rope-dispatch-plan-hbm-bytes p2)) => #t)
                  (check (fx< (tile-norm-rope-dispatch-plan-hbm-bytes p2)
                              (tile-norm-rope-dispatch-plan-hbm-bytes p1)) => #t)
                  (check (fx= (tile-norm-rope-dispatch-plan-hbm-bytes p1)
                              (fx* 3 (tile-norm-rope-dispatch-plan-hbm-bytes p3))) => #t)
                  (check (fx= (tile-norm-rope-dispatch-plan-hbm-bytes p2)
                              (fx* 2 (tile-norm-rope-dispatch-plan-hbm-bytes p3))) => #t)))
              shapes))
          +all-5-dispatch-backends+)))

    (test-case "CLOS-MOP Sparse MoE Router + Grouped Dispatch soundness across 5 backends"
      (let ((modes  (list MoeDecodeTokenParallelMode. MoePrefillGroupedAmxMode.))
            (shapes '((1 128 8 2048) (4 256 8 4096) (32 128 8 3072) (128 256 8 4096))))
        (for-each
          (lambda (B)
            (let ((npu? (eq? (.@ B execution-model) 'npu-bulk-pipe)))
              (for-each
                (lambda (M)
                  (for-each
                    (lambda (sh)
                      (let* ((bs (car sh)) (ne (cadr sh)) (tk (caddr sh)) (od (cadddr sh))
                             (p  ((.@ STileLang. .plan-moe-route) B M bs ne tk od)))
                        (check (tile-moe-route-dispatch-plan-zero-ulp-safe? p) => #t)
                        (check (fx>= (tile-moe-route-dispatch-plan-router-gx p) bs) => #t)
                        (check (fx>= (fx* (tile-moe-route-dispatch-plan-expert-gx p)
                                          (tile-moe-route-dispatch-plan-tile-n p))
                                     od) => #t)
                        (check (fx> (tile-moe-route-dispatch-plan-expert-gy p) 0) => #t)
                        (check (fx> (tile-moe-route-dispatch-plan-threads-tg p) 0) => #t)
                        (when npu?
                          (check (fx= (tile-moe-route-dispatch-plan-tile-m p) 16) => #t)
                          (check (fx= (tile-moe-route-dispatch-plan-tile-n p) 16) => #t)
                          (check (fx= (tile-moe-route-dispatch-plan-threads-tg p) 1) => #t))))
                    shapes))
                modes)))
          +all-5-dispatch-backends+)))

    (test-case "Single-source FusedSplitQgNormRopeKernel compiles cleanly to all 5 backends with 0-ULP CST audit"
      (for-each
        (lambda (entry)
          (let* ((target (car entry))
                 (L      (cdr entry))
                 (ast    ((.@ STileLang. .emit-fused-norm-rope) L))
                 (cst    (tile-kernel-ast->c-tree target ast))
                 (src    (c-tree->string cst)))
            (c-tree-validate! cst)
            (check (c-tree-audit-0ulp-clean? cst) => #t)
            (check (fx> (string-length src) 200) => #t)))
        +all-5-simt-emit-backends+))

    (test-case "Real bare-CCE AscendC 1 AIC:2 AIV Chunked-WY GDN Super-Wave CST certified on 910B & 910C"
      (for-each
        (lambda (phys)
          (let ((rcpt ((.@ STileLang. .benchmark-gdn-chunk-wy)
                       physics: phys n-chunks: 2 chunk-size: 32 head-dim: 64)))
            (check (.@ rcpt admitted?) => #t)
            (check (.@ (.@ rcpt unfused-cert) zero-ulp-safe?) => #t)
            (check (.@ (.@ rcpt fused-cert) zero-ulp-safe?) => #t)
            (check (.@ (.@ rcpt fused-cert) pipe-safe?) => #t)
            (check (.@ (.@ rcpt fused-cert) hygiene-clean?) => #t)
            (check (.@ (.@ rcpt fused-cert) sram-safe?) => #t)
            (check (fx< (.@ rcpt fused-hbm-bytes) (.@ rcpt unfused-hbm-bytes)) => #t)
            (check (fl> (.@ rcpt cst-verified-speedup) 1.0) => #t)
            (let ((h (gdn-cst-benchmark-receipt->hash rcpt)))
              (check (hash-ref h "admitted") => #t))))
        (list Ascend910BPhysics. Ascend910CPhysics.)))))
