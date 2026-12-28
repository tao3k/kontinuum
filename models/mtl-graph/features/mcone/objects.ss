;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/objects
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Live GPU execution objects driven by `:clan/poo` policy prototypes:
;;;   1. `mcone-prewarm-compaction-psos!` (resolves Metal compaction & GDN
;;;      replay PSOs once at init, crushing cold compaction tail spikes).
;;;   2. `mcone-eval-and-promote-depth2!` (single `is_tree = 1` wave over
;;;      `K` roots + `K` speculative children, lossless `n_acc in {1, 2}`
;;;      `1CB` commit, UMA frontier extraction, online draft cache learning).
;;;   3. `mcone-run-speculative-multi-root-search!` (zero-blit lazy
;;;      copy-on-repulsion checkpoint rollout returning `mcone-spec-search-outcome`).

(import :std/iter
        (only-in :clan/poo/object .o .@ .cc object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        "../../func.ss"
        "../../session-lineage.ss"
        "../../whitebox-repulsion-session.ss"
        "../../mcone-autonomous-search.ss"
        "./types.ss"
        "./func.ss")

(export
  mcone-prewarm-compaction-psos!
  mcone-eval-and-promote-depth2!
  mcone-run-speculative-multi-root-search!
  MconeFeatureExports
  EnableMconeFeature
  mcone-objects-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def %mcone-compaction-pso-names
  '("mg_kv_compact_tree"
    "mg_compact_rows_by_plan"
    "mg_gdn_conv1d_silu_b"
    "mg_gdn_l2norm_qk_b"
    "mg_gdn_recurrence_b1"
    "mg_gdn_recurrence_narrow_b"
    "mg_gdn_recurrence_b"))

(def (mcone-prewarm-compaction-psos! prog-or-sess)
  (let* ((g    (if (mtl-graph-session-vector? prog-or-sess) (vector-ref prog-or-sess 2) prog-or-sess))
         (t0   (host-clock-now-s))
         (psos (if (gpu-prog-has-ple? g)
                 (cons "mg_ple_gate_and_conv_b" %mcone-compaction-pso-names)
                 %mcone-compaction-pso-names))
         (warm (for/fold (n 0) ((name (in-list psos)))
                 (if (fx>= (gpu-prog-resolve-pso! g 1 name -1 0 0 0 0) 0) (fx+ n 1) n)))
         (ms   (fl* 1000.0 (fl- (host-clock-now-s) t0))))
    (values (fx>= warm 2) warm ms)))

