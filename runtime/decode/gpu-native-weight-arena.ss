;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Cold-Arena `Q4_0_GPU` Weight Manager & RFC-0005 Dim IV-B
;;; Ordered-Spine `0-ULP` Multi-Op Fusion Rewriter
;;; (`runtime/decode/gpu-native-weight-arena.ss`, 54.02 / 01.05).
;;;
;;; Architectural Guarantees:
;;;   - ZERO C/FFI edits, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw locks.
;;;   - Packs eligible `Q4_0` `LINEAR`, `GLU_LINEAR`, and `LM_HEAD_ARGMAX` (`K % 64 == 0`)
;;;     weight tensors ONCE into cold-arena contiguous `1,152 B` (`9 x 128 B`, `0%` bloat)
;;;     K-major `Q4_0_GPU` tiles (`storage-kind = 0`, survives resets).
;;;   - Static O(1) fusion planner (`fusion-plan` indexed by `op-i`) eliminates up to
;;;     176 redundant dispatches/wave across `B = 1..16` at guaranteed `0-ULP`:
;;;       1. `RMSNORM + GLU_LINEAR(Q4_0)` -> `mg_rmsnorm_glu_q4{reg,gpu}_m*` (32 ops)
;;;       2. `RMSNORM + Q4+Q4+CONCAT + F32+F32+CONCAT` (GDN preamble) -> 3 fused ops (-4 ops x 24)
;;;       3. `RMSNORM + Q + K + V` (GQA preamble) -> 3 fused ops (-1 op x 8)
;;;       4. `LINEAR(Q4_0) + RESIDUAL_ADD(scale=1.0)` -> fused `add_y = 1` (64 ops)
;;;       5. `LINEAR(Q4_0) + LINEAR(Q4_0) + PAIR_CONCAT` -> strided direct write
;;;       6. `LINEAR(F32, <=64) + LINEAR(F32, <=64) + PAIR_CONCAT` -> `mg_qmm_f32_dual_concat_b`
;;;       7. `LM_HEAD_ARGMAX(Q4_0)` -> `mg_lmhead_q4{reg,gpu}_m*` + `mg_argmax_reduce_b`

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss"
        "graph-dispatch-encoder.ss")

(export
  +q4gpu-wire-dtype+
  +q4gpu-tile-bytes+
  +q4gpu-auto-max-dense-bytes+
  (struct-out q4gpu-weight-arena)
  q4gpu-arena-admissible-dense?
  q4gpu-arena-create
  q4gpu-arena-install-rewriter!
  q4gpu-arena-clear-rewriter!
  q4gpu-arena-stats
  Q4GpuWeightArena.)

