;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable 128-Thread (`4`-Warp) Compact-SRAM `BM=32, BN=64, BK=32`
;;; K-Major Non-Transposed Hyper-Connection & Shared-Expert Matrix-Engine Tiles
;;; (`kernel/tile-pipeline/features/graph-ast/compact-hc-amx-tiles.ss`).
;;;
;;; Formal Feature Name:        `compact-hyperconnection-mma`
;;; Formal Implementation Name: `zero-stot-compact-sram-hc-and-shexp-mma`
;;;
;;; Occupancy & Layout Invariant:
;;;   - `sA[32][36]` (`2,304 B`) + K-major `sB[32][68]` (`4,352 B`) = `6,656 B` (`4` TGs/core!)
;;;   - Non-transposed `simdgroup_load(..., false)` with `packed_char4` (`Q8_0`) and
;;;     IEEE-754 `0x64006400` magic-bias (`Q6_K`), `0-ULP` exact FP32 accumulation.
;;;   - `mg_hc_up_camx_m32_*` keeps zero `sTot` SRAM via L2-resident `x` accumulation across `ci`.

(import :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-moe-amx-tiles)

(export
  emit-compact-hc-amx-tiles-ast)

(def +chc-stride+ 36)
(def +chc-grid+   (emit-cmoe-grid 32 64 1))

