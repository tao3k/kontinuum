;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Surgical Mixed-Dirty `CEGAR` Gather/Scatter Kernels
;;; (`kernel/tile-pipeline/graph-ast/cegar-surgical-tiles.ss`, ADR-0167).
;;;
;;; Formally certified by `dev/proofs/lean/CompactAmxContinuousBatchSafety.lean`
;;; (`surgical_cegar_exact_all_slots`):
;;;   - `mg_cegar_gather_dirty_b`: compacts `m` dirty hidden-state rows (`dirty_idx[0..m-1]`)
;;;     from `[B, stride]` into `[m, stride]` so `Path C` tail `[L_exit .. L_total)` executes
;;;     strictly at `B = m` (`m << B`), leaving clean slots untouched.
;;;   - `mg_cegar_scatter_dirty_b`: scatters `[m, stride]` refined rows back into `[B, stride]`
;;;     at `dirty_idx[0..m-1]` without modifying any certified clean slot.
;;;   - `mg_cegar_scatter_toks_b`: merges `[m]` refined `int32` dirty predictions into `[B]`
;;;     wave predictions while preserving all `B - m` certified clean tokens bit-for-bit.
;;;   - ZERO raw vendor tokens: lowers across Metal, CUDA, ROCm, Ascend CANN, and Vulkan!

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering)

(export
  emit-cegar-surgical-tiles-ast)

(def (%emit-cegar-gather-dirty L)
  (.call L .kernel-2d-tid 'mg_cegar_gather_dirty_b
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'src 0)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'dst 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'dirty_idx 2)
          (.call L .const-arg 'uint 'stride 3)
          (.call L .const-arg 'uint 'm 4)
          (.call L .const-arg 'uint 'B 5))
    `((decl uint j ,(.call L .gid-y))
      (if (>= j m) ((return)))
      (decl uint slot (ref dirty_idx j))
      (if (>= slot B) ((return)))
      (decl uint base (* ,(.call L .gid-x) (u 128)))
      (decl uint col (+ base tid))
      (if (< col stride)
        ((set! (ref dst (+ (* (call ulong j) (call ulong stride)) (call ulong col)))
               (ref src (+ (* (call ulong slot) (call ulong stride)) (call ulong col)))))))))

(def (%emit-cegar-scatter-dirty L)
  (.call L .kernel-2d-tid 'mg_cegar_scatter_dirty_b
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'src 0)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'dst 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'dirty_idx 2)
          (.call L .const-arg 'uint 'stride 3)
          (.call L .const-arg 'uint 'm 4)
          (.call L .const-arg 'uint 'B 5))
    `((decl uint j ,(.call L .gid-y))
      (if (>= j m) ((return)))
      (decl uint slot (ref dirty_idx j))
      (if (>= slot B) ((return)))
      (decl uint base (* ,(.call L .gid-x) (u 128)))
      (decl uint col (+ base tid))
      (if (< col stride)
        ((set! (ref dst (+ (* (call ulong slot) (call ulong stride)) (call ulong col)))
               (ref src (+ (* (call ulong j) (call ulong stride)) (call ulong col)))))))))

(def (%emit-cegar-scatter-toks L)
  (.call L .kernel-1d-tid 'mg_cegar_scatter_toks_b
    (list (.call L .buf-arg (.call L .gptr-ro 'int)  'dirty_toks 0)
          (.call L .buf-arg (.call L .gptr-rw 'int)  'all_toks 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'dirty_idx 2)
          (.call L .const-arg 'uint 'm 3)
          (.call L .const-arg 'uint 'B 4))
    `((decl uint j (+ (* ,(.call L .gid-1d) (u 128)) tid))
      (if (< j m)
        ((decl uint slot (ref dirty_idx j))
         (if (< slot B)
           ((set! (ref all_toks slot) (ref dirty_toks j)))))))))

(def (emit-cegar-surgical-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-cegar-gather-dirty  lowering)
    (%emit-cegar-scatter-dirty lowering)
    (%emit-cegar-scatter-toks  lowering)))
