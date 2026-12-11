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
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "eagle-keg3-codec.ss"
        "features/jacobi-lookahead/types.ss")

(export
  (import: "eagle-keg3-codec.ss")
  (struct-out eagle-frspec-step-result)
  (struct-out eagle-tree-draft-engine)
  eagle-engine-create
  eagle-engine-install-tap-hook!
  eagle-engine-clear-tap-hook!
  eagle-engine-set-win-slot!
  eagle-engine-invalidate-taps!
  eagle-engine-load-keg3!
  eagle-engine-set-frspec-freq-table!
  eagle-engine-update-frspec-context!
  eagle-engine-fuse-hidden!
  eagle-engine-frspec-score!
  eagle-engine-keg3-step!
  eagle-engine-propose-tree!
  eagle-engine-capture-trace-step!
  eagle-engine-read-tap-rows!
  eagle-engine-read-embed!
  eagle-engine-stats
  eagle-make-sub-ms-slot
  Eagle3FrSpecTreeEngine.)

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
  ((top-toks  : :u32vector) ;; length 4
   (top-probs : :f32vector) ;; length 4
   (h-bits    : :flonum)    ;; exact GPU Shannon predictive entropy in bits
   (margin    : :flonum)    ;; exact top-1 minus top-2 logit margin
   (step-ms   : :flonum))   ;; measured GPU step latency (ms)
  transparent: #t
  final: #t)

