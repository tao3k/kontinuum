;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Endogenous Single-CB Tail-Fused `1-Layer EAGLE-3 + Zero-Copy 72 KiB 18K FR-Spec`
;;; Hidden-State Tree Draft Engine (`runtime/decode/eagle-tree-draft-engine.ss`,
;;; ADR-0246 Campaign 3, `REQ-SEB-6..8`).
;;;
;;; Architectural Guarantees:
;;;   - ZERO external co-resident draft model (strict `<= 110 MiB` unified-memory
;;;     ceiling enforced by `eagle-budget-admissible?` -> protects 16/32 GiB RAM).
;;;   - Zero-copy target LM-Head indexing via `<= 18,432` `u32` `frspec_ids`
;;;     (`73,728 B = 72 KiB`, `< 0.025%` of `OpenJEV-4B` LM-Head).
;;;   - GPU-side `mg_eagle_frspec_<dtype>_b1` + `mg_eagle_frspec_topk_entropy_b1`
;;;     returns ONLY `40 B` `(top4_toks, top4_probs, H_bits, top1_margin)` directly
;;;     feeding `EntropyTreeGovernor.` (Maxwell's Demon observer guard active!).
;;;   - Implements `SubMsDraftSlotIface` (`propose-lookahead!`, `observe-commit!`,
;;;     `reset-slot!`) plus direct multi-branch probability tree construction
;;;     and offline self-distillation `(h_lo, h_mid, h_hi, gold_tok)` trace export.
;;;   - Strictly ZERO C/FFI, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        "device-program.ss"
        "features/jacobi-lookahead/types.ss")

(export
  +eagle-max-extra-ram-bytes+
  +eagle-frspec-max-entries+
  +eagle-frspec-freq-cap+
  +eagle-frspec-ctx-cap+
  (struct-out eagle-hidden-taps)
  (struct-out eagle-frspec-step-result)
  (struct-out eagle-tree-draft-engine)
  eagle-budget-admissible?
  discover-eagle-hidden-taps
  eagle-build-frspec-ids-u32
  eagle-engine-create
  eagle-engine-update-frspec-context!
  eagle-engine-fuse-hidden!
  eagle-engine-frspec-score!
  eagle-engine-propose-tree!
  eagle-engine-capture-trace-step!
  eagle-engine-stats
  eagle-make-sub-ms-slot
  Eagle3FrSpecTreeEngine.)

(def +eagle-max-extra-ram-bytes+ 115343360) ;; 110 MiB hard unified-memory cap (`REQ-SEB-8`)
(def +eagle-frspec-max-entries+      18432) ;; 16,384 frequent + 2,048 live context (`72 KiB`)
(def +eagle-frspec-freq-cap+         16384)
(def +eagle-frspec-ctx-cap+           2048)

;; Wire dtype constants matching `device-program.ss` / GGUF
(def +eagle-dt-q4-0+ 2)
(def +eagle-dt-q8-0+ 8)
(def +eagle-dt-q6-k+ 14)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) => :flonum (fl* (time->seconds (current-time)) 1000.0))

;; ---------------------------------------------------------------------------
;; 1. Unified-Memory Headroom Guard & Model-Blind Hidden Tap Discovery
;; ---------------------------------------------------------------------------

(def (eagle-budget-admissible? (draft-weight-bytes : :fixnum)
                               (workspace-bytes : :fixnum := 262144)) => :boolean
  (and (fx>= draft-weight-bytes 0)
       (fx>= workspace-bytes 0)
       (<= (+ draft-weight-bytes workspace-bytes) +eagle-max-extra-ram-bytes+)))

