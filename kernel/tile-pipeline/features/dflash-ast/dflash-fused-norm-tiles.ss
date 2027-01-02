;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Fused Dual QK-RMSNorm Kernel for DFlash Block-Diffusion
;;; (`kernel/tile-pipeline/features/dflash-ast/dflash-fused-norm-tiles.ss`).
;;;
;;; Formal Grounding (`RFC-0007` `SC-4`, `DflashDualHorizonSplitkAndSensorSafety.lean`):
;;;   - Fuses per-layer Q-head (`0 <= h < n_q`) and K-head (`n_q <= h < n_q + n_kv`)
;;;     in-place RMSNorm into a SINGLE GPU launch (`gx = n_q + n_kv`, `gy = Bd`, `bx = 256`),
;;;     halving QK-norm dispatches & GPU barriers (`10 -> 5` on 5-layer DFlash) while
;;;     preserving exact 0-ULP bit-for-bit identity with two separate `mg_dflash_qk_rmsnorm_b`
;;;     launches (`base = r * row_stride + h * hd` is identical for Q and contiguous K!).
;;;   - Strictly ZERO vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  DFlashDualHeadRmsNormOp.
  +dflash-fused-norm-op-catalog+
  emit-dflash-fused-norm-tiles-ast)

;; Fused Dual Per-Head Q+K RMSNorm (`mg_dflash_qk_rmsnorm_dual_b`):
;; `gx = n_q + n_kv`, `gy = Bd`, `bx = 256` (`hd <= 256`).
;; Normalizes Q heads `h in [0, n_q)` with `w_q` and K heads `h in [n_q, n_q + n_kv)`
;; with `w_k` in-place at `buf[r * row_stride + h * hd .. +hd]`.
(.def (DFlashDualHeadRmsNormOp. self [TileOpBase.])
  op-family: 'dflash-block-diffusion
  feature-name: 'dflash-parallel-draft
  impl-name: 'dflash-fused-dual-qk-rmsnorm
  op-kind: 'dflash-norm dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_dflash"
  bm: 16 bn: 2 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 32 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_dflash_qk_rmsnorm_dual_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_dflash_qk_rmsnorm_dual_b
        ((rw float buf 0) (ro float w_q 1) (ro float w_k 2)
         (const uint n_q 3) (const uint n_kv 4) (const uint hd 5)
         (const uint row_stride 6) (const uint Bd 7) (const float eps 8))
        (decl uint h (gid-x))
        (decl uint r (gid-y))
        (decl uint tot_h (+ n_q n_kv))
        (if (or (>= h tot_h) (>= r Bd)) ((return)))
        (decl ulong base (+ (* (call ulong r) (call ulong row_stride))
                            (call ulong (* h hd))))
        (local-array float s0 8)
        (decl float v (?: (< tid hd) (ref buf (+ base (call ulong tid))) (f 0.0)))
        (decl float a0 (warp-sum (* v v)))
        (if (== lane (u 0)) ((set! (ref s0 sg) a0)))
        (barrier)
        (if (== tid (u 0))
          ((decl float t0 (f 0.0))
           (for (decl uint w (u 0)) (< w (u 8)) (++ w) (+= t0 (ref s0 w)))
           (set! (ref s0 (int 0)) (call rsqrt (+ (/ t0 (call float hd)) eps)))))
        (barrier)
        (if (< tid hd)
          ((decl float wv (?: (>= h n_q) (ref w_k tid) (ref w_q tid)))
           (set! (ref buf (+ base (call ulong tid))) (* (* v (ref s0 (int 0))) wv)))))))

(def +dflash-fused-norm-op-catalog+
  (list DFlashDualHeadRmsNormOp.))

(def (emit-dflash-fused-norm-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +dflash-fused-norm-op-catalog+))
