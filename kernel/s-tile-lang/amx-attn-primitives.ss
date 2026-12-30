;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Reusable Portable SIMT/AMX Online-Attention Tile Primitives
;;; (`kernel/s-tile-lang/amx-attn-primitives.ss`).
;;;
;;; Single source of microarchitectural attention building blocks shared across
;;; BOTH Target Verify GQA (`kernel/tile-pipeline/features/graph-ast/amx-verify-gqa-tiles.ss`)
;;; AND DFlash Bidirectional GQA (`kernel/tile-pipeline/features/dflash-ast/dflash-real-ckpt-amx-tiles.ss`):
;;;   1. 1-cycle zero-barrier diagonal AMX rescale (`emit-simt-amx-diag-rescale-stmts`)
;;;   2. Hoisted RoPE inverse-frequency table init (`emit-simt-rope-freq-table-init-stmts`)
;;;   3. Warp-private MMA tile staging barrier discipline (`emit-simt-amx-warp-private-barrier`)
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import "./syntax.ss")

(export
  emit-simt-amx-diag-rescale-stmts
  emit-simt-rope-freq-table-init-stmts
  emit-simt-amx-warp-private-store-stmts)

(declare (block) (standard-bindings) (extended-bindings))

;; 1-cycle zero-barrier diagonal AMX rescale: multiplies each register-resident
;; `simdgroup_float8x8` output accumulator `o_k` on the left by `diag(alpha_0..7)`
;; stored in `sDiag[8x8]` whenever `ctrl-expr != 0`.
(def (emit-simt-amx-diag-rescale-stmts L ctrl-expr sdiag-sym o-syms)
  (tile-ir-stmts L
    (if (!= ,ctrl-expr (u 0))
      ((mma-acc fdiag)
       (mma-load fdiag ,sdiag-sym 8 (u 0) (u 0) #f)
       (splice (map (lambda (osym) (tile-ir L (mma-mul ,osym fdiag ,osym))) o-syms))))))

;; Hoisted RoPE inverse-frequency table initialization: computes
;; `sFreq[j] = rope_theta^(-2*j / hd)` ONCE across the first `half-hd` threads
;; instead of recomputing `pow()` per `(row, j)` inside Q and K loops.
(def (emit-simt-rope-freq-table-init-stmts L sfreq-sym theta-sym (half-hd : :fixnum))
  (let ((inv-half-hd (/ 1.0 (exact->inexact half-hd))))
    (tile-ir-stmts L
      (if (< tid (u ,half-hd))
        ((set! (ref ,sfreq-sym tid)
               (/ (f 1.0) (call pow ,theta-sym (* (call float tid) (f ,inv-half-hd))))))))))

;; Warp-private MMA store into disjoint per-warp SRAM slice `dst-sym` followed
;; strictly by `(warp-barrier)` (NEVER a redundant full-TG 256t `(barrier)`!).
(def (emit-simt-amx-warp-private-store-stmts L o-syms dst-sym (stride : :fixnum) col-base-expr)
  (tile-ir-stmts L
    (splice
      (let lp ((xs o-syms) (idx 0) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let ((col-expr (if (fx= idx 0)
                            col-base-expr
                            `(+ ,col-base-expr (u ,(fx* idx 8))))))
            (lp (cdr xs) (fx+ idx 1)
                (cons (tile-ir L (mma-store ,(car xs) ,dst-sym stride ,col-expr (u 0)))
                      acc))))))
    (warp-barrier)))
