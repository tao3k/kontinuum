;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Endogenous Single-CB Tail-Fused `1-Layer EAGLE-3 + Zero-Copy 72 KiB 18K FR-Spec`
;;; Hidden-State Tree Draft Engine (`runtime/decode/eagle-tree-draft-engine.ss`,
;;; ADR-0246 Campaign 3, `REQ-SEB-6..8`).
;;;
;;; Strictly ZERO C/FFI, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :std/misc/ports read-file-u8vector)
        (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "eagle-keg3-codec.ss"
        "eagle-bottleneck-runtime.ss"
        "eagle-safetensors-loader.ss"
        "features/jacobi-lookahead/types.ss")

(export (import: "eagle-keg3-codec.ss") (import: "eagle-safetensors-loader.ss")
        (struct-out eagle-frspec-step-result) (struct-out eagle-tree-draft-engine)
        eagle-engine-create eagle-engine-install-tap-hook! eagle-engine-clear-tap-hook!
        eagle-engine-set-win-slot! eagle-engine-invalidate-taps! eagle-engine-reset-draft-kv!
        eagle-engine-commit-prefill! eagle-engine-commit-wave! eagle-engine-load-keg3!
        eagle-engine-set-frspec-freq-table! eagle-engine-update-frspec-context!
        eagle-engine-fuse-hidden! eagle-engine-frspec-score! eagle-engine-keg3-step!
        eagle-engine-propose-tree! eagle-engine-capture-trace-step!
        eagle-engine-read-tap-rows! eagle-engine-read-embed!
        eagle-engine-stats eagle-make-sub-ms-slot Eagle3FrSpecTreeEngine.)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso0 prog fn) (gpu-prog-resolve-pso! prog 0 fn -1 0 0 0 0))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) => :flonum (fl* (time->seconds (current-time)) 1000.0))

;; ---------------------------------------------------------------------------
;; 1. Endogenous `Eagle3FrSpecTreeEngine.` Runtime Structure
;; ---------------------------------------------------------------------------

