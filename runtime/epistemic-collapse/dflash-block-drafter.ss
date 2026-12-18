;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Parallel Single-Pass Block-Diffusion (`DFlash`) Speculative
;;; Drafter Runtime, Zero-Training HuggingFace `.safetensors` Loader,
;;; `Q4_0_GPU` MMA Weight Packer, & Multi-Branch Tree / `SubMsDraftSlotIface`
;;; Driver (`runtime/epistemic-collapse/dflash-block-drafter.ss`).
;;; Strictly ZERO engine-side training, ZERO Python, ZERO C/FFI, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "dflash-tree-builder.ss"
        "dflash-config-and-taps.ss"
        "features/jacobi-lookahead/types.ss"
        "features/jacobi-lookahead/engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-read-file-u8vector))

(export
  +dflash-max-ram-mb+
  +dflash-default-block-size+
  (struct-out dflash-layer-bufs)
  (struct-out dflash-block-engine)
  dflash-select-entropy-gated-span
  dflash-build-entropy-tree!
  dflash-build-synthetic-safetensors
  dflash-engine-create
  dflash-engine-load-safetensors!
  dflash-engine-refresh-frspec!
  dflash-engine-install-tap-hook!
  dflash-engine-ground-context!
  dflash-engine-ground-context-span!
  dflash-engine-rollback-ctx!
  dflash-engine-propose-block!
  dflash-engine-propose-tree!
  dflash-engine-commit-wave!
  dflash-engine-reset!
  dflash-engine-stats
  dflash-engine->sub-ms-draft-slot
  DFlashBlockDrafter.)

