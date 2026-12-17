;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme GPU-Graph 1-Layer EAGLE-3 Self-Distiller & Vertical-Domain
;;; Adapter (`runtime/epistemic-collapse/eagle-self-distiller.ss`, ADR-0246 Section 5).
;;;
;;; Architectural Guarantees:
;;;   - ZERO Python/PyTorch/MLX, ZERO C/FFI, ZERO `c-ast`/`gpu-dsl` imports,
;;;     ZERO `Any`, ZERO raw locks, ZERO version suffixes.
;;;   - Executes the exact `direct-2H` 1-Layer Causal GQA + SwiGLU EAGLE-3
;;;     forward pass, TRUE multi-step reverse-time Full-BPTT TTT (`K in 1..4`
;;;     unrolled depths backpropagating `d_s_in[k+1] -> d_h_next[k]` all the
;;;     way through `W_qkv`, `W_o`, `MLP`, and `W_fc`), frozen-target quantized
;;;     `W_lm` shortlist KL+CE distillation, and fused FP32 AdamW natively on
;;;     Kontinuum's GPU tape executor.
;;;   - Strictly separates off-peak distillation from `0-ULP` target inference:
;;;     target weights are read-only; output is a validated `<= 110 MiB` `KEG3`
;;;     binary (`Q8_0` or `Q4_0`) with embedded corpus Frequency-Ranked FR-Spec.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "eagle-tree-draft-engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-write-file-u8vector))

(export
  +eagle-distill-max-workspace-bytes+
  +eagle-distill-max-ttt-depths+
  (struct-out eagle-distill-chunk)
  (struct-out eagle-distill-step-metrics)
  (struct-out eagle-self-distiller)
  eagle-distiller-workspace-bytes
  eagle-distiller-create
  eagle-distiller-seed-from-target-layer!
  eagle-distiller-harvest-flat!
  eagle-distiller-destroy!
  eagle-distiller-set-shortlist!
  eagle-distiller-build-freq-table
  eagle-distiller-train-chunk!
  eagle-distiller-eval-chunk!
  eagle-distiller-eval-depths!
  eagle-distiller-export-keg3!
  eagle-distiller-stats
  EagleSelfDistiller.)

;; Bounded off-peak GPU distillation workspace cap (`768 MiB`) to protect 16/32 GiB Macs.
(def +eagle-distill-max-workspace-bytes+ (* 768 1048576))
(def +eagle-distill-max-ttt-depths+ 4)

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

;; Deterministic pure-Scheme LCG pseudo-random initializer (reproducible, zero FFI).
(def (%init-uniform-f32! (v : :f32vector) (scale : :flonum) (seed : :fixnum)) => :fixnum
  (let ((n (f32vector-length v)) (st seed))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) st)
      (set! st (fxand (fx+ (fx* st 1664525) 1013904223) #x7FFFFFFF))
      (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact st) 1073741824.0) 1.0) scale)))))

(def (%init-fc-residual-prior! (H : :fixnum) (noise : :flonum) (seed : :fixnum)) => :f32vector
  (let* ((cols (fx* 3 H)) (v (make-f32vector (fx* H cols) 0.0)))
    (%init-uniform-f32! v noise seed)
    (do ((i 0 (fx+ i 1))) ((fx>= i H) v)
      (let ((r (fx* i cols)))
        (f32vector-set! v (fx+ r i)                 (fl+ (f32vector-ref v (fx+ r i))                 0.15))
        (f32vector-set! v (fx+ r (fx+ H i))         (fl+ (f32vector-ref v (fx+ r (fx+ H i)))         0.25))
        (f32vector-set! v (fx+ r (fx+ (fx* 2 H) i)) (fl+ (f32vector-ref v (fx+ r (fx+ (fx* 2 H) i))) 0.60))))))

;; ---------------------------------------------------------------------------
;; 1. Harvested Chunk, Per-Depth Activation Frame & Distillation Structures
;; ---------------------------------------------------------------------------

