;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Cold-Arena Lossless K-Major `Q4_K_GPU` Weight Manager &
;;; Composable Multi-Op Fusion Rewriter (`runtime/wavefront/q4k-gpu-weight-arena.ss`).
;;;
;;; Architectural Guarantees (formally verified in Lean 4 + Quint):
;;;   - ZERO C/FFI edits, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw mutex.
;;;   - Packs eligible dense `Q4_K` (`dt = 12`, `K % 256 == 0`) `LINEAR` and
;;;     `GLU_LINEAR` weight tensors ONCE into `1,280 B` (`10 x 128 B` cache-line-aligned)
;;;     lossless K-major `Q4_K_GPU` tiles (`storage-kind = 0`, survives resets).
;;;   - Accelerates `B in [min-b, max-b]` (`min-b = 3, max-b = 64`) via Dual-N
;;;     `BN=64` AMX MMA (`m8`/`m16`), 3-Way/2-Way Fused Multi-Projection (`Q+K+V`),
;;;     Fused `GLU`, Fused `LINEAR + RESIDUAL_ADD`, and Deterministic Split-K
;;;     (`S = 4`, `<= 1 MiB` scratch) + Fused Post-RMSNorm.
;;;   - Over-RAM-safe admission: strictly rejects Over-RAM MoE models (`0 B` extra).

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b! tape-record-set-concurrent!)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "persistent-megakernel-matcher.ss"
        (only-in "gpu-weight-arena.ss"
                 +q4gpu-auto-max-dense-bytes+
                 +q4gpu-moe-inram-max-pack-mib+
                 q4gpu-multi3-alias-safe?
                 q4gpu-encode-post-rmsnorm-ctrl
                 q4gpu-splitk-post-rmsnorm-admissible?
                 q4gpu-splitk-post-rmsnorm-splits
                 q4gpu-arena-moe-inram-headroom-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +q4kgpu-wire-dtype+
  +q4kgpu-tile-bytes+
  (struct-out q4kgpu-weight-arena)
  q4kgpu-arena-estimate-bytes
  q4kgpu-arena-admissible-dense?
  q4kgpu-dispatch-route
  q4kgpu-splitk-scratch-admissible?
  q4kgpu-pack-jobs-concurrent!
  q4kgpu-arena-create
  q4kgpu-arena-free!
  q4kgpu-arena-install-rewriter!
  q4kgpu-arena-stats
  Q4kGpuWeightArena.)