(defstruct eagle-tree-draft-engine
  (prog
   (taps             : eagle-hidden-taps)
   (governor         : entropy-tree-governor)
   (has-weights?     : :boolean)
   (weight-bytes     : :fixnum)
   (workspace-bytes  : :fixnum)
   ;; Cold-arena GPU buffers (`storage-kind = 0`)
   (frspec-ids-bid   : :fixnum)
   (frspec-k         : :fixnum)
   (frspec-freq-tbl  : :t)
   (logits-bid       : :fixnum)
   (out-toks-bid     : :fixnum)
   (out-meta-bid     : :fixnum)
   (fused-3h-bid     : :fixnum)
   (mixed-h-bid      : :fixnum)
   (gates4-bid       : :fixnum)
   ;; In-CB 3-depth residual tap snapshots (`16 x H x 4 B` each = `480 KiB`)
   (tap-lo-snap-bid  : :fixnum)
   (tap-mid-snap-bid : :fixnum)
   (tap-hi-snap-bid  : :fixnum)
   (tap-hook-active? : :boolean)
   (tap-valid?       : :boolean)
   (tap-hook-rev     : :fixnum)
   (win-slot         : :fixnum)
   ;; Optional `KEG3` 1-Layer EAGLE-3 weight & rollout buffers (`-1` until loaded)
   (keg3-id          : :fixnum)
   (keg3-qtype       : :fixnum)
   (keg3-eps-u32     : :fixnum)
   (w-fc-bid         : :fixnum)
   (w-in-bid         : :fixnum)
   (w-norm1-bid      : :fixnum)
   (w-gate-bid       : :fixnum)
   (w-up-bid         : :fixnum)
   (w-down-bid       : :fixnum)
   (w-out-norm-bid   : :fixnum)
   (state-pool-bid   : :fixnum)
   (tmp-emb-bid      : :fixnum)
   (tmp-2h-bid       : :fixnum)
   (tmp-h1-bid       : :fixnum)
   (tmp-hn1-bid      : :fixnum)
   (tmp-ffn-bid      : :fixnum)
   (tmp-lmin-bid     : :fixnum)
   ;; Pre-resolved PSOs (lib 1 = eagle micro-kernels, lib 0 = base embed/gemv/glu)
   (p-tap-copy       : :fixnum)
   (p-concat         : :fixnum)
   (p-cat2           : :fixnum)
   (p-res-norm       : :fixnum)
   (p-norm-store     : :fixnum)
   (p-mix            : :fixnum)
   (p-frspec         : :fixnum)
   (p-topk-ent       : :fixnum)
   (p-embed          : :fixnum)
   (p-gemv-q4        : :fixnum)
   (p-gemv-q8        : :fixnum)
   (p-glu-q4         : :fixnum)
   (p-glu-q8         : :fixnum)
   ;; Reusable host readback buffers (`40 B` total!) & dispatch tapes
   (rb-toks-u32      : :u32vector)
   (rb-meta-f32      : :f32vector)
   (tape-2d          : :u8vector)
   (tape-step        : :u8vector)
   ;; Live Maxwell's Demon observer & draft telemetry
   (frspec-calls     : :fixnum)
   (keg3-steps       : :fixnum)
   (tree-proposals   : :fixnum)
   (throttled-steps  : :fixnum)
   (ewma-draft-ms    : :flonum)
   (last-h-bits      : :flonum)
   (last-margin      : :flonum))
  transparent: #t
  final: #t)

(def (eagle-engine-create prog
                          governor:     (gov #f)
                          ctx-toks:     (ctx-toks '())
                          freq-table:   (freq-table #f)
                          max-frspec-k: (max-k : :fixnum := +eagle-frspec-max-entries+)
                          weight-bytes: (weight-bytes : :fixnum := 0))
  (let* ((taps (discover-eagle-hidden-taps prog))
         (g    (or gov (create-entropy-tree-governor))))
    (if (not (eagle-hidden-taps-supported? taps))
      #f
      (let* ((H     (eagle-hidden-taps-hidden-dim taps))
             (V     (eagle-hidden-taps-vocab-size taps))
             (p-fr  (%pso1 prog (eagle-frspec-pso-name (eagle-hidden-taps-lm-dtype taps))))
             (p-red (%pso1 prog "mg_eagle_frspec_topk_entropy_b1"))
             (p-tap (%pso1 prog "mg_eagle_tap_copy_b"))
             (p-cat (%pso1 prog "mg_eagle_concat_norm_b1"))
             (p-c2  (%pso1 prog "mg_eagle_concat2_norm_b1"))
             (p-rn  (%pso1 prog "mg_eagle_res_rmsnorm_b1"))
             (p-ns  (%pso1 prog "mg_eagle_norm_store_b1"))
             (p-mix (%pso1 prog "mg_eagle_fuse_mix_b1"))
             (tap-sz (fx* (fx* +eagle-max-tap-rows+ H) 4))
             (ws-bytes (+ (* max-k 8) 40 (* H 32) (* tap-sz 3))))
        (if (or (fx< p-fr 0) (fx< p-red 0)
                (not (eagle-budget-admissible? weight-bytes ws-bytes)))
          #f
          (let-values (((ids-u32 k-fr) (eagle-build-frspec-ids-u32 V ctx-toks max-k freq-table)))
            (let* ((b-ids  (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 1 max-k) 4) 0))
                   (b-log  (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 1 max-k) 4) 0))
                   (b-tok  (gpu-prog-alloc-raw-buf! prog 16 0))
                   (b-meta (gpu-prog-alloc-raw-buf! prog 24 0))
                   (b-3h   (gpu-prog-alloc-raw-buf! prog (fx* (fx* H 3) 4) 0))
                   (b-mh   (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                   (b-g4   (gpu-prog-alloc-raw-buf! prog (fx* (fx* H 4) 4) 0))
                   (b-tlo  (gpu-prog-alloc-raw-buf! prog tap-sz 0))
                   (b-tmid (gpu-prog-alloc-raw-buf! prog tap-sz 0))
                   (b-thi  (gpu-prog-alloc-raw-buf! prog tap-sz 0)))
              (when (fx>= b-ids 0) (gpu-prog-write-u32! prog b-ids 0 ids-u32 k-fr))
              (when (fx>= b-g4 0)
                (let ((gv (make-f32vector (fx* H 4) 0.0)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i H))
                    (f32vector-set! gv i 0.15)
                    (f32vector-set! gv (fx+ H i) 0.25)
                    (f32vector-set! gv (fx+ (fx* 2 H) i) 0.60)
                    (f32vector-set! gv (fx+ (fx* 3 H) i) 0.0))
                  (gpu-prog-write-f32! prog b-g4 0 gv (fx* H 4))))
              (make-eagle-tree-draft-engine
                prog taps g (fx> weight-bytes 0) weight-bytes ws-bytes
                b-ids k-fr freq-table b-log b-tok b-meta b-3h b-mh b-g4
                b-tlo b-tmid b-thi #f #f 0 0
                0 0 #x358637BD -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1
                p-tap p-cat p-c2 p-rn p-ns p-mix p-fr p-red
                (%pso0 prog "mg_embed_gather")
                (%pso0 prog "mg_gemv_q4_0") (%pso0 prog "mg_gemv_q8_0")
                (%pso0 prog "mg_glu_q4_0")  (%pso0 prog "mg_glu_q8_0")
                (make-u32vector 4 0) (make-f32vector 6 0.0)
                (make-u8vector (fx* 2 +dev-disp-bytes+) 0)
                (make-u8vector (fx* 12 +dev-disp-bytes+) 0)
                0 0 0 0 0.55 2.5 0.0))))))))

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
              (let* ((rows (if (fx<= B +eagle-max-tap-rows+) B 1))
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

;; ---------------------------------------------------------------------------
;; 2. Compact `KEG3` 1-Layer EAGLE-3 Binary Weight Loader (`<= 110 MiB` Cap!)
;; ---------------------------------------------------------------------------

(def (%alloc-upload-slice! prog (u8 : :u8vector) (off : :fixnum) (nb : :fixnum)) => :fixnum
  (let ((bid (gpu-prog-alloc-raw-buf! prog nb 0))
        (sl  (subu8vector u8 off (fx+ off nb))))
    (gpu-prog-write-u8! prog bid 0 sl nb)
    bid))

(def (eagle-engine-load-keg3! (eng : eagle-tree-draft-engine) path-or-u8v) => :boolean
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((u8 (cond ((u8vector? path-or-u8v) path-or-u8v)
                     ((and (string? path-or-u8v) (file-exists? path-or-u8v))
                      (read-file-u8vector path-or-u8v))
                     (else #f)))
           (H-exp (eagle-hidden-taps-hidden-dim e.taps)))
      (if (or (not u8) (fx< (u8vector-length u8) +eagle-keg3-header-bytes+))
        #f
        (let* ((magic   (eagle-read-u32-le u8 0))
               (ver     (eagle-read-u32-le u8 4))
               (H       (eagle-read-u32-le u8 8))
               (I-d     (eagle-read-u32-le u8 12))
               (qtype   (eagle-read-u32-le u8 16))
               (eps-u32 (eagle-read-u32-le u8 24))
               (pay-sz  (eagle-keg3-payload-bytes H I-d qtype))
               (extra-ws (+ (* (+ +eagle-state-pool-slots+ 6) H 4) (* I-d 4))))
          (if (or (not (fx= magic +eagle-keg3-magic+)) (not (fx= ver 1)) (not (fx= H H-exp))
                  (fx<= pay-sz 0)
                  (not (fx= (u8vector-length u8) (+ +eagle-keg3-header-bytes+ pay-sz)))
                  (not (eagle-budget-admissible? pay-sz (+ e.workspace-bytes extra-ws)))
                  (fx< e.p-embed 0) (fx< e.p-cat2 0) (fx< e.p-res-norm 0) (fx< e.p-norm-store 0)
                  (fx< (if (fx= qtype +eagle-dt-q4-0+) e.p-gemv-q4 e.p-gemv-q8) 0)
                  (fx< (if (fx= qtype +eagle-dt-q4-0+) e.p-glu-q4  e.p-glu-q8)  0))
            #f
            (let* ((off +eagle-keg3-header-bytes+)
                   (take! (lambda (nb)
                            (let ((bid (%alloc-upload-slice! e.prog u8 off nb)))
                              (set! off (+ off nb)) bid))))
              (set! e.w-fc-bid       (take! (* H (eagle-qrow-bytes (* 3 H) qtype))))
              (set! e.w-in-bid       (take! (* H (eagle-qrow-bytes (* 2 H) qtype))))
              (set! e.w-norm1-bid    (take! (* H 4)))
              (set! e.w-gate-bid     (take! (* I-d (eagle-qrow-bytes H qtype))))
              (set! e.w-up-bid       (take! (* I-d (eagle-qrow-bytes H qtype))))
              (set! e.w-down-bid     (take! (* H (eagle-qrow-bytes I-d qtype))))
              (set! e.w-out-norm-bid (take! (* H 4)))
              (set! e.state-pool-bid (gpu-prog-alloc-raw-buf! e.prog (* +eagle-state-pool-slots+ H 4) 0))
              (set! e.tmp-emb-bid    (gpu-prog-alloc-raw-buf! e.prog (* H 4) 0))
              (set! e.tmp-2h-bid     (gpu-prog-alloc-raw-buf! e.prog (* 2 H 4) 0))
              (set! e.tmp-h1-bid     (gpu-prog-alloc-raw-buf! e.prog (* H 4) 0))
              (set! e.tmp-hn1-bid    (gpu-prog-alloc-raw-buf! e.prog (* H 4) 0))
              (set! e.tmp-ffn-bid    (gpu-prog-alloc-raw-buf! e.prog (* I-d 4) 0))
              (set! e.tmp-lmin-bid   (gpu-prog-alloc-raw-buf! e.prog (* H 4) 0))
              (set! e.keg3-id I-d) (set! e.keg3-qtype qtype)
              (set! e.keg3-eps-u32 (if (fx= eps-u32 0) #x358637BD eps-u32))
              (set! e.weight-bytes pay-sz)
              (set! e.workspace-bytes (+ e.workspace-bytes extra-ws))
              (set! e.has-weights? #t)
              #t)))))))

(def (eagle-engine-set-frspec-freq-table! (eng : eagle-tree-draft-engine) freq-table (ctx-toks : :t := '())) => :fixnum
  (using (e eng :- eagle-tree-draft-engine)
    (set! e.frspec-freq-tbl freq-table)
    (eagle-engine-update-frspec-context! e ctx-toks)))

(def (eagle-engine-update-frspec-context! (eng : eagle-tree-draft-engine) ctx-toks) => :fixnum
  (using (e eng :- eagle-tree-draft-engine)
    (let-values (((ids-u32 k-fr)
                  (eagle-build-frspec-ids-u32
                    (eagle-hidden-taps-vocab-size e.taps) ctx-toks +eagle-frspec-max-entries+ e.frspec-freq-tbl)))
      (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 ids-u32 k-fr)
      (set! e.frspec-k k-fr)
      k-fr)))

(def (eagle-engine-fuse-hidden! (eng : eagle-tree-draft-engine)
                                (eps : :flonum := 1e-6)
                                (row-idx : :fixnum := -1)) => :flonum
  (using (e eng :- eagle-tree-draft-engine)
    (if (fx< e.p-concat 0)
      0.0
      (let* ((H   (eagle-hidden-taps-hidden-dim e.taps))
             (lo  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid e.taps)))
             (md  (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid e.taps)))
             (hi  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid e.taps)))
             (row (if (fx>= row-idx 0) row-idx (if e.tap-hook-active? e.win-slot 0)))
             (ms0 (%now-ms)))
        (pack-gpu-dispatch-256b!
          e.tape-2d 0 +dev-disp-tg+ e.p-concat 1 1 1 256 1 1
          `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev e.fused-3h-bid)))
          `((4 ,(u32s->u8v-le (list H))) (5 ,(f32->u8v-le eps)) (6 ,(u32s->u8v-le (list row)))))
        (let ((tk (gpu-prog-submit-tape! e.prog e.tape-2d 1)))
          (gpu-prog-wait-ticket! e.prog tk) (gpu-prog-release-tickets! e.prog)
          (flmax 0.001 (fl- (%now-ms) ms0)))))))

(def (%readback-frspec-result! (e : eagle-tree-draft-engine) (ms0 : :flonum)) => eagle-frspec-step-result
  (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.rb-toks-u32 4)
  (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.rb-meta-f32 6)
  (let* ((dt-ms  (flmax 0.001 (fl- (%now-ms) ms0)))
         (h-bits (f32vector-ref e.rb-meta-f32 4))
         (margin (f32vector-ref e.rb-meta-f32 5))
         (toks   (make-u32vector 4 0))
         (probs  (make-f32vector 4 0.0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k 4))
      (u32vector-set! toks k (u32vector-ref e.rb-toks-u32 k))
      (f32vector-set! probs k (f32vector-ref e.rb-meta-f32 k)))
    (set! e.frspec-calls (fx+ e.frspec-calls 1))
    (set! e.ewma-draft-ms (fl+ (fl* 0.80 e.ewma-draft-ms) (fl* 0.20 dt-ms)))
    (set! e.last-h-bits h-bits) (set! e.last-margin margin)
    (make-eagle-frspec-step-result toks probs h-bits margin dt-ms)))

(def (eagle-engine-frspec-score! (eng : eagle-tree-draft-engine)
                                 (hidden-bid : :fixnum := -1)
                                 (inv-temp : :flonum := 1.0)) => eagle-frspec-step-result
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps)
           (hbid (if (fx>= hidden-bid 0) hidden-bid (eagle-hidden-taps-lm-in-bid taps)))
           (H (eagle-hidden-taps-hidden-dim taps)) (k-fr e.frspec-k) (ms0 (%now-ms)))
      (pack-gpu-dispatch-256b!
        e.tape-2d 0 +dev-disp-tg+ e.p-frspec (%cdiv k-fr 4) 1 1 128 1 1
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps))) (1 ,(%h-dev hbid))
          (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(u32s->u8v-le (list H)))
          (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
      (pack-gpu-dispatch-256b!
        e.tape-2d 1 +dev-disp-tg+ e.p-topk-ent 1 1 1 256 1 1
        `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid))
          (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le inv-temp))))
      (let ((tk (gpu-prog-submit-tape! e.prog e.tape-2d 2)))
        (gpu-prog-wait-ticket! e.prog tk) (gpu-prog-release-tickets! e.prog))
      (%readback-frspec-result! e ms0))))

;; ---------------------------------------------------------------------------
;; 3. Single-CB 1-Layer EAGLE-3 Forward Step (`9` or `11` Dispatches, `40 B` Readback)
;; ---------------------------------------------------------------------------

(def (eagle-engine-keg3-step! (eng : eagle-tree-draft-engine)
                              (tok-id : :fixnum)
                              (parent-slot : :fixnum := 0)
                              (dst-slot : :fixnum := 1)
                              (fuse-root? : :boolean := #f)
                              (inv-temp : :flonum := 1.0)) => eagle-frspec-step-result
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps)) (I-d e.keg3-id)
           (k-fr e.frspec-k) (q4? (fx= e.keg3-qtype +eagle-dt-q4-0+))
           (p-gemv (if q4? e.p-gemv-q4 e.p-gemv-q8)) (p-glu (if q4? e.p-glu-q4 e.p-glu-q8))
           (eps-u8 (u32s->u8v-le (list e.keg3-eps-u32)))
           (H-u8 (u32s->u8v-le (list H))) (Id-u8 (u32s->u8v-le (list I-d)))
           (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1)))
           (tape e.tape-step) (ci 0) (ms0 (%now-ms)))
      (when fuse-root?
        (let ((lo  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps)))
              (md  (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)))
              (hi  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps)))
              (row (if e.tap-hook-active? e.win-slot 0)))
          (pack-gpu-dispatch-256b!
            tape ci +dev-disp-tg+ e.p-concat 1 1 1 256 1 1
            `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev e.fused-3h-bid)))
            `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list row)))))
          (pack-gpu-dispatch-256b!
            tape (fx+ ci 1) +dev-disp-tg+ p-gemv (%cdiv H 16) 1 1 128 1 1
            `((0 ,(%h-dev e.w-fc-bid)) (1 ,(%h-dev e.fused-3h-bid)) (2 ,(%h-dev e.state-pool-bid)))
            `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 3 H)))) (5 ,u0-u8)))
          (set! ci (fx+ ci 2))))
      (pack-gpu-dispatch-256b!
        tape ci +dev-disp-tg+ e.p-embed (%cdiv H 256) 1 1 256 1 1
        `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev e.tmp-emb-bid)))
        `((2 ,(u32s->u8v-le (list tok-id))) (3 ,H-u8)
          (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
          (5 ,u1-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 1) +dev-disp-tg+ e.p-cat2 1 1 1 256 1 1
        `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-emb-bid)) (2 ,(%h-dev e.tmp-2h-bid)))
        `((3 ,H-u8) (4 ,eps-u8) (5 ,(u32s->u8v-le (list parent-slot)))))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 2) +dev-disp-tg+ p-gemv (%cdiv H 16) 1 1 128 1 1
        `((0 ,(%h-dev e.w-in-bid)) (1 ,(%h-dev e.tmp-2h-bid)) (2 ,(%h-dev e.tmp-h1-bid)))
        `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 3) +dev-disp-tg+ e.p-res-norm 1 1 1 256 1 1
        `((0 ,(%h-dev e.state-pool-bid)) (1 ,(%h-dev e.tmp-h1-bid))
          (2 ,(%h-dev e.w-norm1-bid)) (3 ,(%h-dev e.tmp-hn1-bid)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list parent-slot)))))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 4) +dev-disp-tg+ p-glu (%cdiv I-d 16) 1 1 128 1 1
        `((0 ,(%h-dev e.w-gate-bid)) (1 ,(%h-dev e.w-up-bid))
          (2 ,(%h-dev e.tmp-hn1-bid)) (3 ,(%h-dev e.tmp-ffn-bid)))
        `((4 ,Id-u8) (5 ,H-u8) (6 ,u1-u8)))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 5) +dev-disp-tg+ p-gemv (%cdiv H 16) 1 1 128 1 1
        `((0 ,(%h-dev e.w-down-bid)) (1 ,(%h-dev e.tmp-ffn-bid)) (2 ,(%h-dev e.tmp-h1-bid)))
        `((3 ,H-u8) (4 ,Id-u8) (5 ,u1-u8)))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 6) +dev-disp-tg+ e.p-norm-store 1 1 1 256 1 1
        `((0 ,(%h-dev e.tmp-h1-bid)) (1 ,(%h-dev e.w-out-norm-bid))
          (2 ,(%h-dev e.state-pool-bid)) (3 ,(%h-dev e.tmp-lmin-bid)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list dst-slot)))))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 7) +dev-disp-tg+ e.p-frspec (%cdiv k-fr 4) 1 1 128 1 1
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps))) (1 ,(%h-dev e.tmp-lmin-bid))
          (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,H-u8)
          (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
      (pack-gpu-dispatch-256b!
        tape (fx+ ci 8) +dev-disp-tg+ e.p-topk-ent 1 1 1 256 1 1
        `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid))
          (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le inv-temp))))
      (let ((tk (gpu-prog-submit-tape! e.prog tape (fx+ ci 9))))
        (gpu-prog-wait-ticket! e.prog tk) (gpu-prog-release-tickets! e.prog))
      (set! e.keg3-steps (fx+ e.keg3-steps 1))
      (%readback-frspec-result! e ms0))))