(defstruct eagle-distill-chunk
  ((len     : :fixnum)
   (H       : :fixnum)
   (tok-ids : :u32vector)
   (h-lo    : :f32vector)
   (h-mid   : :f32vector)
   (h-hi    : :f32vector)
   (lm-in   : :f32vector))
  transparent: #t final: #t)

(defstruct eagle-distill-step-metrics
  ((kl-loss  : :flonum)
   (ce-loss  : :flonum)
   (top1-acc : :flonum)
   (top3-acc : :flonum)
   (step-ms  : :flonum)
   (n-rows   : :fixnum))
  transparent: #t final: #t)

;; Saved forward-pass GPU activations for one unrolled TTT depth `k in 0..3`
;; (`~8.4 MiB` per depth @ `T=64, H=2560, I_d=1024`), enabling exact reverse-time BPTT.
(defstruct eagle-ttt-frame
  ((b-s-in      : :fixnum) (b-cat2      : :fixnum) (b-qkv       : :fixnum)
   (b-attn      : :fixnum) (b-lse       : :fixnum) (b-h1        : :fixnum)
   (b-hn1       : :fixnum) (b-ffn-g     : :fixnum) (b-ffn-u     : :fixnum)
   (b-ffn-act   : :fixnum) (b-h-next    : :fixnum) (b-lm-dft    : :fixnum)
   (b-lm-tgt    : :fixnum) (b-d-lm-in   : :fixnum)
   (b-rs        : :fixnum) (b-re        : :fixnum) (b-rffn      : :fixnum) (b-rout : :fixnum))
  transparent: #t final: #t)

(defstruct eagle-self-distiller
  (prog
   (taps            : eagle-hidden-taps)
   (H               : :fixnum) (I-d             : :fixnum)
   (n-q             : :fixnum) (n-kv            : :fixnum) (hd : :fixnum)
   (q-dim           : :fixnum) (kv-dim          : :fixnum) (qkv-dim : :fixnum)
   (max-t           : :fixnum) (k-sub           : :fixnum)
   (eps-u32         : :fixnum) (eps-fl          : :flonum)
   (rope-u32        : :fixnum) (rope-fl         : :flonum)
   (workspace-bytes : :fixnum) (step-count      : :fixnum) (destroyed? : :boolean)
   (owned-bids      : :list)
   ;; Parameter quads `[W, G, M, V]`
   (p-fc : :vector) (p-qkv : :vector) (p-o : :vector) (p-norm-ffn : :vector)
   (p-gate : :vector) (p-up : :vector) (p-down : :vector) (p-norm-out : :vector)
   (w-norm-out : :fixnum)
   ;; Shortlist `W_sub[k_sub, H]` + IDs + lookup hash
   (shortlist-ids-u32 : :u32vector) (shortlist-map : :t)
   (b-sub-ids : :fixnum) (b-w-sub : :fixnum)
   ;; Chunk inputs & shared temporary buffers
   (b-h-lo : :fixnum) (b-h-mid : :fixnum) (b-h-hi : :fixnum)
   (b-lm-tgt-all : :fixnum) (b-tok-all : :fixnum) (b-emb-all : :fixnum)
   (b-cat3 : :fixnum) (b-g-in : :fixnum) (b-emb-cur : :fixnum)
   (b-r0 : :fixnum) (b-r1 : :fixnum) (b-r2 : :fixnum)
   (b-log-dft : :fixnum) (b-log-tgt : :fixnum) (b-d-logits : :fixnum)
   (b-gold-idx : :fixnum) (b-metrics : :fixnum)
   ;; Per-depth saved activation frames (`vector` of `+eagle-distill-max-ttt-depths+`)
   (frames : :vector)
   ;; Shared backward scratch & BPTT carry buffer (`d_s_in[k+1] -> d_h_next[k]`)
   (b-d-carry : :fixnum) (b-d-h-next : :fixnum) (b-d-ffn-act : :fixnum)
   (b-d-ffn-g : :fixnum) (b-d-ffn-u : :fixnum) (b-d-hn1 : :fixnum)
   (b-d-h1 : :fixnum) (b-d-attn : :fixnum) (b-d-dot : :fixnum)
   (b-d-qkv : :fixnum) (b-d-cat2 : :fixnum) (b-d-s-in : :fixnum) (b-dw-rows : :fixnum)
   (b-opt-cfg : :fixnum) (b-opt-cfg-nw : :fixnum)
   ;; Pre-resolved PSO handles (lib 1)
   (pso-gemm-nt : :fixnum) (pso-gemm-nn : :fixnum) (pso-gemm-tn : :fixnum)
   (pso-rms-fwd : :fixnum) (pso-rms-bwd : :fixnum) (pso-elem : :fixnum)
   (pso-rope : :fixnum) (pso-gqa-fwd : :fixnum) (pso-gqa-dq : :fixnum)
   (pso-gqa-dkv : :fixnum) (pso-glu-fwd : :fixnum) (pso-glu-bwd : :fixnum)
   (pso-gather : :fixnum) (pso-kl-grad : :fixnum) (pso-adamw : :fixnum) (pso-embed-b : :fixnum)
   (tape : :u8vector) (rb-metrics : :f32vector) (rb-gold-u32 : :u32vector))
  transparent: #t final: #t)

(def (eagle-distiller-workspace-bytes (H : :fixnum) (I-d : :fixnum)
                                      (n-q : :fixnum := 8) (n-kv : :fixnum := 2) (hd : :fixnum := 128)
                                      (max-t : :fixnum := 64) (k-sub : :fixnum := 4096)) => :fixnum
  (let* ((q-dim   (fx* n-q hd)) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ q-dim (fx* 2 kv-dim)))
         (n-params (+ (* H (* 3 H)) (* qkv-dim (* 2 H)) (* H q-dim)
                      H (* I-d H) (* I-d H) (* H I-d)))
         (opt-b    (* n-params 16))
         (wsub-b   (* k-sub H 4))
         (frame-b  (* +eagle-distill-max-ttt-depths+ max-t
                      (+ (* 10 H) (* 3 I-d) qkv-dim q-dim n-q) 4))
         (shared-b (* max-t (+ (* 16 H) (* 3 I-d) qkv-dim q-dim (* 3 k-sub)) 4)))
    (+ opt-b wsub-b frame-b shared-b (* H 16))))

(def (eagle-distiller-create prog
                             I-d:        (I-d : :fixnum := 1024)
                             n-q:        (n-q : :fixnum := 8)
                             n-kv:       (n-kv : :fixnum := 2)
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
             (q-dim   (fx* n-q hd)) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ q-dim (fx* 2 kv-dim)))
             (eff-k   (fxmin V (fxmax 32 k-sub)))
             (ws-b    (eagle-distiller-workspace-bytes H I-d n-q n-kv hd max-t eff-k))
             (p-nt (%pso1 prog "mg_distill_gemm_nt"))   (p-nn (%pso1 prog "mg_distill_gemm_nn"))
             (p-tn (%pso1 prog "mg_distill_gemm_tn"))   (p-rf (%pso1 prog "mg_distill_rmsnorm_fwd"))
             (p-rb (%pso1 prog "mg_distill_rmsnorm_bwd")) (p-el (%pso1 prog "mg_distill_elem_op"))
             (p-rp (%pso1 prog "mg_distill_rope_qkv"))  (p-af (%pso1 prog "mg_distill_gqa_attn_fwd"))
             (p-dq (%pso1 prog "mg_distill_gqa_bwd_dq")) (p-dk (%pso1 prog "mg_distill_gqa_bwd_dkv"))
             (p-sf (%pso1 prog "mg_distill_swiglu_fwd")) (p-sb (%pso1 prog "mg_distill_swiglu_bwd"))
             (p-gt (%pso1 prog "mg_distill_gather_wlm_f32")) (p-kl (%pso1 prog "mg_distill_kl_loss_grad"))
             (p-ad (%pso1 prog "mg_distill_adamw_step")) (p-em (%pso1 prog "mg_embed_gather_b")))
        (if (or (> ws-b +eagle-distill-max-workspace-bytes+)
                (fx< p-nt 0) (fx< p-nn 0) (fx< p-tn 0) (fx< p-rf 0) (fx< p-rb 0)
                (fx< p-el 0) (fx< p-rp 0) (fx< p-af 0) (fx< p-dq 0) (fx< p-dk 0)
                (fx< p-sf 0) (fx< p-sb 0) (fx< p-gt 0) (fx< p-kl 0) (fx< p-ad 0) (fx< p-em 0))
          #f
          (let-values (((norm-wid norm-dt eps-u32) (discover-eagle-output-norm prog taps)))
            (let* ((owned '())
                   (alloc! (lambda (nb)
                             (let ((bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 nb) 0)))
                               (when (fx>= bid 0) (set! owned (cons bid owned))) bid)))
                   (af     (lambda (n) (alloc! (* n 4))))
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
                   (p-fc   (mk-param! (* H (* 3 H))         (%init-fc-residual-prior! H 0.004 st)))
                   (p-qkv  (mk-param! (* qkv-dim (* 2 H))   (rand-v (* qkv-dim (* 2 H)) (fl/ 1.0 (flsqrt (exact->inexact (* 2 H)))))))
                   (p-o    (mk-param! (* H q-dim)           (rand-v (* H q-dim)         (fl/ 0.02 (flsqrt (exact->inexact q-dim))))))
                   (p-nffn (mk-param! H                     (make-f32vector H 1.0)))
                   (p-gate (mk-param! (* I-d H)             (rand-v (* I-d H)           (fl/ 1.0 (flsqrt (exact->inexact H))))))
                   (p-up   (mk-param! (* I-d H)             (rand-v (* I-d H)           (fl/ 1.0 (flsqrt (exact->inexact H))))))
                   (p-down (mk-param! (* H I-d)             (rand-v (* H I-d)           (fl/ 0.02 (flsqrt (exact->inexact I-d))))))
                   (p-nout (mk-param! H                     (make-f32vector H 1.0)))
                   (w-nout (vector-ref p-nout 0))
                   (b-sids (af eff-k)) (b-wsub (af (* eff-k H)))
                   (frames (let ((fv (make-vector +eagle-distill-max-ttt-depths+ #f)))
                             (do ((k 0 (fx+ k 1))) ((fx>= k +eagle-distill-max-ttt-depths+) fv)
                               (vector-set! fv k
                                 (make-eagle-ttt-frame
                                   (af (* max-t H)) (af (* max-t (* 2 H))) (af (* max-t qkv-dim))
                                   (af (* max-t q-dim)) (af (* max-t n-q)) (af (* max-t H))
                                   (af (* max-t H)) (af (* max-t I-d)) (af (* max-t I-d))
                                   (af (* max-t I-d)) (af (* max-t H)) (af (* max-t H))
                                   (af (* max-t H)) (af (* max-t H))
                                   (af max-t) (af max-t) (af max-t) (af max-t))))))
                   (tape   (make-u8vector (* 96 +dev-disp-bytes+) 0))
                   (eps-fl (ieee754-f32-u32->flonum eps-u32))
                   (rt-u32 (f32->u32-bits rope-theta)))
              (when (fx>= norm-wid 0)
                (gpu-prog-write-u32! prog b-sids 0 (u32vector 0) 1)
                (%pack-tg! tape 0 p-gt (%cdiv H 256) 1 256
                  `((0 ,(%h-w norm-wid)) (1 ,(%h-dev b-sids)) (2 ,(%h-dev w-nout)))
                  `((3 ,(%u32-le 1)) (4 ,(%u32-le H)) (5 ,(%u32-le norm-dt))))
                (%submit-wait! prog tape 1))
              (let ((d (make-eagle-self-distiller
                         prog taps H I-d n-q n-kv hd q-dim kv-dim qkv-dim max-t eff-k
                         eps-u32 eps-fl rt-u32 rope-theta ws-b 0 #f owned
                         p-fc p-qkv p-o p-nffn p-gate p-up p-down p-nout w-nout
                         (make-u32vector eff-k 0) (make-hash-table-eqv) b-sids b-wsub
                         (af (* max-t H)) (af (* max-t H)) (af (* max-t H))
                         (af (* max-t H)) (af max-t) (af (* max-t H))
                         (af (* max-t (* 3 H))) (af (* max-t H)) (af (* max-t H))
                         (af max-t) (af max-t) (af max-t)
                         (af (* max-t eff-k)) (af (* max-t eff-k)) (af (* max-t eff-k))
                         (af max-t) (af (* max-t 4))
                         frames
                         (af (* max-t H)) (af (* max-t H)) (af (* max-t I-d))
                         (af (* max-t I-d)) (af (* max-t I-d)) (af (* max-t H))
                         (af (* max-t H)) (af (* max-t q-dim)) (af (* max-t n-q))
                         (af (* max-t qkv-dim)) (af (* max-t (* 2 H))) (af (* max-t H)) (af (* max-t H))
                         (af 8) (af 8)
                         p-nt p-nn p-tn p-rf p-rb p-el p-rp p-af p-dq p-dk p-sf p-sb p-gt p-kl p-ad p-em
                         tape (make-f32vector (* max-t 4) 0.0) (make-u32vector max-t 0))))
                (let ((def-ids (make-u32vector eff-k 0)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i eff-k)) (u32vector-set! def-ids i i))
                  (eagle-distiller-set-shortlist! d def-ids))
                d))))))))

