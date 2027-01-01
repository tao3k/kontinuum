;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plan-Admission Predicates, Superblock Cache Resolution & Compile-Only
;;; Prewarm Helpers for `expert-slab-split-ind`
;;; (`runtime/wavefront/expert-slab-split-ind-ops.ss`).

(import :std/sync/concurrent
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 split-ind-batch-cold-compile-observed?
                 split-ind-root-row)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-lmhead-row-offset)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss"
        "./expert-slab-split-ind-core.ss"
        "./expert-slab-split-ind-assemble.ss")

(export
  +split-ind-sb-slot-clones+
  split-ind-plan-admit-floor
  split-ind-plan-row-admitted?
  split-ind-plan-resume-admissible?
  split-ind-plan-select-non-t1
  split-ind-suffix-slice-nd
  split-ind-short-prompt-gg-admissible?
  split-ind-full-1cb-batch-admissible?
  %split-ind-resolve-cached-sb!
  expert-slab-split-ind-prewarm-sb-cache!)

(declare (block) (standard-bindings) (extended-bindings))

(def +split-ind-sb-slot-clones+ (make-concurrent-table 16 eq? eq?-hash))

(def (split-ind-plan-admit-floor (is-root? : :boolean) (fl : :fixnum)) => :fixnum
  (cond
    ((fx>= fl 52429) fl)
    (is-root?        fl)
    (else            (fxarithmetic-shift-right fl 1))))

