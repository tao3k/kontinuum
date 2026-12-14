;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme 5-Backend GPU Low-Rank Residual Bottleneck EAGLE-3 Self-Distiller
;;; (`runtime/decode/eagle-bottleneck-distiller.ss`, ADR-0246 Campaign P1-A).
;;;
;;; Solves the small-corpus open-domain cold-prose sample-complexity wall:
;;;   - Replaces `38.01M` full-rank parameters (`19.66M` `W_fc[H,3H]` alone!) with
;;;     a residual-skip bottleneck manifold (`R = n_q * hd = 256..512`, `~2.56M..6.16M`
;;;     params — `6x..15x` lower VC-dimension, `1.1..3.4 MiB` `Q4_0`, `< 8.5 MiB`
;;;     total runtime RAM, `< 0.2 ms/step` rollout, `100%` `0-ULP` target verify!).
;;;   - Reuses ALL existing 5-backend portable GPU distillation kernels (`eagle-distill-tiles.ss`)
;;;     with exact reverse-time Full-BPTT (`K = 1..4` depths), frozen target `W_lm`
;;;     shortlist KL+CE distillation, and fused FP32 AdamW.
;;;   - Exports validated `KEG3` binaries with `flags = +eagle-flag-lowrank-bottleneck+`.
;;;   - Strictly ZERO Python/PyTorch/MLX, ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import (only-in :std/misc/ports write-file-u8vector)
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss"
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "eagle-self-distiller.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-write-file-u8vector))

(export
  (struct-out eagle-bottleneck-distiller)
  eagle-bottleneck-workspace-bytes
  eagle-bottleneck-distiller-create
  eagle-bottleneck-distiller-destroy!
  eagle-bottleneck-distiller-set-shortlist!
  eagle-bottleneck-distiller-train-chunk!
  eagle-bottleneck-distiller-eval-chunk!
  eagle-bottleneck-distiller-eval-depths!
  eagle-bottleneck-distiller-export-keg3!
  eagle-bottleneck-distiller-stats
  EagleBottleneckDistiller.)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%u32-le (n : :fixnum)) => :u8vector (u32s->u8v-le (list n)))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))
(def (%pack-th! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-threads+ pso gx gy 1 bx 1 1 bufs imms))
(def (%submit-wait! prog tape cnt)
  (when (fx> cnt 0)
    (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
      (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))))

(def (%init-uniform-f32! (v : :f32vector) (scale : :flonum) (seed : :fixnum)) => :fixnum
  (let ((n (f32vector-length v)) (st seed))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) st)
      (set! st (fxand (fx+ (fx* st 1664525) 1013904223) #x7FFFFFFF))
      (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact st) 1073741824.0) 1.0) scale)))))

