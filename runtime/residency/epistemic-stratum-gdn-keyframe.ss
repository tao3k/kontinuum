;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-stratum-gdn-keyframe
;;;
;;; Stratum-Partitioned Invariant `L1`-Spine Base Reuse & Bounded `<= 3`-Wave
;;; `L1`-Boundary GDN Keyframe Coordinator (`EpistemicStratumGdnKeyframeCoordinator.`,
;;; `GK-1..3`).
;;;
;;; Turns cross-ancestor progressive drill-downs (`Anc3 -> Anc7 -> Anc11`) and
;;; cold-process unseen drill-downs on both Pure-Attention and Hybrid-GDN models
;;; into `1`-wave delta prefills (~65 tokens instead of full causal-cone re-prefill):
;;;   - `GK-2`: Captures a GDN keyframe at the `L1`-spine boundary (`<= 3` total
;;;     waves, `<= 3` GDN slots) and persists the invariant `L1`-spine base bundle
;;;     into Tier-1 `hc-branch-kv-cache` + Tier-2 `PackStore` (`ZeroUlpExact rank 2`).
;;;   - `GK-3`: On exact full-cut miss when `live-lcp < l1-prefix-n`, hydrates the
;;;     invariant `L1`-spine base in `1-CB` (Tier-1 blit or Tier-2 PackStore dual-target
;;;     hydrate) under strict epoch/tenant/certificate-monotone isolation, then prefills
;;;     ONLY the newly unfolded `L2`/`L3` detail overlay suffix!
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO hardcodes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/lease/stratum-prefix-gdn-keyframe-closure
        (only-in :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
                 +hf-cert-rank-zero-ulp+)
        (only-in :tao3k/kontinuum/std/lease/tight-moe-zero-spill-and-title-cold-subslice
                 nd8-pure-attn-cut-coalesce-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 coerce-information-certificate
                 cert-strictness-rank)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-set-pos!)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
                 folded-cut-prefix-entry
                 make-folded-cut-prefix-entry
                 folded-cut-prefix-entry-gdn-slot-id
                 folded-cut-prefix-entry-end-tok-pos
                 sf-compute-lcp-len)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "holographic-branch-kv-cache.ss"
        "epistemic-chat-causal-cut-followup.ss")

(export
  gk-try-mount-l1-base!
  gk-prepare-prefix-for-cut!
  gk-prefill-sections-with-l1-keyframes!
  EpistemicStratumGdnKeyframeCoordinator.)

(declare (block) (standard-bindings) (extended-bindings))