(def +dflash-max-ram-mb+         128)
(def +dflash-default-block-size+ 8)
(def +dflash-tap-max-rows+       16)
(def +dflash-max-frspec-k+       18432)
(def +dflash-q4gpu-tile-bytes+   1152)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (host-clock-now-s)))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))
(def (%pack1d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(defstruct dflash-layer-bufs
  ((wn-attn : :fixnum) (w-qkv : :fixnum) (w-kv : :fixnum) (wn-q : :fixnum) (wn-k : :fixnum)
   (w-o : :fixnum) (wn-ffn : :fixnum) (w-gate : :fixnum) (w-up : :fixnum) (w-down : :fixnum)
   (ctx-k-bid : :fixnum) (ctx-v-bid : :fixnum))
  transparent: #t final: #t)

(defstruct dflash-block-engine
  (prog (taps : eagle-hidden-taps) (governor : entropy-tree-governor)
   (has-weights? : :boolean) (packed-q4gpu? : :boolean)
   (H : :fixnum) (I-d : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum) (n-layers : :fixnum)
   (block-size : :fixnum) (max-ctx : :fixnum) (ctx-len : :fixnum) (K-fr : :fixnum)
   (eps : :flonum) (rope-theta : :flonum) (ram-mb : :fixnum) (tap-valid? : :boolean)
   (fc-in-mult : :fixnum) (mask-stride : :fixnum) (per-layer-ctx-kv? : :boolean)
   (k-taps : :fixnum) (tap-ops : :s32vector) (tap-src-bids : :s32vector) (tap-dst-bids : :s32vector) (w-fc-slices : :s32vector)
   (w-fc-bid : :fixnum) (wn-hid-bid : :fixnum) (w-ctx-kv-bid : :fixnum) (wn-ctx-k-bid : :fixnum)
   (mask-emb-bid : :fixnum) (wn-out-bid : :fixnum) (layers : :vector)
   (tap-lo-bid : :fixnum) (tap-mid-bid : :fixnum) (tap-hi-bid : :fixnum)
   (ctx-3h-bid : :fixnum) (ctx-h-bid : :fixnum) (ctx-kv-tmp-bid : :fixnum) (ctx-k-bid : :fixnum) (ctx-v-bid : :fixnum)
   (tok1-bid : :fixnum) (emb-tmp-bid : :fixnum) (blk-h-bid : :fixnum) (blk-norm-bid : :fixnum)
   (blk-qkv-bid : :fixnum) (blk-attn-bid : :fixnum) (blk-proj-bid : :fixnum) (blk-ffn-bid : :fixnum)
   (frspec-ids-bid : :fixnum) (fr-q4gpu-bid : :fixnum) (logits-bid : :fixnum) (out-toks-bid : :fixnum) (out-meta-bid : :fixnum)
   (p-tap : :fixnum) (p-concat : :fixnum) (p-ctx-concat : :fixnum) (p-embed : :fixnum) (p-seed : :fixnum)
   (p-norm : :fixnum) (p-qknorm : :fixnum) (p-lin : :fixnum) (p-glu : :fixnum) (p-pack-q4gpu : :fixnum)
   (p-q4-lin-m8 : :fixnum) (p-q4-lin-m16 : :fixnum) (p-q4-glu-m8 : :fixnum) (p-q4-glu-m16 : :fixnum)
   (p-ctx-kv : :fixnum) (p-bidir : :fixnum) (p-frspec : :fixnum) (p-frspec-blk : :fixnum) (p-frspec-pack : :fixnum) (p-topk : :fixnum)
   (p-lm-amx : :fixnum) (p-argred : :fixnum) (amx-val-bid : :fixnum) (amx-idx-bid : :fixnum)
   (tape-u8 : :u8vector) (host-tok1 : :u32vector) (host-toks : :u32vector) (host-meta : :f32vector) (host-probs : :f32vector)
   (total-blocks : :fixnum) (total-proposed : :fixnum) (total-tree-forks : :fixnum) (entropy-blocked : :fixnum)
   (cooldown-rem : :fixnum) (consec-blocks : :fixnum) (last-prop-n : :fixnum) (emp-p-ewma : :flonum)
   (last-draft-ms : :flonum) (last-el : :flonum))
  transparent: #t final: #t)

(def (%frspec-pso-for-dtype prog (dt : :fixnum) (blk? : :boolean)) => :fixnum
  (if blk?
    (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_blk_q4_0_b"))
          ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_blk_q6_k_b"))
          ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_blk_q8_0_b"))
          (else -1))
    (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_q4_0_b"))
          ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_q6_k_b"))
          ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_q8_0_b"))
          (else -1))))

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
               (p-fr    (%frspec-pso-for-dtype prog tp.lm-dtype #f))
               (p-frb   (%frspec-pso-for-dtype prog tp.lm-dtype #t))
               (p-frpk  (%pso1 prog "mg_dflash_pack_frspec_q4gpu"))
               (p-tap   (%pso1 prog "mg_eagle_tap_copy_b"))
               (p-cat   (%pso1 prog "mg_eagle_concat_norm_b1"))
               (p-ccat  (%pso1 prog "mg_dflash_ctx_concat_b"))
               (p-emb   (%pso1 prog "mg_embed_gather_b"))
               (p-seed  (%pso1 prog "mg_dflash_block_seed_b"))
               (p-norm  (%pso1 prog "mg_dflash_rmsnorm_b"))
               (p-qkn   (%pso1 prog "mg_dflash_qk_rmsnorm_b"))
               (p-lin   (%pso1 prog "mg_dflash_q4_lin_b"))
               (p-glu   (%pso1 prog "mg_dflash_q4_glu_b"))
               (p-pk4   (%pso1 prog "mg_pack_q4_gpu_tile"))
               (p-ql8   (%pso1 prog "mg_qmm_q4gpu_m8"))
               (p-ql16  (%pso1 prog "mg_qmm_q4gpu_m16"))
               (p-qg8   (%pso1 prog "mg_glu_q4gpu_m8"))
               (p-qg16  (%pso1 prog "mg_glu_q4gpu_m16"))
               (p-ckv   (%pso1 prog "mg_dflash_ctx_kv_write_b"))
               (p-att   (%pso1 prog "mg_dflash_bidir_attn_b"))
               (p-top   (%pso1 prog "mg_dflash_block_topk_entropy_b"))
               (p-lmx   (if (and (fx> V kfr) (fx<= bd 16)) (gpu-prog-resolve-pso! prog 1 "mg_lmhead_amx" 6 1 tp.lm-dtype 1 1) -1))
               (p-arg   (if (fx>= p-lmx 0) (%pso1 prog "mg_argmax_reduce_b") -1)))
          (if (or (fx< p-fr 0) (fx< p-seed 0) (fx< p-norm 0) (fx< p-lin 0)
                  (fx< p-glu 0) (fx< p-ckv 0) (fx< p-att 0) (fx< p-top 0))
            #f
            (let* ((tap-b  (fx* (fx* +dflash-tap-max-rows+ H) 4))
                   (t-lo   (gpu-prog-alloc-raw-buf! prog tap-b 0))
                   (t-mid  (gpu-prog-alloc-raw-buf! prog tap-b 0))
                   (t-hi   (gpu-prog-alloc-raw-buf! prog tap-b 0))
                   (fr-u32 (make-u32vector kfr 0))
                   (fr-bid (gpu-prog-alloc-raw-buf! prog (fx* kfr 4) 0))
                   (amx-nb (if (and (fx>= p-lmx 0) (fx>= p-arg 0)) (%cdiv V 64) 0))
                   (amx-vb (if (fx> amx-nb 0) (gpu-prog-alloc-raw-buf! prog (fx* (fx* amx-nb bd) 4) 0) -1))
                   (amx-ib (if (fx> amx-nb 0) (gpu-prog-alloc-raw-buf! prog (fx* (fx* amx-nb bd) 4) 0) -1)))
              (do ((i 0 (fx+ i 1))) ((fx>= i kfr)) (u32vector-set! fr-u32 i i))
              (gpu-prog-write-u32! prog fr-bid 0 fr-u32 kfr)
              (make-dflash-block-engine
                prog taps egov #f #f H 0 0 0 0 0 bd mctx 0 kfr 1e-6 1000000.0 0 #f 3 0 #f 0 '#s32() '#s32() '#s32() '#s32()
                -1 -1 -1 -1 -1 -1 '#()
                t-lo t-mid t-hi
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* +dflash-tap-max-rows+ (fx* 3 H)) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* +dflash-tap-max-rows+ H) 4) 0)
                -1 -1 -1
                (gpu-prog-alloc-raw-buf! prog 16 0)
                (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                -1 -1
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                -1
                fr-bid
                -1
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd kfr) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 2) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 4) 4) 0)
                p-tap p-cat p-ccat p-emb p-seed p-norm p-qkn p-lin p-glu
                p-pk4 p-ql8 p-ql16 p-qg8 p-qg16 p-ckv p-att p-fr p-frb p-frpk p-top
                p-lmx p-arg amx-vb amx-ib
                (make-u8vector (fx* 128 +dev-disp-bytes+) 0)
                (make-u32vector 4 0)
                (make-u32vector (fx* bd 2) 0)
                (make-f32vector (fx* bd 4) 0.0)
                (make-f32vector bd 0.0)
                0 0 0 0 0 0 0 0.72 0.0 1.0))))))))

(def (%lookup-any idx (names : :list)) (safetensors-lookup idx names))
(def (%lookup-layer idx (pfx : :string) (l : :fixnum) (suffix : :string))
  (safetensors-lookup idx (list (string-append pfx "layers." (number->string l) "." suffix))))

