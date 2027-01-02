;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Modular Tape Packers & Guards for Whole-Model `1-CB` GQA-MoE (`WMO-1`),
;;; Two-Stage Multi-Threadgroup Argmax (`MTA-2`), and `M=8` Tiled Prefill (`TPG-3`)
;;; (`runtime/inference-engine/metal-resident-moe-pack.ss`).
;;;
;;; Strictly `< 180` LOC, zero OS mutexes, zero raw shader strings, `CSRC_DIFF = 0`.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le GpuTapeOps. tape-pack-dispatch!)
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor)

(export +wm-argmax-2stage-threshold+
        wm-ceil8
        wm-moe-layer-ok?
        wm-pack-gemm-auto!
        wm-pack-argmax-epilogue!
        wm-pack-moe-ffn!)

(declare (block) (standard-bindings) (extended-bindings))

(def +wm-argmax-2stage-threshold+ 8192)
(def (wm-ceil8 (n : :fixnum)) => :fixnum (fxquotient (fx+ n 7) 8))

(def (%ext-pso ctx (idx : :fixnum)) => :fixnum
  (s32vector-ref (metal-resident-ctx-ext-psos ctx) idx))

(def (%w2d! ctx w (f16? : :boolean))
  (if f16? (metal-resident-ensure-weight-f16-buf! ctx w)
           (metal-resident-ensure-weight-buf! ctx w)))

