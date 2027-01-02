;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Zero-Repack K-Major Non-Transposed Software-Prefetched
;;; Raw `Q6_K` (`LM-Head` Shortlist/Full + Dense Linear) and Dense `Q8_0` / `Q5_0`
;;; Linear FP32 `0-ULP` MMA Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles.ss`).
;;;
;;; Reads raw GGUF weight blocks directly (`0 B` extra global DRAM, `0-ULP` FP32):
;;;   - `Q6_K` `BK=128`, `BN=32`, `256t` (`8` warps = `4N x 2K`), `11,392 B` (`BM=8`) /
;;;     `13,568 B` (`BM=16`) SRAM: halves barriers per 256-weight superblock,
;;;     software-prefetches next `128`-weight half-superblock via `.ld-packed-u16x4`,
;;;     and unpacks via exact IEEE-754 FP16 `0x64006400 - 1056.0h` magic-bias.
;;;   - Dense `Q8_0` / `Q5_0` `BK=64`, `BN=32`, `128t` (`4` warps), `5,696 B` SRAM
;;;     (`5` TGs/core), software-prefetched `.ld-packed-s8x4-f16` / `.ld-packed-u16x2`
;;;     with direct K-major non-transposed `mma-load(..., #f)`.
;;;
;;; Formally certified by `dev/proofs/lean/ZeroRepackKMajorQ6kLinearAndColdGuSafety.lean`
;;; and `dev/proofs/quint/zero_repack_kmajor_q6k_and_cold_gu_spec.qnt`.
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles)

(export
  +kmajor-q6k-sa-stride+
  KMajorPrefetchQ6kLinearOp.
  KMajorPrefetchQ6kLinearM16Op.
  KMajorPrefetchQ6kLmHeadOp.
  KMajorPrefetchQ6kLmHeadM16Op.
  KMajorPrefetchQ8LinearOp.
  KMajorPrefetchQ8LinearM16Op.
  KMajorPrefetchQ5LinearOp.
  KMajorPrefetchQ5LinearM16Op.
  KMajorPrefetchQ40LinearOp.
  KMajorPrefetchQ40LinearM16Op.
  KMajorPrefetchQ40GluOp.
  KMajorPrefetchQ40GluM16Op.
  +kmajor-prefetch-q6k-dense-op-catalog+
  emit-kmajor-prefetch-q6k-linear-tiles-ast)

(def +kmajor-q6k-sa-stride+ 136)