;; Shared `BM=32, BN=64, BK=32` K-major step: stage `sA`, dequant `sB[32][68]`, non-transposed MAC.
(def (%chc-k-step L src-sym k-sym w-emitter)
  (tile-ir-stmts L
    (splice (emit-cmoe-stage-sa-contig L 32 src-sym k-sym 'k0 'b0 'bm))
    (splice w-emitter)
    (barrier)
    (splice (emit-mma-grid-k-mac! L +chc-grid+ 'sA 'sB #f +chc-stride+
                                  row-guard: #f unroll?: #t sb-kmajor?: #t sb-stride: 68))
    (barrier)))

;; Shared 2-pass FP32 `sC` writeback; `row-body` receives `(r, c)` within `r_base`.
(def (%chc-two-pass-epilogue L row-body)
  (tile-ir-stmts L
    (decl (lptr-rw float) sC (lcast float sB))
    (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
      (if (== (shr sg (int 1)) pass)
        ((splice (emit-mma-grid-store-sram! L +chc-grid+ 'sC 64 row-base: '(u 0) row-guard: #f))))
      (barrier)
      (decl uint r_base (* pass (u 16)))
      (if (< r_base bm)
        ((decl uint nr (call min (u 16) (- bm r_base)))
         (for (decl uint i tid) (< i (* nr (u 64))) (+= i (u 128))
           (decl uint r (shr i (int 6)))
           (decl uint c (bit-and i (u 63)))
           (splice row-body))))
      (barrier))))

;; (A) 128t K-Major Compact-SRAM `BM=32, BN=64` Q8_0 Hyper-Connection DOWN (`6,656 B`, `4` TGs/core)
(def (%emit-hc-dn-camx L)
  (tile-kernel-2d-tid L 'mg_hc_dn_camx_m32_q8_0
    ((ro uchar W 0) (ro float hh 1) (rw float act 2) (rw float alpha 3)
     (const uint N 4) (const uint CH 5) (const uint LR 6) (const uint B 7) (const float inv_c 8))
    (decl uint n0 (* (gid-x) (u 64)))
    (decl uint b0 (* (gid-y) (u 32)))
    (if (or (>= n0 N) (>= b0 B)) ((return)))
    (decl uint ns (- N LR))
    (decl uint bm (call min (u 32) (- B b0)))
    (decl uint nb (shr CH (int 5)))
    (local-array half sA (* 32 +chc-stride+))
    (local-array half sB (* 32 68))
    (splice (emit-mma-grid-decls L +chc-grid+))
    (splice (emit-cmoe-sa-coords L 32))
    (decl uint b_r (shr tid (int 1)))
    (decl uint b_h (bit-and tid (u 1)))
    (for (decl uint k0 (u 0)) (< k0 CH) (+= k0 (u 32))
      (splice (%chc-k-step L 'hh 'CH
                (emit-camx-load-w-km32-2t "q8_0" L 'W '(+ n0 b_r) 'N 'nb 'k0 'b_h 'b_r 'sB 68))))
    (splice
      (%chc-two-pass-epilogue L
        (tile-ir-stmts L
          (decl uint gr (+ n0 c))
          (if (< gr N)
            ((decl uint bb (+ (+ b0 r_base) r))
             (decl float val (* inv_c (ref sC i)))
             (if (< gr LR)
               ((set! (ref act (+ (* (call ulong bb) (call ulong LR)) (call ulong gr))) (call mg_silu val)))
               ((set! (ref alpha (+ (* (call ulong bb) (call ulong ns)) (call ulong (- gr LR))))
                      (* (f 2.0) (call mg_sig val))))))))))))

;; (B) 128t K-Major Compact-SRAM `BM=32, BN=64` Q8_0 SHEXP_DOWN_ADD (`6,656 B`, `4` TGs/core)
(def (%emit-shexp-dn-camx L)
  (tile-kernel-2d-tid L 'mg_shexp_dn_camx_m32_q8_0
    ((ro uchar Wd 0) (ro float act 1) (ro float sh_gate 2) (rw float ym 3)
     (const uint H 4) (const uint ff 5) (const uint B 6))
    (decl uint n0 (* (gid-x) (u 64)))
    (decl uint b0 (* (gid-y) (u 32)))
    (if (or (>= n0 H) (>= b0 B)) ((return)))
    (decl uint bm (call min (u 32) (- B b0)))
    (decl uint nb (shr ff (int 5)))
    (local-array half sA (* 32 +chc-stride+))
    (local-array half sB (* 32 68))
    (splice (emit-mma-grid-decls L +chc-grid+))
    (splice (emit-cmoe-sa-coords L 32))
    (decl uint b_r (shr tid (int 1)))
    (decl uint b_h (bit-and tid (u 1)))
    (for (decl uint k0 (u 0)) (< k0 ff) (+= k0 (u 32))
      (splice (%chc-k-step L 'act 'ff
                (emit-camx-load-w-km32-2t "q8_0" L 'Wd '(+ n0 b_r) 'H 'nb 'k0 'b_h 'b_r 'sB 68))))
    (splice
      (%chc-two-pass-epilogue L
        (tile-ir-stmts L
          (if (< (+ n0 c) H)
            ((decl uint bb (+ (+ b0 r_base) r))
             (+= (ref ym (+ (* (call ulong bb) (call ulong H)) (call ulong (+ n0 c))))
                 (* (ref sh_gate bb) (ref sC i))))))))))

;; (C) 128t K-Major Compact-SRAM `BM=32, BN=64` HC_UP_MIX (`Q6_K` & `Q8_0`, `6,656 B`, zero `sTot`)
(def (%emit-hc-up-camx-q qname L)
  (def nm    (if (string=? qname "q6_k") 'mg_hc_up_camx_m32_q6_k 'mg_hc_up_camx_m32_q8_0))
  (def bsh   (if (string=? qname "q6_k") 8 5))
  (def bbyte (if (string=? qname "q6_k") 210 34))
  (tile-kernel-2d-tid L nm
    ((ro uchar W_up 0) (ro float act 1) (ro float hh 2) (rw float x 3)
     (const uint H 4) (const uint LR 5) (const uint ns 6) (const uint B 7))
    (decl uint n0 (* (gid-x) (u 64)))
    (decl uint b0 (* (gid-y) (u 32)))
    (if (or (>= n0 H) (>= b0 B)) ((return)))
    (decl uint CH (* ns H))
    (decl uint bm (call min (u 32) (- B b0)))
    (decl uint nb (shr LR (int ,bsh)))
    (decl float inv_ns (/ (f 1.0) (call float ns)))
    (local-array half sA (* 32 +chc-stride+))
    (local-array half sB (* 32 68))
    (splice (emit-mma-grid-decls L +chc-grid+ accs?: #f))
    (splice (emit-cmoe-sa-coords L 32))
    (decl uint b_r (shr tid (int 1)))
    (decl uint b_h (bit-and tid (u 1)))
    (for (decl uint ci (u 0)) (< ci ns) (++ ci)
      (splice (emit-mma-grid-decls L +chc-grid+ coords?: #f))
      (decl uint c_off (* ci H))
      (decl (gptr-ro uchar) Wc (+ W_up (* (* (call ulong c_off) (call ulong nb)) (ul ,bbyte))))
      (for (decl uint k0 (u 0)) (< k0 LR) (+= k0 (u 32))
        (splice (%chc-k-step L 'act 'LR
                  (emit-camx-load-w-km32-2t qname L 'Wc '(+ n0 b_r) 'H 'nb 'k0 'b_h 'b_r 'sB 68))))
      (splice
        (%chc-two-pass-epilogue L
          (tile-ir-stmts L
            (if (< (+ n0 c) H)
              ((decl uint bb (+ (+ b0 r_base) r))
               (decl ulong xidx (+ (* (call ulong bb) (call ulong H)) (call ulong (+ n0 c))))
               (decl float term
                     (* (call mg_sig (ref sC i))
                        (ref hh (+ (+ (* (call ulong bb) (call ulong CH)) (call ulong c_off)) (call ulong (+ n0 c))))))
               (decl float acc (?: (== ci (u 0)) term (+ (ref x xidx) term)))
               (set! (ref x xidx) (?: (== (+ ci (u 1)) ns) (* acc inv_ns) acc))))))))))

(def (emit-compact-hc-amx-tiles-ast (lowering MetalTileLowering.))
  [(%emit-hc-dn-camx lowering)
   (%emit-shexp-dn-camx lowering)
   (%emit-hc-up-camx-q "q6_k" lowering)
   (%emit-hc-up-camx-q "q8_0" lowering)])
