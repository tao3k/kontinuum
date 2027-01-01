;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Orchestrator module (expert-slab-split-ind.ss).

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!
                 tape-record-set-concurrent! +gpu-disp-barrier+
                 u8-ref-u32-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-node-reads dag-node-writes dag-node-hard-fence?
                 dag-extract-conservative-node
                 dag-compile-concurrent-blocks-with-marks!
                 dag-concurrent-profitable?
                 dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-b1-effective-floor-q16 bounded-kl-effective-k-min
                 single-cb-mode-b-block-outcome current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-lookup-slot)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 live-single-cb-mode-a-cert-admissible?
                 live-recurrent-split-single-cb-admissible?
                 live-recurrent-split-single-cb-batch-admissible?
                 split-ind-row-floor-q16
                 live-recurrent-split-checkpointed-mode-b-admissible?
                 overram-linear-checkpointed-mode-b-admissible?
                 live-recurrent-split-recovery-bounds
                 ics-bkl-mode-b-max-layer-misses
                 split-ind-bailout-cooldown split-ind-rate-gated-bailout?
                 split-ind-in-place-resume-dominates-bailout?
                 split-ind-next-consec-clean split-ind-wave-end-cooldown
                 split-ind-oopp-sb-cache-admissible?
                 split-ind-batch-cold-compile-observed?
                 split-ind-root-row
                 SlabConvergencePolicy.)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-single-cb-superblock-layers wave-gov-single-cb-max-layer-misses)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-bkl-single-cb-min-cap-pct)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss"
        "./expert-slab-split-ind-core.ss"
        "./expert-slab-split-ind-assemble.ss")

(export
  (struct-out expert-slab-split-ind-table)
  expert-slab-split-ind-create!
  expert-slab-split-ind-attach-t2-ring!
  expert-slab-split-ind-t2-unbind-slot!
  expert-slab-split-ind-t2-bind-slot!
  expert-slab-split-ind-sync-unbind!
  expert-slab-split-ind-sync-bind!
  expert-slab-split-ind-sync-bind-u64!
  expert-slab-split-ind-sync-bind-surge-u64!
  expert-slab-split-ind-sync-unbind-eid!
  expert-slab-split-ind-set-surge-cap-extra!
  expert-slab-split-ind-set-q2-surge-cap-extra!
  expert-slab-split-ind-try-submit!
  expert-slab-split-ind-try-submit-b1!
  expert-slab-split-ind-batch-ready?
  expert-slab-split-ind-batch-1cb-hits expert-slab-split-ind-batch-sb-compiles expert-slab-split-ind-sb-misses
  split-ind-mark-recur-saved-flag
  split-ind-short-prompt-gg-admissible?
  split-ind-full-1cb-batch-admissible?
  split-ind-suffix-slice-nd
  split-ind-plan-admit-floor
  split-ind-plan-row-admitted?
  split-ind-plan-resume-admissible?
  split-ind-plan-select-non-t1
  current-split-ind-plan-resume-stager
  current-split-ind-sc3-ucap
  current-bt-mcde-active?
  expert-slab-split-ind-close!
  expert-slab-split-ind-stats)

