;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/s-tile-lang/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/s-tile-lang/types)

(include "conformance-funflow-runner.ss")

(def (%lowering-for-idx bi)
  (cond
    ((fx= bi 0) TileLoweringBase.)
    ((fx= bi 1) MetalTileLowering.)
    ((fx= bi 2) CudaTileLowering.)
    ((fx= bi 3) RocmTileLowering.)
    ((fx= bi 4) AscendTileLowering.)
    (else       VulkanTileLowering.)))

(def (%backend-id-for-idx bi)
  (cond
    ((fx= bi 0) "abstract")
    ((fx= bi 1) "metal")
    ((fx= bi 2) "cuda")
    ((fx= bi 3) "rocm")
    ((fx= bi 4) "ascend")
    (else       "vulkan")))

(.def (KernelTileLangTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-lang-types-safety"
  source-path:          "kernel/s-tile-lang/types.ss"
  boundary-probe-id:    "kernel-tile-lang-types-safety:bounds"
  concurrency-probe-id: "kernel-tile-lang-types-safety:p8-storm"
  attack-probe-id:      "kernel-tile-lang-types-safety:attack:stride-drift-or-reg-spill"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bi   (cf-jint (cf-jref st "backendIdx")))
           (rows (cf-jint (cf-jref st "rows")))
           (cols (cf-jint (cf-jref st "cols")))
           (pad  (cf-jint (cf-jref st "pad")))
           (strd (cf-jint (cf-jref st "stride")))
           (w    (cf-jint (cf-jref st "warps")))
           (low  (%lowering-for-idx bi))
           (lay  (make-affine-tile-layout rows cols pad 2))
           (rsp  (make-register-stream-plan 4 2 w 'q4_0)))
      (cf-assert-true! "replay-backend-id" (tile-lowering-backend-id-valid? (%backend-id-for-idx bi)))
      (cf-assert-true! "replay-lowering" (element? TileLoweringType low))
      (cf-assert-true! "replay-layout" (element? TileLayoutType lay))
      (cf-assert-eq! "replay-stride" (tile-layout-stride lay) strd)
      (cf-assert-true! "replay-rsp" (element? RegisterStreamPlanType rsp))))

  boundary-check!:
  (lambda ()
    ;; 1. O(1) closed backend-id set & TileLoweringType
    (for-each (lambda (id) (cf-assert-true! "bid-ok" (tile-lowering-backend-id-valid? id)))
              '("abstract" "metal" "cuda" "rocm" "ascend" "vulkan"))
    (cf-assert-false! "bid-unknown" (tile-lowering-backend-id-valid? "opencl"))
    (cf-assert-false! "bid-nonstr" (tile-lowering-backend-id-valid? 'metal))
    (for-each (lambda (low) (cf-assert-true! "low-ok" (element? TileLoweringType low)))
              (list TileLoweringBase. MetalTileLowering. CudaTileLowering.
                    RocmTileLowering. AscendTileLowering. VulkanTileLowering.))
    (cf-assert-false! "low-nonobj" (element? TileLoweringType 42))
    (cf-assert-false! "low-no-bid" (element? TileLoweringType (.o warp-size: 32 warp-mask: 31)))
    (cf-assert-false! "low-bad-bid" (element? TileLoweringType (.mix (.o backend-id: "opencl") MetalTileLowering.)))
    (cf-assert-false! "low-no-ws" (element? TileLoweringType (.o backend-id: "metal" warp-mask: 31)))
    (cf-assert-false! "low-no-wm" (element? TileLoweringType (.o backend-id: "metal" warp-size: 32)))
    (cf-assert-false! "low-ws-zero" (element? TileLoweringType (.mix (.o warp-size: 0 warp-mask: -1) MetalTileLowering.)))
    (cf-assert-false! "low-ws-nonpow2" (element? TileLoweringType (.mix (.o warp-size: 24 warp-mask: 23) MetalTileLowering.)))
    (cf-assert-false! "low-wm-mismatch" (element? TileLoweringType (.mix (.o warp-size: 32 warp-mask: 30) MetalTileLowering.)))
    (cf-assert-false! "low-ws-nfx" (element? TileLoweringType (.mix (.o warp-size: "32" warp-mask: 31) MetalTileLowering.)))
    (cf-assert-false! "low-wm-nfx" (element? TileLoweringType (.mix (.o warp-size: 32 warp-mask: "31") MetalTileLowering.)))

    ;; 2. TileLayoutType & forged struct mutations
    (cf-assert-true! "lay-ok-pad0" (element? TileLayoutType (make-affine-tile-layout 8 64 0 2)))
    (cf-assert-true! "lay-ok-pad8" (element? TileLayoutType (make-affine-tile-layout 8 64 8 2)))
    (cf-assert-false! "lay-nonstruct" (tile-layout-coherent? 'not-a-layout))
    (cf-assert-false! "lay-rows0" (tile-layout-coherent? (make-tile-layout 0 64 0 2 64)))
    (cf-assert-false! "lay-cols0" (tile-layout-coherent? (make-tile-layout 8 0 0 2 0)))
    (cf-assert-false! "lay-padneg" (tile-layout-coherent? (make-tile-layout 8 64 -1 2 63)))
    (cf-assert-false! "lay-eb0" (tile-layout-coherent? (make-tile-layout 8 64 0 0 64)))
    (cf-assert-false! "lay-stride-drift" (tile-layout-coherent? (make-tile-layout 8 64 8 2 64)))

    ;; 3. CoopCopyPlanType & forged struct mutations
    (let ((ccp (make-coop-copy-plan 128 8 64 4)))
      (cf-assert-true! "ccp-ok" (element? CoopCopyPlanType ccp))
      (cf-assert-false! "ccp-nonstruct" (coop-copy-plan-coherent? 'bad))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-threads-set! c 0) (cf-assert-false! "ccp-th0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-rows-set! c 0) (cf-assert-false! "ccp-r0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-cols-set! c 0) (cf-assert-false! "ccp-c0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-vec-elems-set! c 0) (cf-assert-false! "ccp-ve0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-threads-per-row-set! c 0) (cf-assert-false! "ccp-tpr0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-rows-per-pass-set! c 0) (cf-assert-false! "ccp-rpp0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-active-threads-set! c 0) (cf-assert-false! "ccp-act0" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-threads-set! c 64) (cf-assert-false! "ccp-act-gt-th" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-active-threads-set! c 64) (cf-assert-false! "ccp-act-drift" (coop-copy-plan-coherent? c)))
      (let ((c (make-coop-copy-plan 128 8 64 4))) (coop-copy-plan-pass-offsets-set! c '()) (cf-assert-false! "ccp-no-offs" (coop-copy-plan-coherent? c))))

    ;; 4. MmaWarpGridType & forged struct mutations
    (let ((g1 (make-mma-warp-grid 16 16 16 4 'fp32 1))
          (g2 (make-mma-warp-grid 16 16 16 4 'fp32 2)))
      (cf-assert-true! "mma-s1-ok" (element? MmaWarpGridType g1))
      (cf-assert-true! "mma-s2-ok" (element? MmaWarpGridType g2))
      (cf-assert-false! "mma-nonstruct" (mma-warp-grid-coherent? 'bad))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-bm-set! g 0) (cf-assert-false! "mma-bm0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-bn-set! g 0) (cf-assert-false! "mma-bn0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-bk-set! g 0) (cf-assert-false! "mma-bk0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-mma-m-set! g 0) (cf-assert-false! "mma-mm0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-mma-n-set! g 0) (cf-assert-false! "mma-mn0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-mma-k-set! g 0) (cf-assert-false! "mma-mk0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-warps-set! g 0) (cf-assert-false! "mma-w0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-streams-set! g 3) (cf-assert-false! "mma-st3" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-eff-warps-set! g 0) (cf-assert-false! "mma-ew0" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-eff-warps-set! g 8) (cf-assert-false! "mma-ew-drift" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-bm-set! g 32) (cf-assert-false! "mma-bm-drift" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-bn-set! g 32) (cf-assert-false! "mma-bn-drift" (mma-warp-grid-coherent? g)))
      (let ((g (make-mma-warp-grid 16 16 16 4 'fp32 1))) (mma-warp-grid-live-acc-count-set! g 0) (cf-assert-false! "mma-acc0" (mma-warp-grid-coherent? g))))

    ;; 5. RegisterStreamPlanType & forged struct mutations
    (cf-assert-true! "rsp-ok-32" (element? RegisterStreamPlanType (make-register-stream-plan 4 2 32 'q4_0)))
    (cf-assert-false! "rsp-nonstruct" (register-stream-plan-coherent? 'bad))
    (let ((r (make-register-stream-plan 4 2 4 'q4_0))) (register-stream-plan-batch-m-set! r 0) (cf-assert-false! "rsp-bm0" (register-stream-plan-coherent? r)))
    (let ((r (make-register-stream-plan 4 2 4 'q4_0))) (register-stream-plan-rows-per-tg-set! r 0) (cf-assert-false! "rsp-rtg0" (register-stream-plan-coherent? r)))
    (let ((r (make-register-stream-plan 4 2 4 'q4_0))) (register-stream-plan-warps-set! r 0) (cf-assert-false! "rsp-w0" (register-stream-plan-coherent? r)))
    (let ((r (make-register-stream-plan 4 2 32 'q4_0))) (register-stream-plan-warps-set! r 33) (register-stream-plan-tg-threads-set! r 1056) (cf-assert-false! "rsp-w33" (register-stream-plan-coherent? r)))
    (let ((r (make-register-stream-plan 4 2 4 'q4_0))) (register-stream-plan-tg-threads-set! r 64) (cf-assert-false! "rsp-tgt-drift" (register-stream-plan-coherent? r)))
    (let ((r (make-register-stream-plan 4 2 4 'q4_0))) (register-stream-plan-static-sram-bytes-set! r 1) (cf-assert-false! "rsp-sram-nz" (register-stream-plan-coherent? r)))
    (let ((r (make-register-stream-plan 4 2 4 'q4_0))) (register-stream-plan-quant-dtype-set! r (string->symbol "")) (cf-assert-false! "rsp-qdt-empty" (register-stream-plan-coherent? r)))

    ;; 6. OnlineAttentionPlanType & forged struct mutations
    (cf-assert-true! "oap-ok" (element? OnlineAttentionPlanType (make-online-attention-plan 16 32 128 64 8)))
    (cf-assert-true! "oap-ok-32regs" (element? OnlineAttentionPlanType (make-online-attention-plan 32 32 128 64 4)))
    (cf-assert-false! "oap-nonstruct" (online-attention-plan-coherent? 'bad))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-br-set! o 0) (cf-assert-false! "oap-br0" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-bc-set! o 0) (cf-assert-false! "oap-bc0" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-head-dim-set! o 0) (cf-assert-false! "oap-hd0" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-bk-set! o 0) (cf-assert-false! "oap-bk0" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-warps-set! o 0) (cf-assert-false! "oap-w0" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-rows-per-warp-set! o 3) (cf-assert-false! "oap-br-drift" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-chunks-d-set! o 3) (cf-assert-false! "oap-hd-drift" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 16 32 128 64 8))) (online-attention-plan-o-acc-regs-set! o 16) (cf-assert-false! "oap-reg-drift" (online-attention-plan-coherent? o)))
    (let ((o (make-online-attention-plan 32 32 128 64 4)))
      (online-attention-plan-br-set! o 40)
      (online-attention-plan-rows-per-warp-set! o 10)
      (online-attention-plan-o-acc-regs-set! o 40)
      (cf-assert-false! "oap-reg-spill" (online-attention-plan-coherent? o)))

    ;; 7. ChunkRecurrentPlanType & forged struct mutations
    (cf-assert-true! "crp-ok-32" (element? ChunkRecurrentPlanType (make-chunk-recurrent-plan 32 64 8 32)))
    (cf-assert-false! "crp-nonstruct" (chunk-recurrent-plan-coherent? 'bad))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-head-dim-set! p 0) (cf-assert-false! "crp-hd0" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-chunk-size-set! p 0) (cf-assert-false! "crp-cs0" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-unroll-float4s-set! p 0) (cf-assert-false! "crp-uf0" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-warps-set! p 0) (cf-assert-false! "crp-w0" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 32))) (chunk-recurrent-plan-warps-set! p 33) (chunk-recurrent-plan-tg-threads-set! p 1056) (cf-assert-false! "crp-w33" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-tg-threads-set! p 64) (cf-assert-false! "crp-tgt-drift" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-state-regs-lane-set! p 16) (cf-assert-false! "crp-reg-drift" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-unroll-float4s-set! p 9) (chunk-recurrent-plan-state-regs-lane-set! p 36) (cf-assert-false! "crp-reg-spill" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 32 64 8 4))) (chunk-recurrent-plan-head-dim-set! p 16) (cf-assert-false! "crp-reg-gt-hd" (chunk-recurrent-plan-coherent? p)))
    (let ((p (make-chunk-recurrent-plan 128 64 8 4))) (chunk-recurrent-plan-static-sram-bytes-set! p 1) (cf-assert-false! "crp-sram-nz" (chunk-recurrent-plan-coherent? p))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((bi  (fxmodulo (fx+ tid iter) 6))
           (low (%lowering-for-idx bi))
           (lay (make-affine-tile-layout 8 64 8 2)))
      (cf-assert-true! "w-low" (element? TileLoweringType low))
      (cf-assert-true! "w-lay" (tile-layout-coherent? lay))
      (cf-assert-true! "w-bid" (tile-lowering-backend-id-valid? (%backend-id-for-idx bi)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((rows (cf-jint (cf-jref final-st "rows")))
           (cols (cf-jint (cf-jref final-st "cols")))
           (pad  (cf-jint (cf-jref final-st "pad")))
           (strd (cf-jint (cf-jref final-st "stride")))
           (sram (cf-jint (cf-jref final-st "staticSram")))
           (bad-lay (make-tile-layout rows cols pad 2 strd))
           (bad-rsp (make-register-stream-plan 4 2 4 'q4_0)))
      (register-stream-plan-static-sram-bytes-set! bad-rsp sram)
      (cf-assert-false! "attack-bad-bid" (tile-lowering-backend-id-valid? "forged-vendor"))
      (cf-assert-false! "attack-stride-drift" (tile-layout-coherent? bad-lay))
      (cf-assert-false! "attack-sram-leak" (register-stream-plan-coherent? bad-rsp)))))

(def (main . args)
  (conformance-funflow-main! KernelTileLangTypesSpec. args))
