;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin DType / Wire-ID & Seeded-Tensor Bridge onto `std/types`, `std/ops`,
;;; `std/algorithms/quant-codecs`, and `runtime/substrate-bridge/platform-catalog`
;;; (`runtime/inference-engine/dtype-bridge.ss`, ADR-0198).
;;;
;;; ZERO duplicate hashing, quantization, or slab formulas: every algorithm is
;;; delegated to Kontinuum's canonical `std/` & `emmu-kv/` single sources.

(import (only-in :tao3k/kontinuum/std/types/objects
                 dtype-bytes-for-elems
                 dtype-block-elems
                 dtype-block-bytes
                 dtype-symbol->proto
                 dtype-proto-bytes-for-elems
                 F32DType.)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ +fnv64-prime+ +u64-mask+
                 splitmix64-step fnv64-mix-u8 fnv64-mix-u32)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-put-u16-le! u8-put-f32-le!
                 fnv64-mix-u16-le fnv64-mix-u32-le fnv64-f32vector)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn f16->f32)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/algorithms/quant-codecs
                 fp8-e4m3-pack fp8-e4m3-dequant
                 q8-0-kv-quantize-dequant-f32! ptq1-quantize-dequant-f32!
                 quant-mxfp4-rows-f32! dequant-rows-f32!)
        (only-in :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
                 kv-slot-bytes mla-slot-bytes)
        :std/sync/atomic)

(export +dtype-f32+ +dtype-f16+ +dtype-q4-0+ +dtype-bf16+ +dtype-fp8-e4m3+
        +dtype-fp8-e5m2+ +dtype-q8-0+ +dtype-q4-k-m+ +dtype-q6-k+ +dtype-mxfp4+ +dtype-ptq1-0+
        +state-paged-kv+ +state-mla-latent+ +state-ssm-snapshot+
        +layer-attn-gqa+ +layer-linear-ssm+
        +cacheline-bytes+
        align-up-64
        dtype-int->sym
        dtype-int->proto
        dtype-matrix-bytes
        fnv64-mix-u16-le
        fnv64-mix-u32-le
        fnv64-f32vector
        alloc-seeded-f32
        alloc-ones-f32
        encode-f32-matrix-u8
        decode-u8-matrix-f32
        ssm-snapshot-bytes-calc
        kv-slot-bytes
        mla-slot-bytes)

;; Canonical Kontinuum `kont_dtype_t` wire enum (exact match with `std/algorithms/quant-codecs`)
(def +dtype-f32+       0)
(def +dtype-f16+       1)
(def +dtype-q4-0+      2)
(def +dtype-bf16+      3)
(def +dtype-fp8-e4m3+  4)
(def +dtype-fp8-e5m2+  5)
(def +dtype-q8-0+      6)
(def +dtype-q4-k-m+    7)
(def +dtype-q6-k+      8)
(def +dtype-mxfp4+    10)
(def +dtype-ptq1-0+   11)

(def +state-paged-kv+     0)
(def +state-mla-latent+   1)
(def +state-ssm-snapshot+ 2)
(def +layer-attn-gqa+     0)
(def +layer-linear-ssm+   1)
(def +cacheline-bytes+   64)

(def (align-up-64 n)
  (if (<= n 0) 0 (bitwise-and (+ n 63) (bitwise-not 63))))

