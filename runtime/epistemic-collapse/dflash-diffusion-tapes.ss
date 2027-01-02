;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DFlash Metal Command-Tape Packing, Context Grounding, Cached Block-Diffusion
;;; Compilation, & 1-CB Fused Async Ground+Diffusion Prefetch
;;; (`runtime/epistemic-collapse/dflash-diffusion-tapes.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le u8-put-u32-le! pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-tape-concurrent?
                 dag-compile-adaptive-tape-with-patches!
                 dag-fuse-adaptive-tapes!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface
                 MetalTileLowering. Q4_0PackedWeightFormat. Q4_0RawWeightFormat. Bf16NativeWeightFormat.
                 BidirSwAttnTopology. BidirFullAttnTopology.
                 resolve-tile-batch-regime resolve-tile-attn-regime resolve-tile-lmhead-mode
                 resolve-linear-dispatch-plan/cached
                 resolve-glu-dispatch-plan/cached
                 resolve-attn-dispatch-plan/cached
                 resolve-lmhead-dispatch-plan/cached
                 tile-linear-dispatch-plan
                 tile-linear-dispatch-plan-strategy tile-linear-dispatch-plan-split-k
                 tile-linear-dispatch-plan-gx tile-linear-dispatch-plan-gy
                 tile-linear-dispatch-plan-threads-tg
                 tile-glu-dispatch-plan
                 tile-glu-dispatch-plan-strategy
                 tile-glu-dispatch-plan-gx tile-glu-dispatch-plan-gy
                 tile-glu-dispatch-plan-threads-tg
                 tile-attn-dispatch-plan
                 tile-attn-dispatch-plan-strategy tile-attn-dispatch-plan-splits
                 tile-attn-dispatch-plan-gx tile-attn-dispatch-plan-gy
                 tile-attn-dispatch-plan-threads-tg
                 tile-attn-dispatch-plan-red-gx tile-attn-dispatch-plan-red-gy
                 tile-attn-dispatch-plan-red-threads-tg
                 tile-lmhead-dispatch-plan
                 tile-lmhead-dispatch-plan-strategy tile-lmhead-dispatch-plan-topk-strategy
                 tile-lmhead-dispatch-plan-proj-gx tile-lmhead-dispatch-plan-proj-gy
                 tile-lmhead-dispatch-plan-proj-threads-tg
                 tile-lmhead-dispatch-plan-topk-splits
                 tile-lmhead-dispatch-plan-red-gx tile-lmhead-dispatch-plan-red-gy
                 tile-lmhead-dispatch-plan-red-threads-tg
                 tile-lmhead-dispatch-plan-mg-gx tile-lmhead-dispatch-plan-mg-gy
                 tile-lmhead-dispatch-plan-mg-threads-tg
                 tile-lmhead-dispatch-plan-softcap-in-topk?)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "eagle-keg3-codec.ss"
        "dflash-tree-builder.ss"
        "dflash-real-ckpt-loader.ss"
        (only-in "dflash-config-and-taps.ss" dflash-ground-rebase-needed?)
        "speculative-roi-gate.ss"
        "dflash-governance-policy.ss"
        "dflash-engine-state.ss"
        "dflash-ground-tapes.ss")

(export
  %emit-dflash-lin!
  %dflash-pack-ground-chunk!
  %dflash-prepare-ground-tape!
  dflash-engine-ground-context-rows!
  dflash-engine-ground-context-span!
  dflash-engine-ground-context!
  %dflash-flush-stash!
  %dflash-prepare-diffusion-tape!
  %dflash-submit-warm-prime-async!
  %dflash-submit-fused-ground-and-prefetch!
  %dflash-launch-prefetch-async!
  %dflash-run-block-diffusion!
  %dflash-run-prefix-seeded-diffusion!)

;; Linear dispatch emitters and cached context grounding live in `dflash-ground-tapes.ss`
;; and are re-exported above for 100% interface parity.

;; Shared cached diffusion tape builder/patcher (`dflash_cached_tape_patch_exact_sound`):
;; writes `anchor-tok` (or `prefix-len` seeded tokens when `prefix-toks-opt` is supplied)
;; into `tok1-bid` and returns `(values sub-tape sub-ci hit?)`.
(def (%dflash-prepare-diffusion-tape! (e : dflash-block-engine) (anchor-tok : :fixnum)
                                      (prefix-toks-opt #f) (prefix-len : :fixnum := 0))
  (using (tp e.taps :- eagle-hidden-taps)
    (let* ((bd e.block-size) (H e.H) (qdim (fx* e.n-q e.hd)) (kvdim (fx* e.n-kv e.hd))
           (qkv-d (fx+ qdim (fx* 2 kvdim))) (use-q4? e.packed-q4gpu?)
           (pfx-n  (if (and (s32vector? prefix-toks-opt) (fx> prefix-len 1) (fx< prefix-len bd))
                     (fxmin 15 prefix-len)
                     0))
           (has-sk? (and (fx>= e.p-bidir-sw-amx-sk 0) (fx>= e.p-bidir-sw-sk-red 0)
                         (fx>= e.split-o-bid 0) (fx>= e.split-ml-bid 0)
                         (fx= e.hd 128) (fx> e.n-kv 0) (fx= (fxmodulo e.n-q e.n-kv) 0) (fx<= bd 16)))
           (reg    (dflash-attn-regime-bucket e.real-mtap? has-sk? e.ctx-len))
           (kdrf   (if (and (fx> e.active-k-fr-draft 0) (fx<= e.active-k-fr-draft e.K-fr-draft))
                     e.active-k-fr-draft e.K-fr-draft))
           (dag?   (wavefront-inram-concurrent-dag-enabled?))
           (ckey   (if (fx> pfx-n 1)
                     (list 'pfx bd pfx-n reg use-q4? e.use-full-vocab? e.fr-q4gpu-bid kdrf dag?)
                     (list bd reg use-q4? e.use-full-vocab? e.fr-q4gpu-bid kdrf dag?)))
           (ht     e.diff-tape-cache)
           (hit    (and (hash-table? ht) (hash-get ht ckey))))
      (if (fx> pfx-n 1)
        (let ((ptv (:- prefix-toks-opt :s32vector))
              (vmax (fx- tp.vocab-size 1)))
          (do ((i 0 (fx+ i 1))) ((fx>= i pfx-n))
            (u32vector-set! e.host-tok1 i (fxmax 0 (fxmin vmax (s32vector-ref ptv i)))))
          (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 pfx-n))
        (begin
          (u32vector-set! e.host-tok1 0 (fxmax 0 (fxmin (fx- tp.vocab-size 1) anchor-tok)))
          (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 1)))
      (if hit
        (let* ((u    (:- (vector-ref hit 0) :u8vector))
               (ci   (:- (vector-ref hit 1) :fixnum))
               (offs (:- (vector-ref hit 2) :vector))
               (ulen (u8vector-length u))
               (n-o  (vector-length offs)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n-o))
            (let ((off (:- (vector-ref offs i) :fixnum)))
              (when (dflash-tape-patch-safe? ulen off)
                (u8-put-u32-le! u off e.ctx-len))))
          (values u ci #t))
        (let* ((p-qg (if (fx<= bd 8) e.p-q4-glu-m8 e.p-q4-glu-m16))
               (tape e.tape-u8)
               (cap-d (fxquotient (u8vector-length tape) +dev-disp-bytes+))
               (dnodes (make-vector cap-d #f))
               (h-tok1 (%h-dev e.tok1-bid))
               (h-emb  (%h-dev e.emb-tmp-bid))
               (h-mask (%h-dev e.mask-emb-bid))
               (h-blkh (%h-dev e.blk-h-bid))
               (h-nrm  (%h-dev e.blk-norm-bid))
               (h-qkv  (%h-dev e.blk-qkv-bid))
               (h-attn (%h-dev e.blk-attn-bid))
               (h-proj (%h-dev e.blk-proj-bid))
               (h-ffn  (%h-dev e.blk-ffn-bid))
               (h-sk   (if (fx>= e.sk-partial-bid 0) (%h-dev e.sk-partial-bid) -1))
               (set-lin-nodes!
                 (lambda (l0 l1 h-x h-y add-y?)
                   (let ((y-rd (if add-y? (list (make-dag-access h-y 'all)) '())))
                     (if (and (fx= (fx- l1 l0) 2) (fx>= h-sk 0))
                       (begin
                         (vector-set! dnodes l0
                           (make-dag-node (list (make-dag-access h-x 'all))
                                          (list (make-dag-access h-sk 'all)) #f))
                         (vector-set! dnodes (fx+ l0 1)
                           (make-dag-node (cons (make-dag-access h-sk 'all) y-rd)
                                          (list (make-dag-access h-y 'all)) #f)))
                       (do ((k l0 (fx+ k 1))) ((fx>= k l1))
                         (vector-set! dnodes k
                           (make-dag-node (cons (make-dag-access h-x 'all) y-rd)
                                          (list (make-dag-access h-y 'all)) #f)))))))
               (ci 0) (ctx-offs '()))
          (if (fx> pfx-n 1)
            (begin
              ;; Prefix-seeded Pass-2: fill `blk_h[0..bd-1]` with mask embeddings first,
              ;; then overwrite rows `0..pfx-n-1` directly via multi-row `mg_embed_gather_b`.
              (%pack2d! tape ci e.p-seed bd 1 256
                        `((0 ,h-emb) (1 ,h-mask) (2 ,h-blkh))
                        `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list bd))) (5 ,(u32s->u8v-le (list e.mask-stride)))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-emb 'all) (make-dag-access h-mask 'all))
                               (list (make-dag-access h-blkh 'all)) #f))
              (set! ci (fx+ ci 1))
              (pack-gpu-dispatch-256b! tape ci +dev-disp-threads+ e.p-embed H pfx-n 1 256 1 1
                `((0 ,(%h-w tp.embed-wid)) (1 ,h-blkh) (2 ,h-tok1))
                `((3 ,(u32s->u8v-le (list pfx-n))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list tp.embed-dtype)))
                  (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le (list tp.embed-scale)))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-tok1 'all) (make-dag-access h-blkh 'all))
                               (list (make-dag-access h-blkh 'all)) #f))
              (set! ci (fx+ ci 1)))
            (begin
              (pack-gpu-dispatch-256b! tape ci +dev-disp-threads+ e.p-embed H 1 1 256 1 1
                `((0 ,(%h-w tp.embed-wid)) (1 ,h-emb) (2 ,h-tok1))
                `((3 ,(u32s->u8v-le '(1))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list tp.embed-dtype)))
                  (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le (list tp.embed-scale)))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-tok1 'all))
                               (list (make-dag-access h-emb 'all)) #f))
              (set! ci (fx+ ci 1))
              (%pack2d! tape ci e.p-seed bd 1 256
                        `((0 ,h-emb) (1 ,h-mask) (2 ,h-blkh))
                        `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list bd))) (5 ,(u32s->u8v-le (list e.mask-stride)))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-emb 'all) (make-dag-access h-mask 'all))
                               (list (make-dag-access h-blkh 'all)) #f))
              (set! ci (fx+ ci 1))))
          (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
            (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
              (%pack2d! tape ci e.p-norm bd 1 256
                        `((0 ,h-blkh) (1 ,h-blkh) (2 ,(%h-dev lb.wn-attn)) (3 ,h-nrm))
                        `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-blkh 'all))
                               (list (make-dag-access h-nrm 'all)) #f))
              (let* ((qkv0 (fx+ ci 1))
                     (qkv1 (%emit-dflash-lin! e tape qkv0 lb.w-qkv e.blk-norm-bid e.blk-qkv-bid qkv-d H bd 0 use-q4?)))
                (set-lin-nodes! qkv0 qkv1 h-nrm h-qkv #f)
                (set! ci qkv1))
              (if (dflash-dual-qknorm-admissible? e.p-qknorm-dual lb.wn-q lb.wn-k e.n-q e.n-kv e.hd)
                (begin
                  (%pack2d! tape ci e.p-qknorm-dual (fx+ e.n-q e.n-kv) bd 256
                            `((0 ,h-qkv) (1 ,(%h-dev lb.wn-q)) (2 ,(%h-dev lb.wn-k)))
                            `((3 ,(u32s->u8v-le (list e.n-q))) (4 ,(u32s->u8v-le (list e.n-kv)))
                              (5 ,(u32s->u8v-le (list e.hd))) (6 ,(u32s->u8v-le (list qkv-d)))
                              (7 ,(u32s->u8v-le (list bd))) (8 ,(f32->u8v-le e.eps))))
                  (vector-set! dnodes ci
                    (make-dag-node (list (make-dag-access h-qkv 'all))
                                   (list (make-dag-access h-qkv 'all)) #f))
                  (set! ci (fx+ ci 1)))
                (begin
                  (when (and (fx>= lb.wn-q 0) (fx>= e.p-qknorm 0))
                    (%pack2d! tape ci e.p-qknorm e.n-q bd 256 `((0 ,h-qkv) (1 ,(%h-dev lb.wn-q)))
                              `((2 ,(u32s->u8v-le (list e.n-q))) (3 ,(u32s->u8v-le (list e.hd))) (4 ,(u32s->u8v-le (list qkv-d)))
                                (5 ,(u32s->u8v-le '(0))) (6 ,(u32s->u8v-le (list bd))) (7 ,(f32->u8v-le e.eps))))
                    ;; Disjoint `'q` slice (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` Theorem 1)
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access h-qkv 'q))
                                     (list (make-dag-access h-qkv 'q)) #f))
                    (set! ci (fx+ ci 1)))
                  (when (and (fx>= lb.wn-k 0) (fx>= e.p-qknorm 0))
                    (%pack2d! tape ci e.p-qknorm e.n-kv bd 256 `((0 ,h-qkv) (1 ,(%h-dev lb.wn-k)))
                              `((2 ,(u32s->u8v-le (list e.n-kv))) (3 ,(u32s->u8v-le (list e.hd))) (4 ,(u32s->u8v-le (list qkv-d)))
                                (5 ,(u32s->u8v-le (list qdim))) (6 ,(u32s->u8v-le (list bd))) (7 ,(f32->u8v-le e.eps))))
                    ;; Disjoint `'k` slice (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` Theorem 1)
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access h-qkv 'k))
                                     (list (make-dag-access h-qkv 'k)) #f))
                    (set! ci (fx+ ci 1)))))
              (set! ctx-offs (cons (fx+ (fx* ci +dev-disp-bytes+) 188) ctx-offs))
              ;; Bidirectional Attention via S-Tile-Lang CLOS-MOP `(Backend x AttnTopology x AttnRegime)`
              (let* ((amx-ok? (and (fx>= e.p-bidir-sw-amx 0)
                                   (or (fx= e.hd 128) (fx= e.hd 256))
                                   (fx> e.n-kv 0)
                                   (fx= (fxmodulo e.n-q e.n-kv) 0)
                                   (fx<= bd 16)))
                     (topo    (if e.real-mtap? BidirSwAttnTopology. BidirFullAttnTopology.))
                     (areg    (resolve-tile-attn-regime amx-ok? has-sk? reg))
                     (aplan   (resolve-attn-dispatch-plan/cached
                                MetalTileLowering. topo areg e.n-q e.n-kv bd)))
                (using (ap aplan :- tile-attn-dispatch-plan)
                  (case ap.strategy
                    ((bidir-sw-amx-splitk)
                     (let ((h-so (%h-dev e.split-o-bid))
                           (h-sm (%h-dev e.split-ml-bid)))
                       (%pack2d! tape ci e.p-bidir-sw-amx-sk ap.gx ap.gy ap.threads-tg
                                 `((0 ,h-qkv) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)) (3 ,h-so) (4 ,h-sm))
                                 `((5 ,(u32s->u8v-le (list e.n-q))) (6 ,(u32s->u8v-le (list e.n-kv))) (7 ,(u32s->u8v-le (list e.hd)))
                                   (8 ,(u32s->u8v-le (list e.ctx-len))) (9 ,(u32s->u8v-le (list bd))) (10 ,(u32s->u8v-le (list lb.win-len)))
                                   (11 ,(f32->u8v-le e.rope-theta)) (12 ,(u32s->u8v-le (list ap.splits)))))
                       (vector-set! dnodes ci
                         (make-dag-node (list (make-dag-access h-qkv 'all)
                                              (make-dag-access (%h-dev lb.ctx-k) 'all)
                                              (make-dag-access (%h-dev lb.ctx-v) 'all))
                                        (list (make-dag-access h-so 'all) (make-dag-access h-sm 'all)) #f))
                       (set! ci (fx+ ci 1))
                       (%pack2d! tape ci e.p-bidir-sw-sk-red ap.red-gx ap.red-gy ap.red-threads-tg
                                 `((0 ,h-so) (1 ,h-sm) (2 ,h-attn))
                                 `((3 ,(u32s->u8v-le (list e.n-q))) (4 ,(u32s->u8v-le (list e.n-kv))) (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le (list ap.splits)))))
                       (vector-set! dnodes ci
                         (make-dag-node (list (make-dag-access h-so 'all) (make-dag-access h-sm 'all))
                                        (list (make-dag-access h-attn 'all)) #f))))
                    ((bidir-sw-amx)
                     (let ((p-exec (if (and (fx= e.hd 128) (fx>= e.p-bidir-sw-amx-hd128 0))
                                     e.p-bidir-sw-amx-hd128
                                     e.p-bidir-sw-amx)))
                       (%pack2d! tape ci p-exec ap.gx ap.gy ap.threads-tg
                                 `((0 ,h-qkv) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)) (3 ,h-attn))
                                 `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv))) (6 ,(u32s->u8v-le (list e.hd)))
                                   (7 ,(u32s->u8v-le (list e.ctx-len))) (8 ,(u32s->u8v-le (list bd))) (9 ,(u32s->u8v-le (list lb.win-len))) (10 ,(f32->u8v-le e.rope-theta)))))
                     (vector-set! dnodes ci
                       (make-dag-node (list (make-dag-access h-qkv 'all)
                                            (make-dag-access (%h-dev lb.ctx-k) 'all)
                                            (make-dag-access (%h-dev lb.ctx-v) 'all))
                                      (list (make-dag-access h-attn 'all)) #f)))
                    ((bidir-sw-scalar)
                     (%pack2d! tape ci e.p-bidir-sw ap.gx ap.gy ap.threads-tg
                               `((0 ,h-qkv) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)) (3 ,h-attn))
                               `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv))) (6 ,(u32s->u8v-le (list e.hd)))
                                 (7 ,(u32s->u8v-le (list e.ctx-len))) (8 ,(u32s->u8v-le (list bd))) (9 ,(u32s->u8v-le (list lb.win-len))) (10 ,(f32->u8v-le e.rope-theta))))
                     (vector-set! dnodes ci
                       (make-dag-node (list (make-dag-access h-qkv 'all)
                                            (make-dag-access (%h-dev lb.ctx-k) 'all)
                                            (make-dag-access (%h-dev lb.ctx-v) 'all))
                                      (list (make-dag-access h-attn 'all)) #f)))
                    (else
                     (%pack2d! tape ci e.p-bidir ap.gx ap.gy ap.threads-tg
                               `((0 ,h-qkv) (1 ,(%h-dev e.ctx-k-bid)) (2 ,(%h-dev e.ctx-v-bid)) (3 ,h-attn))
                               `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv))) (6 ,(u32s->u8v-le (list e.hd)))
                                 (7 ,(u32s->u8v-le (list e.ctx-len))) (8 ,(u32s->u8v-le (list bd))) (9 ,(f32->u8v-le e.rope-theta))))
                     (vector-set! dnodes ci
                       (make-dag-node (list (make-dag-access h-qkv 'all)
                                            (make-dag-access (%h-dev e.ctx-k-bid) 'all)
                                            (make-dag-access (%h-dev e.ctx-v-bid) 'all))
                                      (list (make-dag-access h-attn 'all)) #f))))))
              (let* ((wo0 (fx+ ci 1))
                     (wo1 (%emit-dflash-lin! e tape wo0 lb.w-o e.blk-attn-bid e.blk-proj-bid H qdim bd 0 use-q4?)))
                (set-lin-nodes! wo0 wo1 h-attn h-proj #f)
                (set! ci wo1))
              (%pack2d! tape ci e.p-norm bd 1 256
                        `((0 ,h-proj) (1 ,h-blkh) (2 ,(%h-dev lb.wn-ffn)) (3 ,h-nrm))
                        `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(1)))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-proj 'all) (make-dag-access h-blkh 'all))
                               (list (make-dag-access h-blkh 'all) (make-dag-access h-nrm 'all)) #f))
              (set! ci (fx+ ci 1))
              ;; Fused GLU via S-Tile-Lang CLOS-MOP `(Backend x WeightFormat x BatchRegime)`
              (let* ((gwfmt (if (and use-q4? (fx>= p-qg 0)) Q4_0PackedWeightFormat. Q4_0RawWeightFormat.))
                     (gplan (resolve-glu-dispatch-plan/cached
                              MetalTileLowering. gwfmt (resolve-tile-batch-regime bd) e.I-d bd)))
                (using (gp gplan :- tile-glu-dispatch-plan)
                  (let ((p-exec (if (eq? gp.strategy 'q4-glu-scalar) e.p-glu p-qg)))
                    (%pack2d! tape ci p-exec gp.gx gp.gy gp.threads-tg
                              `((0 ,(%h-dev lb.w-gate)) (1 ,(%h-dev lb.w-up)) (2 ,h-nrm) (3 ,h-ffn))
                              `((4 ,(u32s->u8v-le (list e.I-d))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list e.act-kind)))))
                    (vector-set! dnodes ci
                      (make-dag-node (list (make-dag-access h-nrm 'all))
                                     (list (make-dag-access h-ffn 'all)) #f)))))
              (let* ((wd0 (fx+ ci 1))
                     (wd1 (%emit-dflash-lin! e tape wd0 lb.w-down e.blk-ffn-bid e.blk-h-bid H e.I-d bd 1 use-q4?)))
                (set-lin-nodes! wd0 wd1 h-ffn h-blkh #t)
                (set! ci wd1))))
          (%pack2d! tape ci e.p-norm bd 1 256
                    `((0 ,h-blkh) (1 ,h-blkh) (2 ,(%h-dev e.wn-out-bid)) (3 ,h-nrm))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
          (vector-set! dnodes ci
            (make-dag-node (list (make-dag-access h-blkh 'all))
                           (list (make-dag-access h-nrm 'all)) #f))
          (set! ci (fx+ ci 1))
          ;; LM-Head / FR-Spec / Split-K Top-K via S-Tile-Lang CLOS-MOP `(Backend x LmHeadMode x BatchRegime)`
          (let* ((m16?     (fx> bd 8))
                 (p-cbn    (if m16? e.p-cbn-m16 e.p-cbn-m8))
                 (cbn-ok?  (and e.use-full-vocab? (fx>= e.cbn-val-bid 0) (fx>= p-cbn 0) (fx>= e.p-cbn-red 0)))
                 (p-ql     (if m16? e.p-q4-lin-m16 e.p-q4-lin-m8))
                 (p-top2   (if m16? e.p-q4-top2-m16 e.p-q4-top2-m8))
                 (use-q4l? (and (fx>= e.fr-q4gpu-bid 0) (fx>= p-ql 0)))
                 (fused-top2? (and (not cbn-ok?) use-q4l?
                                   (fx>= p-top2 0) (fx>= e.p-q4-top2-mg 0)
                                   (fx>= e.splitk-f32-bid 0) (fx>= e.splitk-u32-bid 0)))
                 (sk-ok?   (and (fx>= e.p-topk-sk 0) (fx>= e.p-topk-mg 0)
                                (fx>= e.splitk-f32-bid 0) (fx>= e.splitk-u32-bid 0)))
                 (lm-mode  (resolve-tile-lmhead-mode cbn-ok? use-q4l? (fx>= e.p-frspec-blk 0)))
                 (lm-plan  (resolve-lmhead-dispatch-plan/cached
                             MetalTileLowering. lm-mode (resolve-tile-batch-regime bd)
                             (if cbn-ok? tp.vocab-size kdrf) e.cbn-n-blks bd sk-ok?))
                 (h-otoks  (%h-dev e.out-toks-bid))
                 (h-ometa  (%h-dev e.out-meta-bid)))
            (using (lp lm-plan :- tile-lmhead-dispatch-plan)
              (case lp.strategy
                ((cbn-m8 cbn-m16)
                 (let ((h-cv (%h-dev e.cbn-val-bid))
                       (h-ci (%h-dev e.cbn-idx-bid)))
                   (%pack2d! tape ci p-cbn lp.proj-gx lp.proj-gy lp.proj-threads-tg
                             `((0 ,(%h-w tp.lm-wid)) (1 ,h-nrm) (2 ,h-cv) (3 ,h-ci))
                             `((4 ,(u32s->u8v-le (list tp.vocab-size))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd)))
                               (7 ,(u32s->u8v-le (list tp.lm-softcap))) (8 ,(u32s->u8v-le (list e.cbn-n-blks)))))
                   (vector-set! dnodes ci
                     (make-dag-node (list (make-dag-access h-nrm 'all))
                                    (list (make-dag-access h-cv 'all) (make-dag-access h-ci 'all)) #f))
                   (set! ci (fx+ ci 1))
                   (%pack2d! tape ci e.p-cbn-red lp.red-gx lp.red-gy lp.red-threads-tg
                             `((0 ,h-cv) (1 ,h-ci) (2 ,h-otoks) (3 ,h-ometa))
                             `((4 ,(u32s->u8v-le (list e.cbn-n-blks))) (5 ,(u32s->u8v-le (list bd)))))
                   (vector-set! dnodes ci
                     (make-dag-node (list (make-dag-access h-cv 'all) (make-dag-access h-ci 'all))
                                    (list (make-dag-access h-otoks 'all) (make-dag-access h-ometa 'all)) #f))
                   (set! ci (fx+ ci 1))))
                (else
                 (if fused-top2?
                   ;; Zero-Logits-Traffic Fused Q4_0_GPU FR-Spec Top-2 + Exact Shannon Entropy (2 dispatches, 0 logits write/read!)
                   (let* ((h-sf  (%h-dev e.splitk-f32-bid))
                          (h-su  (%h-dev e.splitk-u32-bid))
                          (h-frs (%h-dev e.frspec-ids-bid))
                          (nblks (%cdiv kdrf 64)))
                     (%pack2d! tape ci p-top2 nblks 1 256
                               `((0 ,(%h-dev e.fr-q4gpu-bid)) (1 ,h-nrm) (2 ,h-sf) (3 ,h-su))
                               `((4 ,(u32s->u8v-le (list kdrf))) (5 ,(u32s->u8v-le (list H)))
                                 (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list tp.lm-softcap)))
                                 (8 ,(u32s->u8v-le (list nblks)))))
                     (vector-set! dnodes ci
                       (make-dag-node (list (make-dag-access h-nrm 'all))
                                      (list (make-dag-access h-sf 'all) (make-dag-access h-su 'all)) #f))
                     (set! ci (fx+ ci 1))
                     (%pack2d! tape ci e.p-q4-top2-mg bd 1 256
                               `((0 ,h-sf) (1 ,h-su) (2 ,h-frs) (3 ,h-otoks) (4 ,h-ometa))
                               `((5 ,(u32s->u8v-le (list kdrf))) (6 ,(u32s->u8v-le (list bd)))
                                 (7 ,(u32s->u8v-le (list nblks)))))
                     (vector-set! dnodes ci
                       (make-dag-node (list (make-dag-access h-sf 'all) (make-dag-access h-su 'all)
                                            (make-dag-access h-frs 'all))
                                      (list (make-dag-access h-otoks 'all) (make-dag-access h-ometa 'all)) #f))
                     (set! ci (fx+ ci 1)))
                   (let ((h-log (%h-dev e.logits-bid))
                         (h-frs (%h-dev e.frspec-ids-bid)))
                     (case lp.strategy
                       ((frspec-q4gpu-m8 frspec-q4gpu-m16)
                        (let* ((wf   (dflash-engine-wks-lin-flags e))
                               (wks? (if (fx<= bd 8) (car wf) (cdr wf)))
                               (pgx  (if wks? (%cdiv kdrf 32) lp.proj-gx))
                               (ptg  (if wks? 128 lp.proj-threads-tg)))
                          (%pack2d! tape ci p-ql pgx lp.proj-gy ptg
                                    `((0 ,(%h-dev e.fr-q4gpu-bid)) (1 ,h-nrm) (2 ,h-log))
                                    `((3 ,(u32s->u8v-le (list kdrf))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                                      (6 ,(u32s->u8v-le '(0))) (7 ,(u32s->u8v-le '(0))))))
                        (vector-set! dnodes ci
                          (make-dag-node (list (make-dag-access h-nrm 'all))
                                         (list (make-dag-access h-log 'all)) #f)))
                       ((frspec-blk)
                        (%pack2d! tape ci e.p-frspec-blk lp.proj-gx lp.proj-gy lp.proj-threads-tg
                                  `((0 ,(%h-w tp.lm-wid)) (1 ,h-nrm) (2 ,h-frs) (3 ,h-log))
                                  `((4 ,(u32s->u8v-le (list kdrf))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd)))
                                    (7 ,(u32s->u8v-le (list tp.lm-softcap)))))
                        (vector-set! dnodes ci
                          (make-dag-node (list (make-dag-access h-nrm 'all) (make-dag-access h-frs 'all))
                                         (list (make-dag-access h-log 'all)) #f)))
                       (else
                        (%pack2d! tape ci e.p-frspec lp.proj-gx lp.proj-gy lp.proj-threads-tg
                                  `((0 ,(%h-w tp.lm-wid)) (1 ,h-nrm) (2 ,h-frs) (3 ,h-log))
                                  `((4 ,(u32s->u8v-le (list kdrf))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd)))
                                    (7 ,(u32s->u8v-le (list tp.lm-softcap)))))
                        (vector-set! dnodes ci
                          (make-dag-node (list (make-dag-access h-nrm 'all) (make-dag-access h-frs 'all))
                                         (list (make-dag-access h-log 'all)) #f))))
                     (set! ci (fx+ ci 1))
                     (let ((sc-u (if lp.softcap-in-topk? tp.lm-softcap 0)))
                       (if (eq? lp.topk-strategy 'topk-splitk)
                         (let ((h-sf (%h-dev e.splitk-f32-bid))
                               (h-su (%h-dev e.splitk-u32-bid)))
                           (%pack2d! tape ci e.p-topk-sk lp.red-gx lp.red-gy lp.red-threads-tg
                                     `((0 ,h-log) (1 ,h-sf) (2 ,h-su))
                                     `((3 ,(u32s->u8v-le (list kdrf))) (4 ,(u32s->u8v-le (list bd)))
                                       (5 ,(u32s->u8v-le (list lp.topk-splits))) (6 ,(u32s->u8v-le (list sc-u)))))
                           (vector-set! dnodes ci
                             (make-dag-node (list (make-dag-access h-log 'all))
                                            (list (make-dag-access h-sf 'all) (make-dag-access h-su 'all)) #f))
                           (set! ci (fx+ ci 1))
                           (%pack2d! tape ci e.p-topk-mg lp.mg-gx lp.mg-gy lp.mg-threads-tg
                                     `((0 ,h-sf) (1 ,h-su) (2 ,h-frs) (3 ,h-otoks) (4 ,h-ometa))
                                     `((5 ,(u32s->u8v-le (list kdrf))) (6 ,(u32s->u8v-le (list bd)))
                                       (7 ,(u32s->u8v-le (list lp.topk-splits)))))
                           (vector-set! dnodes ci
                             (make-dag-node (list (make-dag-access h-sf 'all) (make-dag-access h-su 'all)
                                                  (make-dag-access h-frs 'all))
                                            (list (make-dag-access h-otoks 'all) (make-dag-access h-ometa 'all)) #f))
                           (set! ci (fx+ ci 1)))
                         (begin
                           (%pack2d! tape ci e.p-topk lp.red-gx lp.red-gy lp.red-threads-tg
                                     `((0 ,h-log) (1 ,h-frs) (2 ,h-otoks) (3 ,h-ometa))
                                     `((4 ,(u32s->u8v-le (list kdrf))) (5 ,(u32s->u8v-le (list bd)))
                                       (6 ,(u32s->u8v-le (list sc-u)))))
                           (vector-set! dnodes ci
                             (make-dag-node (list (make-dag-access h-log 'all) (make-dag-access h-frs 'all))
                                            (list (make-dag-access h-otoks 'all) (make-dag-access h-ometa 'all)) #f))
                           (set! ci (fx+ ci 1)))))))))))
          (let ((cvec (list->vector (reverse ctx-offs))))
            (let-values (((cp out-ci rem-offs)
                          (if dag?
                            (let ((nv (make-vector ci #f)))
                              (do ((k 0 (fx+ k 1))) ((fx>= k ci))
                                (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
                              (let-values (((du dnd rpv _nb _ns _conc?)
                                            (dag-compile-adaptive-tape-with-patches! tape nv cvec)))
                                (values du dnd rpv)))
                            (let* ((nb (fx* ci +dev-disp-bytes+))
                                   (u0 (make-u8vector nb 0)))
                              (subu8vector-move! tape 0 nb u0 0)
                              (values u0 ci cvec)))))
              (when (hash-table? ht)
                (hash-put! ht ckey (vector cp out-ci rem-offs)))
              (values cp out-ci #f))))))))

;; 1-CB Fused Async Ground + Block-Diffusion Prefetch (`MultiSlicePatchDagAndActuatorCacheLaw.lean`):
;; Reuses BOTH cached concurrent Ground tape (~0.01 ms) AND cached concurrent Diffusion tape (~0.01 ms),
;; fusing them with one explicit `+gpu-disp-barrier+` record when `dag?` is active so the entire
;; 1-CB executes inside ONE `MTLDispatchTypeConcurrent` Metal encoder with zero CPU packing stall!
(def (%dflash-submit-fused-ground-and-prefetch!
       (e : dflash-block-engine) (n-acc : :fixnum) acc-nodes (next-anchor : :fixnum)) => :boolean
  ;; Drain BOTH prefetch AND any prior live `pending-ground-tk` before overwriting
  ;; (`DualChannelClosCoherenceAndDflashTicketLaw.lean`: zero leaked Metal tickets!).
  (%dflash-drain-pending-ground! e)
  (let ((kvp (:- (gpu-prog-pos e.prog) :fixnum)))
    (when (dflash-ground-rebase-needed? e.ctx-len n-acc e.block-size e.max-ctx)
      (set! e.ctx-len 0)
      (set! e.base-pos (fxmax 0 (fx- kvp n-acc)))
      (set! e.ctx-epoch (fx+ e.ctx-epoch 1))
      (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
    (when (fx= e.ctx-len 0)
      (set! e.base-pos (fxmax 0 (fx- kvp n-acc))))
    (let* ((old-ctx e.ctx-len)
           (new-ctx (fx+ old-ctx n-acc))
           (dag?    (wavefront-inram-concurrent-dag-enabled?)))
      (set! e.ctx-len new-ctx)
      (let-values (((diff-u8 diff-ci _dhit?) (%dflash-prepare-diffusion-tape! e next-anchor))
                   ((g-u8 g-ci _ghit?)       (%dflash-prepare-ground-tape! e acc-nodes 0 n-acc 0 old-ctx)))
        (let* ((tape   e.tape-u8)
               (cap-d  (fxquotient (u8vector-length tape) +dev-disp-bytes+))
               (tot-nd (if dag?
                         (dag-fuse-adaptive-tapes!
                           tape
                           g-u8 g-ci (dag-tape-concurrent? g-u8 g-ci)
                           diff-u8 diff-ci (dag-tape-concurrent? diff-u8 diff-ci))
                         (if (fx<= (fx+ g-ci diff-ci) cap-d)
                           (begin
                             (subu8vector-move! g-u8 0 (fx* g-ci +dev-disp-bytes+) tape 0)
                             (subu8vector-move! diff-u8 0 (fx* diff-ci +dev-disp-bytes+) tape (fx* g-ci +dev-disp-bytes+))
                             (fx+ g-ci diff-ci))
                           -1))))
          (set! e.tap-valid? #t)
          (set! e.tap-write-epoch (fx+ e.tap-write-epoch 1))
          (if (fx> tot-nd 0)
            (let ((tk (gpu-prog-submit-tape! e.prog tape tot-nd)))
              (if (fx< tk 0)
                #f
                (begin
                  (set! e.pending-ground-tk -1)
                  (set! e.prefetch-valid? #t)
                  (set! e.prefetch-anchor next-anchor)
                  (set! e.prefetch-epoch e.ctx-epoch)
                  (set! e.prefetch-tk tk)
                  (set! e.prefetch-bd e.block-size)
                  #t)))
            ;; Defensive fallback if custom checkpoint exceeds 256 records
            (let ((gtk (gpu-prog-submit-tape! e.prog g-u8 g-ci)))
              (if (fx< gtk 0)
                #f
                (let ((dtk (gpu-prog-submit-tape! e.prog diff-u8 diff-ci)))
                  (set! e.pending-ground-tk (if (fx>= dtk 0) -1 gtk))
                  (when (fx>= dtk 0)
                    (set! e.prefetch-valid? #t)
                    (set! e.prefetch-anchor next-anchor)
                    (set! e.prefetch-epoch e.ctx-epoch)
                    (set! e.prefetch-tk dtk)
                    (set! e.prefetch-bd e.block-size))
                  #t)))))))))

;; Non-blocking warm-prime diffusion submit for FIFO-pipelined multi-regime boot:
;; compiles/caches the `(bd, ctx-regime)` diffusion tape and commits its Metal CB
;; onto the serial command queue with ZERO CPU<->GPU wait and ZERO discarded readbacks.
(def (%dflash-submit-warm-prime-async! (e : dflash-block-engine) (anchor-tok : :fixnum)) => :fixnum
  (let-values (((sub-tape sub-ci _hit?) (%dflash-prepare-diffusion-tape! e anchor-tok)))
    (gpu-prog-submit-tape! e.prog sub-tape sub-ci)))

;; Async post-commit block-diffusion prefetch (`UnifiedDecodeParityAndGovernanceSafety.lean`):
;; queues next-wave block diffusion immediately behind async context grounding on Metal's serial
;; FIFO queue so host CPU stability/SSE/poll work overlaps with GPU diffusion.
(def (%dflash-launch-prefetch-async! (e : dflash-block-engine) (anchor-tok : :fixnum)) => :void
  (%dflash-drain-prefetch! e)
  (when (and e.has-weights? e.real-mtap? (fx>= anchor-tok 0)
             (fx= e.pending-stash 0) (fx= e.veto-cooldown-rem 0)
             (not (speculative-roi-gate-in-cooldown? e.roi-gate))
             (fx<= (fx+ e.ctx-len e.block-size) e.max-ctx))
    (let-values (((sub-tape sub-ci _hit?) (%dflash-prepare-diffusion-tape! e anchor-tok)))
      (let ((tk (gpu-prog-submit-tape! e.prog sub-tape sub-ci)))
        (when (fx>= tk 0)
          (set! e.prefetch-valid? #t)
          (set! e.prefetch-anchor anchor-tok)
          (set! e.prefetch-epoch e.ctx-epoch)
          (set! e.prefetch-tk tk)
          (set! e.prefetch-bd e.block-size)))))
  (void))

;; Shared single-CB parallel block-diffusion forward pass (`B_d in {4, 8, 16}` -> `<= 256 B` readback).
;; Reuses an in-flight post-commit prefetched diffusion ticket strictly when
;; `dflash-prefetch-reuse-admissible?` holds, otherwise drains stale prefetch and runs fresh.
(def (%dflash-run-block-diffusion! (e : dflash-block-engine) (anchor-tok : :fixnum)) => :flonum
  (let* ((t0 (%now-ms))
         (bd e.block-size)
         (reuse? (dflash-prefetch-reuse-admissible?
                   e.prefetch-valid? e.prefetch-anchor e.prefetch-epoch e.prefetch-tk
                   anchor-tok e.ctx-epoch e.pending-stash (fx> e.veto-cooldown-rem 0) #f
                   e.prefetch-bd bd)))
    (if reuse?
      (let ((tk e.prefetch-tk))
        (set! e.prefetch-tk -1)
        (set! e.prefetch-valid? #f)
        (set! e.prefetch-anchor -1)
        (set! e.prefetch-bd 0)
        (set! e.pending-ground-tk -1)
        (set! e.prefetch-hits (fx+ e.prefetch-hits 1))
        (gpu-prog-wait-ticket! e.prog tk)
        (gpu-prog-release-tickets! e.prog)
        (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks (fx* bd 2))
        (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta (fx* bd 4))
        (let* ((waited-ms (flmax 0.01 (fl- (%now-ms) t0)))
               (dt-ms     (dflash-marginal-obs-ms waited-ms e.clean-diff-ms-ewma #t)))
          (set! e.last-draft-ms dt-ms)
          (set! e.total-blocks (fx+ e.total-blocks 1))
          dt-ms))
      (begin
        (%dflash-drain-prefetch! e)
        (let-values (((sub-tape sub-ci hit?) (%dflash-prepare-diffusion-tape! e anchor-tok)))
          (let* ((had-pend? (fx>= e.pending-ground-tk 0))
                 (tk (gpu-prog-submit-tape! e.prog sub-tape sub-ci)))
            (if (fx< tk 0) -1.0
              (begin
                (gpu-prog-wait-ticket! e.prog tk)
                (gpu-prog-release-tickets! e.prog)
                (set! e.pending-ground-tk -1)
                (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks (fx* bd 2))
                (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta (fx* bd 4))
                (let* ((waited-ms (flmax 0.01 (fl- (%now-ms) t0)))
                       (prev-cl   e.clean-diff-ms-ewma)
                       (jitter?   (and (fl> prev-cl 0.01) (fl> waited-ms (fl* 2.5 prev-cl))))
                       (clean-ms  (dflash-clean-obs-next-ewma prev-cl waited-ms hit? had-pend? #f))
                       (_upd      (unless (fl= clean-ms prev-cl)
                                    (set! e.clean-diff-ms-ewma clean-ms)))
                       (dt-ms     (dflash-marginal-obs-ms waited-ms clean-ms (or had-pend? jitter? (not hit?)))))
                  (set! e.last-draft-ms dt-ms)
                  (set! e.total-blocks (fx+ e.total-blocks 1))
                  dt-ms)))))))))

;; Prefix-seeded Pass-2 diffusion for bimodal fork continuation (`mode == 1`, `override-bd = 8`)
;; and `8 -> 16` spine cascade extension (`mode == 2`, `override-bd = 16`, `prefix-len = 8`).
;; Reuses the exact same grounded target KV cache (`ctx-len`), never mutates Pass-1 host buffers,
;; `e.block-size`, or prefetch state, and returns `(values dt2-ms p2-toks p2-meta)`.
(def (%dflash-run-prefix-seeded-diffusion! (e : dflash-block-engine)
                                           (prefix-toks : :s32vector)
                                           (prefix-len : :fixnum)
                                           (override-bd : :fixnum := 0))
  (let* ((t0      (%now-ms))
         (orig-bd e.block-size)
         (bd      (if (fx> override-bd 0) override-bd orig-bd)))
    (if (or (fx<= prefix-len 1) (fx>= prefix-len bd) (fx> bd 16)
            (fx> (fx+ e.ctx-len bd) e.max-ctx))
      (values -1.0 #f #f)
      (dynamic-wind
        (lambda () (when (not (fx= bd orig-bd)) (set! e.block-size bd)))
        (lambda ()
          (let-values (((sub-tape sub-ci _hit?)
                        (%dflash-prepare-diffusion-tape! e (s32vector-ref prefix-toks 0) prefix-toks prefix-len)))
            (let ((tk (gpu-prog-submit-tape! e.prog sub-tape sub-ci)))
              (if (fx< tk 0)
                (values -1.0 #f #f)
                (let ((p2-toks (make-u32vector (fx* bd 2) 0))
                      (p2-meta (make-f32vector (fx* bd 4) 0.0)))
                  (gpu-prog-wait-ticket! e.prog tk)
                  (gpu-prog-release-tickets! e.prog)
                  (gpu-prog-read-u32! e.prog e.out-toks-bid 0 p2-toks (fx* bd 2))
                  (gpu-prog-read-f32! e.prog e.out-meta-bid 0 p2-meta (fx* bd 4))
                  (set! e.total-blocks (fx+ e.total-blocks 1))
                  (values (flmax 0.01 (fl- (%now-ms) t0)) p2-toks p2-meta))))))
        (lambda () (when (not (fx= bd orig-bd)) (set! e.block-size orig-bd)))))))