(def +q4gpu-wire-dtype+ 2)
(def +q4gpu-tile-bytes+ 1152)
(def +f32-one-bits+     #x3F800000)
(def +q4gpu-auto-max-dense-bytes+ (* 4608 1048576))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (time->seconds (current-time))))
(def (%valid-w? (wid : :fixnum)) => :boolean (and (fx>= wid 0) (fx< wid #x80000000)))

(def (q4gpu-arena-admissible-dense? prog (max-bytes : :fixnum := +q4gpu-auto-max-dense-bytes+)) => :boolean
  (let ((nops (gpu-prog-op-count prog))
        (v    (make-u32vector 40 0))
        (seen (make-hash-table-eqv))
        (has-moe? #f)
        (tot 0))
    (let lp ((i 0))
      (if (or has-moe? (fx>= i nops))
        (and (not has-moe?) (fx> tot 0) (<= tot max-bytes))
        (begin
          (gpu-prog-read-op prog i v)
          (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
            (cond
              ((or (fx= k +mg-op-router-topk+) (fx= k +mg-op-moe-gu+))
               (set! has-moe? #t))
              ((and (fx= dt +q4gpu-wire-dtype+)
                    (or (fx= k +mg-op-linear+) (fx= k +mg-op-glu-linear+) (fx= k +mg-op-lm-head-argmax+)))
               (let ((N (u32vector-ref v 25)) (K (u32vector-ref v 26)))
                 (when (and (fx> N 0) (fx> K 0) (fx= (fxmodulo K 64) 0))
                   (let ((add! (lambda (wid)
                                 (when (and (%valid-w? wid) (not (hash-get seen wid)))
                                   (hash-put! seen wid #t)
                                   (set! tot (+ tot (* (%cdiv N 32) (fxquotient K 64) +q4gpu-tile-bytes+)))))))
                     (add! (u32vector-ref v 9))
                     (when (fx= k +mg-op-glu-linear+) (add! (u32vector-ref v 10)))))))))
          (lp (fx+ i 1)))))))

(defstruct q4gpu-weight-arena
  (prog
   wmap
   (n-tensors         : :fixnum)
   (pack-bytes        : :fixnum)
   (pack-ms           : :flonum)
   ;; Base `Q4_0_GPU` PSOs (`m1`, `m2`, `m4` reg + `m8`, `m16` MMA)
   (p-rlin-m1         : :fixnum) (p-rlin-m2         : :fixnum) (p-rlin-m4         : :fixnum)
   (p-lin-m8-f32      : :fixnum) (p-lin-m16-f32     : :fixnum)
   (p-rglu-m1         : :fixnum) (p-rglu-m2         : :fixnum) (p-rglu-m4         : :fixnum)
   (p-glu-m8-f32      : :fixnum) (p-glu-m16-f32     : :fixnum)
   (p-rlm-m1          : :fixnum) (p-rlm-m4          : :fixnum)
   (p-lm-m8-f32       : :fixnum) (p-lm-m16-f32      : :fixnum)
   (p-argmax-red      : :fixnum) (p-f32-dual        : :fixnum)
   ;; RFC-0005 Dim IV-B Ordered-Spine Fused `RMSNorm + Q4_0_GPU / F32` PSOs
   (p-rn-rlin-m1      : :fixnum) (p-rn-rlin-m2      : :fixnum) (p-rn-rlin-m4      : :fixnum)
   (p-rn-lin-m8       : :fixnum) (p-rn-lin-m16      : :fixnum)
   (p-rn-rglu-m1      : :fixnum) (p-rn-rglu-m2      : :fixnum) (p-rn-rglu-m4      : :fixnum)
   (p-rn-glu-m8       : :fixnum) (p-rn-glu-m16      : :fixnum)
   (p-rn-f32-dual     : :fixnum)
   (fusion-plan       : :vector)
   (fused-add-n       : :fixnum)
   (fused-q4cat-n     : :fixnum)
   (fused-f32cat-n    : :fixnum)
   (fused-rn-glu-n    : :fixnum)
   (fused-rn-gdn-n    : :fixnum)
   (fused-rn-qkv-n    : :fixnum)
   (revision          : :fixnum))
  transparent: #t
  final: #t)

;; Verify scratch buffer `dst-b` is NOT read by any op `j >= after-i` before being overwritten.
(def (%scratch-dead-after? ops nops after-i dst-b) => :boolean
  (if (let lp ((j after-i))
        (if (fx>= j nops)
          #t
          (let* ((o  (vector-ref ops j))
                 (k  (u32vector-ref o 0))
                 (b0 (u32vector-ref o 1))
                 (b1 (u32vector-ref o 2))
                 (b2 (u32vector-ref o 3)))
            (cond
              ;; An `RMSNORM` writing `b1 == dst-b` without reading `b0 == dst-b` kills liveness cleanly!
              ((and (fx= k 1) (fx= b1 dst-b) (not (fx= b0 dst-b))) #t)
              ;; Any read of `dst-b` in input slots makes it live -> fail closed!
              ((or (fx= b0 dst-b)
                   (and (memv k '(2 3 6 7 12 13 14 21 22)) (fx= b1 dst-b))
                   (and (memv k '(6 7 14)) (fx= b2 dst-b)))
               #f)
              ;; Linear/GLU writing `b1 == dst-b` without reading `b0 == dst-b` also kills liveness!
              ((and (or (fx= k +mg-op-linear+) (fx= k +mg-op-glu-linear+))
                    (fx= b1 dst-b) (not (fx= b0 dst-b)))
               #t)
              (else (lp (fx+ j 1)))))))
    #t #f))

;; Pre-scan static graph ops ONCE to plan exact `0-ULP` multi-op fusions:
;;   - `#(rmsnorm-glu     bg bu x-raw w-norm y N K act eps)`                       (2 ops -> 1)
;;   - `#(rmsnorm-gdn-pre bq0 bq1 w0 w1 x-raw w-norm yq yba Nq0 Nq1 Nf0 Nf1 K eps)` (7 ops -> 3)
;;   - `#(rmsnorm-qkv     bq bk bv x-raw w-norm yq yk yv Nq Nk Nv K eps)`          (4 ops -> 3)
;;   - `#(lin-add         bid x-in dst-b0 N K)`                                     (2 ops -> 1)
;;   - `#(q4-concat       bid0 bid1 x-in dst-y N0 N1 K)`                            (3 ops -> 2)
;;   - `#(f32-concat      w0 w1 x-in dst-y N0 N1 K)`                                (3 ops -> 1)
(def (%build-fusion-plan prog wmap)
  (let* ((nops (gpu-prog-op-count prog))
         (ops  (make-vector nops #f))
         (plan (make-vector nops #f))
         (n-add 0) (n-q4c 0) (n-f32c 0) (n-rnglu 0) (n-rngdn 0) (n-rnqkv 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (let ((v (make-u32vector 40 0)))
        (gpu-prog-read-op prog i v)
        (vector-set! ops i v)))
    (let* ((mult-1?  (lambda (o) (let ((m (u32vector-ref o 28))) (or (fx= m 0) (fx= m 1)))))
           (rn-ok?   (lambda (o)
                       (and (fx= (u32vector-ref o 0) 1)
                            (%valid-w? (u32vector-ref o 9))
                            (fx= (u32vector-ref o 17) 0)
                            (fx> (u32vector-ref o 25) 0)
                            (fx= (fxmodulo (u32vector-ref o 25) 64) 0)
                            (not (fx= (u32vector-ref o 1) (u32vector-ref o 2))))))
           (q4-lin?  (lambda (o x-buf H)
                       (and (fx= (u32vector-ref o 0) +mg-op-linear+)
                            (fx= (u32vector-ref o 17) +q4gpu-wire-dtype+)
                            (fx= (u32vector-ref o 27) 0) (mult-1? o)
                            (fx= (u32vector-ref o 1) x-buf)
                            (fx= (u32vector-ref o 26) H)
                            (not (fx= (u32vector-ref o 2) x-buf))
                            (hash-get wmap (u32vector-ref o 9)))))
           (f32-lin? (lambda (o x-buf H)
                       (and (fx= (u32vector-ref o 0) +mg-op-linear+)
                            (fx= (u32vector-ref o 17) 0)
                            (fx= (u32vector-ref o 27) 0) (mult-1? o)
                            (fx= (u32vector-ref o 1) x-buf)
                            (fx= (u32vector-ref o 26) H)
                            (fx<= (u32vector-ref o 25) 64)
                            (fx= (fxmodulo H 128) 0))))
           (pcat?    (lambda (oc oa ob)
                       (and (fx= (u32vector-ref oc 0) 22)
                            (fx= (u32vector-ref oc 27) 2)
                            (fx= (u32vector-ref oc 1) (u32vector-ref oa 2))
                            (fx= (u32vector-ref oc 2) (u32vector-ref ob 2))
                            (fx= (u32vector-ref oc 25) (u32vector-ref oa 25))
                            (fx= (u32vector-ref oc 26) (u32vector-ref ob 25))))))
      (let lp ((i 0))
        (when (fx< i nops)
          (let* ((o0  (vector-ref ops i))
                 (k0  (u32vector-ref o0 0))
                 (dt0 (u32vector-ref o0 17)))
            (cond
              ;; RFC-0005 Dim IV-B Pattern R1: `RMSNORM + GLU_LINEAR(Q4_0)` (32 FFN layers!)
              ((and (rn-ok? o0) (fx< (fx+ i 1) nops)
                    (let* ((o1 (vector-ref ops (fx+ i 1)))
                           (bh (u32vector-ref o0 2))
                           (H  (u32vector-ref o0 25)))
                      (and (fx= (u32vector-ref o1 0) +mg-op-glu-linear+)
                           (fx= (u32vector-ref o1 17) +q4gpu-wire-dtype+)
                           (fx= (u32vector-ref o1 1) bh)
                           (fx= (u32vector-ref o1 26) H)
                           (not (fx= (u32vector-ref o1 2) bh))
                           (hash-get wmap (u32vector-ref o1 9))
                           (hash-get wmap (u32vector-ref o1 10))
                           (%scratch-dead-after? ops nops (fx+ i 2) bh))))
               (let ((o1 (vector-ref ops (fx+ i 1))))
                 (vector-set! plan i
                   (vector 'rmsnorm-glu
                           (hash-get wmap (u32vector-ref o1 9))
                           (hash-get wmap (u32vector-ref o1 10))
                           (u32vector-ref o0 1) (u32vector-ref o0 9)
                           (u32vector-ref o1 2) (u32vector-ref o1 25)
                           (u32vector-ref o1 26) (u32vector-ref o1 27)
                           (u32vector-ref o0 33)))
                 (set! n-rnglu (fx+ n-rnglu 1))
                 (lp (fx+ i 2))))
              ;; RFC-0005 Dim IV-B Pattern R2: GDN Preamble `RMSNORM + Q4/Q4/CAT + F32/F32/CAT` (24 layers!)
              ((and (rn-ok? o0) (fx< (fx+ i 6) nops)
                    (let* ((bh (u32vector-ref o0 2)) (H (u32vector-ref o0 25))
                           (o1 (vector-ref ops (fx+ i 1))) (o2 (vector-ref ops (fx+ i 2)))
                           (o3 (vector-ref ops (fx+ i 3))) (o4 (vector-ref ops (fx+ i 4)))
                           (o5 (vector-ref ops (fx+ i 5))) (o6 (vector-ref ops (fx+ i 6))))
                      (and (q4-lin? o1 bh H) (q4-lin? o2 bh H) (pcat? o3 o1 o2)
                           (f32-lin? o4 bh H) (f32-lin? o5 bh H) (pcat? o6 o4 o5)
                           (%scratch-dead-after? ops nops (fx+ i 7) bh))))
               (let ((o1 (vector-ref ops (fx+ i 1))) (o2 (vector-ref ops (fx+ i 2)))
                     (o3 (vector-ref ops (fx+ i 3))) (o4 (vector-ref ops (fx+ i 4)))
                     (o5 (vector-ref ops (fx+ i 5))) (o6 (vector-ref ops (fx+ i 6))))
                 (vector-set! plan i
                   (vector 'rmsnorm-gdn-pre
                           (hash-get wmap (u32vector-ref o1 9))
                           (hash-get wmap (u32vector-ref o2 9))
                           (u32vector-ref o4 9) (u32vector-ref o5 9)
                           (u32vector-ref o0 1) (u32vector-ref o0 9)
                           (u32vector-ref o3 3) (u32vector-ref o6 3)
                           (u32vector-ref o1 25) (u32vector-ref o2 25)
                           (u32vector-ref o4 25) (u32vector-ref o5 25)
                           (u32vector-ref o0 25) (u32vector-ref o0 33)))
                 ;; Keep inner concat entries populated for clean `'pareto-glu-only` / `'pareto-no-rmsnorm` ablation!
                 (vector-set! plan (fx+ i 1)
                   (vector 'q4-concat
                           (hash-get wmap (u32vector-ref o1 9))
                           (hash-get wmap (u32vector-ref o2 9))
                           (u32vector-ref o1 1) (u32vector-ref o3 3)
                           (u32vector-ref o1 25) (u32vector-ref o2 25)
                           (u32vector-ref o1 26)))
                 (vector-set! plan (fx+ i 4)
                   (vector 'f32-concat
                           (u32vector-ref o4 9) (u32vector-ref o5 9)
                           (u32vector-ref o4 1) (u32vector-ref o6 3)
                           (u32vector-ref o4 25) (u32vector-ref o5 25)
                           (u32vector-ref o4 26)))
                 (set! n-rngdn (fx+ n-rngdn 1))
                 (set! n-q4c (fx+ n-q4c 1))
                 (set! n-f32c (fx+ n-f32c 1))
                 (lp (fx+ i 7))))
              ;; RFC-0005 Dim IV-B Pattern R3: GQA Preamble `RMSNORM + Q + K + V` (8 layers!)
              ((and (rn-ok? o0) (fx< (fx+ i 3) nops)
                    (let* ((bh (u32vector-ref o0 2)) (H (u32vector-ref o0 25))
                           (o1 (vector-ref ops (fx+ i 1))) (o2 (vector-ref ops (fx+ i 2)))
                           (o3 (vector-ref ops (fx+ i 3))))
                      (and (q4-lin? o1 bh H) (q4-lin? o2 bh H) (q4-lin? o3 bh H)
                           (%scratch-dead-after? ops nops (fx+ i 4) bh))))
               (let ((o1 (vector-ref ops (fx+ i 1))) (o2 (vector-ref ops (fx+ i 2)))
                     (o3 (vector-ref ops (fx+ i 3))))
                 (vector-set! plan i
                   (vector 'rmsnorm-qkv
                           (hash-get wmap (u32vector-ref o1 9))
                           (hash-get wmap (u32vector-ref o2 9))
                           (hash-get wmap (u32vector-ref o3 9))
                           (u32vector-ref o0 1) (u32vector-ref o0 9)
                           (u32vector-ref o1 2) (u32vector-ref o2 2) (u32vector-ref o3 2)
                           (u32vector-ref o1 25) (u32vector-ref o2 25) (u32vector-ref o3 25)
                           (u32vector-ref o0 25) (u32vector-ref o0 33)))
                 (set! n-rnqkv (fx+ n-rnqkv 1))
                 (lp (fx+ i 4))))
              ;; Pattern A: `LINEAR + LINEAR + PAIR_CONCAT` (`Q4_0` or narrow `F32`)
              ((and (fx= k0 +mg-op-linear+) (fx= (u32vector-ref o0 27) 0) (mult-1? o0)
                    (fx< (fx+ i 2) nops))
               (let* ((o1 (vector-ref ops (fx+ i 1)))
                      (o2 (vector-ref ops (fx+ i 2)))
                      (same-in? (and (fx= (u32vector-ref o1 0) +mg-op-linear+)
                                     (fx= (u32vector-ref o1 17) dt0)
                                     (fx= (u32vector-ref o1 27) 0) (mult-1? o1)
                                     (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                                     (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                                     (pcat? o2 o0 o1))))
                 (cond
                   ((and same-in? (fx= dt0 +q4gpu-wire-dtype+)
                         (hash-get wmap (u32vector-ref o0 9))
                         (hash-get wmap (u32vector-ref o1 9)))
                    (vector-set! plan i
                      (vector 'q4-concat
                              (hash-get wmap (u32vector-ref o0 9))
                              (hash-get wmap (u32vector-ref o1 9))
                              (u32vector-ref o0 1) (u32vector-ref o2 3)
                              (u32vector-ref o0 25) (u32vector-ref o1 25)
                              (u32vector-ref o0 26)))
                    (set! n-q4c (fx+ n-q4c 1))
                    (lp (fx+ i 3)))
                   ((and same-in? (fx= dt0 0)
                         (fx<= (u32vector-ref o0 25) 64) (fx<= (u32vector-ref o1 25) 64)
                         (fx= (fxmodulo (u32vector-ref o0 26) 128) 0))
                    (vector-set! plan i
                      (vector 'f32-concat
                              (u32vector-ref o0 9) (u32vector-ref o1 9)
                              (u32vector-ref o0 1) (u32vector-ref o2 3)
                              (u32vector-ref o0 25) (u32vector-ref o1 25)
                              (u32vector-ref o0 26)))
                    (set! n-f32c (fx+ n-f32c 1))
                    (lp (fx+ i 3)))
                   ;; Pattern B: `LINEAR(Q4_0, add_y=0) + RESIDUAL_ADD(scale=1.0)`
                   ((and (fx= dt0 +q4gpu-wire-dtype+)
                         (hash-get wmap (u32vector-ref o0 9))
                         (fx= (u32vector-ref o1 0) 21)
                         (fx= (u32vector-ref o1 2) (u32vector-ref o0 2))
                         (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                         (fx= (u32vector-ref o1 33) +f32-one-bits+))
                    (vector-set! plan i
                      (vector 'lin-add
                              (hash-get wmap (u32vector-ref o0 9))
                              (u32vector-ref o0 1) (u32vector-ref o1 1)
                              (u32vector-ref o0 25) (u32vector-ref o0 26)))
                    (set! n-add (fx+ n-add 1))
                    (lp (fx+ i 2)))
                   (else (lp (fx+ i 1))))))
              ;; Tail `LINEAR + RESIDUAL_ADD` at `i = nops - 2`
              ((and (fx= k0 +mg-op-linear+) (fx= dt0 +q4gpu-wire-dtype+)
                    (fx= (u32vector-ref o0 27) 0) (mult-1? o0)
                    (fx< (fx+ i 1) nops) (hash-get wmap (u32vector-ref o0 9)))
               (let ((o1 (vector-ref ops (fx+ i 1))))
                 (if (and (fx= (u32vector-ref o1 0) 21)
                          (fx= (u32vector-ref o1 2) (u32vector-ref o0 2))
                          (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                          (fx= (u32vector-ref o1 33) +f32-one-bits+))
                   (begin
                     (vector-set! plan i
                       (vector 'lin-add
                               (hash-get wmap (u32vector-ref o0 9))
                               (u32vector-ref o0 1) (u32vector-ref o1 1)
                               (u32vector-ref o0 25) (u32vector-ref o0 26)))
                     (set! n-add (fx+ n-add 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              (else (lp (fx+ i 1))))))))
    (values plan n-add n-q4c n-f32c n-rnglu n-rngdn n-rnqkv)))

;; Cold-arena pack all eligible `Q4_0` (`K % 64 == 0`) weight matrices ONCE on GPU.
(def (q4gpu-arena-create prog)
  (let ((p-pack (%pso1 prog "mg_pack_q4_gpu_tile")))
    (if (fx< p-pack 0)
      #f
      (let* ((t0   (%now-ms))
             (nops (gpu-prog-op-count prog))
             (v    (make-u32vector 40 0))
             (wmap (make-hash-table-eqv))
             (jobs '())
             (tot-bytes 0)
             (add-w! (lambda (wid N K)
                       (when (and (%valid-w? wid) (fx> N 0) (fx> K 0)
                                  (fx= (fxmodulo K 64) 0) (not (hash-get wmap wid)))
                         (let* ((nt32 (%cdiv N 32)) (nk64 (fxquotient K 64))
                                (sz   (* nt32 nk64 +q4gpu-tile-bytes+))
                                (bid  (gpu-prog-alloc-raw-buf! prog sz 0)))
                           (when (fx>= bid 0)
                             (hash-put! wmap wid bid)
                             (set! tot-bytes (+ tot-bytes sz))
                             (set! jobs (cons (vector wid bid N K nt32 nk64) jobs))))))))
        (do ((i 0 (fx+ i 1))) ((fx>= i nops))
          (gpu-prog-read-op prog i v)
          (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
            (when (fx= dt +q4gpu-wire-dtype+)
              (cond
                ((or (fx= k +mg-op-linear+) (fx= k +mg-op-lm-head-argmax+))
                 (add-w! (u32vector-ref v 9) (u32vector-ref v 25) (u32vector-ref v 26)))
                ((fx= k +mg-op-glu-linear+)
                 (add-w! (u32vector-ref v 9)  (u32vector-ref v 25) (u32vector-ref v 26))
                 (add-w! (u32vector-ref v 10) (u32vector-ref v 25) (u32vector-ref v 26)))))))
        (let* ((js   (reverse jobs))
               (tape (make-u8vector (fx* 16 +dev-disp-bytes+) 0)))
          (let lp ((xs js) (c 0))
            (cond
              ((null? xs)
               (when (fx> c 0)
                 (let ((tk (gpu-prog-submit-tape! prog tape c)))
                   (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))))
              (else
               (let* ((jb (car xs)) (wid (vector-ref jb 0)) (bid (vector-ref jb 1))
                      (N (vector-ref jb 2)) (K (vector-ref jb 3))
                      (nt32 (vector-ref jb 4)) (nk64 (vector-ref jb 5)))
                 (pack-gpu-dispatch-256b!
                   tape c +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
                   `((0 ,(%h-w wid)) (1 ,(%h-dev bid)))
                   `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
                 (let ((nc (fx+ c 1)))
                   (if (fx>= nc 16)
                     (begin
                       (let ((tk (gpu-prog-submit-tape! prog tape nc)))
                         (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))
                       (lp (cdr xs) 0))
                     (lp (cdr xs) nc))))))))
        (let-values (((fplan n-add n-q4c n-f32c n-rnglu n-rngdn n-rnqkv) (%build-fusion-plan prog wmap)))
          (make-q4gpu-weight-arena
            prog wmap (length jobs) tot-bytes (- (%now-ms) t0)
            (%pso1 prog "mg_qmm_q4reg_m1")   (%pso1 prog "mg_qmm_q4reg_m2")   (%pso1 prog "mg_qmm_q4reg_m4")
            (%pso1 prog "mg_qmm_q4gpu_m8")   (%pso1 prog "mg_qmm_q4gpu_m16")
            (%pso1 prog "mg_glu_q4reg_m1")   (%pso1 prog "mg_glu_q4reg_m2")   (%pso1 prog "mg_glu_q4reg_m4")
            (%pso1 prog "mg_glu_q4gpu_m8")   (%pso1 prog "mg_glu_q4gpu_m16")
            (%pso1 prog "mg_lmhead_q4reg_m1") (%pso1 prog "mg_lmhead_q4reg_m4")
            (%pso1 prog "mg_lmhead_q4gpu_m8") (%pso1 prog "mg_lmhead_q4gpu_m16")
            (%pso1 prog "mg_argmax_reduce_b") (%pso1 prog "mg_qmm_f32_dual_concat_b")
            (%pso1 prog "mg_rmsnorm_qmm_q4reg_m1") (%pso1 prog "mg_rmsnorm_qmm_q4reg_m2") (%pso1 prog "mg_rmsnorm_qmm_q4reg_m4")
            (%pso1 prog "mg_rmsnorm_qmm_q4gpu_m8") (%pso1 prog "mg_rmsnorm_qmm_q4gpu_m16")
            (%pso1 prog "mg_rmsnorm_glu_q4reg_m1") (%pso1 prog "mg_rmsnorm_glu_q4reg_m2") (%pso1 prog "mg_rmsnorm_glu_q4reg_m4")
            (%pso1 prog "mg_rmsnorm_glu_q4gpu_m8") (%pso1 prog "mg_rmsnorm_glu_q4gpu_m16")
            (%pso1 prog "mg_rmsnorm_f32_dual_concat_b")
            fplan n-add n-q4c n-f32c n-rnglu n-rngdn n-rnqkv 1))))))

(def (%emit-q4-lin! a emit-tg! bid x-bid y-bid N K eff-b y-ctrl y-stride mode)
  (using (a :- q4gpu-weight-arena)
    (let* ((reg? (not (eq? mode 'mma-only)))
           (pso  (cond ((and reg? (fx= eff-b 1))  a.p-rlin-m1)
                       ((and reg? (fx= eff-b 2))  a.p-rlin-m2)
                       ((and reg? (fx<= eff-b 4)) a.p-rlin-m4)
                       ((fx<= eff-b 8)            a.p-lin-m8-f32)
                       ((fx<= eff-b 16)           a.p-lin-m16-f32)
                       (else -1))))
      (if (fx< pso 0)
        #f
        (begin
          (emit-tg! pso (%cdiv N 32) 1 1 128 1 1
                    `((0 ,(%h-dev bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                    `((3 ,N) (4 ,K) (5 ,eff-b) (6 ,y-ctrl) (7 ,y-stride)))
          #t)))))

(def (%emit-rn-q4-lin! a emit-tg! bid x-bid w-norm y-bid N K eff-b y-ctrl y-stride eps mode)
  (using (a :- q4gpu-weight-arena)
    (let* ((reg? (not (eq? mode 'mma-only)))
           (pso  (cond ((and reg? (fx= eff-b 1))  a.p-rn-rlin-m1)
                       ((and reg? (fx= eff-b 2))  a.p-rn-rlin-m2)
                       ((and reg? (fx<= eff-b 4)) a.p-rn-rlin-m4)
                       ((fx<= eff-b 8)            a.p-rn-lin-m8)
                       ((fx<= eff-b 16)           a.p-rn-lin-m16)
                       (else -1))))
      (if (fx< pso 0)
        #f
        (begin
          (emit-tg! pso (%cdiv N 32) 1 1 128 1 1
                    `((0 ,(%h-dev bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-w w-norm)) (3 ,(%h-dev y-bid)))
                    `((4 ,N) (5 ,K) (6 ,eff-b) (7 ,y-ctrl) (8 ,y-stride) (9 ,eps)))
          #t)))))

(def (%emit-rn-q4-glu! a emit-tg! bg bu x-bid w-norm y-bid N K B act eps mode)
  (using (a :- q4gpu-weight-arena)
    (let* ((reg? (not (eq? mode 'mma-only)))
           (pso  (cond ((and reg? (fx= B 1))  a.p-rn-rglu-m1)
                       ((and reg? (fx= B 2))  a.p-rn-rglu-m2)
                       ((and reg? (fx<= B 4)) a.p-rn-rglu-m4)
                       ((fx<= B 8)            a.p-rn-glu-m8)
                       ((fx<= B 16)           a.p-rn-glu-m16)
                       (else -1)))
           (bx   (if (fx> B 8) 256 128)))
      (if (fx< pso 0)
        #f
        (begin
          (emit-tg! pso (%cdiv N 32) 1 1 bx 1 1
                    `((0 ,(%h-dev bg)) (1 ,(%h-dev bu)) (2 ,(%h-dev x-bid)) (3 ,(%h-w w-norm)) (4 ,(%h-dev y-bid)))
                    `((5 ,N) (6 ,K) (7 ,B) (8 ,act) (9 ,eps)))
          #t)))))

;; Install Pareto-optimal multi-op fusion rewriter onto `tenc` (`B in [min-b, max-b]`).
;; Modes (Maxwell's Demon TG-Replication Guard, RFC-0005 Dim IV-B):
;;   - `'pareto-f32` (default, `min-b=2`): Silicon-optimal unified-L2 mode (`112` fusions:
;;     `lin-add` + `q4-concat` + `f32-concat` with `kp+1`-prefetched `Q4GpuReg m2/m4` and
;;     `Q4GpuTile m8/m16`; avoids `576x` RMSNorm K-reduction duplication on wide-N layers).
;;   - `'ordered-spine-rmsnorm-all`: full `176`-fusion RFC-0005 Dim IV-B (`RMSNorm+GLU` +
;;     `RMSNorm+GDN/QKV` + `lin-add` + `concat`, `0-ULP` verified `B=1..16`, suited for
;;     high-launch-overhead discrete GPUs).
;;   - `'ordered-spine-rmsnorm-glu`: `144`-fusion (`RMSNorm+GLU` + `lin-add` + `concat`).
;;   - `'mma-only`: forces `m8/m16` MMA (ablation mode).
(def (q4gpu-arena-install-rewriter! (arena : q4gpu-weight-arena) tenc
                                    (mode : :symbol := 'pareto-f32)
                                    (min-b : :fixnum := 2)
                                    (max-b : :fixnum := 16)) => :void
  (using (a arena :- q4gpu-weight-arena)
    (let ((rev       (fx+ a.revision 1))
          (wmap      a.wmap)
          (fplan     a.fusion-plan)
          (flen      (vector-length a.fusion-plan))
          (reg?      (not (eq? mode 'mma-only)))
          (rn-glu?   (or (eq? mode 'ordered-spine-rmsnorm-all)
                         (eq? mode 'ordered-spine-rmsnorm-glu)))
          (rn-attn?  (eq? mode 'ordered-spine-rmsnorm-all)))
      (set! a.revision rev)
      (graph-tape-set-op-rewriter!
        tenc (list 'q4gpu mode min-b max-b rev)
        (lambda (i op B emit-tg! rem)
          (cond
            ((or (fx> B max-b) (fx< B min-b))
             ;; Keep `B = 2` `Q4_0` `LM-Head` fast-path even when `min-b = 3`!
             (if (and (fx= B 2) reg? (fx= (u32vector-ref op 0) +mg-op-lm-head-argmax+)
                      (fx= (u32vector-ref op 17) +q4gpu-wire-dtype+)
                      (fx>= a.p-rlm-m4 0) (fx>= a.p-argmax-red 0))
               (let ((bid (hash-get wmap (u32vector-ref op 9))))
                 (if (not bid) 0
                   (let* ((V (u32vector-ref op 25)) (K (u32vector-ref op 26)) (f0 (u32vector-ref op 33))
                          (nb (%cdiv V 32))
                          (b0 (u32vector-ref op 1)) (b2 (u32vector-ref op 3))
                          (b3 (u32vector-ref op 4)) (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6)))
                     (emit-tg! a.p-rlm-m4 nb 1 1 128 1 1
                               `((0 ,(%h-dev bid)) (1 ,(%h-dev b0)) (2 ,(%h-dev b2)) (3 ,(%h-dev b3)))
                               `((4 ,V) (5 ,K) (6 ,B) (7 ,f0) (8 ,nb)))
                     (emit-tg! a.p-argmax-red B 1 1 256 1 1
                               `((0 ,(%h-dev b2)) (1 ,(%h-dev b3)) (2 ,(%h-dev b4)) (3 ,(%h-dev b5)))
                               `((4 ,nb)))
                     1)))
               0))
            (else
             (let ((fp (and (fx>= i 0) (fx< i flen) (vector-ref fplan i))))
               (cond
                 ;; RFC-0005 Dim IV-B Fused `RMSNORM + GLU_LINEAR(Q4_0)` (2 ops -> 1)
                 ((and fp rn-glu? (fx>= rem 2) (eq? (vector-ref fp 0) 'rmsnorm-glu)
                       (%emit-rn-q4-glu! a emit-tg! (vector-ref fp 1) (vector-ref fp 2)
                                         (vector-ref fp 3) (vector-ref fp 4) (vector-ref fp 5)
                                         (vector-ref fp 6) (vector-ref fp 7) B
                                         (vector-ref fp 8) (vector-ref fp 9) mode))
                  2)
                 ;; RFC-0005 Dim IV-B Fused GDN Preamble `RMSNORM + Q4/Q4/CAT + F32/F32/CAT` (7 ops -> 3)
                 ((and fp rn-attn? (fx>= rem 7) (eq? (vector-ref fp 0) 'rmsnorm-gdn-pre)
                       (fx>= a.p-rn-f32-dual 0))
                  (let* ((bq0 (vector-ref fp 1)) (bq1 (vector-ref fp 2))
                         (w0  (vector-ref fp 3)) (w1  (vector-ref fp 4))
                         (xb  (vector-ref fp 5)) (wn  (vector-ref fp 6))
                         (yq  (vector-ref fp 7)) (yba (vector-ref fp 8))
                         (nq0 (vector-ref fp 9)) (nq1 (vector-ref fp 10))
                         (nf0 (vector-ref fp 11)) (nf1 (vector-ref fp 12))
                         (K   (vector-ref fp 13)) (eps (vector-ref fp 14))
                         (tq  (fx+ nq0 nq1)) (tf (fx+ nf0 nf1)))
                    (if (and (%emit-rn-q4-lin! a emit-tg! bq0 xb wn yq nq0 K B 0 tq eps mode)
                             (%emit-rn-q4-lin! a emit-tg! bq1 xb wn yq nq1 K B (fxarithmetic-shift-left nq0 1) tq eps mode))
                      (begin
                        (emit-tg! a.p-rn-f32-dual (%cdiv tf 4) (%cdiv B 4) 1 128 1 1
                                  `((0 ,(%h-w w0)) (1 ,(%h-w w1)) (2 ,(%h-dev xb)) (3 ,(%h-w wn)) (4 ,(%h-dev yba)))
                                  `((5 ,nf0) (6 ,nf1) (7 ,K) (8 ,B) (9 ,eps)))
                        7)
                      0)))
                 ;; RFC-0005 Dim IV-B Fused GQA Preamble `RMSNORM + Q + K + V` (4 ops -> 3)
                 ((and fp rn-attn? (fx>= rem 4) (eq? (vector-ref fp 0) 'rmsnorm-qkv))
                  (let* ((bq (vector-ref fp 1)) (bk (vector-ref fp 2)) (bv (vector-ref fp 3))
                         (xb (vector-ref fp 4)) (wn (vector-ref fp 5))
                         (yq (vector-ref fp 6)) (yk (vector-ref fp 7)) (yv (vector-ref fp 8))
                         (nq (vector-ref fp 9)) (nk (vector-ref fp 10)) (nv (vector-ref fp 11))
                         (K  (vector-ref fp 12)) (eps (vector-ref fp 13)))
                    (if (and (%emit-rn-q4-lin! a emit-tg! bq xb wn yq nq K B 0 0 eps mode)
                             (%emit-rn-q4-lin! a emit-tg! bk xb wn yk nk K B 0 0 eps mode)
                             (%emit-rn-q4-lin! a emit-tg! bv xb wn yv nv K B 0 0 eps mode))
                      4 0)))
                 ;; Fused Pattern 1: `LINEAR(Q4_0) + RESIDUAL_ADD(scale=1.0)`
                 ((and fp (fx>= rem 2) (eq? (vector-ref fp 0) 'lin-add)
                       (%emit-q4-lin! a emit-tg! (vector-ref fp 1) (vector-ref fp 2) (vector-ref fp 3)
                                      (vector-ref fp 4) (vector-ref fp 5) B 1 0 mode))
                  2)
                 ;; Fused Pattern 2: `LINEAR(Q4_0) + LINEAR(Q4_0) + PAIR_CONCAT` -> strided direct writes
                 ((and fp (fx>= rem 3) (eq? (vector-ref fp 0) 'q4-concat))
                  (let* ((b0 (vector-ref fp 1)) (b1 (vector-ref fp 2))
                         (xb (vector-ref fp 3)) (yb (vector-ref fp 4))
                         (N0 (vector-ref fp 5)) (N1 (vector-ref fp 6)) (K (vector-ref fp 7))
                         (tot (fx+ N0 N1)))
                    (if (and (%emit-q4-lin! a emit-tg! b0 xb yb N0 K B 0 tot mode)
                             (%emit-q4-lin! a emit-tg! b1 xb yb N1 K B (fxarithmetic-shift-left N0 1) tot mode))
                      3 0)))
                 ;; Fused Pattern 3: `LINEAR(F32,<=64) + LINEAR(F32,<=64) + PAIR_CONCAT`
                 ((and fp (fx>= rem 3) (eq? (vector-ref fp 0) 'f32-concat) (fx>= a.p-f32-dual 0))
                  (let* ((w0 (vector-ref fp 1)) (w1 (vector-ref fp 2))
                         (xb (vector-ref fp 3)) (yb (vector-ref fp 4))
                         (N0 (vector-ref fp 5)) (N1 (vector-ref fp 6)) (K (vector-ref fp 7))
                         (tot (fx+ N0 N1)))
                    (emit-tg! a.p-f32-dual (%cdiv tot 4) (%cdiv B 4) 1 128 1 1
                              `((0 ,(%h-w w0)) (1 ,(%h-w w1)) (2 ,(%h-dev xb)) (3 ,(%h-dev yb)))
                              `((4 ,N0) (5 ,N1) (6 ,K) (7 ,B)))
                    3))
                 ;; Single-op `Q4_0_GPU` dispatches (`LINEAR`, `GLU_LINEAR`, `LM_HEAD_ARGMAX`)
                 (else
                  (let ((k (u32vector-ref op 0)) (dt (u32vector-ref op 17)))
                    (if (not (fx= dt +q4gpu-wire-dtype+))
                      0
                      (cond
                        ((fx= k +mg-op-linear+)
                         (let* ((mult (let ((u3 (u32vector-ref op 28))) (if (fx> u3 0) u3 1)))
                                (eff-b (fx* B mult))
                                (bid (and (fx>= eff-b 1) (fx<= eff-b max-b)
                                          (hash-get wmap (u32vector-ref op 9)))))
                           (if (and bid (%emit-q4-lin! a emit-tg! bid (u32vector-ref op 1) (u32vector-ref op 2)
                                                       (u32vector-ref op 25) (u32vector-ref op 26)
                                                       eff-b (u32vector-ref op 27) 0 mode))
                             1 0)))
                        ((fx= k +mg-op-glu-linear+)
                         (let ((bg (hash-get wmap (u32vector-ref op 9)))
                               (bu (hash-get wmap (u32vector-ref op 10))))
                           (if (not (and bg bu (fx>= B 1)))
                             0
                             (let* ((N (u32vector-ref op 25)) (K (u32vector-ref op 26)) (act (u32vector-ref op 27))
                                    (nt32 (%cdiv N 32))
                                    (pso (cond ((and reg? (fx= B 1))  a.p-rglu-m1)
                                               ((and reg? (fx= B 2))  a.p-rglu-m2)
                                               ((and reg? (fx<= B 4)) a.p-rglu-m4)
                                               ((fx<= B 8)            a.p-glu-m8-f32)
                                               ((fx<= B 16)           a.p-glu-m16-f32)
                                               (else -1)))
                                    (bx  (if (fx> B 8) 256 128)))
                               (if (fx< pso 0) 0
                                 (begin
                                   (emit-tg! pso nt32 1 1 bx 1 1
                                             `((0 ,(%h-dev bg)) (1 ,(%h-dev bu))
                                               (2 ,(%h-dev (u32vector-ref op 1))) (3 ,(%h-dev (u32vector-ref op 2))))
                                             `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))
                                   1))))))
                        ((fx= k +mg-op-lm-head-argmax+)
                         (let* ((bid (hash-get wmap (u32vector-ref op 9)))
                                (pso (cond ((and reg? (fx= B 1))  a.p-rlm-m1)
                                           ((and reg? (fx<= B 4)) a.p-rlm-m4)
                                           ((fx<= B 8)            a.p-lm-m8-f32)
                                           ((fx<= B 16)           a.p-lm-m16-f32)
                                           (else -1))))
                           (if (not (and bid (fx>= pso 0) (fx>= a.p-argmax-red 0)))
                             0
                             (let* ((V (u32vector-ref op 25)) (K (u32vector-ref op 26)) (f0 (u32vector-ref op 33))
                                    (nb (%cdiv V 32))
                                    (b0 (u32vector-ref op 1)) (b2 (u32vector-ref op 3))
                                    (b3 (u32vector-ref op 4)) (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6)))
                               (emit-tg! pso nb 1 1 128 1 1
                                         `((0 ,(%h-dev bid)) (1 ,(%h-dev b0)) (2 ,(%h-dev b2)) (3 ,(%h-dev b3)))
                                         `((4 ,V) (5 ,K) (6 ,B) (7 ,f0) (8 ,nb)))
                               (emit-tg! a.p-argmax-red B 1 1 256 1 1
                                         `((0 ,(%h-dev b2)) (1 ,(%h-dev b3)) (2 ,(%h-dev b4)) (3 ,(%h-dev b5)))
                                         `((4 ,nb)))
                               1))))
                        (else 0)))))))))))
      (void))))

(def (q4gpu-arena-clear-rewriter! tenc) => :void
  (graph-tape-clear-op-rewriter! tenc)
  (void))

(def (q4gpu-arena-stats (arena : q4gpu-weight-arena)) => :list
  (using (a arena :- q4gpu-weight-arena)
    `((n-tensors       . ,a.n-tensors)
      (pack-mb         . ,(/ (exact->inexact a.pack-bytes) 1048576.0))
      (pack-ms         . ,a.pack-ms)
      (fused-add       . ,a.fused-add-n)
      (fused-q4cat     . ,a.fused-q4cat-n)
      (fused-f32cat    . ,a.fused-f32cat-n)
      (fused-rn-glu    . ,a.fused-rn-glu-n)
      (fused-rn-gdn    . ,a.fused-rn-gdn-n)
      (fused-rn-qkv    . ,a.fused-rn-qkv-n))))

(.def (Q4GpuWeightArena. self [AlgorithmEngineBase.])
  feature-name:        'q4-gpu-native-soa-weight-arena
  implementation-name: 'preswizzled-128b-aligned-q4gpu-ordered-spine-arena
  zero-ulp-exact?:     #t
  create:              q4gpu-arena-create
  install-rewriter!:   q4gpu-arena-install-rewriter!
  clear-rewriter!:     q4gpu-arena-clear-rewriter!
  stats:               q4gpu-arena-stats)