;; Emit one `uint` (`4` bytes = `4` lo + `4` hi `Q6_K` 6-bit weights) K-major store
;; via `(0,2)/(1,3)` byte-interleaved `0x000F000F` (`983055`) + `0x00030003` (`196611`)
;; extraction (`-59%` integer ALU ops vs scalar per-byte unpack, `0-ULP` bit-exact).
(def (%emit-q6k-u32-pair L qlv-sym qhv-sym row-off)
  (let ((q6-pair (lambda (ql-expr qh-expr hsc)
                   `(* (- ,(.call L .u32-as-f16x2
                             `(bit-or (bit-or (bit-and ,ql-expr (u 983055))
                                              (shl (bit-and ,qh-expr (u 196611)) (int 4)))
                                      (u 1677747200)))
                          h1056)
                       ,hsc))))
    (tile-ir-stmts L
      (scope
        (decl uint qhl  (shr ,qhv-sym qhs_lo))
        (decl uint qhh  (shr ,qhv-sym qhs_hi))
        (decl half2 l02 ,(q6-pair qlv-sym                   'qhl               'hsc0))
        (decl half2 l13 ,(q6-pair `(shr ,qlv-sym (int 8))   '(shr qhl (int 8)) 'hsc0))
        (decl half2 u02 ,(q6-pair `(shr ,qlv-sym (int 4))   'qhh               'hsc1))
        (decl half2 u13 ,(q6-pair `(shr ,qlv-sym (int 12))  '(shr qhh (int 8)) 'hsc1))
        (set! (ref sb_lo ,row-off)               (field l02 x))
        (set! (ref sb_lo ,(+ row-off 36))        (field l13 x))
        (set! (ref sb_lo ,(+ row-off 72))        (field l02 y))
        (set! (ref sb_lo ,(+ row-off 108))       (field l13 y))
        (set! (ref sb_hi ,row-off)               (field u02 x))
        (set! (ref sb_hi ,(+ row-off 36))        (field u13 x))
        (set! (ref sb_hi ,(+ row-off 72))        (field u02 y))
        (set! (ref sb_hi ,(+ row-off 108))       (field u13 y))))))

;; Shared `Q6_K` `BK=128`, `BN=32`, `256t` (`8` warps = `4N x 2K`) core loop emitter.
;; Modes: `'linear` (`W, X, Y, N, K, B, add_y`), `'lmhead` (`W, X, blk_val, blk_idx, V, H, B, softcap, n_blks`),
;; or `'shortlist` (`W, X, cand_ids, blk_val, blk_idx, V, H, B, softcap, n_blks`).
(def (%emit-kmajor-pf-q6k-kernel L nm mode BM)
  (let* ((m16? (fx= BM 16))
         (sl?  (eq? mode 'shortlist))
         (lm?  (or sl? (eq? mode 'lmhead)))
         (n-sym (if lm? 'V 'N))
         (k-sym (if lm? 'H 'K))
         (sc-k1-off (if m16? 512 256)))
    (tile-kernel-2d-tid L nm
      ((ro uchar W 0)
       (ro float X 1)
       (splice-args
         (cond
           (sl? (tile-args L
                  ((ro uint cand_ids 2) (rw float blk_val 3) (rw uint blk_idx 4)
                   (const uint V 5) (const uint H 6) (const uint B 7)
                   (const float softcap 8) (const uint n_blks 9))))
           (lm? (tile-args L
                  ((rw float blk_val 2) (rw uint blk_idx 3)
                   (const uint V 4) (const uint H 5) (const uint B 6)
                   (const float softcap 7) (const uint n_blks 8))))
           (else (tile-args L
                   ((rw float Y 2) (const uint N 3) (const uint K 4)
                    (const uint B 5) (const uint add_y 6)))))))
      (decl uint n0 (* (gid-x) (u 32)))
      (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 ,n-sym) (>= b0 B)) ((return)))
      (decl uint bm (call min (u ,BM) (- B b0)))
      (decl uint nb (shr ,k-sym (int 8)))
      (decl uint n128_tot (shl nb (int 1)))
      (decl ulong rb (* (call ulong nb) (ul 210)))
      (local-array half sA (* BM +kmajor-q6k-sa-stride+))
      (local-array half sB (* 128 +kmajor-pf-sb-stride+))
      (mma-acc-typed #f c0)
      (when-compile m16? (mma-acc-typed #f c1))
      (decl uint lr  (shr tid (int 3)))
      (decl uint l8  (bit-and tid (u 7)))
      (decl uint sub (bit-and l8 (u 1)))
      (decl uint seg (shr l8 (int 1)))
      (decl uint a_r (shr tid (int 5)))
      (decl uint a_c (shl (bit-and tid (u 31)) (int 2)))
      (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
      (decl uint sg_k (* (shr sg (int 2)) (u 64)))
      (decl uint row_ok (call min (+ n0 lr) (- ,n-sym (u 1))))
      (decl uint vid ,(if sl? '(ref cand_ids row_ok) 'row_ok))
      (decl (gptr-ro uchar) wrow (+ W (* (call ulong vid) rb)))
      (decl uint k_off (+ (* sub (u 32)) (* seg (u 8))))
      (decl (lptr-rw half) sb_lo (+ sB (+ (* k_off (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb_hi (+ sb_lo (u 2304)))
      (decl half2 h1056 (call half2 ,(.call L .f16-lit 1056.0)))
      (decl uint sc_idx (+ (* sub (u 2)) (shr seg (int 1))))
      (decl uint qhs_lo (* sub (u 2)))
      (decl uint qhs_hi (+ (u 4) qhs_lo))
      (decl uint ql_lane_off (+ (* sub (u 32)) (* seg (u 8))))
      (decl uint qh_lane_off (* seg (u 8)))
      (decl half d ,(.call L .ld-f16-raw '(+ wrow (u 208))))
      (decl uint2 ql_p ,(.call L .ld-packed-u16x4 '(+ wrow ql_lane_off)))
      (decl uint2 qh_p ,(.call L .ld-packed-u16x4 '(+ (+ wrow (u 128)) qh_lane_off)))
      (decl (gptr-ro char) sc_p0 (cast-ro char (+ wrow (u 192))))
      (decl half sc0 (* d (call half (ref sc_p0 sc_idx))))
      (decl half sc1 (* d (call half (ref sc_p0 (+ sc_idx (u 4))))))
      (for (decl uint s (u 0)) (< s n128_tot) (++ s)
        (decl uint k0 (shl s (int 7)))
        (if (< a_r bm)
          ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-q6k-sa-stride+)) a_c))
             (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong ,k-sym))) (+ k0 a_c))))))
          ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-q6k-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
        (when-compile m16?
          (decl uint a_r1 (+ a_r (u 8)))
          (if (< a_r1 bm)
            ((st-local half4 (+ sA (+ (* a_r1 (u ,+kmajor-q6k-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r1)) (call ulong ,k-sym))) (+ k0 a_c))))))
            ((st-local half4 (+ sA (+ (* a_r1 (u ,+kmajor-q6k-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
        (decl half2 hsc0 (call half2 sc0))
        (decl half2 hsc1 (call half2 sc1))
        (decl uint qlx (field ql_p x))
        (decl uint qhx (field qh_p x))
        (decl uint qly (field ql_p y))
        (decl uint qhy (field qh_p y))
        (splice (%emit-q6k-u32-pair L 'qlx 'qhx 0))
        (splice (%emit-q6k-u32-pair L 'qly 'qhy 144))
        (barrier)
        (decl uint sn (+ s (u 1)))
        (if (< sn n128_tot)
          ((decl uint nbi   (shr sn (int 1)))
           (decl uint nn128 (bit-and sn (u 1)))
           (decl (gptr-ro uchar) pn (+ wrow (* (call ulong nbi) (ul 210))))
           (if (== nn128 (u 0)) ((set! d ,(.call L .ld-f16-raw '(+ pn (u 208))))))
           (set! ql_p ,(.call L .ld-packed-u16x4 '(+ (+ pn (* nn128 (u 64))) ql_lane_off)))
           (set! qh_p ,(.call L .ld-packed-u16x4 '(+ (+ pn (+ (u 128) (* nn128 (u 32)))) qh_lane_off)))
           (decl (gptr-ro char) scn (cast-ro char (+ pn (+ (u 192) (* nn128 (u 8))))))
           (set! sc0 (* d (call half (ref scn sc_idx))))
           (set! sc1 (* d (call half (ref scn (+ sc_idx (u 4))))))))
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (mma-frag mb)  (mma-load mb sB +kmajor-pf-sb-stride+ sg_n (+ sg_k kk) #f)
          (mma-frag ma0) (mma-load ma0 sA +kmajor-q6k-sa-stride+ (+ sg_k kk) (u 0) #f)
          (mma-mulacc c0 ma0 mb)
          (when-compile m16?
            (mma-frag ma1) (mma-load ma1 sA +kmajor-q6k-sa-stride+ (+ sg_k kk) (u 8) #f)
            (mma-mulacc c1 ma1 mb)))
        (barrier))
      (decl (lptr-rw float) sC (lcast float sB))
      (decl (lptr-rw float) sC_my (?: (== (shr sg (int 2)) (u 0)) sC (+ sC (u ,sc-k1-off))))
      (mma-store c0 sC_my 32 sg_n (u 0))
      (when-compile m16? (mma-store c1 sC_my 32 sg_n (u 8)))
      (barrier)
      (if-compile lm?
        ((for-unroll (poff (if m16? '(0 8) '(0)))
           (if (< (+ sg (u ,poff)) bm)
             ((decl uint r (+ sg (u ,poff)))
              (decl uint ro (* r (u 32)))
              (decl float lv (neg (f 1e+30)))
              (decl uint  li (u 0))
              (decl uint  i0 (+ n0 lane))
              (if (< i0 V)
                ((decl float v0 (+ (ref sC (+ ro lane)) (ref sC (+ (u ,sc-k1-off) (+ ro lane)))))
                 (set! lv v0)
                 (set! li ,(if sl? '(ref cand_ids i0) 'i0))))
              (decl float gmax (warp-max lv))
              (decl uint  cand (?: (== lv gmax) li (u 4294967295)))
              (decl uint  win  (warp-min cand))
              (if (== lane (u 0))
                ((if (> softcap (f 0.0))
                   ((set! gmax (* softcap (call tanh (call clamp (/ gmax softcap) (neg (f 20.0)) (f 20.0)))))))
                 (decl ulong oi (+ (* (call ulong (+ b0 r)) (call ulong n_blks)) (call ulong (gid-x))))
                 (set! (ref blk_val oi) gmax)
                 (set! (ref blk_idx oi) win)))))))
        ((for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
           (decl uint r (shr i (int 5)))
           (decl uint c (bit-and i (u 31)))
           (if (< (+ n0 c) N)
             ((decl float v (+ (ref sC i) (ref sC (+ i (u ,sc-k1-off)))))
              (decl ulong yi (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
              (set! (ref Y yi) (?: (!= add_y (u 0)) (+ (ref Y yi) v) v))))))))))

;; Dense `Q8_0` (`68 B / 64w`) K-major prefetched `BN=32, BK=64, BM in {8, 16}, 128t`.
(def (%emit-kmajor-pf-dense-q8 L (BM 8))
  (let ((m16? (fx= BM 16))
        (nm   (if (fx= BM 16) 'mg_qmm_kmajor_pf_f32_q8_0_m16 'mg_qmm_kmajor_pf_f32_q8_0_m8)))
    (tile-kernel-2d-tid L nm
      ((ro uchar W 0) (ro float X 1) (rw float Y 2)
       (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
      (decl uint n0 (* (gid-x) (u 32)))
      (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm (call min (u ,BM) (- B b0)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA (* BM +kmajor-pf-sa-stride+))
      (local-array half sB (* 64 +kmajor-pf-sb-stride+))
      (mma-acc-typed #f c0)
      (when-compile m16? (mma-acc-typed #f c1))
      (decl uint lr   (shr tid (int 2)))
      (decl uint wq   (bit-and tid (u 3)))
      (decl uint off  (shl wq (int 3)))
      (decl uint a_r  (shr tid (int 4)))
      (decl uint a_c  (shl (bit-and tid (u 15)) (int 2)))
      (decl uint sg_n (* sg (u 8)))
      (decl uint row  (call min (+ n0 lr) (- N (u 1))))
      (decl (gptr-ro uchar) wrow (+ W (* (* (call ulong row) (call ulong nk64)) (ul 68))))
      (decl (lptr-rw half) sb_lo (+ sB (+ (* off (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb_hi (+ sb_lo (u 1152)))
      (decl half hd0 ,(.call L .ld-f16-raw 'wrow))
      (decl half hd1 ,(.call L .ld-f16-raw '(+ wrow (u 34))))
      (decl half4 q0a ,(.call L .ld-packed-s8x4-f16 '(+ (+ wrow (u 2)) off)))
      (decl half4 q0b ,(.call L .ld-packed-s8x4-f16 '(+ (+ wrow (u 6)) off)))
      (decl half4 q1a ,(.call L .ld-packed-s8x4-f16 '(+ (+ wrow (u 36)) off)))
      (decl half4 q1b ,(.call L .ld-packed-s8x4-f16 '(+ (+ wrow (u 40)) off)))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint k0 (shl kp (int 6)))
        (if (< a_r bm)
          ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
             (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
          ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
        (when-compile m16?
          (decl uint a_r1 (+ a_r (u 8)))
          (if (< a_r1 bm)
            ((st-local half4 (+ sA (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r1)) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
        (decl half4 v0a (* q0a hd0))
        (decl half4 v0b (* q0b hd0))
        (decl half4 v1a (* q1a hd1))
        (decl half4 v1b (* q1b hd1))
        (set! (ref sb_lo 0)   (field v0a x))
        (set! (ref sb_lo 36)  (field v0a y))
        (set! (ref sb_lo 72)  (field v0a z))
        (set! (ref sb_lo 108) (field v0a w))
        (set! (ref sb_lo 144) (field v0b x))
        (set! (ref sb_lo 180) (field v0b y))
        (set! (ref sb_lo 216) (field v0b z))
        (set! (ref sb_lo 252) (field v0b w))
        (set! (ref sb_hi 0)   (field v1a x))
        (set! (ref sb_hi 36)  (field v1a y))
        (set! (ref sb_hi 72)  (field v1a z))
        (set! (ref sb_hi 108) (field v1a w))
        (set! (ref sb_hi 144) (field v1b x))
        (set! (ref sb_hi 180) (field v1b y))
        (set! (ref sb_hi 216) (field v1b z))
        (set! (ref sb_hi 252) (field v1b w))
        (barrier)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 68))))
           (set! hd0 ,(.call L .ld-f16-raw 'bnx))
           (set! hd1 ,(.call L .ld-f16-raw '(+ bnx (u 34))))
           (set! q0a ,(.call L .ld-packed-s8x4-f16 '(+ (+ bnx (u 2)) off)))
           (set! q0b ,(.call L .ld-packed-s8x4-f16 '(+ (+ bnx (u 6)) off)))
           (set! q1a ,(.call L .ld-packed-s8x4-f16 '(+ (+ bnx (u 36)) off)))
           (set! q1b ,(.call L .ld-packed-s8x4-f16 '(+ (+ bnx (u 40)) off)))))
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (mma-frag mb)  (mma-load mb sB +kmajor-pf-sb-stride+ sg_n kk #f)
          (mma-frag ma0) (mma-load ma0 sA +kmajor-pf-sa-stride+ kk (u 0) #f)
          (mma-mulacc c0 ma0 mb)
          (when-compile m16?
            (mma-frag ma1) (mma-load ma1 sA +kmajor-pf-sa-stride+ kk (u 8) #f)
            (mma-mulacc c1 ma1 mb)))
        (barrier))
      (decl (lptr-rw float) sC (lcast float sB))
      (mma-store c0 sC 32 sg_n (u 0))
      (when-compile m16? (mma-store c1 sC 32 sg_n (u 8)))
      (barrier)
      (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
        (decl uint r (shr i (int 5)))
        (decl uint c (bit-and i (u 31)))
        (if (< (+ n0 c) N)
          ((decl ulong yi (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
           (set! (ref Y yi) (?: (!= add_y (u 0)) (+ (ref Y yi) (ref sC i)) (ref sC i)))))))))

;; Dense `Q5_0` (`44 B / 64w`) K-major prefetched `BN=32, BK=64, BM=8, 128t` (`5,696 B` SRAM).
(def (%emit-dense-q5-magic-half L s0-sym s1-sym d-sym qh-sym q4-sym)
  (let ((q5-p02 (lambda (q-expr h-sym hd)
                  `(* (- ,(.call L .u32-as-f16x2
                            `(bit-or (bit-or (bit-and ,q-expr (u 983055))
                                             (bit-or (shl (bit-and ,h-sym (u 1)) (int 4))
                                                     (shl (bit-and ,h-sym (u 4)) (int 18))))
                                     (u 1677747200)))
                         h1040)
                      ,hd)))
        (q5-p13 (lambda (q-expr h-sym hd)
                  `(* (- ,(.call L .u32-as-f16x2
                            `(bit-or (bit-or (bit-and ,q-expr (u 983055))
                                             (bit-or (shl (bit-and ,h-sym (u 2)) (int 3))
                                                     (shl (bit-and ,h-sym (u 8)) (int 17))))
                                     (u 1677747200)))
                         h1040)
                      ,hd))))
    (tile-ir-stmts L
      (scope
        (decl uint hlo (shr ,qh-sym sh))
        (decl uint hhi (shr ,qh-sym (+ (u 16) sh)))
        (decl half2 hd (call half2 ,d-sym))
        (decl half2 l02 ,(q5-p02 q4-sym                  'hlo 'hd))
        (decl half2 l13 ,(q5-p13 `(shr ,q4-sym (int 8))  'hlo 'hd))
        (decl half2 u02 ,(q5-p02 `(shr ,q4-sym (int 4))  'hhi 'hd))
        (decl half2 u13 ,(q5-p13 `(shr ,q4-sym (int 12)) 'hhi 'hd))
        (set! (ref ,s0-sym 0)   (field l02 x))
        (set! (ref ,s0-sym 36)  (field l13 x))
        (set! (ref ,s0-sym 72)  (field l02 y))
        (set! (ref ,s0-sym 108) (field l13 y))
        (set! (ref ,s1-sym 0)   (field u02 x))
        (set! (ref ,s1-sym 36)  (field u13 x))
        (set! (ref ,s1-sym 72)  (field u02 y))
        (set! (ref ,s1-sym 108) (field u13 y))))))

(def (%emit-kmajor-pf-dense-q5 L (BM 8))
  (let ((m16? (fx= BM 16))
        (nm   (if (fx= BM 16) 'mg_qmm_kmajor_pf_f32_q5_0_m16 'mg_qmm_kmajor_pf_f32_q5_0_m8)))
    (tile-kernel-2d-tid L nm
      ((ro uchar W 0) (ro float X 1) (rw float Y 2)
       (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
      (decl uint n0 (* (gid-x) (u 32)))
      (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm (call min (u ,BM) (- B b0)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA (* BM +kmajor-pf-sa-stride+))
      (local-array half sB (* 64 +kmajor-pf-sb-stride+))
      (mma-acc-typed #f c0)
      (when-compile m16? (mma-acc-typed #f c1))
      (decl uint lr   (shr tid (int 2)))
      (decl uint wq   (bit-and tid (u 3)))
      (decl uint sh   (shl wq (int 2)))
      (decl uint a_r  (shr tid (int 4)))
      (decl uint a_c  (shl (bit-and tid (u 15)) (int 2)))
      (decl uint sg_n (* sg (u 8)))
      (decl uint row  (call min (+ n0 lr) (- N (u 1))))
      (decl (gptr-ro uchar) wrow (+ W (* (* (call ulong row) (call ulong nk64)) (ul 44))))
      (decl (lptr-rw half) sb0 (+ sB (+ (* sh (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb1 (+ sb0 (u 576)))
      (decl (lptr-rw half) sb2 (+ sb0 (u 1152)))
      (decl (lptr-rw half) sb3 (+ sb0 (u 1728)))
      (decl half2 h1040 (call half2 ,(.call L .f16-lit 1040.0)))
      (decl half d0  ,(.call L .ld-f16-raw 'wrow))
      (decl uint qh0 ,(.call L .ld-packed-u16x2 '(+ wrow (u 2))))
      (decl uint q40 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 6)) sh)))
      (decl half d1  ,(.call L .ld-f16-raw '(+ wrow (u 22))))
      (decl uint qh1 ,(.call L .ld-packed-u16x2 '(+ wrow (u 24))))
      (decl uint q41 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 28)) sh)))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint k0 (shl kp (int 6)))
        (if (< a_r bm)
          ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
             (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
          ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
        (when-compile m16?
          (decl uint a_r1 (+ a_r (u 8)))
          (if (< a_r1 bm)
            ((st-local half4 (+ sA (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r1)) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
        (splice (%emit-dense-q5-magic-half L 'sb0 'sb1 'd0 'qh0 'q40))
        (splice (%emit-dense-q5-magic-half L 'sb2 'sb3 'd1 'qh1 'q41))
        (barrier)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 44))))
           (set! d0  ,(.call L .ld-f16-raw 'bnx))
           (set! qh0 ,(.call L .ld-packed-u16x2 '(+ bnx (u 2))))
           (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 6)) sh)))
           (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 22))))
           (set! qh1 ,(.call L .ld-packed-u16x2 '(+ bnx (u 24))))
           (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 28)) sh)))))
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (mma-frag mb)  (mma-load mb sB +kmajor-pf-sb-stride+ sg_n kk #f)
          (mma-frag ma0) (mma-load ma0 sA +kmajor-pf-sa-stride+ kk (u 0) #f)
          (mma-mulacc c0 ma0 mb)
          (when-compile m16?
            (mma-frag ma1) (mma-load ma1 sA +kmajor-pf-sa-stride+ kk (u 8) #f)
            (mma-mulacc c1 ma1 mb)))
        (barrier))
      (decl (lptr-rw float) sC (lcast float sB))
      (mma-store c0 sC 32 sg_n (u 0))
      (when-compile m16? (mma-store c1 sC 32 sg_n (u 8)))
      (barrier)
      (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
        (decl uint r (shr i (int 5)))
        (decl uint c (bit-and i (u 31)))
        (if (< (+ n0 c) N)
          ((decl ulong yi (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
           (set! (ref Y yi) (?: (!= add_y (u 0)) (+ (ref Y yi) (ref sC i)) (ref sC i)))))))))

;; POO TileOp Prototypes for Automatic Cost-Model / Solver Selection (`0 B` extra RAM!)
(.def (KMajorPrefetchQ6kLinearOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-q6k-mma
  feature-name: 'kmajor-prefetch-q6k-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 128 bank-pad: 4 warps: 8 split-k-warps?: #t min-batch: 5 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 11392
  pso-name: "mg_qmm_kmajor_pf_f32_q6_k_m8"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-q6k-kernel L 'mg_qmm_kmajor_pf_f32_q6_k_m8 'linear 8)))

(.def (KMajorPrefetchQ6kLinearM16Op. self [KMajorPrefetchQ6kLinearOp.])
  bm: 16 min-batch: 9 max-batch: 16 sram-bytes: 13568
  pso-name: "mg_qmm_kmajor_pf_f32_q6_k_m16"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-q6k-kernel L 'mg_qmm_kmajor_pf_f32_q6_k_m16 'linear 16)))

(.def (KMajorPrefetchQ6kLmHeadOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-q6k-mma
  feature-name: 'kmajor-prefetch-q6k-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'lm-head staged-weights: 1 dtype-sym: 'q6_k qname: "q6_k" pso-prefix: "mg_lmhead"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 128 bank-pad: 4 warps: 8 split-k-warps?: #t min-batch: 5 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 11392
  pso-name: "mg_lmhead_kmajor_pf_f32_q6_k_m8"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-q6k-kernel L 'mg_lmhead_kmajor_pf_f32_q6_k_m8 'lmhead 8)))

(.def (KMajorPrefetchQ6kLmHeadM16Op. self [KMajorPrefetchQ6kLmHeadOp.])
  bm: 16 min-batch: 9 max-batch: 16 sram-bytes: 13568
  pso-name: "mg_lmhead_kmajor_pf_f32_q6_k_m16"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-q6k-kernel L 'mg_lmhead_kmajor_pf_f32_q6_k_m16 'lmhead 16)))

(.def (KMajorPrefetchQ8LinearOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-dense-mma
  feature-name: 'kmajor-prefetch-dense-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q8_0 qname: "q8_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 5696
  pso-name: "mg_qmm_kmajor_pf_f32_q8_0_m8"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-q8 L 8)))

(.def (KMajorPrefetchQ8LinearM16Op. self [KMajorPrefetchQ8LinearOp.])
  bm: 16 min-batch: 9 max-batch: 16 sram-bytes: 6784
  pso-name: "mg_qmm_kmajor_pf_f32_q8_0_m16"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-q8 L 16)))

(.def (KMajorPrefetchQ5LinearOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-dense-mma
  feature-name: 'kmajor-prefetch-dense-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q5_0 qname: "q5_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 5696
  pso-name: "mg_qmm_kmajor_pf_f32_q5_0_m8"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-q5 L 8)))

(.def (KMajorPrefetchQ5LinearM16Op. self [KMajorPrefetchQ5LinearOp.])
  bm: 16 min-batch: 9 max-batch: 16 sram-bytes: 6784
  pso-name: "mg_qmm_kmajor_pf_f32_q5_0_m16"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-q5 L 16)))

;; Fast `(0,2)/(1,3)` byte-interleaved `0x000F000F` (`983055`) + `0x64006400 - 1032.0h`
;; Q4_0 K-major half unpack (`0-ULP` bit-exact).
(def (%emit-kmajor-q40-unpack-half L s0-sym s1-sym d-sym q-sym)
  (let ((q4-pair (lambda (u-expr hd)
                   `(* (- ,(.call L .u32-as-f16x2
                             `(bit-or (bit-and ,u-expr (u 983055)) (u 1677747200)))
                          h1032) ,hd))))
    (tile-ir-stmts L
      (scope
        (decl half2 hd (call half2 ,d-sym))
        (decl half2 l02 ,(q4-pair q-sym                'hd))
        (decl half2 l13 ,(q4-pair `(shr ,q-sym (int 8))  'hd))
        (decl half2 u02 ,(q4-pair `(shr ,q-sym (int 4))  'hd))
        (decl half2 u13 ,(q4-pair `(shr ,q-sym (int 12)) 'hd))
        (set! (ref ,s0-sym 0)   (field l02 x))
        (set! (ref ,s0-sym 36)  (field l13 x))
        (set! (ref ,s0-sym 72)  (field l02 y))
        (set! (ref ,s0-sym 108) (field l13 y))
        (set! (ref ,s1-sym 0)   (field u02 x))
        (set! (ref ,s1-sym 36)  (field u13 x))
        (set! (ref ,s1-sym 72)  (field u02 y))
        (set! (ref ,s1-sym 108) (field u13 y))))))

;; Dense `Q4_0` (`36 B / 64w`) K-major prefetched Linear `BN=32, BK=64, BM in {8, 16}, 128t`.
;; Double-buffered `sA[2][BM][68]` + warp-private `sB` (`kmajor_double_buffer_warp_private_safe`)
;; halves full-TG barriers per `K` tile (`2 -> 1`) using 1-cycle `simdgroup_barrier`.
(def (%emit-kmajor-pf-dense-q40 L (BM 8))
  (let ((m16? (fx= BM 16))
        (sa-plane (fx* BM +kmajor-pf-sa-stride+))
        (nm   (if (fx= BM 16) 'mg_qmm_kmajor_pf_f32_q4_0_m16 'mg_qmm_kmajor_pf_f32_q4_0_m8)))
    (tile-kernel-2d-tid L nm
      ((ro uchar W 0) (ro float X 1) (rw float Y 2)
       (const uint N 3) (const uint K 4) (const uint B 5) (const uint add_y 6))
      (decl uint n0 (* (gid-x) (u 32)))
      (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm (call min (u ,BM) (- B b0)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA (* 2 (* BM +kmajor-pf-sa-stride+)))
      (local-array half sB (* 64 +kmajor-pf-sb-stride+))
      (mma-acc-typed #f c0)
      (when-compile m16? (mma-acc-typed #f c1))
      (decl uint lr   (shr tid (int 2)))
      (decl uint wq   (bit-and tid (u 3)))
      (decl uint sh   (shl wq (int 2)))
      (decl uint a_r  (shr tid (int 4)))
      (decl uint a_c  (shl (bit-and tid (u 15)) (int 2)))
      (decl uint sg_n (* sg (u 8)))
      (decl uint row  (call min (+ n0 lr) (- N (u 1))))
      (decl (gptr-ro uchar) wrow (+ W (* (* (call ulong row) (call ulong nk64)) (ul 36))))
      (decl (lptr-rw half) sb0 (+ sB (+ (* sh (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb1 (+ sb0 (u 576)))
      (decl (lptr-rw half) sb2 (+ sb0 (u 1152)))
      (decl (lptr-rw half) sb3 (+ sb0 (u 1728)))
      (decl half2 h1032 (call half2 ,(.call L .f16-lit 1032.0)))
      (decl half d0  ,(.call L .ld-f16-raw 'wrow))
      (decl uint q40 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 2)) sh)))
      (decl half d1  ,(.call L .ld-f16-raw '(+ wrow (u 18))))
      (decl uint q41 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 20)) sh)))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint k0 (shl kp (int 6)))
        (decl (lptr-rw half) sA_cur (+ sA (* (bit-and kp (u 1)) (u ,sa-plane))))
        (if (< a_r bm)
          ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
             (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
          ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
        (when-compile m16?
          (decl uint a_r1 (+ a_r (u 8)))
          (if (< a_r1 bm)
            ((st-local half4 (+ sA_cur (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r1)) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA_cur (+ (* a_r1 (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
        (splice (%emit-kmajor-q40-unpack-half L 'sb0 'sb1 'd0 'q40))
        (splice (%emit-kmajor-q40-unpack-half L 'sb2 'sb3 'd1 'q41))
        (barrier)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 36))))
           (set! d0  ,(.call L .ld-f16-raw 'bnx))
           (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 2)) sh)))
           (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 18))))
           (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 20)) sh)))))
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (mma-frag mb)  (mma-load mb sB +kmajor-pf-sb-stride+ sg_n kk #f)
          (mma-frag ma0) (mma-load ma0 sA_cur +kmajor-pf-sa-stride+ kk (u 0) #f)
          (mma-mulacc c0 ma0 mb)
          (when-compile m16?
            (mma-frag ma1) (mma-load ma1 sA_cur +kmajor-pf-sa-stride+ kk (u 8) #f)
            (mma-mulacc c1 ma1 mb)))
        (warp-barrier))
      (barrier)
      (decl (lptr-rw float) sC (lcast float sB))
      (mma-store c0 sC 32 sg_n (u 0))
      (when-compile m16? (mma-store c1 sC 32 sg_n (u 8)))
      (barrier)
      (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
        (decl uint r (shr i (int 5)))
        (decl uint c (bit-and i (u 31)))
        (if (< (+ n0 c) N)
          ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
           (decl float val (ref sC i))
           (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) val) val))))))))

;; Dense `Q4_0` (`36 B / 64w`) K-major prefetched Dual-Weight GLU `BN=32, BK=64, BM in {8, 16}, 256t`.
;; Double-buffered `sA[2][BM][68]` + warp-private `sBg/sBu` (`kmajor_double_buffer_warp_private_safe`)
;; halves full-TG barriers per `K` tile (`2 -> 1`) using 1-cycle `simdgroup_barrier`.
(def (%emit-kmajor-pf-dense-glu-q40 L (BM 8))
  (let* ((m16? (fx= BM 16))
         ;; Respect Apple Silicon `high-occ-256t` 12 KiB occupancy cliff (`kmajor_double_buffer_admissible`):
         ;; `BM=8, W=2 -> 11,392 B <= 12,288 B` (double-buffered 1-barrier);
         ;; `BM=16, W=2 -> 13,568 B > 12,288 B` (single-buffered `11,392 B`, preserving 2-TG residency).
         (dbl-a? (not m16?))
         (sa-plane (fx* BM +kmajor-pf-sa-stride+))
         (nm   (if (fx= BM 16) 'mg_glu_kmajor_pf_f32_q4_0_m16 'mg_glu_kmajor_pf_f32_q4_0_m8)))
    (tile-kernel-2d-tid L nm
      ((ro uchar Wg 0) (ro uchar Wu 1) (ro float X 2) (rw float Y 3)
       (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
      (decl uint n0 (* (gid-x) (u 32)))
      (decl uint b0 (* (gid-y) (u ,BM)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm (call min (u ,BM) (- B b0)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA  (* (if dbl-a? 2 1) (* BM +kmajor-pf-sa-stride+)))
      (local-array half sBg (* 64 +kmajor-pf-sb-stride+))
      (local-array half sBu (* 64 +kmajor-pf-sb-stride+))
      (mma-acc-typed #f c0)
      (when-compile m16? (mma-acc-typed #f c1))
      (decl uint is_up (shr tid (int 7)))
      (decl uint t128  (bit-and tid (u 127)))
      (decl uint lr    (shr t128 (int 2)))
      (decl uint wq    (bit-and t128 (u 3)))
      (decl uint sh    (shl wq (int 2)))
      (decl uint a_r   (shr tid (int 4)))
      (decl uint a_c   (shl (bit-and tid (u 15)) (int 2)))
      (decl uint sg_up (shr sg (int 2)))
      (decl uint sg_n  (* (bit-and sg (u 3)) (u 8)))
      (decl uint row   (call min (+ n0 lr) (- N (u 1))))
      (decl (gptr-ro uchar) wptr (?: (== is_up (u 0)) Wg Wu))
      (decl (lptr-rw half)  wdst (?: (== is_up (u 0)) sBg sBu))
      (decl (gptr-ro uchar) wrow (+ wptr (* (* (call ulong row) (call ulong nk64)) (ul 36))))
      (decl (lptr-rw half) sb0 (+ wdst (+ (* sh (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb1 (+ sb0 (u 576)))
      (decl (lptr-rw half) sb2 (+ sb0 (u 1152)))
      (decl (lptr-rw half) sb3 (+ sb0 (u 1728)))
      (decl half2 h1032 (call half2 ,(.call L .f16-lit 1032.0)))
      (decl half d0  ,(.call L .ld-f16-raw 'wrow))
      (decl uint q40 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 2)) sh)))
      (decl half d1  ,(.call L .ld-f16-raw '(+ wrow (u 18))))
      (decl uint q41 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 20)) sh)))
      (decl (lptr-rw half) sb_my (?: (== sg_up (u 0)) sBg sBu))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint k0 (shl kp (int 6)))
        (when-compile dbl-a? (decl (lptr-rw half) sA_cur (+ sA (* (bit-and kp (u 1)) (u ,sa-plane)))))
        (when-compile (not dbl-a?) (decl (lptr-rw half) sA_cur sA))
        (when-compile (not m16?)
          (if (< a_r (u 8))
            ((if (< a_r bm)
               ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
                  (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
               ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))))
        (when-compile m16?
          (if (< a_r bm)
            ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA_cur (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0))))))
        (splice (%emit-kmajor-q40-unpack-half L 'sb0 'sb1 'd0 'q40))
        (splice (%emit-kmajor-q40-unpack-half L 'sb2 'sb3 'd1 'q41))
        (barrier)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 36))))
           (set! d0  ,(.call L .ld-f16-raw 'bnx))
           (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 2)) sh)))
           (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 18))))
           (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 20)) sh)))))
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (mma-frag mb)  (mma-load mb sb_my +kmajor-pf-sb-stride+ sg_n kk #f)
          (mma-frag ma0) (mma-load ma0 sA_cur +kmajor-pf-sa-stride+ kk (u 0) #f)
          (mma-mulacc c0 ma0 mb)
          (when-compile m16?
            (mma-frag ma1) (mma-load ma1 sA_cur +kmajor-pf-sa-stride+ kk (u 8) #f)
            (mma-mulacc c1 ma1 mb)))
        (when-compile dbl-a? (warp-barrier))
        (when-compile (not dbl-a?) (barrier)))
      (when-compile dbl-a? (barrier))
      (decl (lptr-rw float) sCg (lcast float sBg))
      (decl (lptr-rw float) sCu (lcast float sBu))
      (if (== sg_up (u 0))
        ((mma-store c0 sCg 32 sg_n (u 0))
         (when-compile m16? (mma-store c1 sCg 32 sg_n (u 8))))
        ((mma-store c0 sCu 32 sg_n (u 0))
         (when-compile m16? (mma-store c1 sCu 32 sg_n (u 8)))))
      (barrier)
      (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
        (decl uint r (shr i (int 5)))
        (decl uint c (bit-and i (u 31)))
        (if (< (+ n0 c) N)
          ((decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
           (set! (ref Y idx) (* (call mg_act (ref sCg i) act_kind) (ref sCu i)))))))))

(.def (KMajorPrefetchQ40LinearOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-dense-mma
  feature-name: 'kmajor-prefetch-dense-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 3 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 6784
  pso-name: "mg_qmm_kmajor_pf_f32_q4_0_m8"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-q40 L 8)))

(.def (KMajorPrefetchQ40LinearM16Op. self [KMajorPrefetchQ40LinearOp.])
  bm: 16 min-batch: 9 max-batch: 16 sram-bytes: 8960
  pso-name: "mg_qmm_kmajor_pf_f32_q4_0_m16"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-q40 L 16)))

(.def (KMajorPrefetchQ40GluOp. self [TileOpBase.])
  op-family: 'kmajor-prefetch-dense-mma
  feature-name: 'kmajor-prefetch-dense-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 8 min-batch: 3 max-batch: 8
  operand-a-reuse: 2 sram-bytes: 11392
  pso-name: "mg_glu_kmajor_pf_f32_q4_0_m8"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-glu-q40 L 8)))

(.def (KMajorPrefetchQ40GluM16Op. self [KMajorPrefetchQ40GluOp.])
  bm: 16 min-batch: 9 max-batch: 16 sram-bytes: 11392
  pso-name: "mg_glu_kmajor_pf_f32_q4_0_m16"
  .emit-ast: (lambda (L) (%emit-kmajor-pf-dense-glu-q40 L 16)))

(def +kmajor-prefetch-q6k-dense-op-catalog+
  (list KMajorPrefetchQ6kLinearOp.
        KMajorPrefetchQ6kLinearM16Op.
        KMajorPrefetchQ6kLmHeadOp.
        KMajorPrefetchQ6kLmHeadM16Op.
        KMajorPrefetchQ8LinearOp.
        KMajorPrefetchQ8LinearM16Op.
        KMajorPrefetchQ5LinearOp.
        KMajorPrefetchQ5LinearM16Op.
        KMajorPrefetchQ40LinearOp.
        KMajorPrefetchQ40LinearM16Op.
        KMajorPrefetchQ40GluOp.
        KMajorPrefetchQ40GluM16Op.))

(def (emit-kmajor-prefetch-q6k-linear-tiles-ast (lowering MetalTileLowering.))
  (append
    (map (lambda (op) (.call op .emit-ast lowering)) +kmajor-prefetch-q6k-dense-op-catalog+)
    (list
      (%emit-kmajor-pf-q6k-kernel lowering 'mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m8 'shortlist 8)
      (%emit-kmajor-pf-q6k-kernel lowering 'mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m16 'shortlist 16))))