(def (%gk-take (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '()))
    (if (or (null? cur) (fx>= i k)) (reverse acc) (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))))

(def (%gk-drop (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (i 0))
    (if (or (null? cur) (fx>= i k)) cur (lp (cdr cur) (fx+ i 1)))))

(def (%gk-list->s32 (xs : :list))
  (let* ((n (length xs))
         (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (pair? cur)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%gk-release-gdn-slots! pool (entries : :list)) => :void
  (when pool
    (for-each
      (lambda (e)
        (let ((sl (folded-cut-prefix-entry-gdn-slot-id (:- e folded-cut-prefix-entry))))
          (when (fx>= sl 0) (gdn-pool-release-slot! pool sl))))
      entries))
  (void))

(def (%gk-l1-cut-ids (l1-sec-data : :list)) => :list
  (map (lambda (v) (gk-base-section-id (:- (vector-ref (:- v :vector) 0) :string))) l1-sec-data))

;; `GK-3`: Attempt 1-CB Tier-1 or Tier-2 PackStore hydration of the invariant `L1`-spine base
;; when exact full-cut cache misses AND `live-lcp < l1-prefix-n`.
;; Returns `(values hit? lcp lcp-pos init-toks kept-e th tm)`.
(def (gk-try-mount-l1-base!
       (fs : epistemic-followup-state)
       sess prog (topo : ics-gpu-topology) pool
       (bcache : hc-branch-kv-cache)
       tok-cache-ht
       (sec-data : :list)
       (old-entries : :list)
       (corpus-epoch : :fixnum)
       cert
       (tenant : ics-tenant-scope)
       (live-lcp : :fixnum)
       (has-gdn? : :boolean)
       flush-wave-fn)
  (let* ((l1-n     (gk-prefix-l1-count sec-data))
         (tot-n    (length sec-data))
         (ten-tg   (ics-tenant-domain-tag-u32 tenant))
         (dom-id   (ics-tenant-scope-domain-id tenant))
         (req-rk   (cert-strictness-rank (coerce-information-certificate cert))))
    (if (not (gk-l1-base-hydration-admissible?
               l1-n tot-n live-lcp corpus-epoch corpus-epoch
               ten-tg ten-tg +hf-cert-rank-zero-ulp+ req-rk))
      (values #f live-lcp 0 '() '() 0 0)
      (let* ((l1-sec  (%gk-take sec-data l1-n))
             (l1-cids (%gk-l1-cut-ids l1-sec)))
        (let-values (((_ck l1-bkey)
                      (hc-branch-kv-make-key l1-sec corpus-epoch cert tenant-tag: ten-tg)))
          ;; 1. Tier-1 GPU 1-CB blit (~1.1 ms)
          (let ((t1 (hc-branch-kv-cache-lookup bcache l1-bkey corpus-epoch)))
            (if (and (hc-cached-branch-entry? t1)
                     (begin
                       (flush-wave-fn)
                       (%gk-release-gdn-slots! pool old-entries)
                       (hc-branch-kv-cache-mount! bcache prog topo (:- t1 hc-cached-branch-entry))))
              (let* ((ce     (:- t1 hc-cached-branch-entry))
                     (clen   (hc-cached-branch-entry-tok-len ce))
                     (tip-sl (if (and has-gdn? pool (fx> clen 0))
                               (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1))
                     (pents  (hc-branch-kv-meta->entries (hc-cached-branch-entry-prefix-meta ce) tip-sl)))
                (set! (epistemic-followup-state-l1-base-hits fs)
                  (fx+ (epistemic-followup-state-l1-base-hits fs) 1))
                (values #t l1-n clen (hc-cached-branch-entry-cut-tokens ce) pents 0 0))
              ;; 2. Tier-2 PackStore 1-CB Dual-Target Hydrate (~5-15 ms cold process!)
              (if (not (hc-branch-kv-cache-packstore-opt bcache))
                (values #f live-lcp 0 '() '() 0 0)
                (let-values (((_svs l1-toks l1-pmeta l1-len th tm)
                              (epistemic-followup-tokenize-sections!
                                sess tok-cache-ht l1-sec corpus-epoch 0 #t)))
                  (if (hc-branch-kv-cache-try-hydrate-disk!
                        bcache prog topo l1-bkey corpus-epoch dom-id ten-tg
                        l1-len l1-cids l1-toks l1-pmeta)
                    (begin
                      (flush-wave-fn)
                      (%gk-release-gdn-slots! pool old-entries)
                      (let* ((tip-sl (if (and has-gdn? pool (fx> l1-len 0))
                                       (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1))
                             (pents  (hc-branch-kv-meta->entries l1-pmeta tip-sl)))
                        (set! (epistemic-followup-state-l1-base-hits fs)
                          (fx+ (epistemic-followup-state-l1-base-hits fs) 1))
                        (values #t l1-n l1-len l1-toks pents th tm)))
                    (values #f live-lcp 0 '() '() th tm)))))))))))

;; Unified prefix preparation for exact-cut miss (`GK-3` Tier-1/Tier-2 `L1`-spine base
;; reuse OR live LCP + GDN keyframe restore OR clean reset).
;; Returns `(values lcp lcp-pos init-toks kept-e rem-d th tm)`.
(def (gk-prepare-prefix-for-cut!
       (fs : epistemic-followup-state)
       sess prog (topo : ics-gpu-topology) pool
       (bcache : hc-branch-kv-cache)
       tok-cache-ht
       (sec-data : :list)
       (old-entries : :list)
       (old-cut-tokens : :list)
       (corpus-epoch : :fixnum)
       cert
       (tenant : ics-tenant-scope)
       (has-gdn? : :boolean)
       flush-wave-fn
       reset-chat-fn)
  (let ((live-lcp (sf-compute-lcp-len
                    old-entries sec-data corpus-epoch
                    require-gdn-slot?: (and has-gdn? (not (not pool))))))
    (let-values (((b-hit? b-lcp b-pos b-toks b-kept b-th b-tm)
                  (gk-try-mount-l1-base!
                    fs sess prog topo pool bcache tok-cache-ht
                    sec-data old-entries corpus-epoch cert tenant
                    live-lcp has-gdn? flush-wave-fn)))
      (if b-hit?
        (values b-lcp b-pos b-toks b-kept (%gk-drop sec-data b-lcp) b-th b-tm)
        (let* ((kept-e  (%gk-take old-entries live-lcp))
               (drop-e  (%gk-drop old-entries live-lcp))
               (rem-d   (%gk-drop sec-data live-lcp))
               (lcp-pos (if (fx> live-lcp 0)
                          (folded-cut-prefix-entry-end-tok-pos
                            (:- (list-ref kept-e (fx- live-lcp 1)) folded-cut-prefix-entry))
                          0))
               (lcp-gdn (if (fx> live-lcp 0)
                          (folded-cut-prefix-entry-gdn-slot-id
                            (:- (list-ref kept-e (fx- live-lcp 1)) folded-cut-prefix-entry))
                          -1))
               (init-tk (if (fx> live-lcp 0) (%gk-take old-cut-tokens lcp-pos) '())))
          (flush-wave-fn)
          (%gk-release-gdn-slots! pool drop-e)
          (if (fx> live-lcp 0)
            (begin
              (gpu-prog-set-pos! prog lcp-pos)
              (when (and has-gdn? pool (fx>= lcp-gdn 0))
                (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot! pool lcp-gdn 0)))
                  (unless (fx= rc 0)
                    (error "epistemic-stratum-gdn-keyframe: lcp gdn restore failed" rc)))))
            (reset-chat-fn))
          (values live-lcp lcp-pos init-tk kept-e rem-d b-th b-tm))))))

;; `GK-2`: Bounded `<= 3`-wave prefill with `L1`-boundary GDN keyframe capture &
;; automatic invariant `L1`-spine base Tier-1/Tier-2 persistence (`ZeroUlpExact rank 2`).
;; Returns `(values final-entries final-pos final-toks pf-spent hits misses)`.
(def (gk-prefill-sections-with-l1-keyframes!
       (fs : epistemic-followup-state)
       sess prog (topo : ics-gpu-topology) pool
       (bcache : hc-branch-kv-cache)
       tok-cache-ht
       (sec-data : :list)
       (rem-d : :list)
       (kept-e : :list)
       (corpus-epoch : :fixnum)
       cert
       (tenant : ics-tenant-scope)
       (lcp : :fixnum)
       (lcp-pos : :fixnum)
       (init-toks : :list)
       (has-gdn? : :boolean)
       (max-seq : :fixnum))
  (let* ((l1-n    (gk-prefix-l1-count sec-data))
         (rem-n   (length rem-d))
         (plan    (gk-plan-gdn-keyframe-waves has-gdn? lcp rem-n l1-n))
         (rem-l1  (fxmin rem-n (fxmax 0 (fx- l1-n lcp))))
         (rem-det (fxmax 0 (fx- rem-n rem-l1)))
         (dom-id  (ics-tenant-scope-domain-id tenant))
         (ten-tg  (ics-tenant-domain-tag-u32 tenant))
         (persist-l1-base!
           (lambda (l1-entries l1-end-pos l1-all-toks)
             (when (and (fx> l1-n 0) (fx> l1-end-pos 0))
               (let* ((l1-sec  (%gk-take sec-data l1-n))
                      (l1-cids (%gk-l1-cut-ids l1-sec)))
                 (let-values (((_ck l1-store-bkey)
                               (hc-branch-kv-make-key
                                 l1-sec corpus-epoch cert tenant-tag: ten-tg
                                 cert-rank-override: +hf-cert-rank-zero-ulp+)))
                   (unless (hc-branch-kv-cache-lookup bcache l1-store-bkey corpus-epoch)
                     (when (hc-branch-kv-cache-store!
                             bcache prog topo l1-store-bkey l1-end-pos l1-cids l1-all-toks
                             (hc-branch-kv-entries->meta l1-entries)
                             domain-id: dom-id tenant-tag: ten-tg)
                       (set! (epistemic-followup-state-l1-base-persists fs)
                         (fx+ (epistemic-followup-state-l1-base-persists fs) 1)))))))))
         (run-pf!
           (lambda (toks npos)
             (when (pair? toks)
               (with-six-law-oopp-context
                 (lambda () (model-session-prefill-delta! sess (%gk-list->s32 toks) npos))
                 verify-track: +six-law-track-flat-strict-zero-ulp+
                 capturing-emmu-slab?: #t)))))
    (if (not (and (gk-gdn-keyframe-plan-capture-l1-base? plan) (fx> rem-l1 0) (fx> rem-det 0)))
      ;; Fast path: already at/past `L1` boundary (1-wave drill-down!) or pure-L1 cut (`PB-4`)
      (epistemic-followup-prefill-sections-coalesced!
        fs sess pool tok-cache-ht rem-d kept-e corpus-epoch lcp lcp-pos init-toks has-gdn? max-seq)
      ;; Bounded `<= 3`-wave `L1`-boundary keyframe + `L1`-base persistence path (`GK-2`)!
      (let-values (((sec-vs new-toks _pmeta end-pos hits misses)
                    (epistemic-followup-tokenize-sections!
                      sess tok-cache-ht rem-d corpus-epoch lcp-pos (fx= lcp 0))))
        (let* ((pf-tot (fxmax 0 (fx- end-pos lcp-pos)))
               (l1-vs  (%gk-take sec-vs rem-l1))
               (det-vs (%gk-drop sec-vs rem-l1)))
          (if (and (not has-gdn?)
                   (nd8-pure-attn-cut-coalesce-admissible? #f rem-n pf-tot lcp-pos max-seq))
            ;; Pure-Attention: STILL 1 single coalesced wave, then capture `[0 .. l1-end-pos)`!
            (begin
              (run-pf! new-toks end-pos)
              (let* ((new-e  (map (lambda (v)
                                    (make-folded-cut-prefix-entry
                                      (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                                      corpus-epoch (vector-ref v 4) -1))
                                  sec-vs))
                     (all-e  (append kept-e new-e))
                     (all-tk (append init-toks new-toks))
                     (l1-e   (%gk-take all-e l1-n))
                     (l1-pos (folded-cut-prefix-entry-end-tok-pos
                               (:- (list-ref l1-e (fx- l1-n 1)) folded-cut-prefix-entry)))
                     (l1-tk  (%gk-take all-tk l1-pos)))
                (persist-l1-base! l1-e l1-pos l1-tk)
                (values all-e end-pos all-tk pf-tot hits misses)))
            ;; Hybrid-GDN: bounded `<= 3` waves (`[anchor 0]`, `[L1-boundary]`, `[detail-tip]`)!
            (begin
              (set! (epistemic-followup-state-recurrent-coalesce-waves fs)
                (fx+ (epistemic-followup-state-recurrent-coalesce-waves fs)
                     (gk-gdn-keyframe-plan-waves plan)))
              (let* ((split-anc? (and (fx= lcp 0) (fx>= rem-l1 2)))
                     (anc-v      (and split-anc? (car l1-vs)))
                     (rest-l1-vs (if split-anc? (cdr l1-vs) l1-vs))
                     (anc-e      (if anc-v
                                   (let* ((ats  (vector-ref anc-v 3))
                                          (apos (vector-ref anc-v 4)))
                                     (run-pf! ats apos)
                                     (let ((asl (if (and pool (fx> apos 0))
                                                  (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1)))
                                       (list (make-folded-cut-prefix-entry
                                               (vector-ref anc-v 0) (vector-ref anc-v 1)
                                               (vector-ref anc-v 2) corpus-epoch apos asl))))
                                   '()))
                     ;; Wave 2: remaining `L1`-spine sections -> `L1`-boundary GDN keyframe!
                     (rl1-ts  (apply append (map (lambda (v) (vector-ref v 3)) rest-l1-vs)))
                     (l1-pos  (:- (vector-ref (:- (list-ref rest-l1-vs (fx- (length rest-l1-vs) 1)) :vector) 4) :fixnum)))
                (run-pf! rl1-ts l1-pos)
                (let* ((l1-sl  (if (and pool (fx> l1-pos 0))
                                 (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1))
                       (rn     (length rest-l1-vs))
                       (rl1-e  (let lp ((xs rest-l1-vs) (i 0) (acc '()))
                                 (if (null? xs) (reverse acc)
                                   (let ((v (car xs)))
                                     (lp (cdr xs) (fx+ i 1)
                                         (cons (make-folded-cut-prefix-entry
                                                 (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                                                 corpus-epoch (vector-ref v 4)
                                                 (if (fx= (fx+ i 1) rn) l1-sl -1))
                                               acc))))))
                       (l1-all-e  (append kept-e anc-e rl1-e))
                       (l1-all-tk (append init-toks
                                          (if anc-v (vector-ref anc-v 3) '())
                                          rl1-ts)))
                  ;; Persist exact `0-ULP` `L1`-spine base KV+GDN bundle while VRAM is at `l1-pos`!
                  (persist-l1-base! l1-all-e l1-pos l1-all-tk)
                  ;; Wave 3: all `L2`/`L3` detail overlays in ONE single coalesced wave!
                  (let ((det-ts (apply append (map (lambda (v) (vector-ref v 3)) det-vs))))
                    (run-pf! det-ts end-pos)
                    (let* ((tip-sl (if (and pool (fx> end-pos 0))
                                     (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1))
                           (dn     (length det-vs))
                           (det-e  (let lp ((xs det-vs) (i 0) (acc '()))
                                     (if (null? xs) (reverse acc)
                                       (let ((v (car xs)))
                                         (lp (cdr xs) (fx+ i 1)
                                             (cons (make-folded-cut-prefix-entry
                                                     (vector-ref v 0) (vector-ref v 1) (vector-ref v 2)
                                                     corpus-epoch (vector-ref v 4)
                                                     (if (fx= (fx+ i 1) dn) tip-sl -1))
                                                   acc)))))))
                      (values (append l1-all-e det-e) end-pos
                              (append init-toks new-toks) pf-tot hits misses))))))))))))

(.def EpistemicStratumGdnKeyframeCoordinator.
  feature-name:              'stratum-prefix-l1-spine-and-bounded-gdn-keyframes
  implementation-name:       'l1-base-packstore-reuse-and-three-wave-gdn-keyframes
  try-mount-l1-base!:        gk-try-mount-l1-base!
  prepare-prefix-for-cut!:   gk-prepare-prefix-for-cut!
  prefill-with-keyframes!:   gk-prefill-sections-with-l1-keyframes!)