(def (eagle-distiller-destroy! (dist : eagle-self-distiller)) => :void
  (using (d dist :- eagle-self-distiller)
    (unless d.destroyed?
      (set! d.destroyed? #t)
      (for-each (lambda (bid) (when (fx>= bid 0) (gpu-prog-free-buf! d.prog bid))) d.owned-bids)
      (set! d.owned-bids '())))
  (void))

(def (eagle-distiller-set-shortlist! (dist : eagle-self-distiller) (ids-u32 : :u32vector)) => :fixnum
  (using (d dist :- eagle-self-distiller)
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

(def (eagle-distiller-build-freq-table (chunks : :list) (vocab-size : :fixnum)
                                       (max-k : :fixnum := +eagle-frspec-freq-cap+)) => :u32vector
  (let ((cnts (make-hash-table-eqv)))
    (for-each
      (lambda (ch)
        (let* ((tv (eagle-distill-chunk-tok-ids ch)) (ln (fxmin (eagle-distill-chunk-len ch) (u32vector-length tv))))
          (do ((i 0 (fx+ i 1))) ((fx>= i ln))
            (let ((tid (u32vector-ref tv i)))
              (when (and (fx>= tid 0) (fx< tid vocab-size))
                (hash-put! cnts tid (fx+ 1 (or (hash-get cnts tid) 0))))))))
      chunks)
    (let* ((pairs '())
           (_ (hash-for-each (lambda (k v) (set! pairs (cons (cons k v) pairs))) cnts))
           (sorted (list-sort (lambda (a b) (or (fx> (cdr a) (cdr b))
                                                (and (fx= (cdr a) (cdr b)) (fx< (car a) (car b))))) pairs))
           (cap (fxmin vocab-size (fxmin max-k +eagle-frspec-freq-cap+)))
           (out (make-u32vector cap 0)) (seen (make-hash-table-eqv)) (n 0))
      (for-each (lambda (p) (when (fx< n cap) (u32vector-set! out n (car p)) (hash-put! seen (car p) #t) (set! n (fx+ n 1)))) sorted)
      (let lp ((tid 0))
        (when (and (fx< n cap) (fx< tid vocab-size))
          (unless (hash-get seen tid) (u32vector-set! out n tid) (set! n (fx+ n 1))) (lp (fx+ tid 1))))
      out)))

;; ---------------------------------------------------------------------------
;; 2. Full-BPTT Forward (`k = 0..K-1`), Reverse-Time Backward (`k = K-1..0`), AdamW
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

(def (%prepare-chunk-gpu! (d : eagle-self-distiller) (ch : eagle-distill-chunk)) => :fixnum
  (let* ((L (fxmin d.max-t (eagle-distill-chunk-len ch))) (H d.H) (nH (* L H))
         (eps (%u32-le d.eps-u32)) (t d.tape) (ci 0) (H3 (fx* 3 H)))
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
    (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-h-lo  d.w-norm-out d.b-cat3 d.b-r0 L H H3 0        eps 0))
    (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-h-mid d.w-norm-out d.b-cat3 d.b-r1 L H H3 H        eps 0))
    (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-h-hi  d.w-norm-out d.b-cat3 d.b-r2 L H H3 (fx* 2 H) eps 0))
    (set! ci (%emit-gemm!    t ci d.pso-gemm-nt d.b-cat3 (vector-ref d.p-fc 0) d.b-g-in L H H3 0))
    (%submit-wait! d.prog t ci)
    L))

;; Forward pass for depth `k` saved into `frames[k]` + KL/CE loss & `d_lm_in` computed right away!
(def (%forward-depth! (d : eagle-self-distiller) (ch : eagle-distill-chunk)
                      (k : :fixnum) (L : :fixnum) (need-grad? : :boolean)
                      (temp : :flonum) (w-kl : :flonum) (w-ce : :flonum) (w-feat : :flonum))
  (let* ((fr   (:- (vector-ref d.frames k) eagle-ttt-frame))
         (H    d.H) (I-d d.I-d) (qd d.q-dim) (qkvd d.qkv-dim) (ks d.k-sub)
         (eps  (%u32-le d.eps-u32)) (rt (%u32-le d.rope-u32))
         (sc   (%u32-le (eagle-hidden-taps-lm-softcap d.taps)))
         (t    d.tape) (toks (eagle-distill-chunk-tok-ids ch)) (mp d.shortlist-map)
         (gbuf d.rb-gold-u32) (ci 0)
         (src-s (if (fx= k 0) d.b-g-in
                  (eagle-ttt-frame-b-h-next (:- (vector-ref d.frames (fx- k 1)) eagle-ttt-frame))))
         (sh-off (* (fx+ k 1) H 4)) (sz-lh (* L H 4)))
    (do ((i 0 (fx+ i 1))) ((fx>= i L))
      (let ((idx (hash-get mp (u32vector-ref toks (fx+ i (fx+ k 2))))))
        (u32vector-set! gbuf i (if idx (:- idx :fixnum) ks))))
    (gpu-prog-write-u32! d.prog d.b-gold-idx 0 gbuf L)
    (using (f fr :- eagle-ttt-frame)
      (gpu-prog-copy-buf! d.prog src-s          0      d.prog f.b-s-in    0 sz-lh)
      (gpu-prog-copy-buf! d.prog d.b-emb-all    sh-off d.prog d.b-emb-cur 0 sz-lh)
      (gpu-prog-copy-buf! d.prog d.b-lm-tgt-all sh-off d.prog f.b-lm-tgt  0 sz-lh)
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-s-in    d.w-norm-out f.b-cat2 f.b-rs L H (fx* 2 H) 0 eps 0))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd d.b-emb-cur d.w-norm-out f.b-cat2 f.b-re L H (fx* 2 H) H eps 0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-cat2 (vector-ref d.p-qkv 0) f.b-qkv L qkvd (fx* 2 H) 0))
      (%pack-tg! t ci d.pso-rope (fx+ d.n-q d.n-kv) L 128
        `((0 ,(%h-dev f.b-qkv)))
        `((1 ,(%u32-le L)) (2 ,(%u32-le d.n-q)) (3 ,(%u32-le d.n-kv)) (4 ,(%u32-le d.hd))
          (5 ,(%u32-le k)) (6 ,rt) (7 ,(f32->u8v-le 1.0))))
      (set! ci (fx+ ci 1))
      (%pack-tg! t ci d.pso-gqa-fwd d.n-q L 128
        `((0 ,(%h-dev f.b-qkv)) (1 ,(%h-dev f.b-attn)) (2 ,(%h-dev f.b-lse)))
        `((3 ,(%u32-le L)) (4 ,(%u32-le d.n-q)) (5 ,(%u32-le d.n-kv)) (6 ,(%u32-le d.hd))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-attn (vector-ref d.p-o 0) f.b-h1 L H qd 0))
      (set! ci (%emit-elem!    t ci d.pso-elem f.b-s-in f.b-h1 f.b-h1 (* L H) 1 0 1.0))
      (set! ci (%emit-rms-fwd! t ci d.pso-rms-fwd f.b-h1 (vector-ref d.p-norm-ffn 0) f.b-hn1 f.b-rffn L H H 0 eps 1))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-hn1 (vector-ref d.p-gate 0) f.b-ffn-g L I-d H 0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-hn1 (vector-ref d.p-up   0) f.b-ffn-u L I-d H 0))
      (%pack-tg! t ci d.pso-glu-fwd (%cdiv (* L I-d) 256) 1 256
        `((0 ,(%h-dev f.b-ffn-g)) (1 ,(%h-dev f.b-ffn-u)) (2 ,(%h-dev f.b-ffn-act)))
        `((3 ,(%u32-le (* L I-d)))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-elem!    t ci d.pso-elem f.b-h1 f.b-h1 f.b-h-next (* L H) 1 4 1.0))
      (set! ci (%emit-gemm!    t ci d.pso-gemm-nt f.b-ffn-act (vector-ref d.p-down 0) f.b-h-next L H I-d 1))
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
      (if (fx>= i L)
        (values sk scv s1 s3 L)
        (let ((mb (fx* i 4)))
          (lp (fx+ i 1) (fl+ sk (f32vector-ref d.rb-metrics mb))
              (fl+ scv (f32vector-ref d.rb-metrics (fx+ mb 1)))
              (fl+ s1  (f32vector-ref d.rb-metrics (fx+ mb 2)))
              (fl+ s3  (f32vector-ref d.rb-metrics (fx+ mb 3)))))))))

;; Reverse-time BPTT backward pass for depth `k` (`k = K-1` down to `0`).
;; Adds `b-d-carry[0..carry-L-1]` from depth `k+1` directly onto `d_h_next`,
;; propagates all the way into `d_s_in`, and feeds `d_s_in` to depth `k-1` (or `g_fc` at `k=0`).
(def (%backward-depth! (d : eagle-self-distiller) (k : :fixnum) (L : :fixnum) (carry-L : :fixnum)) => :void
  (let* ((fr (:- (vector-ref d.frames k) eagle-ttt-frame))
         (H d.H) (I-d d.I-d) (qd d.q-dim) (qkvd d.qkv-dim) (rt (%u32-le d.rope-u32))
         (t d.tape) (ci 0))
    (using (f fr :- eagle-ttt-frame)
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-h-next d.w-norm-out f.b-d-lm-in f.b-rout
                               d.b-d-h-next d.b-dw-rows L H H 0 1 0))
      (set! ci (%emit-elem!    t ci d.pso-elem d.b-dw-rows d.b-dw-rows (vector-ref d.p-norm-out 1) H L 2 1.0))
      ;; Reverse-time BPTT injection: `d_h_next[0..carry-L-1] += d_s_in_{k+1}[0..carry-L-1]`!
      (when (fx> carry-L 0)
        (set! ci (%emit-elem! t ci d.pso-elem d.b-d-carry d.b-d-carry d.b-d-h-next (* carry-L H) 1 1 1.0)))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-h-next f.b-ffn-act (vector-ref d.p-down 1) H I-d L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-h-next (vector-ref d.p-down 0) d.b-d-ffn-act L I-d H 0))
      (%pack-tg! t ci d.pso-glu-bwd (%cdiv (* L I-d) 256) 1 256
        `((0 ,(%h-dev f.b-ffn-g)) (1 ,(%h-dev f.b-ffn-u)) (2 ,(%h-dev d.b-d-ffn-act))
          (3 ,(%h-dev d.b-d-ffn-g)) (4 ,(%h-dev d.b-d-ffn-u)))
        `((5 ,(%u32-le (* L I-d)))))
      (set! ci (fx+ ci 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-ffn-g f.b-hn1 (vector-ref d.p-gate 1) I-d H L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-ffn-u f.b-hn1 (vector-ref d.p-up   1) I-d H L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-ffn-g (vector-ref d.p-gate 0) d.b-d-hn1 L H I-d 0))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-ffn-u (vector-ref d.p-up   0) d.b-d-hn1 L H I-d 1))
      (set! ci (%emit-elem! t ci d.pso-elem d.b-d-h-next d.b-d-h-next d.b-d-h1 (* L H) 1 4 1.0))
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-h1 (vector-ref d.p-norm-ffn 0) d.b-d-hn1 f.b-rffn
                               d.b-d-h1 d.b-dw-rows L H H 0 1 1))
      (set! ci (%emit-elem! t ci d.pso-elem d.b-dw-rows d.b-dw-rows (vector-ref d.p-norm-ffn 1) H L 2 1.0))
      (set! ci (%emit-elem! t ci d.pso-elem d.b-d-h1 d.b-d-h1 d.b-d-s-in (* L H) 1 4 1.0))
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-h1 f.b-attn (vector-ref d.p-o 1) H qd L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-h1 (vector-ref d.p-o 0) d.b-d-attn L qd H 0))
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
      (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-qkv f.b-cat2 (vector-ref d.p-qkv 1) qkvd (fx* 2 H) L 1))
      (set! ci (%emit-gemm! t ci d.pso-gemm-nn d.b-d-qkv (vector-ref d.p-qkv 0) d.b-d-cat2 L (fx* 2 H) qkvd 0))
      (set! ci (%emit-rms-bwd! t ci d.pso-rms-bwd f.b-s-in d.w-norm-out d.b-d-cat2 f.b-rs
                               d.b-d-s-in d.b-dw-rows L H (fx* 2 H) 0 0 1))
      (if (fx= k 0)
        (set! ci (%emit-gemm! t ci d.pso-gemm-tn d.b-d-s-in d.b-cat3 (vector-ref d.p-fc 1) H (fx* 3 H) L 1))
        (set! ci (%emit-elem! t ci d.pso-elem d.b-d-s-in d.b-d-s-in d.b-d-carry (* L H) 1 4 1.0)))
      (%submit-wait! d.prog t ci)))
  (void))

