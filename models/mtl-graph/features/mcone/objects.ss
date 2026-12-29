;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/objects
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Live GPU execution objects driven by `:clan/poo` policy prototypes:
;;; cached PSO pre-warm, leading-spine zero-compaction adaptive evaluation,
;;; multi-row UMA Top-2 harvesting, and zero-blit lazy checkpoint rollout.

(import :std/iter
        (only-in :clan/poo/object .o .@ .cc object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "../../func.ss" "../../session-lineage.ss"
        "../../whitebox-repulsion-session.ss" "../../mcone-autonomous-search.ss"
        "./types.ss" "./draft.ss" "./scratch.ss" "./calibrator.ss" "./spine.ss" "./func.ss")

(export mcone-prewarm-compaction-psos! mcone-eval-and-promote-adaptive!
        mcone-eval-and-promote-depth2! mcone-run-speculative-multi-root-search!
        MconeFeatureExports EnableMconeFeature mcone-objects-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def (mcone-prewarm-compaction-psos! prog-or-sess)
  (mcone-prewarm-compaction-psos-once! prog-or-sess))

(def (%extract-frontier! g tenc k row-idx excl fast?)
  (if fast?
    (mcone-extract-fast-topk-frontier! g tenc k row-idx: row-idx exclude-toks: excl)
    (mtl-graph-extract-live-topk-frontier! g tenc k row-idx: row-idx exclude-toks: excl)))

(def (%ctx-tail2 hist seed-toks)
  (let* ((src (if (fx>= (length hist) 2) hist (append seed-toks hist)))
         (t2  (tail-up-to src 2)))
    (cond
     ((fx>= (length t2) 2) (values (car t2) (cadr t2)))
     ((fx=  (length t2) 1) (values -1 (car t2)))
     (else (values -1 -1)))))

;; Evaluate & promote an entropy-adaptive variable-depth (or balanced depth-2)
;; multi-root speculative tree in ONE `is_tree = 1` wave + ONE `1CB` commit
;; using the per-program zero-allocation scratch workspace.
(def (mcone-eval-and-promote-adaptive!
       sess (root-toks : :list) (root-vals : :list) (margin : :flonum) (frontier-w : :fixnum)
       policy: (policy :~ object? := MconeAdaptiveTreePolicy.) round-idx: (ri : :fixnum := 0)
       ctx-p2: (ctx-p2 : :fixnum := -1) ctx-p1: (ctx-p1 : :fixnum := -1)
       recent-hist: (rhist : :list := '()) exclude-toks: (excl : :list := '())
       draft-cache: (dcache #f) child-draft-fn: (child-fn #f)
       spine-draft-fn: (spine-fn #f) on-commit-fn: (commit-fn #f))
  (let* ((g      (vector-ref sess 2)) (tenc (vector-ref sess 14))
         (ws     (mcone-get-scratch-workspace! g (graph-tape-encoder-last-lm-nb tenc)))
         (has-r? (and (gpu-prog-has-recurrent? g) #t)) (pre-p (gpu-prog-pos g))
         (gamma  (as-flonum-or (.@ policy gamma) 0.5)) (rpen (as-flonum-or (.@ policy rep-penalty) 1.5))
         (fast?  (and (.@ policy use-fast-topk?) #t)) (harv? (and (.@ policy harvest-multi-row-topk?) #t))
         (dpol   (if (object? (.@ policy draft-policy)) (.@ policy draft-policy) MconeDraftPredictorPolicy.))
         (fail   (lambda (rc nr tot xb w hit? ncmp? ems pms)
                   (values
                     (make-mcone-depth2-eval-outcome
                       rc nr tot xb w hit? 0 '() -1 '() '() 0.0 ncmp? ems pms pre-p pre-p)
                     'failed 1))))
    (let-values (((ok? plan)
                  (mcone-build-adaptive-tree-plan
                    root-toks root-vals margin ctx-p2 ctx-p1 dcache pre-p
                    (gpu-prog-max-seq g) has-r?
                    policy: policy round-idx: ri child-draft-fn: child-fn spine-draft-fn: spine-fn
                    reuse-st: (mcone-scratch-workspace-tree-st ws)
                    rof-buf: (mcone-scratch-workspace-rof-buf ws)
                    sm-buf: (mcone-scratch-workspace-sm-buf ws))))
      (if (not ok?)
        (fail -4 (length root-toks) 0 -1 -1 #f #f 0.0 0.0)
        (let* ((st (mcone-adaptive-tree-plan-st plan)) (nr (mcone-adaptive-tree-plan-root-count plan))
               (tot (mcone-adaptive-tree-plan-total-nodes plan)) (xb (mcone-adaptive-tree-plan-cross-bits plan))
               (mtag (mcone-adaptive-tree-plan-mode-tag plan)) (pdep (mcone-adaptive-tree-plan-primary-depth plan))
               (rts (mcone-adaptive-tree-plan-root-tokens plan)) (rvs (take-up-to root-vals nr))
               (ridxs (mcone-adaptive-tree-plan-root-indices plan))
               (nops (gpu-prog-op-count g)) (vbuf (mcone-scratch-workspace-vbuf ws))
               (cout (mcone-scratch-workspace-cout-buf ws)) (vout (mcone-scratch-workspace-vout-buf ws))
               (st4 (mcone-scratch-workspace-st4-buf ws)) (t0 (host-clock-now-s))
               (_sp (gpu-prog-set-pos! g pre-p))
               (r0  (gpu-prog-begin-wave! g (emmu-kv-tree-state-eff-tokens st) tot
                                          (if has-r? 1 0) (emmu-kv-tree-state-plan-u8 st)))
               (ro-m (gpu-program-wave-gdn-readonly? g))
               (tk (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops tot pre-p 1 0) -1))
               (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
               (r2 (if (fx= r1 0) (gpu-prog-end-wave! g tot 1 0 cout st4) -1))
               (ems (fl* 1000.0 (fl- (host-clock-now-s) t0))))
          (when (and (fx= r2 0) (fx>= vbuf 0)) (gpu-prog-read-f32! g vbuf 0 vout tot))
          (if (or (not (fx= r2 0)) (and has-r? (not (fx= ro-m 2))))
            (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                   (fail (if (not (fx= r2 0)) r2 -5) nr tot xb -1 #f #f ems 0.0))
            (let ((win-v (mcone-score-best-root-at-indices rts rvs ridxs cout vout rhist gamma rpen)))
              (cond
               ((mcone-draft-state? dcache)
                (mcone-draft-learn-wave! dcache ctx-p2 ctx-p1
                  (mcone-adaptive-tree-plan-node-tokens plan)
                  (mcone-adaptive-tree-plan-node-parents plan) cout tot policy: dpol))
               ((hash-table? dcache)
                (for ((r (in-range nr)) (rs (in-list ridxs)))
                  (mcone-draft-cache-learn! dcache (list-ref rts r) (s32vector-ref cout rs)))))
              (let-values (((acc-path ctoks frow next-tok)
                            (mcone-verify-winning-subtree-prefix plan win-v cout)))
                (let* ((n-acc (length acc-path)) (hit? (fx>= n-acc 2)))
                  (let-values (((fok? nft nfv nmg)
                                (%extract-frontier! g tenc frontier-w frow excl fast?)))
                    (when (and fok? harv? (mcone-draft-state? dcache))
                      (mcone-harvest-frontier-secondary!
                        dcache (mcone-adaptive-tree-plan-node-tokens plan) frow nft))
                    (if (or (not fok?) (null? nft))
                      (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                             (fail -5 nr tot xb win-v hit? #f ems 0.0))
                      (let-values (((pok? n-acc2 ncmp?)
                                    (mcone-prepare-adaptive-promotion! st acc-path pre-p)))
                        (if (not pok?)
                          (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                                 (fail -6 nr tot xb win-v hit? #f ems 0.0))
                          (let* ((need-rep? (and has-r? (fx> tot 1)))
                                 (inc-res?  (and need-rep? (gpu-prog-has-ple? g)))
                                 (ct0       (host-clock-now-s))
                                 (_sp0      (gpu-prog-set-pos! g pre-p))
                                 (crc       (if (or ncmp? need-rep?)
                                              (gpu-prog-commit-wave-1cb!
                                                g n-acc2 inc-res? (emmu-kv-tree-state-plan-u8 st) ncmp? need-rep?)
                                              0))
                                 (pms       (fl* 1000.0 (fl- (host-clock-now-s) ct0))))
                            (set! (gpu-program-wave-gdn-readonly? g) 0)
                            (if (not (fx= crc 0))
                              (fail crc nr tot xb win-v hit? ncmp? ems pms)
                            (let ((post-p (fx+ pre-p n-acc2)))
                              (gpu-prog-set-pos! g post-p)
                              (vector-set! sess 7 next-tok) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                              (when (procedure? commit-fn) (commit-fn n-acc2 acc-path next-tok))
                              (values (make-mcone-depth2-eval-outcome
                                        0 nr tot xb win-v hit? n-acc2 ctoks next-tok
                                        nft nfv nmg ncmp? ems pms pre-p post-p)
                                      mtag pdep)))))))))))))))))

;; Backward-compatible depth-2 direct evaluator delegating to adaptive engine.
(def (mcone-eval-and-promote-depth2!
       sess (root-toks : :list) (root-vals : :list) (child-toks : :list) (frontier-w : :fixnum)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.)
       recent-hist: (rhist : :list := '())
       exclude-toks: (excl : :list := '())
       draft-cache: (dcache #f))
  (let-values (((ev _m _d)
                (mcone-eval-and-promote-adaptive!
                  sess root-toks root-vals 0.0 frontier-w
                  policy: (.cc policy adaptive-tree?: #f)
                  recent-hist: rhist exclude-toks: excl draft-cache: dcache
                  child-draft-fn: (lambda (_ri _rts _rvs _c) child-toks))))
    ev))

(def (%lazy-escape-basin! sess pool cert-slot synced? unified-floor steer-l eff-a ri rw excl fast?)
  (let* ((g (vector-ref sess 2)) (tenc (vector-ref sess 14)) (tr0 (host-clock-now-s))
         (snap-src (if (and (not synced?) (fx>= cert-slot 0))
                     (mtl-graph-session-snapshot-slot! sess cert-slot (fx+ (fx* ri 2) 20))
                     cert-slot)))
    (if (fx< snap-src 0) (values #f cert-slot '() 0.0 '() '() 0.0)
      (let-values (((_rc _p _e rtok-pre) (gdn-pool-restore-slot! pool snap-src unified-floor)))
        (let-values (((_rn v-bad _rtoks) (mtl-graph-session-record-dead-basin! sess steer-l 3)))
          (let-values (((eok? _ru _au etoks _p0 _p1 _n0 _n1 _rp)
                        (mtl-graph-session-bounded-repulsion-escape!
                          sess snap-src unified-floor steer-l v-bad (lambda (ts) (pair? ts))
                          max-retries: 1 base-alpha: eff-a repel-steps: 2 decode-steps: 2)))
            (let ((eslot (if eok? (mtl-graph-session-snapshot-slot! sess snap-src (fx+ (fx* ri 2) 21)) -1))
                  (rms   (fl* 1000.0 (fl- (host-clock-now-s) tr0)))
                  (fed-e (if (and eok? (pair? etoks)) (list rtok-pre (car etoks)) '())))
              (if (or (not eok?) (fx< eslot 0)) (values #f snap-src '() rms '() '() 0.0)
                (let-values (((fok? ft2 fv2 mg2) (%extract-frontier! g tenc rw 0 excl fast?)))
                  (if (and fok? (fx= (car ft2) (vector-ref sess 7)))
                    (values #t eslot fed-e rms ft2 fv2 mg2)
                    (values #f snap-src '() rms '() '() 0.0)))))))))))

;; End-to-end POO policy-driven Multi-Root Speculative Search (supports both
;; `MconeSpeculativeDepth2Policy.` and `MconeAdaptiveTreePolicy.` + zero-GPU
;; prompt-prefix suffix seeding + zero-allocation cached scratch workspace).
(def (mcone-run-speculative-multi-root-search!
       sess (init-slot-id : :fixnum) (unified-floor : :fixnum)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.)
       exclude-toks: (excl : :list := '()) seed-tokens: (seed-toks : :list := '())
       initial-frontier: (init-front #f) draft-cache: (opt-cache #f)
       calibrator: (cal #f) frontier-out: (fout #f) skip-draft-seed?: (skip-seed? : :boolean := #f)
       child-draft-fn: (child-fn #f) spine-draft-fn: (spine-fn #f)
       on-commit-fn: (commit-fn #f) on-sync-fn: (sync-fn #f) basin-trigger-fn: (basin-fn #f))
  (unless (mtl-graph-session-vector? sess)
    (error "mcone-run-speculative-multi-root-search!: invalid session vector" sess))
  (let* ((g (vector-ref sess 2)) (tenc (vector-ref sess 14)) (pool (mtl-graph-session-gdn-pool sess))
         (has-r? (and (gpu-prog-has-recurrent? g) #t)) (max-k (quotient (mcone-policy-slot-cap policy has-r?) 2))
         (n-rounds (as-fixnum-or (.@ policy rounds) 2)) (root-w (as-fixnum-or (.@ policy root-width) 4))
         (mrep (clamp-fixnum (as-fixnum-or (.@ policy max-repulsions) 2) 0 2))
         (steer-l (as-fixnum-or (.@ policy steer-layer) 16))
         (eff-a (clamp-flonum (.@ policy repulsion-alpha) 1.0 2.5)) (a-bps (flonum->bps eff-a))
         (warm-row (as-fixnum-or (.@ policy warm-row-idx) 0)) (allow-w? (and (.@ policy allow-warm-entry?) #t))
         (lazy-cp? (and (.@ policy lazy-checkpoint?) #t)) (prewarm? (and (.@ policy prewarm-compaction?) #t))
         (fast? (and (.@ policy use-fast-topk?) #t)) (gen-dig (.@ policy genesis-digest))
         (dpol (if (object? (.@ policy draft-policy)) (.@ policy draft-policy) MconeDraftPredictorPolicy.))
         (dcache (cond ((mcone-draft-state? opt-cache) opt-cache)
                       ((hash-table? opt-cache) opt-cache)
                       (else (new-mcone-draft-state))))
         (t-all0 (host-clock-now-s)))
    (when (and (not skip-seed?) (mcone-draft-state? dcache) (pair? seed-toks))
      (mcone-draft-seed-tokens! dcache seed-toks policy: dpol))
    (if (or (fx< n-rounds 1) (fx< root-w 2) (fx> root-w max-k))
      (let ((p (gpu-prog-pos g)))
        (make-mcone-spec-search-outcome
          -4 0 0 #f lazy-cp? 0 0 0 0 0 0 p p 0 '() (vector-ref sess 7) 0 0 #f '() '() 0.0))
      (let-values (((_pw-ok pw-cnt _pw-ms)
                    (if prewarm? (mcone-prewarm-compaction-psos-once! g) (values #t 0 0.0))))
        (let-values (((rc0 sp _ep0 rtok0)
                      (if (fx>= init-slot-id 0)
                        (gdn-pool-restore-slot! pool init-slot-id unified-floor)
                        (values 0 (gpu-prog-pos g) 0 (vector-ref sess 7)))))
          (if (not (fx= rc0 0))
            (make-mcone-spec-search-outcome
              rc0 0 0 #f lazy-cp? pw-cnt 0 0 0 0 0 sp sp 0 '() -1 0 0 #f '() '() 0.0)
            (begin
              (when (procedure? sync-fn) (sync-fn sp (fx< init-slot-id 0)))
              (let-values (((warm? w-ft w-fv w-mg)
                          (cond
                           ((and (list? init-front) (fx= (length init-front) 3)
                                 (list? (car init-front)) (fx>= (length (car init-front)) root-w)
                                 (fx= (caar init-front) rtok0))
                            (values #t (take-up-to (car init-front) root-w)
                                    (take-up-to (cadr init-front) root-w) (caddr init-front)))
                           ((and allow-w? (fx>= warm-row 0))
                            (let-values (((fok? ft fv mg)
                                          (%extract-frontier! g tenc root-w warm-row excl fast?)))
                              (if (and fok? (pair? ft) (fx= (car ft) rtok0))
                                (values #t ft fv mg)
                                (values #f '() '() 0.0))))
                           (else (values #f '() '() 0.0)))))
              (let lp ((ri 0) (cert-slot init-slot-id) (synced? #t) (cert-tcomm 0) (cert-hist '())
                       (ftoks w-ft) (fvals w-fv) (mrg w-mg)
                       (healthy-blits 0) (tot-seeds 0) (spec-hits 0) (spec-misses 0)
                       (tcomm 0) (hist '()) (ltok rtok0)
                       (rep-used 0) (pdig gen-dig) (digs '()) (tel '()))
                (if (fx>= ri n-rounds)
                  (begin
                    (when (box? fout) (set-box! fout (list ftoks fvals mrg)))
                    (make-mcone-spec-search-outcome
                      0 ri ri warm? lazy-cp? pw-cnt healthy-blits tot-seeds 0 spec-hits spec-misses
                      sp (gpu-prog-pos g) tcomm hist ltok rep-used 0 #f (reverse digs) (reverse tel)
                      (fl* 1000.0 (fl- (host-clock-now-s) t-all0))))
                  (let ((rollback!
                          (lambda (erc)
                            (set! (gpu-program-wave-gdn-readonly? g) 0)
                            (let-values (((_rr rbp _ep rt)
                                          (if (fx>= cert-slot 0)
                                            (gdn-pool-restore-slot! pool cert-slot unified-floor)
                                            (values 0 (gpu-prog-pos g) 0 (vector-ref sess 7)))))
                              (vector-set! sess 7 rt) (vector-set! sess 8 #t) (vector-set! sess 9 #f)
                              (make-mcone-spec-search-outcome
                                erc ri ri warm? lazy-cp? pw-cnt healthy-blits tot-seeds 0
                                spec-hits spec-misses sp rbp cert-tcomm cert-hist rt
                                rep-used 0 #t (reverse digs) (reverse tel)
                                (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))))))
                    (let-values (((dead? b-rsn)
                                  (if (procedure? basin-fn)
                                    (let ((r (basin-fn ri hist mrg)))
                                      (values (and r #t) (if (string? r) r (if r "custom_basin" "healthy"))))
                                    (mtl-graph-detect-dead-basin hist margin: mrg))))
                      (let-values (((esc-ok? work-slot work-sync? esc-toks rep-now? rep-ms ft2 fv2 mg2)
                                    (if (and dead? (fx< rep-used mrep) (fx>= cert-slot 0))
                                      (let-values (((ok2 esl fde rms nft nfv nmg)
                                                    (%lazy-escape-basin!
                                                      sess pool cert-slot synced? unified-floor
                                                      steer-l eff-a ri root-w excl fast?)))
                                        (values ok2 esl ok2 fde ok2 rms nft nfv nmg))
                                      (values #t cert-slot synced? '() #f 0.0 ftoks fvals mrg))))
                        (if (not esc-ok?)
                          (rollback! -9)
                          (let* ((cold-r0? (and (fx= ri 0) (not warm?) (not rep-now?)))
                                 (hist2    (append hist esc-toks))
                                 (tcomm2   (fx+ tcomm (length esc-toks)))
                                 (nrep     (if rep-now? (fx+ rep-used 1) rep-used))
                                 (more?    (fx< (fx+ ri 1) n-rounds)))
                            (let-values (((s-ok? rft rfv rmg r-seeds sms)
                                          (if cold-r0?
                                            (let-values (((src cft cfv cmg sm _sp0)
                                                          (mtl-graph-seed-live-frontier!
                                                            sess work-slot unified-floor root-w exclude-toks: excl)))
                                              (values (fx= src 0) cft cfv cmg 1 sm))
                                            (values #t ft2 fv2 mg2 0 0.0))))
                              (if (not s-ok?)
                                (rollback! -5)
                                (let-values (((cp2 cp1) (%ctx-tail2 hist2 seed-toks)))
                                  (let ((rpol (if (mcone-calibrator-state? cal)
                                                (mcone-calibrator-effective-policy cal policy has-r?)
                                                policy)))
                                    (let-values (((ev mtag pdep)
                                                  (mcone-eval-and-promote-adaptive!
                                                    sess rft rfv rmg root-w policy: rpol
                                                    round-idx: ri ctx-p2: cp2 ctx-p1: cp1
                                                    recent-hist: (tail-up-to hist2 8)
                                                    exclude-toks: excl draft-cache: dcache
                                                    child-draft-fn: child-fn
                                                    spine-draft-fn: spine-fn on-commit-fn: commit-fn)))
                                      (if (not (fx= (mcone-depth2-eval-outcome-rc ev) 0))
                                        (rollback! (mcone-depth2-eval-outcome-rc ev))
                                        (let* ((do-blit? (and more? (not lazy-cp?) (fx>= work-slot 0)))
                                               (nblits   (if do-blit? (fx+ healthy-blits 1) healthy-blits))
                                               (hit?     (mcone-depth2-eval-outcome-spec-hit? ev))
                                               (n-acc    (mcone-depth2-eval-outcome-committed-len ev))
                                               (p0       (mcone-depth2-eval-outcome-pre-pos ev))
                                               (p1       (mcone-depth2-eval-outcome-post-pos ev))
                                               (wgi      (mcone-depth2-eval-outcome-win-index ev))
                                               (cal-bps  (if (mcone-calibrator-state? cal)
                                                           (mcone-calibrator-observe! cal n-acc mtag) -1)))
                                          (let-values (((cok? rcm rdig)
                                                        (mcone-certify-speculative-round
                                                          ri (mcone-depth2-eval-outcome-root-count ev)
                                                          (count-unique-fixnums (take-up-to rft (mcone-depth2-eval-outcome-root-count ev)))
                                                          (mcone-depth2-eval-outcome-wave-nodes ev)
                                                          has-r? (mcone-depth2-eval-outcome-cross-bits ev)
                                                          warm? (fx> ri 0) lazy-cp? nblits r-seeds 0
                                                          nrep mrep rep-now? a-bps 0 #t hit?
                                                          p0 n-acc p1 (gpu-program-wave-gdn-readonly? g) wgi pdig
                                                          policy: rpol max-prefix-depth: (fxmax 2 pdep))))
                                            (if (not cok?)
                                              (rollback! -7)
                                              (let* ((nslot (if do-blit?
                                                              (mtl-graph-session-snapshot-slot! sess work-slot (fx+ (fx* ri 2) 22))
                                                              work-slot))
                                                     (comm-r (mcone-depth2-eval-outcome-promoted-tokens ev))
                                                     (nhist  (append hist2 comm-r))
                                                     (ntc    (fx+ tcomm2 n-acc))
                                                     (rec (hash ("round" ri) ("mode" (symbol->string mtag))
                                                                ("primary_depth" pdep) ("root_count" (mcone-depth2-eval-outcome-root-count ev))
                                                                ("wave_nodes" (mcone-depth2-eval-outcome-wave-nodes ev)) ("spec_hit" hit?)
                                                                ("committed_len" n-acc) ("promoted_tokens" comm-r)
                                                                ("calibrator_ewma_bps" cal-bps) ("leading_spine" (and (.@ rpol leading-spine?) #t))
                                                                ("needs_compact" (mcone-depth2-eval-outcome-needs-compact? ev))
                                                                ("seed_waves" r-seeds) ("lazy_checkpoint" lazy-cp?)
                                                                ("round_blit" do-blit?) ("frontier_margin" rmg)
                                                                ("basin_detected" dead?) ("basin_reason" b-rsn)
                                                                ("repulsed" rep-now?) ("repulsion_ms" rep-ms)
                                                                ("added_prompt_tokens" 0) ("selected_index" wgi)
                                                                ("next_token" (mcone-depth2-eval-outcome-next-token ev))
                                                                ("pre_pos" p0) ("post_pos" p1) ("seed_ms" sms)
                                                                ("eval_ms" (mcone-depth2-eval-outcome-eval-ms ev))
                                                                ("promote_ms" (mcone-depth2-eval-outcome-promote-ms ev))
                                                                ("cert_mask" rcm) ("digest" rdig))))
                                                (if (and do-blit? (fx< nslot 0))
                                                  (rollback! -8)
                                                  (lp (fx+ ri 1) nslot (or do-blit? (and work-sync? (fx= n-acc 0)))
                                                      (if do-blit? ntc (if rep-now? tcomm2 cert-tcomm))
                                                      (if do-blit? nhist (if rep-now? hist2 cert-hist))
                                                      (mcone-depth2-eval-outcome-frontier-tokens ev)
                                                      (mcone-depth2-eval-outcome-frontier-values ev)
                                                      (mcone-depth2-eval-outcome-frontier-margin ev)
                                                      nblits (fx+ tot-seeds r-seeds)
                                                      (if hit? (fx+ spec-hits 1) spec-hits)
                                                      (if hit? spec-misses (fx+ spec-misses 1))
                                                      ntc nhist (mcone-depth2-eval-outcome-next-token ev)
                                                      nrep rdig (cons rdig digs) (cons rec tel))))))))))))))))))))))))))))

;; ============================================================================
;; Yuanxu POO Feature Exports & Refinement
;; ============================================================================

(def MconeFeatureExports
  (force-object
    (.o feature: 'mcone
        implementation: 'mcone-speculative-multi-root-search
        policy: MconeSpeculativeDepth2Policy. adaptive-policy: MconeAdaptiveTreePolicy.
        draft-policy: MconeDraftPredictorPolicy. calibrator-policy: MconeCalibratorPolicy.
        stream-policy: MconeStreamPolicy. neural-spine-policy: MconeNeuralSpinePolicy.
        zero-seed-policy: MconeZeroSeedPolicy.
        new-draft-state: new-mcone-draft-state draft-seed-tokens!: mcone-draft-seed-tokens!
        new-calibrator: new-mcone-calibrator-state harvest-wave-topk!: mcone-harvest-wave-topk-draft!
        extract-fast-topk!: mcone-extract-fast-topk-frontier!
        prewarm-compaction-psos!: mcone-prewarm-compaction-psos!
        build-depth2-plan: mcone-build-depth2-plan build-adaptive-tree-plan: mcone-build-adaptive-tree-plan
        prepare-depth2-promotion!: mcone-prepare-depth2-promotion!
        prepare-adaptive-promotion!: mcone-prepare-adaptive-promotion!
        certify-speculative-round: mcone-certify-speculative-round
        eval-and-promote-adaptive!: mcone-eval-and-promote-adaptive!
        eval-and-promote-depth2!: mcone-eval-and-promote-depth2!
        run-speculative-search!: mcone-run-speculative-multi-root-search!)))

(def (EnableMconeFeature (base :~ object?))
  (.cc base mcone: MconeFeatureExports))

(def (mcone-objects-sealed?) => :boolean
  (and (mcone-types-sealed?) (object? MconeFeatureExports)))