(defstruct eagle-frspec-step-result
  ((top-toks : :u32vector) (top-probs : :f32vector)
   (h-bits : :flonum) (margin : :flonum) (step-ms : :flonum))
  transparent: #t final: #t)

(defstruct eagle-tree-draft-engine
  (prog (taps : eagle-hidden-taps) (governor : entropy-tree-governor) (topology-policy : :t)
   (has-weights? : :boolean) (weight-bytes : :fixnum) (workspace-bytes : :fixnum)
   ;; Cold-arena GPU buffers (`storage-kind = 0`)
   (frspec-ids-bid : :fixnum) (frspec-k : :fixnum) (frspec-freq-tbl : :t)
   (logits-bid : :fixnum) (out-toks-bid : :fixnum) (out-meta-bid : :fixnum) (cur-tok-bid : :fixnum)
   (fused-3h-bid : :fixnum) (mixed-h-bid : :fixnum) (gates4-bid : :fixnum)
   ;; In-CB 3-depth residual tap snapshots (`16 x H x 4 B` each = `480 KiB`)
   (tap-lo-snap-bid : :fixnum) (tap-mid-snap-bid : :fixnum) (tap-hi-snap-bid : :fixnum)
   (tap-hook-active? : :boolean) (tap-valid? : :boolean) (tap-hook-rev : :fixnum) (win-slot : :fixnum)
   ;; Optional `KEG3` 1-Layer GQA Self-Attention + SwiGLU buffers (`-1` until loaded)
   (keg3-id : :fixnum) (keg3-qtype : :fixnum) (keg3-eps-u32 : :fixnum)
   (keg3-n-q : :fixnum) (keg3-n-kv : :fixnum) (keg3-hd : :fixnum) (keg3-rope-u32 : :fixnum) (keg3-flags : :fixnum)
   (w-fc-bid : :fixnum) (w-in-bid : :fixnum) (w-norm-attn-bid : :fixnum)
   (w-qkv-bid : :fixnum) (w-o-bid : :fixnum) (w-norm-ffn-bid : :fixnum)
   (w-gate-bid : :fixnum) (w-up-bid : :fixnum) (w-down-bid : :fixnum) (w-out-norm-bid : :fixnum)
   (state-pool-bid : :fixnum) (tmp-emb-bid : :fixnum) (tmp-2h-bid : :fixnum) (tmp-h1-bid : :fixnum)
   (tmp-hn1-bid : :fixnum) (tmp-qkv-bid : :fixnum) (tmp-attn-bid : :fixnum) (tmp-ffn-bid : :fixnum)
   (tmp-lmin-bid : :fixnum) (draft-kv-k-bid : :fixnum) (draft-kv-v-bid : :fixnum)
   (draft-kv-len : :fixnum) (d0-kv-written? : :boolean)
   (lowrank-bufs : :t)
   ;; Pre-resolved PSOs (lib 1 = eagle micro-kernels, lib 0 = base embed/gemv/glu)
   (p-tap-copy : :fixnum) (p-concat : :fixnum) (p-cat2 : :fixnum) (p-res-norm : :fixnum)
   (p-norm-store : :fixnum) (p-rmsnorm : :fixnum) (p-kv-write : :fixnum) (p-gqa-attn : :fixnum)
   (p-mix : :fixnum) (p-frspec : :fixnum) (p-select-tok : :fixnum) (p-topk-ent : :fixnum)
   (p-embed : :fixnum) (p-embed-b : :fixnum)
   (p-gemv-q4 : :fixnum) (p-gemv-q8 : :fixnum) (p-glu-q4 : :fixnum) (p-glu-q8 : :fixnum)
   ;; Reusable host readback buffers (`320 B` total) & 1-CB rollout dispatch tapes
   (rb-toks-u32 : :u32vector) (rb-meta-f32 : :f32vector) (tape-2d : :u8vector) (tape-rollout : :u8vector)
   ;; Live Maxwell's Demon observer & draft telemetry
   (frspec-calls : :fixnum) (keg3-steps : :fixnum) (tree-proposals : :fixnum) (throttled-steps : :fixnum)
   (ewma-draft-ms : :flonum) (last-roll-ms : :flonum) (last-h-bits : :flonum) (last-margin : :flonum))
  transparent: #t final: #t)

(def +eagle-frspec-default-k+ 4096)

(def (eagle-engine-create prog
                          governor:        (gov #f)
                          topology-policy: (topo-pol #f)
                          ctx-toks:        (ctx-toks '())
                          freq-table:      (freq-table #f)
                          max-frspec-k:    (max-k : :fixnum := +eagle-frspec-default-k+)
                          weight-bytes:    (weight-bytes : :fixnum := 0))
  (let* ((taps (discover-eagle-hidden-taps prog))
         (g    (or gov (create-entropy-tree-governor)))
         (tpol (or topo-pol EagleEntropyTopologyPolicy.)))
    (if (not (eagle-hidden-taps-supported? taps))
      #f
      (let* ((H     (eagle-hidden-taps-hidden-dim taps))
             (V     (eagle-hidden-taps-vocab-size taps))
             (p-fr  (%pso1 prog (eagle-frspec-pso-name (eagle-hidden-taps-lm-dtype taps))))
             (p-sel (%pso1 prog "mg_eagle_select_tok_b1"))
             (p-red (%pso1 prog "mg_eagle_frspec_topk_entropy_b1"))
             (p-tap (%pso1 prog "mg_eagle_tap_copy_b"))
             (p-cat (%pso1 prog "mg_eagle_concat_norm_b1"))
             (p-c2  (%pso1 prog "mg_eagle_concat2_norm_b1"))
             (p-rn  (%pso1 prog "mg_eagle_res_rmsnorm_b1"))
             (p-ns  (%pso1 prog "mg_eagle_norm_store_b1"))
             (p-rms (%pso1 prog "mg_eagle_rmsnorm_b1"))
             (p-kvw (%pso1 prog "mg_eagle_draft_kv_write_b1"))
             (p-att (%pso1 prog "mg_eagle_draft_gqa_attn_b1"))
             (p-mix (%pso1 prog "mg_eagle_fuse_mix_b1"))
             (tap-sz (fx* (fx* +eagle-max-tap-rows+ H) 4))
             (ws-bytes (+ (* max-k 8) 336 (* H 32) (* tap-sz 3))))
        (if (or (fx< p-fr 0) (fx< p-red 0)
                (not (eagle-budget-admissible? weight-bytes ws-bytes)))
          #f
          (let-values (((ids-u32 k-fr) (eagle-build-frspec-ids-u32 V ctx-toks max-k freq-table)))
            (let* ((mk     (lambda (nb) (gpu-prog-alloc-raw-buf! prog nb 0)))
                   (b-ids  (mk (fx* (fxmax 1 max-k) 4))) (b-log  (mk (fx* (fxmax 1 max-k) 4)))
                   (b-tok  (mk (fx* +eagle-max-rollout-steps+ 16)))
                   (b-meta (mk (fx* +eagle-max-rollout-steps+ 24)))
                   (b-cur  (mk 16))
                   (b-3h   (mk (fx* (fx* H 3) 4)))       (b-mh   (mk (fx* H 4)))
                   (b-g4   (mk (fx* (fx* H 4) 4)))
                   (b-tlo  (mk tap-sz)) (b-tmid (mk tap-sz)) (b-thi (mk tap-sz)))
              (when (fx>= b-ids 0) (gpu-prog-write-u32! prog b-ids 0 ids-u32 k-fr))
              (when (fx>= b-g4 0)
                (let ((gv (make-f32vector (fx* H 4) 0.0)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i H))
                    (f32vector-set! gv i 0.15) (f32vector-set! gv (fx+ H i) 0.25)
                    (f32vector-set! gv (fx+ (fx* 2 H) i) 0.60) (f32vector-set! gv (fx+ (fx* 3 H) i) 0.0))
                  (gpu-prog-write-f32! prog b-g4 0 gv (fx* H 4))))
              (make-eagle-tree-draft-engine
                prog taps g tpol (fx> weight-bytes 0) weight-bytes ws-bytes
                b-ids k-fr freq-table b-log b-tok b-meta b-cur b-3h b-mh b-g4
                b-tlo b-tmid b-thi #f #f 0 0
                0 0 #x358637BD 0 0 0 #x49742400 0
                -1 -1 -1 -1 -1 -1 -1 -1 -1 -1
                -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 0 #f #f
                p-tap p-cat p-c2 p-rn p-ns p-rms p-kvw p-att p-mix p-fr p-sel p-red
                (%pso0 prog "mg_embed_gather") (%pso1 prog "mg_embed_gather_b")
                (%pso0 prog "mg_gemv_q4_0") (%pso0 prog "mg_gemv_q8_0")
                (%pso0 prog "mg_glu_q4_0")  (%pso0 prog "mg_glu_q8_0")
                (make-u32vector (fx* +eagle-max-rollout-steps+ 4) 0)
                (make-f32vector (fx* +eagle-max-rollout-steps+ 6) 0.0)
                (make-u8vector (fx* 2 +dev-disp-bytes+) 0)
                (make-u8vector (fx* (fx+ (fx* +eagle-max-rollout-steps+ 20) 8) +dev-disp-bytes+) 0)
                0 0 0 0 0.35 0.0 2.5 0.0))))))))

;; Install zero-CB in-compute-encoder 3-depth residual tap capture onto `tenc`.
(def (eagle-engine-install-tap-hook! (eng : eagle-tree-draft-engine) tenc) => :boolean
  (using (e eng :- eagle-tree-draft-engine)
    (if (or (fx< e.p-tap-copy 0) (fx< e.tap-lo-snap-bid 0))
      #f
      (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
             (lo-op  (eagle-hidden-taps-tap-lo-op taps))
             (mid-op (eagle-hidden-taps-tap-mid-op taps))
             (hi-op  (eagle-hidden-taps-tap-hi-op taps))
             (lo-b   (eagle-hidden-taps-tap-lo-bid taps))
             (mid-b  (eagle-hidden-taps-tap-mid-bid taps))
             (hi-b   (eagle-hidden-taps-tap-hi-bid taps))
             (lo-s e.tap-lo-snap-bid) (mid-s e.tap-mid-snap-bid) (hi-s e.tap-hi-snap-bid)
             (ptap e.p-tap-copy) (rev (fx+ e.tap-hook-rev 1)))
        (set! e.tap-hook-rev rev)
        (set! e.tap-hook-active? #t)
        (graph-tape-set-post-op-hook!
          tenc (list 'eagle-tap3 lo-op mid-op hi-op rev)
          (lambda (i _op B emit-tg! mark-nd!)
            (when (or (fx= i lo-op) (fx= i mid-op) (fx= i hi-op))
              (mark-nd!)
              (let* ((rows (fxmin B +eagle-max-tap-rows+))
                     (gx   (%cdiv (fx* rows H) 256)))
                (when (fx= i lo-op)
                  (emit-tg! ptap gx 1 1 256 1 1 `((0 ,(%h-dev lo-b))  (1 ,(%h-dev lo-s)))  `((2 ,H) (3 ,B) (4 ,+eagle-max-tap-rows+))))
                (when (fx= i mid-op)
                  (emit-tg! ptap gx 1 1 256 1 1 `((0 ,(%h-dev mid-b)) (1 ,(%h-dev mid-s))) `((2 ,H) (3 ,B) (4 ,+eagle-max-tap-rows+))))
                (when (fx= i hi-op)
                  (emit-tg! ptap gx 1 1 256 1 1 `((0 ,(%h-dev hi-b))  (1 ,(%h-dev hi-s)))  `((2 ,H) (3 ,B) (4 ,+eagle-max-tap-rows+))))))))
        #t))))

(def (eagle-engine-clear-tap-hook! (eng : eagle-tree-draft-engine) tenc) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (set! e.tap-hook-active? #f) (set! e.tap-valid? #f)
    (graph-tape-clear-post-op-hook! tenc) (void)))

(def (eagle-engine-set-win-slot! (eng : eagle-tree-draft-engine) (slot : :fixnum)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (set! e.win-slot (fxmax 0 (fxmin (fx- +eagle-max-tap-rows+ 1) slot)))
    (set! e.tap-valid? #t)
    (void)))

(def (eagle-engine-invalidate-taps! (eng : eagle-tree-draft-engine)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (set! e.tap-valid? #f) (set! e.win-slot 0) (void)))

(def (eagle-engine-reset-draft-kv! (eng : eagle-tree-draft-engine)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (set! e.draft-kv-len 0) (set! e.d0-kv-written? #f)
    (set! e.tap-valid? #f) (set! e.win-slot 0) (void)))

;; Compact dispatch helper for single-CB `eagle-tree-draft-engine` tapes.
(def (%pack-d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(def (%submit-wait! prog tape cnt)
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog)))

;; Ground `(tap_row, committed_tok)` pairs into Draft KV cache (1 CB per <=15 pairs).
(def (%ground-kv-pairs! (e : eagle-tree-draft-engine) (rows : :list) (toks : :list)) => :void
  (when (and e.has-weights? (pair? rows) (pair? toks) (fx>= e.p-kv-write 0))
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (q-dim (fx* e.keg3-n-q e.keg3-hd)) (kv-dim (fx* e.keg3-n-kv e.keg3-hd))
           (qkv-dim (fx+ q-dim (fx* 2 kv-dim)))
           (p-gemv (if (fx= e.keg3-qtype +eagle-dt-q4-0+) e.p-gemv-q4 e.p-gemv-q8))
           (lo  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps)))
           (md  (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)))
           (hi  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps)))
           (eps-u8 (u32s->u8v-le (list e.keg3-eps-u32))) (H-u8 (u32s->u8v-le (list H)))
           (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1)))
           (qd-u8 (u32s->u8v-le (list q-dim))) (kvd-u8 (u32s->u8v-le (list kv-dim)))
           (hd-u8 (u32s->u8v-le (list e.keg3-hd))) (rt-u8 (u32s->u8v-le (list e.keg3-rope-u32)))
           (tape (make-u8vector (fx* 128 +dev-disp-bytes+) 0)))
      (let lp ((rs rows) (ts toks) (ci 0))
        (cond
          ((or (null? rs) (null? ts) (fx>= e.draft-kv-len +eagle-draft-kv-max-seq+))
           (when (fx> ci 0) (%submit-wait! e.prog tape ci)))
          ((fx>= ci 120) (%submit-wait! e.prog tape ci) (lp rs ts 0))
          (else
           (let ((row (:- (car rs) :fixnum)) (tid (:- (car ts) :fixnum)) (pos e.draft-kv-len)
                 (dir2h? (not (fx= (fxand e.keg3-flags +eagle-flag-direct-2h-qkv+) 0))))
             (if (eagle-lowrank-bufs? e.lowrank-bufs)
               (let ((c2 (eagle-lowrank-pack-ground-pair!
                           (:- e.lowrank-bufs eagle-lowrank-bufs) taps tape ci
                           lo md hi e.fused-3h-bid e.state-pool-bid e.tmp-emb-bid
                           e.tmp-2h-bid e.tmp-qkv-bid e.draft-kv-k-bid e.draft-kv-v-bid
                           e.p-concat e.p-mix e.p-embed e.p-cat2 p-gemv e.p-rmsnorm e.p-kv-write
                           row tid pos e.keg3-n-kv e.keg3-hd e.keg3-eps-u32 e.keg3-rope-u32)))
                 (set! e.draft-kv-len (fx+ pos 1))
                 (lp (cdr rs) (cdr ts) c2))
               (begin
                 (%pack-d! tape ci e.p-concat 1 256
                   `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev e.fused-3h-bid)))
                   `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list row)))))
                 (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
                   `((0 ,(%h-dev e.w-fc-bid)) (1 ,(%h-dev e.fused-3h-bid)) (2 ,(%h-dev e.state-pool-bid)))
                   `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 3 H)))) (5 ,u0-u8)))
                 (%pack-d! tape (fx+ ci 2) e.p-embed (%cdiv H 256) 256
                   `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev e.tmp-emb-bid)))
                   `((2 ,(u32s->u8v-le (list tid))) (3 ,H-u8) (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
                     (5 ,u1-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
                 (%pack-d! tape (fx+ ci 3) e.p-cat2 1 256
                   `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-emb-bid)) (2 ,(%h-dev e.tmp-2h-bid)))
                   `((3 ,H-u8) (4 ,eps-u8) (5 ,u0-u8)))
                 (let ((c2 (if dir2h?
                             (begin
                               (%pack-d! tape (fx+ ci 4) p-gemv (%cdiv qkv-dim 16) 128
                                 `((0 ,(%h-dev e.w-qkv-bid)) (1 ,(%h-dev e.tmp-2h-bid)) (2 ,(%h-dev e.tmp-qkv-bid)))
                                 `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                               (fx+ ci 5))
                             (begin
                               (%pack-d! tape (fx+ ci 4) p-gemv (%cdiv H 16) 128
                                 `((0 ,(%h-dev e.w-in-bid)) (1 ,(%h-dev e.tmp-2h-bid)) (2 ,(%h-dev e.tmp-h1-bid)))
                                 `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                               (%pack-d! tape (fx+ ci 5) e.p-res-norm 1 256
                                 `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-h1-bid))
                                   (2 ,(%h-dev e.w-norm-attn-bid)) (3 ,(%h-dev e.tmp-hn1-bid)))
                                 `((4 ,H-u8) (5 ,eps-u8) (6 ,u0-u8)))
                               (%pack-d! tape (fx+ ci 6) p-gemv (%cdiv qkv-dim 16) 128
                                 `((0 ,(%h-dev e.w-qkv-bid)) (1 ,(%h-dev e.tmp-hn1-bid)) (2 ,(%h-dev e.tmp-qkv-bid)))
                                 `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,H-u8) (5 ,u0-u8)))
                               (fx+ ci 7)))))
                   (%pack-d! tape c2 e.p-kv-write e.keg3-n-kv 128
                     `((0 ,(%h-dev e.tmp-qkv-bid)) (1 ,(%h-dev e.draft-kv-k-bid)) (2 ,(%h-dev e.draft-kv-v-bid)))
                     `((3 ,qd-u8) (4 ,kvd-u8) (5 ,hd-u8) (6 ,(u32s->u8v-le (list pos))) (7 ,(u32s->u8v-le (list pos))) (8 ,rt-u8)))
                   (set! e.draft-kv-len (fx+ pos 1))
                   (lp (cdr rs) (cdr ts) (fx+ c2 1))))))))))))

(def (eagle-engine-commit-prefill! (eng : eagle-tree-draft-engine) prompt-toks (reset-kv? : :boolean := #f)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (when reset-kv? (set! e.draft-kv-len 0))
    (set! e.d0-kv-written? #f)
    (let* ((nt    (if (s32vector? prompt-toks) (s32vector-length prompt-toks) (length prompt-toks)))
           (n-pf  (fxmax 0 (fx- nt 1)))
           (n-vis (fxmin n-pf +eagle-max-tap-rows+))
           (off   (fx- n-pf n-vis)))
      (when (and (fx> n-vis 0) e.has-weights?)
        (let ((rs '()) (ts '()))
          (do ((j 0 (fx+ j 1))) ((fx>= j n-vis))
            (set! rs (cons j rs))
            (set! ts (cons (if (s32vector? prompt-toks)
                             (s32vector-ref prompt-toks (fx+ off (fx+ j 1)))
                             (list-ref prompt-toks (fx+ off (fx+ j 1))))
                           ts)))
          (%ground-kv-pairs! e (reverse rs) (reverse ts))))
      (set! e.win-slot (fxmax 0 (fx- n-vis 1))) (set! e.tap-valid? #f) (void))))

(def (eagle-engine-commit-wave! (eng : eagle-tree-draft-engine)
                                acc-slots (acc-toks : :s32vector) (n-acc : :fixnum)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (when (and e.d0-kv-written? (fx< e.draft-kv-len +eagle-draft-kv-max-seq+))
      (set! e.draft-kv-len (fx+ e.draft-kv-len 1)))
    (set! e.d0-kv-written? #f)
    (when (and (fx> n-acc 1) acc-slots e.has-weights?)
      (let ((rs '()) (ts '()))
        (do ((j 0 (fx+ j 1))) ((fx>= j (fx- n-acc 1)))
          (set! rs (cons (u32vector-ref acc-slots j) rs))
          (set! ts (cons (s32vector-ref acc-toks j) ts)))
        (%ground-kv-pairs! e (reverse rs) (reverse ts))))
  (when (and (fx> n-acc 0) acc-slots)
      (set! e.win-slot (fxmax 0 (fxmin (fx- +eagle-max-tap-rows+ 1) (u32vector-ref acc-slots (fx- n-acc 1)))))
      (set! e.tap-valid? #t))
    (when (and (fx> n-acc 0) (not acc-slots))
      (set! e.win-slot 0) (set! e.tap-valid? #t))
    (void)))

;; 2. Compact `KEG3` 1-Layer EAGLE-3 Weight Loader (`<= 110 MiB` Cap)
(def (%alloc-upload-slice! prog (u8 : :u8vector) (off : :fixnum) (nb : :fixnum)) => :fixnum
  (let ((bid (gpu-prog-alloc-raw-buf! prog nb 0))
        (sl  (subu8vector u8 off (fx+ off nb))))
    (gpu-prog-write-u8! prog bid 0 sl nb)
    bid))

(def (eagle-engine-load-keg3! (eng : eagle-tree-draft-engine) path-or-u8v) => :boolean
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((H-exp (eagle-hidden-taps-hidden-dim e.taps))
           (V-exp (eagle-hidden-taps-vocab-size e.taps))
           (raw   (cond ((u8vector? path-or-u8v) path-or-u8v)
                        ((and (string? path-or-u8v) (file-exists? path-or-u8v)) (read-file-u8vector path-or-u8v))
                        (else #f)))
           (u8    (if (and raw (safetensors-buffer? raw))
                    (eagle-safetensors->keg3-u8vector raw H-exp V-exp)
                    raw))
           (hdr   (and u8 (eagle-keg3-parse-header u8 H-exp))))
      (if (not hdr)
        #f
        (using (h hdr :- eagle-keg3-header)
          (let* ((q-dim (fx* h.n-q h.hd)) (kv-dim (fx* h.n-kv h.hd)) (qkv-dim (fx+ q-dim (fx* 2 kv-dim)))
                 (dir2h? (not (fx= (fxand h.flags +eagle-flag-direct-2h-qkv+) 0)))
                 (extra-ws (+ (* (+ +eagle-state-pool-slots+ 6) h.H 4) (* (+ h.I-d qkv-dim q-dim) 4) h.kv-bytes)))
            (if (or (not (eagle-budget-admissible? h.weight-bytes (+ e.workspace-bytes extra-ws)))
                    (fx< e.p-embed 0) (fx< e.p-cat2 0) (fx< e.p-res-norm 0) (fx< e.p-norm-store 0)
                    (fx< e.p-rmsnorm 0) (fx< e.p-kv-write 0) (fx< e.p-gqa-attn 0)
                    (fx< (if (fx= h.qtype +eagle-dt-q4-0+) e.p-gemv-q4 e.p-gemv-q8) 0)
                    (fx< (if (fx= h.qtype +eagle-dt-q4-0+) e.p-glu-q4  e.p-glu-q8)  0))
              #f
              (let* ((off +eagle-keg3-header-bytes+)
                     (lowrank? (not (fx= (fxand h.flags +eagle-flag-lowrank-bottleneck+) 0)))
                     (take! (lambda (nb) (let ((bid (%alloc-upload-slice! e.prog u8 off nb))) (set! off (+ off nb)) bid)))
                     (kv-half (fxquotient h.kv-bytes 2)))
                (if lowrank?
                  (let-values (((lr-bufs next-off) (eagle-lowrank-load-weights! e.prog u8 off h)))
                    (set! e.lowrank-bufs lr-bufs)
                    (set! off next-off))
                  (begin
                    (set! e.lowrank-bufs #f)
                    (set! e.w-fc-bid (take! (* h.H (eagle-qrow-bytes (* 3 h.H) h.qtype))))
                    (if dir2h?
                      (begin (set! e.w-in-bid -1) (set! e.w-norm-attn-bid -1)
                             (set! e.w-qkv-bid (take! (* qkv-dim (eagle-qrow-bytes (* 2 h.H) h.qtype)))))
                      (begin (set! e.w-in-bid (take! (* h.H (eagle-qrow-bytes (* 2 h.H) h.qtype))))
                             (set! e.w-norm-attn-bid (take! (* h.H 4)))
                             (set! e.w-qkv-bid (take! (* qkv-dim (eagle-qrow-bytes h.H h.qtype))))))
                    (set! e.w-o-bid         (take! (* h.H       (eagle-qrow-bytes q-dim h.qtype))))
                    (set! e.w-norm-ffn-bid  (take! (* h.H 4)))
                    (set! e.w-gate-bid      (take! (* h.I-d     (eagle-qrow-bytes h.H h.qtype))))
                    (set! e.w-up-bid        (take! (* h.I-d     (eagle-qrow-bytes h.H h.qtype))))
                    (set! e.w-down-bid      (take! (* h.H       (eagle-qrow-bytes h.I-d h.qtype))))
                    (set! e.w-out-norm-bid  (take! (* h.H 4)))))
                (when (fx> h.frspec-cnt 0)
                  (eagle-engine-set-frspec-freq-table! e (eagle-keg3-extract-frspec-u32 u8 off h.frspec-cnt)))
                (let ((mk (lambda (nb) (gpu-prog-alloc-raw-buf! e.prog nb 0))))
                  (set! e.state-pool-bid (mk (* +eagle-state-pool-slots+ h.H 4))) (set! e.tmp-emb-bid  (mk (* h.H 4)))
                  (set! e.tmp-2h-bid     (mk (* 2 h.H 4))) (set! e.tmp-h1-bid   (mk (* h.H 4)))
                  (set! e.tmp-hn1-bid    (mk (* h.H 4)))   (set! e.tmp-qkv-bid  (mk (* qkv-dim 4)))
                  (set! e.tmp-attn-bid   (mk (* q-dim 4))) (set! e.tmp-ffn-bid  (mk (* h.I-d 4)))
                  (set! e.tmp-lmin-bid   (mk (* h.H 4)))   (set! e.draft-kv-k-bid (mk kv-half))
                  (set! e.draft-kv-v-bid (mk kv-half)))
                (set! e.draft-kv-len 0) (set! e.d0-kv-written? #f)
                (set! e.keg3-id h.I-d) (set! e.keg3-qtype h.qtype) (set! e.keg3-eps-u32 h.eps-u32)
                (set! e.keg3-n-q h.n-q) (set! e.keg3-n-kv h.n-kv) (set! e.keg3-hd h.hd)
                (set! e.keg3-rope-u32 h.rope-u32) (set! e.keg3-flags h.flags)
                (set! e.weight-bytes h.weight-bytes)
                (set! e.workspace-bytes (+ e.workspace-bytes extra-ws))
                (set! e.has-weights? #t)
                #t))))))))

(def (eagle-engine-set-frspec-freq-table! (eng : eagle-tree-draft-engine) freq-table (ctx-toks : :t := '())) => :fixnum
  (using (e eng :- eagle-tree-draft-engine)
    (set! e.frspec-freq-tbl freq-table)
    (eagle-engine-update-frspec-context! e ctx-toks)))

(def (eagle-engine-update-frspec-context! (eng : eagle-tree-draft-engine) ctx-toks) => :fixnum
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((cap (fxmax 1 (fxmin +eagle-frspec-max-entries+ e.frspec-k)))
           (V   (eagle-hidden-taps-vocab-size e.taps)))
      (let-values (((ids-u32 k-fr) (eagle-build-frspec-ids-u32 V ctx-toks cap e.frspec-freq-tbl)))
        (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 ids-u32 k-fr)
        (set! e.frspec-k k-fr)
        k-fr))))

(def (eagle-engine-fuse-hidden! (eng : eagle-tree-draft-engine)
                                (eps : :flonum := 1e-6) (row-idx : :fixnum := -1)) => :flonum
  (using (e eng :- eagle-tree-draft-engine)
    (if (fx< e.p-concat 0) 0.0
      (let* ((H   (eagle-hidden-taps-hidden-dim e.taps))
             (lo  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid e.taps)))
             (md  (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid e.taps)))
             (hi  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid e.taps)))
             (row (if (fx>= row-idx 0) row-idx (if e.tap-hook-active? e.win-slot 0)))
             (ms0 (%now-ms)))
        (%pack-d! e.tape-2d 0 e.p-concat 1 256
          `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev e.fused-3h-bid)))
          `((4 ,(u32s->u8v-le (list H))) (5 ,(f32->u8v-le eps)) (6 ,(u32s->u8v-le (list row)))))
        (%submit-wait! e.prog e.tape-2d 1) (flmax 0.001 (fl- (%now-ms) ms0))))))

(def (%readback-frspec-result! (e : eagle-tree-draft-engine) (ms0 : :flonum)) => eagle-frspec-step-result
  (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.rb-toks-u32 4)
  (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.rb-meta-f32 6)
  (let* ((dt-ms  (flmax 0.001 (fl- (%now-ms) ms0)))
         (h-bits (f32vector-ref e.rb-meta-f32 4)) (margin (f32vector-ref e.rb-meta-f32 5))
         (toks   (make-u32vector 4 0)) (probs (make-f32vector 4 0.0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k 4))
      (u32vector-set! toks k (u32vector-ref e.rb-toks-u32 k))
      (f32vector-set! probs k (f32vector-ref e.rb-meta-f32 k)))
    (set! e.frspec-calls (fx+ e.frspec-calls 1))
    (set! e.ewma-draft-ms (fl+ (fl* 0.80 e.ewma-draft-ms) (fl* 0.20 dt-ms)))
    (set! e.last-h-bits h-bits) (set! e.last-margin margin)
    (make-eagle-frspec-step-result toks probs h-bits margin dt-ms)))

(def (eagle-engine-frspec-score! (eng : eagle-tree-draft-engine)
                                 (hidden-bid : :fixnum := -1) (inv-temp : :flonum := 1.0)) => eagle-frspec-step-result
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (hbid (if (fx>= hidden-bid 0) hidden-bid (eagle-hidden-taps-lm-in-bid taps)))
           (H (eagle-hidden-taps-hidden-dim taps)) (k-fr e.frspec-k) (ms0 (%now-ms)))
      (%pack-d! e.tape-2d 0 e.p-frspec (%cdiv k-fr 4) 128
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps))) (1 ,(%h-dev hbid)) (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
      (%pack-d! e.tape-2d 1 e.p-topk-ent 1 256
        `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le inv-temp)) (6 ,(u32s->u8v-le '(0)))))
      (%submit-wait! e.prog e.tape-2d 2) (%readback-frspec-result! e ms0))))

;; Append one EAGLE-3 1-Layer GQA+SwiGLU+FR-Spec step into `tape` at `ci`.
;; When `pick-idx` is a fixnum >= 0, selects `out_toks[pick-idx]` on GPU (zero CB wait!).
(def (%pack-keg3-step! (e : eagle-tree-draft-engine) tape (ci : :fixnum)
                       (tok-id : :fixnum) pick-idx (parent-slot : :fixnum) (dst-slot : :fixnum)
                       (fuse-root? : :boolean) (pref-has-d0? : :boolean)
                       (inv-temp : :flonum) (anc-packed : :fixnum) (n-anc : :fixnum) (step-idx : :fixnum)) => :fixnum
  (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps)) (I-d e.keg3-id)
         (q-dim (fx* e.keg3-n-q e.keg3-hd)) (kv-dim (fx* e.keg3-n-kv e.keg3-hd))
         (qkv-dim (fx+ q-dim (fx* 2 kv-dim)))
         (k-fr e.frspec-k) (q4? (fx= e.keg3-qtype +eagle-dt-q4-0+))
         (p-gemv (if q4? e.p-gemv-q4 e.p-gemv-q8)) (p-glu (if q4? e.p-glu-q4 e.p-glu-q8))
         (eps-u8 (u32s->u8v-le (list e.keg3-eps-u32)))
         (H-u8 (u32s->u8v-le (list H))) (Id-u8 (u32s->u8v-le (list I-d)))
         (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1)))
         (pref-len (if fuse-root? e.draft-kv-len
                     (fxmin +eagle-draft-kv-max-seq+ (fx+ e.draft-kv-len (if pref-has-d0? 1 0)))))
         (dst-kv   (if (and fuse-root? (fx< e.draft-kv-len +eagle-draft-kv-max-seq+))
                     e.draft-kv-len (fx+ +eagle-draft-kv-max-seq+ (fxmodulo dst-slot +eagle-draft-kv-tree-slots+))))
         (rpos     (fx+ pref-len n-anc))
         (anc-meta (fxior +eagle-draft-kv-max-seq+ (fxarithmetic-shift-left (fxmin 4 n-anc) 16))))
    (if (eagle-lowrank-bufs? e.lowrank-bufs)
      (eagle-lowrank-pack-step!
        (:- e.lowrank-bufs eagle-lowrank-bufs) taps tape ci
        tok-id pick-idx parent-slot dst-slot fuse-root? (if e.tap-hook-active? e.win-slot 0)
        (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps))
        (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps))
        (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps))
        e.fused-3h-bid e.state-pool-bid e.cur-tok-bid
        e.tmp-emb-bid e.tmp-2h-bid e.tmp-qkv-bid e.tmp-attn-bid e.tmp-ffn-bid e.tmp-h1-bid e.tmp-lmin-bid
        e.draft-kv-k-bid e.draft-kv-v-bid e.frspec-ids-bid e.logits-bid e.out-toks-bid e.out-meta-bid
        e.p-concat e.p-mix e.p-select-tok e.p-embed e.p-embed-b e.p-cat2
        p-gemv p-glu e.p-rmsnorm e.p-gqa-attn e.p-res-norm e.p-norm-store e.p-frspec e.p-topk-ent
        I-d e.keg3-n-q e.keg3-n-kv e.keg3-hd e.keg3-eps-u32 e.keg3-rope-u32 k-fr
        pref-len dst-kv rpos anc-packed anc-meta inv-temp step-idx)
      (begin
        (when fuse-root?
      (let ((lo  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps)))
            (md  (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)))
            (hi  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps)))
            (row (if e.tap-hook-active? e.win-slot 0)))
        (%pack-d! tape ci e.p-concat 1 256
          `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev e.fused-3h-bid)))
          `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list row)))))
        (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
          `((0 ,(%h-dev e.w-fc-bid)) (1 ,(%h-dev e.fused-3h-bid)) (2 ,(%h-dev e.state-pool-bid)))
          `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 3 H)))) (5 ,u0-u8)))
        (set! ci (fx+ ci 2))))
    (if pick-idx
      (begin
        (%pack-d! tape ci e.p-select-tok 1 32
          `((0 ,(%h-dev e.out-toks-bid)) (1 ,(%h-dev e.cur-tok-bid)))
          `((2 ,(u32s->u8v-le (list pick-idx)))))
        (pack-gpu-dispatch-256b! tape (fx+ ci 1) +dev-disp-threads+ e.p-embed-b H 1 1 256 1 1
          `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev e.tmp-emb-bid)) (2 ,(%h-dev e.cur-tok-bid)))
          `((3 ,u1-u8) (4 ,H-u8) (5 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
            (6 ,u1-u8) (7 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
        (set! ci (fx+ ci 2)))
      (begin
        (%pack-d! tape ci e.p-embed (%cdiv H 256) 256
          `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev e.tmp-emb-bid)))
          `((2 ,(u32s->u8v-le (list tok-id))) (3 ,H-u8) (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
            (5 ,u1-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
        (set! ci (fx+ ci 1))))
    (%pack-d! tape ci e.p-cat2 1 256
      `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-emb-bid)) (2 ,(%h-dev e.tmp-2h-bid)))
      `((3 ,H-u8) (4 ,eps-u8) (5 ,(u32s->u8v-le (list parent-slot)))))
    (let* ((dir2h? (not (fx= (fxand e.keg3-flags +eagle-flag-direct-2h-qkv+) 0)))
           (ci     (if dir2h?
                     (begin
                       (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv qkv-dim 16) 128
                         `((0 ,(%h-dev e.w-qkv-bid)) (1 ,(%h-dev e.tmp-2h-bid)) (2 ,(%h-dev e.tmp-qkv-bid)))
                         `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                       (fx+ ci 2))
                     (begin
                       (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
                         `((0 ,(%h-dev e.w-in-bid)) (1 ,(%h-dev e.tmp-2h-bid)) (2 ,(%h-dev e.tmp-h1-bid)))
                         `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                       (%pack-d! tape (fx+ ci 2) e.p-res-norm 1 256
                         `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-h1-bid)) (2 ,(%h-dev e.w-norm-attn-bid)) (3 ,(%h-dev e.tmp-hn1-bid)))
                         `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list parent-slot)))))
                       (%pack-d! tape (fx+ ci 3) p-gemv (%cdiv qkv-dim 16) 128
                         `((0 ,(%h-dev e.w-qkv-bid)) (1 ,(%h-dev e.tmp-hn1-bid)) (2 ,(%h-dev e.tmp-qkv-bid)))
                         `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,H-u8) (5 ,u0-u8)))
                       (fx+ ci 4)))))
      (%pack-d! tape ci e.p-gqa-attn e.keg3-n-q 128
        `((0 ,(%h-dev e.tmp-qkv-bid)) (1 ,(%h-dev e.draft-kv-k-bid)) (2 ,(%h-dev e.draft-kv-v-bid)) (3 ,(%h-dev e.tmp-attn-bid)))
        `((4 ,(u32s->u8v-le (list (fxior e.keg3-n-q
                                         (fxior (fxarithmetic-shift-left e.keg3-n-kv 8)
                                                (fxarithmetic-shift-left e.keg3-hd 16))))))
          (5 ,(u32s->u8v-le (list pref-len))) (6 ,(u32s->u8v-le (list dst-kv))) (7 ,(u32s->u8v-le (list rpos)))
          (8 ,(u32s->u8v-le (list e.keg3-rope-u32))) (9 ,(u32s->u8v-le (list anc-packed))) (10 ,(u32s->u8v-le (list anc-meta)))))
      (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
        `((0 ,(%h-dev e.w-o-bid)) (1 ,(%h-dev e.tmp-attn-bid)) (2 ,(%h-dev e.tmp-h1-bid)))
        `((3 ,H-u8) (4 ,(u32s->u8v-le (list q-dim))) (5 ,(if dir2h? u0-u8 u1-u8))))
      (if dir2h?
        (%pack-d! tape (fx+ ci 2) e.p-res-norm 1 256
          `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-h1-bid)) (2 ,(%h-dev e.w-norm-ffn-bid)) (3 ,(%h-dev e.tmp-hn1-bid)))
          `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list parent-slot)))))
        (%pack-d! tape (fx+ ci 2) e.p-rmsnorm 1 256
          `((0 ,(%h-dev e.tmp-h1-bid)) (1 ,(%h-dev e.w-norm-ffn-bid)) (2 ,(%h-dev e.tmp-hn1-bid)))
          `((3 ,H-u8) (4 ,eps-u8))))
      (%pack-d! tape (fx+ ci 3) p-glu (%cdiv I-d 16) 128
        `((0 ,(%h-dev e.w-gate-bid)) (1 ,(%h-dev e.w-up-bid)) (2 ,(%h-dev e.tmp-hn1-bid)) (3 ,(%h-dev e.tmp-ffn-bid)))
        `((4 ,Id-u8) (5 ,H-u8) (6 ,u1-u8)))
      (%pack-d! tape (fx+ ci 4) p-gemv (%cdiv H 16) 128
        `((0 ,(%h-dev e.w-down-bid)) (1 ,(%h-dev e.tmp-ffn-bid)) (2 ,(%h-dev e.tmp-h1-bid)))
        `((3 ,H-u8) (4 ,Id-u8) (5 ,u1-u8)))
      (%pack-d! tape (fx+ ci 5) e.p-norm-store 1 256
        `((0 ,(%h-dev e.tmp-h1-bid)) (1 ,(%h-dev e.w-out-norm-bid)) (2 ,(%h-dev e.state-pool-bid)) (3 ,(%h-dev e.tmp-lmin-bid)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list dst-slot)))))
      (%pack-d! tape (fx+ ci 6) e.p-frspec (%cdiv k-fr 4) 128
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps))) (1 ,(%h-dev e.tmp-lmin-bid)) (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,H-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
      (%pack-d! tape (fx+ ci 7) e.p-topk-ent 1 256
        `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le inv-temp)) (6 ,(u32s->u8v-le (list step-idx)))))
      (fx+ ci 8))))))

;; 3. Single-CB 1-Layer GQA Attention + SwiGLU Forward Step
(def (eagle-engine-keg3-step! (eng : eagle-tree-draft-engine)
                              (tok-id : :fixnum)
                              (parent-slot : :fixnum := 0)
                              (dst-slot : :fixnum := 1)
                              (fuse-root? : :boolean := #f)
                              (inv-temp : :flonum := 1.0)
                              (anc-packed : :fixnum := #xFFFFFFFF)
                              (n-anc : :fixnum := 0)) => eagle-frspec-step-result
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((ms0 (%now-ms))
           (nd  (%pack-keg3-step! e e.tape-rollout 0 tok-id #f parent-slot dst-slot
                                  fuse-root? e.d0-kv-written? inv-temp anc-packed n-anc 0)))
      (%submit-wait! e.prog e.tape-rollout nd)
      (when (and fuse-root? (fx< e.draft-kv-len +eagle-draft-kv-max-seq+))
        (set! e.d0-kv-written? #t))
      (set! e.keg3-steps (fx+ e.keg3-steps 1))
      (%readback-frspec-result! e ms0))))

;; ---------------------------------------------------------------------------
;; 4. Single-CB Multi-Step Entropy-Gated Tree Proposer (`EntropyTreeGovernor.`)
;; ---------------------------------------------------------------------------

(def (%finalize-eagle-tree! (e : eagle-tree-draft-engine) (anchor-tok : :fixnum)
                            (h-bits : :flonum) pool out-toks out-pars
                            (cap : :fixnum) (obs-ms : :flonum))
  (let ((out-pis (make-f32vector cap 0.0)))
    (let-values (((built-n _el0 _br0)
                  (entropy-build-optimal-tree!
                    anchor-tok pool cap
                    (entropy-tree-governor-kappa-ewma e.governor)
                    (entropy-tree-governor-moe-lambda e.governor)
                    out-toks out-pars out-pis)))
      (let* ((t1-ms (flmax 1.0 (entropy-tree-governor-t1-ms-ewma e.governor)))
             (dec   (entropy-governor-select-width
                      e.governor h-bits out-pis built-n cap
                      (lambda (_B) (fl/ obs-ms t1-ms))))
             (chosen (entropy-width-decision-chosen-width dec))
             (exp-l  (entropy-width-decision-expected-l dec)))
        (if (fx<= chosen 1)
          (begin (set! e.throttled-steps (fx+ e.throttled-steps 1)) (values 1 1.0 h-bits))
          (begin (set! e.tree-proposals (fx+ e.tree-proposals 1)) (values chosen exp-l h-bits)))))))

(def (eagle-engine-propose-tree! (eng : eagle-tree-draft-engine)
                                 (anchor-tok : :fixnum)
                                 (out-toks : :s32vector)
                                 (out-pars : :s32vector)
                                 (max-nodes : :fixnum := 8)
                                 (expand-fn : :t := #f))
  (using (e eng :- eagle-tree-draft-engine)
    (s32vector-set! out-toks 0 anchor-tok)
    (s32vector-set! out-pars 0 -1)
    (let* ((cap (fxmin max-nodes (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
      (cond
        ((or (fx<= cap 1)
             (and (not expand-fn) (or (not e.has-weights?) (and e.tap-hook-active? (not e.tap-valid?)))))
         (values 1 1.0 e.last-h-bits))
        (expand-fn
         (let* ((step0 (expand-fn anchor-tok 0)) (h-bits (:- (car step0) :flonum))
                (pool  (let lp ((xs (cadr step0)) (acc '()))
                         (if (null? xs) (reverse acc)
                           (let* ((it (car xs)) (tk (:- (car it) :fixnum)) (pr (:- (cdr it) :flonum)))
                             (lp (cdr xs) (if (fl> pr 0.05) (cons (list -1 tk pr 1) acc) acc)))))))
           (%finalize-eagle-tree! e anchor-tok h-bits pool out-toks out-pars cap e.ewma-draft-ms)))
        (else
         ;; Single-CB Multi-Step GPU Tree Rollout via composable POO `topology-policy`!
         (let* ((d-inv-t 1.0)
                (plan    (.call e.topology-policy .select-plan e.last-h-bits cap))
                (n-steps (fxmin +eagle-max-rollout-steps+ (fx+ 1 (vector-length plan))))
                (has-d0? (fx< e.draft-kv-len +eagle-draft-kv-max-seq+))
                (ms0 (%now-ms))
                (ci  (%pack-keg3-step! e e.tape-rollout 0 anchor-tok #f 0 1 #t #f d-inv-t #xFFFFFFFF 0 0)))
           (do ((si 1 (fx+ si 1))) ((fx>= si n-steps))
             (let ((sp (vector-ref plan (fx- si 1))))
               (set! ci (%pack-keg3-step! e e.tape-rollout ci 0 (vector-ref sp 0)
                                          (vector-ref sp 1) (vector-ref sp 2) #f has-d0?
                                          d-inv-t (vector-ref sp 3) (vector-ref sp 4) si))))
           (%submit-wait! e.prog e.tape-rollout ci)
           (when has-d0? (set! e.d0-kv-written? #t))
           (set! e.keg3-steps (fx+ e.keg3-steps n-steps))
           (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.rb-toks-u32 (fx* n-steps 4))
           (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.rb-meta-f32 (fx* n-steps 6))
           (let* ((roll-ms (flmax 0.001 (fl- (%now-ms) ms0)))
                  (h-bits  (f32vector-ref e.rb-meta-f32 4))
                  (margin  (f32vector-ref e.rb-meta-f32 5))
                  (p0      (f32vector-ref e.rb-meta-f32 0)))
             (set! e.last-roll-ms roll-ms)
             (set! e.frspec-calls (fx+ e.frspec-calls n-steps))
             (set! e.ewma-draft-ms (fl+ (fl* 0.80 e.ewma-draft-ms) (fl* 0.20 (fl/ roll-ms (exact->inexact n-steps)))))
             (set! e.last-h-bits h-bits) (set! e.last-margin margin)
             (let ((sum4 (fl+ (fl+ p0 (f32vector-ref e.rb-meta-f32 1))
                              (fl+ (f32vector-ref e.rb-meta-f32 2) (f32vector-ref e.rb-meta-f32 3)))))
               (if (fl< sum4 0.18)
                 (begin (set! e.throttled-steps (fx+ e.throttled-steps 1)) (values 1 1.0 h-bits))
               (let ((pool '()) (pool-n 0)
                     (cid-tbl (make-vector (fx* n-steps 4) -1))
                     (cp-tbl  (make-f32vector (fx* n-steps 4) 0.0)))
                 ;; Step 0 children (depth 1, parent = -1)
                 (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                   (let ((tk (u32vector-ref e.rb-toks-u32 k))
                         (pr (f32vector-ref e.rb-meta-f32 k)))
                     (when (fl> pr 0.04)
                       (vector-set! cid-tbl k pool-n) (f32vector-set! cp-tbl k pr)
                       (set! pool (cons (list -1 tk pr 1) pool))
                       (set! pool-n (fx+ pool-n 1)))))
                 ;; Indirect steps `1 .. n-steps-1` from compiled POO rollout plan
                 (do ((si 1 (fx+ si 1))) ((fx>= si n-steps))
                   (let* ((sp    (vector-ref plan (fx- si 1)))
                          (pidx  (fx+ (fx* (vector-ref sp 5) 4) (vector-ref sp 6)))
                          (pcid  (vector-ref cid-tbl pidx))
                          (pcp   (f32vector-ref cp-tbl pidx))
                          (dep   (vector-ref sp 7))
                          (tbase (fx* si 4)) (mbase (fx* si 6)))
                     (when (and (fx>= pcid 0) (fl>= pcp 0.08))
                       (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                         (let* ((tk (u32vector-ref e.rb-toks-u32 (fx+ tbase k)))
                                (pr (f32vector-ref e.rb-meta-f32 (fx+ mbase k)))
                                (cp (fl* pcp pr)))
                           (when (and (fl> pr 0.04) (fl> cp 0.025))
                             (vector-set! cid-tbl (fx+ tbase k) pool-n)
                             (f32vector-set! cp-tbl (fx+ tbase k) cp)
                             (set! pool (cons (list pcid tk pr dep) pool))
                             (set! pool-n (fx+ pool-n 1))))))))
                 (%finalize-eagle-tree! e anchor-tok h-bits (reverse pool) out-toks out-pars cap roll-ms)))))))))))

;; ---------------------------------------------------------------------------
;; 5. Offline Self-Distillation Trace Exporter & Bulk Tap/Embed Readers
;; ---------------------------------------------------------------------------

(def (eagle-engine-capture-trace-step! (eng : eagle-tree-draft-engine)
                                       (anchor-tok : :fixnum) (gold-tok : :fixnum)
                                       (row-idx : :fixnum := -1) (with-frspec? : :boolean := #t))
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (row (if (fx>= row-idx 0) row-idx (if e.tap-hook-active? e.win-slot 0)))
           (boff (fx* (fx* row H) 4)) (sr (and with-frspec? (eagle-engine-frspec-score! e)))
           (h-lo (make-f32vector H 0.0)) (h-mid (make-f32vector H 0.0))
           (h-hi (make-f32vector H 0.0)) (lm-in (make-f32vector H 0.0)))
      (gpu-prog-read-f32! e.prog (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps))  boff h-lo  H)
      (gpu-prog-read-f32! e.prog (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)) boff h-mid H)
      (gpu-prog-read-f32! e.prog (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps))  boff h-hi  H)
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-lm-in-bid taps) boff lm-in H)
      `((anchor-tok . ,anchor-tok) (gold-tok . ,gold-tok)
        (h-bits . ,(if sr (eagle-frspec-step-result-h-bits sr) 0.0))
        (margin . ,(if sr (eagle-frspec-step-result-margin sr) 0.0))
        (h-lo . ,h-lo) (h-mid . ,h-mid) (h-hi . ,h-hi) (lm-in . ,lm-in)))))