;; Verify a GQA-MoE layer has all required contiguous F32 weight buffers and fits the
;; per-lane 32-bit `picked_mask` bound (`1 <= topk <= nexp <= 1024`).
(def (wm-moe-layer-ok? lw (nexp : :fixnum) (topk : :fixnum) (moed : :fixnum) (shd : :fixnum)) => :boolean
  (if (and (fx> nexp 0) (fx<= nexp 1024) (fx> topk 0) (fx<= topk nexp) (fx> moed 0)
           (f32vector? (layer-weights-moe-router lw))
           (f32vector? (layer-weights-moe-w-gate lw))
           (f32vector? (layer-weights-moe-w-up lw))
           (f32vector? (layer-weights-moe-w-down lw))
           (or (fx<= shd 0)
               (not (layer-weights-moe-sh-gate lw))
               (and (f32vector? (layer-weights-moe-sh-gate lw))
                    (f32vector? (layer-weights-moe-sh-up lw))
                    (f32vector? (layer-weights-moe-sh-down lw)))))
    #t #f))

;; `TPG-3`: Automatically dispatch `0-ULP` `M=8` row-tiled GEMM when `m >= 8`,
;; otherwise `M=4` tiled GEMM. Returns `(values next-rec used-m8?)`.
(def (wm-pack-gemm-auto! ctx tape (rec : :fixnum) (f16? : :boolean)
                         bw bx by (rows : :fixnum) (cols : :fixnum) (m : :fixnum))
  (if (fx>= m 8)
    (let ((pso (%ext-pso ctx (if f16? 8 7))))
      (tape-pack-dispatch! GpuTapeOps. tape rec 0 pso
        (metal-resident-ceil4 rows) (wm-ceil8 m) 1 32 4 1
        (list (list 0 bw 0) (list 1 bx 0) (list 2 by 0))
        (list (list 3 (u32s->u8v-le (list rows cols m 0)))))
      (values (fx+ rec 1) #t))
    (let ((pso (if f16? (metal-resident-ctx-pso-gemm-f16 ctx)
                        (metal-resident-ctx-pso-gemm ctx))))
      (tape-pack-dispatch! GpuTapeOps. tape rec 0 pso
        (metal-resident-ceil4 rows) (metal-resident-ceil4 m) 1 32 4 1
        (list (list 0 bw 0) (list 1 bx 0) (list 2 by 0))
        (list (list 3 (u32s->u8v-le (list rows cols m 0)))))
      (values (fx+ rec 1) #f))))

;; `MTA-2`: Dispatch 2-stage `P=32` multi-TG argmax (`ba` = `512B/row` scratch)
;; when `vsz > 8192`, else single-stage `1-TG` argmax. Returns `(values next-rec used-2stage?)`.
(def (wm-pack-argmax-epilogue! ctx tape (rec : :fixnum) bl bpart bout
                               (n-eval : :fixnum) (vsz : :fixnum))
  (if (fx> vsz +wm-argmax-2stage-threshold+)
    (let ((ppart  (%ext-pso ctx 5))
          (pmerge (%ext-pso ctx 6))
          (imm    (u32s->u8v-le (list n-eval vsz))))
      (tape-pack-dispatch! GpuTapeOps. tape rec 0 ppart 32 n-eval 1 32 1 1
        (list (list 0 bl 0) (list 1 bpart 0))
        (list (list 2 imm)))
      (tape-pack-dispatch! GpuTapeOps. tape (fx+ rec 1) 0 pmerge n-eval 1 1 32 1 1
        (list (list 0 bpart 0) (list 1 bout 0))
        (list (list 2 imm)))
      (values (fx+ rec 2) #t))
    (begin
      (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-argmax-top2 ctx)
        n-eval 1 1 32 1 1
        (list (list 0 bl 0) (list 1 bout 0))
        (list (list 2 (u32s->u8v-le (list n-eval vsz)))))
      (values (fx+ rec 1) #f))))

;; `WMO-1`: Pack one entire GPU-resident GQA-MoE FFN block into the active `1-CB` tape:
;;   1. Router GEMM: `bx[M,hdim] -> bq[M,nexp]` (always FP32 router weights for exact routing)
;;   2. Top-K Router: `bq[M,nexp] -> bk=eids[M*topk], bv=wts[M*topk]` (softmax or sigmoid+bias)
;;   3. Routed GLU: `bx + eids -> ba[M*topk,moed]` (`F32` or vector `half4` `F16`)
;;   4. Routed Down Accum: `ba + eids + wts -> bo[M,hdim]` (exact `chosen`-order weighted sum)
;;   5. Optional Shared Expert: `bx -> ba[M,shd] -> bao[M,hdim]`, then `bo += bao`.
;; Returns `(values ok? next-rec f16-added moe-added m8-added)`.
(def (wm-pack-moe-ffn! ctx lw tape (rec : :fixnum) (f16? : :boolean)
                       bx bq bk bv ba bo bao
                       (m : :fixnum) (hdim : :fixnum) (nexp : :fixnum) (topk : :fixnum)
                       (moed : :fixnum) (shd : :fixnum) (rkind : :fixnum) (act-k : :fixnum))
  (let* ((rbias  (layer-weights-moe-router-bias lw))
         (has-b? (and (not (fx= rkind 0)) (f32vector? rbias) (fx>= (f32vector-length rbias) nexp)))
         (has-sh (and (fx> shd 0) (f32vector? (layer-weights-moe-sh-gate lw))))
         (brtr   (metal-resident-ensure-weight-buf! ctx (layer-weights-moe-router lw)))
         (brb    (if has-b? (metal-resident-ensure-weight-buf! ctx rbias) bq))
         (bwg    (%w2d! ctx (layer-weights-moe-w-gate lw) f16?))
         (bwu    (%w2d! ctx (layer-weights-moe-w-up lw) f16?))
         (bwd    (%w2d! ctx (layer-weights-moe-w-down lw) f16?))
         (bsg    (if has-sh (%w2d! ctx (layer-weights-moe-sh-gate lw) f16?) 0))
         (bsu    (if has-sh (%w2d! ctx (layer-weights-moe-sh-up lw) f16?) 0))
         (bsd    (if has-sh (%w2d! ctx (layer-weights-moe-sh-down lw) f16?) 0)))
    (if (or (fx< brtr 0) (fx< brb 0) (fx< bwg 0) (fx< bwu 0) (fx< bwd 0)
            (fx< bsg 0) (fx< bsu 0) (fx< bsd 0))
      (values #f rec 0 0 0)
      (let* ((f16-a 0) (m8-a 0)
             (prte  (%ext-pso ctx 0))
             (prglu (%ext-pso ctx (if f16? 2 1)))
             (prdn  (%ext-pso ctx (if f16? 4 3)))
             (pglu  (if f16? (metal-resident-ctx-pso-glu-f16 ctx) (metal-resident-ctx-pso-glu ctx))))
        ;; 1. Router projection (`F32` exact)
        (let-values (((r1 u8?) (wm-pack-gemm-auto! ctx tape rec #f brtr bx bq nexp hdim m)))
          (set! rec r1)
          (when u8? (set! m8-a (fx+ m8-a 1))))
        ;; 2. Deterministic Top-K GPU Router
        (tape-pack-dispatch! GpuTapeOps. tape rec 0 prte m 1 1 32 1 1
          (list (list 0 bq 0) (list 1 brb 0) (list 2 bk 0) (list 3 bv 0))
          (list (list 4 (u32s->u8v-le (list m nexp topk rkind (if has-b? 1 0) 0)))))
        (set! rec (fx+ rec 1))
        ;; 3. Routed Expert Fused GLU
        (tape-pack-dispatch! GpuTapeOps. tape rec 0 prglu
          (metal-resident-ceil4 moed) (fx* m topk) 1 32 4 1
          (list (list 0 bwg 0) (list 1 bwu 0) (list 2 bx 0) (list 3 bk 0) (list 4 ba 0))
          (list (list 5 (u32s->u8v-le (list moed hdim m topk act-k 0)))))
        (set! rec (fx+ rec 1))
        ;; 4. Routed Expert Weighted Down-Projection Accumulation
        (tape-pack-dispatch! GpuTapeOps. tape rec 0 prdn
          (metal-resident-ceil4 hdim) m 1 32 4 1
          (list (list 0 bwd 0) (list 1 ba 0) (list 2 bk 0) (list 3 bv 0) (list 4 bo 0))
          (list (list 5 (u32s->u8v-le (list hdim moed m topk)))))
        (set! rec (fx+ rec 1))
        (when f16? (set! f16-a (fx+ f16-a 2)))
        ;; 5. Optional Shared Expert FFN + Residual Add into `bo`
        (when has-sh
          (tape-pack-dispatch! GpuTapeOps. tape rec 0 pglu
            (metal-resident-ceil4 shd) (metal-resident-ceil4 m) 1 32 4 1
            (list (list 0 bsg 0) (list 1 bsu 0) (list 2 bx 0) (list 3 ba 0))
            (list (list 4 (u32s->u8v-le (list shd hdim m act-k 0 0)))))
          (set! rec (fx+ rec 1))
          (let-values (((r2 u8?) (wm-pack-gemm-auto! ctx tape rec f16? bsd ba bao hdim shd m)))
            (set! rec r2)
            (when u8? (set! m8-a (fx+ m8-a 1))))
          (when f16? (set! f16-a (fx+ f16-a 2)))
          (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-resadd ctx)
            (fxquotient (fx+ (fx* m hdim) 127) 128) 1 1 128 1 1
            (list (list 0 bo 0) (list 1 bao 0))
            (list (list 2 (u32s->u8v-le (list (fx* m hdim) 0)))))
          (set! rec (fx+ rec 1)))
        (values #t rec f16-a 3 m8-a)))))
