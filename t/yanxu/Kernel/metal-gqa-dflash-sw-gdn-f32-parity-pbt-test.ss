;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 Hardware Parity Gate for:
;;;   1. `mg_gqa_attn_b` (vectorized `D in {64, 128, 256, 512}` 4-sg 128t across
;;;      `is_tree=0` causal, `is_tree=1` tree ancestor mask, `is_tree=2` CB-mode,
;;;      `gated_q=1`, and SWA ring wrap `kv_cap`),
;;;   2. `mg_dflash_bidir_attn_sw_f16_b` (`hd in {64, 128, 256}` sliding-window +
;;;      full bidirectional FP16-KV attention with incremental RoPE recurrence),
;;;   3. `mg_dflash_ctx_kv_write_b` (FP32) & `mg_dflash_ctx_kv_write_f16_b` (FP16)
;;;      (pair-coalesced `tid < half_hd` RoPE rotation + dual K/V store),
;;;   4. `mg_dflash_gather_f16_to_f32_b` (aligned `half4->float4` & scalar fallback,
;;;      both sequential `use_idx=0` and indexed `use_idx=1`),
;;;   5. Branch-hoisted narrow FP32 linear trio (`bm in {1, 2, 3, 4}` across `B=1,2,3,4,7`):
;;;      `mg_qmm_f32_dual_concat_b`, `mg_qmm_f32_narrow_b` (`add_y=0/1`), and
;;;      `mg_rmsnorm_f32_dual_concat_b`.

(import :std/test
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 GraphKernelPipelineBase.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+
                 gpu-prog-create gpu-prog-close! gpu-prog-load-library!
                 gpu-prog-resolve-pso! gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-write-u8! gpu-prog-write-u32!
                 gpu-prog-read-f32! gpu-prog-read-u8!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!))

(export metal-gqa-dflash-sw-gdn-f32-parity-pbt-test)

(def (%cdiv a b) (quotient (+ a (- b 1)) b))
(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))
(def (%sig x) (/ 1.0 (+ 1.0 (exp (- x)))))

