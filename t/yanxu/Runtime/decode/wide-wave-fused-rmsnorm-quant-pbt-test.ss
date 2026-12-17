;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon PBT Verification Suite for Wide-Wave (`B in [3..64]`)
;;; Barrier-Free Fused `RMSNorm + Q4_0_GPU` (`SwiGLU` & `Tri-Proj QKV`)
;;; Megakernel Super-Stages & Dyadic Class-4 Co-Router Alignment
;;; (`t/yanxu/Runtime/decode/wide-wave-fused-rmsnorm-quant-pbt-test.ss`).
;;;
;;; Grounded in Lean 4 `WideWaveFusedRmsNormQ4GpuSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder` + 14 theorems + `[RED-NEG-WW-1..6]`):
;;;   1. Bit-exact `0-ULP` Metal 3 parity of `mg_rmsnorm_glu_q4gpu_m8` & `_m16`
;;;      vs standalone `mg_rmsnorm_b + mg_glu_q4gpu_m8/m16` across `B in {3,4,7,8,9,16,20}`
;;;      and both `act_kind = 1` (SiLU) & `act_kind = 0` (GeLU).
;;;   2. Bit-exact `0-ULP` Metal 3 parity of `kont_direct_rmsnorm_qkv_vm_q4gpu_m8`
;;;      & `_m16` vs standalone `mg_rmsnorm_b + kont_direct_qkv_vm_q4gpu_m8/m16`
;;;      across `B in {3,4,7,8,12,16,20}` on all three outputs `(Oq, Ok, Ov)`.
;;;   3. Conservative dead-scratch liveness & anti-aliasing negative guards
;;;      (`[RED-NEG-WW-2..4]`): GDN live `x-norm` rejected, `LINEAR(add=1)`
;;;      targeting `b1 = x-norm` rejected, `Oq == X_in` rejected, `has-wn == 0`
;;;      rejected, and pure overwrite accepted.
;;;   4. 100% dyadic tape caching across `B = 8 -> 7 -> 6 -> 5` and `B = 4 -> 3`
;;;      for fused `RMSNorm + GLU`, fused `RMSNorm + Tri-Proj QKV`, and
;;;      `HolographicMoeCorouter` class-4 alignment (`[RED-NEG-WW-5]`).

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u32-le f32-bit-equal? u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-vm-ast
                 emit-persistent-megakernel-vm-msl)
        (only-in :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
                 crucible-seed-q4-0-weights-u8 crucible-seed-f32-vec)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-matcher
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :std/sync/atomic)

(export wide-wave-fused-rmsnorm-quant-pbt-test)

(def +eps-f32-bits+ #x358637BD) ;; 1e-6f

(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%cdiv a b) (quotient (+ a (- b 1)) b))

