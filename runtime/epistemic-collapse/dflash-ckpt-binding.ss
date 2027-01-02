;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DFlash HuggingFace Safetensors Loader, Multilingual FR-Spec Shortlist Packer,
;;; & Target Residual Tap Hook Installer
;;; (`runtime/epistemic-collapse/dflash-ckpt-binding.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/ops/control-ops current-commit-barrier-depth)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/std/decoding/objects dflash-effective-max-ctx)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 ws-async-handle? default-ws-pool-submit-async! ws-pool-await-async!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner current-oopp-active-tail-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-register-post-tap-hook! c4-register-pre-submit-hook!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/contiguous-q6k-shortlist-and-dual-slot-policy
                   q6sl.)
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "dflash-tree-builder.ss"
        "dflash-real-ckpt-loader.ss"
        (only-in "dflash-config-and-taps.ss"
                 dflash-tap-grid-rows dflash-effective-tap-cap
                 dflash-frspec-q4gpu-pack-admissible?
                 dflash-fc-bf16-extra-mb dflash-fc-bf16-admissible?)
        "dflash-governance-policy.ss"
        "dflash-engine-state.ss"
        "dflash-diffusion-tapes.ss")

(export
  dflash-engine-load-safetensors!
  %dflash-warm-prime-all-regimes!
  dflash-engine-set-frspec-shortlist!
  dflash-engine-preplan-frspec-async!
  dflash-engine-refresh-frspec!
  dflash-engine-observe-emitted-oov!
  dflash-engine-install-tap-hook!)

(def (%lookup-any idx (names : :list)) (safetensors-lookup idx names))
(def (%lookup-layer idx (pfx : :string) (l : :fixnum) (suffix : :string))
  (safetensors-lookup idx (list (string-append pfx "layers." (number->string l) "." suffix))))

(def (%embed-mask-token! (e : dflash-block-engine) (mask-tid : :fixnum) (dst-bid : :fixnum)) => :void
  (using (tp e.taps :- eagle-hidden-taps)
    (u32vector-set! e.host-tok1 0 (fxmax 0 (fxmin (fx- tp.vocab-size 1) mask-tid)))
    (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 1)
    (pack-gpu-dispatch-256b! e.tape-u8 0 +dev-disp-threads+ e.p-embed e.H 1 1 256 1 1
      `((0 ,(%h-w tp.embed-wid)) (1 ,(%h-dev dst-bid)) (2 ,(%h-dev e.tok1-bid)))
      `((3 ,(u32s->u8v-le '(1))) (4 ,(u32s->u8v-le (list e.H)))
        (5 ,(u32s->u8v-le (list tp.embed-dtype))) (6 ,(u32s->u8v-le '(1)))
        (7 ,(u32s->u8v-le (list tp.embed-scale)))))
    (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
      (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
      (gpu-prog-release-tickets! e.prog)))
  (void))

;; Repack contiguous lossless `Q6_K_GPU` target shortlist rows (`[tn-base .. tn-base + gx)`)
;; keeping `fr-q6kgpu-bid` 100% coherent with `frspec-ids-bid` on startup, refresh, and OOV pins.
(def (%dflash-repack-q6kgpu-shortlist! (eng : dflash-block-engine) (tn-base : :fixnum) (gx : :fixnum) (sync? : :boolean)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((q6-bid (dflash-engine-fr-q6kgpu-bid eng))
          (q6-len (dflash-engine-fr-q6kgpu-len eng))
          (q6-pso (dflash-engine-fr-q6kgpu-pack-pso eng)))
      (when (and (fx>= q6-bid 0) (fx>= q6-pso 0) (fx> gx 0) (fx>= e.frspec-ids-bid 0) (fx> q6-len 0))
        (let ((tp e.taps))
          (%pack2d! e.tape-u8 0 q6-pso gx (fxquotient e.H 64) 128
                    `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev q6-bid)))
                    `((3 ,(u32s->u8v-le (list q6-len))) (4 ,(u32s->u8v-le (list e.H))) (5 ,(u32s->u8v-le (list tn-base)))))
          (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
            (when (fx>= tk 0)
              (if sync?
                (begin (gpu-prog-wait-ticket! e.prog tk) (gpu-prog-release-tickets! e.prog))
                (set! e.pending-ground-tk tk))))))))
  (void))

;; Zero-training HuggingFace `.safetensors` + `config.json` loader (legacy 3-tap & real M-tap).
(def (dflash-engine-load-safetensors! (eng : dflash-block-engine) path-or-u8 shortlist-u32: (shortlist-u32 #f)) => :boolean
  (using (e eng :- dflash-block-engine)
    (when (hash-table? e.diff-tape-cache) (hash-clear! e.diff-tape-cache))
    (when (hash-table? e.ground-tape-cache) (hash-clear! e.ground-tape-cache))
    (let* ((src (dflash-open-st-source path-or-u8)) (cfg (dflash-read-sibling-config path-or-u8)))
      (if (not src) #f
        (let* ((idx (dflash-st-source-index src)) (H e.H)
               (pfx (cond ((safetensors-lookup idx '("layers.0.self_attn.q_proj.weight")) "")
                          ((safetensors-lookup idx '("model.layers.0.self_attn.q_proj.weight")) "model.")
                          ((safetensors-lookup idx '("dflash.layers.0.self_attn.q_proj.weight")) "dflash.") (else "")))
               (e-fc (%lookup-any idx '("fc.weight" "model.fc.weight" "dflash.fc.weight")))
               (e-hn (%lookup-any idx '("hidden_norm.weight" "model.hidden_norm.weight" "dflash.hidden_norm.weight")))
               (e-no (%lookup-any idx '("norm.weight" "model.norm.weight" "dflash.norm.weight")))
               (e-mk (%lookup-any idx '("mask_embedding.weight" "mask_embedding" "model.mask_embedding.weight" "dflash.mask_embedding")))
               (n-lay (let lp ((l 0))
                        (if (fx>= l 8) l
                          (if (and (%lookup-layer idx pfx l "self_attn.q_proj.weight") (%lookup-layer idx pfx l "mlp.gate_proj.weight")) (lp (fx+ l 1)) l)))))
          (if (or (fx<= n-lay 0) (not e-fc)) #f
            (let* ((e-q0 (%lookup-layer idx pfx 0 "self_attn.q_proj.weight")) (e-k0 (%lookup-layer idx pfx 0 "self_attn.k_proj.weight"))
                   (e-g0 (%lookup-layer idx pfx 0 "mlp.gate_proj.weight")) (e-qn0 (%lookup-layer idx pfx 0 "self_attn.q_norm.weight"))
                   (qdim (:- (car (safetensors-tensor-entry-shape e-q0)) :fixnum)) (kvdim (:- (car (safetensors-tensor-entry-shape e-k0)) :fixnum))
                   (Id (:- (car (safetensors-tensor-entry-shape e-g0)) :fixnum)) (fc-c (:- (cadr (safetensors-tensor-entry-shape e-fc)) :fixnum))
                   (hd (cond (e-qn0 (:- (car (safetensors-tensor-entry-shape e-qn0)) :fixnum))
                             ((and (fx= (fxmodulo kvdim 256) 0) (fx= (fxmodulo qdim 256) 0) (fx>= qdim 4096) (fx>= kvdim 1024)) 256)
                             ((and (fx= (fxmodulo kvdim 128) 0) (fx= (fxmodulo qdim 128) 0)) 128) (else 64)))
                   (nq (fxquotient qdim hd)) (nkv (fxquotient kvdim hd)) (qkv-d (+ qdim (* 2 kvdim)))
                   (fc-m (if (and (fx> H 0) (fx= (fxmodulo fc-c H) 0)) (fxquotient fc-c H) 1))
                   (tids (dflash-ckpt-config-target-layer-ids cfg))
                   (real? (and (or (pair? tids) (fx> fc-m 3)) (fx>= fc-m 1) (fx<= fc-m 8)
                               (fx>= e.p-tap-sc 0) (fx>= e.p-gather 0) (fx>= e.p-ckv-f16 0) (fx>= e.p-bidir-sw 0)))
                   (tp e.taps)
                   (ckpt-blk (dflash-ckpt-config-block-size cfg))
                   (eff-blk  (dflash-effective-block-size e.block-size ckpt-blk))
                   (kfr-draft0 (dflash-pcs-compact-draft-frspec-k (fx>= e.p-frspec-pack 0) e.K-fr (eagle-hidden-taps-vocab-size tp) e.K-fr-draft))
                   (can-fr-q4? (and (not e.use-full-vocab?) (fx>= e.p-q4-lin-m8 0) (fx>= e.p-q4-lin-m16 0) (fx= (fxmodulo H 64) 0)
                                    (or (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype tp) H kfr-draft0 (fx>= e.p-frspec-pack 0) #t)
                                        (and (fx>= e.p-embed 0) (fx>= e.p-f32-q4 0) (fx>= e.p-pack-q4gpu 0)))))
                   (kv-extra (if real? (* n-lay (* 2 kvdim) (eagle-qrow-bytes H +eagle-dt-q4-0+)) 0))
                   (base-w-bytes (+ (* H (eagle-qrow-bytes fc-c +eagle-dt-q4-0+)) kv-extra
                                    (* n-lay (+ (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+)) (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+))
                                                (* 2 Id (eagle-qrow-bytes H +eagle-dt-q4-0+)) (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+))))))
                   (kv-bpt   (if real? (* n-lay 2 kvdim 2) (* 2 kvdim 4)))
                   (tap-ex   (if real? (* +dflash-tap-buf-rows+ fc-c 2) 0))
                   (ram-lim  (if real? (fxmax +dflash-max-ram-mb+ e.max-ram-mb) 128))
                   (base-nokv-mb (fxmax 1 (%cdiv (+ base-w-bytes tap-ex (* 6 1048576)) 1048576)))
                   (fr-req-mb (if can-fr-q4?
                                (%cdiv (* (%cdiv kfr-draft0 32) (fxquotient H 64) +dflash-q4gpu-tile-bytes+) 1048576)
                                0))
                   (eff-mctx (if real?
                               (dflash-effective-max-ctx e.max-ctx ram-lim base-nokv-mb kv-bpt fr-req-mb)
                               e.max-ctx))
                   (_sync-mctx (set! e.max-ctx eff-mctx))
                   (kv-bytes (* e.max-ctx kv-bpt))
                   (base-mb  (fxmax 1 (%cdiv (+ base-w-bytes kv-bytes tap-ex (* 6 1048576)) 1048576)))
                   (eff-kfr-d (if can-fr-q4?
                                (fxmin kfr-draft0 (dflash-adaptive-frspec-k (eagle-hidden-taps-vocab-size tp) kfr-draft0 ram-lim base-mb H))
                                kfr-draft0))
                   (_sync-kfr (begin
                                (set! e.block-size eff-blk)
                                (set! e.max-block-size eff-blk)
                                (set! e.horizon-obs-waves 0)
                                (set! e.horizon-sat-streak 0)
                                (set! e.K-fr-draft (fxmin e.K-fr (fxmax 256 eff-kfr-d)))
                                (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr-draft))))
                   (fr-q4-bytes (if can-fr-q4? (* (%cdiv e.K-fr-draft 32) (fxquotient H 64) +dflash-q4gpu-tile-bytes+) 0))
                   (w-bytes (+ base-w-bytes fr-q4-bytes))
                   (ram-mb (fxmax 1 (%cdiv (+ w-bytes kv-bytes tap-ex (* 6 1048576)) 1048576)))
                   (can-pk? (and (fx>= e.p-pack-q4gpu 0) (fx>= e.p-q4-lin-m8 0) (fx>= e.p-q4-lin-m16 0)
                                 (fx>= e.p-q4-glu-m8 0) (fx>= e.p-q4-glu-m16 0)
                                 (fx= (fxmodulo H 64) 0) (fx= (fxmodulo qdim 64) 0) (fx= (fxmodulo Id 64) 0)))
                   (fc-pk? (and can-pk? (fx= (fxmodulo fc-c 64) 0))))
              (if (or (fx> ram-mb ram-lim) (fx<= hd 0) (fx> hd 256)
                      (not (fx= (fxmodulo H 32) 0)) (not (fx= (fxmodulo Id 32) 0)) (not (fx= (fxmodulo qdim 32) 0))
                      (fx<= nq 0) (fx<= nkv 0) (fx> nkv nq))
                #f
                (let* ((max-16 (max (* H fc-c 2) (* qkv-d H 2) (* H qdim 2) (* Id H 2) (* H Id 2)))
                       (max-q4 (max (* H (eagle-qrow-bytes fc-c +eagle-dt-q4-0+)) (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                    (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+)) (* Id (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                    (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+)) (if can-fr-q4? (* e.K-fr-draft (eagle-qrow-bytes H +eagle-dt-q4-0+)) 0)))
                       (bf16-tmp (if (fx>= e.p-bf16-q4 0) (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-16) 0) -1))
                       (q4-tmp (if can-pk? (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-q4) 0) -1))
                       (pk? (and can-pk? (fx>= q4-tmp 0)))
                       (pp-extra-mb (%cdiv (+ max-16 (if pk? max-q4 0)) 1048576))
                       (want-pp? (and (fx>= bf16-tmp 0) (fx<= (fx+ ram-mb pp-extra-mb) ram-lim)))
                       (bf16-tmp1 (if want-pp? (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-16) 0) -1))
                       (q4-tmp1 (if (and want-pp? pk? (fx>= bf16-tmp1 0)) (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-q4) 0) -1))
                       (use-pp? (and (fx>= bf16-tmp1 0) (or (not pk?) (fx>= q4-tmp1 0))))
                       (bf16-v (vector bf16-tmp (if use-pp? bf16-tmp1 bf16-tmp)))
                       (q4-v   (vector q4-tmp (if use-pp? q4-tmp1 q4-tmp)))
                       (tk-v   (vector -1 -1))
                       (pp-slot 0)
                       (drain-slot!
                         (lambda (sl)
                           (let ((tk (vector-ref tk-v sl)))
                             (when (fx>= tk 0)
                               (gpu-prog-wait-ticket! e.prog tk)
                               (vector-set! tk-v sl -1)))))
                       (drain-all-pp!
                         (lambda ()
                           (drain-slot! 0) (drain-slot! 1)
                           (gpu-prog-release-tickets! e.prog)))
                       (upload-q4!
                         (lambda (entries use-pk?)
                           (if (not use-pp?)
                             (dflash-src-upload-q4gpu! e.prog src entries use-pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8)
                             (let ((sl pp-slot))
                               (drain-slot! sl)
                               (let-values (((bid tk)
                                             (dflash-src-upload-q4gpu-async!
                                               e.prog src entries use-pk? e.p-bf16-q4 e.p-pack-q4gpu
                                               (vector-ref bf16-v sl) (vector-ref q4-v sl) e.tape-u8)))
                                 (vector-set! tk-v sl tk)
                                 (set! pp-slot (fx- 1 sl))
                                 bid)))))
                       (lays (make-vector n-lay #f))
                       (lsv (dflash-ckpt-config-layer-sliding-v cfg)) (sw (dflash-ckpt-config-sliding-window cfg)) (ok? #t))
                  (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l n-lay)))
                    (let* ((eq (%lookup-layer idx pfx l "self_attn.q_proj.weight")) (ek (%lookup-layer idx pfx l "self_attn.k_proj.weight"))
                           (ev (%lookup-layer idx pfx l "self_attn.v_proj.weight")) (eo (%lookup-layer idx pfx l "self_attn.o_proj.weight"))
                           (eg (%lookup-layer idx pfx l "mlp.gate_proj.weight")) (eu (%lookup-layer idx pfx l "mlp.up_proj.weight"))
                           (ed (%lookup-layer idx pfx l "mlp.down_proj.weight")) (na (%lookup-layer idx pfx l "input_layernorm.weight"))
                           (nf (%lookup-layer idx pfx l "post_attention_layernorm.weight"))
                           (nqw (%lookup-layer idx pfx l "self_attn.q_norm.weight")) (nkw (%lookup-layer idx pfx l "self_attn.k_norm.weight"))
                           (is-sw? (and (fx< l (vector-length lsv)) (vector-ref lsv l))))
                      (if (not (and eq ek ev eo eg eu ed)) (set! ok? #f)
                        (vector-set! lays l
                          (make-dflash-layer-bufs
                            (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src na H))
                            (upload-q4! (list eq ek ev) pk?)
                            (if real? (upload-q4! (list ek ev) pk?) -1)
                            (if nqw (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src nqw hd)) -1)
                            (if nkw (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src nkw hd)) -1)
                            (upload-q4! (list eo) pk?)
                            (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src nf H))
                            (upload-q4! (list eg) pk?)
                            (upload-q4! (list eu) pk?)
                            (upload-q4! (list ed) pk?)
                            (if real? (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 2) 0) -1)
                            (if real? (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 2) 0) -1)
                            (if (and real? is-sw? (fx> sw 0)) sw 0))))))
                  (let* ((want-fc-bf16? (and ok?
                                             (dflash-fc-bf16-admissible?
                                               real?
                                               (string=? (safetensors-tensor-entry-dtype e-fc) "BF16")
                                               e.p-bf16-m8 H fc-c ram-mb ram-lim)))
                         (w-fc-raw (and want-fc-bf16? (dflash-src-upload-raw-bf16! e.prog src e-fc)))
                         (fc-bf16? (and (fixnum? w-fc-raw) (fx>= w-fc-raw 0)))
                         (w-fc (cond
                                 ((not ok?) #f)
                                 (fc-bf16? w-fc-raw)
                                 (else (upload-q4! (list e-fc) (and real? fc-pk? pk?)))))
                         (_drain-pp (drain-all-pp!))
                         (eff-ram-mb (if fc-bf16? (fx+ ram-mb (dflash-fc-bf16-extra-mb H fc-c)) ram-mb)))
                    (when (fx>= bf16-tmp1 0) (gpu-prog-free-buf! e.prog bf16-tmp1))
                    (when (fx>= q4-tmp1 0) (gpu-prog-free-buf! e.prog q4-tmp1))
                    (if (not ok?)
                      (begin (when (fx>= bf16-tmp 0) (gpu-prog-free-buf! e.prog bf16-tmp)) (when (fx>= q4-tmp 0) (gpu-prog-free-buf! e.prog q4-tmp)) #f)
                      (let* ((ek0 (%lookup-layer idx pfx 0 "self_attn.k_proj.weight")) (ev0 (%lookup-layer idx pfx 0 "self_attn.v_proj.weight"))
                             (e-ck (%lookup-any idx '("ctx_k_proj.weight" "model.ctx_k_proj.weight" "dflash.ctx_k_proj.weight")))
                             (e-cv (%lookup-any idx '("ctx_v_proj.weight" "model.ctx_v_proj.weight" "dflash.ctx_v_proj.weight")))
                             (m-sh (and e-mk (safetensors-tensor-entry-shape e-mk)))
                             (m-rows (if (and m-sh (pair? (cdr m-sh))) (:- (car m-sh) :fixnum) 1))
                             (mtid (dflash-ckpt-config-mask-token-id cfg))
                             (m-bid (if e-mk (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src e-mk (* m-rows H)))
                                      (let ((mb (gpu-prog-alloc-raw-buf! e.prog (fx* H 4) 0)))
                                        (if (and (fx>= mtid 0) (fx>= e.p-embed 0) (fx>= (eagle-hidden-taps-embed-wid tp) 0))
                                          (%embed-mask-token! e mtid mb) (gpu-prog-write-f32! e.prog mb 0 (make-f32vector H 0.0) H)) mb)))
                             (k0-norm (dflash-layer-bufs-wn-k (vector-ref lays 0))))
                        (set! e.I-d Id) (set! e.n-q nq) (set! e.n-kv nkv) (set! e.hd hd) (set! e.n-layers n-lay) (set! e.ram-mb eff-ram-mb)
                        (set! e.fc-in-mult fc-m) (set! e.packed-q4gpu? pk?) (set! e.real-mtap? real?)
                        (set! e.fc-bf16? fc-bf16?) (set! e.fc-packed-q4gpu? (and (not fc-bf16?) real? fc-pk? pk?))
                        (set! e.eps (dflash-ckpt-config-rms-norm-eps cfg)) (set! e.rope-theta (dflash-ckpt-config-rope-theta cfg))
                        (set! e.mask-token-id mtid) (set! e.act-kind (dflash-ckpt-config-act-kind cfg))
                        (set! e.target-layer-ids (and (pair? tids) (list->vector tids)))
                        (set! e.mask-stride (if (and e-mk (fx>= m-rows (fx- e.block-size 1))) H 0))
                        (set! e.w-fc-bid w-fc) (set! e.wn-hid-bid (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src e-hn H)))
                        (set! e.mask-emb-bid m-bid) (set! e.wn-out-bid (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src e-no H))) (set! e.layers lays)
                        (if real?
                          (let ((gr +dflash-ground-chunk-rows+))
                            (set! e.tap-max-rows +dflash-real-tap-max-rows+)
                            (set! e.tap-mh-f16-bid (gpu-prog-alloc-raw-buf! e.prog (* +dflash-tap-buf-rows+ fc-c 2) 0))
                            (set! e.ctx-3h-bid (gpu-prog-alloc-raw-buf! e.prog (* gr fc-c 4) 0))
                            (set! e.ctx-h-bid (gpu-prog-alloc-raw-buf! e.prog (* gr H 4) 0))
                            (set! e.ctx-kv-tmp-bid (gpu-prog-alloc-raw-buf! e.prog (* (fxmax 1 n-lay) (dflash-ground-layer-kv-slice-bytes gr kvdim)) 0)))
                          (begin
                            (set! e.w-ctx-kv-bid (dflash-src-upload-q4gpu! e.prog src (list (or e-ck ek0) (or e-cv ev0)) #f e.p-bf16-q4 -1 -1 -1 e.tape-u8))
                            (set! e.wn-ctx-k-bid (if e-ck -1 k0-norm))
                            (set! e.ctx-kv-tmp-bid (gpu-prog-alloc-raw-buf! e.prog (* +dflash-tap-max-rows+ 2 kvdim 4) 0))
                            (set! e.ctx-k-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))
                            (set! e.ctx-v-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))))
                        (set! e.blk-qkv-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qkv-d 4) 0))
                        (set! e.blk-attn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qdim 4) 0))
                        (set! e.blk-ffn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size Id 4) 0))
                        (when (and real? (fx= hd 128) (fx> nkv 0) (fx= (fxmodulo nq nkv) 0))
                          (let ((max-rows (* nq e.block-size)))
                            (set! e.split-o-bid (gpu-prog-alloc-raw-buf! e.prog (* max-rows 4 128 4) 0))
                            (set! e.split-ml-bid (gpu-prog-alloc-raw-buf! e.prog (* max-rows 4 2 4) 0))))
                        (when (and (u32vector? shortlist-u32) (fx>= e.frspec-ids-bid 0))
                          (let ((n-sl (fxmin e.K-fr (u32vector-length shortlist-u32))))
                            (when (fx> n-sl 0)
                              (do ((i 0 (fx+ i 1))) ((fx>= i n-sl)) (u32vector-set! e.frspec-ids-u32 i (u32vector-ref shortlist-u32 i)))
                              (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr-draft))
                              (%sync-frspec-tail-set! e)
                              (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 n-sl))))
                        (when can-fr-q4?
                          (if (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype tp) H e.K-fr-draft (fx>= e.p-frspec-pack 0) #t)
                            (let ((fbid (gpu-prog-alloc-raw-buf! e.prog fr-q4-bytes 0)))
                              (when (fx>= fbid 0)
                                (%pack2d! e.tape-u8 0 e.p-frspec-pack (%cdiv e.K-fr-draft 32) (fxquotient H 64) 128
                                          `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev fbid)))
                                          `((3 ,(u32s->u8v-le (list e.K-fr-draft))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le '(0)))))
                                (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                                  (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk)) (gpu-prog-release-tickets! e.prog))
                                (set! e.fr-q4gpu-bid fbid)))
                            (when (and (fx>= bf16-tmp 0) (fx>= q4-tmp 0))
                              (let ((fbid (dflash-pack-any-lmhead-q4gpu! e.prog (eagle-hidden-taps-lm-wid tp) (eagle-hidden-taps-lm-dtype tp)
                                            e.frspec-ids-u32 e.K-fr-draft H e.p-embed e.p-f32-q4 e.p-pack-q4gpu bf16-tmp max-16 q4-tmp e.tape-u8)))
                                (when (fx>= fbid 0) (set! e.fr-q4gpu-bid fbid))))))
                        ;; Adaptive UMA-headroom lossless `0-ULP` contiguous `Q6_K_GPU` target shortlist
                        ;; arena (`q6kGpuShortlistArenaAdmissible` + pack-fence before publish):
                        ;; strictly `0 B` on Over-RAM / LUMI / pressure / swapouts / non-Q6_K.
                        (let* ((q6-env (getenv "KONTINUUM_Q6K_GPU_SHORTLIST" #f))
                               (q6-on? (not (and (string? q6-env) (string=? q6-env "0"))))
                               (ir?    (%dflash-inram-strided? e.prog))
                               (tel    (and q6-on? ir? (fx= (eagle-hidden-taps-lm-dtype tp) 14)
                                            (host-os-detailed-memory-telemetry)))
                               (q6-ok? (and tel
                                            (q6sl.q6k-gpu-shortlist-arena-admissible?
                                              ir? (eagle-hidden-taps-lm-dtype tp) H e.K-fr
                                              (host-memory-telemetry-effective-avail-mib tel)
                                              2048 25
                                              (host-memory-telemetry-kernel-pressure-level tel)
                                              (host-memory-telemetry-swapout-pages-per-s tel))))
                               (p-pkq6 (if q6-ok? (%pso1 e.prog "mg_pack_frspec_q6k_gpu") -1)))
                          (when (and q6-ok? (fx>= p-pkq6 0) (fx>= e.frspec-ids-bid 0))
                            (let* ((q6-bytes (q6sl.q6k-gpu-shortlist-arena-bytes e.K-fr H))
                                   (q6-bid   (gpu-prog-alloc-raw-buf! e.prog q6-bytes 0)))
                              (when (fx>= q6-bid 0)
                                (%pack2d! e.tape-u8 0 p-pkq6 (%cdiv e.K-fr 32) (fxquotient H 64) 128
                                          `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev q6-bid)))
                                          `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le '(0)))))
                                (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                                  (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
                                  (gpu-prog-release-tickets! e.prog))
                                ;; Strict pack-before-publish fence (`q6slArenaPublishProtocol`)!
                                (dflash-engine-set-fr-q6kgpu-arena! eng q6-bid e.K-fr p-pkq6)))))
                        (dflash-engine-apply-contig-tau16-prior! eng)
                        (when (fx>= bf16-tmp 0) (gpu-prog-free-buf! e.prog bf16-tmp)) (when (fx>= q4-tmp 0) (gpu-prog-free-buf! e.prog q4-tmp))
                        (set! e.base-pos 0) (set! e.ctx-len 0) (set! e.pending-stash 0) (set! e.has-weights? #t)
                        ;; `SC-14`: buffers stay allocated at `e.max-block-size` (`16`) and both `8`/`16`
                        ;; are warm-primed, while active `block-size` starts at `min(8, eff-blk)` so
                        ;; `clean-diff-ms-ewma` calibrates honestly at `bd = 8` without cold `B=16` burn!
                        (set! e.block-size (dflash-initial-active-block-size eff-blk))
                        ;; Tri-regime warm-prime closure + 3-pass steady-state observer calibration:
                        ;; pre-compiles ALL 3 attention regimes (`ctx = 1`, `ctx = 64`, `ctx = wctx`)
                        ;; and discards pass-1 cold-clock jitter via `dflash-warm-calibration-clean-ms`.
                        (%dflash-warm-prime-all-regimes! eng)
                        (let ((warm-clean e.clean-diff-ms-ewma))
                          (dflash-engine-clear-telemetry! eng)
                          (set! e.clean-diff-ms-ewma warm-clean)) #t))))))))))))

;; Shared dual-horizon tri-regime warm-prime + 3-pass robust Maxwell's Demon observer
;; calibration (`RFC-0007` `SC-1a`, `DflashDualHorizonSplitkAndSensorSafety.lean`):
;; pre-compiles ALL active horizon widths (`Bd in {8, 16}` <= `max-block-size`) across
;; all 3 attention regimes (`ctx = 1`, `ctx = 64`, `ctx = wctx`) so mid-turn adaptive
;; horizon switches (`Bd 8 <-> 16`) suffer ZERO cold Metal PSO/tape freeze!
(def (%dflash-warm-prime-all-regimes! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (when e.has-weights?
      (let ((old-bd  e.block-size)
            (old-ctx e.ctx-len)
            (old-blk e.total-blocks)
            (bds     (dflash-warm-prime-block-sizes e.block-size e.max-block-size))
            (tks     '()))
        (dynamic-wind
          void
          (lambda ()
            ;; Enqueue ALL `(bd, ctx-regime)` warm-prime CBs back-to-back onto Metal's
            ;; serial FIFO queue (`6` serial sync stalls + `6` discarded readbacks ->
            ;; `1` pipelined FIFO wave with `1` terminal wait + `0 us` FIFO reap).
            (let ((enqueue!
                    (lambda (ctx)
                      (set! e.ctx-len ctx)
                      (let ((tk (%dflash-submit-warm-prime-async! eng 0)))
                        (when (fx>= tk 0) (set! tks (cons tk tks)))))))
              (for-each
                (lambda (bd)
                  (set! e.block-size bd)
                  (let ((wctx (dflash-warm-splitk-ctx e.real-mtap? e.max-ctx bd)))
                    (enqueue! 1)
                    (when (and e.real-mtap? (fx>= e.max-ctx (fx+ 64 bd)))
                      (enqueue! 64))
                    (when (fx> wctx 1)
                      (enqueue! wctx))))
                bds))
            ;; Drain FIFO (last ticket first -> earlier tickets already retired -> 0 us reap)
            (for-each (lambda (tk) (gpu-prog-wait-ticket! e.prog tk)) tks)
            (set! tks '())
            (gpu-prog-release-tickets! e.prog)
            (set! e.block-size old-bd)
            (set! e.ctx-len 1)
            (set! e.clean-diff-ms-ewma 0.0)
            (let* ((p1 (%dflash-run-block-diffusion! eng 0))
                   (p2 (%dflash-run-block-diffusion! eng 0))
                   (p3 (%dflash-run-block-diffusion! eng 0)))
              (set! e.clean-diff-ms-ewma (dflash-warm-calibration-clean-ms p1 p2 p3))))
          (lambda ()
            (for-each (lambda (tk) (gpu-prog-wait-ticket! e.prog tk)) tks)
            (when (pair? tks) (gpu-prog-release-tickets! e.prog))
            (set! e.block-size old-bd)
            (set! e.ctx-len old-ctx)
            (set! e.total-blocks old-blk))))))
  (void))

;; Update byte-complete ranked `FR-Spec` shortlist and repack `Q4_0_GPU` tiles if already packed.
(def (dflash-engine-set-frspec-shortlist! (eng : dflash-block-engine) (ids-u32 : :u32vector)) => :boolean
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-prefetch! e)
    (when (hash-table? e.diff-tape-cache) (hash-clear! e.diff-tape-cache))
    (when (hash-table? e.ground-tape-cache) (hash-clear! e.ground-tape-cache))
    (let ((n-sl (if (and (fx>= e.frspec-ids-bid 0) (u32vector? ids-u32)) (fxmin e.K-fr (u32vector-length ids-u32)) 0)))
      (if (fx<= n-sl 0) #f
        (begin
          (do ((i 0 (fx+ i 1))) ((fx>= i n-sl)) (u32vector-set! e.frspec-ids-u32 i (u32vector-ref ids-u32 i)))
          (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr-draft))
          (%sync-frspec-tail-set! e)
          (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 n-sl)
          (when (and e.has-weights? (fx>= e.fr-q4gpu-bid 0) (fx>= e.p-frspec-pack 0)
                     (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype e.taps) e.H e.K-fr-draft #t #t))
            (let ((tp e.taps))
              (%pack2d! e.tape-u8 0 e.p-frspec-pack (%cdiv e.K-fr-draft 32) (fxquotient e.H 64) 128
                        `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.fr-q4gpu-bid)))
                        `((3 ,(u32s->u8v-le (list e.K-fr-draft))) (4 ,(u32s->u8v-le (list e.H))) (5 ,(u32s->u8v-le '(0)))))
              (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
                (gpu-prog-release-tickets! e.prog))
              (%dflash-repack-q6kgpu-shortlist! eng 0 (%cdiv (dflash-engine-fr-q6kgpu-len eng) 32) #t)
              (%dflash-warm-prime-all-regimes! eng)))
          #t)))))

(def (%frspec-toks-sig ctx-toks)
  (if (not (pair? ctx-toks))
    #f
    (let lp ((xs ctx-toks) (n 0) (last -1))
      (if (null? xs)
        (vector n (car ctx-toks) last)
        (lp (cdr xs) (fx+ n 1) (car xs))))))

(def (%frspec-sig=? a b) => :boolean
  (and (vector? a) (vector? b)
       (fx= (vector-ref a 0) (vector-ref b 0))
       (eqv? (vector-ref a 1) (vector-ref b 1))
       (eqv? (vector-ref a 2) (vector-ref b 2))))

;; `ST-4`: Prefill-overlapped read-only FR-Spec tail planning on `WSDeque` Actors!
;; Computes missing prompt tokens into a scratch copy of `e.frspec-ids-u32` concurrently
;; with Metal GPU prefill (ZERO GPU ops, fail-closed inside any `with-commit-barrier`).
(def (dflash-engine-preplan-frspec-async! (eng : dflash-block-engine) ctx-toks) => :boolean
  (using (e eng :- dflash-block-engine)
    (if (not (and e.has-weights? (not e.use-full-vocab?)
                  (fx>= e.frspec-ids-bid 0) (fx>= e.fr-q4gpu-bid 0) (fx>= e.p-frspec-pack 0)
                  (pair? ctx-toks)
                  (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype e.taps) e.H e.K-fr-draft #t #t)))
      #f
      (let* ((kfr    e.K-fr)
             (kdrf   e.K-fr-draft)
             (khead  (dflash-frspec-dynamic-head-size kdrf))
             (tail-n (fx- (fxmin kdrf (u32vector-length e.frspec-ids-u32)) khead))
             (sig    (%frspec-toks-sig ctx-toks)))
        (if (or (not sig)
                (not (dflash-frspec-async-plan-admissible? (:- (vector-ref sig 0) :fixnum) tail-n (current-commit-barrier-depth))))
          #f
          (begin
            (unless (hash-table? e.frspec-core-set)
              (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 kdrf)))
            (let* ((core-ht e.frspec-core-set)
                   (vsz     (eagle-hidden-taps-vocab-size e.taps))
                   (scratch (make-u32vector kfr 0))
                   (res-box (make-vector 1 #f)))
              (do ((i 0 (fx+ i 1))) ((fx>= i kfr))
                (u32vector-set! scratch i (u32vector-ref e.frspec-ids-u32 i)))
              (set! e.frspec-plan-sig sig)
              (set! e.frspec-plan-handle
                (cons res-box
                      (default-ws-pool-submit-async! 1 1
                        (lambda (_wid _sbuf _lo _hi)
                          (let-values (((added changed?)
                                        (dflash-plan-frspec-tail-pin! scratch core-ht kdrf vsz ctx-toks kfr)))
                            (vector-set! res-box 0 (vector scratch added changed?))))
                        1)))
              #t)))))))

;; Refresh FR-Spec shortlist with active context tokens:
;;   - Packed Q4_0_GPU mode (`fr-q4gpu-bid >= 0`): pins unique out-of-core prompt tokens
;;     into `[k-head .. k-fr)` (preserving the immutable universal bilingual core `[0 .. k-head)`),
;;     consuming any prefill-overlapped Actor plan in O(1) (`ST-4`) and repacking in-place
;;     asynchronously on Metal's serial FIFO queue (`PO-3b`) ONLY when tail changes!
;;   - Unpacked direct LM-head gather mode (`fr-q4gpu-bid < 0`): updates `frspec-ids-bid` directly.
(def (dflash-engine-refresh-frspec! (eng : dflash-block-engine) ctx-toks) => :void
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-prefetch! e)
    (let ((ph e.frspec-plan-handle)
          (ps e.frspec-plan-sig))
      (set! e.frspec-plan-handle #f)
      (set! e.frspec-plan-sig #f)
      (when (and e.has-weights? (not e.use-full-vocab?) (fx>= e.frspec-ids-bid 0))
        (cond
          ((fx< e.fr-q4gpu-bid 0)
           (let-values (((ids n) (eagle-build-frspec-ids-u32 (eagle-hidden-taps-vocab-size e.taps) ctx-toks e.K-fr #f)))
             (when (fx> n 0) (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 ids n))))
          ((and (fx>= e.p-frspec-pack 0)
                (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype e.taps) e.H e.K-fr-draft #t #t))
           (unless (hash-table? e.frspec-core-set)
             (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr-draft)))
           (let* ((sig     (%frspec-toks-sig ctx-toks))
                  (pre-res (and (pair? ph) (ws-async-handle? (cdr ph)) (%frspec-sig=? ps sig)
                                (begin (ws-pool-await-async! (cdr ph))
                                       (vector-ref (car ph) 0))))
                  (changed?
                   (if (and (vector? pre-res) (fx= (vector-length pre-res) 3))
                     (let ((ch? (vector-ref pre-res 2)))
                       (when ch?
                         (let* ((src   (:- (vector-ref pre-res 0) :u32vector))
                                (kfr   e.K-fr)
                                (khead (dflash-frspec-dynamic-head-size e.K-fr-draft)))
                           (do ((i khead (fx+ i 1))) ((fx>= i kfr))
                             (u32vector-set! e.frspec-ids-u32 i (u32vector-ref src i)))))
                       ch?)
                     (let-values (((_added ch?)
                                   (dflash-plan-frspec-tail-pin!
                                     e.frspec-ids-u32 e.frspec-core-set e.K-fr-draft
                                     (eagle-hidden-taps-vocab-size e.taps) ctx-toks e.K-fr)))
                       ch?))))
             (when changed?
               ;; `PO-3b` (`fifoFrspecAsyncSafe`): drain any pending async ticket BEFORE
               ;; host-writing `frspec-ids-bid`, then submit the 1-dispatch repack CB
               ;; asynchronously onto Metal's serial FIFO queue (0 host wait on TTFT!).
               (%dflash-drain-pending-ground! e)
               (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 e.K-fr)
               (let ((tp e.taps)
                     (kdrf  e.K-fr-draft)
                     (khead (dflash-frspec-dynamic-head-size e.K-fr-draft)))
                 (let-values (((tn-base gx) (dflash-frspec-pack-slice-plan kdrf khead #t)))
                   (%pack2d! e.tape-u8 0 e.p-frspec-pack gx (fxquotient e.H 64) 128
                             `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.fr-q4gpu-bid)))
                             `((3 ,(u32s->u8v-le (list kdrf))) (4 ,(u32s->u8v-le (list e.H))) (5 ,(u32s->u8v-le (list tn-base)))))
                   (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                     (when (fx>= tk 0)
                       (set! e.pending-ground-tk tk)))
                   (%dflash-repack-q6kgpu-shortlist! eng tn-base gx #f)
                   (set! e.frspec-tail-repacks (fx+ e.frspec-tail-repacks 1))
                   (%sync-frspec-tail-set! e))))))))))
  (void))

(def (%sync-frspec-tail-set! (e : dflash-block-engine)) => :void
  (let* ((kdrf  e.K-fr-draft)
         (khead (dflash-frspec-dynamic-head-size kdrf))
         (lim   (fxmin kdrf (u32vector-length e.frspec-ids-u32)))
         (tht   (if (hash-table? e.frspec-tail-set)
                  (begin (hash-clear! e.frspec-tail-set) e.frspec-tail-set)
                  (let ((h (make-hash-table-eqv))) (set! e.frspec-tail-set h) h))))
    (do ((i khead (fx+ i 1))) ((fx>= i lim))
      (hash-put! tht (u32vector-ref e.frspec-ids-u32 i) #t)))
  (void))

;; Online rate-limited mid-turn OOV dynamic tail-pinning
;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 2):
;; observes committed target tokens in O(n-acc) (`~0.1 us`); any token absent
;; from `core-set U tail-set` is queued and asynchronously pinned into `[k-head .. k-fr-draft)`
;; on Metal's serial FIFO queue (0 ms host wait!) once `oov-tail-repack-admissible?` holds.
(def (dflash-engine-observe-emitted-oov! (eng : dflash-block-engine)
                                         (acc-toks : :s32vector)
                                         (n-acc : :fixnum)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (let ((has-pk? (and e.has-weights? (not e.use-full-vocab?)
                        (fx>= e.frspec-ids-bid 0) (fx>= e.fr-q4gpu-bid 0) (fx>= e.p-frspec-pack 0)
                        (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype e.taps) e.H e.K-fr-draft #t #t))))
      (if (or (not has-pk?) (fx<= n-acc 0))
        0
        (begin
          (unless (hash-table? e.frspec-core-set)
            (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr-draft)))
          (unless (hash-table? e.frspec-tail-set)
            (%sync-frspec-tail-set! e))
          (set! e.oov-waves-since-repack (fx+ e.oov-waves-since-repack 1))
          (let ((vsz   (eagle-hidden-taps-vocab-size e.taps))
                (core  e.frspec-core-set)
                (tail  e.frspec-tail-set)
                (lim   (fxmin n-acc (s32vector-length acc-toks)))
                (added 0))
            (do ((i 0 (fx+ i 1))) ((fx>= i lim))
              (let ((tk (s32vector-ref acc-toks i)))
                (when (and (fx>= tk 0) (fx< tk vsz)
                           (not (hash-key? core tk))
                           (not (hash-key? tail tk))
                           (not (memv tk e.oov-pending-rev)))
                  (set! e.oov-pending-rev (cons tk e.oov-pending-rev))
                  (set! added (fx+ added 1)))))
            (if (fx> added 0)
              (begin
                (set! e.recent-oov-waves 4)
                (set! e.active-k-fr-draft e.K-fr-draft))
              (when (fx> e.recent-oov-waves 0)
                (set! e.recent-oov-waves (fx- e.recent-oov-waves 1))))
            (let ((pcnt (length e.oov-pending-rev))
                  (pf-act? (or e.prefetch-valid? (fx>= e.prefetch-tk 0))))
              ;; Tile-sliced tail repack (`BatchShortlistDecouplingAndIncrementalFrspecTailLaw.lean`):
              ;; repacks only the dynamic tail (`64` tiles = `2,048` rows) asynchronously on FIFO
              ;; while leaving core head rows `[0 .. k-head)` untouched and preserving live prefetches.
              (when (dflash-oov-tail-repack-admissible? #t #t pf-act? e.cooldown-rem pcnt e.oov-waves-since-repack)
                (let ((toks (reverse e.oov-pending-rev)))
                  (set! e.oov-pending-rev '())
                  (set! e.oov-waves-since-repack 0)
                  (let-values (((_ad ch?)
                                (dflash-plan-frspec-tail-pin!
                                  e.frspec-ids-u32 e.frspec-core-set e.K-fr-draft vsz toks e.K-fr)))
                    (when ch?
                      (%dflash-drain-pending-ground! e)
                      (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 e.K-fr)
                      (let ((tp e.taps)
                            (kdrf  e.K-fr-draft)
                            (khead (dflash-frspec-dynamic-head-size e.K-fr-draft)))
                        (let-values (((tn-base gx) (dflash-frspec-pack-slice-plan kdrf khead #t)))
                          (%pack2d! e.tape-u8 0 e.p-frspec-pack gx (fxquotient e.H 64) 128
                                    `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.fr-q4gpu-bid)))
                                    `((3 ,(u32s->u8v-le (list kdrf))) (4 ,(u32s->u8v-le (list e.H))) (5 ,(u32s->u8v-le (list tn-base)))))
                          (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                            (when (fx>= tk 0)
                              (set! e.pending-ground-tk tk)))
                          (%dflash-repack-q6kgpu-shortlist! eng tn-base gx #f)
                          (set! e.frspec-tail-repacks (fx+ e.frspec-tail-repacks 1))
                          (%sync-frspec-tail-set! e))))))))
            added))))))

;; Install in-CB multi-depth residual tap capture hook (`SB-18` C4-safe, `SB-18b` C4-safe pre-submit, `SB-19` dyadic).
(def (dflash-engine-install-tap-hook! (eng : dflash-block-engine) tenc) => :void
  (using (e eng :- dflash-block-engine)
    (c4-register-pre-submit-hook! tenc 'dflash-tap-rows
      (lambda (enc op-start op-end B pos0 lm? akb)
        (when (and (fx= op-start 0) (fx> B 0))
          (when (and e.has-weights? (fx> e.pending-prefill-rows 0) (fx= pos0 e.pending-prefill-end-pos))
            (let ((prows e.pending-prefill-rows))
              (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
              (%dflash-flush-stash! e)
              (when (dflash-engine-ground-context-rows! eng #f prows 0)
                (set! e.prefill-chunk-grounded? #t))))
          (when (and e.has-weights? (fx< pos0 (fx+ e.base-pos (fx+ e.ctx-len e.pending-stash))))
            (dflash-engine-rollback-ctx! eng pos0)
            (set! e.prefill-chunk-grounded? #t))
          (let ((rows (dflash-tap-grid-rows B e.tap-max-rows)))
            (set! e.last-tap-rows rows)
            ;; Clear stale compiled tap-row bounds before each wave so tape-cache hits
            ;; use `e.last-tap-rows` instead of an earlier chunk's compiled row count.
            (set! e.tap-rows-min 0)
            (set! e.tap-rows-max 0)
            ;; `EBC-2b`: Never classify fused-tail decode waves (`exact-lmhead-pruner` with
            ;; `run-lmhead = 0` inside `current-fused-lmhead-tail-tape`) as prefill chunks.
            (if (dflash-ebc-tap-prefill-pending-admissible? lm? B (and (current-fused-lmhead-tail-tape) #t))
              (begin (set! e.pending-prefill-rows rows) (set! e.pending-prefill-end-pos (fx+ pos0 B)))
              (begin (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)))))))
    (if (and e.real-mtap? (fx>= e.p-tap-sc 0) (fx>= e.tap-mh-f16-bid 0))
      (let* ((lops (discover-target-layer-end-ops e.prog)) (nL (vector-length lops)) (M e.fc-in-mult)
             (tids (if (and (vector? e.target-layer-ids) (fx= (vector-length e.target-layer-ids) M)) e.target-layer-ids
                     (let ((v (make-vector M 0))) (do ((m 0 (fx+ m 1))) ((fx>= m M) v) (vector-set! v m (fxmin (fx- nL 1) (fxquotient (fx* (fx+ m 1) nL) (fx+ M 1))))))))
             (op-ht (make-hash-table-eqv)) (H e.H) (dst e.tap-mh-f16-bid) (mrows e.tap-max-rows) (p-sc e.p-tap-sc))
        (do ((m 0 (fx+ m 1))) ((fx>= m M))
          (let ((lid (vector-ref tids m)))
            (when (and (fx>= lid 0) (fx< lid nL))
              (let ((pr (vector-ref lops lid))) (hash-put! op-ht (car pr) (cons m (cdr pr)))))))
        (c4-register-post-tap-hook! tenc (list 'dflash-mtap M dst (vector->list tids))
          (lambda (op-i op B emit-tg! mark-nd!)
            (let ((hit (hash-get op-ht op-i)))
              (when hit
                (let* ((m-idx (car hit)) (src-b (cdr hit))
                       (eff-mr (dflash-effective-tap-cap mrows (:- (current-oopp-active-tail-cap) :fixnum)))
                       (rows (dflash-tap-grid-rows B eff-mr))
                       (gx (%cdiv (fx* rows H) 256)))
                  (if (fx= m-idx 0)
                    (begin (set! e.tap-rows-min rows) (set! e.tap-rows-max rows))
                    (begin (set! e.tap-rows-min (fxmin e.tap-rows-min rows))
                           (set! e.tap-rows-max (fxmax e.tap-rows-max rows))))
                  (if (and (fx= eff-mr mrows) (fx<= B mrows))
                    (emit-tg! p-sc gx 1 1 256 1 1 `((0 ,(%h-dev src-b)) (1 ,(%h-dev dst))) `((2 ,H) (3 ,B) (4 ,eff-mr) (5 ,M) (6 ,m-idx)) H 256 (dflash-tap-scatter-b-imm-offset))
                    (begin (mark-nd!)
                           (emit-tg! p-sc gx 1 1 256 1 1 `((0 ,(%h-dev src-b)) (1 ,(%h-dev dst))) `((2 ,H) (3 ,B) (4 ,eff-mr) (5 ,M) (6 ,m-idx))))))))))
        (graph-tape-invalidate-tapes! tenc))
      (using (tp e.taps :- eagle-hidden-taps)
        (when (and tp.supported? (fx>= e.p-tap 0))
          (let ((H tp.hidden-dim) (p-tap e.p-tap) (lo-i tp.tap-lo-op) (mid-i tp.tap-mid-op) (hi-i tp.tap-hi-op)
                (lo-b tp.tap-lo-bid) (mid-b tp.tap-mid-bid) (hi-b tp.tap-hi-bid)
                (dst-lo e.tap-lo-bid) (dst-mid e.tap-mid-bid) (dst-hi e.tap-hi-bid))
            (c4-register-post-tap-hook! tenc (list 'dflash-taps lo-i mid-i hi-i dst-lo dst-mid dst-hi)
              (lambda (op-i op B emit-tg! mark-nd!)
                (let ((pair (cond ((fx= op-i lo-i) (cons lo-b dst-lo)) ((fx= op-i mid-i) (cons mid-b dst-mid)) ((fx= op-i hi-i) (cons hi-b dst-hi)) (else #f))))
                  (when pair
                    (mark-nd!)
                    (let* ((rows (dflash-tap-grid-rows B +dflash-tap-max-rows+)) (gx (%cdiv (fx* rows H) 256)))
                      (emit-tg! p-tap gx 1 1 256 1 1 `((0 ,(%h-dev (car pair))) (1 ,(%h-dev (cdr pair)))) `((2 ,H) (3 ,B) (4 ,+dflash-tap-max-rows+)))))))))))))
  (void))