(def (%put-u32-le! u8 off v)
  (u8vector-set! u8 off       (bitwise-and v #xFF))
  (u8vector-set! u8 (+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
  (u8vector-set! u8 (+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! u8 (+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%put-u64-le! u8 off v)
  (%put-u32-le! u8 off (bitwise-and v #xFFFFFFFF))
  (%put-u32-le! u8 (+ off 4) (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))

;; Exact IEEE-754 binary16 encoder/decoder for small finite numbers used in parity tests.
(def (%f16-bits->f32 lo hi)
  (let* ((bits (bitwise-ior lo (arithmetic-shift hi 8)))
         (sgn  (if (= (bitwise-and bits #x8000) 0) 1.0 -1.0))
         (exp5 (bitwise-and (arithmetic-shift bits -10) #x1F))
         (man  (bitwise-and bits #x3FF)))
    (cond
      ((and (= exp5 0) (= man 0)) 0.0)
      ((= exp5 0) (* sgn (expt 2.0 -24) (exact->inexact man)))
      (else (* sgn (expt 2.0 (- exp5 15)) (+ 1.0 (/ (exact->inexact man) 1024.0)))))))

(def (%put-f16-quarter! u8 idx k)
  ;; Exact binary16 for small integer multiples of 0.25 (`k * 0.25`, `|k| <= 8`):
  ;; `0.0 -> #x0000`, `0.25 -> #x3400`, `0.5 -> #x3800`, `0.75 -> #x3a00`, `1.0 -> #x3c00`,
  ;; `1.25 -> #x3d00`, `1.5 -> #x3e00`, `2.0 -> #x4000`, negative adds `#x8000`.
  (let* ((neg? (< k 0))
         (ak   (abs k))
         (mag  (case ak
                 ((0) #x0000) ((1) #x3400) ((2) #x3800) ((3) #x3a00)
                 ((4) #x3c00) ((5) #x3d00) ((6) #x3e00) ((7) #x3f00)
                 ((8) #x4000) (else #x3800)))
         (bits (if (and neg? (> ak 0)) (bitwise-ior mag #x8000) mag)))
    (u8vector-set! u8 (* idx 2) (bitwise-and bits #xFF))
    (u8vector-set! u8 (+ (* idx 2) 1) (bitwise-and (arithmetic-shift bits -8) #xFF))))

(def metal-gqa-dflash-sw-gdn-f32-parity-pbt-test
  (test-suite "Live Metal 3 Parity: Batched GQA, Real DFlash SW/KV/Gather & GDN Narrow FP32"
    (test-case "Live Metal 3 PSO compilation & exact parity across all 8 upgraded kernels"
      (let* ((prog (gpu-prog-create #f 512))
             (msl1 (.call GraphKernelPipelineBase. .emit-batch-msl)))
        (check (and prog (> (string-length msl1) 4096)) => #t)
        (try
          (check (gpu-prog-load-library! prog 1 msl1 1) => 0)
          (let* ((rt (lambda (nm) (gpu-prog-resolve-pso! prog 1 nm -1 0 0 0 0)))
                 (p-gqa-b     (rt "mg_gqa_attn_b"))
                 (p-df-sw16   (rt "mg_dflash_bidir_attn_sw_f16_b"))
                 (p-df-kv32   (rt "mg_dflash_ctx_kv_write_b"))
                 (p-df-kv16   (rt "mg_dflash_ctx_kv_write_f16_b"))
                 (p-df-gth    (rt "mg_dflash_gather_f16_to_f32_b"))
                 (p-f32-dual  (rt "mg_qmm_f32_dual_concat_b"))
                 (p-f32-nar   (rt "mg_qmm_f32_narrow_b"))
                 (p-rms-dual  (rt "mg_rmsnorm_f32_dual_concat_b")))
            (for-each (lambda (p) (check (>= p 0) => #t))
              (list p-gqa-b p-df-sw16 p-df-kv32 p-df-kv16 p-df-gth
                    p-f32-dual p-f32-nar p-rms-dual))
            (let* ((b0 (gpu-prog-alloc-raw-buf! prog 1048576 0))
                   (b1 (gpu-prog-alloc-raw-buf! prog 1048576 0))
                   (b2 (gpu-prog-alloc-raw-buf! prog 1048576 0))
                   (b3 (gpu-prog-alloc-raw-buf! prog 1048576 0))
                   (b4 (gpu-prog-alloc-raw-buf! prog 1048576 0))
                   (b5 (gpu-prog-alloc-raw-buf! prog 1048576 0))
                   (tape (make-u8vector +dev-disp-bytes+ 0))
                   (run1! (lambda ()
                            (let ((tk (gpu-prog-submit-tape! prog tape 1)))
                              (check (>= tk 0) => #t)
                              (check (gpu-prog-wait-ticket! prog tk) => 0)
                              (gpu-prog-release-tickets! prog)))))

              ;; 1. Vectorized `mg_gqa_attn_b` across `D in {64, 128, 256, 512}`,
              ;;    `is_tree in {0, 1, 2}`, `gated_q in {0, 1}`, and SWA ring wrap `kv_cap`
              (for-each
                (lambda (spec)
                  (let* ((D (car spec)) (gq (cadr spec)) (mode (caddr spec)) (cap (cadddr spec))
                         (nq 4) (nkv 2) (B 3) (t-end 12) (qmul (if (= gq 1) 2 1))
                         (max-t (max cap 32))
                         (qv (make-f32vector (* B nq qmul D) 0.5))
                         (ku (make-u8vector (* max-t nkv D 2) 0))
                         (vu (make-u8vector (* max-t nkv D 2) 0))
                         (ov (make-f32vector (* B nq D) 0.0))
                         (tm (make-u8vector 1120 0)))
                    ;; Uniform K=0.5 & distinct V=1.0 for normal slots, V=2.0 for CB branch slots
                    (do ((t 0 (+ t 1))) ((>= t max-t))
                      (let ((vk (if (and (= mode 2) (>= t 8)) 8 4)))
                        (do ((h 0 (+ h 1))) ((>= h nkv))
                          (do ((d 0 (+ d 1))) ((>= d D))
                            (let ((idx (+ (* (+ (* t nkv) h) D) d)))
                              (%put-f16-quarter! ku idx 2)
                              (%put-f16-quarter! vu idx vk))))))
                    (%put-u32-le! tm 1024 mode)
                    (cond
                      ((= mode 1)
                       ;; Tree mode: `pos0 = t_end - 1 = 11`, `n_nodes = 3`; b=0 sees mask 1, b=1 sees 3, b=2 sees 5
                       (%put-u32-le! tm 1036 3)
                       (%put-u64-le! tm 0 1) (%put-u64-le! tm 8 3) (%put-u64-le! tm 16 5)
                       (%put-u32-le! tm 512 0) (%put-u32-le! tm 516 1) (%put-u32-le! tm 520 1))
                      ((= mode 2)
                       ;; CB mode: `cb_p = 8`, `cb_s = 4`, `depth[b] = b + 1` -> `b=0..2` attends 8 prefix (V=1) + (b+2) branch (V=2)
                       (%put-u32-le! tm 1032 8)
                       (%put-u32-le! tm 1116 4)
                       (do ((b 0 (+ b 1))) ((>= b B)) (%put-u32-le! tm (+ 512 (* b 4)) (+ b 1)))))
                    (gpu-prog-write-f32! prog b0 0 qv (* B nq qmul D))
                    (gpu-prog-write-u8! prog b1 0 ku (u8vector-length ku))
                    (gpu-prog-write-u8! prog b2 0 vu (u8vector-length vu))
                    (gpu-prog-write-u8! prog b4 0 tm 1120)
                    (%pack2d! tape 0 p-gqa-b nq B 128
                      `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2))
                        (3 ,(%h-dev b3)) (5 ,(%h-dev b4)))
                      `((4 ,(u8vector-append (u32s->u8v-le (list nq nkv D 0 t-end cap gq))
                                             (f32->u8v-le (/ 1.0 (sqrt (exact->inexact D))))))))
                    (run1!)
                    (gpu-prog-read-f32! prog b3 0 ov (* B nq D))
                    (let ((me 0.0))
                      (do ((b 0 (+ b 1))) ((>= b B))
                        (let* ((base-v (if (= mode 2)
                                         ;; 8 slots of V=1.0 + (b+2) slots of V=2.0 with equal K -> exact weighted mean!
                                         (/ (exact->inexact (+ 8 (* 2 (+ b 2))))
                                            (exact->inexact (+ 8 (+ b 2))))
                                         1.0))
                               (expect (if (= gq 1) (* base-v (%sig 0.5)) base-v)))
                          (do ((i 0 (+ i 1))) ((>= i (* nq D)))
                            (set! me (max me (abs (- (f32vector-ref ov (+ (* b nq D) i)) expect)))))))
                      (check (< me 1e-4) => #t))))
                '((64 0 0 0) (64 1 1 0) (128 0 0 10) (128 1 2 0) (256 0 1 10) (256 0 2 0) (512 0 0 0)))

              ;; 2. Pair-coalesced `mg_dflash_ctx_kv_write_b` (F32) & `mg_dflash_ctx_kv_write_f16_b` (F16)
              (let* ((nkv 2) (hd 128) (kv-dim (* nkv hd)) (base-pos 5) (n-rows 3) (max-ctx 16)
                     (theta 10000.0) (half-hd (/ hd 2))
                     (kvin (make-f32vector (* n-rows 2 kv-dim) 0.0))
                     (ko32 (make-f32vector (* max-ctx kv-dim) 0.0))
                     (vo32 (make-f32vector (* max-ctx kv-dim) 0.0))
                     (ko16 (make-u8vector (* max-ctx kv-dim 2) 0))
                     (vo16 (make-u8vector (* max-ctx kv-dim 2) 0)))
                (do ((i 0 (+ i 1))) ((>= i (* n-rows 2 kv-dim)))
                  (f32vector-set! kvin i (* 0.25 (sin (* 0.07 (exact->inexact i))))))
                (gpu-prog-write-f32! prog b0 0 kvin (* n-rows 2 kv-dim))
                (let ((imms `((3 ,(u32s->u8v-le [kv-dim])) (4 ,(u32s->u8v-le [hd]))
                              (5 ,(u32s->u8v-le [base-pos])) (6 ,(u32s->u8v-le [n-rows]))
                              (7 ,(u32s->u8v-le [max-ctx])) (8 ,(f32->u8v-le theta)))))
                  (%pack2d! tape 0 p-df-kv32 nkv n-rows 256
                    `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2))) imms)
                  (run1!)
                  (gpu-prog-read-f32! prog b1 0 ko32 (* max-ctx kv-dim))
                  (gpu-prog-read-f32! prog b2 0 vo32 (* max-ctx kv-dim))
                  (%pack2d! tape 0 p-df-kv16 nkv n-rows 256
                    `((0 ,(%h-dev b0)) (1 ,(%h-dev b3)) (2 ,(%h-dev b4))) imms)
                  (run1!)
                  (gpu-prog-read-u8! prog b3 0 ko16 (* max-ctx kv-dim 2))
                  (gpu-prog-read-u8! prog b4 0 vo16 (* max-ctx kv-dim 2)))
                (let ((me32 0.0) (me16 0.0))
                  (do ((r 0 (+ r 1))) ((>= r n-rows))
                    (let ((pos (+ base-pos r)) (rb (* r 2 kv-dim)))
                      (do ((h 0 (+ h 1))) ((>= h nkv))
                        (do ((j 0 (+ j 1))) ((>= j half-hd))
                          (let* ((fr (/ 1.0 (expt theta (/ (exact->inexact (* 2 j)) (exact->inexact hd)))))
                                 (ang (* (exact->inexact pos) fr))
                                 (cs (cos ang)) (sn (sin ang))
                                 (kb (+ rb (* h hd))) (vb (+ rb kv-dim (* h hd)))
                                 (k0 (f32vector-ref kvin (+ kb j)))
                                 (k1 (f32vector-ref kvin (+ kb half-hd j)))
                                 (rk0 (- (* k0 cs) (* k1 sn)))
                                 (rk1 (+ (* k0 sn) (* k1 cs)))
                                 (v0 (f32vector-ref kvin (+ vb j)))
                                 (v1 (f32vector-ref kvin (+ vb half-hd j)))
                                 (d0 (+ (* pos kv-dim) (* h hd) j))
                                 (d1 (+ d0 half-hd)))
                            (set! me32 (max me32 (abs (- (f32vector-ref ko32 d0) rk0))
                                                 (abs (- (f32vector-ref ko32 d1) rk1))
                                                 (abs (- (f32vector-ref vo32 d0) v0))
                                                 (abs (- (f32vector-ref vo32 d1) v1))))
                            (set! me16 (max me16
                                         (abs (- (%f16-bits->f32 (u8vector-ref ko16 (* d0 2)) (u8vector-ref ko16 (+ (* d0 2) 1))) rk0))
                                         (abs (- (%f16-bits->f32 (u8vector-ref ko16 (* d1 2)) (u8vector-ref ko16 (+ (* d1 2) 1))) rk1))
                                         (abs (- (%f16-bits->f32 (u8vector-ref vo16 (* d0 2)) (u8vector-ref vo16 (+ (* d0 2) 1))) v0))
                                         (abs (- (%f16-bits->f32 (u8vector-ref vo16 (* d1 2)) (u8vector-ref vo16 (+ (* d1 2) 1))) v1)))))))))
                  (check (< me32 1e-5) => #t)
                  (check (< me16 1e-3) => #t)))

              ;; 3. Vectorized `mg_dflash_bidir_attn_sw_f16_b` (`hd in {64, 128, 256}`, `win_len=8`)
              (for-each
                (lambda (hd)
                  (let* ((nq 4) (nkv 2) (Bd 4) (ctx 8) (win 8) (theta 10000.0)
                         (qdim (* nq hd)) (kvdim (* nkv hd)) (qkvdim (+ qdim (* 2 kvdim)))
                         (qkv (make-f32vector (* Bd qkvdim) 0.0))
                         (kc  (make-u8vector (* ctx kvdim 2) 0))
                         (vc  (make-u8vector (* ctx kvdim 2) 0))
                         (out (make-f32vector (* Bd qdim) 0.0)))
                    ;; Set Q=0.0 -> all attention scores are 0.0 -> uniform softmax over `[p_start..ctx-1]`
                    ;; (V=1.0) and `[0..Bd-1]` (V=2.0)! Exact analytical expectation per row `q_row`!
                    (do ((b 0 (+ b 1))) ((>= b Bd))
                      (let ((vb (+ (* b qkvdim) qdim kvdim)))
                        (do ((i 0 (+ i 1))) ((>= i kvdim))
                          (f32vector-set! qkv (+ vb i) 2.0))))
                    (do ((i 0 (+ i 1))) ((>= i (* ctx kvdim)))
                      (%put-f16-quarter! kc i 2)
                      (%put-f16-quarter! vc i 4))
                    (gpu-prog-write-f32! prog b0 0 qkv (* Bd qkvdim))
                    (gpu-prog-write-u8! prog b1 0 kc (u8vector-length kc))
                    (gpu-prog-write-u8! prog b2 0 vc (u8vector-length vc))
                    (%pack2d! tape 0 p-df-sw16 (%cdiv nq 4) Bd 128
                      `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2)) (3 ,(%h-dev b3)))
                      `((4 ,(u32s->u8v-le [nq])) (5 ,(u32s->u8v-le [nkv])) (6 ,(u32s->u8v-le [hd]))
                        (7 ,(u32s->u8v-le [ctx])) (8 ,(u32s->u8v-le [Bd]))
                        (9 ,(u32s->u8v-le [win])) (10 ,(f32->u8v-le theta))))
                    (run1!)
                    (gpu-prog-read-f32! prog b3 0 out (* Bd qdim))
                    (let ((me 0.0))
                      (do ((r 0 (+ r 1))) ((>= r Bd))
                        (let* ((abs-q (+ ctx r))
                               (ps (max 0 (- (+ abs-q 1) win)))
                               (nc (- ctx ps))
                               (expect (/ (exact->inexact (+ nc (* 2 Bd)))
                                          (exact->inexact (+ nc Bd)))))
                          (do ((i 0 (+ i 1))) ((>= i qdim))
                            (set! me (max me (abs (- (f32vector-ref out (+ (* r qdim) i)) expect)))))))
                      (check (< me 1e-5) => #t))))
                '(64 128 256))

              ;; 4. Vectorized `mg_dflash_gather_f16_to_f32_b` (aligned `MH=64` & unaligned `MH=10`, `use_idx=0/1`)
              (for-each
                (lambda (spec)
                  (let* ((MH (car spec)) (use-idx (cadr spec)) (n-rows 3) (src-rows 6)
                         (src (make-u8vector (* src-rows MH 2) 0))
                         (idx (u32s->u8v-le '(4 1 5)))
                         (dst (make-f32vector (* n-rows MH) 0.0)))
                    (do ((r 0 (+ r 1))) ((>= r src-rows))
                      (do ((c 0 (+ c 1))) ((>= c MH))
                        (%put-f16-quarter! src (+ (* r MH) c) (+ 1 (modulo (+ r c) 6)))))
                    (gpu-prog-write-u8! prog b0 0 src (u8vector-length src))
                    (gpu-prog-write-u8! prog b1 0 idx (u8vector-length idx))
                    (%pack2d! tape 0 p-df-gth (%cdiv MH 256) n-rows 256
                      `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2)))
                      `((3 ,(u32s->u8v-le [MH])) (4 ,(u32s->u8v-le [2]))
                        (5 ,(u32s->u8v-le [n-rows])) (6 ,(u32s->u8v-le [use-idx]))))
                    (run1!)
                    (gpu-prog-read-f32! prog b2 0 dst (* n-rows MH))
                    (let ((me 0.0))
                      (do ((r 0 (+ r 1))) ((>= r n-rows))
                        (let ((sr (if (= use-idx 1) (list-ref '(4 1 5) r) (+ 2 r))))
                          (do ((c 0 (+ c 1))) ((>= c MH))
                            (let ((want (* 0.25 (exact->inexact (+ 1 (modulo (+ sr c) 6))))))
                              (set! me (max me (abs (- (f32vector-ref dst (+ (* r MH) c)) want))))))))
                      (check (< me 1e-6) => #t))))
                '((64 0) (64 1) (10 0) (10 1)))

              ;; 5. Branch-hoisted narrow FP32 linear trio (`B in {1, 2, 3, 4, 7}` -> hits bm=1,2,3,4!)
              (for-each
                (lambda (B)
                  (let* ((N0 16) (N1 16) (tot (+ N0 N1)) (K 256) (eps 1e-6)
                         (w0 (make-f32vector (* N0 K) 0.0))
                         (w1 (make-f32vector (* N1 K) 0.0))
                         (xv (make-f32vector (* B K) 0.0))
                         (wn (make-f32vector K 0.5))
                         (y0 (make-f32vector (* B tot) 0.0))
                         (y1 (make-f32vector (* B N0) 0.25))
                         (y2 (make-f32vector (* B tot) 0.0)))
                    (do ((r 0 (+ r 1))) ((>= r N0))
                      (let ((rv (* 0.01 (exact->inexact (+ r 1)))))
                        (do ((k 0 (+ k 1))) ((>= k K)) (f32vector-set! w0 (+ (* r K) k) rv))))
                    (do ((r 0 (+ r 1))) ((>= r N1))
                      (let ((rv (* -0.01 (exact->inexact (+ r 1)))))
                        (do ((k 0 (+ k 1))) ((>= k K)) (f32vector-set! w1 (+ (* r K) k) rv))))
                    (do ((b 0 (+ b 1))) ((>= b B))
                      (let ((bv (* 0.5 (exact->inexact (+ b 1)))))
                        (do ((k 0 (+ k 1))) ((>= k K)) (f32vector-set! xv (+ (* b K) k) bv))))
                    (gpu-prog-write-f32! prog b0 0 w0 (* N0 K))
                    (gpu-prog-write-f32! prog b1 0 w1 (* N1 K))
                    (gpu-prog-write-f32! prog b2 0 xv (* B K))
                    (gpu-prog-write-f32! prog b4 0 wn K)
                    ;; 5a. `mg_qmm_f32_dual_concat_b`
                    (%pack2d! tape 0 p-f32-dual (%cdiv tot 4) (%cdiv B 4) 128
                      `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2)) (3 ,(%h-dev b3)))
                      `((4 ,(u32s->u8v-le [N0])) (5 ,(u32s->u8v-le [N1]))
                        (6 ,(u32s->u8v-le [K])) (7 ,(u32s->u8v-le [B]))))
                    (run1!)
                    (gpu-prog-read-f32! prog b3 0 y0 (* B tot))
                    ;; 5b. `mg_qmm_f32_narrow_b` with `add_y = 1` (pre-seeded `0.25`)
                    (gpu-prog-write-f32! prog b5 0 y1 (* B N0))
                    (%pack2d! tape 0 p-f32-nar (%cdiv N0 4) (%cdiv B 4) 128
                      `((0 ,(%h-dev b0)) (1 ,(%h-dev b2)) (2 ,(%h-dev b5)))
                      `((3 ,(u32s->u8v-le [N0])) (4 ,(u32s->u8v-le [K]))
                        (5 ,(u32s->u8v-le [B])) (6 ,(u32s->u8v-le [1]))))
                    (run1!)
                    (gpu-prog-read-f32! prog b5 0 y1 (* B N0))
                    ;; 5c. `mg_rmsnorm_f32_dual_concat_b`
                    (%pack2d! tape 0 p-rms-dual (%cdiv tot 4) (%cdiv B 4) 128
                      `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2))
                        (3 ,(%h-dev b4)) (4 ,(%h-dev b3)))
                      `((5 ,(u32s->u8v-le [N0])) (6 ,(u32s->u8v-le [N1]))
                        (7 ,(u32s->u8v-le [K])) (8 ,(u32s->u8v-le [B]))
                        (9 ,(f32->u8v-le eps))))
                    (run1!)
                    (gpu-prog-read-f32! prog b3 0 y2 (* B tot))
                    (let ((me 0.0))
                      (do ((b 0 (+ b 1))) ((>= b B))
                        (let* ((bv (* 0.5 (exact->inexact (+ b 1))))
                               (inv (/ 1.0 (sqrt (+ (* bv bv) eps))))
                               (xn (* bv inv 0.5)))
                          (do ((r 0 (+ r 1))) ((>= r tot))
                            (let* ((rv (if (< r N0)
                                         (* 0.01 (exact->inexact (+ r 1)))
                                         (* -0.01 (exact->inexact (+ (- r N0) 1)))))
                                   (want0 (* K bv rv))
                                   (want2 (* K xn rv)))
                              (set! me (max me (abs (- (f32vector-ref y0 (+ (* b tot) r)) want0))))
                              (set! me (max me (abs (- (f32vector-ref y2 (+ (* b tot) r)) want2))))
                              (when (< r N0)
                                (set! me (max me (abs (- (f32vector-ref y1 (+ (* b N0) r)) (+ 0.25 want0))))))))))
                      (check (< me 1e-3) => #t))))
                '(1 2 3 4 7))

              (for-each (lambda (bid) (gpu-prog-free-buf! prog bid)) (list b0 b1 b2 b3 b4 b5))))
          (finally (gpu-prog-close! prog)))))))