(def (%apply-adamw! (d : eagle-self-distiller) (lr : :flonum) (wd : :flonum) (clip : :flonum)
                    (freeze-ffn? : :boolean := #f)) => :void
  (set! d.step-count (fx+ d.step-count 1))
  (let* ((st (exact->inexact d.step-count)) (b1 0.9) (b2 0.999)
         (ib1 (fl/ 1.0 (fl- 1.0 (expt b1 st)))) (ib2 (fl/ 1.0 (fl- 1.0 (expt b2 st))))
         (cfg  (f32vector lr b1 b2 ib1 ib2 wd  1e-8 clip))
         (cfgn (f32vector lr b1 b2 ib1 ib2 0.0 1e-8 clip))
         (t d.tape) (ci 0) (H d.H) (I-d d.I-d)
         (push! (lambda (pv nelem cfg-bid)
                  (%pack-tg! t ci d.pso-adamw (%cdiv nelem 256) 1 256
                    `((0 ,(%h-dev (vector-ref pv 0))) (1 ,(%h-dev (vector-ref pv 1)))
                      (2 ,(%h-dev (vector-ref pv 2))) (3 ,(%h-dev (vector-ref pv 3)))
                      (4 ,(%h-dev cfg-bid)))
                    `((5 ,(%u32-le nelem))))
                  (set! ci (fx+ ci 1)))))
    (gpu-prog-write-f32! d.prog d.b-opt-cfg    0 cfg  8)
    (gpu-prog-write-f32! d.prog d.b-opt-cfg-nw 0 cfgn 8)
    (push! d.p-fc       (* H (* 3 H))         d.b-opt-cfg)
    (push! d.p-qkv      (* d.qkv-dim (* 2 H)) d.b-opt-cfg)
    (push! d.p-o        (* H d.q-dim)         d.b-opt-cfg)
    (unless freeze-ffn?
      (push! d.p-norm-ffn H                   d.b-opt-cfg-nw)
      (push! d.p-gate     (* I-d H)           d.b-opt-cfg)
      (push! d.p-up       (* I-d H)           d.b-opt-cfg)
      (push! d.p-down     (* H I-d)           d.b-opt-cfg)
      (push! d.p-norm-out H                   d.b-opt-cfg-nw))
    (%submit-wait! d.prog t ci)) (void))

;; Run 1 TRUE Full-BPTT GPU training step (`ttt-steps in 1..4` unrolled depths!).
(def (eagle-distiller-train-chunk! (dist : eagle-self-distiller) (ch : eagle-distill-chunk)
                                   lr:          (lr : :flonum := 3e-4)
                                   wd:          (wd : :flonum := 0.01)
                                   clip:        (clip : :flonum := 1.0)
                                   temp:        (temp : :flonum := 1.0)
                                   w-kl:        (w-kl : :flonum := 1.0)
                                   w-ce:        (w-ce : :flonum := 0.25)
                                   w-feat:      (w-feat : :flonum := 0.5)
                                   ttt-steps:   (ttt-steps : :fixnum := 4)
                                   freeze-ffn?: (freeze-ffn? : :boolean := #f)) => eagle-distill-step-metrics
  (using (d dist :- eagle-self-distiller)
    (let* ((t0 (%now-ms))
           (L0 (%prepare-chunk-gpu! d ch))
           (K  (fxmax 1 (fxmin +eagle-distill-max-ttt-depths+ (fxmin ttt-steps (fx- L0 2))))))
      (if (fx<= L0 2)
        (make-eagle-distill-step-metrics 0.0 0.0 0.0 0.0 0.0 0)
        ;; Phase A: Forward across `k = 0 .. K-1`, saving per-depth activations
        (let flp ((k 0) (tkl 0.0) (tce 0.0) (t1 0.0) (t3 0.0) (tn 0))
          (if (fx>= k K)
            ;; Phase B: Reverse-time Full-BPTT across `k = K-1` down to `0`!
            (begin
              (let blp ((bk (fx- K 1)) (carry-l 0))
                (when (fx>= bk 0)
                  (let ((lb (fx- L0 (fx+ bk 2))))
                    (%backward-depth! d bk lb carry-l)
                    (blp (fx- bk 1) lb))))
              (%apply-adamw! d lr wd clip freeze-ffn?)
              (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 tn)))))
                (make-eagle-distill-step-metrics
                  (fl* tkl inv) (fl* tce inv) (fl* t1 inv) (fl* t3 inv)
                  (flmax 0.001 (fl- (%now-ms) t0)) tn)))
            (let ((lk (fx- L0 (fx+ k 2)))
                  (dw (cond ((fx= k 0) 1.0) ((fx= k 1) 0.9) ((fx= k 2) 0.8) (else 0.7)))
                  (wf (if (fx= k 0) w-feat 0.0)))
              (let-values (((sk sc s1 s3 n)
                            (%forward-depth! d ch k lk #t temp (fl* w-kl dw) (fl* w-ce dw) wf)))
                (flp (fx+ k 1) (fl+ tkl sk) (fl+ tce sc) (fl+ t1 s1) (fl+ t3 s3) (fx+ tn n))))))))))

(def (eagle-distiller-eval-chunk! (dist : eagle-self-distiller) (ch : eagle-distill-chunk)
                                  temp: (temp : :flonum := 1.0)
                                  ttt-steps: (ttt-steps : :fixnum := 1)) => eagle-distill-step-metrics
  (using (d dist :- eagle-self-distiller)
    (let* ((t0 (%now-ms)) (L0 (%prepare-chunk-gpu! d ch))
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
              (let-values (((sk sc s1 s3 n) (%forward-depth! d ch k lk #f temp 1.0 0.0 0.0)))
                (lp (fx+ k 1) (fl+ tkl sk) (fl+ tce sc) (fl+ t1 s1) (fl+ t3 s3) (fx+ tn n))))))))))

;; Per-depth validation breakdown: returns list of `eagle-distill-step-metrics` for `k = 0..K-1`.
(def (eagle-distiller-eval-depths! (dist : eagle-self-distiller) (ch : eagle-distill-chunk)
                                   (ttt-steps : :fixnum := 4)) => :list
  (using (d dist :- eagle-self-distiller)
    (let* ((L0 (%prepare-chunk-gpu! d ch))
           (K  (fxmax 1 (fxmin +eagle-distill-max-ttt-depths+ (fxmin ttt-steps (fx- L0 2))))))
      (if (fx<= L0 2) '()
        (let lp ((k 0) (acc '()))
          (if (fx>= k K) (reverse acc)
            (let ((lk (fx- L0 (fx+ k 2))))
              (let-values (((sk sc s1 s3 n) (%forward-depth! d ch k lk #f 1.0 1.0 0.0 0.0)))
                (let ((inv (fl/ 1.0 (exact->inexact (fxmax 1 n)))))
                  (lp (fx+ k 1)
                      (cons (make-eagle-distill-step-metrics
                              (fl* sk inv) (fl* sc inv) (fl* s1 inv) (fl* s3 inv) 0.0 n) acc)))))))))))

;; ---------------------------------------------------------------------------
;; 3. Canonical `KEG3` Quantizer & Exporter (`Q8_0` / `Q4_0`, `<= 110 MiB` Cap!)
;; ---------------------------------------------------------------------------

(def (%wr-u16! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off (fxand v #xFF))
  (u8vector-set! u (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)) (void))

(def (%wr-u32! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off          (fxand v #xFF))
  (u8vector-set! u (fx+ off 1)  (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u (fx+ off 2)  (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u (fx+ off 3)  (fxand (fxarithmetic-shift-right v 24) #xFF)) (void))

(def (%quantize-f32-gpu-matrix! prog (bid : :fixnum) (rows : :fixnum) (cols : :fixnum)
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

(def (%copy-f32-gpu-vec! prog (bid : :fixnum) (H : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (let ((fv (make-f32vector H 0.0)))
    (gpu-prog-read-f32! prog bid 0 fv H)
    (do ((i 0 (fx+ i 1))) ((fx>= i H) (+ dst-off (* H 4)))
      (let ((b (f32->u8v-le (f32vector-ref fv i))))
        (subu8vector-move! b 0 4 dst (+ dst-off (* i 4)))))))

(def (eagle-distiller-export-keg3! (dist : eagle-self-distiller)
                                   qtype:      (qtype : :fixnum := +eagle-dt-q8-0+)
                                   frspec-u32: (frspec-u32 : :t := #f)
                                   out-path:   (out-path #f))
  (using (d dist :- eagle-self-distiller)
    (let* ((H d.H) (I-d d.I-d) (flags +eagle-flag-direct-2h-qkv+)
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
                 (p (%quantize-f32-gpu-matrix! d.prog (vector-ref d.p-fc   0) H         (* 3 H) qtype out p))
                 (p (%quantize-f32-gpu-matrix! d.prog (vector-ref d.p-qkv  0) d.qkv-dim (* 2 H) qtype out p))
                 (p (%quantize-f32-gpu-matrix! d.prog (vector-ref d.p-o    0) H         d.q-dim qtype out p))
                 (p (%copy-f32-gpu-vec!        d.prog (vector-ref d.p-norm-ffn 0) H             out p))
                 (p (%quantize-f32-gpu-matrix! d.prog (vector-ref d.p-gate 0) I-d       H       qtype out p))
                 (p (%quantize-f32-gpu-matrix! d.prog (vector-ref d.p-up   0) I-d       H       qtype out p))
                 (p (%quantize-f32-gpu-matrix! d.prog (vector-ref d.p-down 0) H         I-d     qtype out p))
                 (p (%copy-f32-gpu-vec!        d.prog d.w-norm-out            H                 out p)))
            (do ((i 0 (fx+ i 1))) ((fx>= i fcnt))
              (%wr-u32! out (+ p (* i 4)) (u32vector-ref ftbl i)))
            (and (eagle-keg3-parse-header out H)
                 (begin (when (string? out-path) (host-storage-write-file-u8vector out-path out)) out))))))))

;; Seed `p-norm-ffn`, `p-gate`, `p-up`, `p-down` from Target Layer `L-1`'s pretrained
;; SwiGLU FFN (top-`I_d` highest-L2-energy `w_down` columns, `< 80 ms`, 0 permanent RAM).
(def (eagle-distiller-seed-from-target-layer! (dist : eagle-self-distiller)
                                              (scale-down : :flonum := 1.0)) => :boolean
  (using (d dist :- eagle-self-distiller)
    (let* ((prog d.prog) (H d.H) (I-d d.I-d) (nops (gpu-prog-op-count prog))
           (v (make-u32vector 40 0)) (v0 (make-u32vector 40 0)) (v2 (make-u32vector 40 0)))
      (let lp ((i (fx- nops 2)))
        (cond
          ((fx< i 1) #f)
          (else
           (gpu-prog-read-op prog i v)
           (if (and (fx= (u32vector-ref v 0) +mg-op-glu-linear+)
                    (fx= (u32vector-ref v 26) H) (fx>= (u32vector-ref v 25) I-d))
             (let* ((I-tgt (u32vector-ref v 25)) (wg (u32vector-ref v 9))
                    (wu (u32vector-ref v 10)) (g-dt (u32vector-ref v 17)))
               (gpu-prog-read-op prog (fx- i 1) v0)
               (gpu-prog-read-op prog (fx+ i 1) v2)
               (if (not (and (fx= (u32vector-ref v2 0) +mg-op-linear+)
                             (fx= (u32vector-ref v2 25) H) (fx= (u32vector-ref v2 26) I-tgt)))
                 (lp (fx- i 1))
                 (let* ((wd-id (u32vector-ref v2 9)) (wd-dt (u32vector-ref v2 17))
                        (wn-id (and (fx= (u32vector-ref v0 0) 1) (u32vector-ref v0 9)))
                        (wn-dt (and wn-id (u32vector-ref v0 17)))
                        (blk 256) (b-ids (gpu-prog-alloc-raw-buf! prog (* (fxmax blk I-d) 4) 0))
                        (b-tmp (gpu-prog-alloc-raw-buf! prog (* blk I-tgt 4) 0))
                        (row-f (make-f32vector (* blk I-tgt) 0.0))
                        (e2 (make-f64vector I-tgt 0.0)) (idv (make-u32vector blk 0))
                        (gather-wd! (lambda (r0 rm)
                                      (do ((r 0 (fx+ r 1))) ((fx>= r rm)) (u32vector-set! idv r (fx+ r0 r)))
                                      (gpu-prog-write-u32! prog b-ids 0 idv rm)
                                      (%pack-tg! d.tape 0 d.pso-gather (%cdiv I-tgt 256) rm 256
                                        `((0 ,(%h-w wd-id)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev b-tmp)))
                                        `((3 ,(%u32-le rm)) (4 ,(%u32-le I-tgt)) (5 ,(%u32-le wd-dt))))
                                      (%submit-wait! prog d.tape 1)
                                      (gpu-prog-read-f32! prog b-tmp 0 row-f (* rm I-tgt)))))
                   (when (and wn-id (fx>= wn-id 0) (fx< wn-id #x80000000))
                     (gpu-prog-write-u32! prog b-ids 0 (u32vector 0) 1)
                     (%pack-tg! d.tape 0 d.pso-gather (%cdiv H 256) 1 256
                       `((0 ,(%h-w wn-id)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev (vector-ref d.p-norm-ffn 0))))
                       `((3 ,(%u32-le 1)) (4 ,(%u32-le H)) (5 ,(%u32-le wn-dt))))
                     (%submit-wait! prog d.tape 1))
                   (do ((r0 0 (fx+ r0 blk))) ((fx>= r0 H))
                     (let ((rm (fxmin blk (fx- H r0))))
                       (gather-wd! r0 rm)
                       (do ((r 0 (fx+ r 1))) ((fx>= r rm))
                         (let ((base (* r I-tgt)))
                           (do ((j 0 (fx+ j 1))) ((fx>= j I-tgt))
                             (let ((val (f32vector-ref row-f (+ base j))))
                               (f64vector-set! e2 j (fl+ (f64vector-ref e2 j) (fl* val val)))))))))
                   (let* ((pairs (let lp2 ((j 0) (acc '()))
                                   (if (fx>= j I-tgt) acc (lp2 (fx+ j 1) (cons (cons j (f64vector-ref e2 j)) acc)))))
                          (top (list-sort (lambda (a b) (fl> (cdr a) (cdr b))) pairs))
                          (sel (make-u32vector I-d 0)) (wd-sub (make-f32vector (* H I-d) 0.0)))
                     (let lp3 ((xs top) (k 0))
                       (when (and (pair? xs) (fx< k I-d)) (u32vector-set! sel k (caar xs)) (lp3 (cdr xs) (fx+ k 1))))
                     (do ((r0 0 (fx+ r0 blk))) ((fx>= r0 H))
                       (let ((rm (fxmin blk (fx- H r0))))
                         (gather-wd! r0 rm)
                         (do ((r 0 (fx+ r 1))) ((fx>= r rm))
                           (let ((sb (* r I-tgt)) (db (* (+ r0 r) I-d)))
                             (do ((k 0 (fx+ k 1))) ((fx>= k I-d))
                               (f32vector-set! wd-sub (+ db k)
                                 (fl* scale-down (f32vector-ref row-f (+ sb (u32vector-ref sel k))))))))))
                     (gpu-prog-write-f32! prog (vector-ref d.p-down 0) 0 wd-sub (* H I-d))
                     (gpu-prog-write-u32! prog b-ids 0 sel I-d)
                     (%pack-tg! d.tape 0 d.pso-gather (%cdiv H 256) I-d 256
                       `((0 ,(%h-w wg)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev (vector-ref d.p-gate 0))))
                       `((3 ,(%u32-le I-d)) (4 ,(%u32-le H)) (5 ,(%u32-le g-dt))))
                     (%pack-tg! d.tape 1 d.pso-gather (%cdiv H 256) I-d 256
                       `((0 ,(%h-w wu)) (1 ,(%h-dev b-ids)) (2 ,(%h-dev (vector-ref d.p-up 0))))
                       `((3 ,(%u32-le I-d)) (4 ,(%u32-le H)) (5 ,(%u32-le g-dt))))
                     (%submit-wait! prog d.tape 2)
                     (gpu-prog-free-buf! prog b-tmp) (gpu-prog-free-buf! prog b-ids) #t))))
             (lp (fx- i 1)))))))))

;; Exact flat `0..nops` hidden-tap harvester (always executes final `output_norm` `op[nops-2]`).
(def (eagle-distiller-harvest-flat! prog tenc (eng : eagle-tree-draft-engine)
                                    tok-ids-list reset-fn! prefill-fn!
                                    (max-chunks : :fixnum := 4) (T : :fixnum := 64)
                                    (stride : :fixnum := 64)) => :list
  (let* ((nops (gpu-prog-op-count prog))
         (H    (eagle-hidden-taps-hidden-dim (eagle-tree-draft-engine-taps eng)))
         (vec  (if (vector? tok-ids-list) tok-ids-list (list->vector tok-ids-list)))
         (n    (vector-length vec)) (cout (make-s32vector T -1)) (st4 (make-u32vector 4 0))
         (stream? (fx= stride T)) (out '()))
    (gpu-prog-ensure-batch-capacity! prog T)
    (when stream? (reset-fn!))
    (let lp ((off 0) (cnt 0))
      (if (or (fx>= cnt max-chunks) (fx> (fx+ off T) n)) (reverse out)
        (begin
          (unless stream?
            (reset-fn!)
            (when (fx> off 0)
              (let ((pre (make-s32vector off 0)))
                (do ((j 0 (fx+ j 1))) ((fx>= j off)) (s32vector-set! pre j (vector-ref vec j)))
                (prefill-fn! pre off))))
          (let ((s32 (make-s32vector T 0)) (u32 (make-u32vector T 0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j T))
              (let ((id (vector-ref vec (fx+ off j)))) (s32vector-set! s32 j id) (u32vector-set! u32 j id)))
            (gpu-prog-begin-wave! prog s32 T 0 #f)
            (let ((tk (graph-tape-submit-range! tenc 0 nops T off 0 0))) (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))
            (gpu-prog-end-wave! prog T 0 1 cout st4)
            (let-values (((h-lo h-mid h-hi lm-in) (eagle-engine-read-tap-rows! eng T)))
              (set! out (cons (make-eagle-distill-chunk T H u32 h-lo h-mid h-hi lm-in) out))))
          (let ((nxt (fx+ off stride))) (lp (if (and (not stream?) (fx> (fx+ nxt T) n) (fx< (fx+ off T) n)) (fx- n T) nxt) (fx+ cnt 1))))))))
(def (eagle-distiller-stats (dist : eagle-self-distiller)) => :list
  (using (d dist :- eagle-self-distiller)
    `((H . ,d.H) (I-d . ,d.I-d) (n-q . ,d.n-q) (n-kv . ,d.n-kv) (hd . ,d.hd) (max-t . ,d.max-t) (k-sub . ,d.k-sub)
      (steps . ,d.step-count) (workspace-mb . ,(fl/ (exact->inexact d.workspace-bytes) 1048576.0)) (destroyed? . ,d.destroyed?))))
(.def (EagleSelfDistiller. self [AlgorithmEngineBase.])
  feature-name: 'eagle-pure-scheme-gpu-self-distiller implementation-name: 'direct-2h-gpu-graph-full-bptt-ttt-kl-adamw-keg3-distiller
  zero-ulp-exact?: #t max-workspace-bytes: +eagle-distill-max-workspace-bytes+ workspace-bytes: eagle-distiller-workspace-bytes
  create: eagle-distiller-create seed-from-target!: eagle-distiller-seed-from-target-layer! harvest-flat!: eagle-distiller-harvest-flat!
  destroy!: eagle-distiller-destroy! set-shortlist!: eagle-distiller-set-shortlist! build-freq-table: eagle-distiller-build-freq-table
  train-chunk!: eagle-distiller-train-chunk! eval-chunk!: eagle-distiller-eval-chunk! eval-depths!: eagle-distiller-eval-depths!
  export-keg3!: eagle-distiller-export-keg3! stats: eagle-distiller-stats)