(def (mcone-eval-and-promote-depth2!
       sess (root-toks : :list) (root-vals : :list) (child-toks : :list) (frontier-w : :fixnum)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.)
       recent-hist: (rhist : :list := '())
       exclude-toks: (excl : :list := '())
       draft-cache: (dcache #f))
  (let* ((g      (vector-ref sess 2)) (tenc (vector-ref sess 14))
         (has-r? (and (gpu-prog-has-recurrent? g) #t))
         (pre-p  (gpu-prog-pos g))
         (nr     (length root-toks))
         (gamma  (as-flonum-or (.@ policy gamma) 0.5))
         (rpen   (as-flonum-or (.@ policy rep-penalty) 1.5))
         (fail   (lambda (rc tot xb w hit? ncmp? ems pms)
                   (make-mcone-depth2-eval-outcome
                     rc nr tot xb w hit? 0 '() -1 '() '() 0.0 ncmp? ems pms pre-p pre-p))))
    (let-values (((ok? st tot xb)
                  (mcone-build-depth2-plan
                    root-toks child-toks pre-p (gpu-prog-max-seq g) has-r? policy: policy)))
      (if (not ok?)
        (fail -4 tot xb -1 #f #f 0.0 0.0)
        (let* ((nops (gpu-prog-op-count g))
               (vbuf (mtl-graph-find-lmhead-val-buf g))
               (cout (make-s32vector tot -1))
               (st4  (make-u32vector 4 0))
               (vout (make-f32vector tot 0.0))
               (t0   (host-clock-now-s))
               (_sp  (gpu-prog-set-pos! g pre-p))
               (r0   (gpu-prog-begin-wave!
                       g (emmu-kv-tree-state-eff-tokens st) tot
                       (if has-r? 1 0) (emmu-kv-tree-state-plan-u8 st)))
               (ro-m (gpu-program-wave-gdn-readonly? g))
               (tk   (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops tot pre-p 1 0) -1))
               (r1   (if (fx>= tk 0) (gpu-prog-wait-ticket! g tk) -1))
               (r2   (if (fx= r1 0) (gpu-prog-end-wave! g tot 1 0 cout st4) -1))
               (ems  (fl* 1000.0 (fl- (host-clock-now-s) t0))))
          (when (and (fx= r2 0) (fx>= vbuf 0)) (gpu-prog-read-f32! g vbuf 0 vout tot))
          (if (or (not (fx= r2 0)) (and has-r? (not (fx= ro-m 2))))
            (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                   (fail (if (not (fx= r2 0)) r2 -5) tot xb -1 #f #f ems 0.0))
            (let* ((win-v    (mcone-score-best-root root-toks root-vals cout vout rhist gamma rpen))
                   (w-rtok   (list-ref root-toks win-v))
                   (w-ctok   (list-ref child-toks win-v))
                   (w-pred   (s32vector-ref cout win-v))
                   (hit?     (fx= w-pred w-ctok))
                   (frow     (if hit? (fx+ nr win-v) win-v))
                   (next-tok (s32vector-ref cout frow))
                   (ctoks    (if hit? (list w-rtok w-ctok) (list w-rtok))))
              (when (hash-table? dcache)
                (mcone-draft-cache-learn! dcache w-rtok w-pred)
                (when hit? (mcone-draft-cache-learn! dcache w-ctok next-tok)))
              (let-values (((fok? nft nfv nmg)
                            (mtl-graph-extract-live-topk-frontier!
                              g tenc frontier-w row-idx: frow exclude-toks: excl)))
                (if (or (not fok?) (null? nft))
                  (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                         (fail -5 tot xb win-v hit? #f ems 0.0))
                  (let-values (((pok? n-acc ncmp? _acc-path)
                                (mcone-prepare-depth2-promotion! st nr win-v hit? pre-p)))
                    (if (not pok?)
                      (begin (set! (gpu-program-wave-gdn-readonly? g) 0)
                             (fail -6 tot xb win-v hit? #f ems 0.0))
                      (let* ((need-rep? (and has-r? (fx> tot 1)))
                             (inc-res?  (and need-rep? (gpu-prog-has-ple? g)))
                             (ct0       (host-clock-now-s))
                             (_sp0      (gpu-prog-set-pos! g pre-p))
                             (crc       (if (or ncmp? need-rep?)
                                          (gpu-prog-commit-wave-1cb!
                                            g n-acc inc-res? (emmu-kv-tree-state-plan-u8 st) ncmp? need-rep?)
                                          0))
                             (pms       (fl* 1000.0 (fl- (host-clock-now-s) ct0))))
                        (set! (gpu-program-wave-gdn-readonly? g) 0)
                        (if (not (fx= crc 0))
                          (fail crc tot xb win-v hit? ncmp? ems pms)
                          (let ((post-p (fx+ pre-p n-acc)))
                            (gpu-prog-set-pos! g post-p)
                            (vector-set! sess 7 next-tok)
                            (vector-set! sess 8 #t)
                            (vector-set! sess 9 #f)
                            (make-mcone-depth2-eval-outcome
                              0 nr tot xb win-v hit? n-acc ctoks next-tok
                              nft nfv nmg ncmp? ems pms pre-p post-p)))))))))))))))

(def (%lazy-escape-basin! sess pool cert-slot synced? unified-floor steer-l eff-a ri rw excl)
  (let* ((g (vector-ref sess 2)) (tenc (vector-ref sess 14)) (tr0 (host-clock-now-s))
         (snap-src (if (and (not synced?) (fx>= cert-slot 0))
                     (mtl-graph-session-snapshot-slot! sess cert-slot (fx+ (fx* ri 2) 20))
                     cert-slot)))
    (if (fx< snap-src 0)
      (values #f cert-slot '() 0.0 '() '() 0.0)
      (let-values (((_rc _p _e rtok-pre) (gdn-pool-restore-slot! pool snap-src unified-floor)))
        (let-values (((_rn v-bad _rtoks) (mtl-graph-session-record-dead-basin! sess steer-l 3)))
          (let-values (((eok? _ru _au etoks _p0 _p1 _n0 _n1 _rp)
                        (mtl-graph-session-bounded-repulsion-escape!
                          sess snap-src unified-floor steer-l v-bad (lambda (ts) (pair? ts))
                          max-retries: 1 base-alpha: eff-a repel-steps: 2 decode-steps: 2)))
            (let ((eslot (if eok? (mtl-graph-session-snapshot-slot! sess snap-src (fx+ (fx* ri 2) 21)) -1))
                  (rms   (fl* 1000.0 (fl- (host-clock-now-s) tr0)))
                  (fed-e (if (and eok? (pair? etoks)) (list rtok-pre (car etoks)) '())))
              (if (or (not eok?) (fx< eslot 0))
                (values #f snap-src '() rms '() '() 0.0)
                (let-values (((fok? ft2 fv2 mg2)
                              (mtl-graph-extract-live-topk-frontier!
                                g tenc rw row-idx: 0 exclude-toks: excl)))
                  (if (and fok? (fx= (car ft2) (vector-ref sess 7)))
                    (values #t eslot fed-e rms ft2 fv2 mg2)
                    (values #f snap-src '() rms '() '() 0.0)))))))))))

;; End-to-end POO policy-driven Multi-Root Depth-2 Speculative Search.
(def (mcone-run-speculative-multi-root-search!
       sess (init-slot-id : :fixnum) (unified-floor : :fixnum)
       policy: (policy :~ object? := MconeSpeculativeDepth2Policy.)
       exclude-toks: (excl : :list := '())
       initial-frontier: (init-front #f)
       draft-cache: (opt-cache #f)
       child-draft-fn: (child-fn #f)
       basin-trigger-fn: (basin-fn #f))
  (unless (mtl-graph-session-vector? sess)
    (error "mcone-run-speculative-multi-root-search!: invalid session vector" sess))
  (let* ((g        (vector-ref sess 2)) (tenc (vector-ref sess 14))
         (pool     (mtl-graph-session-gdn-pool sess))
         (has-r?   (and (gpu-prog-has-recurrent? g) #t))
         (max-k    (quotient (mcone-policy-slot-cap policy has-r?) 2))
         (n-rounds (as-fixnum-or (.@ policy rounds) 2))
         (root-w   (as-fixnum-or (.@ policy root-width) 4))
         (mrep     (clamp-fixnum (as-fixnum-or (.@ policy max-repulsions) 2) 0 2))
         (steer-l  (as-fixnum-or (.@ policy steer-layer) 16))
         (eff-a    (clamp-flonum (.@ policy repulsion-alpha) 1.0 2.5))
         (a-bps    (flonum->bps eff-a))
         (warm-row (as-fixnum-or (.@ policy warm-row-idx) 0))
         (allow-w? (and (.@ policy allow-warm-entry?) #t))
         (lazy-cp? (and (.@ policy lazy-checkpoint?) #t))
         (prewarm? (and (.@ policy prewarm-compaction?) #t))
         (gen-dig  (.@ policy genesis-digest))
         (dcache   (if (hash-table? opt-cache) opt-cache (make-mcone-draft-cache)))
         (t-all0   (host-clock-now-s)))
    (if (or (fx< n-rounds 1) (fx< root-w 2) (fx> root-w max-k))
      (let ((p (gpu-prog-pos g)))
        (make-mcone-spec-search-outcome
          -4 0 0 #f lazy-cp? 0 0 0 0 0 0 p p 0 '() (vector-ref sess 7) 0 0 #f '() '() 0.0))
      (let-values (((_pw-ok pw-cnt _pw-ms)
                    (if prewarm? (mcone-prewarm-compaction-psos! g) (values #t 0 0.0))))
        (let-values (((rc0 sp _ep0 rtok0)
                      (if (fx>= init-slot-id 0)
                        (gdn-pool-restore-slot! pool init-slot-id unified-floor)
                        (values 0 (gpu-prog-pos g) 0 (vector-ref sess 7)))))
          (if (not (fx= rc0 0))
            (make-mcone-spec-search-outcome
              rc0 0 0 #f lazy-cp? pw-cnt 0 0 0 0 0 sp sp 0 '() -1 0 0 #f '() '() 0.0)
            (let-values (((warm? w-ft w-fv w-mg)
                          (cond
                           ((and (list? init-front) (fx= (length init-front) 3)
                                 (list? (car init-front)) (fx>= (length (car init-front)) root-w)
                                 (fx= (caar init-front) rtok0))
                            (values #t (take-up-to (car init-front) root-w)
                                    (take-up-to (cadr init-front) root-w) (caddr init-front)))
                           ((and allow-w? (fx>= warm-row 0))
                            (let-values (((fok? ft fv mg)
                                          (mtl-graph-extract-live-topk-frontier!
                                            g tenc root-w row-idx: warm-row exclude-toks: excl)))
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
                  (make-mcone-spec-search-outcome
                    0 ri ri warm? lazy-cp? pw-cnt healthy-blits tot-seeds 0 spec-hits spec-misses
                    sp (gpu-prog-pos g) tcomm hist ltok rep-used 0 #f (reverse digs) (reverse tel)
                    (fl* 1000.0 (fl- (host-clock-now-s) t-all0)))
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
                                                      steer-l eff-a ri root-w excl)))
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
                                (let* ((ctoks-spec (mcone-resolve-spec-children ri rft rfv dcache child-fn))
                                       (ev (mcone-eval-and-promote-depth2!
                                             sess rft rfv ctoks-spec root-w policy: policy
                                             recent-hist: (tail-up-to hist2 8)
                                             exclude-toks: excl draft-cache: dcache)))
                                  (if (not (fx= (mcone-depth2-eval-outcome-rc ev) 0))
                                    (rollback! (mcone-depth2-eval-outcome-rc ev))
                                    (let* ((do-blit? (and more? (not lazy-cp?) (fx>= work-slot 0)))
                                           (nblits   (if do-blit? (fx+ healthy-blits 1) healthy-blits))
                                           (hit?     (mcone-depth2-eval-outcome-spec-hit? ev))
                                           (n-acc    (mcone-depth2-eval-outcome-committed-len ev))
                                           (p0       (mcone-depth2-eval-outcome-pre-pos ev))
                                           (p1       (mcone-depth2-eval-outcome-post-pos ev))
                                           (wgi      (mcone-depth2-eval-outcome-win-index ev)))
                                      (let-values (((cok? rcm rdig)
                                                    (mcone-certify-speculative-round
                                                      ri (mcone-depth2-eval-outcome-root-count ev)
                                                      (count-unique-fixnums rft)
                                                      (mcone-depth2-eval-outcome-wave-nodes ev)
                                                      has-r? (mcone-depth2-eval-outcome-cross-bits ev)
                                                      warm? (fx> ri 0) lazy-cp? nblits r-seeds 0
                                                      nrep mrep rep-now? a-bps 0 #t hit?
                                                      p0 n-acc p1 (gpu-program-wave-gdn-readonly? g) wgi pdig
                                                      policy: policy)))
                                        (if (not cok?)
                                          (rollback! -7)
                                          (let* ((nslot (if do-blit?
                                                          (mtl-graph-session-snapshot-slot! sess work-slot (fx+ (fx* ri 2) 22))
                                                          work-slot))
                                                 (comm-r (mcone-depth2-eval-outcome-promoted-tokens ev))
                                                 (nhist  (append hist2 comm-r))
                                                 (ntc    (fx+ tcomm2 n-acc))
                                                 (rec    (hash ("round" ri) ("mode" "speculative_multi_root_depth2")
                                                               ("root_count" (mcone-depth2-eval-outcome-root-count ev))
                                                               ("wave_nodes" (mcone-depth2-eval-outcome-wave-nodes ev))
                                                               ("spec_children" ctoks-spec) ("spec_hit" hit?)
                                                               ("committed_len" n-acc) ("promoted_tokens" comm-r)
                                                               ("needs_compact" (mcone-depth2-eval-outcome-needs-compact? ev))
                                                               ("seed_waves" r-seeds) ("lazy_checkpoint" lazy-cp?)
                                                               ("round_blit" do-blit?) ("frontier_margin" rmg)
                                                               ("basin_detected" dead?) ("basin_reason" b-rsn)
                                                               ("repulsed" rep-now?) ("repulsion_ms" rep-ms)
                                                               ("added_prompt_tokens" 0) ("selected_index" wgi)
                                                               ("next_token" (mcone-depth2-eval-outcome-next-token ev))
                                                               ("pre_pos" p0) ("post_pos" p1)
                                                               ("seed_ms" sms)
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
                                                  nrep rdig (cons rdig digs) (cons rec tel)))))))))))))))))))))))))

;; ============================================================================
;; Yuanxu POO Feature Exports & Refinement
;; ============================================================================

(def MconeFeatureExports
  (force-object
    (.o policy:                      MconeSpeculativeDepth2Policy.
        zero-seed-policy:            MconeZeroSeedPolicy.
        prewarm-compaction-psos!:    mcone-prewarm-compaction-psos!
        build-depth2-plan:           mcone-build-depth2-plan
        prepare-depth2-promotion!:   mcone-prepare-depth2-promotion!
        certify-speculative-round:   mcone-certify-speculative-round
        eval-and-promote-depth2!:    mcone-eval-and-promote-depth2!
        run-speculative-search!:     mcone-run-speculative-multi-root-search!)))

(def (EnableMconeFeature (base :~ object?))
  (force-object (.cc base mcone: MconeFeatureExports)))

(def (mcone-objects-sealed?) => :boolean
  (and (mcone-types-sealed?) (object? MconeFeatureExports)))
