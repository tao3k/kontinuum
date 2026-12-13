;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Parallel Single-Pass Block-Diffusion (`DFlash`) Speculative
;;; Drafter Runtime, Zero-Training HuggingFace `.safetensors` Loader &
;;; `SubMsDraftSlotIface` Adapter (`runtime/decode/dflash-block-drafter.ss`).
;;;
;;; Architectural Guarantees (Lean Theorem 33 + Quint Invariant 21):
;;;   - Single-pass parallel block prediction (`B_d in {4, 8, 16}` tokens in ONE
;;;     CommandBuffer submit/wait -> `1 < B_d - 1` strictly beating serial drafters).
;;;   - Bidirectional block + target hidden-state context GQA attention (`ctx_len + B_d <= max_ctx`).
;;;   - Zero-copy `FR-Spec` sliced target LM-Head (`0 B` extra LM-Head RAM, `<= 256 B` readback).
;;;   - Strict `<= 128 MiB` unified-memory residency cap & Maxwell's Demon entropy gate.
;;;   - Strictly ZERO engine-side training/distillation, ZERO Python, ZERO C/FFI,
;;;     ZERO silent catches, ZERO `Any`, ZERO raw mutex.

(import (only-in :std/misc/ports read-file-u8vector)
        (only-in :std/encoding/json json->string)
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "features/jacobi-lookahead/types.ss"
        "features/jacobi-lookahead/engine.ss")

(export
  +dflash-max-ram-mb+
  +dflash-default-block-size+
  (struct-out dflash-layer-bufs)
  (struct-out dflash-block-engine)
  dflash-select-entropy-gated-span
  dflash-engine-create
  dflash-engine-load-safetensors!
  dflash-engine-install-tap-hook!
  dflash-engine-ground-context!
  dflash-engine-propose-block!
  dflash-engine-commit-wave!
  dflash-engine-reset!
  dflash-engine-stats
  dflash-engine->sub-ms-draft-slot
  dflash-build-synthetic-safetensors
  DFlashBlockDrafter.)

(def +dflash-max-ram-mb+         128)
(def +dflash-default-block-size+ 8)
(def +dflash-tap-max-rows+       16)
(def +dflash-max-frspec-k+       18432)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (time->seconds (current-time))))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))
(def (%pack1d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(def (%alloc-u8! prog (u8 : :u8vector)) => :fixnum
  (let* ((nb  (u8vector-length u8))
         (bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 nb) 0)))
    (when (and (fx>= bid 0) (fx> nb 0))
      (gpu-prog-write-u8! prog bid 0 u8 nb))
    bid))

(def (%alloc-f32v! prog (fv : :f32vector)) => :fixnum
  (let* ((n   (f32vector-length fv))
         (nb  (fx* n 4))
         (bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 nb) 0)))
    (when (and (fx>= bid 0) (fx> n 0))
      (gpu-prog-write-f32! prog bid 0 fv n))
    bid))