(declare (block) (standard-bindings) (extended-bindings))
(def current-bt-mcde-active? (make-parameter #f))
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
;; matching GPU `e2addr[li][e] != 0` 1-to-1 and avoiding redundant re-staging (`CRD-ATK-3`).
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

;; Pure Lean-bound 1-CB Grouped-GEMM short-prompt admission (`shortPromptGg1CbAdmissible`, `SMH-5b`):
;; admits closed-set shortlists (`shortlist-len > 0`, any `pos0`, `9 <= B <= 64`) and single-wave
;; warmed short prompts (`pos0 == 0 ∧ B < 64`), while excluding multi-chunk pressure-throttled
;; `B = 64` or `pos0 > 0` long prefill waves so 4K prefill stays on Over-RAM compaction.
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

;; Pure Lean-bound full-40-layer 1-CB batch gate (`split_ind_full_1cb_batch_residency_gated`):
;; admits full `blk-sz = m` on `B > 1` only when residency `>= 75%` or pool proved `consec-clean >= 1`.
(def (split-ind-full-1cb-batch-admissible?
       (B : :fixnum) (res-floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum) (consec-clean : :fixnum)) => :boolean
  (and (fx> B 1) (fx< res-floor-q16 65536)
       (or (and (fx> E 0) (fx>= (fx* (fxmax 0 cap) 100) (fx* E 75)))
           (fx>= consec-clean 1))))

(def (%run-superblock!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure) (tail-tape-pair #f) (slice-ctx #f) (resume-rec-opt #f))
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ws ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-r (u32vector-ref ws 0)) (gdn-ro (u32vector-ref ws 1))
         (sl-len (graph-tape-encoder-shortlist-len enc))
         (root-b (split-ind-root-row B gdn-ro sl-len)))
    (if (and (expert-slab-split-ind-table-has-recurrent? tbl) (fx> B 1) (fx= gdn-ro 0)
             (not (expert-slab-split-ind-table-gated-batch-rec-ready? tbl)))
      (values -2 #f #f #f)
      (let* ((mf-id  (expert-slab-split-ind-table-miss-flag-buf tbl))
             (ext-nd (if (pair? tail-tape-pair) (cdr tail-tape-pair) 0))
             (sl-ok? (and (vector? slice-ctx) (fx>= s (vector-ref slice-ctx 0))
                          (fx< (fx- s (vector-ref slice-ctx 0)) (s32vector-length (vector-ref slice-ctx 3)))))
             (sl-sd  (cond
                       ((and sl-ok? (fixnum? resume-rec-opt) (fx>= resume-rec-opt 2)
                             (fx< resume-rec-opt (vector-ref slice-ctx 2)))
                        resume-rec-opt)
                       (sl-ok?
                        (s32vector-ref (vector-ref slice-ctx 3) (fx- s (vector-ref slice-ctx 0))))
                       (else 0)))
             (sl-nd1 (if sl-ok? (split-ind-suffix-slice-nd sl-sd (vector-ref slice-ctx 2)) 0)))
        (if (fx> sl-nd1 0)
          (let* ((uA     (:- (vector-ref slice-ctx 1) :u8vector))
                 (nA     (:- (vector-ref slice-ctx 2) :fixnum))
                 (ig-u32 (:- (vector-ref slice-ctx 4) :fixnum))
                 (conc?  (vector-ref slice-ctx 5))
                 (cmp?   (vector-ref slice-ctx 6))
                 (ig?    (fx> ig-u32 0))
                 ;; Concurrent suffix-slice barrier (`concurrent_suffix_resume_barrier_necessary_and_sufficient`):
                 ;; in `MTLDispatchTypeConcurrent`, emit `+gpu-disp-barrier+` immediately
                 ;; after `args_init` before resuming `uA[sl-sd .. nA)`.
                 (hdr    (cond ((and ig? conc?) 3) (ig? 2) (else 1)))
                 (sl-nd  (fx+ hdr (fx- nA sl-sd)))
                 (tb-bar (if (and (fx> ext-nd 0) conc? (dag-tape-concurrent? (car tail-tape-pair) ext-nd)) 1 0))
                 (tbuf   (%ensure-tape! tbl (fx+ sl-nd tb-bar ext-nd 2))))
            (pack-gpu-dispatch-256b! tbuf 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
            (when conc? (tape-record-set-concurrent! tbuf 0 #t))
            (when ig?
              (pack-gpu-dispatch-256b! tbuf 1 +dev-disp-tg+ (expert-slab-split-ind-table-pso-args-init tbl) 1 1 1 256 1 1
                (list (list 0 (%h-dev (expert-slab-split-ind-table-args-src-buf tbl)))
                      (list 1 (%h-dev (expert-slab-split-ind-table-args-live-buf tbl))))
                (list (list 2 ig-u32)))
              (when conc?
                (tape-record-set-concurrent! tbuf 1 #t)
                (pack-gpu-barrier-256b! tbuf 2)))
            (subu8vector-move! uA (fx* sl-sd +dev-disp-bytes+) (fx* nA +dev-disp-bytes+) tbuf (fx* hdr +dev-disp-bytes+))
            (when (fx> tb-bar 0)
              (pack-gpu-barrier-256b! tbuf sl-nd))
            (when (fx> ext-nd 0)
              (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) tbuf (fx* (fx+ sl-nd tb-bar) +dev-disp-bytes+)))
            (gpu-prog-write-u32! prog mf-id 0 (expert-slab-split-ind-table-zero-u32 tbl) 1)
            (let ((tk (gpu-prog-submit-tape! prog tbuf (fx+ sl-nd tb-bar ext-nd) 0)))
              (if (or (fx< tk 0) (not (fx= (gpu-prog-wait-ticket! prog tk) 0))) (values -1 slice-ctx ig? cmp?)
                (let ((mv (expert-slab-split-ind-table-miss-u32 tbl)))
                  (gpu-prog-read-u32! prog mf-id 0 mv 1) (values (u32vector-ref mv 0) slice-ctx ig? cmp?)))))
          (let* ((comp?  (graph-tape-oopp-compacted? enc))
                 (m-len  (vector-length lvec))
                 (use-c? (split-ind-oopp-sb-cache-admissible? comp? s e m-len ext-nd))
                 (cm0    (graph-tape-encoder-cache-misses enc))
                 (rev    (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                              (object-state-revision (graph-tape-encoder-tape-state enc)))))
            (when (and use-c? (or (not (eq? enc (expert-slab-split-ind-table-sb-cache-enc tbl)))
                                  (not (fx= rev (expert-slab-split-ind-table-sb-cache-rev tbl)))))
              (hash-clear! (expert-slab-split-ind-table-sb-cache tbl))
              (set! (expert-slab-split-ind-table-sb-cache-enc tbl) enc)
              (set! (expert-slab-split-ind-table-sb-cache-rev tbl) rev))
            (let-values (((ok-g? tape base-nd sctx src-u32 conc? cmp?)
                          (if (not use-c?)
                            (let-values (((og u n _p0 _p1 _ok _sd _fl _ug su cc cm)
                                          (%assemble-sb! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b
                                            lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                            lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                              (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                                (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                  (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                              (values og u n #f su cc cm))
                            (let* ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
                                   (rb-fn (graph-tape-encoder-runtime-bufs-fn enc)) (rb (and rb-fn (rb-fn)))
                                   (rb-at (lambda (i) (if (and (vector? rb) (fx> (vector-length rb) i)) (vector-ref rb i) -1)))
                                   (tokb  (rb-at 0))
                                   (planb (rb-at 1))
                                   (lm-t  (if blk-lm? (fp-lmhead-row-offset B) 0))
                                   ;; Track all 4 stage-slot runtime buffers (`toks`, `plan`, `moe-tmp`, `oopp`)
                                   ;; so `stage-slot 0 -> 1` rebinds every QKV_PREP/EMBED/MOE handle (`0-ULP`!).
                                   (slot-rbs (list tokb planb (rb-at 3) (rb-at 8)))
                                   ;; `fl-root-q16`, `fl-spec-q16`, `kmin-root` patched in-place (`< 1 us`) — omitted from key!
                                   (skey  (list s e B blk-lo blk-hi blk-lm? lm-t akb root-b save-r gdn-ro comp?
                                                (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                                                (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)))
                                   (key   (cons slot-rbs skey))
                                   (bkey  (cons 'slot-base skey))
                                   (ht    (expert-slab-split-ind-table-sb-cache tbl))
                                   (ent   (or (hash-get ht key)
                                              (let* ((base  (hash-get ht bkey))
                                                     (swaps (and (vector? base)
                                                                 (build-slot-rebind-pairs (vector-ref base 0) slot-rbs %h-dev))))
                                                (and swaps
                                                     (let* ((be (vector-ref base 1))
                                                            (nC (vector-ref be 1))
                                                            (uC (clone-raw-tape-u8-rebind-handles (vector-ref be 0) nC swaps))
                                                            (ce (vector uC nC (vector-ref be 2) (vector-ref be 3)
                                                                        (vector-ref be 4) (vector-ref be 5) (vector-ref be 6)
                                                                        (vector-ref be 7) (vector-ref be 8) (vector-ref be 9))))
                                                       (hash-put! ht key ce)
                                                       (concurrent-table-set! +split-ind-sb-slot-clones+ tbl
                                                         (fx+ (:- (concurrent-table-ref +split-ind-sb-slot-clones+ tbl 0) :fixnum) 1))
                                                       ce))))))
                              (if ent
                                (let ((u (vector-ref ent 0)) (n (vector-ref ent 1)) (sdv (vector-ref ent 4))
                                      (su (vector-ref ent 7)) (cc (vector-ref ent 8)) (cm (vector-ref ent 9)))
                                  (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
                                  (%patch-sb-floors! u (vector-ref ent 5) (vector-ref ent 6)
                                                     (expert-slab-split-ind-table-top-k tbl) sl-len
                                                     fl-root-q16 fl-spec-q16 kmin-root
                                                     (and cm #t)
                                                     (if (fx> B 1) (fxmax 0 (fxmin 255 (current-split-ind-sc3-ucap))) 0))
                                  (if (or (not comp?)
                                          (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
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
                                  (if (and og ok-tpl?
                                           (or (not comp?)
                                               (graph-tape-patch-oopp-kv-pos! enc tA p0v p1v)))
                                    (let* ((uA  (make-u8vector (fx* (fx+ nA 32) +dev-disp-bytes+) 0))
                                           (ce  (vector uA nA p0v p1v sdv flv ugg? su cc cm)))
                                      (subu8vector-move! tA 0 (fx* nA +dev-disp-bytes+) uA 0)
                                      (hash-put! ht key ce)
                                      (unless (hash-get ht bkey)
                                        (hash-put! ht bkey (vector slot-rbs ce)))
                                      (when (split-ind-batch-cold-compile-observed? B og #t cm0 (graph-tape-encoder-cache-misses enc))
                                        (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                          (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                                      (set! (graph-tape-encoder-cache-misses enc)
                                        (fx+ (graph-tape-encoder-cache-misses enc) 1))
                                      (values #t uA nA (vector s uA nA sdv (if (u32vector? su) (u32vector-length su) 0) cc cm flv) su cc cm))
                                    (begin
                                      (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                                        (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                          (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                                      (values og tA nA #f su cc cm)))))))))
              (let ((ig-used? (and (u32vector? src-u32) (fx> (u32vector-length src-u32) 0))))
                (if (not ok-g?)
                  (values -2 #f #f #f)
                  (let* ((tb-bar (if (and (fx> ext-nd 0) conc? (dag-tape-concurrent? (car tail-tape-pair) ext-nd)) 1 0))
                         (tot-d  (fx+ base-nd tb-bar ext-nd))
                         (sub-u  (if (fx<= (fx* tot-d +dev-disp-bytes+) (u8vector-length tape))
                                   tape
                                   (let ((nb (%ensure-tape! tbl (fx+ tot-d 4))))
                                     (subu8vector-move! tape 0 (fx* base-nd +dev-disp-bytes+) nb 0)
                                     nb))))
                    (when ig-used?
                      (gpu-prog-write-u32! prog (expert-slab-split-ind-table-args-src-buf tbl)
                                           0 src-u32 (u32vector-length src-u32)))
                    (when (fx> tb-bar 0)
                      (pack-gpu-barrier-256b! sub-u base-nd))
                    (when (fx> ext-nd 0)
                      (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) sub-u (fx* (fx+ base-nd tb-bar) +dev-disp-bytes+)))
                    (gpu-prog-write-u32! prog mf-id 0 (expert-slab-split-ind-table-zero-u32 tbl) 1)
                    (let ((tk (gpu-prog-submit-tape! prog sub-u tot-d 0)))
                      (if (fx< tk 0) (values -1 sctx ig-used? cmp?)
                        (let ((wrc (gpu-prog-wait-ticket! prog tk)))
                          (if (not (fx= wrc 0)) (values -1 sctx ig-used? cmp?)
                            (let ((mv (expert-slab-split-ind-table-miss-u32 tbl)))
                              (gpu-prog-read-u32! prog mf-id 0 mv 1) (values (u32vector-ref mv 0) sctx ig-used? cmp?))))))))))))))))

(def (expert-slab-split-ind-batch-ready? tbl) => :boolean
  (and (expert-slab-split-ind-table? tbl)
       (let ((t (:- tbl expert-slab-split-ind-table)))
         (and (not (expert-slab-split-ind-table-closed? t))
              (expert-slab-split-ind-table-gated-rec-ready? t)
              (fx>= (expert-slab-split-ind-table-max-ind-b t) 2)))))

(def (expert-slab-split-ind-batch-1cb-hits tbl) => :fixnum
  (if (expert-slab-split-ind-table? tbl) (:- (expert-slab-split-ind-table-batch-1cb-hits (:- tbl expert-slab-split-ind-table)) :fixnum) 0))
(def (expert-slab-split-ind-batch-sb-compiles tbl) => :fixnum
  (if (expert-slab-split-ind-table? tbl) (:- (expert-slab-split-ind-table-batch-sb-compiles (:- tbl expert-slab-split-ind-table)) :fixnum) 0))
(def (expert-slab-split-ind-sb-misses tbl) => :fixnum
  (if (expert-slab-split-ind-table? tbl) (:- (expert-slab-split-ind-table-superblock-misses (:- tbl expert-slab-split-ind-table)) :fixnum) 0))

;; Pure Lean-bound Split-Ind recurrent-input completion flag (`split_ind_mark_recur_saved_enables_replay`
;; + `CoupledRateDistortionPhaseTransitionLaw.lean` §4f):
;; marks `gpu-program-recur-inputs-saved?` iff the wave requested recurrent input capture (`save-recur-in?`)
;; AND Split-Ind completed all recurrent layers (`op-end == n-ops` OR fused LM-head tail `op-end + 1 == n-ops`).
(def (split-ind-mark-recur-saved-flag
       (save-recur-in? : :boolean)
       (op-end : :fixnum)
       (n-ops : :fixnum)
       (fused-lm-tail? : :boolean := #f)) => :fixnum
  (if (and save-recur-in?
           (or (fx= op-end n-ops)
               (and fused-lm-tail? (fx= (fx+ op-end 1) n-ops))))
    1 0))

;; Recurrent-safe `B in 1..8` Single-CB Split-MoE executor with exact in-place miss recovery
;; (ZERO re-execution of `A_0 .. A_m`, ZERO GDN/PLE double-updates!).
(def (expert-slab-split-ind-try-submit!
       tbl prog (enc : graph-tape-encoder) (lvec : :vector) (B : :fixnum)
       (op-start : :fixnum) (op-end : :fixnum) (pos0 : :fixnum) (lm? : :boolean) (akb : :fixnum)
       (res-floor-q16 : :fixnum) (live-hot : :fixnum) (live-h-mbits : :fixnum) (run-exact-subrange! : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (if (not (expert-slab-split-ind-table? tbl))
    #f
    (let* ((t     (:- tbl expert-slab-split-ind-table))
           (E     (expert-slab-split-ind-table-n-experts t))
           (q2ex  (if (fx>= res-floor-q16 65536) 0 (expert-slab-split-ind-table-q2-surge-cap-extra t)))
           (sg-ex (fx+ (expert-slab-split-ind-table-surge-cap-extra t) q2ex))
           (cap   (fxmin E (fx+ (expert-slab-split-ind-table-cap-per-layer t) sg-ex)))
           (K     (expert-slab-split-ind-table-top-k t))
           (cd    (expert-slab-split-ind-table-cooldown-left t))
           (max-b (expert-slab-split-ind-table-max-ind-b t))
           (ck    (cond ((fx>= res-floor-q16 65536) 'zero-ulp-exact) ((fx>= res-floor-q16 52429) 'argmax-invariant) (else 'bounded-kl)))
           (fl-eff (bounded-kl-b1-effective-floor-q16 ck res-floor-q16))
           (sl-len0 (graph-tape-encoder-shortlist-len enc))
           (eff-h   (:- (.call SlabConvergencePolicy. effective-shortlist-entropy-mbits res-floor-q16 sl-len0 live-h-mbits) :fixnum))
           (h-ok?   (fx>= eff-h 0))
           (fl-root0 (:- (.call SlabConvergencePolicy. admit-root-floor-q16 res-floor-q16 h-ok? eff-h) :fixnum))
           ;; `BT-5` (`Runtime.BeyondTransformer` Margin-Certified Upper-Layer Routed-MoE Compaction):
           ;; Signals `fl_root = 29491` (`45% < 32768`) strictly under `BoundedKl` (`res-floor < 52429`)
           ;; + `ultra-calm` (`fl-root0 <= 32768`) when `Runtime.BeyondTransformer` certified high margin.
           (fl-root (if (and (current-bt-mcde-active?) (fx< res-floor-q16 52429) (fx<= fl-root0 32768))
                      29491
                      fl-root0))
           (fl-spec (if (fx<= B 1)
                      fl-root
                      (:- (.call SlabConvergencePolicy. admit-spec-floor-q16 res-floor-q16 h-ok? eff-h) :fixnum)))
           (kmin-r  (:- (.call SlabConvergencePolicy. admit-root-k-min K res-floor-q16 h-ok? eff-h) :fixnum))
           (bkl-p (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct))))
           (ex-p  (:- (.@ SlabConvergencePolicy. exact-min-cap-pct) :fixnum))
           (gdn-ro (:- (gpu-program-wave-gdn-readonly? prog) :fixnum))
           (brec?  (expert-slab-split-ind-table-gated-batch-rec-ready? t))
           (sl-gg? (split-ind-short-prompt-gg-admissible?
                     B pos0 cap live-hot res-floor-q16
                     (expert-slab-split-ind-table-gg-1cb-ready? t)
                     (expert-slab-split-ind-table-ind-gate-ready? t)
                     (graph-tape-encoder-shortlist-len enc)))
           (eff-cd (if sl-gg? 0 cd))
           (eff-fl-root (if sl-gg? (fxmin fl-root res-floor-q16) fl-root))
           (std-ok? (and (live-recurrent-split-single-cb-batch-admissible?
                           (expert-slab-split-ind-table-closed? t)
                           (expert-slab-split-ind-table-has-recurrent? t)
                           #t (expert-slab-split-ind-table-gated-rec-ready? t)
                           B max-b cap E fl-eff eff-cd bkl-p ex-p)
                         (or (not (expert-slab-split-ind-table-has-recurrent? t))
                             (fx= B 1) (fx> gdn-ro 0) brec?)))
           (ckpt-mode-b?
             (and (not std-ok?)
                  (overram-linear-checkpointed-mode-b-admissible?
                    (expert-slab-split-ind-table-closed? t)
                    (expert-slab-split-ind-table-has-recurrent? t)
                    #t (expert-slab-split-ind-table-gated-rec-ready? t)
                    (fx>= (expert-slab-split-ind-table-save-res-buf t) 0)
                    B max-b gdn-ro
                    cap E K live-hot eff-cd bkl-p 50 brec?)))
           (surge-1cb?
             (and (not std-ok?)
                  (not ckpt-mode-b?)
                  (ewm.sso-split-surge-single-cb-admissible?
                    (expert-slab-split-ind-table-closed? t)
                    #t
                    (expert-slab-split-ind-table-t2-ready? t)
                    (expert-slab-split-ind-table-ind-gate-ready? t)
                    (expert-slab-split-ind-table-compact-plan-ready? t)
                    (fx>= (expert-slab-split-ind-table-save-res-buf t) 0)
                    (expert-slab-split-ind-table-has-recurrent? t)
                    (expert-slab-split-ind-table-gated-rec-ready? t)
                    brec?
                    B max-b gdn-ro eff-cd
                    (fxmin sg-ex (fxmax 0 live-hot))
                    (fxmax 0 live-hot) E K))))
      (cond
        ((and (fx> cd 0) (not sl-gg?))
         (set! (expert-slab-split-ind-table-cooldown-left t) (fx- cd 1)) #f)
        ((and (fx>= B 9) (not sl-gg?))
         #f)
        ((not (or std-ok? ckpt-mode-b? surge-1cb?))
         #f)
        (else
         (case (.call SlabConvergencePolicy. entropy-stratum res-floor-q16 h-ok? eff-h)
           ((ultra-calm) (set! (expert-slab-split-ind-table-ultra-calm-waves t) (fx+ (expert-slab-split-ind-table-ultra-calm-waves t) 1)))
           ((calm)       (set! (expert-slab-split-ind-table-calm-waves t) (fx+ (expert-slab-split-ind-table-calm-waves t) 1)))
           (else         (set! (expert-slab-split-ind-table-active-waves t) (fx+ (expert-slab-split-ind-table-active-waves t) 1))))
         (let* ((m       (vector-length lvec))
                (entries (expert-slab-split-ind-table-moe-entry-ops t))
                (ends    (expert-slab-split-ind-table-layer-end-ops t))
                (b-res   (expert-slab-split-ind-table-b-res t))
                (sres    (expert-slab-split-ind-table-save-res-buf t))
                (rb      (expert-slab-split-ind-table-res-bytes t))
                (b-rb    (fx* B rb))
                (l-str   (fx* max-b rb))
                ;; Hardware-Indirect Zero-Waste Single-Encoder Superblock:
                ;; When `ind-gate-ready?` is `#t` (`B <= 8`), full `blk-sz = m` (`40` layers in 1
                ;; continuous compute encoder!) has ZERO post-miss dense waste, ZERO `svx` blit
                ;; switches, and 100% direct miss recovery across all layers `0..m-1`!
                (ig-avail? (and (not sl-gg?) (expert-slab-split-ind-table-ind-gate-ready? t) (fx<= B 8)))
                (cc-hyst (let ((cc (expert-slab-split-ind-table-consec-clean t)))
                           (if (fx>= cc 3) cc 0)))
                (full?   (or ig-avail?
                             sl-gg?
                             (split-ind-full-1cb-batch-admissible? B res-floor-q16 cap E cc-hyst)
                             (live-single-cb-mode-a-cert-admissible?
                               1 cap E fl-eff (fx>= m 8) (expert-slab-split-ind-table-consec-clean t) 3 bkl-p ex-p)))
                (blk-sz  (if full? m (ect-moe-mode-b-adaptive-span cap E (expert-slab-split-ind-table-roi-score t) m)))
                (raw-mm  (ics-bkl-mode-b-max-layer-misses m cap E fl-eff (wave-gov-single-cb-max-layer-misses m cap E)))
                (max-mm  (ect-moe-split-ind-max-layer-misses m raw-mm))
                (tb      (and (fx>= B 1) (fx<= B 16) (current-fused-lmhead-tail-tape)))
                (tpair   (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1))))
                (blocks
                  (let blp ((s 0) (lo op-start) (acc '()))
                    (if (fx>= s m)
                      (reverse acc)
                      (let* ((e     (fxmin (fx- m 1) (fx- (fx+ s blk-sz) 1)))
                             (last? (fx= e (fx- m 1)))
                             (hi    (if last? op-end (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec e)) :fixnum)))))
                        (blp (if (fx= hi op-end) m (fx+ e 1)) hi
                             (cons (vector s (if (fx= hi op-end) (fx- m 1) e) lo hi (and (fx= hi op-end) lm?) #f #f) acc)))))))
            (let hlp ((hs blocks) (hits-n 0) (misses-n 0) (bailed? #f) (last-res-mk -1))
              (if (null? hs)
                (begin
                  (unless bailed?
                    (let-values (((nroi ncd) (ect-moe-mode-b-token-roi-step (expert-slab-split-ind-table-roi-score t) m hits-n misses-n 0)))
                      (set! (expert-slab-split-ind-table-roi-score t) nroi)
                      (let ((ecd (split-ind-wave-end-cooldown hits-n ncd)))
                        (when (fx> ecd 0) (set! (expert-slab-split-ind-table-cooldown-left t) ecd)))))
                  (when (and full? (fx= misses-n 0))
                    (if (fx= B 1)
                      (set! (expert-slab-split-ind-table-fast-1cb-hits t) (fx+ (expert-slab-split-ind-table-fast-1cb-hits t) 1))
                      (set! (expert-slab-split-ind-table-batch-1cb-hits t) (fx+ (expert-slab-split-ind-table-batch-1cb-hits t) 1))))
                  (set! (expert-slab-split-ind-table-consec-clean t)
                        (split-ind-next-consec-clean (expert-slab-split-ind-table-consec-clean t) bailed? misses-n))
                  (gpu-prog-submit-tape! prog (expert-slab-split-ind-table-tape-u8 t) 0
                    (split-ind-mark-recur-saved-flag
                      (and (gpu-program-wave-save-recur-in? prog) #t)
                      op-end (graph-tape-encoder-n-ops enc) (and tb #t))))
                (let* ((h      (car hs))
                       (s      (vector-ref h 0)) (e (vector-ref h 1))
                       (lo     (vector-ref h 2)) (hi (vector-ref h 3)) (hlm? (vector-ref h 4)) (sctx0 (vector-ref h 5))
                       (rrec0  (vector-ref h 6))
                       ;; Defer fused LM-head tail on early Over-RAM `s < m - 8` unless clean streak >= 1
                       (ht-ok? (or (not ig-avail?)
                                   (fx>= (fx* (fxmax 0 cap) 100) (fx* E 75))
                                   (fx>= (expert-slab-split-ind-table-consec-clean t) 1)
                                   (fx>= s (fx- m 8))))
                       (htpair (and ht-ok? (null? (cdr hs)) tpair (not (vector-ref tb 2)) tpair)))
                  (let-values (((mf sctx1 ig-used? cmp-used?)
                                (%run-superblock!
                                  t prog enc lvec s e B lo hi pos0 hlm? akb eff-fl-root fl-spec kmin-r
                                  lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                  lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn htpair sctx0 rrec0)))
                    (when (and ig-used? (fx= s 0) (not rrec0))
                      (set! (expert-slab-split-ind-table-ind-gate-waves t)
                        (fx+ (expert-slab-split-ind-table-ind-gate-waves t) 1)))
                    (when (and cmp-used? (fx= s 0) (not rrec0))
                      (set! (expert-slab-split-ind-table-compact-plan-waves t)
                        (fx+ (expert-slab-split-ind-table-compact-plan-waves t) 1)))
                    (cond
                      ((fx= mf -2)
                       ;; Aborted BEFORE GPU submission -> safe to decline to exact path!
                       (if (and (fx= lo op-start) (fx= misses-n 0)) #f
                         (let ((etk (run-exact-subrange! lo op-end (if lm? 1 0))))
                           (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) -1 (hlp '() hits-n (fx+ misses-n 1) #t last-res-mk)))))
                      ((fx= mf 0)
                       (when htpair (vector-set! tb 2 #t))
                       (set! (expert-slab-split-ind-table-superblock-hits t) (fx+ (expert-slab-split-ind-table-superblock-hits t) 1))
                       (hlp (cdr hs) (fx+ hits-n 1) misses-n bailed? last-res-mk))
                      (else
                       ;; Exact post-`A_m` in-place recovery or Single-CB In-Place `Plan(m)` Suffix-Resume!
                       (let* ((nm      (fx+ misses-n 1))
                              (miss-li (if (fx> mf 0) (fx- mf 1) -1))
                              (mk      (let flp ((k s))
                                         (cond ((fx> k e) -1)
                                               ((fx= (:- (lay-idx-fn (vector-ref lvec k)) :fixnum) miss-li) k)
                                               (else (flp (fx+ k 1)))))))
                         (let-values (((nroi ncd _rx) (single-cb-mode-b-block-outcome mf (expert-slab-split-ind-table-roi-score t))))
                           (set! (expert-slab-split-ind-table-roi-score t) nroi)
                           (when (fx< mf 0) (set! (expert-slab-split-ind-table-cooldown-left t) (fxmax 1 ncd)))
                           (set! (expert-slab-split-ind-table-superblock-misses t) (fx+ (expert-slab-split-ind-table-superblock-misses t) 1))
                           (set! (expert-slab-split-ind-table-in-place-recoveries t) (fx+ (expert-slab-split-ind-table-in-place-recoveries t) 1))
                           (when (fx>= miss-li 0) (set! (expert-slab-split-ind-table-last-miss-layer t) miss-li))
                           (if (not (and (fx>= mk s) (fx<= mk e)))
                             -1
                             (let* ((m-lo    (s32vector-ref entries miss-li))
                                    (m-hi    (if (fx= mk e) hi (s32vector-ref ends miss-li)))
                                    (stager  (current-split-ind-plan-resume-stager))
                                    (flv     (and (vector? sctx1) (fx>= (vector-length sctx1) 8) (vector-ref sctx1 7)))
                                    (s0      (if (vector? sctx1) (:- (vector-ref sctx1 0) :fixnum) s))
                                    (nA      (if (vector? sctx1) (:- (vector-ref sctx1 2) :fixnum) 0))
                                    (conc1?  (and (vector? sctx1) (vector-ref sctx1 5)))
                                    (pi      (fx- mk s0))
                                    (prec    (if (and (u32vector? flv) (fx>= pi 0) (fx< pi (u32vector-length flv)))
                                               (fxarithmetic-shift-right (u32vector-ref flv pi) 8)
                                               -1))
                                    (root-b  (split-ind-root-row B gdn-ro (graph-tape-encoder-shortlist-len enc)))
                                    ;; Single-CB In-Place `Plan(mk)` Suffix-Resume (`InPlacePlanMissResumeLaw.lean`
                                    ;; + `CoupledRateDistortionPhaseTransitionLaw.lean` §4e):
                                    ;; Stages missing experts into Tier-1/Tier-2 (`e2addr`) and immediately resumes
                                    ;; `uA[prec .. nA)` in ONE CB (`M+1` vs `rem + m` serial CBs with cooldown lockout;
                                    ;; single-shot `mk != last-res-mk` guarantees bounded `<= m` termination).
                                    (dom-res? (split-ind-in-place-resume-dominates-bailout?
                                                (and ig-used? #t) (and cmp-used? #t)
                                                (and conc1? #t) (procedure? stager)))
                                    (resumed?
                                      (and dom-res?
                                           (not (fx= mk last-res-mk))
                                           (fx>= prec 2) (fx< prec nA)
                                           (and (stager miss-li B root-b eff-fl-root fl-spec kmin-r
                                                        (and (fx>= B 9) (fx= (graph-tape-encoder-shortlist-len enc) 0)))
                                                #t))))
                               (if resumed?
                                 (begin
                                   (set! (expert-slab-split-ind-table-in-place-plan-resumes t)
                                     (fx+ (expert-slab-split-ind-table-in-place-plan-resumes t) 1))
                                   (hlp (cons (vector mk e m-lo hi hlm? sctx1 prec) (cdr hs)) hits-n nm bailed? mk))
                                 (let ((direct? (and (not ig-used?) (fx= mk e) (not hlm?))))
                                   (unless ig-used?
                                     (gpu-prog-copy-buf! prog sres (fx* miss-li l-str) prog b-res 0 b-rb))
                                   (let ((etk (run-exact-subrange! m-lo m-hi (if (and (fx= m-hi hi) hlm?) 1 0) direct?)))
                                     (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0)))
                                       -1
                                       (begin
                                         (cond
                                           ((and (fx= m-hi op-end) (null? (cdr hs)))
                                            (hlp '() hits-n nm bailed? last-res-mk))
                                           ((split-ind-rate-gated-bailout? nm mk m max-mm)
                                            (set! (expert-slab-split-ind-table-cooldown-left t) (split-ind-bailout-cooldown hits-n))
                                            (let ((ttk (run-exact-subrange! m-hi op-end (if lm? 1 0))))
                                              (if (or (fx< ttk 0) (not (fx= (gpu-prog-wait-ticket! prog ttk) 0))) -1 (hlp '() hits-n nm #t last-res-mk))))
                                           ((and (fx< mk e) (fx< m-hi hi))
                                            (hlp (cons (vector (fx+ mk 1) e m-hi hi hlm? (if (and ig-used? cmp-used?) #f sctx1) #f) (cdr hs)) hits-n nm bailed? last-res-mk))
                                           (else
                                            (hlp (cdr hs) hits-n nm bailed? last-res-mk))))))))))))))))))))))))

(def (expert-slab-split-ind-try-submit-b1!
       tbl prog enc lvec op-start op-end pos0 lm? akb res-floor-q16 live-hot live-h-mbits run-exact-subrange! . fns)
  (apply expert-slab-split-ind-try-submit!
         tbl prog enc lvec 1 op-start op-end pos0 lm? akb res-floor-q16 live-hot live-h-mbits run-exact-subrange! fns))

(def (expert-slab-split-ind-close! tbl prog) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (set! (expert-slab-split-ind-table-closed? t) #t)
      (when prog
        (let ((nl    (expert-slab-split-ind-table-n-layers t))
              (gbufs (expert-slab-split-ind-table-e2addr-g-bufs t))
              (ubufs (expert-slab-split-ind-table-e2addr-u-bufs t))
              (dbufs (expert-slab-split-ind-table-e2addr-d-bufs t))
              (wbufs (expert-slab-split-ind-table-eff-w-bufs t)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (when (fx>= (s32vector-ref gbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref gbufs l)) (s32vector-set! gbufs l -1))
            (when (fx>= (s32vector-ref ubufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref ubufs l)) (s32vector-set! ubufs l -1))
            (when (fx>= (s32vector-ref dbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref dbufs l)) (s32vector-set! dbufs l -1))
            (when (fx>= (s32vector-ref wbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref wbufs l)) (s32vector-set! wbufs l -1)))
          (when (fx>= (expert-slab-split-ind-table-save-res-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-save-res-buf t))
            (set! (expert-slab-split-ind-table-save-res-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-miss-flag-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-miss-flag-buf t))
            (set! (expert-slab-split-ind-table-miss-flag-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-gg-bk-valid-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-gg-bk-valid-buf t))
            (set! (expert-slab-split-ind-table-gg-bk-valid-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-gg-wsrc-t1-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-gg-wsrc-t1-buf t))
            (set! (expert-slab-split-ind-table-gg-wsrc-t1-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-args-src-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-args-src-buf t))
            (set! (expert-slab-split-ind-table-args-src-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-args-live-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-args-live-buf t))
            (set! (expert-slab-split-ind-table-args-live-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-kept-bk-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-kept-bk-buf t))
            (set! (expert-slab-split-ind-table-kept-bk-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-row-kept-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-row-kept-buf t))
            (set! (expert-slab-split-ind-table-row-kept-buf t) -1))))))
  (void))

(def (expert-slab-split-ind-stats tbl) => :list
  (if (not (expert-slab-split-ind-table? tbl))
    '()
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (list (cons 'split-ind-1cb-hits      (expert-slab-split-ind-table-fast-1cb-hits t))
            (cons 'split-ind-batch-1cb-hits (expert-slab-split-ind-table-batch-1cb-hits t))
            (cons 'split-ind-batch-sb-compiles (expert-slab-split-ind-table-batch-sb-compiles t))
            (cons 'split-ind-sb-hits       (expert-slab-split-ind-table-superblock-hits t))
            (cons 'split-ind-sb-misses     (expert-slab-split-ind-table-superblock-misses t))
            (cons 'split-ind-recoveries    (expert-slab-split-ind-table-in-place-recoveries t))
            (cons 'split-ind-last-miss-lay (expert-slab-split-ind-table-last-miss-layer t))
            (cons 'split-ind-t2-binds      (expert-slab-split-ind-table-t2-binds t))
            (cons 'split-ind-t2-evicts     (expert-slab-split-ind-table-t2-evicts t))
            (cons 'split-ind-ultra-calm-waves (expert-slab-split-ind-table-ultra-calm-waves t))
            (cons 'split-ind-calm-waves    (expert-slab-split-ind-table-calm-waves t))
            (cons 'split-ind-active-waves  (expert-slab-split-ind-table-active-waves t))
            (cons 'split-ind-ind-gate-waves (expert-slab-split-ind-table-ind-gate-waves t))
            (cons 'split-ind-compact-plan-waves (expert-slab-split-ind-table-compact-plan-waves t))
            (cons 'split-ind-plan-resumes  (expert-slab-split-ind-table-in-place-plan-resumes t))
            (cons 'split-ind-conc-dag-tapes (expert-slab-split-ind-table-conc-dag-tapes t))
            (cons 'split-ind-conc-dag-bars-saved (expert-slab-split-ind-table-conc-dag-bars-saved t))
            (cons 'split-ind-sb-slot-clones (concurrent-table-ref +split-ind-sb-slot-clones+ tbl 0))))))