(defstruct eagle-hidden-taps
  ((supported?   : :boolean)
   (vocab-size   : :fixnum)
   (hidden-dim   : :fixnum)
   (lm-wid       : :fixnum)
   (lm-in-bid    : :fixnum)
   (lm-dtype     : :fixnum)
   (lm-softcap   : :fixnum) ;; raw u32 bits of float softcap from LM_HEAD op
   (embed-wid    : :fixnum)
   (embed-out-bid : :fixnum)
   (n-layers     : :fixnum)
   (tap-lo-op    : :fixnum)
   (tap-lo-bid   : :fixnum)
   (tap-mid-op   : :fixnum)
   (tap-mid-bid  : :fixnum)
   (tap-hi-op    : :fixnum)
   (tap-hi-bid   : :fixnum))
  transparent: #t
  final: #t)

(def (%frspec-pso-name (dt : :fixnum))
  (cond ((fx= dt +eagle-dt-q4-0+) "mg_eagle_frspec_q4_0_b1")
        ((fx= dt +eagle-dt-q6-k+) "mg_eagle_frspec_q6_k_b1")
        ((fx= dt +eagle-dt-q8-0+) "mg_eagle_frspec_q8_0_b1")
        (else #f)))

;; Model-blind scan of compiled `gpu-program` to locate `(h_{L/3}, h_{2L/3}, h_L)`
;; residual taps, `EMBED`, and zero-copy target `W_lm` across any architecture.
(def (discover-eagle-hidden-taps prog) => eagle-hidden-taps
  (let* ((nops (gpu-prog-op-count prog))
         (v    (make-u32vector 40 0))
         (embed-wid -1) (embed-out -1)
         (lm-wid -1) (lm-in -1) (lm-dt -1) (lm-sc 0)
         (V 0) (H 0)
         (res-ops '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)))
        (cond
          ((fx= k +mg-op-embed+)
           (set! embed-wid (u32vector-ref v 9))
           (set! embed-out (u32vector-ref v 1))
           (when (fx= H 0) (set! H (u32vector-ref v 25))))
          ((fx= k +mg-op-lm-head-argmax+)
           (set! lm-wid (u32vector-ref v 9))
           (set! lm-in  (u32vector-ref v 1))
           (set! lm-dt  (u32vector-ref v 17))
           (set! V      (u32vector-ref v 25))
           (set! H      (u32vector-ref v 26))
           (set! lm-sc  (u32vector-ref v 33)))
          ((or (fx= k +mg-op-rmsnorm-add+)
               (fx= k +mg-op-merge-norm-scale+)
               (fx= k +mg-op-residual-add+)
               (fx= k +mg-op-hc-post-inject+))
           ;; Residual output buffer slot: `op[4]` for merge-norm-scale, `op[1]` for residual-add/rmsnorm-add
           (let ((out-b (cond ((fx= k +mg-op-merge-norm-scale+) (u32vector-ref v 4))
                              ((fx= k +mg-op-rmsnorm-add+)      (u32vector-ref v 2))
                              (else                              (u32vector-ref v 1)))))
             (when (and (fx>= out-b 0) (fx< out-b #x80000000))
               (set! res-ops (cons (cons i out-b) res-ops))))))))
    (let* ((ordered (reverse res-ops))
           (nr      (length ordered))
           (pick    (lambda (num den)
                      (if (fx= nr 0)
                        (cons -1 lm-in)
                        (list-ref ordered (fxmin (fx- nr 1) (fxquotient (fx* nr num) den))))))
           (lo  (pick 1 3))
           (mid (pick 2 3))
           (hi  (if (fx> nr 0) (list-ref ordered (fx- nr 1)) (cons (fxmax 0 (fx- nops 2)) lm-in)))
           (ok? (and (fx>= lm-wid 0) (fx>= lm-in 0) (fx> V 0) (fx> H 0)
                     (and (%frspec-pso-name lm-dt) #t))))
      (make-eagle-hidden-taps
        ok? V H lm-wid lm-in lm-dt lm-sc embed-wid embed-out
        (fxmax 1 (fxquotient nr 2))
        (car lo) (cdr lo) (car mid) (cdr mid) (car hi) (cdr hi)))))

;; ---------------------------------------------------------------------------
;; 2. Zero-Copy `72 KiB` `18K FR-Spec` Shortlist Builder (`REQ-SEB-7`)
;; ---------------------------------------------------------------------------

;; Build a deduplicated `u32vector` of at most `max-k <= 18,432` token IDs:
;;   1. Up to `2,048` most-recent unique live prompt/turn tokens (`ctx-toks`);
;;   2. Filled to `max-k` with lowest-BPE-rank frequent tokens `0 .. V-1`.
;; Returns `(values ids-u32 count)`.
(def (eagle-build-frspec-ids-u32 (vocab-size : :fixnum)
                                 (ctx-toks : :t := '())
                                 (max-k : :fixnum := +eagle-frspec-max-entries+))
  (let* ((cap  (fxmin vocab-size (fxmin max-k +eagle-frspec-max-entries+)))
         (out  (make-u32vector cap 0))
         (seen (make-hash-table-eqv))
         (n    0)
         (push! (lambda (tid)
                  (when (and (fx< n cap) (fx>= tid 0) (fx< tid vocab-size)
                             (not (hash-get seen tid)))
                    (hash-put! seen tid #t)
                    (u32vector-set! out n tid)
                    (set! n (fx+ n 1))))))
    ;; 1. Most-recent-first unique live context tokens (up to `+eagle-frspec-ctx-cap+`)
    (cond
      ((s32vector? ctx-toks)
       (let* ((len (s32vector-length ctx-toks))
              (lo  (fxmax 0 (fx- len (fx* +eagle-frspec-ctx-cap+ 4)))))
         (let lp ((i (fx- len 1)))
           (when (and (fx>= i lo) (fx< n +eagle-frspec-ctx-cap+))
             (push! (s32vector-ref ctx-toks i))
             (lp (fx- i 1))))))
      ((pair? ctx-toks)
       (let ((rev (reverse ctx-toks)))
         (let lp ((xs rev))
           (when (and (pair? xs) (fx< n +eagle-frspec-ctx-cap+))
             (push! (:- (car xs) :fixnum))
             (lp (cdr xs)))))))
    ;; 2. Fill remainder with lowest-BPE-rank frequent vocabulary tokens
    (let lp ((tid 0))
      (when (and (fx< n cap) (fx< tid vocab-size))
        (push! tid)
        (lp (fx+ tid 1))))
    (values out n)))

;; ---------------------------------------------------------------------------
;; 3. Endogenous `Eagle3FrSpecTreeEngine.` Runtime Structure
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
   (has-weights?     : :boolean) ;; `#t` when calibrated 1-layer EAGLE-3 weights are loaded
   (weight-bytes     : :fixnum)
   (workspace-bytes  : :fixnum)
   ;; Cold-arena GPU buffers (`storage-kind = 0`)
   (frspec-ids-bid   : :fixnum)  ;; `<= 73,728 B` (`18,432 x u32`)
   (frspec-k         : :fixnum)
   (logits-bid       : :fixnum)  ;; `<= 73,728 B` (`18,432 x f32`, L2-resident!)
   (out-toks-bid     : :fixnum)  ;; `16 B` (`4 x u32`)
   (out-meta-bid     : :fixnum)  ;; `24 B` (`6 x f32`: `p0..p3, H_bits, margin`)
   (fused-3h-bid     : :fixnum)  ;; `3 * H * 4 B` (`~30..45 KiB`)
   (mixed-h-bid      : :fixnum)  ;; `H * 4 B` (`~10..15 KiB`)
   (gates4-bid       : :fixnum)  ;; `4 * H * 4 B` (`~40..60 KiB`)
   ;; Pre-resolved PSOs
   (p-concat         : :fixnum)
   (p-mix            : :fixnum)
   (p-frspec         : :fixnum)
   (p-topk-ent       : :fixnum)
   ;; Reusable host readback buffers (`40 B` total!) & dispatch tape
   (rb-toks-u32      : :u32vector)
   (rb-meta-f32      : :f32vector)
   (tape-2d          : :u8vector)
   ;; Live Maxwell's Demon observer & draft telemetry
   (frspec-calls     : :fixnum)
   (tree-proposals   : :fixnum)
   (throttled-steps  : :fixnum)
   (ewma-draft-ms    : :flonum)
   (last-h-bits      : :flonum)
   (last-margin      : :flonum))
  transparent: #t
  final: #t)

;; Create an `eagle-tree-draft-engine` attached to `prog` (`0` copy of target `W_lm`!).
(def (eagle-engine-create prog
                          governor:     (gov #f)
                          ctx-toks:     (ctx-toks '())
                          max-frspec-k: (max-k : :fixnum := +eagle-frspec-max-entries+)
                          weight-bytes: (weight-bytes : :fixnum := 0))
  (let* ((taps (discover-eagle-hidden-taps prog))
         (g    (or gov (create-entropy-tree-governor))))
    (if (not (eagle-hidden-taps-supported? taps))
      #f
      (let* ((H     (eagle-hidden-taps-hidden-dim taps))
             (V     (eagle-hidden-taps-vocab-size taps))
             (p-fr  (%pso1 prog (%frspec-pso-name (eagle-hidden-taps-lm-dtype taps))))
             (p-red (%pso1 prog "mg_eagle_frspec_topk_entropy_b1"))
             (p-cat (%pso1 prog "mg_eagle_concat_norm_b1"))
             (p-mix (%pso1 prog "mg_eagle_fuse_mix_b1"))
             (ws-bytes (+ (* max-k 8) 40 (* H 32))))
        (if (or (fx< p-fr 0) (fx< p-red 0)
                (not (eagle-budget-admissible? weight-bytes ws-bytes)))
          #f
          (let-values (((ids-u32 k-fr) (eagle-build-frspec-ids-u32 V ctx-toks max-k)))
            (let* ((b-ids  (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 1 max-k) 4) 0))
                   (b-log  (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 1 max-k) 4) 0))
                   (b-tok  (gpu-prog-alloc-raw-buf! prog 16 0))
                   (b-meta (gpu-prog-alloc-raw-buf! prog 24 0))
                   (b-3h   (gpu-prog-alloc-raw-buf! prog (fx* (fx* H 3) 4) 0))
                   (b-mh   (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                   (b-g4   (gpu-prog-alloc-raw-buf! prog (fx* (fx* H 4) 4) 0)))
              (when (fx>= b-ids 0)
                (gpu-prog-write-u32! prog b-ids 0 ids-u32 k-fr))
              ;; Initialize default 4-way gates `[0.15, 0.25, 0.60, 0.0]` (`h_hi`-dominant)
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
                b-ids k-fr b-log b-tok b-meta b-3h b-mh b-g4
                p-cat p-mix p-fr p-red
                (make-u32vector 4 0) (make-f32vector 6 0.0)
                (make-u8vector (fx* 2 +dev-disp-bytes+) 0)
                0 0 0 0.45 2.5 0.0))))))))

;; Refresh `frspec_ids` (`<= 72 KiB`) with new live turn/prompt tokens.
(def (eagle-engine-update-frspec-context! (eng : eagle-tree-draft-engine) ctx-toks) => :fixnum
  (using (e eng :- eagle-tree-draft-engine)
    (let-values (((ids-u32 k-fr)
                  (eagle-build-frspec-ids-u32
                    (eagle-hidden-taps-vocab-size e.taps) ctx-toks +eagle-frspec-max-entries+)))
      (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 ids-u32 k-fr)
      (set! e.frspec-k k-fr)
      k-fr)))

;; Fuse 3-depth target hidden taps `(h_lo, h_mid, h_hi)` on GPU (`mg_eagle_concat_norm_b1`).
(def (eagle-engine-fuse-hidden! (eng : eagle-tree-draft-engine)
                                (eps : :flonum := 1e-6)) => :flonum
  (using (e eng :- eagle-tree-draft-engine)
    (if (fx< e.p-concat 0)
      0.0
      (let* ((t0 (eagle-hidden-taps-hidden-dim e.taps))
             (lo (eagle-hidden-taps-tap-lo-bid e.taps))
             (md (eagle-hidden-taps-tap-mid-bid e.taps))
             (hi (eagle-hidden-taps-tap-hi-bid e.taps))
             (ms0 (%now-ms)))
        (pack-gpu-dispatch-256b!
          e.tape-2d 0 +dev-disp-tg+ e.p-concat 1 1 1 256 1 1
          `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev e.fused-3h-bid)))
          `((4 ,(u32s->u8v-le (list t0))) (5 ,(f32->u8v-le eps))))
        (let ((tk (gpu-prog-submit-tape! e.prog e.tape-2d 1)))
          (gpu-prog-wait-ticket! e.prog tk)
          (gpu-prog-release-tickets! e.prog)
          (flmax 0.001 (fl- (%now-ms) ms0)))))))

;; Execute ONE zero-copy `18K FR-Spec` Top-4 + exact GPU Shannon entropy `H_bits` step
;; (`mg_eagle_frspec_<dtype>_b1` -> `mg_eagle_frspec_topk_entropy_b1`, `40 B` readback!).
(def (eagle-engine-frspec-score! (eng : eagle-tree-draft-engine)
                                 (hidden-bid : :fixnum := -1)
                                 (inv-temp : :flonum := 1.0)) => eagle-frspec-step-result
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps  e.taps)
           (hbid  (if (fx>= hidden-bid 0) hidden-bid (eagle-hidden-taps-lm-in-bid taps)))
           (H     (eagle-hidden-taps-hidden-dim taps))
           (k-fr  e.frspec-k)
           (gx    (%cdiv k-fr 4))
           (ms0   (%now-ms)))
      (pack-gpu-dispatch-256b!
        e.tape-2d 0 +dev-disp-tg+ e.p-frspec gx 1 1 128 1 1
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps)))
          (1 ,(%h-dev hbid))
          (2 ,(%h-dev e.frspec-ids-bid))
          (3 ,(%h-dev e.logits-bid)))
        `((4 ,(u32s->u8v-le (list k-fr)))
          (5 ,(u32s->u8v-le (list H)))
          (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
      (pack-gpu-dispatch-256b!
        e.tape-2d 1 +dev-disp-tg+ e.p-topk-ent 1 1 1 256 1 1
        `((0 ,(%h-dev e.logits-bid))
          (1 ,(%h-dev e.frspec-ids-bid))
          (2 ,(%h-dev e.out-toks-bid))
          (3 ,(%h-dev e.out-meta-bid)))
        `((4 ,(u32s->u8v-le (list k-fr)))
          (5 ,(f32->u8v-le inv-temp))))
      (let ((tk (gpu-prog-submit-tape! e.prog e.tape-2d 2)))
        (gpu-prog-wait-ticket! e.prog tk)
        (gpu-prog-release-tickets! e.prog))
      ;; Read back ONLY `40 B` (`16 B` top-4 toks + `24 B` probs/H_bits/margin)!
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
        (set! e.last-h-bits h-bits)
        (set! e.last-margin margin)
        (make-eagle-frspec-step-result toks probs h-bits margin dt-ms)))))

;; ---------------------------------------------------------------------------
;; 4. Entropy-Gated Multi-Branch Tree Proposer (`EntropyTreeGovernor.` + Maxwell Guard)
;; ---------------------------------------------------------------------------

;; Build a topologically-sorted candidate tree `(out-toks, out-pars)` from root
;; `anchor-tok` using `(candidates-fn parent-tok depth)` or live `FR-Spec` GPU step.
;; Enforces:
;;   - `Tier-3` (`H_bits > 3.8`) -> returns `1` immediately (ZERO verify tax!)
;;   - Maxwell's Demon Observer Cost Guard (`REQ-SEB-6`) -> throttles if observer
;;     overhead fails the thermodynamic ROI bound!
;; Returns `(values n-nodes expected-len h-bits)`.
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
      (if (or (fx<= cap 1) (and (not e.has-weights?) (not expand-fn)))
        (values 1 1.0 e.last-h-bits)
        (let* ((step0  (if expand-fn
                         (expand-fn anchor-tok 0)
                         (let ((r (eagle-engine-frspec-score! e)))
                           (list (eagle-frspec-step-result-h-bits r)
                                 (let lp ((k 0) (acc '()))
                                   (if (fx>= k 4) (reverse acc)
                                     (lp (fx+ k 1)
                                         (cons (cons (u32vector-ref (eagle-frspec-step-result-top-toks r) k)
                                                     (f32vector-ref (eagle-frspec-step-result-top-probs r) k))
                                               acc))))))))
               (h-bits  (:- (car step0) :flonum))
               (cands0  (cadr step0))
               (out-pis (make-f32vector cap 0.0))
               (pool
                 (let lp ((xs cands0) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let* ((it (car xs))
                            (tk (:- (car it) :fixnum))
                            (pr (:- (cdr it) :flonum)))
                       (if (fl> pr 0.05)
                         (lp (cdr xs) (cons (list -1 tk pr 1) acc))
                         (lp (cdr xs) acc)))))))
          (let-values (((built-n _el0 _br0)
                        (entropy-build-optimal-tree!
                          anchor-tok pool cap
                          (entropy-tree-governor-kappa-ewma e.governor)
                          (entropy-tree-governor-moe-lambda e.governor)
                          out-toks out-pars out-pis)))
            (let* ((t1-ms (flmax 1.0 (entropy-tree-governor-t1-ms-ewma e.governor)))
                   (dec   (entropy-governor-select-width
                            e.governor h-bits out-pis built-n cap
                            (lambda (B)
                              (fl/ (fl* e.ewma-draft-ms
                                        (exact->inexact (fxmax 1 (fxquotient B 2))))
                                   t1-ms))))
                   (chosen (entropy-width-decision-chosen-width dec))
                   (exp-l  (entropy-width-decision-expected-l dec)))
              (if (fx<= chosen 1)
                (begin
                  (set! e.throttled-steps (fx+ e.throttled-steps 1))
                  (values 1 1.0 h-bits))
                (begin
                  (set! e.tree-proposals (fx+ e.tree-proposals 1))
                  (values chosen exp-l h-bits))))))))))

;; ---------------------------------------------------------------------------
;; 5. Offline Self-Distillation Trace Exporter (`(h_lo, h_mid, h_hi, gold_tok)`)
;; ---------------------------------------------------------------------------

;; Capture ONE live `(anchor_tok, gold_tok, H_bits, margin, h_lo, h_mid, h_hi)`
;; distillation record directly from GPU hidden taps on any target model.
(def (eagle-engine-capture-trace-step! (eng : eagle-tree-draft-engine)
                                       (anchor-tok : :fixnum)
                                       (gold-tok : :fixnum))
  (using (e eng :- eagle-tree-draft-engine)
    (let* ((taps e.taps)
           (H    (eagle-hidden-taps-hidden-dim taps))
           (h-lo  (make-f32vector H 0.0))
           (h-mid (make-f32vector H 0.0))
           (h-hi  (make-f32vector H 0.0))
           (sr    (eagle-engine-frspec-score! e)))
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-tap-lo-bid taps)  0 h-lo H)
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-tap-mid-bid taps) 0 h-mid H)
      (gpu-prog-read-f32! e.prog (eagle-hidden-taps-tap-hi-bid taps)  0 h-hi H)
      `((anchor-tok . ,anchor-tok)
        (gold-tok   . ,gold-tok)
        (h-bits     . ,(eagle-frspec-step-result-h-bits sr))
        (margin     . ,(eagle-frspec-step-result-margin sr))
        (h-lo       . ,h-lo)
        (h-mid      . ,h-mid)
        (h-hi       . ,h-hi)))))

;; ---------------------------------------------------------------------------
;; 6. `SubMsDraftSlotIface` Adapter & POO Prototype
;; ---------------------------------------------------------------------------

(defstruct eagle-sub-ms-slot
  ((engine     : eagle-tree-draft-engine)
   (expand-fn  : :t)
   (tmp-toks   : :s32vector)
   (tmp-pars   : :s32vector))
  transparent: #t
  final: #t)

(implement SubMsDraftSlotIface eagle-sub-ms-slot
  (propose-lookahead!
    (lambda (self anchor-tok out-toks max-j)
      (using (s self :- eagle-sub-ms-slot)
        (let-values (((n-nodes _el _hb)
                      (eagle-engine-propose-tree!
                        s.engine anchor-tok s.tmp-toks s.tmp-pars
                        (fxmin 8 (fx+ 1 max-j)) s.expand-fn)))
          (let ((k (fxmin max-j (fxmax 0 (fx- n-nodes 1)))))
            (do ((i 0 (fx+ i 1))) ((fx>= i k) k)
              (s32vector-set! out-toks i (s32vector-ref s.tmp-toks (fx+ i 1)))))))))
  (observe-commit!
    (lambda (_self _committed-toks _committed-len) (void)))
  (reset-slot!
    (lambda (_self) (void))))

(def (eagle-make-sub-ms-slot (eng : eagle-tree-draft-engine) (expand-fn : :t := #f))
  (SubMsDraftSlotIface
    (make-eagle-sub-ms-slot eng expand-fn (make-s32vector 16 0) (make-s32vector 16 -1))))

(def (eagle-engine-stats (eng : eagle-tree-draft-engine)) => :list
  (using (e eng :- eagle-tree-draft-engine)
    `((supported?      . ,(eagle-hidden-taps-supported? e.taps))
      (has-weights?    . ,e.has-weights?)
      (frspec-k        . ,e.frspec-k)
      (frspec-kb       . ,(fl/ (exact->inexact (fx* e.frspec-k 4)) 1024.0))
      (extra-ram-mb    . ,(fl/ (exact->inexact (+ e.weight-bytes e.workspace-bytes)) 1048576.0))
      (frspec-calls    . ,e.frspec-calls)
      (tree-proposals  . ,e.tree-proposals)
      (throttled-steps . ,e.throttled-steps)
      (ewma-draft-ms   . ,e.ewma-draft-ms)
      (last-h-bits     . ,e.last-h-bits)
      (last-margin     . ,e.last-margin))))

(.def (Eagle3FrSpecTreeEngine. self [AlgorithmEngineBase.])
  feature-name:        'eagle-frspec-hidden-tree-drafter
  implementation-name: 'single-cb-tail-fused-1layer-eagle-zero-copy-18k-frspec
  zero-ulp-exact?:     #t
  max-extra-ram-bytes: +eagle-max-extra-ram-bytes+
  frspec-max-entries:  +eagle-frspec-max-entries+
  budget-admissible?:  eagle-budget-admissible?
  discover-taps:       discover-eagle-hidden-taps
  create:              eagle-engine-create
  frspec-score!:       eagle-engine-frspec-score!
  propose-tree!:       eagle-engine-propose-tree!
  capture-trace-step!: eagle-engine-capture-trace-step!
  make-sub-ms-slot:    eagle-make-sub-ms-slot
  stats:               eagle-engine-stats)