(defstruct eagle-lr-ttt-frame
  ((b-s-in    : :fixnum) (b-cat2    : :fixnum)
   (b-z0      : :fixnum) (b-zn0     : :fixnum) (b-qkv     : :fixnum)
   (b-attn    : :fixnum) (b-lse     : :fixnum) (b-z1      : :fixnum)
   (b-zn1     : :fixnum) (b-ffn-g   : :fixnum) (b-ffn-u   : :fixnum)
   (b-ffn-act : :fixnum) (b-z2      : :fixnum) (b-zn2     : :fixnum)
   (b-h-next  : :fixnum) (b-lm-dft  : :fixnum) (b-lm-tgt  : :fixnum)
   (b-d-lm-in : :fixnum)
   (b-rs      : :fixnum) (b-re      : :fixnum) (b-rz0     : :fixnum)
   (b-rffn    : :fixnum) (b-rup     : :fixnum) (b-rout    : :fixnum))
  transparent: #t final: #t)

(defstruct eagle-bottleneck-distiller
  (prog (taps : eagle-hidden-taps)
   (H : :fixnum) (R : :fixnum) (I-d : :fixnum)
   (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
   (kv-dim : :fixnum) (qkv-dim : :fixnum)
   (max-t : :fixnum) (k-sub : :fixnum)
   (eps-u32 : :fixnum) (rope-u32 : :fixnum)
   (workspace-bytes : :fixnum) (step-count : :fixnum) (destroyed? : :boolean)
   (owned-bids : :list)
   ;; Parameter quads `[W, G, M, V]`
   (p-g0 : :vector) (p-g1 : :vector) (p-g2 : :vector)
   (p-in : :vector) (p-wn-z0 : :vector) (p-qkv : :vector) (p-o : :vector)
   (p-wn-ffn : :vector) (p-gate : :vector) (p-up : :vector) (p-down : :vector)
   (p-wn-up : :vector) (p-out : :vector)
   (w-norm-out : :fixnum)
   ;; Shortlist `W_sub[k_sub, H]`
   (shortlist-ids-u32 : :u32vector) (shortlist-map : :t)
   (b-sub-ids : :fixnum) (b-w-sub : :fixnum)
   ;; Chunk inputs & prep scratch
   (b-h-lo : :fixnum) (b-h-mid : :fixnum) (b-h-hi : :fixnum)
   (b-lm-tgt-all : :fixnum) (b-tok-all : :fixnum) (b-emb-all : :fixnum)
   (b-g-in : :fixnum) (b-g-tmp : :fixnum) (b-emb-cur : :fixnum)
   (b-r0 : :fixnum) (b-r1 : :fixnum) (b-r2 : :fixnum)
   (b-log-dft : :fixnum) (b-log-tgt : :fixnum) (b-d-logits : :fixnum)
   (b-gold-idx : :fixnum) (b-metrics : :fixnum)
   ;; Per-depth saved frames
   (frames : :vector)
   ;; Shared backward scratch
   (b-d-carry : :fixnum) (b-d-h-next : :fixnum) (b-d-s-in : :fixnum)
   (b-d-zn2 : :fixnum) (b-d-z2 : :fixnum) (b-d-ffn-act : :fixnum)
   (b-d-ffn-g : :fixnum) (b-d-ffn-u : :fixnum) (b-d-zn1 : :fixnum)
   (b-d-z1 : :fixnum) (b-d-attn : :fixnum) (b-d-dot : :fixnum)
   (b-d-qkv : :fixnum) (b-d-zn0 : :fixnum) (b-d-z0 : :fixnum)
   (b-d-cat2 : :fixnum) (b-dw-rows : :fixnum) (b-dx-tmp : :fixnum)
   (b-opt-cfg : :fixnum) (b-opt-cfg-nw : :fixnum)
   ;; Pre-resolved PSOs
   (pso-gemm-nt : :fixnum) (pso-gemm-nn : :fixnum) (pso-gemm-tn : :fixnum)
   (pso-rms-fwd : :fixnum) (pso-rms-bwd : :fixnum) (pso-elem : :fixnum)
   (pso-rope : :fixnum) (pso-gqa-fwd : :fixnum) (pso-gqa-dq : :fixnum)
   (pso-gqa-dkv : :fixnum) (pso-glu-fwd : :fixnum) (pso-glu-bwd : :fixnum)
   (pso-gather : :fixnum) (pso-kl-grad : :fixnum) (pso-adamw : :fixnum) (pso-embed-b : :fixnum)
   (tape : :u8vector) (rb-metrics : :f32vector) (rb-gold-u32 : :u32vector))
  transparent: #t final: #t)

(def (eagle-bottleneck-workspace-bytes (H : :fixnum) (I-d : :fixnum := 512)
                                       (n-q : :fixnum := 2) (n-kv : :fixnum := 1) (hd : :fixnum := 128)
                                       (max-t : :fixnum := 64) (k-sub : :fixnum := 4096)) => :fixnum
  (let* ((R       (fx* n-q hd)) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ R (fx* 2 kv-dim)))
         (n-params (+ (* 3 H) (* R (* 2 H)) R (* qkv-dim R) (* R R)
                      R (* I-d R) (* I-d R) (* R I-d) R (* H R)))
         (opt-b    (* n-params 16))
         (wsub-b   (* k-sub H 4))
         (frame-b  (* +eagle-distill-max-ttt-depths+ max-t
                      (+ (* 7 H) (* 7 R) (* 3 I-d) qkv-dim n-q) 4))
         (shared-b (* max-t (+ (* 12 H) (* 8 R) (* 3 I-d) qkv-dim (* 3 k-sub)) 4)))
    (+ opt-b wsub-b frame-b shared-b (* H 16))))

(def (eagle-bottleneck-distiller-create prog
                                        I-d:        (I-d : :fixnum := 512)
                                        n-q:        (n-q : :fixnum := 2)
                                        n-kv:       (n-kv : :fixnum := 1)
                                        hd:         (hd : :fixnum := 128)
                                        max-t:      (max-t : :fixnum := 64)
                                        k-sub:      (k-sub : :fixnum := 4096)
                                        rope-theta: (rope-theta : :flonum := 1000000.0)
                                        seed:       (seed : :fixnum := 20260417))
  (let ((taps (discover-eagle-hidden-taps prog)))
    (if (not (eagle-hidden-taps-supported? taps))
      #f
      (let* ((H       (eagle-hidden-taps-hidden-dim taps))
             (V       (eagle-hidden-taps-vocab-size taps))
             (R       (fx* n-q hd)) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ R (fx* 2 kv-dim)))
             (eff-k   (fxmin V (fxmax 32 k-sub)))
             (ws-b    (eagle-bottleneck-workspace-bytes H I-d n-q n-kv hd max-t eff-k))
             (p-nt (%pso1 prog "mg_distill_gemm_nt"))   (p-nn (%pso1 prog "mg_distill_gemm_nn"))
             (p-tn (%pso1 prog "mg_distill_gemm_tn"))   (p-rf (%pso1 prog "mg_distill_rmsnorm_fwd"))
             (p-rb (%pso1 prog "mg_distill_rmsnorm_bwd")) (p-el (%pso1 prog "mg_distill_elem_op"))
             (p-rp (%pso1 prog "mg_distill_rope_qkv"))  (p-af (%pso1 prog "mg_distill_gqa_attn_fwd"))
             (p-dq (%pso1 prog "mg_distill_gqa_bwd_dq")) (p-dk (%pso1 prog "mg_distill_gqa_bwd_dkv"))
             (p-sf (%pso1 prog "mg_distill_swiglu_fwd")) (p-sb (%pso1 prog "mg_distill_swiglu_bwd"))
             (p-gt (%pso1 prog "mg_distill_gather_wlm_f32")) (p-kl (%pso1 prog "mg_distill_kl_loss_grad"))
             (p-ad (%pso1 prog "mg_distill_adamw_step")) (p-em (%pso1 prog "mg_embed_gather_b")))
        (if (or (> ws-b +eagle-distill-max-workspace-bytes+) (not (fx= hd 128))
                (fx< p-nt 0) (fx< p-nn 0) (fx< p-tn 0) (fx< p-rf 0) (fx< p-rb 0)
                (fx< p-el 0) (fx< p-rp 0) (fx< p-af 0) (fx< p-dq 0) (fx< p-dk 0)
                (fx< p-sf 0) (fx< p-sb 0) (fx< p-gt 0) (fx< p-kl 0) (fx< p-ad 0) (fx< p-em 0))
          #f
          (let-values (((norm-wid norm-dt eps-u32) (discover-eagle-output-norm prog taps)))
            (let* ((owned '())
                   (alloc! (lambda (nb)
                             (let ((bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 nb) 0)))
                               (when (fx>= bid 0) (set! owned (cons bid owned))) bid)))
                   (af (lambda (n) (alloc! (* n 4))))
                   (alloc-f32! (lambda (nelem init-v)
                                 (let ((bid (af nelem)))
                                   (when (and (fx>= bid 0) init-v) (gpu-prog-write-f32! prog bid 0 init-v nelem)) bid)))
                   (mk-param! (lambda (nelem init-v)
                                (let ((z (make-f32vector nelem 0.0)))
                                  (vector (alloc-f32! nelem init-v) (alloc-f32! nelem z)
                                          (alloc-f32! nelem z)      (alloc-f32! nelem z)))))
                   (st seed)
                   (rand-v (lambda (n sc)
                             (let ((v (make-f32vector n 0.0))) (set! st (%init-uniform-f32! v sc st)) v)))
                   (p-g0     (mk-param! H                (make-f32vector H 0.15)))
                   (p-g1     (mk-param! H                (make-f32vector H 0.25)))
                   (p-g2     (mk-param! H                (make-f32vector H 0.60)))
                   (p-in     (mk-param! (* R (* 2 H))    (rand-v (* R (* 2 H))    (fl/ 1.0 (flsqrt (exact->inexact (* 2 H)))))))
                   (p-wn-z0  (mk-param! R                (make-f32vector R 1.0)))
                   (p-qkv    (mk-param! (* qkv-dim R)    (rand-v (* qkv-dim R)    (fl/ 1.0 (flsqrt (exact->inexact R))))))
                   (p-o      (mk-param! (* R R)          (rand-v (* R R)          (fl/ 0.05 (flsqrt (exact->inexact R))))))
                   (p-wn-ffn (mk-param! R                (make-f32vector R 1.0)))
                   (p-gate   (mk-param! (* I-d R)        (rand-v (* I-d R)        (fl/ 1.0 (flsqrt (exact->inexact R))))))
                   (p-up     (mk-param! (* I-d R)        (rand-v (* I-d R)        (fl/ 1.0 (flsqrt (exact->inexact R))))))
                   (p-down   (mk-param! (* R I-d)        (rand-v (* R I-d)        (fl/ 0.05 (flsqrt (exact->inexact I-d))))))
                   (p-wn-up  (mk-param! R                (make-f32vector R 1.0)))
                   ;; Small residual up-projection init so step 0 starts cleanly on target manifold!
                   (p-out    (mk-param! (* H R)          (rand-v (* H R)          (fl/ 0.02 (flsqrt (exact->inexact R))))))
                   (w-nout   (alloc-f32! H (make-f32vector H 1.0)))
                   (b-sids   (af eff-k)) (b-wsub (af (* eff-k H)))
                   (frames (let ((fv (make-vector +eagle-distill-max-ttt-depths+ #f)))
                             (do ((k 0 (fx+ k 1))) ((fx>= k +eagle-distill-max-ttt-depths+) fv)
                               (vector-set! fv k
                                 (make-eagle-lr-ttt-frame
                                   (af (* max-t H)) (af (* max-t (* 2 H)))
                                   (af (* max-t R)) (af (* max-t R)) (af (* max-t qkv-dim))
                                   (af (* max-t R)) (af (* max-t n-q)) (af (* max-t R))
                                   (af (* max-t R)) (af (* max-t I-d)) (af (* max-t I-d))
                                   (af (* max-t I-d)) (af (* max-t R)) (af (* max-t R))
                                   (af (* max-t H)) (af (* max-t H)) (af (* max-t H))
                                   (af (* max-t H))
                                   (af max-t) (af max-t) (af max-t)
                                   (af max-t) (af max-t) (af max-t))))))
                   (tape (make-u8vector (* 112 +dev-disp-bytes+) 0))
                   (rt-u32 (f32->u32-bits rope-theta)))
              (when (fx>= norm-wid 0)
                (gpu-prog-write-u32! prog b-sids 0 (u32vector 0) 1)
                (%pack-tg! tape 0 p-gt (%cdiv H 256) 1 256
                  `((0 ,(%h-w norm-wid)) (1 ,(%h-dev b-sids)) (2 ,(%h-dev w-nout)))
                  `((3 ,(%u32-le 1)) (4 ,(%u32-le H)) (5 ,(%u32-le norm-dt))))
                (%submit-wait! prog tape 1))
              (let ((d (make-eagle-bottleneck-distiller
                         prog taps H R I-d n-q n-kv hd kv-dim qkv-dim max-t eff-k
                         eps-u32 rt-u32 ws-b 0 #f owned
                         p-g0 p-g1 p-g2 p-in p-wn-z0 p-qkv p-o p-wn-ffn p-gate p-up p-down p-wn-up p-out w-nout
                         (make-u32vector eff-k 0) (make-hash-table-eqv) b-sids b-wsub
                         (af (* max-t H)) (af (* max-t H)) (af (* max-t H))
                         (af (* max-t H)) (af max-t) (af (* max-t H))
                         (af (* max-t H)) (af (* max-t H)) (af (* max-t H))
                         (af max-t) (af max-t) (af max-t)
                         (af (* max-t eff-k)) (af (* max-t eff-k)) (af (* max-t eff-k))
                         (af max-t) (af (* max-t 4))
                         frames
                         (af (* max-t H)) (af (* max-t H)) (af (* max-t H))
                         (af (* max-t R)) (af (* max-t R)) (af (* max-t I-d))
                         (af (* max-t I-d)) (af (* max-t I-d)) (af (* max-t R))
                         (af (* max-t R)) (af (* max-t R)) (af (* max-t n-q))
                         (af (* max-t qkv-dim)) (af (* max-t R)) (af (* max-t R))
                         (af (* max-t (* 2 H))) (af (* max-t H)) (af (* max-t H))
                         (af 8) (af 8)
                         p-nt p-nn p-tn p-rf p-rb p-el p-rp p-af p-dq p-dk p-sf p-sb p-gt p-kl p-ad p-em
                         tape (make-f32vector (* max-t 4) 0.0) (make-u32vector max-t 0))))
                (let ((def-ids (make-u32vector eff-k 0)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i eff-k)) (u32vector-set! def-ids i i))
                  (eagle-bottleneck-distiller-set-shortlist! d def-ids))
                d))))))))