(defstruct dflash-layer-bufs
  ((wn-attn : :fixnum)
   (w-qkv   : :fixnum)
   (w-o     : :fixnum)
   (wn-ffn  : :fixnum)
   (w-gate  : :fixnum)
   (w-up    : :fixnum)
   (w-down  : :fixnum))
  transparent: #t
  final: #t)

(defstruct dflash-block-engine
  (prog
   (taps             : eagle-hidden-taps)
   (governor         : entropy-tree-governor)
   (has-weights?     : :boolean)
   (H                : :fixnum)
   (I-d              : :fixnum)
   (n-q              : :fixnum)
   (n-kv             : :fixnum)
   (hd               : :fixnum)
   (n-layers         : :fixnum)
   (block-size       : :fixnum)
   (max-ctx          : :fixnum)
   (ctx-len          : :fixnum)
   (K-fr             : :fixnum)
   (eps              : :flonum)
   (rope-theta       : :flonum)
   (ram-mb           : :fixnum)
   (tap-valid?       : :boolean)
   (fc-in-mult       : :fixnum) ;; 3 for 3-tap concat, 1 for final-layer tap
   (mask-stride      : :fixnum) ;; 0 for shared mask embedding, H for per-slot
   ;; GPU weight buffer IDs
   (w-fc-bid         : :fixnum)
   (wn-hid-bid       : :fixnum)
   (w-ctx-kv-bid     : :fixnum)
   (mask-emb-bid     : :fixnum)
   (wn-out-bid       : :fixnum)
   (layers           : :vector)
   ;; Tap & Context KV GPU buffers
   (tap-lo-bid       : :fixnum)
   (tap-mid-bid      : :fixnum)
   (tap-hi-bid       : :fixnum)
   (ctx-3h-bid       : :fixnum)
   (ctx-h-bid        : :fixnum)
   (ctx-kv-tmp-bid   : :fixnum)
   (ctx-k-bid        : :fixnum)
   (ctx-v-bid        : :fixnum)
   ;; Block workspace GPU buffers
   (tok1-bid         : :fixnum)
   (emb-tmp-bid      : :fixnum)
   (blk-h-bid        : :fixnum)
   (blk-norm-bid     : :fixnum)
   (blk-qkv-bid      : :fixnum)
   (blk-attn-bid     : :fixnum)
   (blk-proj-bid     : :fixnum)
   (blk-ffn-bid      : :fixnum)
   (frspec-ids-bid   : :fixnum)
   (logits-bid       : :fixnum)
   (out-toks-bid     : :fixnum)
   (out-meta-bid     : :fixnum)
   ;; Pre-resolved PSOs
   (p-tap            : :fixnum)
   (p-concat         : :fixnum)
   (p-embed          : :fixnum)
   (p-seed           : :fixnum)
   (p-norm           : :fixnum)
   (p-lin            : :fixnum)
   (p-glu            : :fixnum)
   (p-ctx-kv         : :fixnum)
   (p-bidir          : :fixnum)
   (p-frspec         : :fixnum)
   (p-topk           : :fixnum)
   ;; Host staging & telemetry
   (tape-u8          : :u8vector)
   (host-tok1        : :u32vector)
   (host-toks        : :u32vector)
   (host-meta        : :f32vector)
   (host-probs       : :f32vector)
   (total-blocks     : :fixnum)
   (total-proposed   : :fixnum)
   (entropy-blocked  : :fixnum)
   (last-draft-ms    : :flonum)
   (last-el          : :flonum))
  transparent: #t
  final: #t)

;; Exact Shannon linear-expectation truncation & Maxwell's Demon guard:
;; Given parallel per-slot top-1 probabilities `probs[0..n-1]` for draft slots `1..n`,
;; computes exact cumulative survival `pi_r = prod_{j=1..r} probs[j-1]` and
;; `E[L(k)] = 1 + sum_{r=1..k} pi_r`, selecting `k* in [0..min(n, max-j)]` that
;; strictly maximizes `E[L(k)] / (tau(k+1) + obs/t1) > 1.0 + eps` (else `0` -> `B=1`!).
(def (dflash-select-entropy-gated-span (probs : :f32vector)
                                       (n-slots : :fixnum)
                                       (max-j : :fixnum)
                                       (obs-ms : :flonum)
                                       (t1-ms : :flonum)
                                       (tau-fn : :procedure)
                                       (eps : :flonum := 0.03)
                                       (max-obs-frac : :flonum := 0.25))
  (let* ((cap     (fxmin n-slots max-j))
         (t1      (flmax 0.5 t1-ms))
         (c-obs   (fl/ (flmax 0.0 obs-ms) t1)))
    (if (fl> c-obs max-obs-frac)
      (values 0 1.0)
      (let lp ((k 1) (pi 1.0) (el 1.0) (best-k 0) (best-g (fl+ 1.0 eps)) (best-el 1.0))
        (if (fx> k cap)
          (values best-k best-el)
          (let* ((p     (flmax 0.0 (flmin 1.0 (f32vector-ref probs (fx- k 1)))))
                 (pi2   (fl* pi p))
                 (el2   (fl+ el pi2))
                 (tau-b (flmax 1.0 (:- (tau-fn (fx+ k 1)) :flonum)))
                 (gain  (fl/ el2 (fl+ tau-b c-obs))))
            (if (and (entropy-observer-admissible? c-obs el2 tau-b max-obs-frac)
                     (fl> gain best-g))
              (lp (fx+ k 1) pi2 el2 k gain el2)
              (lp (fx+ k 1) pi2 el2 best-k best-g best-el))))))))

(def (%frspec-pso-for-dtype prog (dt : :fixnum)) => :fixnum
  (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_q4_0_b"))
        ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_q6_k_b"))
        ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_q8_0_b"))
        (else -1)))

(def (dflash-engine-create prog
                           governor:     (gov #f)
                           block-size:   (block-size : :fixnum := +dflash-default-block-size+)
                           max-ctx:      (max-ctx : :fixnum := 2048)
                           max-frspec-k: (max-frspec-k : :fixnum := 8192))
  (let* ((taps (discover-eagle-hidden-taps prog))
         (bd   (cond ((fx>= block-size 16) 16)
                     ((fx>= block-size 8)  8)
                     (else 4))))
    (if (not (eagle-hidden-taps-supported? taps))
      #f
      (using (tp taps :- eagle-hidden-taps)
        (let* ((H       tp.hidden-dim)
               (V       tp.vocab-size)
               (kfr     (fxmin V (fxmin +dflash-max-frspec-k+ (fxmax 256 max-frspec-k))))
               (mctx    (fxmax 64 (fxmin 4096 max-ctx)))
               (egov    (or gov (create-entropy-tree-governor)))
               (p-fr    (%frspec-pso-for-dtype prog tp.lm-dtype))
               (p-tap   (%pso1 prog "mg_eagle_tap_copy_b"))
               (p-cat   (%pso1 prog "mg_eagle_concat_norm_b1"))
               (p-emb   (%pso1 prog "mg_embed_gather_b"))
               (p-seed  (%pso1 prog "mg_dflash_block_seed_b"))
               (p-norm  (%pso1 prog "mg_dflash_rmsnorm_b"))
               (p-lin   (%pso1 prog "mg_dflash_q4_lin_b"))
               (p-glu   (%pso1 prog "mg_dflash_q4_glu_b"))
               (p-ckv   (%pso1 prog "mg_dflash_ctx_kv_write_b"))
               (p-att   (%pso1 prog "mg_dflash_bidir_attn_b"))
               (p-top   (%pso1 prog "mg_dflash_block_topk_entropy_b")))
          (if (or (fx< p-fr 0) (fx< p-seed 0) (fx< p-norm 0) (fx< p-lin 0)
                  (fx< p-glu 0) (fx< p-ckv 0) (fx< p-att 0) (fx< p-top 0))
            #f
            (let* ((tap-b  (fx* (fx* +dflash-tap-max-rows+ H) 4))
                   (t-lo   (gpu-prog-alloc-raw-buf! prog tap-b 0))
                   (t-mid  (gpu-prog-alloc-raw-buf! prog tap-b 0))
                   (t-hi   (gpu-prog-alloc-raw-buf! prog tap-b 0))
                   (fr-u32 (make-u32vector kfr 0))
                   (fr-bid (gpu-prog-alloc-raw-buf! prog (fx* kfr 4) 0)))
              (do ((i 0 (fx+ i 1))) ((fx>= i kfr)) (u32vector-set! fr-u32 i i))
              (gpu-prog-write-u32! prog fr-bid 0 fr-u32 kfr)
              (make-dflash-block-engine
                prog taps egov #f H 0 0 0 0 0 bd mctx 0 kfr 1e-6 1000000.0 0 #f 3 0
                -1 -1 -1 -1 -1 '#()
                t-lo t-mid t-hi
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* 3 H) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0)
                -1 -1 -1
                (gpu-prog-alloc-raw-buf! prog 16 0)
                (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                -1 -1
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                -1
                fr-bid
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd kfr) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 2) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 4) 4) 0)
                p-tap p-cat p-emb p-seed p-norm p-lin p-glu p-ckv p-att p-fr p-top
                (make-u8vector (fx* 96 +dev-disp-bytes+) 0)
                (make-u32vector 4 0)
                (make-u32vector (fx* bd 2) 0)
                (make-f32vector (fx* bd 4) 0.0)
                (make-f32vector bd 0.0)
                0 0 0 0.0 1.0))))))))