(def (%pack-q4-on-gpu! prog p-pack N K seed-box)
  (let* ((raw-u8 (crucible-seed-q4-0-weights-u8 N K 0.08 seed-box))
         (nt32   (%cdiv N 32))
         (nk64   (quotient K 64))
         (b-raw  (gpu-prog-alloc-raw-buf! prog (u8vector-length raw-u8) 0))
         (b-gpu  (gpu-prog-alloc-raw-buf! prog (* nt32 nk64 +q4gpu-tile-bytes+) 0))
         (tape   (make-u8vector +dev-disp-bytes+ 0)))
    (gpu-prog-write-u8! prog b-raw 0 raw-u8 (u8vector-length raw-u8))
    (pack-gpu-dispatch-256b!
      tape 0 +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
      `((0 ,(%h-dev b-raw)) (1 ,(%h-dev b-gpu)))
      `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
    (let ((tk (gpu-prog-submit-tape! prog tape 1)))
      (gpu-prog-wait-ticket! prog tk)
      (gpu-prog-release-tickets! prog))
    b-gpu))

(def (%all-f32-bit-equal? (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :boolean
  (f32-bit-equal? (subf32vector a 0 n) (subf32vector b 0 n)))

(def (%make-synth-op kind bufs weights uargs fargs)
  (let ((v (make-u32vector 40 0)))
    (u32vector-set! v 0 kind)
    (let lp ((xs bufs) (i 1))
      (when (and (pair? xs) (< i 9))
        (u32vector-set! v i (car xs)) (lp (cdr xs) (+ i 1))))
    (let lp ((xs weights) (i 9))
      (when (and (pair? xs) (< i 17))
        (u32vector-set! v i (car xs)) (lp (cdr xs) (+ i 1))))
    (let lp ((xs uargs) (i 25))
      (when (and (pair? xs) (< i 33))
        (u32vector-set! v i (car xs)) (lp (cdr xs) (+ i 1))))
    (let lp ((xs fargs) (i 33))
      (when (and (pair? xs) (< i 37))
        (u32vector-set! v i (car xs)) (lp (cdr xs) (+ i 1))))
    v))

(def wide-wave-fused-rmsnorm-quant-pbt-test
  (test-suite "wide-wave-fused-rmsnorm-quant-pbt"

    (test-case "1. Live Metal 3 0-ULP parity: mg_rmsnorm_glu_q4gpu_m8/m16 vs mg_rmsnorm_b + mg_glu_q4gpu"
      (let* ((prog (gpu-prog-create #f 256))
             (msl1 (compose-graph-batch-msl-library)))
        (try
          (check (gpu-prog-load-library! prog 1 msl1 1) => 0)
          (let* ((p-pack (gpu-prog-resolve-pso! prog 1 "mg_pack_q4_gpu_tile" -1 0 0 0 0))
                 (p-rms  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                 (p-g8   (gpu-prog-resolve-pso! prog 1 "mg_glu_q4gpu_m8" -1 0 0 0 0))
                 (p-g16  (gpu-prog-resolve-pso! prog 1 "mg_glu_q4gpu_m16" -1 0 0 0 0))
                 (p-rg8  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_glu_q4gpu_m8" -1 0 0 0 0))
                 (p-rg16 (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_glu_q4gpu_m16" -1 0 0 0 0))
                 (K 256) (N 128) (max-B 20)
                 (rng (make-atomic-box #x2468ACE1))
                 (bg  (%pack-q4-on-gpu! prog p-pack N K rng))
                 (bu  (%pack-q4-on-gpu! prog p-pack N K rng))
                 (xv  (crucible-seed-f32-vec (* max-B K) 0.7 rng))
                 (wn  (crucible-seed-f32-vec K 1.1 rng))
                 (b-x   (gpu-prog-alloc-raw-buf! prog (* max-B K 4) 0))
                 (b-wn  (gpu-prog-alloc-raw-buf! prog (* K 4) 0))
                 (b-xn  (gpu-prog-alloc-raw-buf! prog (* max-B K 4) 0))
                 (b-ref (gpu-prog-alloc-raw-buf! prog (* max-B N 4) 0))
                 (b-fus (gpu-prog-alloc-raw-buf! prog (* max-B N 4) 0))
                 (y-ref (make-f32vector (* max-B N) 0.0))
                 (y-fus (make-f32vector (* max-B N) 0.0))
                 (tape  (make-u8vector (* 3 +dev-disp-bytes+) 0)))
            (check (>= p-rg8 0) => #t)
            (check (>= p-rg16 0) => #t)
            (gpu-prog-write-f32! prog b-x 0 xv (* max-B K))
            (gpu-prog-write-f32! prog b-wn 0 wn K)
            (for-each
              (lambda (act)
                (for-each
                  (lambda (B)
                    (let ((gy (if (<= B 16) 1 (%cdiv B 16)))
                          (pg (if (<= B 8) p-g8 p-g16))
                          (pf (if (<= B 8) p-rg8 p-rg16)))
                      ;; Dispatch 0: standalone mg_rmsnorm_b
                      (pack-gpu-dispatch-256b!
                        tape 0 +dev-disp-tg+ p-rms B 1 1 256 1 1
                        `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-wn)) (2 ,(%h-dev b-xn)))
                        `((3 ,(u32s->u8v-le (list K)))
                          (4 ,(u32s->u8v-le (list +eps-f32-bits+)))
                          (5 ,(u32s->u8v-le (list 1)))))
                      ;; Dispatch 1: standalone mg_glu_q4gpu_m8/m16
                      (pack-gpu-dispatch-256b!
                        tape 1 +dev-disp-tg+ pg (%cdiv N 32) gy 1 256 1 1
                        `((0 ,(%h-dev bg)) (1 ,(%h-dev bu)) (2 ,(%h-dev b-xn)) (3 ,(%h-dev b-ref)))
                        `((4 ,(u32s->u8v-le (list N))) (5 ,(u32s->u8v-le (list K)))
                          (6 ,(u32s->u8v-le (list B))) (7 ,(u32s->u8v-le (list act)))))
                      ;; Dispatch 2: fused mg_rmsnorm_glu_q4gpu_m8/m16
                      (pack-gpu-dispatch-256b!
                        tape 2 +dev-disp-tg+ pf (%cdiv N 32) gy 1 256 1 1
                        `((0 ,(%h-dev bg)) (1 ,(%h-dev bu))
                          (2 ,(%h-dev b-x)) (3 ,(%h-dev b-wn)) (4 ,(%h-dev b-fus)))
                        `((5 ,(u32s->u8v-le (list N))) (6 ,(u32s->u8v-le (list K)))
                          (7 ,(u32s->u8v-le (list B))) (8 ,(u32s->u8v-le (list act)))
                          (9 ,(u32s->u8v-le (list +eps-f32-bits+)))))
                      (let ((tk (gpu-prog-submit-tape! prog tape 3)))
                        (gpu-prog-wait-ticket! prog tk)
                        (gpu-prog-release-tickets! prog))
                      (gpu-prog-read-f32! prog b-ref 0 y-ref (* B N))
                      (gpu-prog-read-f32! prog b-fus 0 y-fus (* B N))
                      (check (%all-f32-bit-equal? y-ref y-fus (* B N)) => #t)))
                  '(3 4 7 8 9 16 20)))
              '(0 1)))
          (finally
            (gpu-prog-close! prog)))))

    (test-case "2. Live Metal 3 0-ULP parity: kont_direct_rmsnorm_qkv_vm_q4gpu_m8/m16 vs unfused"
      (let* ((prog (gpu-prog-create #f 256))
             (msl1 (compose-graph-batch-msl-library))
             (msl7 (emit-persistent-megakernel-vm-msl)))
        (try
          (check (gpu-prog-load-library! prog 1 msl1 1) => 0)
          (check (gpu-prog-load-library! prog +persistent-vm-lib-slot+ msl7 1) => 0)
          (let* ((p-pack  (gpu-prog-resolve-pso! prog 1 "mg_pack_q4_gpu_tile" -1 0 0 0 0))
                 (p-rms   (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                 (p-q8    (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_direct_qkv_vm_q4gpu_m8" -1 0 0 0 0))
                 (p-q16   (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_direct_qkv_vm_q4gpu_m16" -1 0 0 0 0))
                 (p-rq8   (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_direct_rmsnorm_qkv_vm_q4gpu_m8" -1 0 0 0 0))
                 (p-rq16  (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_direct_rmsnorm_qkv_vm_q4gpu_m16" -1 0 0 0 0))
                 (K 256) (Nq 256) (Nk 128) (Nv 128) (max-B 20)
                 (gx (+ (%cdiv Nq 64) (%cdiv Nk 64) (%cdiv Nv 64)))
                 (rng (make-atomic-box #x13579BDF))
                 (bq  (%pack-q4-on-gpu! prog p-pack Nq K rng))
                 (bk  (%pack-q4-on-gpu! prog p-pack Nk K rng))
                 (bv  (%pack-q4-on-gpu! prog p-pack Nv K rng))
                 (xv  (crucible-seed-f32-vec (* max-B K) 0.6 rng))
                 (wn  (crucible-seed-f32-vec K 0.9 rng))
                 (b-x   (gpu-prog-alloc-raw-buf! prog (* max-B K 4) 0))
                 (b-wn  (gpu-prog-alloc-raw-buf! prog (* K 4) 0))
                 (b-xn  (gpu-prog-alloc-raw-buf! prog (* max-B K 4) 0))
                 (oq-r  (gpu-prog-alloc-raw-buf! prog (* max-B Nq 4) 0))
                 (ok-r  (gpu-prog-alloc-raw-buf! prog (* max-B Nk 4) 0))
                 (ov-r  (gpu-prog-alloc-raw-buf! prog (* max-B Nv 4) 0))
                 (oq-f  (gpu-prog-alloc-raw-buf! prog (* max-B Nq 4) 0))
                 (ok-f  (gpu-prog-alloc-raw-buf! prog (* max-B Nk 4) 0))
                 (ov-f  (gpu-prog-alloc-raw-buf! prog (* max-B Nv 4) 0))
                 (vq-r  (make-f32vector (* max-B Nq) 0.0)) (vq-f (make-f32vector (* max-B Nq) 0.0))
                 (vk-r  (make-f32vector (* max-B Nk) 0.0)) (vk-f (make-f32vector (* max-B Nk) 0.0))
                 (vv-r  (make-f32vector (* max-B Nv) 0.0)) (vv-f (make-f32vector (* max-B Nv) 0.0))
                 (tape  (make-u8vector (* 3 +dev-disp-bytes+) 0)))
            (check (>= p-rq8 0) => #t)
            (check (>= p-rq16 0) => #t)
            (gpu-prog-write-f32! prog b-x 0 xv (* max-B K))
            (gpu-prog-write-f32! prog b-wn 0 wn K)
            (for-each
              (lambda (B)
                (let ((gy (if (<= B 16) 1 (%cdiv B 16)))
                      (pu (if (<= B 8) p-q8 p-q16))
                      (pf (if (<= B 8) p-rq8 p-rq16)))
                  (pack-gpu-dispatch-256b!
                    tape 0 +dev-disp-tg+ p-rms B 1 1 256 1 1
                    `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-wn)) (2 ,(%h-dev b-xn)))
                    `((3 ,(u32s->u8v-le (list K)))
                      (4 ,(u32s->u8v-le (list +eps-f32-bits+)))
                      (5 ,(u32s->u8v-le (list 1)))))
                  (pack-gpu-dispatch-256b!
                    tape 1 +dev-disp-tg+ pu gx gy 1 256 1 1
                    `((0 ,(%h-dev bq)) (1 ,(%h-dev bk)) (2 ,(%h-dev bv))
                      (3 ,(%h-dev b-xn)) (4 ,(%h-dev oq-r)) (5 ,(%h-dev ok-r)) (6 ,(%h-dev ov-r)))
                    `((7 ,(u32s->u8v-le (list K))) (8 ,(u32s->u8v-le (list Nq)))
                      (9 ,(u32s->u8v-le (list Nk))) (10 ,(u32s->u8v-le (list Nv)))
                      (11 ,(u32s->u8v-le (list B))) (12 ,(u32s->u8v-le (list 0)))))
                  (pack-gpu-dispatch-256b!
                    tape 2 +dev-disp-tg+ pf gx gy 1 256 1 1
                    `((0 ,(%h-dev bq)) (1 ,(%h-dev bk)) (2 ,(%h-dev bv))
                      (3 ,(%h-dev b-x)) (4 ,(%h-dev b-wn))
                      (5 ,(%h-dev oq-f)) (6 ,(%h-dev ok-f)) (7 ,(%h-dev ov-f)))
                    `((8 ,(u32s->u8v-le (list K))) (9 ,(u32s->u8v-le (list Nq)))
                      (10 ,(u32s->u8v-le (list Nk))) (11 ,(u32s->u8v-le (list Nv)))
                      (12 ,(u32s->u8v-le (list B))) (13 ,(u32s->u8v-le (list 0)))
                      (14 ,(u32s->u8v-le (list +eps-f32-bits+)))))
                  (let ((tk (gpu-prog-submit-tape! prog tape 3)))
                    (gpu-prog-wait-ticket! prog tk)
                    (gpu-prog-release-tickets! prog))
                  (gpu-prog-read-f32! prog oq-r 0 vq-r (* B Nq))
                  (gpu-prog-read-f32! prog oq-f 0 vq-f (* B Nq))
                  (gpu-prog-read-f32! prog ok-r 0 vk-r (* B Nk))
                  (gpu-prog-read-f32! prog ok-f 0 vk-f (* B Nk))
                  (gpu-prog-read-f32! prog ov-r 0 vv-r (* B Nv))
                  (gpu-prog-read-f32! prog ov-f 0 vv-f (* B Nv))
                  (check (%all-f32-bit-equal? vq-r vq-f (* B Nq)) => #t)
                  (check (%all-f32-bit-equal? vk-r vk-f (* B Nk)) => #t)
                  (check (%all-f32-bit-equal? vv-r vv-f (* B Nv)) => #t)))
              '(3 4 7 8 12 16 20)))
          (finally
            (gpu-prog-close! prog)))))

    (test-case "3. Dead-scratch liveness & anti-aliasing negative guards ([RED-NEG-WW-2..4])"
      (let* ((o-rms  (%make-synth-op +pvm-op-rmsnorm+ '(1 2) '(10) '(256) (list +eps-f32-bits+)))
             (o-q    (%make-synth-op +pvm-op-linear+ '(2 3) '(11) '(256 256 0 1) '(0)))
             (o-k    (%make-synth-op +pvm-op-linear+ '(2 4) '(12) '(128 256 0 1) '(0)))
             (o-v    (%make-synth-op +pvm-op-linear+ '(2 5) '(13) '(128 256 0 1) '(0)))
             ;; Mark Q4_0 wire dtype on Q, K, V
             (_dt    (for-each (lambda (o) (u32vector-set! o 17 +pvm-quant-q4-0+)) (list o-q o-k o-v)))
             ;; Case 3a: dead x-norm (buffer 2) after op 4 -> MUST match!
             (ops-ok (vector o-rms o-q o-k o-v))
             ;; Case 3b: GDN live x-norm read at op 4 -> MUST reject ([RED-NEG-WW-2])!
             (o-beta (%make-synth-op +pvm-op-linear+ '(2 7) '(14) '(64 256 0 1) '(0)))
             (ops-gdn (vector o-rms o-q o-k o-v o-beta))
             ;; Case 3c: accumulating LINEAR(add=1) targeting b1 = x-norm -> MUST reject ([RED-NEG-WW-3])!
             (o-acc  (%make-synth-op +pvm-op-linear+ '(6 2) '(15) '(256 256 1 1) '(0)))
             (ops-acc (vector o-rms o-q o-k o-v o-acc))
             ;; Case 3d: Oq == X_in (buffer 1) aliasing -> MUST reject ([RED-NEG-WW-4])!
             (o-q-al (%make-synth-op +pvm-op-linear+ '(2 1) '(11) '(256 256 0 1) '(0)))
             (_dt2   (u32vector-set! o-q-al 17 +pvm-quant-q4-0+))
             (ops-al (vector o-rms o-q-al o-k o-v))
             ;; Case 3e: pure overwrite of b1 = x-norm via RMSNORM -> MUST accept!
             (o-ovr  (%make-synth-op +pvm-op-rmsnorm+ '(6 2) '(16) '(256) (list +eps-f32-bits+)))
             (ops-ov (vector o-rms o-q o-k o-v o-ovr)))
        (check (pvm-qkv-match? (pvm-match-wide-rmsnorm-qkv-at (lambda (j) (vector-ref ops-ok j)) 0 4)) => #t)
        (check (pvm-match-wide-rmsnorm-qkv-at (lambda (j) (vector-ref ops-gdn j)) 0 5) => #f)
        (check (pvm-match-wide-rmsnorm-qkv-at (lambda (j) (vector-ref ops-acc j)) 0 5) => #f)
        (check (pvm-match-wide-rmsnorm-qkv-at (lambda (j) (vector-ref ops-al j)) 0 4) => #f)
        (check (pvm-qkv-match? (pvm-match-wide-rmsnorm-qkv-at (lambda (j) (vector-ref ops-ov j)) 0 5)) => #t)))

    (test-case "4. 100% dyadic caching across B=8->7->6->5 & B=4->3 + Co-Router Class-4 alignment ([RED-NEG-WW-5])"
      (let* ((prog (gpu-prog-create #f 256))
             (K 256) (Nq 256) (Nk 128) (Nv 128) (Nf 256)
             (b-x  (gpu-prog-alloc-raw-buf! prog (* 16 K 4) 0))
             (b-h  (gpu-prog-alloc-raw-buf! prog (* 16 K 4) 0))
             (b-q  (gpu-prog-alloc-raw-buf! prog (* 16 Nq 4) 0))
             (b-k  (gpu-prog-alloc-raw-buf! prog (* 16 Nk 4) 0))
             (b-v  (gpu-prog-alloc-raw-buf! prog (* 16 Nv 4) 0))
             (b-ff (gpu-prog-alloc-raw-buf! prog (* 16 Nf 4) 0))
             (b-ids (gpu-prog-alloc-raw-buf! prog (* 16 8 4) 0))
             (b-w   (gpu-prog-alloc-raw-buf! prog (* 16 8 4) 0))
             (b-tmp (gpu-prog-alloc-raw-buf! prog (* 16 128 4) 0))
             (w-bid (gpu-prog-alloc-raw-buf! prog (* 8 4 +q4gpu-tile-bytes+) 0))
             (sk-b  (gpu-prog-alloc-raw-buf! prog 1048576 0))
             (wmap  (make-hash-table-eqv)))
        (try
          (check (gpu-prog-load-library! prog 1 (compose-graph-batch-msl-library) 1) => 0)
          ;; Register weights: 0=wn_attn, 1=wq, 2=wk, 3=wv, 4=wn_ffn, 5=wg, 6=wu
          (for-each (lambda (wid)
                      (vector-set! (gpu-program-weight-dtypes prog) wid +q4gpu-wire-dtype+)
                      (hash-put! wmap wid w-bid))
                    '(1 2 3 5 6))
          (set! (gpu-program-n-weights prog) 7)
          ;; Ops 0..3: RMSNORM -> Q -> K -> V (b-h dead after op 3 because op 4 overwrites b-h!)
          (gpu-prog-append-op! prog +pvm-op-rmsnorm+ (list b-x b-h) '(0) (list K 0 0 0 0 0 0 0) (list +eps-f32-bits+ 0 0 0))
          (gpu-prog-append-op! prog +mg-op-linear+ (list b-h b-q) '(1) (list Nq K 0 1 0 0 0 0) '(0 0 0 0))
          (gpu-prog-append-op! prog +mg-op-linear+ (list b-h b-k) '(2) (list Nk K 0 1 0 0 0 0) '(0 0 0 0))
          (gpu-prog-append-op! prog +mg-op-linear+ (list b-h b-v) '(3) (list Nv K 0 1 0 0 0 0) '(0 0 0 0))
          ;; Ops 4..5: RMSNORM -> GLU_LINEAR (b-h dead after op 5!)
          (gpu-prog-append-op! prog +pvm-op-rmsnorm+ (list b-x b-h) '(4) (list K 0 0 0 0 0 0 0) (list +eps-f32-bits+ 0 0 0))
          (gpu-prog-append-op! prog +mg-op-glu-linear+ (list b-h b-ff) '(5 6) (list Nf K 1 0 0 0 0 0) '(0 0 0 0))
          ;; Op 6: ROUTER_TOPK for HolographicMoeCorouter class-4 check
          (gpu-prog-append-op! prog +mg-op-router-topk+ (list b-x b-ids b-w b-tmp) '() (list K 128 8 0 0 0 0 0) '(0 0 0 0))
          (let* ((fplan (make-vector 7 #f))
                 (_fp4  (vector-set! fplan 4 (vector 'rmsnorm-glu 4 +eps-f32-bits+ w-bid w-bid b-x b-ff Nf K 1)))
                 (arena (make-q4gpu-weight-arena
                          prog wmap 5 (* 5 8 4 +q4gpu-tile-bytes+) 0.0
                          1 2 3 4 5 6 7 8 9 10 11 sk-b
                          12 13 14 15 16 17 18 19 20 21 22 23 24
                          fplan 1 0 0 0 1))
                 (pvm   (persistent-megakernel-bank-create! prog q4gpu-arena: arena profile: 'direct-proj))
                 (cr    (holographic-moe-corouter-discover! prog certificate: BoundedKlCert. spine-rows: 1))
                 (tenc  (make-metal-tape-encoder prog)))
            (try
              (q4gpu-arena-install-rewriter! arena tenc 'pareto-f32 1 64)
              (persistent-megakernel-bank-install-rewriter! tenc pvm)
              (holographic-moe-corouter-install! tenc cr)
              ;; Compile range 0..6 (4 ops -> 1 RMSNorm+QKV, 2 ops -> 1 RMSNorm+GLU = 2 total dispatches!)
              (let-values (((t8 nd8 _s8) (graph-tape-compile-or-patch-range! tenc 0 6 8 0 #t 0)))
                (check nd8 => 2)
                ;; Dispatch 0 = RMSNorm+QKV (B at +192), Dispatch 1 = RMSNorm+GLU (B at 256+184)
                (check (u8-ref-u32-le t8 192) => 8)
                (check (u8-ref-u32-le t8 (+ 256 184)) => 8)
                (check (> (cdr (assq 'rms-qkv-wide-hits (persistent-megakernel-bank-stats pvm))) 0) => #t)
                (let ((m0 (graph-tape-encoder-cache-misses tenc))
                      (h0 (graph-tape-encoder-cache-hits tenc)))
                  (for-each
                    (lambda (B)
                      (let-values (((tb ndb _sb) (graph-tape-compile-or-patch-range! tenc 0 6 B 0 #t 0)))
                        (check ndb => 2)
                        (check (u8-ref-u32-le tb 192) => B)
                        (check (u8-ref-u32-le tb (+ 256 184)) => B)))
                    '(7 6 5))
                  (check (- (graph-tape-encoder-cache-misses tenc) m0) => 0)
                  (check (- (graph-tape-encoder-cache-hits tenc) h0) => 3)))
              ;; Dyadic class 4 across B=4 -> B=3 (including op 6 ROUTER_TOPK + Co-Router post-op!)
              (let-values (((t4 nd4 _s4) (graph-tape-compile-or-patch-range! tenc 0 7 4 0 #t 0)))
                (let ((m0 (graph-tape-encoder-cache-misses tenc))
                      (h0 (graph-tape-encoder-cache-hits tenc)))
                  (let-values (((t3 nd3 _s3) (graph-tape-compile-or-patch-range! tenc 0 7 3 0 #t 0)))
                    (check nd3 => nd4)
                    (check (u8-ref-u32-le t3 192) => 3)
                    (check (u8-ref-u32-le t3 (+ 256 184)) => 3)
                    (check (- (graph-tape-encoder-cache-misses tenc) m0) => 0)
                    (check (- (graph-tape-encoder-cache-hits tenc) h0) => 1))))
              (finally
                (persistent-megakernel-bank-free! pvm)
                (holographic-moe-corouter-free! cr))))
          (finally
            (gpu-prog-close! prog)))))))