;; ---------------------------------------------------------------------------
;; 4. Entropy-Gated Multi-Branch Tree Proposer (`EntropyTreeGovernor.` + Maxwell Guard)
;; ---------------------------------------------------------------------------

(def (%pop-best-frontier frontier)
  (let lp ((xs frontier) (best #f) (rest '()))
    (if (null? xs)
      (values best rest)
      (let ((it (car xs)))
        (if (or (not best) (fl> (:- (car it) :flonum) (:- (car best) :flonum)))
          (lp (cdr xs) it (if best (cons best rest) rest))
          (lp (cdr xs) best (cons it rest)))))))

(def (%finalize-eagle-tree! (e : eagle-tree-draft-engine) (anchor-tok : :fixnum)
                            (h-bits : :flonum) pool out-toks out-pars
                            (cap : :fixnum) (n-steps : :fixnum))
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
                      (lambda (_B)
                        (fl/ (fl* e.ewma-draft-ms (exact->inexact (fxmax 1 n-steps))) t1-ms))))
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
           (%finalize-eagle-tree! e anchor-tok h-bits pool out-toks out-pars cap 1)))
        (else
         (let* ((r0     (eagle-engine-keg3-step! e anchor-tok 0 1 #t))
                (h-bits (eagle-frspec-step-result-h-bits r0))
                (toks0  (eagle-frspec-step-result-top-toks r0))
                (probs0 (eagle-frspec-step-result-top-probs r0)))
           (if (or (fl> h-bits 3.8) (fl< (f32vector-ref probs0 0) 0.20))
             (begin (set! e.throttled-steps (fx+ e.throttled-steps 1)) (values 1 1.0 h-bits))
             (let ((pool '()) (pool-n 0) (frontier '())
                   (max-exp (fxmin (fx- +eagle-state-pool-slots+ 2)
                                   (if (fl<= h-bits 2.2) (if (fx>= cap 8) 3 2) 1)))
                   (push-children! #f))
               (set! push-children!
                 (lambda (parent-cid parent-cp pslot depth toks probs)
                   (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                     (let* ((tk (u32vector-ref toks k)) (pr (f32vector-ref probs k))
                            (cp (fl* parent-cp pr)))
                       (when (and (fl> pr 0.05) (fl> cp 0.04))
                         (let ((cid pool-n))
                           (set! pool (cons (list parent-cid tk pr depth) pool))
                           (set! pool-n (fx+ pool-n 1))
                           (when (and (fl>= cp 0.14) (fx< depth 4))
                             (set! frontier (cons (list cp cid tk pslot depth) frontier)))))))))
               (push-children! -1 1.0 1 1 toks0 probs0)
               (let lp ((exp-i 0) (next-slot 2))
                 (if (or (fx>= exp-i max-exp) (fx>= next-slot +eagle-state-pool-slots+) (null? frontier))
                   (%finalize-eagle-tree! e anchor-tok h-bits (reverse pool) out-toks out-pars cap (fx+ 1 exp-i))
                   (let-values (((best rest) (%pop-best-frontier frontier)))
                     (set! frontier rest)
                     (let* ((cp (:- (car best) :flonum)) (cid (:- (cadr best) :fixnum))
                            (tk (:- (caddr best) :fixnum)) (pslot (:- (cadddr best) :fixnum))
                            (dep (:- (car (cddddr best)) :fixnum))
                            (rn (eagle-engine-keg3-step! e tk pslot next-slot #f)))
                       (push-children! cid cp next-slot (fx+ dep 1)
                                       (eagle-frspec-step-result-top-toks rn)
                                       (eagle-frspec-step-result-top-probs rn))
                       (lp (fx+ exp-i 1) (fx+ next-slot 1))))))))))))))

;; ---------------------------------------------------------------------------
;; 5. Offline Self-Distillation Trace Exporter & Bulk Tap/Embed Readers
;; ---------------------------------------------------------------------------

(def (eagle-engine-capture-trace-step! (eng : eagle-tree-draft-engine)
                                       (anchor-tok : :fixnum) (gold-tok : :fixnum)
                                       (row-idx : :fixnum := -1) (with-frspec? : :boolean := #t))
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (row  (if (fx>= row-idx 0) row-idx (if e.tap-hook-active? e.win-slot 0)))
           (boff (fx* (fx* row H) 4))
           (lo-b  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps)))
           (mid-b (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)))
           (hi-b  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps)))
           (h-lo (make-f32vector H 0.0)) (h-mid (make-f32vector H 0.0))
           (h-hi (make-f32vector H 0.0)) (lm-in (make-f32vector H 0.0))
           (sr   (and with-frspec? (eagle-engine-frspec-score! e))))
      (gpu-prog-read-f32! e.prog lo-b  boff h-lo  H)
      (gpu-prog-read-f32! e.prog mid-b boff h-mid H)
      (gpu-prog-read-f32! e.prog hi-b  boff h-hi  H)
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-lm-in-bid taps) boff lm-in H)
      `((anchor-tok . ,anchor-tok) (gold-tok . ,gold-tok)
        (h-bits . ,(if sr (eagle-frspec-step-result-h-bits sr) 0.0))
        (margin . ,(if sr (eagle-frspec-step-result-margin sr) 0.0))
        (h-lo . ,h-lo) (h-mid . ,h-mid) (h-hi . ,h-hi) (lm-in . ,lm-in)))))

(def (eagle-engine-read-tap-rows! (eng : eagle-tree-draft-engine) (n-rows : :fixnum))
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (nr (fxmax 1 (fxmin +eagle-max-tap-rows+ n-rows))) (cnt (fx* nr H))
           (lo-b  (if e.tap-hook-active? e.tap-lo-snap-bid  (eagle-hidden-taps-tap-lo-bid taps)))
           (mid-b (if e.tap-hook-active? e.tap-mid-snap-bid (eagle-hidden-taps-tap-mid-bid taps)))
           (hi-b  (if e.tap-hook-active? e.tap-hi-snap-bid  (eagle-hidden-taps-tap-hi-bid taps)))
           (h-lo (make-f32vector cnt 0.0)) (h-mid (make-f32vector cnt 0.0))
           (h-hi (make-f32vector cnt 0.0)) (lm-in (make-f32vector cnt 0.0)))
      (gpu-prog-read-f32! e.prog lo-b  0 h-lo  cnt)
      (gpu-prog-read-f32! e.prog mid-b 0 h-mid cnt)
      (gpu-prog-read-f32! e.prog hi-b  0 h-hi  cnt)
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-lm-in-bid taps) 0 lm-in cnt)
      (values h-lo h-mid h-hi lm-in))))

(def (eagle-engine-read-embed! (eng : eagle-tree-draft-engine) (tok-id : :fixnum) (out-f32 : :f32vector)) => :void
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps) (H (eagle-hidden-taps-hidden-dim taps))
           (dst  (if (fx>= e.tmp-emb-bid 0) e.tmp-emb-bid e.mixed-h-bid)))
      (pack-gpu-dispatch-256b!
        e.tape-2d 0 +dev-disp-tg+ e.p-embed (%cdiv H 256) 1 1 256 1 1
        `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev dst)))
        `((2 ,(u32s->u8v-le (list tok-id))) (3 ,(u32s->u8v-le (list H)))
          (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
          (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
      (let ((tk (gpu-prog-submit-tape! e.prog e.tape-2d 1)))
        (gpu-prog-wait-ticket! e.prog tk) (gpu-prog-release-tickets! e.prog))
      (gpu-prog-read-f32! e.prog dst 0 out-f32 H) (void))))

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
      (tap-hook-active? . ,e.tap-hook-active?) (tap-valid? . ,e.tap-valid?) (win-slot . ,e.win-slot)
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