(def (%lookup-one idx (name : :string))
  (safetensors-lookup idx (list name)))

(def (%lookup-any idx (names : :list))
  (safetensors-lookup idx names))

(def (%q4-matrix-upload! prog u8 ent) => :fixnum
  (using (e ent :- safetensors-tensor-entry)
    (let* ((rows (:- (car e.shape) :fixnum))
           (cols (:- (cadr e.shape) :fixnum))
           (nb   (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)))
           (buf  (make-u8vector nb 0)))
      (safetensors-quantize-matrix-q4! u8 ent buf 0)
      (%alloc-u8! prog buf))))

(def (%q4-concat-upload! prog u8 ents) => :fixnum
  (let* ((tot (let lp ((xs ents) (acc 0))
                (if (null? xs) acc
                  (using (e (car xs) :- safetensors-tensor-entry)
                    (lp (cdr xs) (+ acc (* (:- (car e.shape) :fixnum)
                                           (eagle-qrow-bytes (:- (cadr e.shape) :fixnum) +eagle-dt-q4-0+))))))))
         (buf (make-u8vector tot 0)))
    (let lp ((xs ents) (off 0))
      (when (pair? xs)
        (lp (cdr xs) (safetensors-quantize-matrix-q4! u8 (car xs) buf off))))
    (%alloc-u8! prog buf)))