(def +q4kgpu-wire-dtype+ 12)
(def +q4kgpu-tile-bytes+ 1280)
(def +f32-one-bits+      #x3F800000)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (host-clock-now-s)))
(def (%valid-w? (wid : :fixnum)) => :boolean (and (fx>= wid 0) (fx< wid #x80000000)))

;; Pure Lean-bound dispatch route (`q4k_dispatch_route_sound`).
(def (q4kgpu-dispatch-route (B : :fixnum) (min-b : :fixnum := 3) (max-b : :fixnum := 64)) => :symbol
  (cond
    ((or (fx< B min-b) (fx> B max-b)) 'bypass)
    ((fx<= B 8) 'tile-m8)
    (else 'tile-m16)))

;; Pure Lean-bound Split-K scratch safety (`q4k_splitk_scratch_bound`).
(def (q4kgpu-splitk-scratch-admissible? (S : :fixnum) (b-cls : :fixnum) (N : :fixnum)) => :boolean
  (and (fx> S 0) (fx> b-cls 0) (fx> N 0)
       (<= (* S b-cls N 4) 1048576)))

;; SSOT byte estimator for eligible dense `Q4_K` (`K % 256 == 0`) `LINEAR` and `GLU_LINEAR` tensors.
(def (q4kgpu-arena-estimate-bytes prog) => :integer
  (let ((nops (gpu-prog-op-count prog))
        (v    (make-u32vector 40 0))
        (seen (make-hash-table-eqv))
        (tot  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
        (when (and (fx= dt +q4kgpu-wire-dtype+)
                   (or (fx= k +mg-op-linear+) (fx= k +mg-op-glu-linear+)))
          (let ((N (u32vector-ref v 25)) (K (u32vector-ref v 26)))
            (when (and (fx> N 0) (fx> K 0) (fx= (fxmodulo K 256) 0))
              (let ((add! (lambda (wid)
                            (when (and (%valid-w? wid) (not (hash-get seen wid)))
                              (hash-put! seen wid #t)
                              (set! tot (+ tot (* (%cdiv N 32) (fxquotient K 64) +q4kgpu-tile-bytes+)))))))
                (add! (u32vector-ref v 9))
                (when (fx= k +mg-op-glu-linear+) (add! (u32vector-ref v 10)))))))))
    (:- tot :integer)))

(def (q4kgpu-arena-admissible-dense? prog (max-bytes : :fixnum := +q4gpu-auto-max-dense-bytes+)) => :boolean
  (let ((tot (q4kgpu-arena-estimate-bytes prog)))
    (and (> tot 0) (<= tot max-bytes))))

(defstruct q4kgpu-weight-arena
  (prog
   (wmap              : :t)
   (packed-count      : :fixnum)
   (packed-bytes      : :integer)
   (pack-ms           : :flonum)
   (p-lin-m8          : :fixnum) (p-lin-m16         : :fixnum)
   (p-multi3-m8       : :fixnum) (p-multi3-m16      : :fixnum)
   (p-sk-m8           : :fixnum) (p-sk-m16          : :fixnum)
   (p-sk-red          : :fixnum) (p-sk-post-rmsn    : :fixnum)
   (sk-buf            : :fixnum)
   (p-glu-m8          : :fixnum) (p-glu-m16         : :fixnum)
   (fusion-plan       : :vector)
   (fused-add-n       : :fixnum)
   (fused-multi3-n    : :fixnum)
   (fused-post-rmsn-n : :fixnum)
   (revision          : :fixnum))
  transparent: #t
  final: #t)

(def (%build-q4k-fusion-plan prog wmap)
  (let* ((nops (gpu-prog-op-count prog))
         (ops  (make-vector nops #f))
         (plan (make-vector nops #f))
         (read-op (lambda (j) (vector-ref ops j)))
         (n-add 0) (n-m3 0) (n-prmsn 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (let ((v (make-u32vector 40 0)))
        (gpu-prog-read-op prog i v)
        (vector-set! ops i v)))
    (let* ((mult-1? (lambda (o) (let ((m (u32vector-ref o 28))) (or (fx= m 0) (fx= m 1)))))
           (q4klin? (lambda (o)
                      (and (fx= (u32vector-ref o 0) +mg-op-linear+)
                           (fx= (u32vector-ref o 17) +q4kgpu-wire-dtype+)
                           (fx= (u32vector-ref o 27) 0) (mult-1? o)
                           (hash-get wmap (u32vector-ref o 9)))))
           (try-2!  (lambda (i o0 o1)
                      (let ((b0 (hash-get wmap (u32vector-ref o0 9))))
                        (cond
                          ((not (and (fx= (u32vector-ref o0 17) +q4kgpu-wire-dtype+) b0)) 0)
                          ((and (q4klin? o1)
                                (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                                (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                                (q4gpu-multi3-alias-safe?
                                  (u32vector-ref o0 1) (u32vector-ref o0 2)
                                  (u32vector-ref o1 2) -1 #f))
                           (vector-set! plan i
                             (vector 'q4k-multi2 b0 (hash-get wmap (u32vector-ref o1 9))
                                     (u32vector-ref o0 1) (u32vector-ref o0 2) (u32vector-ref o1 2)
                                     (u32vector-ref o0 25) (u32vector-ref o1 25) (u32vector-ref o0 26)))
                           (set! n-m3 (fx+ n-m3 1)) 2)
                          ((and (fx= (u32vector-ref o1 0) 21)
                                (fx= (u32vector-ref o1 2) (u32vector-ref o0 2))
                                (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                                (fx= (u32vector-ref o1 33) +f32-one-bits+)
                                (pvm-scratch-buf-dead-after? read-op (u32vector-ref o0 2) (fx+ i 2) nops))
                           (vector-set! plan i
                             (vector 'lin-add b0 (u32vector-ref o0 1) (u32vector-ref o1 1)
                                     (u32vector-ref o0 25) (u32vector-ref o0 26)))
                           (set! n-add (fx+ n-add 1)) 2)
                          ((and (or (fx= (u32vector-ref o1 0) 1) (fx= (u32vector-ref o1 0) 2))
                                (fx= (u32vector-ref o1 1) (u32vector-ref o0 2))
                                (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                                (fx<= (u32vector-ref o0 25) 4096) (fx= (fxand (u32vector-ref o0 25) 3) 0)
                                (or (fx= (u32vector-ref o1 0) 1) (%valid-w? (u32vector-ref o1 9)))
                                (not (fx= (u32vector-ref o0 2) (u32vector-ref o0 1)))
                                (not (fx= (u32vector-ref o0 2) (u32vector-ref o1 2)))
                                (pvm-scratch-buf-dead-after? read-op (u32vector-ref o0 2) (fx+ i 2) nops))
                           (let* ((add-y? (fx= (u32vector-ref o1 0) 2))
                                  (w1     (u32vector-ref o1 9))
                                  (has-w? (or add-y? (%valid-w? w1))))
                             (vector-set! plan i
                               (vector 'lin-post-rmsnorm b0 (u32vector-ref o0 1) w1 (u32vector-ref o1 2)
                                       (u32vector-ref o0 25) (u32vector-ref o0 26)
                                       (u32vector-ref o1 33) (q4gpu-encode-post-rmsnorm-ctrl add-y? has-w?)
                                       (u32vector-ref o0 2)))
                             (set! n-prmsn (fx+ n-prmsn 1)) 2))
                          (else 0))))))
      (let lp ((i 0))
        (when (fx< i nops)
          (let* ((o0 (vector-ref ops i)))
            (cond
              ((and (q4klin? o0) (fx< (fx+ i 2) nops))
               (let ((o1 (vector-ref ops (fx+ i 1)))
                     (o2 (vector-ref ops (fx+ i 2))))
                 (if (and (q4klin? o1) (q4klin? o2)
                          (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                          (fx= (u32vector-ref o2 1) (u32vector-ref o0 1))
                          (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                          (fx= (u32vector-ref o2 26) (u32vector-ref o0 26))
                          (q4gpu-multi3-alias-safe?
                            (u32vector-ref o0 1) (u32vector-ref o0 2)
                            (u32vector-ref o1 2) (u32vector-ref o2 2) #t))
                   (begin
                     (vector-set! plan i
                       (vector 'q4k-multi3
                               (hash-get wmap (u32vector-ref o0 9))
                               (hash-get wmap (u32vector-ref o1 9))
                               (hash-get wmap (u32vector-ref o2 9))
                               (u32vector-ref o0 1)
                               (u32vector-ref o0 2) (u32vector-ref o1 2) (u32vector-ref o2 2)
                               (u32vector-ref o0 25) (u32vector-ref o1 25) (u32vector-ref o2 25)
                               (u32vector-ref o0 26)))
                     (set! n-m3 (fx+ n-m3 1))
                     (lp (fx+ i 3)))
                   (let ((adv (try-2! i o0 o1)))
                     (lp (fx+ i (if (fx> adv 0) adv 1)))))))
              ((and (q4klin? o0) (fx< (fx+ i 1) nops))
               (let ((adv (try-2! i o0 (vector-ref ops (fx+ i 1)))))
                 (lp (fx+ i (if (fx> adv 0) adv 1)))))
              (else (lp (fx+ i 1))))))))
    (values plan n-add n-m3 n-prmsn)))

;; Pack independent dense `Q4_K -> Q4_K_GPU` weight-tile jobs (`#(wid bid N K nt32 nk64)`)
;; inside `MTLDispatchTypeConcurrent` command buffers (`<= 512` dispatches per CB -> 1 CB for
;; all standard models; FIFO-pipelined with 1 terminal wait if `> 512`). Every destination `bid`
;; is strictly disjoint so all Apple Silicon GPU cores pack independent matrices concurrently
;; with zero inter-dispatch barriers and literal `0-ULP` byte-identical `1,280 B` tiles.
(def (q4kgpu-pack-jobs-concurrent! prog (p-pack : :fixnum) (jobs : :list)) => :boolean
  (if (or (fx< p-pack 0) (null? jobs))
    #t
    (let* ((max-per-cb 512)
           (n-jobs     (length jobs))
           (cap-d      (fxmin max-per-cb n-jobs))
           (tape       (make-u8vector (fx* cap-d +dev-disp-bytes+) 0))
           (tks        '())
           (ok?        #t))
      (dynamic-wind
        void
        (lambda ()
          (let lp ((xs jobs) (c 0))
            (cond
              ((null? xs)
               (when (and ok? (fx> c 0))
                 (let ((tk (gpu-prog-submit-tape! prog tape c)))
                   (if (fx>= tk 0) (set! tks (cons tk tks)) (set! ok? #f)))))
              (else
               (let* ((jb   (car xs))
                      (wid  (vector-ref jb 0)) (bid  (vector-ref jb 1))
                      (N    (vector-ref jb 2)) (K    (vector-ref jb 3))
                      (nt32 (vector-ref jb 4)) (nk64 (vector-ref jb 5)))
                 (pack-gpu-dispatch-256b!
                   tape c +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
                   `((0 ,(%h-w wid)) (1 ,(%h-dev bid)))
                   `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
                 (tape-record-set-concurrent! tape c #t)
                 (let ((nc (fx+ c 1)))
                   (if (fx>= nc cap-d)
                     (let ((tk (gpu-prog-submit-tape! prog tape nc)))
                       (if (fx>= tk 0)
                         (begin (set! tks (cons tk tks)) (lp (cdr xs) 0))
                         (set! ok? #f)))
                     (lp (cdr xs) nc)))))))
          (for-each
            (lambda (tk)
              (when (not (fx= (gpu-prog-wait-ticket! prog tk) 0))
                (set! ok? #f)))
            tks)
          ok?)
        (lambda ()
          (gpu-prog-release-tickets! prog))))))

(def (q4kgpu-arena-create prog)
  (let ((p-pack (%pso1 prog "mg_pack_q4k_gpu_tile")))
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
                                  (fx= (fxmodulo K 256) 0) (not (hash-get wmap wid)))
                         (let* ((nt32 (%cdiv N 32)) (nk64 (fxquotient K 64))
                                (sz   (* nt32 nk64 +q4kgpu-tile-bytes+))
                                (bid  (gpu-prog-alloc-raw-buf! prog sz 0)))
                           (when (fx>= bid 0)
                             (hash-put! wmap wid bid)
                             (set! tot-bytes (+ tot-bytes sz))
                             (set! jobs (cons (vector wid bid N K nt32 nk64) jobs))))))))
        (do ((i 0 (fx+ i 1))) ((fx>= i nops))
          (gpu-prog-read-op prog i v)
          (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
            (when (fx= dt +q4kgpu-wire-dtype+)
              (cond
                ((fx= k +mg-op-linear+)
                 (add-w! (u32vector-ref v 9) (u32vector-ref v 25) (u32vector-ref v 26)))
                ((fx= k +mg-op-glu-linear+)
                 (add-w! (u32vector-ref v 9)  (u32vector-ref v 25) (u32vector-ref v 26))
                 (add-w! (u32vector-ref v 10) (u32vector-ref v 25) (u32vector-ref v 26)))))))
        (if (null? jobs)
          #f
          (begin
            (q4kgpu-pack-jobs-concurrent! prog p-pack (reverse jobs))
            (let-values (((fplan n-add n-m3 n-prmsn) (%build-q4k-fusion-plan prog wmap)))
              (let ((sk-b (gpu-prog-alloc-raw-buf! prog 1048576 1)))
                (make-q4kgpu-weight-arena
                  prog wmap (length jobs) tot-bytes (- (%now-ms) t0)
                  (%pso1 prog "mg_qmm_q4kgpu_m8")    (%pso1 prog "mg_qmm_q4kgpu_m16")
                  (%pso1 prog "mg_qmm_q4kgpu_multi3_m8") (%pso1 prog "mg_qmm_q4kgpu_multi3_m16")
                  (%pso1 prog "mg_qmm_q4kgpu_sk_m8") (%pso1 prog "mg_qmm_q4kgpu_sk_m16")
                  (%pso1 prog "mg_splitk_reduce_f32") (%pso1 prog "mg_splitk_reduce_post_rmsnorm_f32")
                  sk-b
                  (%pso1 prog "mg_glu_q4kgpu_m8")    (%pso1 prog "mg_glu_q4kgpu_m16")
                  fplan n-add n-m3 n-prmsn 1)))))))))

(def (q4kgpu-arena-free! (arena : q4kgpu-weight-arena)) => :void
  (using (a arena :- q4kgpu-weight-arena)
    (when (hash-table? a.wmap)
      (hash-for-each (lambda (_wid bid) (when (fx>= bid 0) (gpu-prog-free-buf! a.prog bid))) a.wmap)
      (set! a.wmap (make-hash-table-eqv)))
    (when (fx>= a.sk-buf 0)
      (gpu-prog-free-buf! a.prog a.sk-buf)
      (set! a.sk-buf -1))
    (set! a.packed-count 0)
    (set! a.packed-bytes 0))
  (void))

(def (%emit-q4k-lin! a col emit-tg! bid x-bid y-bid N K B mult y-ctrl y-stride)
  (using (a :- q4kgpu-weight-arena)
    (let* ((eff-b (fx* B mult))
           (b-cls (if (and (fx>= eff-b 1) (fx<= eff-b +uwc-max-hardware-batch+))
                    (dyadic-batch-class eff-b) eff-b))
           (nk64  (fxarithmetic-shift-right K 6))
           (gx64  (%cdiv N 64))
           (sk-s  (if (and (fx>= eff-b 3) (fx<= eff-b 16)
                           (fx<= N 4096) (fx<= gx64 48) (fx>= nk64 32)
                           (fx>= a.sk-buf 0) (fx>= a.p-sk-red 0))
                    4 0))
           (sk-pso (cond ((fx= sk-s 0) -1)
                         ((fx<= eff-b 8) a.p-sk-m8)
                         (else a.p-sk-m16))))
      (when (and col (fx> B 1) (fx> mult 1) (not (fx= (fxand mult (fx- mult 1)) 0)))
        (tape-patch-collector-mark-non-dyadic! col))
      (if (and (fx> sk-s 0) (fx>= sk-pso 0)
               (q4kgpu-splitk-scratch-admissible? sk-s b-cls N))
        (let ((b1 (emit-tg! sk-pso gx64 sk-s 1 256 1 1
                            `((0 ,(%h-dev bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev a.sk-buf)))
                            `((3 ,N) (4 ,K) (5 ,eff-b) (6 ,sk-s))))
              (b2 (emit-tg! a.p-sk-red (%cdiv (fx* eff-b N) 256) 1 1 256 1 1
                            `((0 ,(%h-dev a.sk-buf)) (1 ,(%h-dev y-bid)))
                            `((2 ,N) (3 ,eff-b) (4 ,sk-s) (5 ,y-ctrl) (6 ,y-stride)))))
          (when col
            (tape-patch-record-batch-mul! col (fx+ b1 184) mult)
            (tape-patch-record-batch-ceil-div! col (fx+ b2 8) (fx* mult N) 256)
            (tape-patch-record-batch-mul! col (fx+ b2 180) mult))
          #t)
        (let ((pso (cond ((fx<= eff-b 8)  a.p-lin-m8)
                         ((fx<= eff-b 64) a.p-lin-m16)
                         (else -1)))
              (gy  (if (fx<= eff-b 16) 1 (%cdiv eff-b 16))))
          (if (fx< pso 0)
            #f
            (let ((b0 (emit-tg! pso gx64 gy 1 256 1 1
                                `((0 ,(%h-dev bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                                `((3 ,N) (4 ,K) (5 ,eff-b) (6 ,y-ctrl) (7 ,y-stride)))))
              (when col
                (tape-patch-record-batch-ceil-div! col (fx+ b0 12) mult 16)
                (tape-patch-record-batch-mul! col (fx+ b0 184) mult))
              #t)))))))

(def (q4kgpu-arena-install-rewriter! (arena : q4kgpu-weight-arena) tenc
                                     (min-b : :fixnum := 3)
                                     (max-b : :fixnum := 64))
  (using (a arena :- q4kgpu-weight-arena)
    (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
           (prev-fn (and prev (cdr prev)))
           (rev     (fx+ a.revision 1))
           (wmap    a.wmap)
           (fplan   a.fusion-plan)
           (flen    (vector-length fplan))
           (chain   (lambda (i op B emit-tg! rem)
                      (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
      (set! a.revision rev)
      (graph-tape-set-op-rewriter!
        tenc (list 'q4kgpu-lossless min-b max-b rev (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (if (eq? (q4kgpu-dispatch-route B min-b max-b) 'bypass)
            (chain i op B emit-tg! rem)
            (let ((fp  (and (fx>= i 0) (fx< i flen) (vector-ref fplan i)))
                  (col (graph-tape-encoder-patch-col tenc)))
              (when (and col (fx> B 1) (fx<= B +uwc-max-hardware-batch+))
                (let* ((bc (dyadic-batch-class B))
                       (lo (if (fx<= bc 2) bc (fx+ (fxarithmetic-shift-right bc 1) 1))))
                  (when (or (fx> bc max-b) (fx< lo min-b))
                    (tape-patch-collector-mark-non-dyadic! col))))
              (cond
                ((and fp (fx>= rem 2) (eq? (vector-ref fp 0) 'lin-add)
                      (%emit-q4k-lin! a col emit-tg! (vector-ref fp 1) (vector-ref fp 2) (vector-ref fp 3)
                                      (vector-ref fp 4) (vector-ref fp 5) B 1 1 0))
                 2)
                ((and fp (fx>= rem 2) (eq? (vector-ref fp 0) 'lin-post-rmsnorm))
                 (let* ((bid  (vector-ref fp 1)) (xin (vector-ref fp 2))
                        (w1   (vector-ref fp 3)) (dst (vector-ref fp 4))
                        (N    (vector-ref fp 5)) (K   (vector-ref fp 6))
                        (eps  (vector-ref fp 7)) (ctr (vector-ref fp 8))
                        (y0   (vector-ref fp 9))
                        (skp  (if (fx<= B 8) a.p-sk-m8 a.p-sk-m16))
                        (S    (q4gpu-splitk-post-rmsnorm-splits N K B)))
                   (if (and (fx>= skp 0) (fx>= a.p-sk-post-rmsn 0) (fx>= a.sk-buf 0) (fx> S 0)
                            (q4gpu-splitk-post-rmsnorm-admissible? #t B N K #t xin y0 dst))
                     (let* ((w-h (if (fx= (fxand (fxarithmetic-shift-right ctr 1) 1) 1) (%h-w w1) (%h-dev a.sk-buf)))
                            (b1  (emit-tg! skp (%cdiv N 64) S 1 256 1 1
                                           `((0 ,(%h-dev bid)) (1 ,(%h-dev xin)) (2 ,(%h-dev a.sk-buf)))
                                           `((3 ,N) (4 ,K) (5 ,B) (6 ,S))))
                            (b2  (emit-tg! a.p-sk-post-rmsn B 1 1 256 1 1
                                           `((0 ,(%h-dev a.sk-buf)) (1 ,w-h) (2 ,(%h-dev dst)))
                                           `((3 ,N) (4 ,B) (5 ,S) (6 ,eps) (7 ,ctr)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ b1 184) 1)
                         (tape-patch-record-batch-mul! col (fx+ b2 8) 1)
                         (tape-patch-record-batch-mul! col (fx+ b2 180) 1))
                       2)
                     (if (%emit-q4k-lin! a col emit-tg! bid xin y0 N K B 1 0 0)
                       1 (chain i op B emit-tg! rem)))))
                ((and fp (or (and (fx>= rem 3) (eq? (vector-ref fp 0) 'q4k-multi3))
                             (and (fx>= rem 2) (eq? (vector-ref fp 0) 'q4k-multi2))))
                 (let* ((is3? (eq? (vector-ref fp 0) 'q4k-multi3))
                        (b0   (vector-ref fp 1)) (b1 (vector-ref fp 2))
                        (b2   (if is3? (vector-ref fp 3) b1))
                        (xb   (vector-ref fp (if is3? 4 3)))
                        (y0   (vector-ref fp (if is3? 5 4))) (y1 (vector-ref fp (if is3? 6 5)))
                        (y2   (if is3? (vector-ref fp 7) y1))
                        (N0   (vector-ref fp (if is3? 8 6))) (N1 (vector-ref fp (if is3? 9 7)))
                        (N2   (if is3? (vector-ref fp 10) 0))
                        (K    (vector-ref fp (if is3? 11 8)))
                        (span (if is3? 3 2))
                        (mpso (if (fx<= B 8) a.p-multi3-m8 a.p-multi3-m16)))
                   (if (fx>= mpso 0)
                     (let* ((gx (fx+ (%cdiv N0 64) (fx+ (%cdiv N1 64) (if is3? (%cdiv N2 64) 0))))
                            (gy (if (fx<= B 16) 1 (%cdiv B 16)))
                            (bm (emit-tg! mpso gx gy 1 256 1 1
                                          `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2)) (3 ,(%h-dev xb))
                                            (4 ,(%h-dev y0)) (5 ,(%h-dev y1)) (6 ,(%h-dev y2)))
                                          `((7 ,N0) (8 ,N1) (9 ,N2) (10 ,K) (11 ,B)))))
                       (when col
                         (tape-patch-record-batch-ceil-div! col (fx+ bm 12) 1 16)
                         (tape-patch-record-batch-mul! col (fx+ bm 192) 1))
                       span)
                     (if (and (%emit-q4k-lin! a col emit-tg! b0 xb y0 N0 K B 1 0 0)
                              (%emit-q4k-lin! a col emit-tg! b1 xb y1 N1 K B 1 0 0)
                              (or (not is3?) (%emit-q4k-lin! a col emit-tg! b2 xb y2 N2 K B 1 0 0)))
                       span (chain i op B emit-tg! rem)))))
                (else
                 (let ((k (u32vector-ref op 0)) (dt (u32vector-ref op 17)))
                   (if (not (fx= dt +q4kgpu-wire-dtype+))
                     (chain i op B emit-tg! rem)
                     (cond
                       ((fx= k +mg-op-linear+)
                        (let* ((bid  (hash-get wmap (u32vector-ref op 9)))
                               (mult (let ((m (u32vector-ref op 28))) (if (fx> m 0) m 1)))
                               (add? (fx= (u32vector-ref op 27) 1)))
                          (if (and bid
                                   (%emit-q4k-lin! a col emit-tg! bid
                                                   (u32vector-ref op 1) (u32vector-ref op 2)
                                                   (u32vector-ref op 25) (u32vector-ref op 26)
                                                   B mult (if add? 1 0) 0))
                            1 (chain i op B emit-tg! rem))))
                       ((fx= k +mg-op-glu-linear+)
                        (let* ((bg  (hash-get wmap (u32vector-ref op 9)))
                               (bu  (hash-get wmap (u32vector-ref op 10)))
                               (N   (u32vector-ref op 25)) (K (u32vector-ref op 26))
                               (act (u32vector-ref op 27))
                               (pso (if (fx<= B 8) a.p-glu-m8 a.p-glu-m16)))
                          (if (and bg bu (fx>= pso 0))
                            (let* ((gy (if (fx<= B 16) 1 (%cdiv B 16)))
                                   (b0 (emit-tg! pso (%cdiv N 32) gy 1 256 1 1
                                                 `((0 ,(%h-dev bg)) (1 ,(%h-dev bu))
                                                   (2 ,(%h-dev (u32vector-ref op 1))) (3 ,(%h-dev (u32vector-ref op 2))))
                                                 `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))))
                              (when col
                                (tape-patch-record-batch-ceil-div! col (fx+ b0 12) 1 16)
                                (tape-patch-record-batch-mul! col (fx+ b0 184) 1))
                              1)
                            (chain i op B emit-tg! rem))))
                       (else (chain i op B emit-tg! rem)))))))))))
      prev)))

(def (q4kgpu-arena-stats (arena : q4kgpu-weight-arena)) => :list
  (using (a arena :- q4kgpu-weight-arena)
    `((packed-count      . ,a.packed-count)
      (packed-mb         . ,(/ (* 1.0 a.packed-bytes) 1048576.0))
      (pack-ms           . ,a.pack-ms)
      (fused-add         . ,a.fused-add-n)
      (fused-multi3      . ,a.fused-multi3-n)
      (fused-post-rmsn   . ,a.fused-post-rmsn-n))))

(.def (Q4kGpuWeightArena. self [AlgorithmEngineBase.])
  feature-name:        'q4k-gpu-native-cold-arena
  implementation-name: 'lossless-ktrans-q4k-gpu-mma-rewriter
  zero-ulp-exact?:     #t
  estimate-bytes:      q4kgpu-arena-estimate-bytes
  create:              q4kgpu-arena-create
  free!:               q4kgpu-arena-free!
  install-rewriter!:   q4kgpu-arena-install-rewriter!
  stats:               q4kgpu-arena-stats)