;; Pure Lean-bound bit-exact `mg_moe_split_ind_plan` row admission predicate
;; (`monotonePlanRowAdmitted` in `CoupledRateDistortionPhaseTransitionLaw.lean`).
(def (split-ind-plan-row-admitted?
       (is-root? : :boolean) (fl : :fixnum) (k-min : :fixnum)
       (top1-res? : :boolean) (res-k : :fixnum)
       (tot-w : :flonum) (res-w : :flonum)) => :boolean
  (if (fx>= fl 65536)
    (and (fl> tot-w 0.0) (fl>= res-w (fl* tot-w 0.999999)))
    (let* ((fl-admit (split-ind-plan-admit-floor is-root? fl))
           (k-admit  (if is-root? k-min (if (fx>= fl 52429) k-min 1)))
           (k-no-t1  (fxmax k-admit 3))
           (t1-ok?   (if is-root? top1-res? #t))
           (no-t1-fl (fxmin 39322 (fx+ fl 3277)))
           (bkl-mass (and (fx< fl 42598) (fx>= res-k k-no-t1) (fx> res-k 0) (fl> tot-w 0.0)
                          (fl>= (fl* res-w 65536.0) (fl* tot-w (exact->inexact no-t1-fl))))))
      (or (and (not is-root?) (fx< fl 52429) (fx>= res-k 1))
          bkl-mass
          (and t1-ok? (fx>= res-k k-admit) (fx> res-k 0) (fl> tot-w 0.0)
               (fl>= (fl* res-w 65536.0) (fl* tot-w (exact->inexact fl-admit))))))))

;; Pure Lean-bound Single-CB In-Place `Plan(m)` Miss-Resume guard (`inPlaceResumeAdmissible`).
(def (split-ind-plan-resume-admissible?
       (ig-used? : :boolean) (cmp-used? : :boolean) (conc-used? : :boolean)
       (mk : :fixnum) (last-resumed : :fixnum)
       (plan-rec : :fixnum) (nA : :fixnum)
       (need-non-t1 : :fixnum) (stage-cap : :fixnum)) => :boolean
  (and ig-used? cmp-used? (not conc-used?)
       (not (fx= mk last-resumed))
       (fx>= plan-rec 2) (fx< plan-rec nA)
       (fx> need-non-t1 0) (fx<= need-non-t1 stage-cap)))

;; Select the minimal deduped list of non-resident experts required across rows `0 .. B-1`
;; so `mg_moe_split_ind_plan` admits layer `m` with `miss_flag = 0` on in-place resume.
;; Accounts for BOTH Tier-1 (`e2s`) AND already-bound Tier-2 ring slots (`t2-rlayer`/`t2-reid`),
;; matching GPU `e2addr[li][e] != 0` 1-to-1 and avoiding redundant re-staging.
(def (split-ind-plan-select-non-t1
       (B : :fixnum) (K : :fixnum) (E : :fixnum) (root-b : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (k-min : :fixnum)
       (ids : :u32vector) (ws : :f32vector) (e2s : :s32vector)
       (t2-rlayer #f) (t2-reid #f) (layer-idx : :fixnum := -1)
       (prefix-50pct? : :boolean := #f)
       (surge-lookup-fn #f)) => :list
  (let* ((e2s-len (s32vector-length e2s))
         (in-t2   (make-u8vector (fxmax 1 E) 0))
         (picked  (make-u8vector (fxmax 1 E) 0))
         (acc     '()))
    (when (and (s32vector? t2-rlayer) (s32vector? t2-reid) (fx>= layer-idx 0))
      (let* ((rl (:- t2-rlayer :s32vector))
             (re (:- t2-reid :s32vector))
             (sc (fxmin (s32vector-length rl) (s32vector-length re))))
        (do ((s 0 (fx+ s 1))) ((fx>= s sc))
          (when (fx= (s32vector-ref rl s) layer-idx)
            (let ((eid (s32vector-ref re s)))
              (when (and (fx>= eid 0) (fx< eid E))
                (u8vector-set! in-t2 eid 1)))))))
    (let ((is-res? (lambda (e)
                     (and (fx>= e 0) (fx< e E)
                          (ewm.sso-split-surge-expert-resident?
                            (and (fx< e e2s-len) (fx>= (s32vector-ref e2s e) 0))
                            (and surge-lookup-fn (fx>= layer-idx 0)
                                 (fx>= (:- (surge-lookup-fn layer-idx e) :fixnum) 0))
                            (not (fx= (u8vector-ref in-t2 e) 0))))))
          (add!    (lambda (e)
                     (when (and (fx>= e 0) (fx< e E)
                                (not (and (fx< e e2s-len) (fx>= (s32vector-ref e2s e) 0)))
                                (not (and surge-lookup-fn (fx>= layer-idx 0)
                                          (fx>= (:- (surge-lookup-fn layer-idx e) :fixnum) 0)))
                                (fx= (u8vector-ref in-t2 e) 0)
                                (fx= (u8vector-ref picked e) 0))
                       (u8vector-set! picked e 1)
                       (set! acc (cons e acc))))))
      (do ((b 0 (fx+ b 1))) ((fx>= b B) (reverse acc))
        (let* ((base     (fx* b K))
               (is-root? (fx= b root-b))
               (fl       (if is-root? fl-root fl-spec))
               (tot-w    0.0) (res-w 0.0) (res-k 0)
               (t1-e     -1) (t1-w -1.0) (t1-res? #f))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let ((w (f32vector-ref ws (fx+ base k))))
              (when (and (flfinite? w) (fl> w 0.0))
                (let* ((e (u32vector-ref ids (fx+ base k)))
                       (r? (and (fx>= e 0) (fx< e E) (or (is-res? e) (not (fx= (u8vector-ref picked e) 0))))))
                  (set! tot-w (fl+ tot-w w))
                  (when (fl> w t1-w) (set! t1-w w) (set! t1-e e) (set! t1-res? r?))
                  (when r? (set! res-k (fx+ res-k 1)) (set! res-w (fl+ res-w w)))))))
          (let ((row-ok?
                  (lambda (t1r? rk rw)
                    (if (and prefix-50pct? (not is-root?) (fx< fl 52429))
                      (and (fx>= rk 2) (fl> tot-w 0.0)
                           (fl>= (fl* rw 65536.0) (fl* tot-w 32768.0)))
                      (split-ind-plan-row-admitted? is-root? fl k-min t1r? rk tot-w rw)))))
            (cond
              ((fx>= fl 65536)
               (do ((k 0 (fx+ k 1))) ((fx>= k K))
                 (let ((w (f32vector-ref ws (fx+ base k))))
                   (when (and (flfinite? w) (fl> w 0.0))
                     (add! (u32vector-ref ids (fx+ base k)))))))
              ((not (row-ok? t1-res? res-k res-w))
               (when (and is-root? (not t1-res?) (fx>= t1-e 0) (fx< t1-e E))
                 (add! t1-e)
                 (set! t1-res? #t)
                 (set! res-k (fx+ res-k 1))
                 (set! res-w (fl+ res-w t1-w)))
               (let lp ()
                 (unless (row-ok? t1-res? res-k res-w)
                   (let ((be -1) (bw -1.0))
                     (do ((k 0 (fx+ k 1))) ((fx>= k K))
                       (let ((w (f32vector-ref ws (fx+ base k))))
                         (when (and (flfinite? w) (fl> w bw))
                           (let ((e (u32vector-ref ids (fx+ base k))))
                             (when (and (fx>= e 0) (fx< e E)
                                        (not (is-res? e))
                                        (fx= (u8vector-ref picked e) 0))
                               (set! bw w) (set! be e))))))
                     (when (fx>= be 0)
                       (add! be)
                       (set! res-k (fx+ res-k 1))
                       (set! res-w (fl+ res-w bw))
                       (lp)))))))))))))

;; Pure Lean-bound O(1) suffix-slice dispatch count (`split_ind_suffix_slice_bounds_sound`).
(def (split-ind-suffix-slice-nd (sd : :fixnum) (nA : :fixnum)) => :fixnum
  (if (and (fx>= sd 1) (fx< sd nA)) (fx+ 1 (fx- nA sd)) 0))

;; Pure Lean-bound 1-CB Grouped-GEMM short-prompt admission (`shortPromptGg1CbAdmissible`).
(def (split-ind-short-prompt-gg-admissible?
       (B : :fixnum) (pos0 : :fixnum) (cap : :fixnum) (live-hot : :fixnum) (res-floor-q16 : :fixnum)
       (gg-ready? : :boolean) (ig-ready? : :boolean) (shortlist-len : :fixnum)) => :boolean
  (and (fx>= B 9)
       (fx<= B 64)
       gg-ready?
       (fx< res-floor-q16 52429)
       (or (fx> shortlist-len 0)
           (and (fx= pos0 0)
                (fx< B 64)
                ig-ready?
                (fx> cap 0)
                (fx>= (fx* live-hot 100) (fx* cap 50))))))

;; Pure Lean-bound full-layer 1-CB batch gate (`split_ind_full_1cb_batch_residency_gated`).
(def (split-ind-full-1cb-batch-admissible?
       (B : :fixnum) (res-floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum) (consec-clean : :fixnum)) => :boolean
  (and (fx> B 1) (fx< res-floor-q16 65536)
       (or (and (fx> E 0) (fx>= (fx* (fxmax 0 cap) 100) (fx* E 75)))
           (fx>= consec-clean 1))))

(def (%split-ind-resolve-cached-sb!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum) (root-b : :fixnum)
       (save-r : :fixnum) (gdn-ro : :fixnum) (comp? : :boolean) (sl-len : :fixnum) (cm0 : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (let* ((rev (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                   (object-state-revision (graph-tape-encoder-tape-state enc)))))
    (when (or (not (eq? enc (expert-slab-split-ind-table-sb-cache-enc tbl)))
              (not (fx= rev (expert-slab-split-ind-table-sb-cache-rev tbl))))
      (hash-clear! (expert-slab-split-ind-table-sb-cache tbl))
      (set! (expert-slab-split-ind-table-sb-cache-enc tbl) enc)
      (set! (expert-slab-split-ind-table-sb-cache-rev tbl) rev))
    (let* ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
           (rb-fn (graph-tape-encoder-runtime-bufs-fn enc)) (rb (and rb-fn (rb-fn)))
           (rb-at (lambda (i) (if (and (vector? rb) (fx> (vector-length rb) i)) (vector-ref rb i) -1)))
           (lm-t (if blk-lm? (fp-lmhead-row-offset B) 0))
           ;; Track all 4 stage-slot runtime buffers (`toks`, `plan`, `moe-tmp`, `oopp`).
           (slot-rbs (list (rb-at 0) (rb-at 1) (rb-at 3) (rb-at 8)))
           (skey (list s e B blk-lo blk-hi blk-lm? lm-t akb root-b save-r gdn-ro comp?
                       (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                       (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)))
           (key (cons slot-rbs skey)) (bkey (cons 'slot-base skey))
           (ht (expert-slab-split-ind-table-sb-cache tbl))
           (ent (or (hash-get ht key)
                    (let* ((base (hash-get ht bkey))
                           (swaps (and (vector? base) (build-slot-rebind-pairs (vector-ref base 0) slot-rbs %h-dev))))
                      (and swaps
                           (let* ((be (vector-ref base 1)) (nC (vector-ref be 1))
                                  (uC (clone-raw-tape-u8-rebind-handles (vector-ref be 0) nC swaps))
                                  (ce (vector uC nC (vector-ref be 2) (vector-ref be 3) (vector-ref be 4)
                                              (vector-ref be 5) (vector-ref be 6) (vector-ref be 7) (vector-ref be 8) (vector-ref be 9))))
                             (hash-put! ht key ce)
                             (concurrent-table-set! +split-ind-sb-slot-clones+ tbl
                               (fx+ (:- (concurrent-table-ref +split-ind-sb-slot-clones+ tbl 0) :fixnum) 1))
                             ce))))))
      (if ent
        (let ((u (vector-ref ent 0)) (n (vector-ref ent 1)) (sdv (vector-ref ent 4))
              (su (vector-ref ent 7)) (cc (vector-ref ent 8)) (cm (vector-ref ent 9)))
          (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
          (%patch-sb-floors! u (vector-ref ent 5) (vector-ref ent 6)
            (expert-slab-split-ind-table-top-k tbl) sl-len fl-root-q16 fl-spec-q16 kmin-root
            (and cm #t) (if (fx> B 1) (fxmax 0 (fxmin 255 (current-split-ind-sc3-ucap))) 0))
          (if (or (not comp?) (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
            (values #t u n (vector s u n sdv (if (u32vector? su) (u32vector-length su) 0) cc cm (vector-ref ent 5)) su cc cm)
            (let-values (((og u2 n2 _p0 _p1 _ok _sd _fl _ug su2 cc2 cm2)
                          (%assemble-sb! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b
                            lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                            lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
              (values og u2 n2 #f su2 cc2 cm2))))
        (let-values (((og tA nA p0v p1v ok-tpl? sdv flv ugg? su cc cm)
                      (%assemble-sb! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b
                        lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                        lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
          (if (and og ok-tpl? (or (not comp?) (graph-tape-patch-oopp-kv-pos! enc tA p0v p1v)))
            (let* ((uA (make-u8vector (fx* (fx+ nA 32) +dev-disp-bytes+) 0))
                   (ce (vector uA nA p0v p1v sdv flv ugg? su cc cm)))
              (subu8vector-move! tA 0 (fx* nA +dev-disp-bytes+) uA 0)
              (hash-put! ht key ce)
              (unless (hash-get ht bkey) (hash-put! ht bkey (vector slot-rbs ce)))
              (when (split-ind-batch-cold-compile-observed? B og #t cm0 (graph-tape-encoder-cache-misses enc))
                (set! (expert-slab-split-ind-table-batch-sb-compiles tbl) (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
              (set! (graph-tape-encoder-cache-misses enc) (fx+ (graph-tape-encoder-cache-misses enc) 1))
              (values #t uA nA (vector s uA nA sdv (if (u32vector? su) (u32vector-length su) 0) cc cm flv) su cc cm))
            (begin
              (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                (set! (expert-slab-split-ind-table-batch-sb-compiles tbl) (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
              (values og tA nA #f su cc cm))))))))

;; Compile-only Over-RAM Split-Ind `sb-cache` prewarm (`stage-slot 0` compile + O(nd) `0 -> 1` clone, 0 GPU submits).
(def (expert-slab-split-ind-prewarm-sb-cache!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder) (lvec : :vector)
       (widths : :list) (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean)
       (akb : :fixnum) (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :fixnum
  (let* ((nl (vector-length lvec)) (max-b (expert-slab-split-ind-table-max-ind-b tbl))
         (old-s (:- (gpu-program-stage-slot prog) :fixnum)) (warmed 0))
    (if (or (expert-slab-split-ind-table-closed? tbl) (fx<= nl 0)) 0
      (dynamic-wind void
        (lambda ()
          (let* ((ws (graph-tape-encoder-ws4 enc)) (_ ((graph-tape-encoder-wave-state-fn enc) ws))
                 (save-r (u32vector-ref ws 0)) (gdn-ro (u32vector-ref ws 1))
                 (sl-len (graph-tape-encoder-shortlist-len enc)) (comp? (graph-tape-oopp-compacted? enc)))
            (for-each
              (lambda (bw)
                (when (and (fixnum? bw) (fx>= bw 1) (fx<= bw max-b)
                           (or (not (expert-slab-split-ind-table-has-recurrent? tbl))
                               (fx= bw 1) (fx> gdn-ro 0)
                               (expert-slab-split-ind-table-gated-batch-rec-ready? tbl)))
                  (let ((rb (split-ind-root-row bw gdn-ro sl-len)))
                    (for-each (lambda (sl)
                                (gpu-prog-set-stage-slot! prog sl)
                                (let-values (((og _u _n _sc _su _cc _cm)
                                              (%split-ind-resolve-cached-sb! tbl prog enc lvec 0 (fx- nl 1) bw
                                                blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root rb
                                                save-r gdn-ro comp? sl-len (graph-tape-encoder-cache-misses enc)
                                                lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                                lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                                  (when og (set! warmed (fx+ warmed 1)))))
                              '(0 1)))))
              widths))
          warmed)
        (lambda () (gpu-prog-set-stage-slot! prog old-s))))))