;; Zero-training HuggingFace `.safetensors` loader (Lean Theorems 33-34: `ram_mb <= 128`,
;; `model.` prefix + optional per-head `q_norm`/`k_norm`, `hd <= 256`, zero-bloat `Q4_0_GPU` pack!).
(def (dflash-engine-load-safetensors! (eng : dflash-block-engine) path-or-u8) => :boolean
  (using (e eng :- dflash-block-engine)
    (let* ((cfg (dflash-read-sibling-config path-or-u8))
           (u8  (if (u8vector? path-or-u8) path-or-u8 (host-storage-read-file-u8vector path-or-u8)))
           (idx (and (u8vector? u8) (safetensors-parse-index u8))))
      (if (not idx)
        #f
        (let* ((H     e.H)
               (pfx   (cond
                        ((safetensors-lookup idx '("layers.0.self_attn.q_proj.weight")) "")
                        ((safetensors-lookup idx '("model.layers.0.self_attn.q_proj.weight")) "model.")
                        ((safetensors-lookup idx '("dflash.layers.0.self_attn.q_proj.weight")) "dflash.")
                        (else "")))
               (e-fc  (%lookup-any idx '("fc.weight" "model.fc.weight" "dflash.fc.weight")))
               (e-hn  (%lookup-any idx '("hidden_norm.weight" "model.hidden_norm.weight" "dflash.hidden_norm.weight")))
               (e-no  (%lookup-any idx '("norm.weight" "model.norm.weight" "dflash.norm.weight")))
               (e-mk  (%lookup-any idx '("mask_embedding.weight" "mask_embedding" "model.mask_embedding.weight" "dflash.mask_embedding")))
               (e-ck  (%lookup-any idx '("ctx_k_proj.weight" "model.ctx_k_proj.weight" "dflash.ctx_k_proj.weight")))
               (e-cv  (%lookup-any idx '("ctx_v_proj.weight" "model.ctx_v_proj.weight" "dflash.ctx_v_proj.weight")))
               (pl-kv? (and (not e-ck) (not e-cv)))
               (max-l (:- (.@ DFlashDrafterPolicy. max-draft-layers) :fixnum))
               (n-lay (let lp ((l 0))
                        (if (fx>= l max-l) l
                          (if (and (%lookup-layer idx pfx l "self_attn.q_proj.weight")
                                   (%lookup-layer idx pfx l "mlp.gate_proj.weight"))
                            (lp (fx+ l 1))
                            l)))))
          (if (or (fx<= n-lay 0) (not e-fc))
            #f
            (let* ((e-q0  (%lookup-layer idx pfx 0 "self_attn.q_proj.weight"))
                   (e-k0  (%lookup-layer idx pfx 0 "self_attn.k_proj.weight"))
                   (e-g0  (%lookup-layer idx pfx 0 "mlp.gate_proj.weight"))
                   (e-qn0 (%lookup-layer idx pfx 0 "self_attn.q_norm.weight"))
                   (qdim  (:- (car (safetensors-tensor-entry-shape e-q0)) :fixnum))
                   (kvdim (:- (car (safetensors-tensor-entry-shape e-k0)) :fixnum))
                   (Id    (:- (car (safetensors-tensor-entry-shape e-g0)) :fixnum))
                   (fc-c  (:- (cadr (safetensors-tensor-entry-shape e-fc)) :fixnum))
                   (hd    (cond
                            (e-qn0 (:- (car (safetensors-tensor-entry-shape e-qn0)) :fixnum))
                            ((and (fx= (fxmodulo kvdim 256) 0) (fx= (fxmodulo qdim 256) 0)
                                  (fx>= qdim 4096) (fx>= kvdim 1024)) 256)
                            ((and (fx= (fxmodulo kvdim 128) 0) (fx= (fxmodulo qdim 128) 0)) 128)
                            (else 64)))
                   (nq    (fxquotient qdim hd))
                   (nkv   (fxquotient kvdim hd))
                   (qkv-d (+ qdim (* 2 kvdim)))
                   (fc-m  (if (and (fx> fc-c 0) (fx= (fxmodulo fc-c H) 0)) (fxquotient fc-c H) 1))
                   (tp    e.taps)
                   (can-fr-q4? (and (fx= (eagle-hidden-taps-lm-dtype tp) 2)
                                    (fx= (eagle-hidden-taps-lm-softcap tp) 0)
                                    (fx>= e.p-frspec-pack 0)
                                    (fx>= e.p-q4-lin-m8 0) (fx>= e.p-q4-lin-m16 0)
                                    (fx= (fxmodulo H 64) 0)))
                   (fr-q4-bytes (if can-fr-q4? (* (%cdiv e.K-fr 32) (fxquotient H 64) +dflash-q4gpu-tile-bytes+) 0))
                   (kv-w-b  (if pl-kv? (* n-lay 2 kvdim (eagle-qrow-bytes H +eagle-dt-q4-0+)) 0))
                   (w-bytes (+ (* H (eagle-qrow-bytes fc-c +eagle-dt-q4-0+)) fr-q4-bytes kv-w-b
                               (* n-lay (+ (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                           (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+))
                                           (* 2 Id (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                           (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+))))))
                   (kv-bytes (* (if pl-kv? n-lay 1) 2 e.max-ctx kvdim 4))
                   (ram-mb   (fxmax 1 (%cdiv (+ w-bytes kv-bytes (* 4 1048576)) 1048576)))
                   (max-ram  (dflash-effective-max-ram-mb))
                   (can-pk?  (and (fx>= e.p-pack-q4gpu 0)
                                  (fx>= e.p-q4-lin-m8 0) (fx>= e.p-q4-lin-m16 0)
                                  (fx>= e.p-q4-glu-m8 0) (fx>= e.p-q4-glu-m16 0)
                                  (fx= (fxmodulo H 64) 0)
                                  (fx= (fxmodulo qdim 64) 0)
                                  (fx= (fxmodulo Id 64) 0))))
              (if (or (fx> ram-mb max-ram)
                      (fx<= hd 0) (fx> hd 256)
                      (not (fx= (fxmodulo H 32) 0))
                      (not (fx= (fxmodulo Id 32) 0))
                      (not (fx= (fxmodulo qdim 32) 0))
                      (fx<= nq 0) (fx<= nkv 0) (fx> nkv nq))
                #f
                (let* ((max-raw (if can-pk?
                                  (max (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                       (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+))
                                       (* Id (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                       (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+)))
                                  0))
                       (raw-tmp (if can-pk? (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-raw) 0) -1))
                       (pk?     (and can-pk? (fx>= raw-tmp 0)))
                       (src-len (u8vector-length u8))
                       (k-hit   (dflash-kdfl-try-load path-or-u8 src-len))
                       (kdfl    (or k-hit (and (string? path-or-u8) (make-hash-table))))
                       (lays    (dflash-upload-layers! e.prog u8 idx pfx n-lay H hd kvdim e.max-ctx pk? pl-kv? e.p-pack-q4gpu raw-tmp e.tape-u8 make-dflash-layer-bufs kdfl))
                       (ok?     (and lays #t)))
                  (if (not ok?)
                    #f
                    (let* ((ek0  (%lookup-layer idx pfx 0 "self_attn.k_proj.weight"))
                           (ev0  (%lookup-layer idx pfx 0 "self_attn.v_proj.weight"))
                           (m-sh (and e-mk (safetensors-tensor-entry-shape e-mk)))
                           (m-rows (if (and m-sh (pair? (cdr m-sh))) (:- (car m-sh) :fixnum) 1))
                           (mtok (if (dflash-checkpoint-config? cfg) (dflash-checkpoint-config-mask-token-id (:- cfg dflash-checkpoint-config)) -1))
                           (tids (if (dflash-checkpoint-config? cfg) (dflash-checkpoint-config-target-layer-ids (:- cfg dflash-checkpoint-config)) '()))
                           (use-mt? (and (pair? tids) (fx= (length tids) fc-m)))
                           (k0-norm (dflash-layer-bufs-wn-k (vector-ref lays 0))))
                      (when (dflash-checkpoint-config? cfg)
                        (let ((cc (:- cfg dflash-checkpoint-config)))
                          (set! e.eps (dflash-checkpoint-config-rms-norm-eps cc))
                          (set! e.rope-theta (dflash-checkpoint-config-rope-theta cc))))
                      (set! e.I-d Id) (set! e.n-q nq) (set! e.n-kv nkv) (set! e.hd hd)
                      (set! e.n-layers n-lay) (set! e.ram-mb ram-mb) (set! e.fc-in-mult fc-m)
                      (set! e.packed-q4gpu? pk?) (set! e.per-layer-ctx-kv? pl-kv?)
                      (set! e.mask-stride (if (and e-mk (fx>= m-rows (fx- e.block-size 1))) H 0))
                      (if use-mt?
                        (let-values (((tops tbids) (discover-dflash-layer-taps e.prog tids (:- (.@ DFlashDrafterPolicy. layer-id-offset) :fixnum))))
                          (let ((slices (and tops (dflash-upload-fc-slices! e.prog u8 e-fc fc-m H kdfl))))
                            (if (not (and tops tbids slices))
                              (set! ok? #f)
                              (let ((dsts (make-s32vector fc-m -1))
                                    (tb   (fx* (fx* +dflash-tap-max-rows+ H) 4)))
                                (do ((t 0 (fx+ t 1))) ((fx>= t fc-m))
                                  (s32vector-set! dsts t (gpu-prog-alloc-raw-buf! e.prog tb 0)))
                                (set! e.k-taps fc-m) (set! e.tap-ops tops) (set! e.tap-src-bids tbids)
                                (set! e.tap-dst-bids dsts) (set! e.w-fc-slices slices) (set! e.w-fc-bid -1)))))
                        (set! e.w-fc-bid (dflash-upload-matrix! e.prog u8 e-fc #f -1 -1 e.tape-u8)))
                      (if (not ok?)
                        #f
                        (begin
                          (set! e.wn-hid-bid (dflash-alloc-f32v! e.prog (safetensors-read-f32-vector u8 e-hn H)))
                          (unless pl-kv?
                            (set! e.w-ctx-kv-bid (dflash-upload-concat! e.prog u8 (list (or e-ck ek0) (or e-cv ev0)) #f -1 -1 e.tape-u8))
                            (set! e.wn-ctx-k-bid (if e-ck -1 k0-norm))
                            (set! e.ctx-k-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))
                            (set! e.ctx-v-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0)))
                          (set! e.mask-emb-bid
                            (cond
                              (e-mk (dflash-alloc-f32v! e.prog (safetensors-read-f32-vector u8 e-mk (* m-rows H))))
                              ((fx>= mtok 0) (let ((mb (dflash-build-mask-embedding! e.prog tp e.p-embed e.tok1-bid mtok e.tape-u8)))
                                               (if (fx>= mb 0) mb (dflash-alloc-f32v! e.prog (make-f32vector H 0.0)))))
                              (else (dflash-alloc-f32v! e.prog (make-f32vector H 0.0)))))
                          (set! e.wn-out-bid (dflash-alloc-f32v! e.prog (safetensors-read-f32-vector u8 e-no H)))
                          (set! e.layers lays)
                          (set! e.ctx-kv-tmp-bid (gpu-prog-alloc-raw-buf! e.prog (* +dflash-tap-max-rows+ 2 kvdim 4) 0))
                          (set! e.blk-qkv-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qkv-d 4) 0))
                          (set! e.blk-attn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qdim 4) 0))
                          (set! e.blk-ffn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size Id 4) 0))
                          (when can-fr-q4?
                            (let ((fbid (gpu-prog-alloc-raw-buf! e.prog fr-q4-bytes 0)))
                              (when (fx>= fbid 0)
                                (%pack2d! e.tape-u8 0 e.p-frspec-pack (%cdiv e.K-fr 32) (fxquotient H 64) 128
                                          `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev fbid)))
                                          `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list H)))))
                                (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                                  (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
                                  (gpu-prog-release-tickets! e.prog))
                                (set! e.fr-q4gpu-bid fbid))))
                          (when (and (not k-hit) (hash-table? kdfl))
                            (dflash-kdfl-save! path-or-u8 src-len kdfl))
                          (set! e.ctx-len 0)
                          (set! e.has-weights? #t)
                          #t)))))))))))))

;; Refresh FR-Spec shortlist with active context tokens (critical for CJK/code vocab coverage!).
(def (dflash-engine-refresh-frspec! (eng : dflash-block-engine) ctx-toks) => :void
  (using (e eng :- dflash-block-engine)
    (when (and e.has-weights? (fx>= e.frspec-ids-bid 0) (fx< e.fr-q4gpu-bid 0))
      (let-values (((ids n) (eagle-build-frspec-ids-u32 (eagle-hidden-taps-vocab-size e.taps) ctx-toks e.K-fr #f)))
        (when (fx> n 0) (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 ids n)))))
  (void))

;; Install in-CB multi-depth residual tap capture hook onto target `tenc`.
(def (dflash-engine-install-tap-hook! (eng : dflash-block-engine) tenc) => :void
  (using (e eng :- dflash-block-engine)
    (using (tp e.taps :- eagle-hidden-taps)
      (when (and tp.supported? (fx>= e.p-tap 0))
        (let ((H tp.hidden-dim) (p-tap e.p-tap))
          (if (fx> e.k-taps 0)
            (let ((kt e.k-taps) (tops e.tap-ops) (tsrcs e.tap-src-bids) (tdsts e.tap-dst-bids))
              (graph-tape-set-post-op-hook!
                tenc (list 'dflash-mtaps kt tops tdsts)
                (lambda (op-i _op B emit-tg! mark-nd!)
                  (let lp ((t 0))
                    (when (fx< t kt)
                      (when (fx= op-i (s32vector-ref tops t))
                        (mark-nd!)
                        (let* ((rows (if (fx<= B +dflash-tap-max-rows+) B 1))
                               (gx   (%cdiv (fx* rows H) 256)))
                          (emit-tg! p-tap gx 1 1 256 1 1
                                    `((0 ,(%h-dev (s32vector-ref tsrcs t))) (1 ,(%h-dev (s32vector-ref tdsts t))))
                                    `((2 ,H) (3 ,B) (4 ,+dflash-tap-max-rows+)))))
                      (lp (fx+ t 1)))))))
            (let ((lo-i tp.tap-lo-op) (mid-i tp.tap-mid-op) (hi-i tp.tap-hi-op)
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
                                  `((2 ,H) (3 ,B) (4 ,+dflash-tap-max-rows+))))))))))))))
  (void))

;; Ground `n-rows` accepted target hidden states `[row-start .. +n-rows)` into DFlash
;; context KV slots `[ctx-len .. +g)` in ONE single CommandBuffer (Lean Theorem 34!).
(def (dflash-engine-ground-context-span! (eng : dflash-block-engine)
                                         (row-start : :fixnum := 0)
                                         (n-rows : :fixnum := 1)) => :boolean
  (using (e eng :- dflash-block-engine)
    (let* ((avail (fx- (fx- e.max-ctx e.block-size) e.ctx-len))
           (g     (fxmin (fxmax 0 n-rows) (fxmin avail (fx- +dflash-tap-max-rows+ (fxmax 0 row-start))))))
      (if (or (not e.has-weights?) (fx<= g 0))
        #f
        (let* ((tape  e.tape-u8)
               (H     e.H)
               (kvdim (fx* e.n-kv e.hd))
               (ci    0))
          (if (fx> e.k-taps 0)
            (let ((row-boff (fx* (fx* (fxmax 0 row-start) H) 4)))
              (do ((t 0 (fx+ t 1))) ((fx>= t e.k-taps))
                (%pack2d! tape ci e.p-lin (%cdiv H 4) g 128
                          `((0 ,(%h-dev (s32vector-ref e.w-fc-slices t)))
                            (1 ,(%h-dev (s32vector-ref e.tap-dst-bids t)) ,row-boff)
                            (2 ,(%h-dev e.ctx-h-bid)))
                          `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list H)))
                            (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le (list (if (fx= t 0) 0 1))))))
                (set! ci (fx+ ci 1))))
            (begin
              (when (fx= e.fc-in-mult 3)
                (if (and (fx>= e.p-ctx-concat 0) (or (fx> g 1) (fx= row-start 0)))
                  (%pack1d! tape ci e.p-ctx-concat g 256
                            `((0 ,(%h-dev e.tap-lo-bid)) (1 ,(%h-dev e.tap-mid-bid))
                              (2 ,(%h-dev e.tap-hi-bid)) (3 ,(%h-dev e.ctx-3h-bid)))
                            `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list row-start)))
                              (6 ,(u32s->u8v-le (list g))) (7 ,(f32->u8v-le e.eps))))
                  (%pack1d! tape ci e.p-concat 1 256
                            `((0 ,(%h-dev e.tap-lo-bid)) (1 ,(%h-dev e.tap-mid-bid))
                              (2 ,(%h-dev e.tap-hi-bid)) (3 ,(%h-dev e.ctx-3h-bid)))
                            `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list row-start)))
                              (6 ,(f32->u8v-le e.eps)))))
                (set! ci (fx+ ci 1)))
              (%pack2d! tape ci e.p-lin (%cdiv H 4) g 128
                        `((0 ,(%h-dev e.w-fc-bid))
                          (1 ,(%h-dev (if (fx= e.fc-in-mult 3) e.ctx-3h-bid e.tap-hi-bid)))
                          (2 ,(%h-dev e.ctx-h-bid)))
                        `((3 ,(u32s->u8v-le (list H)))
                          (4 ,(u32s->u8v-le (list (fx* e.fc-in-mult H))))
                          (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le '(0)))))
              (set! ci (fx+ ci 1))))
          (%pack2d! tape ci e.p-norm g 1 256
                    `((0 ,(%h-dev e.ctx-h-bid)) (1 ,(%h-dev e.ctx-h-bid))
                      (2 ,(%h-dev e.wn-hid-bid)) (3 ,(%h-dev e.ctx-h-bid)))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list g)))
                      (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
          (set! ci (fx+ ci 1))
          (let ((emit-kv!
                  (lambda (w-kv-b wn-k-b ck-b cv-b)
                    (%pack2d! tape ci e.p-lin (%cdiv (fx* 2 kvdim) 4) g 128
                              `((0 ,(%h-dev w-kv-b)) (1 ,(%h-dev e.ctx-h-bid)) (2 ,(%h-dev e.ctx-kv-tmp-bid)))
                              `((3 ,(u32s->u8v-le (list (fx* 2 kvdim)))) (4 ,(u32s->u8v-le (list H)))
                                (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le '(0)))))
                    (set! ci (fx+ ci 1))
                    (when (and (fx>= wn-k-b 0) (fx>= e.p-qknorm 0))
                      (%pack2d! tape ci e.p-qknorm e.n-kv g 256
                                `((0 ,(%h-dev e.ctx-kv-tmp-bid)) (1 ,(%h-dev wn-k-b)))
                                `((2 ,(u32s->u8v-le (list e.n-kv))) (3 ,(u32s->u8v-le (list e.hd)))
                                  (4 ,(u32s->u8v-le (list (fx* 2 kvdim)))) (5 ,(u32s->u8v-le '(0)))
                                  (6 ,(u32s->u8v-le (list g))) (7 ,(f32->u8v-le e.eps))))
                      (set! ci (fx+ ci 1)))
                    (%pack2d! tape ci e.p-ctx-kv e.n-kv g 256
                              `((0 ,(%h-dev e.ctx-kv-tmp-bid)) (1 ,(%h-dev ck-b)) (2 ,(%h-dev cv-b)))
                              `((3 ,(u32s->u8v-le (list kvdim))) (4 ,(u32s->u8v-le (list e.hd)))
                                (5 ,(u32s->u8v-le (list e.ctx-len))) (6 ,(u32s->u8v-le (list g)))
                                (7 ,(u32s->u8v-le (list e.max-ctx))) (8 ,(f32->u8v-le e.rope-theta))))
                    (set! ci (fx+ ci 1)))))
            (if e.per-layer-ctx-kv?
              (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
                (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
                  (emit-kv! lb.w-kv lb.wn-k lb.ctx-k-bid lb.ctx-v-bid)))
              (emit-kv! e.w-ctx-kv-bid e.wn-ctx-k-bid e.ctx-k-bid e.ctx-v-bid)))
          (let ((tk (gpu-prog-submit-tape! e.prog tape ci)))
            (if (fx< tk 0) #f
              (begin
                (gpu-prog-wait-ticket! e.prog tk)
                (gpu-prog-release-tickets! e.prog)
                (set! e.ctx-len (fx+ e.ctx-len g))
                (set! e.tap-valid? #t)
                #t))))))))

(def (dflash-engine-ground-context! (eng : dflash-block-engine) (row-idx : :fixnum := 0)) => :boolean
  (dflash-engine-ground-context-span! eng row-idx 1))

;; Cross-turn cartridge rollback synchronization (Lean Theorem 34 + Quint Invariant 22):
;; Clamps `ctx-len` strictly to `<= target-pos` so post-rollback context KV is never stale!
(def (dflash-engine-rollback-ctx! (eng : dflash-block-engine) (target-pos : :fixnum)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((p (fxmax 0 target-pos)))
      (when (fx> e.ctx-len p)
        (set! e.ctx-len p))
      (when (fx= p 0)
        (set! e.tap-valid? #f))))
  (void))

;; Shared single-CB parallel block-diffusion forward pass (`B_d in {4, 8, 16}` -> `<= 256 B` readback).
;; Uses zero-bloat `Q4_0_GPU` MMA for draft layers and coalesced single-weight-read `FR-Spec` LM-Head!
(def (%dflash-run-block-diffusion! (e : dflash-block-engine) (anchor-tok : :fixnum)) => :flonum
  (using (tp e.taps :- eagle-hidden-taps)
    (let* ((t0    (%now-ms))
           (bd    e.block-size)
           (H     e.H)
           (qdim  (fx* e.n-q e.hd))
           (kvdim (fx* e.n-kv e.hd))
           (qkv-d (fx+ qdim (fx* 2 kvdim)))
           (use-q4? e.packed-q4gpu?)
           (p-ql  (if (fx<= bd 8) e.p-q4-lin-m8 e.p-q4-lin-m16))
           (p-qg  (if (fx<= bd 8) e.p-q4-glu-m8 e.p-q4-glu-m16))
           (tape  e.tape-u8)
           (ci    0)
           (emit-lin!
             (lambda (w-bid x-bid y-bid N K add-y)
               (if (and use-q4? (fx>= p-ql 0))
                 (%pack2d! tape ci p-ql (%cdiv N 64) 1 256
                           `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                           `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K)))
                             (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le (list add-y)))
                             (7 ,(u32s->u8v-le '(0)))))
                 (%pack2d! tape ci e.p-lin (%cdiv N 4) bd 128
                           `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                           `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K)))
                             (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le (list add-y))))))
               (set! ci (fx+ ci 1)))))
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
      (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
        (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
          (%pack2d! tape ci e.p-norm bd 1 256
                    `((0 ,(%h-dev e.blk-h-bid)) (1 ,(%h-dev e.blk-h-bid))
                      (2 ,(%h-dev lb.wn-attn)) (3 ,(%h-dev e.blk-norm-bid)))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                      (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
          (set! ci (fx+ ci 1))
          (emit-lin! lb.w-qkv e.blk-norm-bid e.blk-qkv-bid qkv-d H 0)
          ;; Optional Qwen3/Qwen3.5 per-head QK-RMSNorm prior to RoPE
          (when (and (fx>= lb.wn-q 0) (fx>= e.p-qknorm 0))
            (%pack2d! tape ci e.p-qknorm e.n-q bd 256
                      `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.wn-q)))
                      `((2 ,(u32s->u8v-le (list e.n-q))) (3 ,(u32s->u8v-le (list e.hd)))
                        (4 ,(u32s->u8v-le (list qkv-d))) (5 ,(u32s->u8v-le '(0)))
                        (6 ,(u32s->u8v-le (list bd))) (7 ,(f32->u8v-le e.eps))))
            (set! ci (fx+ ci 1)))
          (when (and (fx>= lb.wn-k 0) (fx>= e.p-qknorm 0))
            (%pack2d! tape ci e.p-qknorm e.n-kv bd 256
                      `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.wn-k)))
                      `((2 ,(u32s->u8v-le (list e.n-kv))) (3 ,(u32s->u8v-le (list e.hd)))
                        (4 ,(u32s->u8v-le (list qkv-d))) (5 ,(u32s->u8v-le (list qdim)))
                        (6 ,(u32s->u8v-le (list bd))) (7 ,(f32->u8v-le e.eps))))
            (set! ci (fx+ ci 1)))
          (%pack2d! tape ci e.p-bidir e.n-q bd 256
                    `((0 ,(%h-dev e.blk-qkv-bid))
                      (1 ,(%h-dev (if e.per-layer-ctx-kv? lb.ctx-k-bid e.ctx-k-bid)))
                      (2 ,(%h-dev (if e.per-layer-ctx-kv? lb.ctx-v-bid e.ctx-v-bid)))
                      (3 ,(%h-dev e.blk-attn-bid)))
                    `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv)))
                      (6 ,(u32s->u8v-le (list e.hd))) (7 ,(u32s->u8v-le (list e.ctx-len)))
                      (8 ,(u32s->u8v-le (list bd))) (9 ,(f32->u8v-le e.rope-theta))))
          (set! ci (fx+ ci 1))
          (emit-lin! lb.w-o e.blk-attn-bid e.blk-proj-bid H qdim 0)
          (%pack2d! tape ci e.p-norm bd 1 256
                    `((0 ,(%h-dev e.blk-proj-bid)) (1 ,(%h-dev e.blk-h-bid))
                      (2 ,(%h-dev lb.wn-ffn)) (3 ,(%h-dev e.blk-norm-bid)))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                      (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(1)))))
          (set! ci (fx+ ci 1))
          (if (and use-q4? (fx>= p-qg 0))
            (%pack2d! tape ci p-qg (%cdiv e.I-d 32) 1 256
                      `((0 ,(%h-dev lb.w-gate)) (1 ,(%h-dev lb.w-up))
                        (2 ,(%h-dev e.blk-norm-bid)) (3 ,(%h-dev e.blk-ffn-bid)))
                      `((4 ,(u32s->u8v-le (list e.I-d))) (5 ,(u32s->u8v-le (list H)))
                        (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le '(0)))))
            (%pack2d! tape ci e.p-glu (%cdiv e.I-d 4) bd 128
                      `((0 ,(%h-dev lb.w-gate)) (1 ,(%h-dev lb.w-up))
                        (2 ,(%h-dev e.blk-norm-bid)) (3 ,(%h-dev e.blk-ffn-bid)))
                      `((4 ,(u32s->u8v-le (list e.I-d))) (5 ,(u32s->u8v-le (list H)))
                        (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le '(0))))))
          (set! ci (fx+ ci 1))
          (emit-lin! lb.w-down e.blk-ffn-bid e.blk-h-bid H e.I-d 1)))
      (%pack2d! tape ci e.p-norm bd 1 256
                `((0 ,(%h-dev e.blk-h-bid)) (1 ,(%h-dev e.blk-h-bid))
                  (2 ,(%h-dev e.wn-out-bid)) (3 ,(%h-dev e.blk-norm-bid)))
                `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                  (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
      (set! ci (fx+ ci 1))
      ;; Full-Vocab Coalesced `mg_lmhead_amx` (`100%` vocab coverage in 1 weight sweep!) when available,
      ;; else `FR-Spec` (`Q4_0_GPU` Dual-N64 MMA or `256t` coalesced single-weight-read).
      (let ((full-amx? (and (fx>= e.p-lm-amx 0) (fx>= e.p-argred 0) (fx>= e.amx-val-bid 0) (fx>= e.amx-idx-bid 0) (fx< e.fr-q4gpu-bid 0))))
        (if full-amx?
          (let ((nb (%cdiv tp.vocab-size 64)))
            (%pack2d! tape ci e.p-lm-amx nb 1 128
                      `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid))
                        (2 ,(%h-dev e.amx-val-bid)) (3 ,(%h-dev e.amx-idx-bid)))
                      `((4 ,(u32s->u8v-le (list tp.vocab-size))) (5 ,(u32s->u8v-le (list H)))
                        (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list tp.lm-softcap)))
                        (8 ,(u32s->u8v-le (list nb)))))
            (set! ci (fx+ ci 1))
            (%pack2d! tape ci e.p-argred bd 1 256
                      `((0 ,(%h-dev e.amx-val-bid)) (1 ,(%h-dev e.amx-idx-bid))
                        (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
                      `((4 ,(u32s->u8v-le (list nb)))))
            (set! ci (fx+ ci 1)))
          (begin
            (cond
              ((and (fx>= e.fr-q4gpu-bid 0) (fx>= p-ql 0))
               (%pack2d! tape ci p-ql (%cdiv e.K-fr 64) 1 256
                         `((0 ,(%h-dev e.fr-q4gpu-bid)) (1 ,(%h-dev e.blk-norm-bid)) (2 ,(%h-dev e.logits-bid)))
                         `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list H)))
                           (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le '(0))) (7 ,(u32s->u8v-le '(0))))))
              ((fx>= e.p-frspec-blk 0)
               (%pack2d! tape ci e.p-frspec-blk (%cdiv e.K-fr 8) 1 256
                         `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid))
                           (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
                         `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list H)))
                           (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list tp.lm-softcap))))))
              (else
               (%pack2d! tape ci e.p-frspec (%cdiv e.K-fr 4) bd 128
                         `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid))
                           (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
                         `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list H)))
                           (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list tp.lm-softcap)))))))
            (set! ci (fx+ ci 1))
            (%pack2d! tape ci e.p-topk bd 1 256
                      `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid))
                        (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
                      `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list bd)))))
            (set! ci (fx+ ci 1))))
        (let ((tk (gpu-prog-submit-tape! e.prog tape ci)))
          (if (fx< tk 0)
            -1.0
            (begin
              (gpu-prog-wait-ticket! e.prog tk)
              (gpu-prog-release-tickets! e.prog)
              (if full-amx?
                (begin
                  (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks bd)
                  (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta bd)
                  (do ((r (fx- bd 1) (fx- r 1))) ((fx< r 0))
                    (let ((t0 (u32vector-ref e.host-toks r)))
                      (u32vector-set! e.host-toks (fx* r 2) t0)
                      (u32vector-set! e.host-toks (fx+ (fx* r 2) 1) t0)
                      (f32vector-set! e.host-meta (fx* r 4) e.emp-p-ewma)
                      (f32vector-set! e.host-meta (fx+ (fx* r 4) 1) 0.0))))
                (begin
                  (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks (fx* bd 2))
                  (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta (fx* bd 4))))
              (let ((dt-ms (flmax 0.01 (fl- (%now-ms) t0))))
                (set! e.last-draft-ms dt-ms)
                (set! e.total-blocks (fx+ e.total-blocks 1))
                dt-ms))))))))

;; Single-CB Linear Block Propose (`SubMsDraftSlotIface` compatible).
(def (dflash-engine-propose-block! (eng : dflash-block-engine)
                                   (anchor-tok : :fixnum)
                                   (out-toks : :s32vector)
                                   (max-j : :fixnum)
                                   (force-unthrottled? : :boolean := #f)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (or (not e.has-weights?) (fx<= max-j 0)
            (fx> (+ e.ctx-len e.block-size) e.max-ctx))
      0
      (let ((dt-ms (%dflash-run-block-diffusion! e anchor-tok)))
        (if (fl< dt-ms 0.0)
          0
          (let ((ns (fx- e.block-size 1)))
            (do ((s 0 (fx+ s 1))) ((fx>= s ns))
              (f32vector-set! e.host-probs s (f32vector-ref e.host-meta (fx* (fx+ s 1) 4))))
            (let-values (((k-star el)
                          (if force-unthrottled?
                            (values (fxmin ns max-j) (exact->inexact (fx+ 1 (fxmin ns max-j))))
                            (dflash-select-entropy-gated-span
                              e.host-probs ns max-j dt-ms
                              (entropy-tree-governor-t1-ms-ewma e.governor)
                              (lambda (B) (entropy-governor-tau-for-width e.governor B))
                              0.03 (fl/ (exact->inexact (:- (.@ DFlashDrafterPolicy. max-obs-frac-bps) :fixnum)) 10000.0)))))
              (set! e.last-el el)
              (if (fx<= k-star 0)
                (begin (set! e.entropy-blocked (fx+ e.entropy-blocked 1)) 0)
                (begin
                  (do ((s 0 (fx+ s 1))) ((fx>= s k-star))
                    (s32vector-set! out-toks s (u32vector-ref e.host-toks (fx* (fx+ s 1) 2))))
                  (set! e.total-proposed (fx+ e.total-proposed k-star))
                  k-star)))))))))

;; Single-CB Multi-Branch Top-2 Probability-Ranked Tree Propose (`is_tree = 1`, Lean Theorem 34!).
;; Returns `(values v-n branch-count expected-el)`.
(def (dflash-engine-propose-tree! (eng : dflash-block-engine)
                                  (anchor-tok : :fixnum)
                                  (out-toks : :s32vector)
                                  (out-pars : :s32vector)
                                  (cap : :fixnum)
                                  (allow-branch? : :boolean := #t)
                                  (force-unthrottled? : :boolean := #f))
  (using (e eng :- dflash-block-engine)
    (s32vector-set! out-toks 0 anchor-tok)
    (s32vector-set! out-pars 0 -1)
    (if (or (not e.has-weights?) (fx<= cap 1)
            (fx> (+ e.ctx-len e.block-size) e.max-ctx))
      (values 1 0 1.0)
      (if (and (not force-unthrottled?) (fx> e.cooldown-rem 0))
        (begin (set! e.cooldown-rem (fx- e.cooldown-rem 1)) (values 1 0 1.0))
        (let ((dt-ms (%dflash-run-block-diffusion! e anchor-tok)))
          (if (fl< dt-ms 0.0)
            (values 1 0 1.0)
            (let-values (((vn br el)
                          (dflash-build-entropy-tree!
                            anchor-tok e.host-toks e.host-meta e.block-size
                            out-toks out-pars cap dt-ms
                            (entropy-tree-governor-t1-ms-ewma e.governor)
                            (lambda (B) (entropy-governor-tau-for-width e.governor B))
                            allow-branch? force-unthrottled?
                            0.03 (fl/ (exact->inexact (:- (.@ DFlashDrafterPolicy. max-obs-frac-bps) :fixnum)) 10000.0))))
              (set! e.last-el el)
              (if (fx<= vn 1)
                (begin
                  (set! e.entropy-blocked (fx+ e.entropy-blocked 1))
                  (set! e.consec-blocks (fx+ e.consec-blocks 1))
                  (when (fx>= e.consec-blocks 3) (set! e.cooldown-rem 64))
                  (values 1 0 1.0))
                (begin
                  (set! e.consec-blocks 0)
                  (set! e.last-prop-n vn)
                  (set! e.total-proposed (fx+ e.total-proposed (fx- vn 1)))
                  (set! e.total-tree-forks (fx+ e.total-tree-forks br))
                  (values vn br el))))))))))

(def (dflash-engine-commit-wave! (eng : dflash-block-engine) (n-acc : :fixnum)) => :void
  (using (e eng :- dflash-block-engine)
    (when (and e.has-weights? (fx> n-acc 0))
      (when (fx> e.last-prop-n 1)
        (let* ((el  (exact->inexact n-acc))
               (obs (flmax 0.25 (flmin 0.95 (fl/ (fl- el 1.0) el)))))
          (set! e.emp-p-ewma (fl+ (fl* 0.7 e.emp-p-ewma) (fl* 0.3 obs)))
          (set! e.last-prop-n 0)))
      (when (fx= e.cooldown-rem 0)
        (dflash-engine-ground-context-span! e 0 n-acc))))
  (void))

(def (dflash-engine-reset! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (set! e.ctx-len 0) (set! e.tap-valid? #f) (set! e.cooldown-rem 0) (set! e.consec-blocks 0) (set! e.last-prop-n 0))
  (void))

(def (dflash-engine-stats (eng : dflash-block-engine)) => :list
  (using (e eng :- dflash-block-engine)
    `((has-weights?     . ,e.has-weights?)
      (packed-q4gpu?    . ,e.packed-q4gpu?)
      (block-size       . ,e.block-size)
      (head-dim         . ,e.hd)
      (n-layers         . ,e.n-layers)
      (ram-mb           . ,e.ram-mb)
      (ctx-len          . ,e.ctx-len)
      (total-blocks     . ,e.total-blocks)
      (total-proposed   . ,e.total-proposed)
      (total-tree-forks . ,e.total-tree-forks)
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

(.def (DFlashBlockDrafter. self [AlgorithmEngineBase.])
  feature-name: 'dflash-parallel-draft
  implementation-name: 'dflash-q4gpu-coalesced-block-diffusion-tree-drafter
  zero-ulp-exact?: #t
  .create: dflash-engine-create
  .load-safetensors!: dflash-engine-load-safetensors!
  .propose-block!: dflash-engine-propose-block!
  .propose-tree!: dflash-engine-propose-tree!
  .rollback-ctx!: dflash-engine-rollback-ctx!
  .as-sub-ms-slot: dflash-engine->sub-ms-draft-slot
  .stats: dflash-engine-stats)
