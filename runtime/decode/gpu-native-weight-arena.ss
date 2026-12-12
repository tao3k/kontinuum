;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Cold-Arena `Q4_0_GPU` Weight Manager & Narrow-Batch Verify
;;; Op-Rewriter (`runtime/decode/gpu-native-weight-arena.ss`, ADR-0246 Campaign 2).
;;;
;;; Architectural Guarantees:
;;;   - ZERO C/FFI edits, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw locks.
;;;   - Packs eligible `Q4_0` `LINEAR` and `GLU_LINEAR` (`K % 64 == 0`) weight
;;;     tensors ONCE into cold-arena contiguous `1,152 B` (`9 x 128 B`, `0%` bloat)
;;;     `Q4_0_GPU` tiles (`storage-kind = 0`, survives resets).
;;;   - Runtime modes (all strictly FP32 `0-ULP` verified against sequential `B=1`):
;;;       `'vec-bi`  — `sA-half4` + `warp-xor` Batch-Invariant Vector-Tile (`B=2..8`)
;;;       `'mma-f32` — Linear-Coalesced FP32 `0-ULP` MMA (`B=5..16`)
;;;       `'hybrid`  — `B in {2..4}` Vector-Tile + `B in {5..16}` FP32 MMA (default!)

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
;; Auto-enable cold-arena `Q4_0_GPU` only for non-MoE dense models whose packed
;; `Q4_0` body fits strictly within `4.5 GiB` unified-memory safety budget.
(def +q4gpu-auto-max-dense-bytes+ (* 4608 1048576))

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
                    (or (fx= k +mg-op-linear+) (fx= k +mg-op-glu-linear+)))
               (let ((N (u32vector-ref v 25)) (K (u32vector-ref v 26)))
                 (when (and (fx> N 0) (fx> K 0) (fx= (fxmodulo K 64) 0))
                   (let ((add! (lambda (wid)
                                 (when (and (fx>= wid 0) (fx< wid #x80000000) (not (hash-get seen wid)))
                                   (hash-put! seen wid #t)
                                   (set! tot (+ tot (* (%cdiv N 32) (fxquotient K 64) +q4gpu-tile-bytes+)))))))
                     (add! (u32vector-ref v 9))
                     (when (fx= k +mg-op-glu-linear+) (add! (u32vector-ref v 10)))))))))
          (lp (fx+ i 1)))))))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

(defstruct q4gpu-weight-arena
  (prog
   wmap                   ;; hash-table: raw weight wid -> cold-arena bid
   (n-tensors     : :fixnum)
   (pack-bytes    : :fixnum)
   (pack-ms       : :flonum)
   (p-lin-m8-f32  : :fixnum)
   (p-lin-m16-f32 : :fixnum)
   (p-glu-m8-f32  : :fixnum)
   (p-glu-m16-f32 : :fixnum)
   (p-vlin-m4     : :fixnum)
   (p-vlin-m8     : :fixnum)
   (p-vglu-m4     : :fixnum)
   (p-vglu-m8     : :fixnum)
   (revision      : :fixnum))
  transparent: #t
  final: #t)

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
                       (when (and (fx>= wid 0) (fx< wid #x80000000)
                                  (fx> N 0) (fx> K 0) (fx= (fxmodulo K 64) 0)
                                  (not (hash-get wmap wid)))
                         (let* ((nt32 (%cdiv N 32))
                                (nk64 (fxquotient K 64))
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
                ((fx= k +mg-op-linear+)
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
                   (gpu-prog-wait-ticket! prog tk)
                   (gpu-prog-release-tickets! prog))))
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
                         (gpu-prog-wait-ticket! prog tk)
                         (gpu-prog-release-tickets! prog))
                       (lp (cdr xs) 0))
                     (lp (cdr xs) nc))))))))
        (make-q4gpu-weight-arena
          prog wmap (length jobs) tot-bytes (- (%now-ms) t0)
          (%pso1 prog "mg_qmm_q4gpu_m8")
          (%pso1 prog "mg_qmm_q4gpu_m16")
          (%pso1 prog "mg_glu_q4gpu_m8")
          (%pso1 prog "mg_glu_q4gpu_m16")
          (%pso1 prog "mg_qmm_q4vec_m4")
          (%pso1 prog "mg_qmm_q4vec_m8")
          (%pso1 prog "mg_glu_q4vec_m4")
          (%pso1 prog "mg_glu_q4vec_m8")
          1)))))

