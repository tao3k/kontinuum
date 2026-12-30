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
        "dflash-engine-state.ss")

(export
  %emit-dflash-lin!
  %dflash-pack-ground-chunk!
  %dflash-prepare-ground-tape!
  dflash-engine-ground-context-rows!
  dflash-engine-ground-context-span!
  dflash-engine-ground-context!
  %dflash-flush-stash!
  %dflash-prepare-diffusion-tape!
  %dflash-submit-fused-ground-and-prefetch!
  %dflash-launch-prefetch-async!
  %dflash-run-block-diffusion!)

;; Emit linear projection for `g` rows (`g in 1..64`) via S-Tile-Lang CLOS-MOP multi-dispatch
;; over `(MetalTileLowering. x WeightFormat x BatchRegime)` (`resolve-linear-dispatch-plan/cached`).
;; Supports optional disjoint byte offsets `y-off` and `sk-off` for concurrent multi-layer DAGs.
(def (%emit-dflash-lin! (e : dflash-block-engine) tape (ci : :fixnum) (w-bid : :fixnum) (x-bid : :fixnum) (y-bid : :fixnum)
                        (N : :fixnum) (K : :fixnum) (g : :fixnum) (add-y : :fixnum) (pk? : :boolean)
                        y-off: (y-off : :fixnum := 0) sk-off: (sk-off : :fixnum := 0)) => :fixnum
  (let* ((p-ql     (if (fx<= g 8) e.p-q4-lin-m8 e.p-q4-lin-m16))
         (p-sk     (if (fx<= g 8) e.p-q4-sk-m8 e.p-q4-sk-m16))
         (use-pk?  (and pk? (fx>= p-ql 0)))
         (sk-ok?   (and use-pk? (fx>= p-sk 0) (fx>= e.p-sk-red 0) (fx>= e.sk-partial-bid 0)))
         (wfmt     (if use-pk? Q4_0PackedWeightFormat. Q4_0RawWeightFormat.))
         (plan     (resolve-linear-dispatch-plan/cached
                     MetalTileLowering. wfmt (resolve-tile-batch-regime g)
                     N K g sk-ok? e.sk-partial-bytes)))
    (using (pl plan :- tile-linear-dispatch-plan)
      (case pl.strategy
        ((q4gpu-splitk)
         (let* ((wks? (if (fx<= g 8) e.wks-sk-m8? e.wks-sk-m16?))
                (sk-gx (if wks? (%cdiv N 32) pl.gx))
                (sk-tg (if wks? (if (fx<= g 8) 128 256) pl.threads-tg)))
           (%pack2d! tape ci p-sk sk-gx pl.gy sk-tg
                     `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev e.sk-partial-bid) ,sk-off))
                     `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K)))
                       (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le (list pl.split-k))))))
         (%pack2d! tape (fx+ ci 1) e.p-sk-red (%cdiv (fx* g N) 256) 1 256
                   `((0 ,(%h-dev e.sk-partial-bid) ,sk-off) (1 ,(%h-dev y-bid) ,y-off))
                   `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list g))) (4 ,(u32s->u8v-le (list pl.split-k)))
                     (5 ,(u32s->u8v-le (list (bitwise-and add-y 1)))) (6 ,(u32s->u8v-le '(0)))))
         (fx+ ci 2))
        ((q4gpu-2d)
         (%pack2d! tape ci p-ql pl.gx pl.gy pl.threads-tg
                   `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid) ,y-off))
                   `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list g)))
                     (6 ,(u32s->u8v-le (list add-y))) (7 ,(u32s->u8v-le '(0)))))
         (fx+ ci 1))
        (else
         (%pack2d! tape ci e.p-lin pl.gx pl.gy pl.threads-tg
                   `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid) ,y-off))
                   `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list g)))
                     (6 ,(u32s->u8v-le (list add-y)))))
         (fx+ ci 1))))))


