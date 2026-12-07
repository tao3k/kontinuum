;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Backend-Agnostic POO Quant-Tile Algebra for Wide Batch & Indirect Shortlist
;;; (`kernel/tile-pipeline/graph-ast/batch-mv-wide.ss`, ADR-0158).
;;;
;;; ANTI-C-ESCAPE GUARANTEE (enforced by `dev/check-actuator-boundary.ss`):
;;;   - ZERO raw vendor GPU tokens (no Metal/CUDA/ROCm/Ascend/Vulkan syntax!).
;;;   - Pure data-parallel tensor math ONLY (zero speculative/tree control!).
;;;   - Lowers single-source POO Quant prototypes (`QuantQ4Zero.`, `QuantQ8Zero.`,
;;;     `QuantQ6K.`) through ANY `TileLoweringBase.` backend prototype
;;;     (`MetalTileLowering.`, `CudaTileLowering.`, `RocmTileLowering.`,
;;;      `AscendTileLowering.`, `VulkanTileLowering.`).
;;;   - ZERO digits in filename.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering)

(export
  QuantFormatBase.
  QuantQ4Zero.
  QuantQ8Zero.
  QuantQ6K.
  emit-batch-mv-wide-ast)

(def +r-ptrs+ '#(p0 p1 p2 p3))
(def (%acc4 r b) (string->symbol (string-append "a" (number->string r) "_" (number->string b))))
(def (%acc1 b)   (string->symbol (string-append "a_" (number->string b))))
(def (%xsym p b) (string->symbol (string-append p (number->string b))))
(def (%for-bm b body) (if (= b 0) body `(if (> bm (u ,b)) (,body))))
(def (%for-B b body)  (if (= b 0) body `(if (> B (u ,b)) (,body))))

;; Shared abstract helpers (100% delegated to `L : TileLoweringBase.`).
(def (%row-ptrs L)
  (let ((pu8 (.call L .gptr-ro 'uchar)))
    `((decl ,pu8 p0 (+ W (* (call ulong i0) rb)))
      (decl ,pu8 p1 (+ W (* (call ulong i1) rb)))
      (decl ,pu8 p2 (+ W (* (call ulong i2) rb)))
      (decl ,pu8 p3 (+ W (* (call ulong i3) rb))))))

(def (%init-acc4)
  (apply append
    (map (lambda (r) (map (lambda (b) `(decl float ,(%acc4 r b) (f 0.0))) '(0 1 2 3)))
         '(0 1 2 3))))

(def (%emit-acc4 L)
  (map (lambda (b)
         (%for-bm b
           `(set! (ref out (u ,b))
              (call float4
                ,(.call L .warp-sum (%acc4 0 b)) ,(.call L .warp-sum (%acc4 1 b))
                ,(.call L .warp-sum (%acc4 2 b)) ,(.call L .warp-sum (%acc4 3 b))))))
       '(0 1 2 3)))

(def (%idx4-params L)
  `((,(.call L .gptr-ro 'uchar) W) (ulong rb) (uint i0) (uint i1) (uint i2) (uint i3)
    (,(.call L .gptr-ro 'float) X) (uint K) (uint bm) (uint lane) (,(.call L .priv-ptr 'float4) out)))

(def (%nr1-params L)
  `((,(.call L .gptr-ro 'uchar) W) (ulong rb) (uint row)
    (,(.call L .gptr-ro 'float) X) (uint K) (uint B) (uint lane) (,(.call L .priv-ptr 'float) out)))

(def (%q4-unpack-decls L bp-expr)
  `((decl ,(.call L .gptr-ro 'uchar) bp ,bp-expr)
    (decl float d ,(.call L .ld-f16 'bp))
    (decl ushort w0 ,(.call L .ld-ro 'ushort '(+ (+ bp (u 2)) off)))
    (decl ushort w1 ,(.call L .ld-ro 'ushort '(+ (+ bp (u 4)) off)))
    (decl uchar q0 (call uchar w0)) (decl uchar q1 (call uchar (shr w0 (int 8))))
    (decl uchar q2 (call uchar w1)) (decl uchar q3 (call uchar (shr w1 (int 8))))
    (decl float4 lo (call float4 (bit-and q0 (u 15)) (bit-and q1 (u 15)) (bit-and q2 (u 15)) (bit-and q3 (u 15))))
    (decl float4 hi (call float4 (shr q0 (u 4)) (shr q1 (u 4)) (shr q2 (u 4)) (shr q3 (u 4))))))

(def (%q8-unpack-decls L bp-expr)
  `((decl ,(.call L .gptr-ro 'uchar) bp ,bp-expr)
    (decl float d ,(.call L .ld-f16 'bp))
    (decl ,(.call L .gptr-ro 'char) qs ,(.call L .cast-ro 'char '(+ (+ bp (u 2)) off)))
    (decl float4 q0 (call float4 (ref qs (int 0)) (ref qs (int 1)) (ref qs (int 2)) (ref qs (int 3))))
    (decl float4 q1 (call float4 (ref qs (int 4)) (ref qs (int 5)) (ref qs (int 6)) (ref qs (int 7))))))

(def (%q6k-unpack-decls L p-expr)
  `((decl ,(.call L .gptr-ro 'uchar) p ,p-expr)
    (decl float d ,(.call L .ld-f16 '(+ p (u 208))))
    (decl ,(.call L .gptr-ro 'uchar) ql (+ (+ p (* hi_i (u 64))) off))
    (decl ,(.call L .gptr-ro 'uchar) qh (+ (+ (+ p (u 128)) (* hi_i (u 32))) off))
    (decl ,(.call L .gptr-ro 'char) sc ,(.call L .cast-ro 'char '(+ (+ (+ p (u 192)) (* hi_i (u 8))) is)))
    (decl ushort ql0 ,(.call L .ld-ro 'ushort 'ql))
    (decl ushort ql1 ,(.call L .ld-ro 'ushort '(+ ql (u 32))))
    (decl ushort qhb ,(.call L .ld-ro 'ushort 'qh))
    (decl float sc0 (call float (ref sc (int 0)))) (decl float sc2 (call float (ref sc (int 2))))
    (decl float sc4 (call float (ref sc (int 4)))) (decl float sc6 (call float (ref sc (int 6))))
    (decl float2 q0 (call float2
      (- (call int (bit-or (bit-and ql0 (u 15)) (shl (bit-and (shr qhb (u 0)) (u 3)) (u 4)))) (int 32))
      (- (call int (bit-or (bit-and (shr ql0 (u 8)) (u 15)) (shl (bit-and (shr qhb (u 8)) (u 3)) (u 4)))) (int 32))))
    (decl float2 q1 (call float2
      (- (call int (bit-or (bit-and ql1 (u 15)) (shl (bit-and (shr qhb (u 2)) (u 3)) (u 4)))) (int 32))
      (- (call int (bit-or (bit-and (shr ql1 (u 8)) (u 15)) (shl (bit-and (shr qhb (u 10)) (u 3)) (u 4)))) (int 32))))
    (decl float2 q2 (call float2
      (- (call int (bit-or (bit-and (shr ql0 (u 4)) (u 15)) (shl (bit-and (shr qhb (u 4)) (u 3)) (u 4)))) (int 32))
      (- (call int (bit-or (bit-and (shr ql0 (u 12)) (u 15)) (shl (bit-and (shr qhb (u 12)) (u 3)) (u 4)))) (int 32))))
    (decl float2 q3 (call float2
      (- (call int (bit-or (bit-and (shr ql1 (u 4)) (u 15)) (shl (bit-and (shr qhb (u 6)) (u 3)) (u 4)))) (int 32))
      (- (call int (bit-or (bit-and (shr ql1 (u 12)) (u 15)) (shl (bit-and (shr qhb (u 14)) (u 3)) (u 4)))) (int 32))))))

(def (%nr2-params L)
  `((,(.call L .gptr-ro 'uchar) W) (ulong rb) (uint r0) (uint N)
    (,(.call L .gptr-ro 'float) X) (uint K) (uint B) (uint lane) (,(.call L .priv-ptr 'float2) out)))

(def (%sum-f4-pair xl xh)
  `(+ (+ (+ (+ (field ,xl x) (field ,xl y)) (+ (field ,xl z) (field ,xl w)))
         (+ (field ,xh x) (field ,xh y)))
      (+ (field ,xh z) (field ,xh w))))

;; -------------------------------------------------------------------------
;; 1. Hardware-Agnostic POO Quant-Format Prototypes
;; -------------------------------------------------------------------------

(.def (QuantFormatBase. self)
  name:        "abstract"
  type-id:     0
  block-elems: 32
  block-bytes: 0
  k-shift:     5
  .row-bytes-expr:
   (lambda (k-sym)
     `(* (call ulong (shr ,k-sym (int ,(.@ self k-shift)))) (ul ,(.@ self block-bytes)))))

(.def (QuantQ4Zero. self [QuantFormatBase.])
  name:        "q4_0"
  type-id:     2
  block-elems: 32
  block-bytes: 18
  k-shift:     5
  fn-idx4:     'mg_dot4_idx_mv4_q4_0
  fn-nr1:      'mg_dot1_mv8_q4_0

  .emit-idx4:
   (lambda (L)
     (.call L .inline-fn 'void (.@ self fn-idx4) (%idx4-params L)
       `((decl uint nb (shr K (int 5)))
         (decl uint blk0 (shr lane (int 2)))
         (decl uint off (* (bit-and lane (u 3)) (u 4)))
         ,@(%row-ptrs L)
         ,@(%init-acc4)
         (for (decl uint b blk0) (< b nb) (+= b (u 8))
           (decl uint bbase (+ (* b (u 32)) off))
           ,@(apply append
               (map (lambda (bi)
                      (let ((xl (%xsym "xl" bi)) (xh (%xsym "xh" bi)) (xs (%xsym "xs" bi))
                            (xp `(+ X (+ (* (u ,bi) K) bbase))))
                        (if (= bi 0)
                          `((decl float4 ,xl ,(.call L .ld-ro 'float4 xp))
                            (decl float4 ,xh ,(.call L .ld-ro 'float4 `(+ ,xp (u 16))))
                            (decl float ,xs ,(%sum-f4-pair xl xh)))
                          `((decl float4 ,xl (call float4 (f 0.0)))
                            (decl float4 ,xh (call float4 (f 0.0)))
                            (decl float ,xs (f 0.0))
                            (if (> bm (u ,bi))
                              ((set! ,xl ,(.call L .ld-ro 'float4 xp))
                               (set! ,xh ,(.call L .ld-ro 'float4 `(+ ,xp (u 16))))
                               (set! ,xs ,(%sum-f4-pair xl xh))))))))
                    '(0 1 2 3)))
           (decl ulong bo (* (call ulong b) (ul 18)))
           ,@(map (lambda (r)
                    `(scope
                       ,@(%q4-unpack-decls L `(+ ,(vector-ref +r-ptrs+ r) bo))
                       ,@(map (lambda (bi)
                                (%for-bm bi
                                  `(+= ,(%acc4 r bi)
                                       (* d (- (+ ,(.call L .dot 'lo (%xsym "xl" bi))
                                                  ,(.call L .dot 'hi (%xsym "xh" bi)))
                                               (* (f 8.0) ,(%xsym "xs" bi)))))))
                              '(0 1 2 3))))
                  '(0 1 2 3)))
         ,@(%emit-acc4 L))))

  .emit-nr1:
   (lambda (L)
     (.call L .inline-fn 'void (.@ self fn-nr1) (%nr1-params L)
       `((decl uint nb (shr K (int 5)))
         (decl uint blk0 (shr lane (int 2)))
         (decl uint off (* (bit-and lane (u 3)) (u 4)))
         (decl ,(.call L .gptr-ro 'uchar) pr (+ W (* (call ulong row) rb)))
         ,@(map (lambda (bi) `(decl float ,(%acc1 bi) (f 0.0))) '(0 1 2 3 4 5 6 7))
         (for (decl uint b blk0) (< b nb) (+= b (u 8))
           (decl uint bbase (+ (* b (u 32)) off))
           ,@(%q4-unpack-decls L '(+ pr (* (call ulong b) (ul 18))))
           ,@(map (lambda (bi)
                    (%for-B bi
                      `(scope
                         (decl ,(.call L .gptr-ro 'float) xp (+ X (+ (* (u ,bi) K) bbase)))
                         (decl float4 xl ,(.call L .ld-ro 'float4 'xp))
                         (decl float4 xh ,(.call L .ld-ro 'float4 '(+ xp (u 16))))
                         (decl float xs ,(%sum-f4-pair 'xl 'xh))
                         (+= ,(%acc1 bi)
                             (* d (- (+ ,(.call L .dot 'lo 'xl) ,(.call L .dot 'hi 'xh))
                                     (* (f 8.0) xs)))))))
                  '(0 1 2 3 4 5 6 7)))
         ,@(map (lambda (bi) (%for-B bi `(set! (ref out (u ,bi)) ,(.call L .warp-sum (%acc1 bi)))))
                '(0 1 2 3 4 5 6 7))))))

(.def (QuantQ8Zero. self [QuantFormatBase.])
  name:        "q8_0"
  type-id:     8
  block-elems: 32
  block-bytes: 34
  k-shift:     5
  fn-idx4:     'mg_dot4_idx_mv4_q8_0
  fn-nr1:      'mg_dot1_mv8_q8_0

  .emit-idx4:
   (lambda (L)
     (.call L .inline-fn 'void (.@ self fn-idx4) (%idx4-params L)
       `((decl uint nb (shr K (int 5)))
         (decl uint blk0 (shr lane (int 2)))
         (decl uint off (* (bit-and lane (u 3)) (u 8)))
         ,@(%row-ptrs L)
         ,@(%init-acc4)
         (for (decl uint b blk0) (< b nb) (+= b (u 8))
           (decl uint bbase (+ (* b (u 32)) off))
           ,@(apply append
               (map (lambda (bi)
                      (let ((x0 (%xsym "xa" bi)) (x1 (%xsym "xb" bi))
                            (xp `(+ X (+ (* (u ,bi) K) bbase))))
                        (if (= bi 0)
                          `((decl float4 ,x0 ,(.call L .ld-ro 'float4 xp))
                            (decl float4 ,x1 ,(.call L .ld-ro 'float4 `(+ ,xp (u 4)))))
                          `((decl float4 ,x0 (call float4 (f 0.0)))
                            (decl float4 ,x1 (call float4 (f 0.0)))
                            (if (> bm (u ,bi))
                              ((set! ,x0 ,(.call L .ld-ro 'float4 xp))
                               (set! ,x1 ,(.call L .ld-ro 'float4 `(+ ,xp (u 4))))))))))
                    '(0 1 2 3)))
           (decl ulong bo (* (call ulong b) (ul 34)))
           ,@(map (lambda (r)
                    `(scope
                       ,@(%q8-unpack-decls L `(+ ,(vector-ref +r-ptrs+ r) bo))
                       ,@(map (lambda (bi)
                                (%for-bm bi
                                  `(+= ,(%acc4 r bi)
                                       (* d (+ ,(.call L .dot 'q0 (%xsym "xa" bi))
                                               ,(.call L .dot 'q1 (%xsym "xb" bi)))))))
                              '(0 1 2 3))))
                  '(0 1 2 3)))
         ,@(%emit-acc4 L))))

  .emit-nr1:
   (lambda (L)
     (.call L .inline-fn 'void (.@ self fn-nr1) (%nr1-params L)
       `((decl uint nb (shr K (int 5)))
         (decl uint blk0 (shr lane (int 2)))
         (decl uint off (* (bit-and lane (u 3)) (u 8)))
         (decl ,(.call L .gptr-ro 'uchar) pr (+ W (* (call ulong row) rb)))
         ,@(map (lambda (bi) `(decl float ,(%acc1 bi) (f 0.0))) '(0 1 2 3 4 5 6 7))
         (for (decl uint b blk0) (< b nb) (+= b (u 8))
           (decl uint bbase (+ (* b (u 32)) off))
           ,@(%q8-unpack-decls L '(+ pr (* (call ulong b) (ul 34))))
           ,@(map (lambda (bi)
                    (%for-B bi
                      `(scope
                         (decl ,(.call L .gptr-ro 'float) xp (+ X (+ (* (u ,bi) K) bbase)))
                         (decl float4 x0 ,(.call L .ld-ro 'float4 'xp))
                         (decl float4 x1 ,(.call L .ld-ro 'float4 '(+ xp (u 4))))
                         (+= ,(%acc1 bi) (* d (+ ,(.call L .dot 'q0 'x0) ,(.call L .dot 'q1 'x1)))))))
                  '(0 1 2 3 4 5 6 7)))
         ,@(map (lambda (bi) (%for-B bi `(set! (ref out (u ,bi)) ,(.call L .warp-sum (%acc1 bi)))))
                '(0 1 2 3 4 5 6 7))))))

(.def (QuantQ6K. self [QuantFormatBase.])
  name:        "q6_k"
  type-id:     14
  block-elems: 256
  block-bytes: 210
  k-shift:     8
  fn-idx4:     'mg_dot4_idx_mv4_q6_k
  fn-nr2:      'mg_dot2_mv8_q6_k

  .emit-idx4:
   (lambda (L)
     (.call L .inline-fn 'void (.@ self fn-idx4) (%idx4-params L)
       `((decl uint nb (shr K (int 8)))
         (decl uint hi_i (shr lane (int 4)))
         (decl uint sub (bit-and lane (u 15)))
         (decl uint off (* sub (u 2)))
         (decl uint is (shr sub (int 3)))
         ,@(%row-ptrs L)
         ,@(%init-acc4)
         (for (decl uint b (int 0)) (< b nb) (++ b)
           (decl uint bbase (+ (+ (* b (u 256)) (* hi_i (u 128))) off))
           ,@(apply append
               (map (lambda (bi)
                      (let ((x0 (%xsym "xa" bi)) (x1 (%xsym "xb" bi))
                            (x2 (%xsym "xc" bi)) (x3 (%xsym "xd" bi))
                            (xp `(+ X (+ (* (u ,bi) K) bbase))))
                        (if (= bi 0)
                          `((decl float2 ,x0 ,(.call L .ld-ro 'float2 xp))
                            (decl float2 ,x1 ,(.call L .ld-ro 'float2 `(+ ,xp (u 32))))
                            (decl float2 ,x2 ,(.call L .ld-ro 'float2 `(+ ,xp (u 64))))
                            (decl float2 ,x3 ,(.call L .ld-ro 'float2 `(+ ,xp (u 96)))))
                          `((decl float2 ,x0 (call float2 (f 0.0))) (decl float2 ,x1 (call float2 (f 0.0)))
                            (decl float2 ,x2 (call float2 (f 0.0))) (decl float2 ,x3 (call float2 (f 0.0)))
                            (if (> bm (u ,bi))
                              ((set! ,x0 ,(.call L .ld-ro 'float2 xp))
                               (set! ,x1 ,(.call L .ld-ro 'float2 `(+ ,xp (u 32))))
                               (set! ,x2 ,(.call L .ld-ro 'float2 `(+ ,xp (u 64))))
                               (set! ,x3 ,(.call L .ld-ro 'float2 `(+ ,xp (u 96))))))))))
                    '(0 1 2 3)))
           (decl ulong bo (* (call ulong b) (ul 210)))
           ,@(map (lambda (r)
                    `(scope
                       ,@(%q6k-unpack-decls L `(+ ,(vector-ref +r-ptrs+ r) bo))
                       ,@(map (lambda (bi)
                                (%for-bm bi
                                  `(+= ,(%acc4 r bi)
                                       (* d (+ (+ (+ (* sc0 ,(.call L .dot 'q0 (%xsym "xa" bi)))
                                                     (* sc2 ,(.call L .dot 'q1 (%xsym "xb" bi))))
                                                  (* sc4 ,(.call L .dot 'q2 (%xsym "xc" bi))))
                                               (* sc6 ,(.call L .dot 'q3 (%xsym "xd" bi))))))))
                              '(0 1 2 3))))
                  '(0 1 2 3)))
         ,@(%emit-acc4 L))))

  ;; Single-pass zero-spill NR=2 x B<=8 (16 scalar accumulators, reads W ONCE across B=5..8!)
  .emit-nr2:
   (lambda (L)
     (.call L .inline-fn 'void (.@ self fn-nr2) (%nr2-params L)
       `((decl uint nb (shr K (int 8)))
         (decl uint hi_i (shr lane (int 4)))
         (decl uint sub (bit-and lane (u 15)))
         (decl uint off (* sub (u 2)))
         (decl uint is (shr sub (int 3)))
         (decl ,(.call L .gptr-ro 'uchar) p0 (+ W (* (call ulong (call min r0 (- N (u 1)))) rb)))
         (decl ,(.call L .gptr-ro 'uchar) p1 (+ W (* (call ulong (call min (+ r0 (u 1)) (- N (u 1)))) rb)))
         ,@(apply append
             (map (lambda (r) (map (lambda (bi) `(decl float ,(%acc4 r bi) (f 0.0)))
                                   '(0 1 2 3 4 5 6 7)))
                  '(0 1)))
         (for (decl uint b (int 0)) (< b nb) (++ b)
           (decl uint bbase (+ (+ (* b (u 256)) (* hi_i (u 128))) off))
           (decl ulong bo (* (call ulong b) (ul 210)))
           ,@(map (lambda (r)
                    `(scope
                       ,@(%q6k-unpack-decls L `(+ ,(vector-ref +r-ptrs+ r) bo))
                       ,@(map (lambda (bi)
                                (let ((xp `(+ X (+ (* (u ,bi) K) bbase))))
                                  (%for-B bi
                                    `(scope
                                       (decl float2 x0 ,(.call L .ld-ro 'float2 xp))
                                       (decl float2 x1 ,(.call L .ld-ro 'float2 `(+ ,xp (u 32))))
                                       (decl float2 x2 ,(.call L .ld-ro 'float2 `(+ ,xp (u 64))))
                                       (decl float2 x3 ,(.call L .ld-ro 'float2 `(+ ,xp (u 96))))
                                       (+= ,(%acc4 r bi)
                                           (* d (+ (+ (+ (* sc0 ,(.call L .dot 'q0 'x0))
                                                         (* sc2 ,(.call L .dot 'q1 'x1)))
                                                      (* sc4 ,(.call L .dot 'q2 'x2)))
                                                   (* sc6 ,(.call L .dot 'q3 'x3)))))))))
                              '(0 1 2 3 4 5 6 7))))
                  '(0 1)))
         ,@(map (lambda (bi)
                  (%for-B bi
                    `(set! (ref out (u ,bi))
                       (call float2
                         ,(.call L .warp-sum (%acc4 0 bi))
                         ,(.call L .warp-sum (%acc4 1 bi))))))
                '(0 1 2 3 4 5 6 7))))))

;; -------------------------------------------------------------------------
;; 2. Portable Argmax Block Epilogue & Single-Source Kernel Combinators
;; -------------------------------------------------------------------------

(def (%emit-argmax-epilogue L gx-expr s0-sym bound-sym idx-exprs)
  `(for (decl uint b (u 0)) (< b bm) (++ b)
     (decl float4 raw (ref raws b))
     (if (== lane (u 0))
       ((array-decl float rv 4 (init-list (field raw x) (field raw y) (field raw z) (field raw w)))
        (array-decl uint  ri 4 (init-list ,@idx-exprs))
        (decl float bv (neg (f 1e+30))) (decl uint bi (u 0))
        (for (decl uint j (u 0)) (< j (u 4)) (++ j)
          (if (< (+ ,s0-sym j) ,bound-sym)
            ((decl float lv (ref rv j))
             (if (> softcap (f 0.0))
               ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
             (if (> lv bv) ((set! bv lv) (set! bi (ref ri j)))))))
        (set! (ref sv sg) bv) (set! (ref si sg) bi)))
     ,(.call L .local-sync)
     (if (and (== sg (u 0)) (== lane (u 0)))
       ((decl float bv (ref sv (int 0))) (decl uint bi (ref si (int 0)))
        (for (decl uint k (u 1)) (< k (u 4)) (++ k)
          (if (> (ref sv k) bv) ((set! bv (ref sv k)) (set! bi (ref si k)))))
        (set! (ref blk_val (+ (* (+ b0 b) n_blks) ,gx-expr)) bv)
        (set! (ref blk_idx (+ (* (+ b0 b) n_blks) ,gx-expr)) bi)))
     ,(.call L .local-sync)))

(def (emit-batch-mv-wide-ast (L MetalTileLowering.))
  (let ((quants (list QuantQ4Zero. QuantQ8Zero. QuantQ6K.))
        (gx (.call L .gid-x))
        (gy (.call L .gid-y))
        (g1 (.call L .gid-1d))
        (pu8 (.call L .gptr-ro 'uchar))
        (pf32-ro (.call L .gptr-ro 'float))
        (pf32-rw (.call L .gptr-rw 'float))
        (pu32-ro (.call L .gptr-ro 'uint))
        (pu32-rw (.call L .gptr-rw 'uint)))
    `(,(.call QuantQ4Zero. .emit-idx4 L)
      ,(.call QuantQ8Zero. .emit-idx4 L)
      ,(.call QuantQ6K.    .emit-idx4 L)
      ,(.call L .inline-fn 'void 'mg_dot4_idx_mv4_tt
         `((,pu8 W) (uint i0) (uint i1) (uint i2) (uint i3)
           (uint N) (uint K) (uint tt) (,pf32-ro X) (uint bm) (uint lane)
           (,(.call L .priv-ptr 'float4) out))
         `(,@(map (lambda (q)
                    `(if (== tt (u ,(.@ q type-id)))
                       ((call-stmt ,(.@ q fn-idx4) W ,(.call q .row-bytes-expr 'K) i0 i1 i2 i3 X K bm lane out)
                        (return))))
                  quants)
           (for (decl uint b (u 0)) (< b bm) (++ b)
             (decl float r0v (field (call mg_dot4_tt W i0 N K tt (+ X (* b K)) lane) x))
             (decl float r1v (field (call mg_dot4_tt W i1 N K tt (+ X (* b K)) lane) x))
             (decl float r2v (field (call mg_dot4_tt W i2 N K tt (+ X (* b K)) lane) x))
             (decl float r3v (field (call mg_dot4_tt W i3 N K tt (+ X (* b K)) lane) x))
             (set! (ref out b) (call float4 r0v r1v r2v r3v)))))
      ,(.call QuantQ4Zero. .emit-nr1 L)
      ,(.call QuantQ8Zero. .emit-nr1 L)
      ,(.call QuantQ6K.    .emit-nr2 L)
      ;; 1. Zero-spill 2D-grid `mv4-2d` dense projection (B=1..64)
      ,(.call L .kernel-2d 'mg_qmm_mv4_2d
         (list (.call L .buf-arg pu8 'W 0) (.call L .buf-arg pf32-ro 'X 1) (.call L .buf-arg pf32-rw 'Y 2)
               (.call L .const-arg 'uint 'N 3) (.call L .const-arg 'uint 'K 4)
               (.call L .const-arg 'uint 'B 5) (.call L .const-arg 'uint 'add_y 6)
               (.call L .const-arg 'uint 'tt 7))
         `((decl uint r0 (+ (* ,gx (u 16)) (* sg (u 4))))
           (decl uint b0 (* ,gy (u 4)))
           (if (or (>= r0 N) (>= b0 B)) ((return)))
           (decl uint bm (call min (u 4) (- B b0)))
           (array-decl float4 vs 4)
           (call-stmt mg_dot4_mv_tt W r0 N K tt (+ X (* b0 K)) bm lane vs)
           (if (== lane (u 0))
             ((for (decl uint b (u 0)) (< b bm) (++ b)
                (decl float4 v (ref vs b)) (decl uint yb (* (+ b0 b) N))
                ,@(map (lambda (j fld)
                         `(if (< (+ r0 (u ,j)) N)
                            ((set! (ref Y (+ yb (+ r0 (u ,j))))
                                   (?: add_y (+ (ref Y (+ yb (+ r0 (u ,j)))) (field v ,fld)) (field v ,fld))))))
                       '(0 1 2 3) '(x y z w)))))))
      ;; 2. Zero-spill 2D-grid `mv4-2d` fused gated MLP (B=1..64)
      ,(.call L .kernel-2d 'mg_glu_mv4_2d
         (list (.call L .buf-arg pu8 'Wg 0) (.call L .buf-arg pu8 'Wu 1)
               (.call L .buf-arg pf32-ro 'X 2) (.call L .buf-arg pf32-rw 'Y 3)
               (.call L .const-arg 'uint 'N 4) (.call L .const-arg 'uint 'K 5)
               (.call L .const-arg 'uint 'B 6) (.call L .const-arg 'uint 'act_kind 7)
               (.call L .const-arg 'uint 'tt 8))
         `((decl uint r0 (+ (* ,gx (u 16)) (* sg (u 4))))
           (decl uint b0 (* ,gy (u 4)))
           (if (or (>= r0 N) (>= b0 B)) ((return)))
           (decl uint bm (call min (u 4) (- B b0)))
           (array-decl float4 gs 4) (array-decl float4 us 4)
           (call-stmt mg_dot4_mv_tt Wg r0 N K tt (+ X (* b0 K)) bm lane gs)
           (call-stmt mg_dot4_mv_tt Wu r0 N K tt (+ X (* b0 K)) bm lane us)
           (if (== lane (u 0))
             ((for (decl uint b (u 0)) (< b bm) (++ b)
                (decl float4 g (ref gs b)) (decl float4 u (ref us b))
                (decl uint yb (* (+ b0 b) N))
                ,@(map (lambda (j fld)
                         `(if (< (+ r0 (u ,j)) N)
                            ((set! (ref Y (+ yb (+ r0 (u ,j))))
                                   (* (call mg_act (field g ,fld) act_kind) (field u ,fld))))))
                       '(0 1 2 3) '(x y z w)))))))
      ;; 3. Single-pass NR=1 `mv8` dense projection (8 accs, Q4_0/Q8_0)
      ,(.call L .kernel-1d 'mg_qmm_mv8_nr1
         (list (.call L .buf-arg pu8 'W 0) (.call L .buf-arg pf32-ro 'X 1) (.call L .buf-arg pf32-rw 'Y 2)
               (.call L .const-arg 'uint 'N 3) (.call L .const-arg 'uint 'K 4)
               (.call L .const-arg 'uint 'B 5) (.call L .const-arg 'uint 'add_y 6)
               (.call L .const-arg 'uint 'tt 7))
         `((decl uint row (+ (* ,g1 (u 4)) sg))
           (if (>= row N) ((return)))
           (array-decl float vs 8)
           (if (== tt (u 2))
             ((call-stmt mg_dot1_mv8_q4_0 W ,(.call QuantQ4Zero. .row-bytes-expr 'K) row X K B lane vs))
             ((call-stmt mg_dot1_mv8_q8_0 W ,(.call QuantQ8Zero. .row-bytes-expr 'K) row X K B lane vs)))
           (if (== lane (u 0))
             ((for (decl uint b (u 0)) (< b B) (++ b)
                (decl uint idx (+ (* b N) row))
                (set! (ref Y idx) (?: add_y (+ (ref Y idx) (ref vs b)) (ref vs b))))))))
      ;; 4. Single-pass NR=1 `mv8` fused gated MLP (8 accs, Q4_0/Q8_0)
      ,(.call L .kernel-1d 'mg_glu_mv8_nr1
         (list (.call L .buf-arg pu8 'Wg 0) (.call L .buf-arg pu8 'Wu 1)
               (.call L .buf-arg pf32-ro 'X 2) (.call L .buf-arg pf32-rw 'Y 3)
               (.call L .const-arg 'uint 'N 4) (.call L .const-arg 'uint 'K 5)
               (.call L .const-arg 'uint 'B 6) (.call L .const-arg 'uint 'act_kind 7)
               (.call L .const-arg 'uint 'tt 8))
         `((decl uint row (+ (* ,g1 (u 4)) sg))
           (if (>= row N) ((return)))
           (array-decl float gs 8) (array-decl float us 8)
           (if (== tt (u 2))
             ((call-stmt mg_dot1_mv8_q4_0 Wg ,(.call QuantQ4Zero. .row-bytes-expr 'K) row X K B lane gs)
              (call-stmt mg_dot1_mv8_q4_0 Wu ,(.call QuantQ4Zero. .row-bytes-expr 'K) row X K B lane us))
             ((call-stmt mg_dot1_mv8_q8_0 Wg ,(.call QuantQ8Zero. .row-bytes-expr 'K) row X K B lane gs)
              (call-stmt mg_dot1_mv8_q8_0 Wu ,(.call QuantQ8Zero. .row-bytes-expr 'K) row X K B lane us)))
           (if (== lane (u 0))
             ((for (decl uint b (u 0)) (< b B) (++ b)
                (set! (ref Y (+ (* b N) row)) (* (call mg_act (ref gs b) act_kind) (ref us b))))))))
      ;; 5. Zero-spill 2D-grid full-vocab LM-Head (B=1..64)
      ,(.call L .kernel-2d 'mg_lmhead_mv4_2d
         (list (.call L .buf-arg pu8 'W 0) (.call L .buf-arg pf32-ro 'X 1)
               (.call L .buf-arg pf32-rw 'blk_val 2) (.call L .buf-arg pu32-rw 'blk_idx 3)
               (.call L .const-arg 'uint 'V 4) (.call L .const-arg 'uint 'H 5)
               (.call L .const-arg 'uint 'B 6) (.call L .const-arg 'float 'softcap 7)
               (.call L .const-arg 'uint 'n_blks 8) (.call L .const-arg 'uint 'tt 9))
         `((decl uint r0 (+ (* ,gx (u 16)) (* sg (u 4))))
           (decl uint b0 (* ,gy (u 4)))
           (if (>= b0 B) ((return)))
           (decl uint bm (call min (u 4) (- B b0)))
           ,(.call L .local-arr 'float 'sv 4) ,(.call L .local-arr 'uint 'si 4)
           (array-decl float4 raws 4)
           (if (< r0 V)
             ((call-stmt mg_dot4_mv_tt W r0 V H tt (+ X (* b0 H)) bm lane raws))
             ((for (decl uint b (u 0)) (< b bm) (++ b) (set! (ref raws b) (call float4 (neg (f 1e+30)))))))
           ,(%emit-argmax-epilogue L gx 'r0 'V '((+ r0 (u 0)) (+ r0 (u 1)) (+ r0 (u 2)) (+ r0 (u 3))))))
      ;; 6. Indirect Dynamic EMMU-KV Vocab Shortlist LM-Head (B=1..64, 30x-32x fewer DRAM bytes!)
      ,(.call L .kernel-2d 'mg_lmhead_shortlist
         (list (.call L .buf-arg pu8 'W 0) (.call L .buf-arg pf32-ro 'X 1)
               (.call L .buf-arg pu32-ro 'sl_ids 2)
               (.call L .buf-arg pf32-rw 'blk_val 3) (.call L .buf-arg pu32-rw 'blk_idx 4)
               (.call L .const-arg 'uint 'V_short 5) (.call L .const-arg 'uint 'V 6)
               (.call L .const-arg 'uint 'H 7) (.call L .const-arg 'uint 'B 8)
               (.call L .const-arg 'float 'softcap 9) (.call L .const-arg 'uint 'n_blks 10)
               (.call L .const-arg 'uint 'tt 11))
         `((decl uint s0 (+ (* ,gx (u 16)) (* sg (u 4))))
           (decl uint b0 (* ,gy (u 4)))
           (if (>= b0 B) ((return)))
           (decl uint bm (call min (u 4) (- B b0)))
           ,(.call L .local-arr 'float 'sv 4) ,(.call L .local-arr 'uint 'si 4)
           (array-decl float4 raws 4)
           (decl uint i0 (?: (< (+ s0 (u 0)) V_short) (call min (ref sl_ids (+ s0 (u 0))) (- V (u 1))) (u 0)))
           (decl uint i1 (?: (< (+ s0 (u 1)) V_short) (call min (ref sl_ids (+ s0 (u 1))) (- V (u 1))) (u 0)))
           (decl uint i2 (?: (< (+ s0 (u 2)) V_short) (call min (ref sl_ids (+ s0 (u 2))) (- V (u 1))) (u 0)))
           (decl uint i3 (?: (< (+ s0 (u 3)) V_short) (call min (ref sl_ids (+ s0 (u 3))) (- V (u 1))) (u 0)))
           (if (< s0 V_short)
             ((call-stmt mg_dot4_idx_mv4_tt W i0 i1 i2 i3 V H tt (+ X (* b0 H)) bm lane raws))
             ((for (decl uint b (u 0)) (< b bm) (++ b) (set! (ref raws b) (call float4 (neg (f 1e+30)))))))
           ,(%emit-argmax-epilogue L gx 's0 'V_short '(i0 i1 i2 i3))))
      ;; 7. Single-pass zero-spill Q6_K NR=2 LM-Head for B<=8 (8 rows/TG, reads W ONCE!)
      ,(.call L .kernel-1d 'mg_lmhead_q6k_nr2
         (list (.call L .buf-arg pu8 'W 0) (.call L .buf-arg pf32-ro 'X 1)
               (.call L .buf-arg pf32-rw 'blk_val 2) (.call L .buf-arg pu32-rw 'blk_idx 3)
               (.call L .const-arg 'uint 'V 4) (.call L .const-arg 'uint 'H 5)
               (.call L .const-arg 'uint 'B 6) (.call L .const-arg 'float 'softcap 7)
               (.call L .const-arg 'uint 'n_blks 8))
         `((decl uint r0 (+ (* ,g1 (u 8)) (* sg (u 2))))
           ,(.call L .local-arr 'float 'sv 4) ,(.call L .local-arr 'uint 'si 4)
           (array-decl float2 raws 8)
           (if (< r0 V)
             ((call-stmt mg_dot2_mv8_q6_k W ,(.call QuantQ6K. .row-bytes-expr 'H) r0 V X H B lane raws))
             ((for (decl uint b (u 0)) (< b B) (++ b) (set! (ref raws b) (call float2 (neg (f 1e+30)))))))
           (for (decl uint b (u 0)) (< b B) (++ b)
             (decl float2 raw (ref raws b))
             (if (== lane (u 0))
               ((decl float bv (neg (f 1e+30))) (decl uint bi (u 0))
                (if (< r0 V)
                  ((decl float lv (field raw x))
                   (if (> softcap (f 0.0))
                     ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
                   (if (> lv bv) ((set! bv lv) (set! bi r0)))))
                (if (< (+ r0 (u 1)) V)
                  ((decl float lv (field raw y))
                   (if (> softcap (f 0.0))
                     ((set! lv (* softcap (call tanh (call clamp (/ lv softcap) (neg (f 20.0)) (f 20.0)))))))
                   (if (> lv bv) ((set! bv lv) (set! bi (+ r0 (u 1)))))))
                (set! (ref sv sg) bv) (set! (ref si sg) bi)))
             ,(.call L .local-sync)
             (if (and (== sg (u 0)) (== lane (u 0)))
               ((decl float bv (ref sv (int 0))) (decl uint bi (ref si (int 0)))
                (for (decl uint k (u 1)) (< k (u 4)) (++ k)
                  (if (> (ref sv k) bv) ((set! bv (ref sv k)) (set! bi (ref si k)))))
                (set! (ref blk_val (+ (* b n_blks) ,g1)) bv)
                (set! (ref blk_idx (+ (* b n_blks) ,g1)) bi)))
             ,(.call L .local-sync))))
      ;; 8. Batched 4-stream MTP broadcast-concat (`B >= 1`, enables single-CB MTP Prompt KV prefill!)
      ,(.call L .kernel-1d 'mg_broadcast_concat_b
         (list (.call L .buf-arg pf32-ro 'e 0) (.call L .buf-arg pf32-ro 'h4 1)
               (.call L .buf-arg pf32-rw 'out 2)
               (.call L .const-arg 'uint 'H 3) (.call L .const-arg 'uint 'ns 4)
               (.call L .const-arg 'uint 'order 5) (.call L .const-arg 'uint 'B 6))
         `((decl uint gid (+ (* ,g1 (u 128)) (+ (* sg (u 32)) lane)))
           (decl uint twoH (* (u 2) H))
           (decl uint per_tok (* ns twoH))
           (if (>= gid (* B per_tok)) ((return)))
           (decl uint b (/ gid per_tok))
           (decl uint rem (% gid per_tok))
           (decl uint s (/ rem twoH))
           (decl uint k (% rem twoH))
           (decl uint e_off (* b H))
           (decl uint h_off (* (+ (* b ns) s) H))
           (if (== order (u 0))
             ((set! (ref out gid) (?: (< k H) (ref e (+ e_off k)) (ref h4 (+ h_off (- k H))))))
             ((set! (ref out gid) (?: (< k H) (ref h4 (+ h_off k)) (ref e (+ e_off (- k H)))))))))
      ;; 9. Batched 2D row-wise pair concat: `[B, D0] || [B, D1] -> [B, D0 + D1]` (for split QKV+Gate / Beta+Alpha!)
      ,(.call L .kernel-1d 'mg_pair_concat_b
         (list (.call L .buf-arg pf32-ro 'a 0) (.call L .buf-arg pf32-ro 'b_in 1)
               (.call L .buf-arg pf32-rw 'out 2)
               (.call L .const-arg 'uint 'D0 3) (.call L .const-arg 'uint 'D1 4)
               (.call L .const-arg 'uint 'B 5))
         `((decl uint gid (+ (* ,g1 (u 128)) (+ (* sg (u 32)) lane)))
           (decl uint tot (+ D0 D1))
           (if (>= gid (* B tot)) ((return)))
           (decl uint b (/ gid tot))
           (decl uint k (% gid tot))
           (set! (ref out gid)
                 (?: (< k D0)
                     (ref a (+ (* b D0) k))
                     (ref b_in (+ (* b D1) (- k D0))))))))))
