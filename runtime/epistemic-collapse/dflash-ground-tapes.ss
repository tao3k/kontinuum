;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DFlash Linear Dispatch Emitters & Cached Multi-Slice Context Grounding Tapes
;;; (`runtime/epistemic-collapse/dflash-ground-tapes.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-compile-adaptive-tape-with-patches!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface
                 MetalTileLowering. Q4_0PackedWeightFormat. Q4_0RawWeightFormat. Bf16NativeWeightFormat.
                 resolve-tile-batch-regime
                 resolve-linear-dispatch-plan/cached
                 tile-linear-dispatch-plan
                 tile-linear-dispatch-plan-strategy tile-linear-dispatch-plan-split-k
                 tile-linear-dispatch-plan-gx tile-linear-dispatch-plan-gy
                 tile-linear-dispatch-plan-threads-tg)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "dflash-real-ckpt-loader.ss"
        (only-in "dflash-config-and-taps.ss" dflash-ground-rebase-needed?)
        "dflash-governance-policy.ss"
        "dflash-engine-state.ss")

(export
  %emit-dflash-lin!
  %emit-dflash-bf16-lin!
  %dflash-pack-ground-chunk!
  %dflash-prepare-ground-tape!
  dflash-engine-ground-context-rows!
  dflash-engine-ground-context-span!
  dflash-engine-ground-context!
  %dflash-flush-stash!)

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
                (sk-tg (if wks? 128 pl.threads-tg)))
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
         (let* ((wf    (dflash-engine-wks-lin-flags e))
                (wks?  (if (fx<= g 8) (car wf) (cdr wf)))
                (lgx   (if wks? (%cdiv N 32) pl.gx))
                (ltg   (if wks? 128 pl.threads-tg)))
           (%pack2d! tape ci p-ql lgx pl.gy ltg
                     `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid) ,y-off))
                     `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list g)))
                       (6 ,(u32s->u8v-le (list add-y))) (7 ,(u32s->u8v-le '(0))))))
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

;; Wrapper packing cached ground tape into caller's `tape` at record `ci0`.
(def (%dflash-pack-ground-chunk!
       (e : dflash-block-engine) (tape : :u8vector) (ci0 : :fixnum)
       acc-nodes (off : :fixnum) (g : :fixnum) (row-start : :fixnum) (dst-ctx-len : :fixnum)) => :fixnum
  (let-values (((gu gnd _hit?) (%dflash-prepare-ground-tape! e acc-nodes off g row-start dst-ctx-len)))
    (subu8vector-move! gu 0 (fx* gnd +dev-disp-bytes+) tape (fx* ci0 +dev-disp-bytes+))
    (fx+ ci0 gnd)))

;; Ground `n-rows` target hidden states into per-layer FP16 `ctx_k/v` (real-ckpt) or shared FP32 `ctx_k/v` (legacy), with RoPE rebase.
;; Pipelines all multi-chunk CBs back-to-back onto Metal's serial FIFO command queue
;; (`0` inter-chunk CPU-GPU wait stalls!), waiting ONLY on the final chunk ticket when
;; `wait? = #t` (or recording it in `e.pending-ground-tk` when `wait? = #f`).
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
            (begin
              (when (fx= e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp tot))))
              (let ((tg0 (if (and wait? (fx<= tot 8)) (%now-ms) 0.0)))
                (let lp ((off 0) (last-tk -1) (in-flight 0))
                  (if (fx>= off tot)
                    (begin
                      (when (fx>= last-tk 0)
                        (if wait?
                          (begin
                            (gpu-prog-wait-ticket! e.prog last-tk)
                            (gpu-prog-release-tickets! e.prog)
                            (set! e.pending-ground-tk -1)
                            (when (fl> tg0 0.0)
                              (let* ((gms (flmax 0.2 (flmin 4.0 (fl- (%now-ms) tg0))))
                                     (cur e.clean-ground-ms-ewma))
                                (set! e.clean-ground-ms-ewma
                                  (if (fl<= cur 0.01) gms (fl+ (fl* 0.75 cur) (fl* 0.25 gms)))))))
                          (begin
                            (when (fx>= e.pending-ground-tk 0)
                              (gpu-prog-wait-ticket! e.prog e.pending-ground-tk))
                            (set! e.pending-ground-tk last-tk))))
                      (unless acc-nodes
                        (set! e.pending-prefill-rows 0)
                        (set! e.pending-prefill-end-pos -1))
                      (set! e.tap-valid? #t)
                      (set! e.tap-write-epoch (fx+ e.tap-write-epoch 1))
                      #t)
                    (let ((g (fxmin +dflash-ground-chunk-rows+ (fx- tot off))))
                      (let-values (((g-u8 g-nd _ghit?)
                                    (%dflash-prepare-ground-tape! e acc-nodes off g row-start e.ctx-len)))
                        (let ((tk (gpu-prog-submit-tape! e.prog g-u8 g-nd)))
                          (if (fx< tk 0)
                            (begin
                              (when (fx>= last-tk 0)
                                (gpu-prog-wait-ticket! e.prog last-tk))
                              (when (fx>= e.pending-ground-tk 0)
                                (gpu-prog-wait-ticket! e.prog e.pending-ground-tk))
                              (when (or (fx>= last-tk 0) (fx>= e.pending-ground-tk 0))
                                (gpu-prog-release-tickets! e.prog))
                              (set! e.pending-ground-tk -1)
                              #f)
                            (let ((nf (fx+ in-flight 1)))
                              (set! e.ctx-len (fx+ e.ctx-len g))
                              (if (and (fx>= nf 16) (fx< (fx+ off g) tot))
                                (begin
                                  ;; Bounded in-flight ticket window: reap every 16 chunks without losing overlap.
                                  (gpu-prog-wait-ticket! e.prog tk)
                                  (gpu-prog-release-tickets! e.prog)
                                  (lp (fx+ off g) -1 0))
                                (lp (fx+ off g) tk nf)))))))))))))))))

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