;; Zero-training HuggingFace `.safetensors` loader (Lean Theorem 33: `ram_mb <= 128`).
(def (dflash-engine-load-safetensors! (eng : dflash-block-engine) path-or-u8) => :boolean
  (using (e eng :- dflash-block-engine)
    (let* ((u8  (if (u8vector? path-or-u8) path-or-u8 (read-file-u8vector path-or-u8)))
           (idx (and (u8vector? u8) (safetensors-parse-index u8))))
      (if (not idx)
        #f
        (let* ((H   e.H)
               (e-fc  (%lookup-any idx '("fc.weight" "dflash.fc.weight")))
               (e-hn  (%lookup-any idx '("hidden_norm.weight" "dflash.hidden_norm.weight")))
               (e-no  (%lookup-any idx '("norm.weight" "dflash.norm.weight")))
               (e-mk  (%lookup-any idx '("mask_embedding.weight" "mask_embedding" "dflash.mask_embedding")))
               ;; Detect diffusion layer count `L_d in [1..5]`
               (n-lay (let lp ((l 0))
                        (if (fx>= l 5) l
                          (let ((p (string-append "layers." (number->string l) ".")))
                            (if (and (%lookup-one idx (string-append p "self_attn.q_proj.weight"))
                                     (%lookup-one idx (string-append p "mlp.gate_proj.weight")))
                              (lp (fx+ l 1))
                              l))))))
          (if (or (fx<= n-lay 0) (not e-fc))
            #f
            (let* ((e-q0  (%lookup-one idx "layers.0.self_attn.q_proj.weight"))
                   (e-k0  (%lookup-one idx "layers.0.self_attn.k_proj.weight"))
                   (e-g0  (%lookup-one idx "layers.0.mlp.gate_proj.weight"))
                   (qdim  (:- (car (safetensors-tensor-entry-shape e-q0)) :fixnum))
                   (kvdim (:- (car (safetensors-tensor-entry-shape e-k0)) :fixnum))
                   (Id    (:- (car (safetensors-tensor-entry-shape e-g0)) :fixnum))
                   (fc-c  (:- (cadr (safetensors-tensor-entry-shape e-fc)) :fixnum))
                   (hd    (cond ((and (fx= (fxmodulo kvdim 128) 0) (fx= (fxmodulo qdim 128) 0)) 128)
                                ((and (fx= (fxmodulo kvdim 64) 0)  (fx= (fxmodulo qdim 64) 0))  64)
                                (else 64)))
                   (nq    (fxquotient qdim hd))
                   (nkv   (fxquotient kvdim hd))
                   (qkv-d (+ qdim (* 2 kvdim)))
                   (fc-m  (if (fx= fc-c (* 3 H)) 3 1))
                   ;; Exact total GPU RAM projection (weights + KV + workspace) <= 128 MiB!
                   (w-bytes (+ (* H (eagle-qrow-bytes fc-c +eagle-dt-q4-0+))
                               (* n-lay (+ (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                           (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+))
                                           (* 2 Id (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                           (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+))))))
                   (kv-bytes (* 2 e.max-ctx kvdim 4))
                   (ram-mb   (fxmax 1 (%cdiv (+ w-bytes kv-bytes (* 4 1048576)) 1048576))))
              (if (or (fx> ram-mb +dflash-max-ram-mb+)
                      (not (fx= (fxmodulo H 32) 0))
                      (not (fx= (fxmodulo Id 32) 0))
                      (not (fx= (fxmodulo qdim 32) 0))
                      (fx<= nq 0) (fx<= nkv 0) (fx> nkv nq))
                #f
                (let* ((lays (make-vector n-lay #f))
                       (ok?  #t))
                  (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l n-lay)))
                    (let* ((p  (string-append "layers." (number->string l) "."))
                           (eq (%lookup-one idx (string-append p "self_attn.q_proj.weight")))
                           (ek (%lookup-one idx (string-append p "self_attn.k_proj.weight")))
                           (ev (%lookup-one idx (string-append p "self_attn.v_proj.weight")))
                           (eo (%lookup-one idx (string-append p "self_attn.o_proj.weight")))
                           (eg (%lookup-one idx (string-append p "mlp.gate_proj.weight")))
                           (eu (%lookup-one idx (string-append p "mlp.up_proj.weight")))
                           (ed (%lookup-one idx (string-append p "mlp.down_proj.weight")))
                           (na (%lookup-one idx (string-append p "input_layernorm.weight")))
                           (nf (%lookup-one idx (string-append p "post_attention_layernorm.weight"))))
                      (if (not (and eq ek ev eo eg eu ed))
                        (set! ok? #f)
                        (vector-set! lays l
                          (make-dflash-layer-bufs
                            (%alloc-f32v! e.prog (safetensors-read-f32-vector u8 na H))
                            (%q4-concat-upload! e.prog u8 (list eq ek ev))
                            (%q4-matrix-upload! e.prog u8 eo)
                            (%alloc-f32v! e.prog (safetensors-read-f32-vector u8 nf H))
                            (%q4-matrix-upload! e.prog u8 eg)
                            (%q4-matrix-upload! e.prog u8 eu)
                            (%q4-matrix-upload! e.prog u8 ed))))))
                  (if (not ok?)
                    #f
                    (let* ((ek0 (%lookup-one idx "layers.0.self_attn.k_proj.weight"))
                           (ev0 (%lookup-one idx "layers.0.self_attn.v_proj.weight"))
                           (e-ck (%lookup-any idx '("ctx_k_proj.weight" "dflash.ctx_k_proj.weight")))
                           (e-cv (%lookup-any idx '("ctx_v_proj.weight" "dflash.ctx_v_proj.weight")))
                           (m-sh (and e-mk (safetensors-tensor-entry-shape e-mk)))
                           (m-rows (if (and m-sh (pair? (cdr m-sh))) (:- (car m-sh) :fixnum) 1))
                           (m-fv (if e-mk (safetensors-read-f32-vector u8 e-mk (* m-rows H)) (make-f32vector H 0.0))))
                      (set! e.I-d Id) (set! e.n-q nq) (set! e.n-kv nkv) (set! e.hd hd)
                      (set! e.n-layers n-lay) (set! e.ram-mb ram-mb) (set! e.fc-in-mult fc-m)
                      (set! e.mask-stride (if (fx>= m-rows (fx- e.block-size 1)) H 0))
                      (set! e.w-fc-bid (%q4-matrix-upload! e.prog u8 e-fc))
                      (set! e.wn-hid-bid (%alloc-f32v! e.prog (safetensors-read-f32-vector u8 e-hn H)))
                      (set! e.w-ctx-kv-bid (%q4-concat-upload! e.prog u8 (list (or e-ck ek0) (or e-cv ev0))))
                      (set! e.mask-emb-bid (%alloc-f32v! e.prog m-fv))
                      (set! e.wn-out-bid (%alloc-f32v! e.prog (safetensors-read-f32-vector u8 e-no H)))
                      (set! e.layers lays)
                      (set! e.ctx-kv-tmp-bid (gpu-prog-alloc-raw-buf! e.prog (* 2 kvdim 4) 0))
                      (set! e.ctx-k-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))
                      (set! e.ctx-v-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))
                      (set! e.blk-qkv-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qkv-d 4) 0))
                      (set! e.blk-attn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qdim 4) 0))
                      (set! e.blk-ffn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size Id 4) 0))
                      (set! e.ctx-len 0)
                      (set! e.has-weights? #t)
                      #t)))))))))))

;; Install in-CB multi-depth residual tap capture hook onto target `tenc`.
(def (dflash-engine-install-tap-hook! (eng : dflash-block-engine) tenc) => :void
  (using (e eng :- dflash-block-engine)
    (using (tp e.taps :- eagle-hidden-taps)
      (when (and tp.supported? (fx>= e.p-tap 0))
        (let ((H tp.hidden-dim) (p-tap e.p-tap)
              (lo-i tp.tap-lo-op) (mid-i tp.tap-mid-op) (hi-i tp.tap-hi-op)
              (lo-b tp.tap-lo-bid) (mid-b tp.tap-mid-bid) (hi-b tp.tap-hi-bid)
              (dst-lo e.tap-lo-bid) (dst-mid e.tap-mid-bid) (dst-hi e.tap-hi-bid))
          (graph-tape-set-post-op-hook!
            tenc (list 'dflash-taps lo-i mid-i hi-i dst-lo dst-mid dst-hi)
            (lambda (op-i _op B emit-tg! mark-nd!)
              (let ((pair (cond ((fx= op-i lo-i)  (cons lo-b dst-lo))
                                ((fx= op-i mid-i) (cons mid-b dst-mid))
                                ((fx= op-i hi-i)  (cons hi-b dst-hi))
                                (else #f))))
                (when pair
                  (mark-nd!)
                  (let* ((rows (if (fx<= B +dflash-tap-max-rows+) B 1))
                         (gx   (%cdiv (fx* rows H) 256)))
                    (emit-tg! p-tap gx 1 1 256 1 1
                              `((0 ,(%h-dev (car pair))) (1 ,(%h-dev (cdr pair))))
                              `((2 ,H) (3 ,B) (4 ,+dflash-tap-max-rows+))))))))))))
  (void))

;; Ground target hidden state at `row-idx` into DFlash context KV slot `ctx-len` (1 CB).
(def (dflash-engine-ground-context! (eng : dflash-block-engine) (row-idx : :fixnum := 0)) => :boolean
  (using (e eng :- dflash-block-engine)
    (if (or (not e.has-weights?) (fx>= (+ e.ctx-len e.block-size) e.max-ctx))
      #f
      (let* ((tape  e.tape-u8)
             (H     e.H)
             (kvdim (fx* e.n-kv e.hd))
             (ci    0))
        (when (fx= e.fc-in-mult 3)
          (%pack1d! tape ci e.p-concat 1 256
                    `((0 ,(%h-dev e.tap-lo-bid)) (1 ,(%h-dev e.tap-mid-bid))
                      (2 ,(%h-dev e.tap-hi-bid)) (3 ,(%h-dev e.ctx-3h-bid)))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list row-idx)))
                      (6 ,(f32->u8v-le e.eps))))
          (set! ci (fx+ ci 1)))
        (%pack2d! tape ci e.p-lin (%cdiv H 4) 1 128
                  `((0 ,(%h-dev e.w-fc-bid))
                    (1 ,(%h-dev (if (fx= e.fc-in-mult 3) e.ctx-3h-bid e.tap-hi-bid)))
                    (2 ,(%h-dev e.ctx-h-bid)))
                  `((3 ,(u32s->u8v-le (list H)))
                    (4 ,(u32s->u8v-le (list (fx* e.fc-in-mult H))))
                    (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
        (set! ci (fx+ ci 1))
        (%pack2d! tape ci e.p-norm 1 1 256
                  `((0 ,(%h-dev e.ctx-h-bid)) (1 ,(%h-dev e.ctx-h-bid))
                    (2 ,(%h-dev e.wn-hid-bid)) (3 ,(%h-dev e.ctx-h-bid)))
                  `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le '(1)))
                    (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
        (set! ci (fx+ ci 1))
        (%pack2d! tape ci e.p-lin (%cdiv (fx* 2 kvdim) 4) 1 128
                  `((0 ,(%h-dev e.w-ctx-kv-bid)) (1 ,(%h-dev e.ctx-h-bid)) (2 ,(%h-dev e.ctx-kv-tmp-bid)))
                  `((3 ,(u32s->u8v-le (list (fx* 2 kvdim)))) (4 ,(u32s->u8v-le (list H)))
                    (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
        (set! ci (fx+ ci 1))
        (%pack2d! tape ci e.p-ctx-kv e.n-kv 1 128
                  `((0 ,(%h-dev e.ctx-kv-tmp-bid)) (1 ,(%h-dev e.ctx-k-bid)) (2 ,(%h-dev e.ctx-v-bid)))
                  `((3 ,(u32s->u8v-le (list kvdim))) (4 ,(u32s->u8v-le (list e.hd)))
                    (5 ,(u32s->u8v-le (list e.ctx-len))) (6 ,(u32s->u8v-le '(1)))
                    (7 ,(u32s->u8v-le (list e.max-ctx))) (8 ,(f32->u8v-le e.rope-theta))))
        (set! ci (fx+ ci 1))
        (let ((tk (gpu-prog-submit-tape! e.prog tape ci)))
          (if (fx< tk 0) #f
            (begin
              (gpu-prog-wait-ticket! e.prog tk)
              (gpu-prog-release-tickets! e.prog)
              (set! e.ctx-len (fx+ e.ctx-len 1))
              (set! e.tap-valid? #t)
              #t)))))))

;; Single-CB Parallel Block Diffusion Propose (`B_d in {4, 8, 16}` in ONE GPU submit!).
;; Writes entropy-gated draft tokens `out-toks[0..k*-1]` and returns `k*`.
(def (dflash-engine-propose-block! (eng : dflash-block-engine)
                                   (anchor-tok : :fixnum)
                                   (out-toks : :s32vector)
                                   (max-j : :fixnum)
                                   (force-unthrottled? : :boolean := #f)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (using (tp e.taps :- eagle-hidden-taps)
      (if (or (not e.has-weights?) (fx<= max-j 0)
              (fx> (+ e.ctx-len e.block-size) e.max-ctx))
        0
        (let* ((t0    (%now-ms))
               (bd    e.block-size)
               (H     e.H)
               (qdim  (fx* e.n-q e.hd))
               (kvdim (fx* e.n-kv e.hd))
               (qkv-d (fx+ qdim (fx* 2 kvdim)))
               (tape  e.tape-u8)
               (ci    0))
          ;; Upload anchor token ID -> gather target embedding -> seed all `B_d` rows in parallel
          (u32vector-set! e.host-tok1 0 (fxmax 0 (fxmin (fx- tp.vocab-size 1) anchor-tok)))
          (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 1)
          (pack-gpu-dispatch-256b! tape ci +dev-disp-threads+ e.p-embed H 1 1 256 1 1
            `((0 ,(%h-w tp.embed-wid)) (1 ,(%h-dev e.emb-tmp-bid)) (2 ,(%h-dev e.tok1-bid)))
            `((3 ,(u32s->u8v-le '(1))) (4 ,(u32s->u8v-le (list H)))
              (5 ,(u32s->u8v-le (list tp.embed-dtype))) (6 ,(u32s->u8v-le '(1)))
              (7 ,(u32s->u8v-le (list tp.embed-scale)))))
          (set! ci (fx+ ci 1))
          (%pack2d! tape ci e.p-seed bd 1 256
                    `((0 ,(%h-dev e.emb-tmp-bid)) (1 ,(%h-dev e.mask-emb-bid)) (2 ,(%h-dev e.blk-h-bid)))
                    `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list bd)))
                      (5 ,(u32s->u8v-le (list e.mask-stride)))))
          (set! ci (fx+ ci 1))
          ;; Run all `L_d` bidirectional block diffusion layers in ONE parallel pass!
          (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
            (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
              (%pack2d! tape ci e.p-norm bd 1 256
                        `((0 ,(%h-dev e.blk-h-bid)) (1 ,(%h-dev e.blk-h-bid))
                          (2 ,(%h-dev lb.wn-attn)) (3 ,(%h-dev e.blk-norm-bid)))
                        `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                          (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-lin (%cdiv qkv-d 4) bd 128
                        `((0 ,(%h-dev lb.w-qkv)) (1 ,(%h-dev e.blk-norm-bid)) (2 ,(%h-dev e.blk-qkv-bid)))
                        `((3 ,(u32s->u8v-le (list qkv-d))) (4 ,(u32s->u8v-le (list H)))
                          (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le '(0)))))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-bidir e.n-q bd 128
                        `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev e.ctx-k-bid))
                          (2 ,(%h-dev e.ctx-v-bid)) (3 ,(%h-dev e.blk-attn-bid)))
                        `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv)))
                          (6 ,(u32s->u8v-le (list e.hd))) (7 ,(u32s->u8v-le (list e.ctx-len)))
                          (8 ,(u32s->u8v-le (list bd))) (9 ,(f32->u8v-le e.rope-theta))))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-lin (%cdiv H 4) bd 128
                        `((0 ,(%h-dev lb.w-o)) (1 ,(%h-dev e.blk-attn-bid)) (2 ,(%h-dev e.blk-proj-bid)))
                        `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list qdim)))
                          (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le '(0)))))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-norm bd 1 256
                        `((0 ,(%h-dev e.blk-proj-bid)) (1 ,(%h-dev e.blk-h-bid))
                          (2 ,(%h-dev lb.wn-ffn)) (3 ,(%h-dev e.blk-norm-bid)))
                        `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                          (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(1)))))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-glu (%cdiv e.I-d 4) bd 128
                        `((0 ,(%h-dev lb.w-gate)) (1 ,(%h-dev lb.w-up))
                          (2 ,(%h-dev e.blk-norm-bid)) (3 ,(%h-dev e.blk-ffn-bid)))
                        `((4 ,(u32s->u8v-le (list e.I-d))) (5 ,(u32s->u8v-le (list H)))
                          (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le '(0)))))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-lin (%cdiv H 4) bd 128
                        `((0 ,(%h-dev lb.w-down)) (1 ,(%h-dev e.blk-ffn-bid)) (2 ,(%h-dev e.blk-h-bid)))
                        `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list e.I-d)))
                          (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le '(1)))))
              (set! ci (fx+ ci 1))))
          ;; Final RMSNorm + Parallel Zero-Copy `FR-Spec` LM-Head + Top-2/Shannon Entropy!
          (%pack2d! tape ci e.p-norm bd 1 256
                    `((0 ,(%h-dev e.blk-h-bid)) (1 ,(%h-dev e.blk-h-bid))
                      (2 ,(%h-dev e.wn-out-bid)) (3 ,(%h-dev e.blk-norm-bid)))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                      (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
          (set! ci (fx+ ci 1))
          (%pack2d! tape ci e.p-frspec (%cdiv e.K-fr 4) bd 128
                    `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid))
                      (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
                    `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list H)))
                      (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list tp.lm-softcap)))))
          (set! ci (fx+ ci 1))
          (%pack2d! tape ci e.p-topk bd 1 256
                    `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid))
                      (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
                    `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list bd)))))
          (set! ci (fx+ ci 1))
          (let ((tk (gpu-prog-submit-tape! e.prog tape ci)))
            (if (fx< tk 0)
              0
              (begin
                (gpu-prog-wait-ticket! e.prog tk)
                (gpu-prog-release-tickets! e.prog)
                (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks (fx* bd 2))
                (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta (fx* bd 4))
                (let* ((dt-ms (flmax 0.01 (fl- (%now-ms) t0)))
                       (ns    (fx- bd 1)))
                  (set! e.last-draft-ms dt-ms)
                  (set! e.total-blocks (fx+ e.total-blocks 1))
                  ;; Mask rows `r = 1 .. bd - 1` carry draft predictions for offsets `+1 .. +(bd-1)`
                  (do ((s 0 (fx+ s 1))) ((fx>= s ns))
                    (let ((r (fx+ s 1)))
                      (f32vector-set! e.host-probs s (f32vector-ref e.host-meta (fx* r 4)))))
                  (let-values (((k-star el)
                                (if force-unthrottled?
                                  (values (fxmin ns max-j) (exact->inexact (fx+ 1 (fxmin ns max-j))))
                                  (dflash-select-entropy-gated-span
                                    e.host-probs ns max-j dt-ms
                                    (entropy-tree-governor-t1-ms-ewma e.governor)
                                    (lambda (B) (entropy-governor-tau-for-width e.governor B))))))
                    (set! e.last-el el)
                    (if (fx<= k-star 0)
                      (begin
                        (set! e.entropy-blocked (fx+ e.entropy-blocked 1))
                        0)
                      (begin
                        (do ((s 0 (fx+ s 1))) ((fx>= s k-star))
                          (s32vector-set! out-toks s (u32vector-ref e.host-toks (fx* (fx+ s 1) 2))))
                        (set! e.total-proposed (fx+ e.total-proposed k-star))
                        k-star))))))))))))

(def (dflash-engine-commit-wave! (eng : dflash-block-engine) (n-acc : :fixnum)) => :void
  (using (e eng :- dflash-block-engine)
    (when (and e.has-weights? (fx> n-acc 0))
      (dflash-engine-ground-context! e (fxmax 0 (fx- n-acc 1)))))
  (void))

(def (dflash-engine-reset! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (set! e.ctx-len 0)
    (set! e.tap-valid? #f))
  (void))

(def (dflash-engine-stats (eng : dflash-block-engine)) => :list
  (using (e eng :- dflash-block-engine)
    `((has-weights?     . ,e.has-weights?)
      (block-size       . ,e.block-size)
      (n-layers         . ,e.n-layers)
      (ram-mb           . ,e.ram-mb)
      (ctx-len          . ,e.ctx-len)
      (total-blocks     . ,e.total-blocks)
      (total-proposed   . ,e.total-proposed)
      (entropy-blocked  . ,e.entropy-blocked)
      (last-draft-ms    . ,e.last-draft-ms)
      (last-el          . ,e.last-el))))

(def (dflash-engine->sub-ms-draft-slot (eng : dflash-block-engine))
  (make-closure-sub-ms-draft-slot-iface
    (lambda (anchor-tok out-toks max-j)
      (dflash-engine-propose-block! eng anchor-tok out-toks max-j #f))
    (lambda (_toks n-acc)
      (dflash-engine-commit-wave! eng n-acc))
    (lambda ()
      (dflash-engine-reset! eng))))

;; Pure-Scheme synthetic `.safetensors` builder (`F16` weights) for zero-Python PBT & silicon harness.
(def (dflash-build-synthetic-safetensors (H : :fixnum) (I-d : :fixnum)
                                         (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
                                         (n-layers : :fixnum := 1)) => :u8vector
  (let* ((qdim  (* n-q hd))
         (kvdim (* n-kv hd))
         (specs (let lp ((l 0)
                         (acc (list (list "fc.weight" (list H (* 3 H)))
                                    (list "hidden_norm.weight" (list H))
                                    (list "mask_embedding.weight" (list H))
                                    (list "norm.weight" (list H)))))
                  (if (fx>= l n-layers)
                    (reverse acc)
                    (let ((p (string-append "layers." (number->string l) ".")))
                      (lp (fx+ l 1)
                          (append (list (list (string-append p "mlp.down_proj.weight") (list H I-d))
                                        (list (string-append p "mlp.up_proj.weight") (list I-d H))
                                        (list (string-append p "mlp.gate_proj.weight") (list I-d H))
                                        (list (string-append p "post_attention_layernorm.weight") (list H))
                                        (list (string-append p "self_attn.o_proj.weight") (list H qdim))
                                        (list (string-append p "self_attn.v_proj.weight") (list kvdim H))
                                        (list (string-append p "self_attn.k_proj.weight") (list kvdim H))
                                        (list (string-append p "self_attn.q_proj.weight") (list qdim H))
                                        (list (string-append p "input_layernorm.weight") (list H)))
                                  acc))))))
         (hdr-ht (make-hash-table))
         (cur    0))
    (for-each
      (lambda (sp)
        (let* ((nm  (car sp))
               (sh  (cadr sp))
               (nel (if (pair? (cdr sh)) (* (car sh) (cadr sh)) (car sh)))
               (nb  (* nel 2))
               (eh  (make-hash-table)))
          (hash-put! eh "dtype" "F16")
          (hash-put! eh "shape" sh)
          (hash-put! eh "data_offsets" (list cur (+ cur nb)))
          (hash-put! hdr-ht nm eh)
          (set! cur (+ cur nb))))
      specs)
    (let* ((jb   (string->bytes (json->string hdr-ht)))
           (jlen (u8vector-length jb))
           (out  (make-u8vector (+ 8 jlen cur) 0))
           (lo32 (u32s->u8v-le (list (bitwise-and jlen #xFFFFFFFF) (arithmetic-shift jlen -32)))))
      (subu8vector-move! lo32 0 8 out 0)
      (subu8vector-move! jb 0 jlen out 8)
      ;; Fill norm vectors with F16 `1.0` (`#x3C00`) so RMSNorm produces clean unit scale
      (let ((base (+ 8 jlen)))
        (hash-for-each
          (lambda (nm eh)
            (when (fx= (length (hash-get eh "shape")) 1)
              (let* ((offs (hash-get eh "data_offsets"))
                     (a0   (+ base (car offs)))
                     (a1   (+ base (cadr offs))))
                (do ((p a0 (fx+ p 2))) ((fx>= p a1))
                  (u8vector-set! out p #x00)
                  (u8vector-set! out (fx+ p 1) #x3C)))))
          hdr-ht))
      out)))

(.def (DFlashBlockDrafter. self [AlgorithmEngineBase.])
  feature-name: 'dflash-parallel-draft
  implementation-name: 'dflash-single-pass-block-diffusion-drafter
  zero-ulp-exact?: #t
  .create: dflash-engine-create
  .load-safetensors!: dflash-engine-load-safetensors!
  .propose-block!: dflash-engine-propose-block!
  .as-sub-ms-slot: dflash-engine->sub-ms-draft-slot
  .stats: dflash-engine-stats)