(def (eagle-bottleneck-distiller-destroy! (dist : eagle-bottleneck-distiller)) => :void
  (using (d dist :- eagle-bottleneck-distiller)
    (unless d.destroyed?
      (set! d.destroyed? #t)
      (for-each (lambda (bid) (when (fx>= bid 0) (gpu-prog-free-buf! d.prog bid))) d.owned-bids)
      (set! d.owned-bids '()))) (void))

(def (eagle-bottleneck-distiller-set-shortlist! (dist : eagle-bottleneck-distiller) (ids-u32 : :u32vector)) => :fixnum
  (using (d dist :- eagle-bottleneck-distiller)
    (let* ((V (eagle-hidden-taps-vocab-size d.taps)) (n (fxmin d.k-sub (u32vector-length ids-u32)))
           (mp (make-hash-table-eqv)) (dst d.shortlist-ids-u32))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let ((tid (fxmin (fx- V 1) (u32vector-ref ids-u32 i))))
          (u32vector-set! dst i tid) (hash-put! mp tid i)))
      (do ((i n (fx+ i 1))) ((fx>= i d.k-sub)) (u32vector-set! dst i 0))
      (set! d.shortlist-map mp)
      (gpu-prog-write-u32! d.prog d.b-sub-ids 0 dst d.k-sub)
      (%pack-tg! d.tape 0 d.pso-gather (%cdiv d.H 256) d.k-sub 256
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid d.taps))) (1 ,(%h-dev d.b-sub-ids)) (2 ,(%h-dev d.b-w-sub)))
        `((3 ,(%u32-le d.k-sub)) (4 ,(%u32-le d.H)) (5 ,(%u32-le (eagle-hidden-taps-lm-dtype d.taps)))))
      (%submit-wait! d.prog d.tape 1) n)))

;; ---------------------------------------------------------------------------
;; Forward, Analytic Reverse-Time BPTT Backward, and AdamW
;; ---------------------------------------------------------------------------

(def (%emit-gemm! tape ci pso A B Y M N K add-y)
  (%pack-tg! tape ci pso (%cdiv N 32) (%cdiv M 32) 64
    `((0 ,(%h-dev A)) (1 ,(%h-dev B)) (2 ,(%h-dev Y)))
    `((3 ,(%u32-le M)) (4 ,(%u32-le N)) (5 ,(%u32-le K)) (6 ,(%u32-le add-y)))) (fx+ ci 1))

(def (%emit-rms-fwd! tape ci pso X W Y r-out T H out-st out-off eps-u8 has-w)
  (%pack-tg! tape ci pso T 1 256
    `((0 ,(%h-dev X)) (1 ,(%h-dev W)) (2 ,(%h-dev Y)) (3 ,(%h-dev r-out)))
    `((4 ,(%u32-le T)) (5 ,(%u32-le H)) (6 ,(%u32-le out-st)) (7 ,(%u32-le out-off))
      (8 ,eps-u8) (9 ,(%u32-le has-w)))) (fx+ ci 1))

(def (%emit-rms-bwd! tape ci pso X W dY r-in dX dw-rows T H dy-st dy-off has-w add-dx)
  (%pack-tg! tape ci pso T 1 256
    `((0 ,(%h-dev X)) (1 ,(%h-dev W)) (2 ,(%h-dev dY)) (3 ,(%h-dev r-in))
      (4 ,(%h-dev dX)) (5 ,(%h-dev dw-rows)))
    `((6 ,(%u32-le T)) (7 ,(%u32-le H)) (8 ,(%u32-le dy-st)) (9 ,(%u32-le dy-off))
      (10 ,(%u32-le has-w)) (11 ,(%u32-le add-dx)))) (fx+ ci 1))

(def (%emit-elem! tape ci pso A B dst N T mode scale-fl)
  (%pack-tg! tape ci pso (%cdiv N 256) 1 256
    `((0 ,(%h-dev A)) (1 ,(%h-dev B)) (2 ,(%h-dev dst)))
    `((3 ,(%u32-le N)) (4 ,(%u32-le T)) (5 ,(%u32-le mode)) (6 ,(f32->u8v-le scale-fl)))) (fx+ ci 1))

(def (%lr-prepare-chunk-gpu! (d : eagle-bottleneck-distiller) (ch : eagle-distill-chunk)) => :fixnum
  (let* ((L (fxmin d.max-t (eagle-distill-chunk-len ch))) (H d.H) (nH (* L H))
         (eps (%u32-le d.eps-u32)) (t d.tape) (ci 0))
    (gpu-prog-write-f32! d.prog d.b-h-lo       0 (eagle-distill-chunk-h-lo ch)  nH)
    (gpu-prog-write-f32! d.prog d.b-h-mid      0 (eagle-distill-chunk-h-mid ch) nH)
    (gpu-prog-write-f32! d.prog d.b-h-hi       0 (eagle-distill-chunk-h-hi ch)  nH)
    (gpu-prog-write-f32! d.prog d.b-lm-tgt-all 0 (eagle-distill-chunk-lm-in ch) nH)
    (gpu-prog-write-u32! d.prog d.b-tok-all    0 (eagle-distill-chunk-tok-ids ch) L)
    (%pack-th! t ci d.pso-embed-b H L 256
      `((0 ,(%h-w (eagle-hidden-taps-embed-wid d.taps))) (1 ,(%h-dev d.b-emb-all)) (2 ,(%h-dev d.b-tok-all)))
      `((3 ,(%u32-le L)) (4 ,(%u32-le H)) (5 ,(%u32-le (eagle-hidden-taps-embed-dtype d.taps)))
        (6 ,(%u32-le 1)) (7 ,(%u32-le (eagle-hidden-taps-embed-scale d.taps)))))
    (set! ci (fx+ ci 1))
    ;; Learned per-channel 3-depth residual blend: `b_g_in = g0*n(h_lo) + g1*n(h_mid) + g2*n(h_hi)`
    (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-h-lo  (vector-ref d.p-g0 0) d.b-g-in  d.b-r0 L H H 0 eps 1))
    (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-h-mid (vector-ref d.p-g1 0) d.b-g-tmp d.b-r1 L H H 0 eps 1))
    (set! ci (%emit-elem!    t ci d.pso-elem    d.b-g-tmp d.b-g-tmp             d.b-g-in  nH 1 1 1.0))
    (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-h-hi  (vector-ref d.p-g2 0) d.b-g-tmp d.b-r2 L H H 0 eps 1))
    (set! ci (%emit-elem!    t ci d.pso-elem    d.b-g-tmp d.b-g-tmp             d.b-g-in  nH 1 1 1.0))
    (%submit-wait! d.prog t ci)
    L))

(def (%lr-forward-depth! (d : eagle-bottleneck-distiller) (ch : eagle-distill-chunk)
                         (k : :fixnum) (L : :fixnum) (need-grad? : :boolean)
                         (temp : :flonum) (w-kl : :flonum) (w-ce : :flonum) (w-feat : :flonum))
  (let* ((fr   (:- (vector-ref d.frames k) eagle-lr-ttt-frame))
         (H d.H) (R d.R) (I-d d.I-d) (qkvd d.qkv-dim) (ks d.k-sub)
         (eps (%u32-le d.eps-u32)) (rt (%u32-le d.rope-u32))
         (sc  (%u32-le (eagle-hidden-taps-lm-softcap d.taps)))
         (t d.tape) (toks (eagle-distill-chunk-tok-ids ch)) (mp d.shortlist-map)
         (gbuf d.rb-gold-u32) (ci 0)
         (src-s (if (fx= k 0) d.b-g-in
                  (eagle-lr-ttt-frame-b-h-next (:- (vector-ref d.frames (fx- k 1)) eagle-lr-ttt-frame))))
         (sh-off (* (fx+ k 1) H 4)) (sz-lh (* L H 4)))
    (do ((i 0 (fx+ i 1))) ((fx>= i L))
      (let ((idx (hash-get mp (u32vector-ref toks (fx+ i (fx+ k 2))))))
        (u32vector-set! gbuf i (if idx (:- idx :fixnum) ks))))
    (gpu-prog-write-u32! d.prog d.b-gold-idx 0 gbuf L)
    (using (f fr :- eagle-lr-ttt-frame)
      (gpu-prog-copy-buf! d.prog src-s          0      d.prog f.b-s-in    0 sz-lh)
      (gpu-prog-copy-buf! d.prog d.b-emb-all    sh-off d.prog d.b-emb-cur 0 sz-lh)
      (gpu-prog-copy-buf! d.prog d.b-lm-tgt-all sh-off d.prog f.b-lm-tgt  0 sz-lh)
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-s-in    d.w-norm-out f.b-cat2 f.b-rs L H (fx* 2 H) 0 eps 0))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-emb-cur d.w-norm-out f.b-cat2 f.b-re L H (fx* 2 H) H eps 0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-cat2 (vector-ref d.p-in 0) f.b-z0 L R (fx* 2 H) 0))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-z0 (vector-ref d.p-wn-z0 0) f.b-zn0 f.b-rz0 L R R 0 eps 1))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-zn0 (vector-ref d.p-qkv 0) f.b-qkv L qkvd R 0))
      (%pack-tg! t ci d.pso-rope (fx+ d.n-q d.n-kv) L 128
        `((0 ,(%h-dev f.b-qkv)))
        `((1 ,(%u32-le L)) (2 ,(%u32-le d.n-q)) (3 ,(%u32-le d.n-kv)) (4 ,(%u32-le d.hd))
          (5 ,(%u32-le k)) (6 ,rt) (7 ,(f32->u8v-le 1.0))))
      (set! ci (fx+ ci 1))
      (%pack-tg! t ci d.pso-gqa-fwd d.n-q L 128
        `((0 ,(%h-dev f.b-qkv)) (1 ,(%h-dev f.b-attn)) (2 ,(%h-dev f.b-lse)))
        `((3 ,(%u32-le L)) (4 ,(%u32-le d.n-q)) (5 ,(%u32-le d.n-kv)) (6 ,(%u32-le d.hd))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-elem!    t ci d.pso-elem f.b-z0 f.b-z0 f.b-z1 (* L R) 1 4 1.0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-attn (vector-ref d.p-o 0) f.b-z1 L R R 1))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-z1 (vector-ref d.p-wn-ffn 0) f.b-zn1 f.b-rffn L R R 0 eps 1))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-zn1 (vector-ref d.p-gate 0) f.b-ffn-g L I-d R 0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-zn1 (vector-ref d.p-up   0) f.b-ffn-u L I-d R 0))
      (%pack-tg! t ci d.pso-glu-fwd (%cdiv (* L I-d) 256) 1 256
        `((0 ,(%h-dev f.b-ffn-g)) (1 ,(%h-dev f.b-ffn-u)) (2 ,(%h-dev f.b-ffn-act)))
        `((3 ,(%u32-le (* L I-d)))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-elem!    t ci d.pso-elem f.b-z1 f.b-z1 f.b-z2 (* L R) 1 4 1.0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-ffn-act (vector-ref d.p-down 0) f.b-z2 L R I-d 1))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-z2 (vector-ref d.p-wn-up 0) f.b-zn2 f.b-rup L R R 0 eps 1))
      (set! ci (%emit-elem!    t ci d.pso-elem f.b-s-in f.b-s-in f.b-h-next (* L H) 1 4 1.0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-zn2 (vector-ref d.p-out 0) f.b-h-next L H R 1))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-h-next d.w-norm-out f.b-lm-dft f.b-rout L H H 0 eps 1))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-lm-dft d.b-w-sub d.b-log-dft L ks H 0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-lm-tgt d.b-w-sub d.b-log-tgt L ks H 0))
      (%pack-tg! t ci d.pso-kl-grad L 1 256
        `((0 ,(%h-dev d.b-log-dft)) (1 ,(%h-dev d.b-log-tgt)) (2 ,(%h-dev d.b-gold-idx))
          (3 ,(%h-dev d.b-d-logits)) (4 ,(%h-dev d.b-metrics)))
        `((5 ,(%u32-le L)) (6 ,(%u32-le ks)) (7 ,(f32->u8v-le temp))
          (8 ,(f32->u8v-le w-kl)) (9 ,(f32->u8v-le w-ce)) (10 ,sc)))
      (set! ci (fx+ ci 1))
      (when need-grad?
        (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-logits d.b-w-sub f.b-d-lm-in L H ks 0))
        (when (fl> w-feat 0.0)
          (set! ci (%emit-elem! t ci d.pso-elem f.b-lm-dft f.b-lm-tgt f.b-d-lm-in
                                (* L H) 1 3 (fl/ w-feat (exact->inexact (* L H)))))))
      (%submit-wait! d.prog t ci))
    (gpu-prog-read-f32! d.prog d.b-metrics 0 d.rb-metrics (* L 4))
    (let lp ((i 0) (sk 0.0) (scv 0.0) (s1 0.0) (s3 0.0))
      (if (fx>= i L) (values sk scv s1 s3 L)
        (let ((mb (fx* i 4)))
          (lp (fx+ i 1) (fl+ sk (f32vector-ref d.rb-metrics mb))
              (fl+ scv (f32vector-ref d.rb-metrics (fx+ mb 1)))
              (fl+ s1  (f32vector-ref d.rb-metrics (fx+ mb 2)))
              (fl+ s3  (f32vector-ref d.rb-metrics (fx+ mb 3)))))))))

(def (%lr-backward-depth! (d : eagle-bottleneck-distiller) (k : :fixnum) (L : :fixnum) (carry-L : :fixnum)) => :void
  (let* ((fr (:- (vector-ref d.frames k) eagle-lr-ttt-frame))
         (H d.H) (R d.R) (I-d d.I-d) (qkvd d.qkv-dim) (rt (%u32-le d.rope-u32))
         (t d.tape) (ci 0))
    (using (f fr :- eagle-lr-ttt-frame)
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-h-next d.w-norm-out f.b-d-lm-in f.b-rout
                               d.b-d-h-next d.b-dw-rows L H H 0 1 0))
      (when (fx> carry-L 0)
        (set! ci (%emit-elem! t ci d.pso-elem d.b-d-carry d.b-d-carry d.b-d-h-next (* carry-L H) 1 1 1.0)))
      ;; Residual skip `h_next = s_in + W_out(zn2)`
      (set! ci (%emit-elem! t ci d.pso-elem d.b-d-h-next d.b-d-h-next d.b-d-s-in (* L H) 1 4 1.0))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-h-next f.b-zn2 (vector-ref d.p-out 1) H R L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-h-next (vector-ref d.p-out 0) d.b-d-zn2 L R H 0))
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-z2 (vector-ref d.p-wn-up 0) d.b-d-zn2 f.b-rup
                               d.b-d-z2 d.b-dw-rows L R R 0 1 0))
      (set! ci (%emit-elem! t ci d.pso-elem d.b-dw-rows d.b-dw-rows (vector-ref d.p-wn-up 1) R L 2 1.0))
      ;; SwiGLU FFN in bottleneck `R`: `z2 = z1 + W_down(ffn_act)`
      (set! ci (%emit-elem! t ci d.pso-elem d.b-d-z2 d.b-d-z2 d.b-d-z1 (* L R) 1 4 1.0))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-z2 f.b-ffn-act (vector-ref d.p-down 1) R I-d L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-z2 (vector-ref d.p-down 0) d.b-d-ffn-act L I-d R 0))
      (%pack-tg! t ci d.pso-glu-bwd (%cdiv (* L I-d) 256) 1 256
        `((0 ,(%h-dev f.b-ffn-g)) (1 ,(%h-dev f.b-ffn-u)) (2 ,(%h-dev d.b-d-ffn-act))
          (3 ,(%h-dev d.b-d-ffn-g)) (4 ,(%h-dev d.b-d-ffn-u)))
        `((5 ,(%u32-le (* L I-d)))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-ffn-g f.b-zn1 (vector-ref d.p-gate 1) I-d R L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-ffn-u f.b-zn1 (vector-ref d.p-up   1) I-d R L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-ffn-g (vector-ref d.p-gate 0) d.b-d-zn1 L R I-d 0))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-ffn-u (vector-ref d.p-up   0) d.b-d-zn1 L R I-d 1))
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-z1 (vector-ref d.p-wn-ffn 0) d.b-d-zn1 f.b-rffn
                               d.b-d-z1 d.b-dw-rows L R R 0 1 1))
      (set! ci (%emit-elem! t ci d.pso-elem d.b-dw-rows d.b-dw-rows (vector-ref d.p-wn-ffn 1) R L 2 1.0))
      ;; Causal GQA in bottleneck `R`: `z1 = z0 + W_o(attn)`
      (set! ci (%emit-elem! t ci d.pso-elem d.b-d-z1 d.b-d-z1 d.b-d-z0 (* L R) 1 4 1.0))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-z1 f.b-attn (vector-ref d.p-o 1) R R L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-z1 (vector-ref d.p-o 0) d.b-d-attn L R R 0))
      (%pack-tg! t ci d.pso-gqa-dq d.n-q L 128
        `((0 ,(%h-dev f.b-qkv)) (1 ,(%h-dev f.b-attn)) (2 ,(%h-dev d.b-d-attn)) (3 ,(%h-dev f.b-lse))
          (4 ,(%h-dev d.b-d-qkv)) (5 ,(%h-dev d.b-d-dot)))
        `((6 ,(%u32-le L)) (7 ,(%u32-le d.n-q)) (8 ,(%u32-le d.n-kv)) (9 ,(%u32-le d.hd))))
      (set! ci (fx+ ci 1))
      (%pack-tg! t ci d.pso-gqa-dkv d.n-kv L 128
        `((0 ,(%h-dev f.b-qkv)) (1 ,(%h-dev d.b-d-attn)) (2 ,(%h-dev f.b-lse)) (3 ,(%h-dev d.b-d-dot))
          (4 ,(%h-dev d.b-d-qkv)))
        `((5 ,(%u32-le L)) (6 ,(%u32-le d.n-q)) (7 ,(%u32-le d.n-kv)) (8 ,(%u32-le d.hd))))
      (set! ci (fx+ ci 1))
      (%pack-tg! t ci d.pso-rope (fx+ d.n-q d.n-kv) L 128
        `((0 ,(%h-dev d.b-d-qkv)))
        `((1 ,(%u32-le L)) (2 ,(%u32-le d.n-q)) (3 ,(%u32-le d.n-kv)) (4 ,(%u32-le d.hd))
          (5 ,(%u32-le k)) (6 ,rt) (7 ,(f32->u8v-le -1.0))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-qkv f.b-zn0 (vector-ref d.p-qkv 1) qkvd R L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-qkv (vector-ref d.p-qkv 0) d.b-d-zn0 L R qkvd 0))
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-z0 (vector-ref d.p-wn-z0 0) d.b-d-zn0 f.b-rz0
                               d.b-d-z0 d.b-dw-rows L R R 0 1 1))
      (set! ci (%emit-elem! t ci d.pso-elem d.b-dw-rows d.b-dw-rows (vector-ref d.p-wn-z0 1) R L 2 1.0))
      ;; Down-projection `z0 = cat2 @ W_in^T` -> `d_s_in`
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-z0 f.b-cat2 (vector-ref d.p-in 1) R (fx* 2 H) L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-z0 (vector-ref d.p-in 0) d.b-d-cat2 L (fx* 2 H) R 0))
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-s-in d.w-norm-out d.b-d-cat2 f.b-rs
                               d.b-d-s-in d.b-dw-rows L H (fx* 2 H) 0 0 1))
      (if (fx= k 0)
        (begin
          (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd d.b-h-lo  (vector-ref d.p-g0 0) d.b-d-s-in d.b-r0 d.b-dx-tmp d.b-dw-rows L H H 0 1 0))
          (set! ci (%emit-elem!    t ci d.pso-elem    d.b-dw-rows d.b-dw-rows (vector-ref d.p-g0 1) H L 2 1.0))
          (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd d.b-h-mid (vector-ref d.p-g1 0) d.b-d-s-in d.b-r1 d.b-dx-tmp d.b-dw-rows L H H 0 1 0))
          (set! ci (%emit-elem!    t ci d.pso-elem    d.b-dw-rows d.b-dw-rows (vector-ref d.p-g1 1) H L 2 1.0))
          (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd d.b-h-hi  (vector-ref d.p-g2 0) d.b-d-s-in d.b-r2 d.b-dx-tmp d.b-dw-rows L H H 0 1 0))
          (set! ci (%emit-elem!    t ci d.pso-elem    d.b-dw-rows d.b-dw-rows (vector-ref d.p-g2 1) H L 2 1.0)))
        (set! ci (%emit-elem! t ci d.pso-elem d.b-d-s-in d.b-d-s-in d.b-d-carry (* L H) 1 4 1.0)))
      (%submit-wait! d.prog t ci))) (void))

(def (%lr-apply-adamw! (d : eagle-bottleneck-distiller) (lr : :flonum) (wd : :flonum) (clip : :flonum)) => :void
  (set! d.step-count (fx+ d.step-count 1))
  (let* ((st (exact->inexact d.step-count)) (b1 0.9) (b2 0.999)
         (ib1 (fl/ 1.0 (fl- 1.0 (expt b1 st)))) (ib2 (fl/ 1.0 (fl- 1.0 (expt b2 st))))
         (cfg  (f32vector lr b1 b2 ib1 ib2 wd  1e-8 clip))
         (cfgn (f32vector lr b1 b2 ib1 ib2 0.0 1e-8 clip))
         (t d.tape) (ci 0) (H d.H) (R d.R) (I-d d.I-d)
         (push! (lambda (pv nelem cfg-bid)
                  (%pack-tg! t ci d.pso-adamw (%cdiv nelem 256) 1 256
                    `((0 ,(%h-dev (vector-ref pv 0))) (1 ,(%h-dev (vector-ref pv 1)))
                      (2 ,(%h-dev (vector-ref pv 2))) (3 ,(%h-dev (vector-ref pv 3)))
                      (4 ,(%h-dev cfg-bid)))
                    `((5 ,(%u32-le nelem))))
                  (set! ci (fx+ ci 1)))))
    (gpu-prog-write-f32! d.prog d.b-opt-cfg    0 cfg  8)
    (gpu-prog-write-f32! d.prog d.b-opt-cfg-nw 0 cfgn 8)
    (push! d.p-g0     H               d.b-opt-cfg-nw)
    (push! d.p-g1     H               d.b-opt-cfg-nw)
    (push! d.p-g2     H               d.b-opt-cfg-nw)
    (push! d.p-in     (* R (* 2 H))   d.b-opt-cfg)
    (push! d.p-wn-z0  R               d.b-opt-cfg-nw)
    (push! d.p-qkv    (* d.qkv-dim R) d.b-opt-cfg)
    (push! d.p-o      (* R R)         d.b-opt-cfg)
    (push! d.p-wn-ffn R               d.b-opt-cfg-nw)
    (push! d.p-gate   (* I-d R)       d.b-opt-cfg)
    (push! d.p-up     (* I-d R)       d.b-opt-cfg)
    (push! d.p-down   (* R I-d)       d.b-opt-cfg)
    (push! d.p-wn-up  R               d.b-opt-cfg-nw)
    (push! d.p-out    (* H R)         d.b-opt-cfg)
    (%submit-wait! d.prog t ci)) (void))

(def (eagle-bottleneck-distiller-train-chunk! (dist : eagle-bottleneck-distiller) (ch : eagle-distill-chunk)
                                              lr:        (lr : :flonum := 6e-4)
                                              wd:        (wd : :flonum := 0.05)
                                              clip:      (clip : :flonum := 1.0)
                                              temp:      (temp : :flonum := 1.0)
                                              w-kl:      (w-kl : :flonum := 1.0)
                                              w-ce:      (w-ce : :flonum := 0.25)
                                              w-feat:    (w-feat : :flonum := 0.5)
                                              ttt-steps: (ttt-steps : :fixnum := 4)) => eagle-distill-step-metrics
  (using (d dist :- eagle-bottleneck-distiller)
    (let* ((t0 (%now-ms))
           (L0 (%lr-prepare-chunk-gpu! d ch))
           (K  (fxmax 1 (fxmin +eagle-distill-max-ttt-depths+ (fxmin ttt-steps (fx- L0 2))))))
      (if (fx<= L0 2)
        (make-eagle-distill-step-metrics 0.0 0.0 0.0 0.0 0.0 0)
        (let flp ((k 0) (tkl 0.0) (tce 0.0) (t1 0.0) (t3 0.0) (tn 0))
          (if (fx>= k K)
            (begin
              (let blp ((bk (fx- K 1)) (carry-l 0))
                (when (fx>= bk 0)
                  (let ((lb (fx- L0 (fx+ bk 2))))
                    (%lr-backward-depth! d bk lb carry-l)
                    (blp (fx- bk 1) lb))))
              (%lr-apply-adamw! d lr wd clip)
              (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 tn)))))
                (make-eagle-distill-step-metrics
                  (fl* tkl inv) (fl* tce inv) (fl* t1 inv) (fl* t3 inv)
                  (flmax 0.001 (fl- (%now-ms) t0)) tn)))
            (let ((lk (fx- L0 (fx+ k 2)))
                  (dw (cond ((fx= k 0) 1.0) ((fx= k 1) 0.9) ((fx= k 2) 0.8) (else 0.7)))
                  (wf (if (fx= k 0) w-feat 0.0)))
              (let-values (((sk sc s1 s3 n)
                            (%lr-forward-depth! d ch k lk #t temp (fl* w-kl dw) (fl* w-ce dw) wf)))
                (flp (fx+ k 1) (fl+ tkl sk) (fl+ tce sc) (fl+ t1 s1) (fl+ t3 s3) (fx+ tn n))))))))))

(def (eagle-bottleneck-distiller-eval-chunk! (dist : eagle-bottleneck-distiller) (ch : eagle-distill-chunk)
                                             temp: (temp : :flonum := 1.0)
                                             ttt-steps: (ttt-steps : :fixnum := 1)) => eagle-distill-step-metrics
  (using (d dist :- eagle-bottleneck-distiller)
    (let* ((t0 (%now-ms)) (L0 (%lr-prepare-chunk-gpu! d ch))
           (K  (fxmax 1 (fxmin +eagle-distill-max-ttt-depths+ (fxmin ttt-steps (fx- L0 2))))))
      (if (fx<= L0 2)
        (make-eagle-distill-step-metrics 0.0 0.0 0.0 0.0 0.0 0)
        (let lp ((k 0) (tkl 0.0) (tce 0.0) (t1 0.0) (t3 0.0) (tn 0))
          (if (fx>= k K)
            (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 tn)))))
              (make-eagle-distill-step-metrics
                (fl* tkl inv) (fl* tce inv) (fl* t1 inv) (fl* t3 inv)
                (flmax 0.001 (fl- (%now-ms) t0)) tn))
            (let ((lk (fx- L0 (fx+ k 2))))
              (let-values (((sk sc s1 s3 n) (%lr-forward-depth! d ch k lk #f temp 1.0 0.0 0.0)))
                (lp (fx+ k 1) (fl+ tkl sk) (fl+ tce sc) (fl+ t1 s1) (fl+ t3 s3) (fx+ tn n))))))))))

(def (eagle-bottleneck-distiller-eval-depths! (dist : eagle-bottleneck-distiller) (ch : eagle-distill-chunk)
                                              (ttt-steps : :fixnum := 4)) => :list
  (using (d dist :- eagle-bottleneck-distiller)
    (let* ((L0 (%lr-prepare-chunk-gpu! d ch))
           (K  (fxmax 1 (fxmin +eagle-distill-max-ttt-depths+ (fxmin ttt-steps (fx- L0 2))))))
      (if (fx<= L0 2) '()
        (let lp ((k 0) (acc '()))
          (if (fx>= k K) (reverse acc)
            (let ((lk (fx- L0 (fx+ k 2))))
              (let-values (((sk sc s1 s3 n) (%lr-forward-depth! d ch k lk #f 1.0 1.0 0.0 0.0)))
                (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 n)))))
                  (lp (fx+ k 1)
                      (cons (make-eagle-distill-step-metrics
                              (fl* sk inv) (fl* sc inv) (fl* s1 inv) (fl* s3 inv) 0.0 n) acc)))))))))))

;; ---------------------------------------------------------------------------
;; KEG3 Quantizer & Exporter (`flags = +eagle-flag-lowrank-bottleneck+`)
;; ---------------------------------------------------------------------------

(def (%wr-u16! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off (fxand v #xFF))
  (u8vector-set! u (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)) (void))

(def (%wr-u32! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off          (fxand v #xFF))
  (u8vector-set! u (fx+ off 1)  (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u (fx+ off 2)  (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u (fx+ off 3)  (fxand (fxarithmetic-shift-right v 24) #xFF)) (void))

(def (%quant-mat! prog (bid : :fixnum) (rows : :fixnum) (cols : :fixnum)
                  (qtype : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (let* ((nelem (* rows cols)) (fv (make-f32vector nelem 0.0))
         (nb (fxquotient cols 32)) (q4? (fx= qtype +eagle-dt-q4-0+)) (cur dst-off))
    (gpu-prog-read-f32! prog bid 0 fv nelem)
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) cur)
      (let ((rb (* r cols)))
        (do ((b 0 (fx+ b 1))) ((fx>= b nb))
          (let ((k0 (fx+ rb (fx* b 32))) (amax 0.0))
            (do ((j 0 (fx+ j 1))) ((fx>= j 32))
              (let* ((v (f32vector-ref fv (fx+ k0 j))) (av (if (fl< v 0.0) (fl- 0.0 v) v)))
                (when (fl> av amax) (set! amax av))))
            (let* ((d-raw (if (fl> amax 0.0) (fl/ amax (if q4? 7.5 127.0)) 0.0))
                   (d-u16 (ieee754-flonum->f16-u16 d-raw)) (d-f (ieee754-f16-u16->flonum d-u16))
                   (inv-d (if (fl> d-f 0.0) (fl/ 1.0 d-f) 0.0)))
              (%wr-u16! dst cur d-u16)
              (if q4?
                (begin
                  (do ((j 0 (fx+ j 1))) ((fx>= j 16))
                    (let* ((q0 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f32vector-ref fv (fx+ k0 j)) inv-d)))))))
                           (q1 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f32vector-ref fv (fx+ k0 (fx+ j 16))) inv-d))))))))
                      (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxior q0 (fxarithmetic-shift-left q1 4)))))
                  (set! cur (fx+ cur 18)))
                (begin
                  (do ((j 0 (fx+ j 1))) ((fx>= j 32))
                    (let ((q (fxmax -127 (fxmin 127 (inexact->exact (flround (fl* (f32vector-ref fv (fx+ k0 j)) inv-d)))))))
                      (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxand q #xFF))))
                  (set! cur (fx+ cur 34)))))))))))

(def (%copy-vec! prog (bid : :fixnum) (N : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (let ((fv (make-f32vector N 0.0)))
    (gpu-prog-read-f32! prog bid 0 fv N)
    (do ((i 0 (fx+ i 1))) ((fx>= i N) (+ dst-off (* N 4)))
      (let ((b (f32->u8v-le (f32vector-ref fv i))))
        (subu8vector-move! b 0 4 dst (+ dst-off (* i 4)))))))

(def (eagle-bottleneck-distiller-export-keg3! (dist : eagle-bottleneck-distiller)
                                              qtype:      (qtype : :fixnum := +eagle-dt-q8-0+)
                                              frspec-u32: (frspec-u32 : :t := #f)
                                              out-path:   (out-path #f))
  (using (d dist :- eagle-bottleneck-distiller)
    (let* ((H d.H) (R d.R) (I-d d.I-d) (flags +eagle-flag-lowrank-bottleneck+)
           (ftbl (if (u32vector? frspec-u32) frspec-u32 d.shortlist-ids-u32))
           (fcnt (fxmin +eagle-frspec-freq-cap+ (u32vector-length ftbl)))
           (wsz  (eagle-keg3-payload-bytes H I-d qtype d.n-q d.n-kv d.hd flags))
           (kvsz (eagle-draft-kv-bytes d.n-kv d.hd))
           (tot  (eagle-keg3-file-bytes H I-d qtype d.n-q d.n-kv d.hd fcnt flags)))
      (if (or (fx<= wsz 0) (fx<= tot 0) (not (eagle-budget-admissible? wsz (+ kvsz 2621440))))
        #f
        (let ((out (make-u8vector tot 0)))
          (%wr-u32! out 0  +eagle-keg3-magic+) (%wr-u32! out 4  1)
          (%wr-u32! out 8  H)                  (%wr-u32! out 12 I-d)
          (%wr-u32! out 16 qtype)              (%wr-u32! out 20 d.n-q)
          (%wr-u32! out 24 d.n-kv)             (%wr-u32! out 28 d.hd)
          (%wr-u32! out 32 d.rope-u32)         (%wr-u32! out 36 fcnt)
          (%wr-u32! out 40 d.eps-u32)          (%wr-u32! out 44 flags)
          (let* ((p +eagle-keg3-header-bytes+)
                 (p (%copy-vec!  d.prog (vector-ref d.p-g0 0) H out p))
                 (p (%copy-vec!  d.prog (vector-ref d.p-g1 0) H out p))
                 (p (%copy-vec!  d.prog (vector-ref d.p-g2 0) H out p))
                 (p (+ p (* H 4))) ;; `g3 = 0.0` (already zeroed in `out`)
                 (p (%quant-mat! d.prog (vector-ref d.p-in 0)     R         (* 2 H) qtype out p))
                 (p (%copy-vec!  d.prog (vector-ref d.p-wn-z0 0)  R                 out p))
                 (p (%quant-mat! d.prog (vector-ref d.p-qkv 0)    d.qkv-dim R       qtype out p))
                 (p (%quant-mat! d.prog (vector-ref d.p-o 0)      R         R       qtype out p))
                 (p (%copy-vec!  d.prog (vector-ref d.p-wn-ffn 0) R                 out p))
                 (p (%quant-mat! d.prog (vector-ref d.p-gate 0)   I-d       R       qtype out p))
                 (p (%quant-mat! d.prog (vector-ref d.p-up 0)     I-d       R       qtype out p))
                 (p (%quant-mat! d.prog (vector-ref d.p-down 0)   R         I-d     qtype out p))
                 (p (%copy-vec!  d.prog (vector-ref d.p-wn-up 0)  R                 out p))
                 (p (%quant-mat! d.prog (vector-ref d.p-out 0)    H         R       qtype out p))
                 (p (%copy-vec!  d.prog d.w-norm-out              H                 out p)))
            (do ((i 0 (fx+ i 1))) ((fx>= i fcnt))
              (%wr-u32! out (+ p (* i 4)) (u32vector-ref ftbl i)))
            (and (eagle-keg3-parse-header out H)
                 (begin (when (string? out-path) (host-storage-write-file-u8vector out-path out)) out))))))))

(def (eagle-bottleneck-distiller-stats (dist : eagle-bottleneck-distiller)) => :list
  (using (d dist :- eagle-bottleneck-distiller)
    `((H . ,d.H) (R . ,d.R) (I-d . ,d.I-d) (n-q . ,d.n-q) (n-kv . ,d.n-kv) (hd . ,d.hd)
      (max-t . ,d.max-t) (k-sub . ,d.k-sub)
      (workspace-mb . ,(fl/ (exact->inexact d.workspace-bytes) 1048576.0))
      (step-count . ,d.step-count) (destroyed? . ,d.destroyed?))))

(.def (EagleBottleneckDistiller. self [AlgorithmEngineBase.])
  feature-name:        'eagle-lowrank-bottleneck-pure-scheme-distiller
  implementation-name: 'five-backend-gpu-lowrank-residual-full-bptt-distiller
  zero-ulp-exact?:     #t
  max-workspace-bytes: +eagle-distill-max-workspace-bytes+
  create:              eagle-bottleneck-distiller-create
  destroy!:            eagle-bottleneck-distiller-destroy!
  set-shortlist!:      eagle-bottleneck-distiller-set-shortlist!
  train-chunk!:        eagle-bottleneck-distiller-train-chunk!
  eval-chunk!:         eagle-bottleneck-distiller-eval-chunk!
  eval-depths!:        eagle-bottleneck-distiller-eval-depths!
  export-keg3!:        eagle-bottleneck-distiller-export-keg3!
  stats:               eagle-bottleneck-distiller-stats)