;; Emit native BF16 striped projection (`DF-FC-BF16`) via vectorized 4-wide width-bucketed
;; `mg_qmm_bf16_v4_m{1,2,4,8}` (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean`),
;; with fail-closed fallback to S-Tile-Lang CLOS-MOP `mg_qmm_spec_bf16_m8`.
(def (%emit-dflash-bf16-lin! (e : dflash-block-engine) tape (ci0 : :fixnum)
                             (w-bid : :fixnum) (x-bid : :fixnum) (y-bid : :fixnum)
                             (N : :fixnum) (K : :fixnum) (g : :fixnum) (add-y : :fixnum)) => :fixnum
  (let* ((plan (resolve-linear-dispatch-plan/cached
                 MetalTileLowering. Bf16NativeWeightFormat. (resolve-tile-batch-regime g)
                 N K g #f 0))
         (v4-rdy? (and (fx>= e.p-bf16-v4-m1 0) (fx>= e.p-bf16-v4-m2 0) (fx>= e.p-bf16-v4-m4 0)))
         (max-ch  (dflash-bf16-ground-max-chunk v4-rdy? K))
         (hw (%h-dev w-bid)) (hx (%h-dev x-bid)) (hy (%h-dev y-bid))
         (uN (u32s->u8v-le (list N))) (uK (u32s->u8v-le (list K))) (uA (u32s->u8v-le (list add-y))))
    (using (pl plan :- tile-linear-dispatch-plan)
      (if (or (fx<= g 0) (fx<= N 0) (fx<= K 0))
        ci0
        (let lp ((r0 0) (ci ci0))
          (if (fx>= r0 g)
            ci
            (let* ((cm  (fxmin max-ch (fx- g r0)))
                   (xo  (* r0 K 4))
                   (yo  (* r0 N 4))
                   (bkt (dflash-bf16-ground-width-bucket cm))
                   (p-v4 (case bkt
                           ((1)  e.p-bf16-v4-m1)
                           ((2)  e.p-bf16-v4-m2)
                           ((4)  e.p-bf16-v4-m4)
                           (else e.p-bf16-v4-m8)))
                   (use-v4? (dflash-bf16-v4-admissible? (fx>= p-v4 0) K))
                   (pso (if use-v4? p-v4 e.p-bf16-m8))
                   (gx  (if use-v4?
                          (%cdiv N (dflash-bf16-ground-rows-per-tg bkt))
                          pl.gx)))
              (%pack2d! tape ci pso gx pl.gy pl.threads-tg
                        `((0 ,hw 0) (1 ,hx ,xo) (2 ,hy ,yo))
                        `((3 ,uN) (4 ,uK) (5 ,(u32s->u8v-le (list cm))) (6 ,uA)))
              (lp (fx+ r0 cm) (fx+ ci 1)))))))))

;; Cached Patchable Multi-Slice Concurrent Ground-Tape Builder (`MultiSlicePatchDagAndActuatorCacheLaw.lean`):
;; Eliminates ~4.5 ms/wave CPU tape repacking by caching compiled ground templates keyed by
;; `(g use-i? dag?)`, assigning each layer `l` its own disjoint `ctx-kv-tmp` (and `sk-partial`
;; when capacity fits) slice so all `n-layers` execute concurrently under `MTLDispatchTypeConcurrent`,
;; and patching only `row-start` (1 u32) + `dst-ctx-len` (`n-layers` u32s) in-place on hit (~0.01 ms!).
;; Returns `(values sub-tape sub-nd hit?)`.
(def (%dflash-prepare-ground-tape!
       (e : dflash-block-engine) acc-nodes (off : :fixnum) (g : :fixnum)
       (row-start : :fixnum) (dst-ctx-len : :fixnum))
  (let* ((H e.H) (MH (fx* e.fc-in-mult H)) (kvdim (fx* e.n-kv e.hd))
         (is-u32? (and (u32vector? acc-nodes) (fx>= (u32vector-length acc-nodes) (fx+ off g))))
         (is-s32? (and (not is-u32?) (s32vector? acc-nodes) (fx>= (s32vector-length acc-nodes) (fx+ off g))))
         (use-i?  (or is-u32? is-s32?))
         (dag?    (wavefront-inram-concurrent-dag-enabled?))
         (ht      e.ground-tape-cache)
         (ckey    (list g use-i? dag?))
         (hit     (and (hash-table? ht) (hash-get ht ckey)))
         (rs-val  (fx+ row-start off)))
    (when use-i?
      (%dflash-drain-pending-ground! e)
      (do ((r 0 (fx+ r 1))) ((fx>= r g))
        (let ((idx (if is-u32? (u32vector-ref acc-nodes (fx+ off r)) (s32vector-ref acc-nodes (fx+ off r)))))
          (u32vector-set! e.host-acc-idx r (fxmax 0 (fxmin (fx- e.tap-max-rows 1) idx)))))
      (gpu-prog-write-u32! e.prog e.acc-idx-bid 0 e.host-acc-idx g))
    (if hit
      (let* ((u      (:- (vector-ref hit 0) :u8vector))
             (nd     (:- (vector-ref hit 1) :fixnum))
             (rs-off (:- (vector-ref hit 2) :fixnum))
             (coffs  (:- (vector-ref hit 3) :vector))
             (ulen   (u8vector-length u))
             (nc     (vector-length coffs)))
        (when (dflash-tape-patch-safe? ulen rs-off)
          (u8-put-u32-le! u rs-off rs-val))
        (do ((i 0 (fx+ i 1))) ((fx>= i nc))
          (let ((coff (:- (vector-ref coffs i) :fixnum)))
            (when (dflash-tape-patch-safe? ulen coff)
              (u8-put-u32-le! u coff dst-ctx-len))))
        (values u nd #t))
      (let* ((cap-r   (fxmax 64 (fx+ 16 (fx* (fxmax 1 e.n-layers) 6))))
             (tape    (make-u8vector (fx* cap-r +dev-disp-bytes+) 0))
             (dnodes  (make-vector cap-r #f))
             (ci      0)
             (rs-off  180)
             (c-offs  '())
             (h-tap   (%h-dev e.tap-mh-f16-bid))
             (h-idx   (%h-dev e.acc-idx-bid))
             (h-3h    (%h-dev e.ctx-3h-bid))
             (h-ch    (%h-dev e.ctx-h-bid))
             (h-kvt   (%h-dev e.ctx-kv-tmp-bid))
             (h-sk    (if (fx>= e.sk-partial-bid 0) (%h-dev e.sk-partial-bid) -1)))
        ;; 0: p-gather (`row-start` is imm #1 -> byte offset `0 * 256 + 176 + 4 = 180`)
        (%pack2d! tape ci e.p-gather (%cdiv MH 256) g 256
                  `((0 ,h-tap) (1 ,h-idx) (2 ,h-3h))
                  `((3 ,(u32s->u8v-le (list MH))) (4 ,(u32s->u8v-le (list rs-val))) (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le (list (if use-i? 1 0))))))
        (vector-set! dnodes ci
          (make-dag-node (if use-i?
                           (list (make-dag-access h-tap 'all) (make-dag-access h-idx 'all))
                           (list (make-dag-access h-tap 'all)))
                         (list (make-dag-access h-3h 'all)) #f))
        (set! ci (fx+ ci 1))
        ;; 1..fc-end: w-fc (`ctx-3h -> ctx-h`)
        (let* ((fc0 ci)
               (fc1 (if (and e.fc-bf16? (fx>= e.p-bf16-m8 0))
                      (%emit-dflash-bf16-lin! e tape fc0 e.w-fc-bid e.ctx-3h-bid e.ctx-h-bid H MH g 0)
                      (%emit-dflash-lin! e tape fc0 e.w-fc-bid e.ctx-3h-bid e.ctx-h-bid H MH g 0 e.fc-packed-q4gpu?))))
          (do ((k fc0 (fx+ k 1))) ((fx>= k fc1))
            (vector-set! dnodes k
              (make-dag-node (if (and (not e.fc-bf16?) (fx>= h-sk 0))
                               (list (make-dag-access h-3h 'all) (make-dag-access h-sk 'all))
                               (list (make-dag-access h-3h 'all)))
                             (if (and (not e.fc-bf16?) (fx>= h-sk 0))
                               (list (make-dag-access h-ch 'all) (make-dag-access h-sk 'all))
                               (list (make-dag-access h-ch 'all)))
                             #f)))
          (set! ci fc1))
        ;; norm (`ctx-h -> ctx-h`)
        (%pack2d! tape ci e.p-norm g 1 256
                  `((0 ,h-ch) (1 ,h-ch) (2 ,(%h-dev e.wn-hid-bid)) (3 ,h-ch))
                  `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list g))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
        (vector-set! dnodes ci
          (make-dag-node (list (make-dag-access h-ch 'all))
                         (list (make-dag-access h-ch 'all)) #f))
        (set! ci (fx+ ci 1))
        ;; Per-layer disjoint KV grounding (`0 .. n-layers - 1` execute in parallel under DAG!)
        (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
          (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
            (let* ((kv-off (dflash-ground-layer-kv-offset l +dflash-ground-chunk-rows+ kvdim))
                   (sk-off (if (fx>= h-sk 0)
                             (dflash-ground-layer-sk-slice-offset l e.n-layers g (fx* 2 kvdim) 4 e.sk-partial-bytes)
                             -1))
                   (sk-reg (if (fx>= sk-off 0) l 'all))
                   (eff-sk (if (fx>= sk-off 0) sk-off 0))
                   (l0     ci)
                   (l1     (%emit-dflash-lin! e tape l0 lb.w-kv e.ctx-h-bid e.ctx-kv-tmp-bid (fx* 2 kvdim) H g 0 e.packed-q4gpu?
                                              y-off: kv-off sk-off: eff-sk)))
              (if (fx= (fx- l1 l0) 2)
                ;; split-K proj (`ctx-h -> sk[l]`) then reduce (`sk[l] -> kvt[l]`)
                (begin
                  (vector-set! dnodes l0
                    (make-dag-node (list (make-dag-access h-ch 'all))
                                   (list (make-dag-access h-sk sk-reg)) #f))
                  (vector-set! dnodes (fx+ l0 1)
                    (make-dag-node (list (make-dag-access h-sk sk-reg))
                                   (list (make-dag-access h-kvt l)) #f)))
                ;; single dispatch (`ctx-h -> kvt[l]`)
                (vector-set! dnodes l0
                  (make-dag-node (list (make-dag-access h-ch 'all))
                                 (list (make-dag-access h-kvt l)) #f)))
              (set! ci l1)
              (when (and (fx>= lb.wn-k 0) (fx>= e.p-qknorm 0))
                (%pack2d! tape ci e.p-qknorm e.n-kv g 256 `((0 ,h-kvt ,kv-off) (1 ,(%h-dev lb.wn-k)))
                          `((2 ,(u32s->u8v-le (list e.n-kv))) (3 ,(u32s->u8v-le (list e.hd))) (4 ,(u32s->u8v-le (list (fx* 2 kvdim))))
                            (5 ,(u32s->u8v-le '(0))) (6 ,(u32s->u8v-le (list g))) (7 ,(f32->u8v-le e.eps))))
                (vector-set! dnodes ci
                  (make-dag-node (list (make-dag-access h-kvt l))
                                 (list (make-dag-access h-kvt l)) #f))
                (set! ci (fx+ ci 1)))
              ;; p-ckv-f16 (`dst-ctx-len` is imm #2 -> byte offset `ci * 256 + 176 + 8 = ci * 256 + 184`)
              (set! c-offs (cons (fx+ (fx* ci +dev-disp-bytes+) 184) c-offs))
              (%pack2d! tape ci e.p-ckv-f16 e.n-kv g 256
                        `((0 ,h-kvt ,kv-off) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)))
                        `((3 ,(u32s->u8v-le (list kvdim))) (4 ,(u32s->u8v-le (list e.hd))) (5 ,(u32s->u8v-le (list dst-ctx-len)))
                          (6 ,(u32s->u8v-le (list g))) (7 ,(u32s->u8v-le (list e.max-ctx))) (8 ,(f32->u8v-le e.rope-theta))))
              (vector-set! dnodes ci
                (make-dag-node (list (make-dag-access h-kvt l))
                               (list (make-dag-access (%h-dev lb.ctx-k) 'all)
                                     (make-dag-access (%h-dev lb.ctx-v) 'all)) #f))
              (set! ci (fx+ ci 1)))))
        (let* ((pvec (list->vector (cons rs-off (reverse c-offs)))))
          (let-values (((out-u out-nd rem-pv)
                        (if dag?
                          (let ((nv (make-vector ci #f)))
                            (do ((k 0 (fx+ k 1))) ((fx>= k ci))
                              (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
                            (let-values (((du dnd rpv _nb _ns _conc?)
                                          (dag-compile-adaptive-tape-with-patches! tape nv pvec)))
                              (values du dnd rpv)))
                          (let* ((nb (fx* ci +dev-disp-bytes+))
                                 (cp (make-u8vector nb 0)))
                            (subu8vector-move! tape 0 nb cp 0)
                            (values cp ci pvec)))))
            (let* ((rem-rs (:- (vector-ref rem-pv 0) :fixnum))
                   (nc     (fx- (vector-length rem-pv) 1))
                   (rem-cs (make-vector nc 0)))
              (do ((k 0 (fx+ k 1))) ((fx>= k nc))
                (vector-set! rem-cs k (:- (vector-ref rem-pv (fx+ k 1)) :fixnum)))
              (when (hash-table? ht)
                (hash-put! ht ckey (vector out-u out-nd rem-rs rem-cs)))
              (values out-u out-nd #f))))))))

;; Compatibility wrapper packing cached ground tape into caller's `tape` at record `ci0`.
(def (%dflash-pack-ground-chunk!
       (e : dflash-block-engine) (tape : :u8vector) (ci0 : :fixnum)
       acc-nodes (off : :fixnum) (g : :fixnum) (row-start : :fixnum) (dst-ctx-len : :fixnum)) => :fixnum
  (let-values (((gu gnd _hit?) (%dflash-prepare-ground-tape! e acc-nodes off g row-start dst-ctx-len)))
    (subu8vector-move! gu 0 (fx* gnd +dev-disp-bytes+) tape (fx* ci0 +dev-disp-bytes+))
    (fx+ ci0 gnd)))

;; Ground `n-rows` target hidden states into per-layer FP16 `ctx_k/v` (real-ckpt) or shared FP32 `ctx_k/v` (legacy), with RoPE rebase.
;; When `wait? = #f` and the entire ground fits in a single chunk (`tot <= +dflash-ground-chunk-rows+`),
;; submits asynchronously onto the serial FIFO Metal command queue without stalling the host
;; (caller immediately follows with a waited barrier CB on the exact same queue!).
(def (dflash-engine-ground-context-rows! (eng : dflash-block-engine) (acc-nodes #f) (n-rows : :fixnum := 1) (row-start : :fixnum := 0) wait?: (wait? : :boolean := #t)) => :boolean
  (using (e eng :- dflash-block-engine)
    (if (not e.real-mtap?) (dflash-engine-ground-context-span! eng row-start n-rows)
      (let* ((buf-lim (if acc-nodes e.tap-max-rows +dflash-tap-buf-rows+))
             (want0 (fxmin (fxmax 0 n-rows) (fx- buf-lim (if acc-nodes 0 (fxmax 0 row-start)))))
             (kvp (:- (gpu-prog-pos e.prog) :fixnum)))
        (when (and e.has-weights? (fx> want0 0) (dflash-ground-rebase-needed? e.ctx-len want0 e.block-size e.max-ctx))
          (set! e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp want0)))
          (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
        (let* ((avail (fx- (fx- e.max-ctx e.block-size) e.ctx-len)) (tot (fxmin want0 (fxmax 0 avail))))
          (if (or (not e.has-weights?) (fx<= tot 0)) #f
            (let ((tape e.tape-u8))
              (when (fx= e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp tot))))
              (let lp ((off 0))
                (if (fx>= off tot)
                  (begin
                    (unless acc-nodes
                      (set! e.pending-prefill-rows 0)
                      (set! e.pending-prefill-end-pos -1))
                    (set! e.tap-valid? #t)
                    (set! e.tap-write-epoch (fx+ e.tap-write-epoch 1))
                    #t)
                  (let* ((g   (fxmin +dflash-ground-chunk-rows+ (fx- tot off)))
                         (tg0 (if (and wait? (fx<= g 8)) (%now-ms) 0.0)))
                    (let-values (((g-u8 g-nd _ghit?)
                                  (%dflash-prepare-ground-tape! e acc-nodes off g row-start e.ctx-len)))
                      (let ((tk (gpu-prog-submit-tape! e.prog g-u8 g-nd)))
                        (if (fx< tk 0) #f
                          (begin
                            (if (or wait? (fx< (fx+ off g) tot))
                              (begin
                                (gpu-prog-wait-ticket! e.prog tk)
                                (gpu-prog-release-tickets! e.prog)
                                (set! e.pending-ground-tk -1)
                                (when (and wait? (fx<= g 8) (fl> tg0 0.0))
                                  (let* ((gms (flmax 0.2 (flmin 4.0 (fl- (%now-ms) tg0))))
                                         (cur e.clean-ground-ms-ewma))
                                    (set! e.clean-ground-ms-ewma
                                      (if (fl<= cur 0.01) gms (fl+ (fl* 0.75 cur) (fl* 0.25 gms)))))))
                              (set! e.pending-ground-tk tk))
                            (set! e.ctx-len (fx+ e.ctx-len g))
                            (lp (fx+ off g))))))))))))))))

;; Legacy 3-tap span grounding with RoPE-coherent sliding epoch rebase.
(def (dflash-engine-ground-context-span! (eng : dflash-block-engine) (row-start : :fixnum := 0) (n-rows : :fixnum := 1)) => :boolean
  (using (e eng :- dflash-block-engine)
    (if e.real-mtap? (dflash-engine-ground-context-rows! eng #f n-rows row-start)
      (let* ((want0 (fxmin (fxmax 0 n-rows) (fx- +dflash-tap-max-rows+ (fxmax 0 row-start)))) (kvp (:- (gpu-prog-pos e.prog) :fixnum)))
        (when (and e.has-weights? (fx> want0 0) (dflash-ground-rebase-needed? e.ctx-len want0 e.block-size e.max-ctx))
          (set! e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp want0)))
          (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
        (let ((g (fxmin want0 (fxmax 0 (fx- (fx- e.max-ctx e.block-size) e.ctx-len)))))
          (and e.has-weights? (fx> g 0)
               (dflash-legacy-3tap-ground-slice!
                 e.prog e.tape-u8 e.H e.fc-in-mult e.n-kv e.hd e.ctx-len e.max-ctx row-start g e.eps e.rope-theta
                 e.p-ctx-concat e.p-concat e.p-lin e.p-norm e.p-qknorm e.p-ctx-kv
                 e.tap-lo-bid e.tap-mid-bid e.tap-hi-bid e.ctx-3h-bid e.w-fc-bid e.ctx-h-bid e.wn-hid-bid
                 e.w-ctx-kv-bid e.ctx-kv-tmp-bid e.wn-ctx-k-bid e.ctx-k-bid e.ctx-v-bid)
               (begin (when (fx= e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp g))))
                      (set! e.ctx-len (fx+ e.ctx-len g)) (set! e.tap-valid? #t) (set! e.tap-write-epoch (fx+ e.tap-write-epoch 1)) #t)))))))

(def (dflash-engine-ground-context! (eng : dflash-block-engine) (row-idx : :fixnum := 0)) => :boolean
  (dflash-engine-ground-context-span! eng row-idx 1))

(def (%dflash-flush-stash! (e : dflash-block-engine) async?: (async? : :boolean := #f)) => :void
  (when (and e.real-mtap? (fx> e.pending-stash 0))
    (let ((n e.pending-stash))
      (set! e.pending-stash 0)
      (dflash-engine-ground-context-rows! e #f n +dflash-stash-base+ wait?: (not async?))))
  (void))


;; Shared cached diffusion tape builder/patcher (`dflash_cached_tape_patch_exact_sound`):
;; writes `anchor-tok` into `tok1-bid` and returns `(values sub-tape sub-ci hit?)`.
(def (%dflash-prepare-diffusion-tape! (e : dflash-block-engine) (anchor-tok : :fixnum))
  (using (tp e.taps :- eagle-hidden-taps)
    (let* ((bd e.block-size) (H e.H) (qdim (fx* e.n-q e.hd)) (kvdim (fx* e.n-kv e.hd))
           (qkv-d (fx+ qdim (fx* 2 kvdim))) (use-q4? e.packed-q4gpu?)
           (has-sk? (and (fx>= e.p-bidir-sw-amx-sk 0) (fx>= e.p-bidir-sw-sk-red 0)
                         (fx>= e.split-o-bid 0) (fx>= e.split-ml-bid 0)
                         (fx= e.hd 128) (fx> e.n-kv 0) (fx= (fxmodulo e.n-q e.n-kv) 0) (fx<= bd 16)))
           (reg    (dflash-attn-regime-bucket e.real-mtap? has-sk? e.ctx-len))
           (dag?   (wavefront-inram-concurrent-dag-enabled?))
           (ckey   (list bd reg use-q4? e.use-full-vocab? e.fr-q4gpu-bid e.K-fr-draft dag?))
           (ht     e.diff-tape-cache)
           (hit    (and (hash-table? ht) (hash-get ht ckey))))
      (u32vector-set! e.host-tok1 0 (fxmax 0 (fxmin (fx- tp.vocab-size 1) anchor-tok)))
      (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 1)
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
          (set! ci (fx+ ci 1))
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
                 (kdrf    e.K-fr-draft)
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
                        (%pack2d! tape ci p-ql lp.proj-gx lp.proj-gy lp.proj-threads-tg
                                  `((0 ,(%h-dev e.fr-q4gpu-bid)) (1 ,h-nrm) (2 ,h-log))
                                  `((3 ,(u32s->u8v-le (list kdrf))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                                    (6 ,(u32s->u8v-le '(0))) (7 ,(u32s->u8v-le '(0)))))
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
  (%dflash-drain-prefetch! e)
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