(def (eagle-engine-read-tap-rows! (eng : eagle-tree-draft-engine) (n-rows : :fixnum))
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (cnt (fx* (fxmax 1 (fxmin +eagle-max-tap-rows+ n-rows)) H))
           (h-lo (make-f32vector cnt 0.0)) (h-mid (make-f32vector cnt 0.0))
           (h-hi (make-f32vector cnt 0.0)) (lm-in (make-f32vector cnt 0.0)))
      (gpu-prog-read-f32! e.prog (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps))  0 h-lo  cnt)
      (gpu-prog-read-f32! e.prog (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)) 0 h-mid cnt)
      (gpu-prog-read-f32! e.prog (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps))  0 h-hi  cnt)
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-lm-in-bid taps) 0 lm-in cnt)
      (values h-lo h-mid h-hi lm-in))))

(def (eagle-engine-read-embed! (eng : eagle-tree-draft-engine) (tok-id : :fixnum) (out-f32 : :f32vector)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (dst (if (fx>= e.tmp-emb-bid 0) e.tmp-emb-bid e.mixed-h-bid)))
      (%pack-d! e.tape-2d 0 e.p-embed (%cdiv H 256) 256
        `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev dst)))
        `((2 ,(u32s->u8v-le (list tok-id))) (3 ,(u32s->u8v-le (list H)))
          (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
          (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
      (%submit-wait! e.prog e.tape-2d 1) (gpu-prog-read-f32! e.prog dst 0 out-f32 H) (void))))

;; ---------------------------------------------------------------------------
;; 6. `SubMsDraftSlotIface` Adapter & POO Prototype
;; ---------------------------------------------------------------------------

(defstruct eagle-sub-ms-slot
  ((engine : eagle-tree-draft-engine) (expand-fn : :t) (tmp-toks : :s32vector) (tmp-pars : :s32vector))
  transparent: #t final: #t)

(implement SubMsDraftSlotIface eagle-sub-ms-slot
  (propose-lookahead!
    (lambda (self anchor-tok out-toks max-j)
      (using (s self :- eagle-sub-ms-slot)
        (let-values (((n-nodes _el _hb)
                      (eagle-engine-propose-tree! s.engine anchor-tok s.tmp-toks s.tmp-pars (fxmin 8 (fx+ 1 max-j)) s.expand-fn)))
          (let ((k (fxmin max-j (fxmax 0 (fx- n-nodes 1)))))
            (do ((i 0 (fx+ i 1))) ((fx>= i k) k)
              (s32vector-set! out-toks i (s32vector-ref s.tmp-toks (fx+ i 1)))))))))
  (observe-commit! (lambda (_self _committed-toks _committed-len) (void)))
  (reset-slot!     (lambda (_self) (void))))

(def (eagle-make-sub-ms-slot (eng : eagle-tree-draft-engine) (expand-fn : :t := #f))
  (SubMsDraftSlotIface (make-eagle-sub-ms-slot eng expand-fn (make-s32vector 16 0) (make-s32vector 16 -1))))

(def (eagle-engine-stats (eng : eagle-tree-draft-engine)) => :list
  (using (e eng :- eagle-tree-draft-engine)
    `((supported? . ,(eagle-hidden-taps-supported? e.taps)) (has-weights? . ,e.has-weights?)
      (tap-hook-active? . ,e.tap-hook-active?) (tap-valid? . ,e.tap-valid?)
      (win-slot . ,e.win-slot) (draft-kv-len . ,e.draft-kv-len)
      (frspec-k . ,e.frspec-k) (frspec-kb . ,(fl/ (exact->inexact (fx* e.frspec-k 4)) 1024.0))
      (extra-ram-mb . ,(fl/ (exact->inexact (+ e.weight-bytes e.workspace-bytes)) 1048576.0))
      (frspec-calls . ,e.frspec-calls) (keg3-steps . ,e.keg3-steps)
      (tree-proposals . ,e.tree-proposals) (throttled-steps . ,e.throttled-steps)
      (ewma-draft-ms . ,e.ewma-draft-ms) (last-h-bits . ,e.last-h-bits) (last-margin . ,e.last-margin))))

(.def (Eagle3FrSpecTreeEngine. self [AlgorithmEngineBase.])
  feature-name:        'eagle-frspec-hidden-tree-drafter
  implementation-name: 'single-cb-tail-fused-1layer-eagle-zero-copy-18k-frspec
  zero-ulp-exact?:     #t
  max-extra-ram-bytes: +eagle-max-extra-ram-bytes+
  frspec-max-entries:  +eagle-frspec-max-entries+
  budget-admissible?:  eagle-budget-admissible?
  discover-taps:       discover-eagle-hidden-taps
  create:              eagle-engine-create
  install-tap-hook!:   eagle-engine-install-tap-hook!
  clear-tap-hook!:     eagle-engine-clear-tap-hook!
  set-win-slot!:       eagle-engine-set-win-slot!
  invalidate-taps!:    eagle-engine-invalidate-taps!
  reset-draft-kv!:     eagle-engine-reset-draft-kv!
  commit-prefill!:     eagle-engine-commit-prefill!
  commit-wave!:        eagle-engine-commit-wave!
  load-keg3!:          eagle-engine-load-keg3!
  set-frspec-freq!:    eagle-engine-set-frspec-freq-table!
  frspec-score!:       eagle-engine-frspec-score!
  keg3-step!:          eagle-engine-keg3-step!
  propose-tree!:       eagle-engine-propose-tree!
  capture-trace-step!: eagle-engine-capture-trace-step!
  read-tap-rows!:      eagle-engine-read-tap-rows!
  read-embed!:         eagle-engine-read-embed!
  make-sub-ms-slot:    eagle-make-sub-ms-slot
  stats:               eagle-engine-stats)