;; Install zero-overhead op-rewriter onto `tenc` (`mode` in `'(vec-bi mma-f32 hybrid)`).
(def (q4gpu-arena-install-rewriter! (arena : q4gpu-weight-arena) tenc
                                    (mode : :symbol := 'hybrid)
                                    (min-b : :fixnum := 2)
                                    (max-b : :fixnum := 16)) => :void
  (using (a arena :- q4gpu-weight-arena)
    (let ((rev (fx+ a.revision 1))
          (wmap a.wmap))
      (set! a.revision rev)
      (graph-tape-set-op-rewriter!
        tenc (list 'q4gpu mode min-b max-b rev)
        (lambda (_i op B emit-tg!)
          (if (or (fx< B min-b) (fx> B max-b))
            0
            (let ((k (u32vector-ref op 0))
                  (dt (u32vector-ref op 17)))
              (if (not (fx= dt +q4gpu-wire-dtype+))
                0
                (cond
                  ((fx= k +mg-op-linear+)
                   (let* ((mult (let ((u3 (u32vector-ref op 28))) (if (fx> u3 0) u3 1)))
                          (eff-b (fx* B mult))
                          (bid (and (fx>= eff-b 2) (fx<= eff-b max-b)
                                    (hash-get wmap (u32vector-ref op 9)))))
                     (if (not bid)
                       0
                       (let* ((N (u32vector-ref op 25)) (K (u32vector-ref op 26)) (add-y (u32vector-ref op 27))
                              (nt32 (%cdiv N 32))
                              (use-vec? (or (eq? mode 'vec-bi)
                                            (and (eq? mode 'hybrid) (fx<= eff-b 4))))
                              (pso (cond
                                     (use-vec? (cond ((fx<= eff-b 4) a.p-vlin-m4)
                                                     ((fx<= eff-b 8) a.p-vlin-m8)
                                                     (else -1)))
                                     ((fx<= eff-b 8)  a.p-lin-m8-f32)
                                     ((fx<= eff-b 16) a.p-lin-m16-f32)
                                     (else -1))))
                         (if (fx< pso 0)
                           0
                           (begin
                             (emit-tg! pso nt32 1 1 128 1 1
                                       `((0 ,(%h-dev bid))
                                         (1 ,(%h-dev (u32vector-ref op 1)))
                                         (2 ,(%h-dev (u32vector-ref op 2))))
                                       `((3 ,N) (4 ,K) (5 ,eff-b) (6 ,add-y)))
                             1))))))
                  ((fx= k +mg-op-glu-linear+)
                   (let ((bg (hash-get wmap (u32vector-ref op 9)))
                         (bu (hash-get wmap (u32vector-ref op 10))))
                     (if (not (and bg bu (fx>= B 2)))
                       0
                       (let* ((N (u32vector-ref op 25)) (K (u32vector-ref op 26)) (act (u32vector-ref op 27))
                              (nt32 (%cdiv N 32))
                              (use-vec? (or (eq? mode 'vec-bi)
                                            (and (eq? mode 'hybrid) (fx<= B 4))))
                              (pso (cond
                                     (use-vec? (cond ((fx<= B 4) a.p-vglu-m4)
                                                     ((fx<= B 8) a.p-vglu-m8)
                                                     (else -1)))
                                     ((fx<= B 8)  a.p-glu-m8-f32)
                                     ((fx<= B 16) a.p-glu-m16-f32)
                                     (else -1)))
                              (bx (if use-vec? 128 256)))
                         (if (fx< pso 0)
                           0
                           (begin
                             (emit-tg! pso nt32 1 1 bx 1 1
                                       `((0 ,(%h-dev bg)) (1 ,(%h-dev bu))
                                         (2 ,(%h-dev (u32vector-ref op 1)))
                                         (3 ,(%h-dev (u32vector-ref op 2))))
                                       `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))
                             1))))))
                  (else 0)))))))))
  (void))

(def (q4gpu-arena-clear-rewriter! tenc) => :void
  (graph-tape-clear-op-rewriter! tenc)
  (void))

(def (q4gpu-arena-stats (arena : q4gpu-weight-arena)) => :list
  (using (a arena :- q4gpu-weight-arena)
    `((n-tensors  . ,a.n-tensors)
      (pack-mb    . ,(/ (exact->inexact a.pack-bytes) 1048576.0))
      (pack-ms    . ,a.pack-ms))))

(.def (Q4GpuWeightArena. self [AlgorithmEngineBase.])
  feature-name:        'q4-gpu-native-soa-weight-arena
  implementation-name: 'preswizzled-128b-aligned-q4gpu-cold-arena
  zero-ulp-exact?:     #t
  create:              q4gpu-arena-create
  install-rewriter!:   q4gpu-arena-install-rewriter!
  clear-rewriter!:     q4gpu-arena-clear-rewriter!
  stats:               q4gpu-arena-stats)