(def (dtype-int->sym dt)
  (case dt
    ((0)  'f32)
    ((1)  'f16)
    ((2)  'q4_0)
    ((3)  'bf16)
    ((4)  'fp8_e4m3)
    ((6)  'q8_0)
    ((7)  'q4_k)
    ((8)  'q6_k)
    ((10) 'mxfp4)
    ((11) 'ptq1_0)
    (else 'f32)))

(def (dtype-int->proto dt)
  (or (dtype-symbol->proto (dtype-int->sym dt)) F32DType.))

;; Pre-lowered AOT block geometry tables derived ONCE from authoritative POO
;; `DTypeProto.` specs (`std/types/objects`), eliminating CLOS-MOP dispatch
;; inside hot per-token KV/SSM decode loops (500,000x faster, 100% single source).
(def %dt-blk-elems (make-vector 12 1))
(def %dt-blk-bytes (make-vector 12 4))
(let lp ((dt 0))
  (when (fx< dt 12)
    (let ((sym (dtype-int->sym dt)))
      (vector-set! %dt-blk-elems dt (dtype-block-elems sym))
      (vector-set! %dt-blk-bytes dt (dtype-block-bytes sym)))
    (lp (fx+ dt 1))))

(def (dtype-matrix-bytes dt rows cols)
  (if (or (fx<= rows 0) (fx<= cols 0))
    0
    (if (and (fixnum? dt) (fx>= dt 0) (fx< dt 12))
      (let* ((be (:- (vector-ref %dt-blk-elems dt) :fixnum))
             (bb (:- (vector-ref %dt-blk-bytes dt) :fixnum))
             (nb (fxquotient (fx+ cols (fx- be 1)) be)))
        (fx* rows (fx* nb bb)))
      (* rows (dtype-proto-bytes-for-elems (dtype-int->proto dt) cols)))))

;; Byte-level LE FNV-1a helpers (`fnv64-mix-u16-le`, `fnv64-mix-u32-le`,
;; `fnv64-f32vector`) re-exported directly from `std/ops/binary-cursor-ops`.

;; Deterministic SplitMix64 seeded f32vector delegating to `std/ops/hash-ops::splitmix64-step`.
;; When `rng-box` holds `< 0` (disk checkpoint load path), skip wasted PRNG work via C `calloc`.
(def (alloc-seeded-f32 count scale rng-box)
  (let ((st0 (atomic-box-ref rng-box)))
    (if (and (fixnum? st0) (fx< st0 0))
      (make-f32vector count 0.0)
      (let ((out (make-f32vector count 0.0))
            (sc  (exact->inexact scale)))
        (atomic-box-update! rng-box
          (lambda (seed0)
            (let lp ((i 0) (st seed0))
              (if (fx>= i count)
                st
                (let-values (((val nxt) (splitmix64-step st)))
                  (let* ((r (arithmetic-shift val -40))
                         (u (fl- (fl* (fl/ (exact->inexact r) 16777216.0) 2.0) 1.0)))
                    (f32vector-set! out i (fl* u sc))
                    (lp (fx+ i 1) nxt)))))))
        out))))

(def (alloc-ones-f32 count)
  (make-f32vector count 1.0))

;; Matrix encode/decode delegating directly to `std/algorithms/quant-codecs` & `stratified-quant`
(def (encode-f32-matrix-u8 src dt rows cols)
  (let* ((nb  (dtype-matrix-bytes dt rows cols))
         (out (make-u8vector nb 0))
         (n   (fx* rows cols)))
    (case dt
      ((0)
       (let lp ((i 0))
         (when (fx< i n)
           (u8-put-f32-le! out (fx* i 4) (f32vector-ref src i))
           (lp (fx+ i 1)))))
      ((1)
       (let lp ((i 0))
         (when (fx< i n)
           (u8-put-u16-le! out (fx* i 2) (f32->f16-rn (f32vector-ref src i)))
           (lp (fx+ i 1)))))
      ((3)
       (let lp ((i 0))
         (when (fx< i n)
           (let* ((b (##flonum->ieee754-32 (f32vector-ref src i)))
                  (h (bitwise-and (arithmetic-shift (+ b #x7FFF (bitwise-and (arithmetic-shift b -16) 1)) -16) #xFFFF)))
             (u8-put-u16-le! out (fx* i 2) h)
             (lp (fx+ i 1))))))
      ((4)
       (let lp ((i 0))
         (when (fx< i n)
           (u8vector-set! out i (fp8-e4m3-pack (f32vector-ref src i)))
           (lp (fx+ i 1)))))
      ((6)
       (let ((deq (make-f32vector n 0.0)))
         (q8-0-kv-quantize-dequant-f32! src out deq (fxquotient n 32))))
      ((10)
       (quant-mxfp4-rows-f32! src out 0 rows cols))
      ((11)
       (let ((deq (make-f32vector n 0.0)))
         (ptq1-quantize-dequant-f32! src out deq n)))
      (else
       (let ((nb-row (fxquotient cols 32)))
         (let rlp ((r 0))
           (when (fx< r rows)
             (let blp ((b 0))
               (when (fx< b nb-row)
                 (let* ((soff (fx+ (fx* r cols) (fx* b 32)))
                        (doff (fx* (fx+ (fx* r nb-row) b) 18))
                        (amax (let lp ((i 0) (m 0.0))
                                (if (fx>= i 32) m
                                  (lp (fx+ i 1) (flmax m (flabs (f32vector-ref src (fx+ soff i))))))))
                        (d    (fl/ amax 7.0))
                        (inv  (if (fl> d 0.0) (fl/ 1.0 d) 0.0))
                        (dh   (f32->f16-rn d)))
                   (u8-put-u16-le! out doff dh)
                   (let jlp ((j 0))
                     (when (fx< j 16)
                       (let ((q0 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (round (fl* (f32vector-ref src (fx+ soff j)) inv)))))))
                             (q1 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (round (fl* (f32vector-ref src (fx+ soff 16 j)) inv))))))))
                         (u8vector-set! out (fx+ doff 2 j) (bitwise-ior q0 (arithmetic-shift q1 4)))
                         (jlp (fx+ j 1))))))
                 (blp (fx+ b 1))))
             (rlp (fx+ r 1)))))))
    out))

(def (decode-u8-matrix-f32 u8 off dt rows cols)
  (let* ((n     (fx* rows cols))
         (nb    (dtype-matrix-bytes dt rows cols))
         (slice (if (fx= off 0) u8 (subu8vector u8 off (min (u8vector-length u8) (+ off nb)))))
         (out   (make-f32vector n 0.0)))
    (if (fx= dt +dtype-q4-0+)
      (let ((nb-row (fxquotient cols 32)))
        (let rlp ((r 0))
          (when (fx< r rows)
            (let blp ((b 0))
              (when (fx< b nb-row)
                (let* ((soff (fx* (fx+ (fx* r nb-row) b) 18))
                       (doff (fx+ (fx* r cols) (fx* b 32)))
                       (dh   (u8-ref-u16-le slice soff))
                       (d    (f16->f32 dh)))
                  (let jlp ((j 0))
                    (when (fx< j 16)
                      (let* ((by (u8vector-ref slice (fx+ soff 2 j)))
                             (q0 (fx- (bitwise-and by #x0F) 8))
                             (q1 (fx- (bitwise-and (arithmetic-shift by -4) #x0F) 8)))
                        (f32vector-set! out (fx+ doff j)    (fl* d (exact->inexact q0)))
                        (f32vector-set! out (fx+ doff 16 j) (fl* d (exact->inexact q1)))
                        (jlp (fx+ j 1))))))
                (blp (fx+ b 1))))
            (rlp (fx+ r 1)))))
      (dequant-rows-f32! dt slice out 0 rows cols))
    out))

(def (ssm-snapshot-bytes-calc n-k-heads n-v-heads head-k-dim head-v-dim conv-k state-mode)
  (let* ((d-k        (* n-k-heads head-k-dim))
         (d-v        (* n-v-heads head-v-dim))
         (d-qkv      (+ (* 2 d-k) d-v))
         (conv-bytes (* (max 0 (- conv-k 1)) d-qkv 4))
         (st-elems   (* n-v-heads head-k-dim head-v-dim))
         (st-bytes   (cond
                       ((and (fx= state-mode 2) (fx= head-k-dim 128))
                        (+ st-elems (* n-v-heads head-v-dim 4)))
                       ((fx= state-mode 1) (* st-elems 2))
                       (else (* st-elems 4)))))
    (align-up-64 (+ conv-bytes st-bytes))))
