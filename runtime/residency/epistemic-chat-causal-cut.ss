;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-causal-cut
;;; Scale-Free Uncompressed Epistemic Causal-Cut `EMUU-KV` Session (Laws 10/34/35/38).
;;; Pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-join)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/lineage-expert-hot-reloader
                 lineage-expert-reloader-begin-turn-trigger! lineage-expert-reloader-commit-turn! lineage-expert-reloader-flush-epoch!)
        (only-in :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath
                 ect-moe-lineage-mutate-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader expert-fnv64-string)
        (only-in :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
                 topic-lifecycle-pre-mount-hydrate! topic-lifecycle-promote-from-reloader!
                 topic-lifecycle-record-cut-footprint! topic-lifecycle-rectify-defeated!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 trace-jit-wave-bridge trace-jit-wave-bridge?
                 trace-jit-bridge-set-context-scope! trace-jit-bridge-flush-tail!)
        "holographic-branch-kv-cache.ss" "holographic-fused-prefill-verify.ss" "holographic-closed-set-nodecode.ss" "epistemic-hierarchical-kv-folder.ss" "epistemic-stratum-gdn-keyframe.ss"
        (only-in :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode nd3-resolve-fold-prompt)
        (only-in :tao3k/kontinuum/std/lease/tight-causality-cold-convergence current-nd7-turn-cut-memo nd7-gdn-restore-skippable? nd7-turn-cut-memo-hit?)
        (only-in :tao3k/kontinuum/std/lease/emmu-kv-followup-closure ef-cut-cache-key-match? ef-live-append-admissible?)
        (only-in :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure +hf-cert-rank-zero-ulp+ hf-cut-key-monotone-match?)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank certified-super32-bank?
                 certified-super32-bank-set-certificate! certified-super32-bank-set-org-anchors!
                 certified-super32-bank-clear-org-excludes! certified-super32-bank-sync-full!
                 certified-super32-bank-reset-silicon-stats! certified-super32-bank-read-silicon-stats!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset! suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt epistemic-wave-session-trace-jit-opt
                 epistemic-wave-session-entropy-gov pb-session-discard-pending-r1!
                 pb-session-flush! pb-session-seed-tokens!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 epistemic-context-wave-bridge? epistemic-context-bridge-seed-grounded-nodes!
                 epistemic-context-bridge-seed-prompt! epistemic-context-bridge-seed-focal-facts!
                 epistemic-context-bridge-set-thought-delimiters! epistemic-context-bridge-begin-turn!)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-fact-skeleton-drafter
                 fg-empty-thought-closure-delta)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
                 folded-cut-prefix-entry folded-cut-prefix-entry-section-id folded-cut-prefix-entry-end-tok-pos
                 folded-cut-prefix-entry-gdn-slot-id org-fold-projection-receipt-projected-text
                 org-fold-projection-receipt-unfold-mask org-fold-projection-receipt-folded-bytes-saved
                 org-fold-projection-receipt-auto-unfold-triggered? sf-parse-org-subsection-index
                 sf-project-org-section-for-query sf-compute-lcp-len)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
                 execute-mcone-single-request! thought-mcone-report-converged? thought-mcone-report-total-tokens
                 thought-mcone-report-decode-ms thought-mcone-report-bpat-gb thought-mcone-report-bpat-reduction-x
                 thought-mcone-report-nan-count thought-mcone-report-hole-outputs)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss" "cross-turn-cartridge.ss" "epistemic-chat-session.ss" "epistemic-temporal-scope-expert-bridge.ss"
        "epistemic-chat-ics-bridge.ss" "epistemic-chat-ics-emmu-kv-store.ss" "epistemic-chat-emmu-kv-gdn-chain.ss"
        "epistemic-chat-causal-cut-followup.ss")

(export
  EpistemicChatCausalCutSession.
  (struct-out epistemic-causal-cut-session) (struct-out epistemic-causal-cut-query-report) (struct-out epistemic-causal-cut-mcone-report)
  epistemic-chat-causal-cut-open-corpus! epistemic-chat-causal-cut-open-graph! epistemic-chat-causal-cut-reload-corpus!
  epistemic-chat-causal-cut-query! epistemic-chat-causal-cut-collapse-closed-set! epistemic-chat-causal-cut-mount-and-encode-queries!
  epistemic-chat-causal-cut-law34-stats epistemic-chat-causal-cut-law35-stats epistemic-chat-causal-cut-followup-stats
  epistemic-chat-causal-cut-commit-turn-output! epistemic-chat-causal-cut-execute-mcone! epistemic-chat-causal-cut-release!)

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur)) (reverse acc) (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%drop-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k)) (if (or (fx<= rem 0) (null? cur)) cur (lp (cdr cur) (fx- rem 1)))))

(def (%find-sublist-after (hay : :list) (ndl : :list))
  (let ((hlen (length hay)) (nlen (length ndl)))
    (if (or (fx<= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((cur hay) (idx 0))
        (cond
          ((fx> (fx+ idx nlen) hlen) #f)
          ((let eq-lp ((a cur) (b ndl))
             (cond ((null? b) #t)
                   ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (eq-lp (cdr a) (cdr b)))
                   (else #f)))
           (%drop-first cur nlen))
          (else (lp (cdr cur) (fx+ idx 1))))))))

(def (%release-prefix-gdn-slots! pool (entries : :list)) => :void
  (when pool
    (for-each
      (lambda (e)
        (let ((sl (folded-cut-prefix-entry-gdn-slot-id (:- e folded-cut-prefix-entry))))
          (when (fx>= sl 0)
            (gdn-pool-release-slot! pool sl))))
      entries))
  (void))

(def (%active-super32-bank (drv : epistemic-chat-driver))
  (let ((stk (epistemic-chat-driver-c4-stack drv)))
    (and stk (c4-rewriter-stack-active-certified-super32 stk))))

;; 1. Records: Lazy `1M+` Logical Session & Query / `M-Cone` Reports

(defstruct epistemic-causal-cut-session
  ((ekv                     : epistemic-chat-ics-emmu-kv)
   (drv                     : epistemic-chat-driver)
   (graph-index             : epistemic-org-graph-index)
   (raw-text-by-id          : :t)       ;; hash-table `section-id -> verbatim Org text`
   (known-digests-ht        : :t)       ;; anti-chatter deduplication set (`u64 -> #t`)
   (index-build-ms          : :flonum)
   (active-cut-digest       : :integer) ;; FNV-64 of currently mounted cut (`0` = none)
   (active-cut-ids          : :list)
   (active-cut-tokens       : :list)
   (active-cut-len          : :fixnum)  ;; `0` on open (`0 B` GPU VRAM!)
   (gdn-tip-slot-id         : :fixnum)
   (demand-eval-count       : :fixnum)
   (total-evicted-chatter-b : :fixnum)
   (total-admitted-causal-n : :fixnum)
   ;; Law 34 (`FG-1a`/`FG-1b`): Prefix-monotonic C4 LCP spine + empty-thought probe cache
   (mounted-prefix-entries      : :list)
   (corpus-epoch                : :fixnum)
   (empty-thought-probe-cache   : :t)
   (lcp-reused-tokens-total     : :fixnum)
   (lcp-partial-hits-total      : :fixnum)
   (empty-thought-bypasses-tot  : :fixnum)
   (empty-thought-delta-toks    : :fixnum)
   ;; Law 35 (`SF-1a..1e`): Lossless Org sub-section folding + epoch-fenced token cache
   (section-fold-index-ht       : :t)
   (section-tok-cache-ht        : :t)
   (folded-bytes-saved-tot      : :fixnum)
   (auto-unfold-triggers-tot    : :fixnum)
   (tok-cache-hits-tot          : :fixnum)
   (tok-cache-misses-tot        : :fixnum)
   ;; Law 38 (`HC-1a`/`HC-1d`): Multi-branch physical `EMUU-KV` + GDN bundle cache
   (branch-kv-cache             : hc-branch-kv-cache)
   (active-branch-key-opt       : :t)
   ;; Fused Query-Prefill-Verify, memo, GDN clean bit & 1000M multi-turn follow-up state
   (fp-memo                     : fp-session-memo)
   (gdn-tip-clean?              : :boolean)
   (followup-state              : epistemic-followup-state))
  transparent: #t final: #t)

(def (%restore-to-cut-tip! (csess : epistemic-causal-cut-session) prog pool) => :void
  (using (ls csess :- epistemic-causal-cut-session)
    (let ((ws (epistemic-chat-driver-wave-sess ls.drv)))
      (pb-session-discard-pending-r1! ws) (pb-session-flush! ws #t)
      (gpu-prog-set-oopp-compacted! prog #f)
      (gpu-prog-set-pos! prog ls.active-cut-len)
      (when (and pool (fx>= ls.gdn-tip-slot-id 0))
        (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot! pool ls.gdn-tip-slot-id 0)))
          (unless (fx= rc 0) (error "epistemic-chat-causal-cut: gdn restore failed" rc))))
      (epistemic-followup-reset-live! ls.followup-state ls.active-cut-len ls.active-cut-tokens)
      (set! ls.gdn-tip-clean? #t)))
  (void))

(def (%fire-nd10-trigger! (ls : epistemic-causal-cut-session) (cplan : epistemic-causal-cut-plan)
                          tenant (active-branch : :fixnum) (external-defeats : :list)
                          (demand-kind : :symbol) (stale-in-cut : :fixnum)
                          (query-vt : :fixnum := 10) (query-kt : :fixnum := 10)) => :void
  (let* ((prog (model-session-graph (epistemic-chat-driver-sess (epistemic-causal-cut-session-drv ls))))
         (ts-rep (epistemic-temporal-scope-dispatch-nodecode-turn!
                   prog (epistemic-causal-cut-session-graph-index ls) cplan (ics-tenant-scope-domain-id tenant)
                   query-vt query-kt active-branch (epistemic-causal-cut-session-corpus-epoch ls) external-defeats: external-defeats)))
    (lineage-expert-reloader-begin-turn-trigger!
      prog (ics-tenant-scope-domain-id tenant) (epistemic-causal-cut-session-corpus-epoch ls)
      active-branch (epistemic-causal-cut-session-active-cut-digest ls)
      (epistemic-causal-cut-plan-focal-ids cplan) (epistemic-causal-cut-plan-precedence-list cplan)
      (epistemic-causal-cut-plan-shadowed-ids cplan) external-defeats demand-kind
      stale-in-cut: stale-in-cut graph-index: (epistemic-causal-cut-session-graph-index ls)
      observe-only?: (not (ect-moe-lineage-mutate-admissible? (and ts-rep #t)))))
  (void))

(defstruct epistemic-causal-cut-query-report
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (cut-plan               : epistemic-causal-cut-plan)
   (cut-cache-hit?         : :boolean)
   (cut-resolve-ms         : :flonum)
   (cut-mount-ms           : :flonum)
   (query-prefill-ms       : :flonum)
   (decode-ms              : :flonum)
   (logical-est-tokens     : :integer)
   (mounted-gpu-kv-tokens  : :fixnum)
   (logical-skip-pct       : :flonum)
   (prefill-tokens-spent   : :fixnum)
   (shadowed-node-count    : :fixnum)
   (slabs-demanded         : :fixnum)
   (gen-tokens             : :fixnum)
   (tok-per-sec            : :flonum)
   (summary-loss-tokens    : :fixnum)   ;; ALWAYS `0`
   (chatter-in-gpu-kv-toks : :fixnum)   ;; ALWAYS `0`
   (admission-receipt-opt  : :t)
   (reply-text             : :string))
  transparent: #t final: #t)

(defstruct epistemic-causal-cut-mcone-report
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (cut-plan               : epistemic-causal-cut-plan)
   (cut-cache-hit?         : :boolean)
   (cut-resolve-ms         : :flonum)
   (holes-completed        : :fixnum)
   (total-gen-tokens       : :fixnum)
   (decode-ms              : :flonum)
   (tok-per-sec            : :flonum)
   (bpat-gb                : :flonum)
   (bpat-gain-x            : :flonum)
   (nan-count              : :fixnum)
   (logical-est-tokens     : :integer)
   (mounted-gpu-kv-tokens  : :fixnum)
   (logical-skip-pct       : :flonum)
   (base-re-prefill-toks   : :fixnum)   ;; `0` on cut hit!
   (summary-loss-tokens    : :fixnum)   ;; ALWAYS `0`
   (hole-outputs           : :list))
  transparent: #t final: #t)

;; ============================================================================
;; 2. Zero-GPU-VRAM Logical Corpus Open (`1M / 10M+` Logical -> `0` GPU KV!)
;; ============================================================================

(def (epistemic-chat-causal-cut-open-graph!
       (ekv : epistemic-chat-ics-emmu-kv)
       (graph : epistemic-org-graph)
       raw-text-by-id
       packstore-dir: (packstore-dir #f)) => epistemic-causal-cut-session
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((br   (:- e.bridge-opt epistemic-chat-ics-bridge))
           (drv  (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
           (t0   (%now-ms))
           (idx  (epistemic-build-org-graph-index graph))
           (ms   (flmax 0.0 (fl- (%now-ms) t0)))
           (dht  (make-hash-table))
           (bc   (hc-branch-kv-cache-create live-epoch: 1))
           (fs   (epistemic-followup-state-create e.topology-opt)))
      (when (string? packstore-dir)
        (epistemic-followup-attach-packstore!
          fs bc (model-session-graph (epistemic-chat-driver-sess drv)) packstore-dir))
      (make-epistemic-causal-cut-session
        ekv drv idx raw-text-by-id dht ms 0 '() '() 0 -1 0 0 0
        '() 1 #f 0 0 0 0
        (make-hash-table) (make-hash-table) 0 0 0 0
        bc #f (fp-session-memo-create 1) #f fs))))

(def (epistemic-chat-causal-cut-open-corpus!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       source-id:     (source-id : :string := "session/causal-cut.org")
       packstore-dir: (packstore-dir #f)) => epistemic-causal-cut-session
  (let* ((scn (org-scan-projection-document org-text))
         (ext (ics-extract-org-epistemic-graph-from-scanned scn source-id)))
    (epistemic-chat-causal-cut-open-graph!
      ekv
      (ics-org-sexpr-extracted-doc-epistemic-graph ext)
      (ics-org-sexpr-extracted-doc-raw-text-by-id ext)
      packstore-dir: packstore-dir)))

(def (%probe-empty-thought-suffixes! (csess : epistemic-causal-cut-session))
  (using (ls csess :- epistemic-causal-cut-session)
    (or ls.empty-thought-probe-cache
        (let* ((sess  (epistemic-chat-driver-sess ls.drv))
               (mark  "KONT_FG1B_PROBE_SENTINEL")
               (wire  (string-append "\x01;user\x02;" mark))
               (mtoks (model-session-encode-text sess mark))
               (t-th  (model-session-encode-chat-tokens sess wire #t))
               (t-no  (model-session-encode-chat-tokens sess wire #f))
               (s-th  (or (%find-sublist-after t-th mtoks) '()))
               (s-no  (or (%find-sublist-after t-no mtoks) '()))
               (pair  (cons s-th s-no)))
          (set! ls.empty-thought-probe-cache pair)
          pair))))

(def (%ensure-section-fold-index! (ls : epistemic-causal-cut-session) (sid : :string) (raw : :string))
  (or (hash-ref ls.section-fold-index-ht sid #f)
      (let ((idx (sf-parse-org-subsection-index raw)))
        (hash-put! ls.section-fold-index-ht sid idx)
        idx)))

(def (%ensure-causal-cut-mounted!
       (csess : epistemic-causal-cut-session)
       (cplan : epistemic-causal-cut-plan)
       cert
       tenant
       raw-query
       (prompt-text : :string)
       (enable-folding? : :boolean := #t)
       (preserve-live? : :boolean := #f))
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((mnt-ids  (epistemic-causal-cut-plan-mount-order-ids cplan))
           (drv      ls.drv)
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (fs       ls.followup-state)
           (swa-c    (epistemic-followup-state-swa-ceiling fs))
           (p-ceil   (if (fx> swa-c 0) (fxmin (gpu-prog-max-seq prog) swa-c) (gpu-prog-max-seq prog)))
           (max-cut  (fxmax 256 (fx- p-ceil +hf-default-cut-decode-reserve+))))
      (let-values (((sec-data proj-ht saved-b auto-n _l1 _l2 _l3 _rawb)
                    (hf-project-causal-cut-sections
                      cplan ls.section-fold-index-ht ls.raw-text-by-id
                      raw-query prompt-text enable-folding? max-cut)))
        (set! ls.folded-bytes-saved-tot (fx+ ls.folded-bytes-saved-tot saved-b))
        (set! ls.auto-unfold-triggers-tot (fx+ ls.auto-unfold-triggers-tot auto-n))
      (let-values (((cut-key bkey) (hc-branch-kv-make-key sec-data ls.corpus-epoch cert
                                                          tenant-tag: (ics-tenant-domain-tag-u32 tenant)))
                   ((_ck0 store-bkey) (hc-branch-kv-make-key sec-data ls.corpus-epoch cert
                                                             tenant-tag: (ics-tenant-domain-tag-u32 tenant)
                                                             cert-rank-override: +hf-cert-rank-zero-ulp+)))
      (let* ((pool     (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
             (topo     (:- (epistemic-chat-ics-emmu-kv-topology-opt ls.ekv) ics-gpu-topology))
             (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
             (bk       (%active-super32-bank drv))
             (ef-key   (epistemic-followup-make-5axis-key bkey tenant))
             (ef-store (epistemic-followup-make-5axis-key store-bkey tenant)))
        (set! ls.active-branch-key-opt store-bkey)
        (if (hf-cut-key-monotone-match? (epistemic-followup-state-active-cut-key-opt fs) ef-key ls.corpus-epoch ls.active-cut-len)
          (begin
            (when (and bk (certified-super32-bank? bk) (fx> ls.active-cut-len 32))
              (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert))
            (unless (or (and preserve-live?
                             (fx> (epistemic-followup-state-live-dialogue-pos fs) ls.active-cut-len)
                             (fx= (:- (gpu-prog-pos prog) :fixnum) (epistemic-followup-state-live-dialogue-pos fs)))
                        (nd7-gdn-restore-skippable? ls.gdn-tip-clean? (fx= (:- (gpu-prog-pos prog) :fixnum) ls.active-cut-len) #t ls.active-cut-len))
              (%restore-to-cut-tip! ls prog pool))
            (set! ls.lcp-reused-tokens-total (fx+ ls.lcp-reused-tokens-total ls.active-cut-len))
            (values #t 0.0 0 0 proj-ht))
          ;; Tier-1 GPU 1-CB blit (`~1.1 ms`) OR Tier-2 PackStore 1-CB Dual-Target Hydrate (`PB-1..2`)!
          (let* ((tm0  (%now-ms))
                 (dom-id (ics-tenant-scope-domain-id tenant))
                 (ten-tg (ics-tenant-domain-tag-u32 tenant))
                 (finish-cached!
                   (lambda (cids ctoks cpmeta clen matched-bkey)
                     (let* ((tip-sl (if (and has-gdn? pool (fx> clen 0)) (gdn-pool-alloc-and-snapshot! pool -1 1 0) -1))
                            (pents  (hc-branch-kv-meta->entries cpmeta tip-sl)))
                       (when (and bk (certified-super32-bank? bk) (fx> clen 32))
                         (certified-super32-bank-clear-org-excludes! (:- bk certified-super32-bank))
                         (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
                         (certified-super32-bank-sync-full! (:- bk certified-super32-bank) clen))
                       (set! ls.active-cut-digest cut-key) (set! ls.active-cut-ids cids)
                       (set! ls.active-cut-tokens ctoks) (set! ls.active-cut-len clen)
                       (set! ls.mounted-prefix-entries pents) (set! ls.gdn-tip-slot-id tip-sl) (set! ls.gdn-tip-clean? #t)
                       (epistemic-followup-sync-mounted-cut!
                         fs (epistemic-followup-make-5axis-key matched-bkey tenant) ls.graph-index
                         (map (lambda (e) (cons (folded-cut-prefix-entry-section-id e) (folded-cut-prefix-entry-end-tok-pos e))) pents)
                         (gpu-prog-max-seq prog) clen ctoks)
                       (set! ls.lcp-reused-tokens-total (fx+ ls.lcp-reused-tokens-total clen))
                       (values #t (flmax 0.0 (fl- (%now-ms) tm0)) 0 0 proj-ht))))
                 (chit (hc-branch-kv-cache-lookup ls.branch-kv-cache bkey ls.corpus-epoch)))
            (if (and (hc-cached-branch-entry? chit)
                     (begin
                       (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                       (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                       (%release-prefix-gdn-slots! pool ls.mounted-prefix-entries)
                       (hc-branch-kv-cache-mount! ls.branch-kv-cache prog topo (:- chit hc-cached-branch-entry))))
              (let ((ce (:- chit hc-cached-branch-entry)))
                (finish-cached! (hc-cached-branch-entry-cut-ids ce) (hc-cached-branch-entry-cut-tokens ce)
                                (hc-cached-branch-entry-prefix-meta ce) (hc-cached-branch-entry-tok-len ce)
                                (hc-cached-branch-entry-key ce)))
              (let ((has-ps? (and (hc-branch-kv-cache-packstore-opt ls.branch-kv-cache) #t)))
                (let-values (((d-hit? d-toks d-pmeta d-len)
                              (if (not has-ps?)
                                (values #f '() '() 0)
                                (let-values (((_svs ftoks pmeta flen th tm)
                                              (epistemic-followup-tokenize-sections!
                                                sess ls.section-tok-cache-ht sec-data ls.corpus-epoch 0 #t)))
                                  (set! ls.tok-cache-hits-tot (fx+ ls.tok-cache-hits-tot th))
                                  (set! ls.tok-cache-misses-tot (fx+ ls.tok-cache-misses-tot tm))
                                  (if (hc-branch-kv-cache-try-hydrate-disk!
                                        ls.branch-kv-cache prog topo bkey ls.corpus-epoch
                                        dom-id ten-tg flen mnt-ids ftoks pmeta)
                                    (begin
                                      (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                                      (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                                      (%release-prefix-gdn-slots! pool ls.mounted-prefix-entries)
                                      (values #t ftoks pmeta flen))
                                    (values #f '() '() 0))))))
                  (if d-hit?
                    (let ((t1h (hc-branch-kv-cache-lookup ls.branch-kv-cache bkey ls.corpus-epoch)))
                      (finish-cached! mnt-ids d-toks d-pmeta d-len
                                      (if (hc-cached-branch-entry? t1h)
                                        (hc-cached-branch-entry-key (:- t1h hc-cached-branch-entry))
                                        bkey)))
                    ;; Law 34 + Law 35 + `GK-1..3` Stratum-Prefix L1-Base Reuse & Bounded <= 3-Wave GDN Keyframe Mount!
                    (let ((evals (length sec-data)))
                      (let-values (((lcp lcp-pos init-tk kept-e rem-d b-th b-tm)
                                    (gk-prepare-prefix-for-cut!
                                      fs sess prog topo pool ls.branch-kv-cache ls.section-tok-cache-ht
                                      sec-data ls.mounted-prefix-entries ls.active-cut-tokens ls.corpus-epoch
                                      cert tenant has-gdn?
                                      (lambda ()
                                        (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                                        (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t))
                                      (lambda () (set! ls.gdn-tip-slot-id -1) (epistemic-chat-reset! drv)))))
                        (set! ls.tok-cache-hits-tot (fx+ ls.tok-cache-hits-tot b-th))
                        (set! ls.tok-cache-misses-tot (fx+ ls.tok-cache-misses-tot b-tm))
                        (when (fx> lcp 0)
                          (set! ls.lcp-reused-tokens-total (fx+ ls.lcp-reused-tokens-total lcp-pos))
                          (set! ls.lcp-partial-hits-total (fx+ ls.lcp-partial-hits-total 1)))
                        (let-values (((final-e cur-pos toks-acc pf-spent th tm)
                                      (gk-prefill-sections-with-l1-keyframes!
                                        fs sess prog topo pool ls.branch-kv-cache ls.section-tok-cache-ht
                                        sec-data rem-d kept-e ls.corpus-epoch cert tenant
                                        lcp lcp-pos init-tk has-gdn? (gpu-prog-max-seq prog))))
                          (set! ls.tok-cache-hits-tot (fx+ ls.tok-cache-hits-tot th))
                          (set! ls.tok-cache-misses-tot (fx+ ls.tok-cache-misses-tot tm))
                          (let ((tip-sl (if (pair? final-e)
                                          (folded-cut-prefix-entry-gdn-slot-id
                                            (:- (list-ref final-e (fx- (length final-e) 1)) folded-cut-prefix-entry))
                                          -1)))
                            (when (and bk (certified-super32-bank? bk) (fx> cur-pos 32))
                              (certified-super32-bank-clear-org-excludes! (:- bk certified-super32-bank))
                              (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
                              (certified-super32-bank-sync-full! (:- bk certified-super32-bank) cur-pos))
                            (hc-branch-kv-cache-store!
                              ls.branch-kv-cache prog topo store-bkey cur-pos mnt-ids toks-acc
                              (hc-branch-kv-entries->meta final-e)
                              domain-id: dom-id tenant-tag: ten-tg)
                            (set! ls.active-cut-digest cut-key) (set! ls.active-cut-ids mnt-ids)
                            (set! ls.active-cut-tokens toks-acc) (set! ls.active-cut-len cur-pos)
                            (set! ls.mounted-prefix-entries final-e) (set! ls.gdn-tip-slot-id tip-sl) (set! ls.gdn-tip-clean? #t)
                            (epistemic-followup-sync-mounted-cut!
                              fs ef-store ls.graph-index
                              (map (lambda (e) (cons (folded-cut-prefix-entry-section-id e) (folded-cut-prefix-entry-end-tok-pos e))) final-e)
                              (gpu-prog-max-seq prog) cur-pos toks-acc)
                            (set! ls.demand-eval-count (fx+ ls.demand-eval-count evals))
                            (values (fx> lcp 0) (flmax 0.0 (fl- (%now-ms) tm0)) pf-spent evals proj-ht)))))))))))))))))

(def (%resolve-and-mount-turn-cut!
       (csess : epistemic-causal-cut-session) raw-query (prompt-text : :string)
       (query-vt : :fixnum) (query-kt : :fixnum) (active-branch : :fixnum) (max-hops : :fixnum)
       tenant cert (external-defeats : :list) (enable-folding? : :boolean)
       stale-in-cut: (stale-in-cut : :fixnum := 0)
       preserve-live?: (preserve-live? : :boolean := #f))
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((dom  (ics-tenant-scope-domain-id tenant))
           (mht  (current-nd7-turn-cut-memo))
           (ent  (and (hash-table? mht) (hash-ref mht raw-query #f)))
           (prog (model-session-graph (epistemic-chat-driver-sess ls.drv)))
           (pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge ls.drv)))
           (fs   ls.followup-state))
      (if (and (vector? ent)
               (fx> ls.active-cut-len 0)
               (epistemic-followup-state-active-cut-key-opt fs)
               (= (:- (vector-ref ent 11) :integer) ls.active-cut-digest)
               (nd7-turn-cut-memo-hit?
                 #t (vector-ref ent 0) ls.corpus-epoch (vector-ref ent 1) query-vt
                 (vector-ref ent 2) query-kt (vector-ref ent 3) active-branch (vector-ref ent 4) max-hops
                 (equal? (vector-ref ent 5) raw-query) (string=? (vector-ref ent 6) dom)
                 (equal? (vector-ref ent 7) external-defeats) (eq? (vector-ref ent 8) cert)
                 (eq? (vector-ref ent 9) enable-folding?)))
        (begin
          (unless (or (and preserve-live?
                           (fx> (epistemic-followup-state-live-dialogue-pos fs) ls.active-cut-len)
                           (fx= (:- (gpu-prog-pos prog) :fixnum) (epistemic-followup-state-live-dialogue-pos fs)))
                      (nd7-gdn-restore-skippable? ls.gdn-tip-clean? (fx= (:- (gpu-prog-pos prog) :fixnum) ls.active-cut-len) #t ls.active-cut-len))
            (%restore-to-cut-tip! ls prog pool))
          (values (vector-ref ent 10) 0.0 #t 0.0 0 0 (vector-ref ent 12)))
        (let* ((ctx   (make-epistemic-mvcc-query-ctx query-vt query-kt active-branch dom (fxmax 1 max-hops)))
               (tc0   (%now-ms))
               (cplan (epistemic-resolve-causal-cut
                        ls.graph-index ctx raw-query max-hops: max-hops external-defeats: external-defeats
                        materialize-fn: (lambda (uid _nd) (cons uid (hash-ref ls.raw-text-by-id uid "")))))
               (c4-ms (flmax 0.0 (fl- (%now-ms) tc0))))
          (if (not (epistemic-causal-cut-plan-admitted? cplan))
            (values cplan c4-ms #f 0.0 0 0 #f)
            (begin
              (topic-lifecycle-pre-mount-hydrate!
                prog dom ls.corpus-epoch active-branch (epistemic-causal-cut-plan-mount-order-ids cplan)
                (epistemic-causal-cut-plan-focal-ids cplan) (epistemic-causal-cut-plan-precedence-list cplan)
                (epistemic-causal-cut-plan-shadowed-ids cplan) external-defeats stale-in-cut: stale-in-cut graph-index: ls.graph-index)
              (let-values (((hit? mnt-ms pf-base evals proj-ht)
                            (%ensure-causal-cut-mounted! csess cplan cert tenant raw-query prompt-text enable-folding? preserve-live?)))
                (when (hash-table? mht)
                  (hash-put! mht raw-query
                    (vector ls.corpus-epoch query-vt query-kt active-branch max-hops
                            raw-query dom external-defeats cert enable-folding?
                            cplan ls.active-cut-digest proj-ht)))
                (values cplan c4-ms hit? mnt-ms pf-base evals proj-ht)))))))))

(def (epistemic-chat-causal-cut-query!
       (csess : epistemic-causal-cut-session) raw-query (prompt-text : :string) (max-tokens : :fixnum)
       query-vt: (query-vt : :fixnum := 10) query-kt: (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0) max-hops: (max-hops : :fixnum := 4)
       tenant: (tenant (make-default-ics-tenant-scope)) certificate: (cert ArgmaxInvariantCert.)
       external-defeats: (external-defeats : :list := '()) evict-turn-chatter?: (evict-chatter? : :boolean := #t)
       enable-thinking?: (enable-thinking? : :boolean := #f) enable-folding?: (enable-folding? : :boolean := #t)
       stale-in-cut: (stale-in-cut : :fixnum := 0)
       follow-up-mode: (follow-up-mode : :symbol := 'stateless-evict)
       raw-completion?: (raw-completion? : :boolean := #f)) => epistemic-causal-cut-query-report
  (using (ls csess :- epistemic-causal-cut-session)
    (let ((live-mode? (eq? follow-up-mode 'live-append)))
      (epistemic-followup-sync-pdrv-certificate! ls.followup-state (model-session-graph (epistemic-chat-driver-sess ls.drv)) cert)
      (let-values (((cplan c4-ms hit? mnt-ms pf-base evals proj-ht)
                    (%resolve-and-mount-turn-cut!
                      csess raw-query prompt-text query-vt query-kt active-branch max-hops
                      tenant cert external-defeats enable-folding? stale-in-cut: stale-in-cut
                      preserve-live?: live-mode?)))
        (let ((log-t (epistemic-causal-cut-plan-logical-est-tokens cplan)))
          (if (not (epistemic-causal-cut-plan-admitted? cplan))
            (make-epistemic-causal-cut-query-report
              #f (epistemic-causal-cut-plan-reason cplan) cplan #f c4-ms 0.0 0.0 0.0
              log-t 0 100.0 0 (length (epistemic-causal-cut-plan-shadowed-ids cplan)) 0 0 0.0 0 0 #f "")
            (let* ((drv    ls.drv) (sess (epistemic-chat-driver-sess drv)) (prog (model-session-graph sess))
                   (pool   (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
                   (fs     ls.followup-state)
                   (lpos   (epistemic-followup-state-live-dialogue-pos fs))
                   (gpos   (:- (gpu-prog-pos prog) :fixnum))
                   (cand?  (and live-mode? hit? (fx> lpos ls.active-cut-len) (fx= gpos lpos)))
                   (delta? (and cand? (epistemic-followup-encode-live-append-delta! fs sess prompt-text enable-thinking? lpos)))
                   (app?   (and (pair? delta?)
                                (ef-live-append-admissible? #t (pair? external-defeats) ls.active-cut-len lpos
                                                            (length delta?) max-tokens (gpu-prog-max-seq prog)
                                                            (epistemic-followup-state-swa-ceiling fs)))))
              (when (and cand? (not app?))
                (%restore-to-cut-tip! ls prog pool)
                (set! (epistemic-followup-state-ceiling-rollbacks fs) (fx+ (epistemic-followup-state-ceiling-rollbacks fs) 1)))
              (when app?
                (set! (epistemic-followup-state-live-append-hits fs) (fx+ (epistemic-followup-state-live-append-hits fs) 1)))
              (let* ((eff-pt (if (and live-mode? (not app?) (pair? (epistemic-followup-state-episodic-turns fs)))
                               (epistemic-followup-augment-cross-cut-prompt fs prompt-text (epistemic-causal-cut-plan-shadowed-ids cplan)
                                 mounted-cut-text: (epistemic-followup-collect-cut-text ls.active-cut-ids proj-ht ls.raw-text-by-id))
                               prompt-text))
                     (base-p (if app? lpos ls.active-cut-len))
                     (base-t (if app? (epistemic-followup-state-live-dialogue-tokens fs) ls.active-cut-tokens))
                     (q-raw  (if app? delta? (fp-session-memo-encode-query! ls.fp-memo sess eff-pt ls.active-cut-len enable-thinking? ls.corpus-epoch raw-completion?: raw-completion?)))
                     (th-pr  (%probe-empty-thought-suffixes! csess))
                     (th-del (if app? '() (fg-empty-thought-closure-delta #t stale-in-cut enable-thinking? (car th-pr) (cdr th-pr) q-raw)))
                     (q-toks (if (pair? th-del) (append q-raw th-del) q-raw))
                     (q-pf-n (fxmax 0 (fx- (length q-toks) 1))))
                (when (pair? th-del)
                  (set! ls.empty-thought-bypasses-tot (fx+ ls.empty-thought-bypasses-tot 1))
                  (set! ls.empty-thought-delta-toks (fx+ ls.empty-thought-delta-toks (length th-del))))
                (set! ls.gdn-tip-clean? #f)
                (%fire-nd10-trigger! csess cplan tenant active-branch external-defeats 'query-decode stale-in-cut query-vt query-kt)
                (let-values (((rtxt rids qpf-ms dms)
                              (fp-execute-fused-query-verify-turn!
                                ls.fp-memo drv ls.corpus-epoch ls.active-cut-digest base-t base-p q-toks eff-pt
                                max-tokens cert tenant cplan proj-ht ls.raw-text-by-id th-pr th-del
                                (%active-super32-bank drv) enable-thinking?
                                (epistemic-followup-trace-scope-digest ls.active-cut-digest ls.active-cut-len base-p app?))))
                  (epistemic-temporal-scope-commit-nodecode-turn! prog ls.graph-index cplan)
                  (when (lineage-expert-reloader-commit-turn! prog #t ls.corpus-epoch)
                    (topic-lifecycle-promote-from-reloader! prog (string-join (epistemic-causal-cut-plan-focal-ids cplan) "|"))
                    (topic-lifecycle-record-cut-footprint! prog (ics-tenant-scope-domain-id tenant) ls.corpus-epoch active-branch (epistemic-causal-cut-plan-mount-order-ids cplan)))
                  (epistemic-followup-post-turn-quiescent-promote! fs prog 4)
                  (when ls.active-branch-key-opt (hc-branch-kv-cache-record-affinity! ls.branch-kv-cache ls.active-branch-key-opt prog))
                  (let* ((do-ev? (and evict-chatter? (not live-mode?)))
                         (arec   (and do-ev? (epistemic-admit-turn-output-verbatim rtxt known-digests-ht: ls.known-digests-ht)))
                         (ntoks  (length rids))
                         (tps    (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0)))
                    (if live-mode?
                      (let ((new-pos (:- (gpu-prog-pos prog) :fixnum))
                            (base-k  (if (and app? (fx> (length base-t) lpos)) (%take-first base-t lpos) base-t)))
                        (epistemic-followup-record-turn!
                          fs (epistemic-chat-ics-emmu-kv-bridge-opt ls.ekv) ls.active-cut-ids
                          prompt-text rtxt ls.corpus-epoch new-pos (append base-k q-toks rids)))
                      (when do-ev? (%restore-to-cut-tip! ls prog pool)))
                    (make-epistemic-causal-cut-query-report
                      #t 'epistemic-causal-cut-executed cplan hit? c4-ms (if app? 0.0 mnt-ms) qpf-ms dms
                      log-t (if app? base-p ls.active-cut-len) (epistemic-causal-cut-plan-skipped-logical-pct cplan)
                      (fx+ pf-base q-pf-n) (length (epistemic-causal-cut-plan-shadowed-ids cplan))
                      evals ntoks tps 0 0 arec rtxt)))))))))))

(def (epistemic-chat-causal-cut-commit-turn-output!
       (csess : epistemic-causal-cut-session) (raw-output : :string) (new-section-id : :string)
       parent-section-id: (parent-id #f) supersedes-ids: (supersedes-ids : :list := '())
       supports-ids: (supports-ids : :list := '()) authority: (authority : :fixnum := 2)
       tenant: (tenant (make-default-ics-tenant-scope))) => causal-admission-receipt
  (using (ls csess :- epistemic-causal-cut-session)
    (let ((arec (epistemic-admit-turn-output-verbatim
                  raw-output
                  known-digests-ht: ls.known-digests-ht
                  turn-section-id: new-section-id
                  parent-section-id: parent-id
                  supersedes-ids: supersedes-ids
                  supports-ids: supports-ids)))
      (set! ls.total-evicted-chatter-b
        (fx+ ls.total-evicted-chatter-b (causal-admission-receipt-evicted-chatter-bytes arec)))
      (when (pair? (causal-admission-receipt-admitted-segments arec))
        (let* ((proj (ics-org-render-admitted-causal-section arec level: 2))
               (rb   (u8vector-length (string->utf8 proj))))
          (let-values (((new-nd new-edges)
                        (epistemic-followup-build-admitted-node-and-edges
                          new-section-id parent-id supersedes-ids supports-ids authority tenant rb)))
            (hash-put! ls.raw-text-by-id new-section-id proj)
            (hash-remove! ls.section-fold-index-ht new-section-id)
            (set! ls.graph-index (epistemic-index-append-node! ls.graph-index new-nd new-edges))
            (set! ls.total-admitted-causal-n (fx+ ls.total-admitted-causal-n 1))
            (let* ((blast  (epistemic-followup-compute-dred-blast ls.graph-index supersedes-ids))
                   (next-e (fx+ ls.corpus-epoch 1))
                   (prog   (model-session-graph (epistemic-chat-driver-sess ls.drv))))
              (let-values (((ev pr) (hc-branch-kv-cache-invalidate-ids! ls.branch-kv-cache prog blast next-e)))
                (epistemic-followup-record-branch-invalidation! ls.followup-state ev pr))
              (epistemic-followup-advance-epoch-if-clean! ls.followup-state ls.active-cut-ids blast next-e)
              (when (pair? blast)
                (let* ((dhs (map expert-fnv64-string blast))
                       (all-dhs (if (= ls.active-cut-digest 0) dhs (cons ls.active-cut-digest dhs))))
                  (topic-lifecycle-rectify-defeated!
                    prog all-dhs tenant-domain: (ics-tenant-scope-domain-id tenant)
                    slot-id: 1 corpus-epoch: ls.corpus-epoch))
                (lineage-expert-reloader-flush-epoch! prog next-e)
                (fp-session-memo-flush-epoch! ls.fp-memo next-e)
                (set! ls.gdn-tip-clean? #f))
              (set! ls.corpus-epoch next-e)))))
      arec)))

;; 4. Scale-Free Causal Cut × `K = 1` `M-Cone` Multi-Hole Acceleration

(def (epistemic-chat-causal-cut-execute-mcone!
       (csess : epistemic-causal-cut-session) raw-query (hole-prompts-alist : :list)
       max-gen-per-hole: (max-gen-per-hole : :fixnum := 28) max-lanes: (max-lanes : :fixnum := 6)
       query-vt: (query-vt : :fixnum := 10) query-kt: (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0) max-hops: (max-hops : :fixnum := 4)
       tenant: (tenant (make-default-ics-tenant-scope)) certificate: (cert ArgmaxInvariantCert.)
       external-defeats: (external-defeats : :list := '())) => epistemic-causal-cut-mcone-report
  (using (ls csess :- epistemic-causal-cut-session)
    (let-values (((cplan c4-ms hit? _mnt-ms pf-base _evals _proj-ht)
                  (%resolve-and-mount-turn-cut!
                    csess raw-query (string-join (map (lambda (pr) (:- (cdr pr) :string)) hole-prompts-alist) " ")
                    query-vt query-kt active-branch max-hops tenant cert external-defeats #t)))
      (let ((log-t (epistemic-causal-cut-plan-logical-est-tokens cplan)))
      (if (not (epistemic-causal-cut-plan-admitted? cplan))
        (make-epistemic-causal-cut-mcone-report
          #f (epistemic-causal-cut-plan-reason cplan) cplan #f c4-ms 0 0 0.0 0.0 0.0 1.0 0
          log-t 0 100.0 0 0 '())
        (let* ((_dirty (set! ls.gdn-tip-clean? #f))
               (drv   ls.drv)
                 (sess  (epistemic-chat-driver-sess drv))
                 (prog  (model-session-graph sess))
                 (tenc  (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
                 (eos   (filter (lambda (id) (and (fixnum? id) (fx>= id 0))) (model-session-eos-ids sess)))
                 (b1b   (entropy-tree-governor-b1-bytes
                          (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
                 (stems (map (lambda (pr)
                               (cons (:- (car pr) :symbol)
                                     (model-session-encode-text sess (:- (cdr pr) :string))))
                             hole-prompts-alist))
                 (_trig (%fire-nd10-trigger! csess cplan tenant active-branch external-defeats 'mcone-multi-hole 0 query-vt query-kt))
                 (rep   (execute-mcone-single-request!
                          prog tenc ls.active-cut-tokens stems
                          (lambda (ts) (model-session-decode-tokens->string sess ts))
                          max-gen-per-hole: max-gen-per-hole
                          max-lanes: (fxmin max-lanes (length stems))
                          eos-ids: eos
                          b1-bytes: b1b
                          reuse-live-prefix-pos: ls.active-cut-len
                          pending-dirty?: #f
                          gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool drv)))
                 (_cmit (begin (epistemic-temporal-scope-commit-nodecode-turn! prog ls.graph-index cplan) (lineage-expert-reloader-commit-turn! prog (thought-mcone-report-converged? rep) ls.corpus-epoch)))
                 (toks  (thought-mcone-report-total-tokens rep))
                 (dms   (flmax 0.01 (thought-mcone-report-decode-ms rep)))
                 (tps   (fl/ (fl* (exact->inexact toks) 1000.0) dms)))
            (make-epistemic-causal-cut-mcone-report
              (thought-mcone-report-converged? rep) 'epistemic-causal-cut-mcone-executed
              cplan hit? c4-ms (length stems) toks dms tps
              (thought-mcone-report-bpat-gb rep)
              (thought-mcone-report-bpat-reduction-x rep)
              (thought-mcone-report-nan-count rep)
              log-t ls.active-cut-len (epistemic-causal-cut-plan-skipped-logical-pct cplan)
              pf-base 0 (thought-mcone-report-hole-outputs rep))))))))

(def (epistemic-chat-causal-cut-law34-stats (csess : epistemic-causal-cut-session)) => :list
  (using (ls csess :- epistemic-causal-cut-session)
    `((corpus-epoch . ,ls.corpus-epoch) (mounted-prefix-sections . ,(length ls.mounted-prefix-entries))
      (lcp-reused-tokens-total . ,ls.lcp-reused-tokens-total) (lcp-partial-hits-total . ,ls.lcp-partial-hits-total)
      (empty-thought-bypasses . ,ls.empty-thought-bypasses-tot) (empty-thought-delta-toks . ,ls.empty-thought-delta-toks))))

(def (epistemic-chat-causal-cut-law35-stats (csess : epistemic-causal-cut-session)) => :list
  (using (ls csess :- epistemic-causal-cut-session)
    `((corpus-epoch . ,ls.corpus-epoch) (folded-bytes-saved . ,ls.folded-bytes-saved-tot)
      (auto-unfold-triggers . ,ls.auto-unfold-triggers-tot) (tok-cache-hits . ,ls.tok-cache-hits-tot)
      (tok-cache-misses . ,ls.tok-cache-misses-tot) (fold-index-entries . ,(hash-length ls.section-fold-index-ht))
      (tok-cache-entries . ,(hash-length ls.section-tok-cache-ht)))))

(def (epistemic-chat-causal-cut-followup-stats (csess : epistemic-causal-cut-session)) => :list
  (epistemic-followup-stats (epistemic-causal-cut-session-followup-state csess)))

(def (epistemic-chat-causal-cut-reload-corpus!
       (csess : epistemic-causal-cut-session) (org-text : :string)
       source-id: (source-id : :string := "session/causal-cut.org")) => :void
  (using (ls csess :- epistemic-causal-cut-session)
    (let* ((t0   (%now-ms)) (scn (org-scan-projection-document org-text))
           (ext  (ics-extract-org-epistemic-graph-from-scanned scn source-id))
           (idx  (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
           (pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge ls.drv)))
           (prog (model-session-graph (epistemic-chat-driver-sess ls.drv)))
           (ne   (fx+ ls.corpus-epoch 1)))
      (%release-prefix-gdn-slots! pool ls.mounted-prefix-entries)
      (set! ls.graph-index idx) (set! ls.raw-text-by-id (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
      (set! ls.index-build-ms (flmax 0.0 (fl- (%now-ms) t0))) (set! ls.active-cut-digest 0)
      (set! (epistemic-followup-state-active-cut-key-opt ls.followup-state) #f)
      (epistemic-followup-reset-live! ls.followup-state 0 '())
      (set! ls.mounted-prefix-entries '()) (set! ls.gdn-tip-slot-id -1) (set! ls.gdn-tip-clean? #f)
      (set! ls.section-fold-index-ht (make-hash-table)) (set! ls.section-tok-cache-ht (make-hash-table))
      (hc-branch-kv-cache-flush-all! ls.branch-kv-cache prog ne)
      (lineage-expert-reloader-flush-epoch! prog ne) (fp-session-memo-flush-epoch! ls.fp-memo ne)
      (set! ls.corpus-epoch ne)))
  (void))

(def (epistemic-chat-causal-cut-release! (csess : epistemic-causal-cut-session)) => :void
  (using (ls csess :- epistemic-causal-cut-session)
    (let ((pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge ls.drv)))
          (prog (model-session-graph (epistemic-chat-driver-sess ls.drv))))
      (epistemic-followup-save-sediment! ls.followup-state prog ls.corpus-epoch)
      (hc-branch-kv-cache-flush-all! ls.branch-kv-cache prog -1)
      (%release-prefix-gdn-slots! pool ls.mounted-prefix-entries)
      (set! ls.mounted-prefix-entries '()) (set! ls.gdn-tip-slot-id -1) (set! ls.gdn-tip-clean? #f)))
  (void))

;; Unified Scale-Free Causal-Cut x Quotient-DFA Closed-Set `K = 0` No-Decode!
(def (epistemic-chat-causal-cut-collapse-closed-set!
       (csess : epistemic-causal-cut-session) raw-query (prompt-text : :string) (candidate-strings : :list)
       query-vt: (query-vt : :fixnum := 10) query-kt: (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0) max-hops: (max-hops : :fixnum := 4)
       tenant: (tenant (make-default-ics-tenant-scope)) certificate: (cert ArgmaxInvariantCert.)
       external-defeats: (external-defeats : :list := '()) enable-folding?: (enable-folding? : :boolean := #t)
       stale-in-cut: (stale-in-cut : :fixnum := 0) max-risk-mnats: (max-risk-mnats : :fixnum := 105)) => nd-closed-set-result
  (using (ls csess :- epistemic-causal-cut-session)
    (let-values (((cplan _c4 _hit _mnt _pf _ev _pht)
                  (%resolve-and-mount-turn-cut! csess raw-query prompt-text query-vt query-kt active-branch max-hops tenant cert external-defeats enable-folding? stale-in-cut: stale-in-cut)))
      (if (not (epistemic-causal-cut-plan-admitted? cplan))
        (make-nd-closed-set-result #f 2 'cut-not-admitted "" '() 0 0 0 0 0 0.0)
        (let* ((drv ls.drv) (sess (epistemic-chat-driver-sess drv)) (prog (model-session-graph sess))
               (pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
               (q-raw (fp-session-memo-encode-query! ls.fp-memo sess prompt-text ls.active-cut-len #f ls.corpus-epoch))
               (th-pr (%probe-empty-thought-suffixes! csess))
               (th-dl (fg-empty-thought-closure-delta #t stale-in-cut #f (car th-pr) (cdr th-pr) q-raw))
               (q-tks (if (pair? th-dl) (append q-raw th-dl) q-raw)))
          (set! ls.gdn-tip-clean? #f)
          (%fire-nd10-trigger! csess cplan tenant active-branch external-defeats 'closed-set-collapse stale-in-cut query-vt query-kt)
          (let ((res (nd-execute-closed-set-collapse! drv q-tks candidate-strings stale-in-cut #t cert max-risk-mnats: max-risk-mnats)))
            (epistemic-temporal-scope-commit-nodecode-turn! prog ls.graph-index cplan)
            (lineage-expert-reloader-commit-turn! prog #t ls.corpus-epoch)
            (if (nd-closed-set-result-collapsed? res)
              (set! (fp-session-memo-closed-set-hits ls.fp-memo) (fx+ (fp-session-memo-closed-set-hits ls.fp-memo) 1))
              (set! (fp-session-memo-closed-set-escapes ls.fp-memo) (fx+ (fp-session-memo-closed-set-escapes ls.fp-memo) 1)))
            (%restore-to-cut-tip! ls prog pool)
            res))))))

;; Mount the unified causal cut ONCE and encode all sibling closed-set queries.
(def (epistemic-chat-causal-cut-mount-and-encode-queries!
       (csess : epistemic-causal-cut-session) raw-query (prompt-texts : :list)
       query-vt: (query-vt : :fixnum := 10) query-kt: (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0) max-hops: (max-hops : :fixnum := 4)
       tenant: (tenant (make-default-ics-tenant-scope)) certificate: (cert ArgmaxInvariantCert.)
       external-defeats: (external-defeats : :list := '()) enable-folding?: (enable-folding? : :boolean := #t)
       stale-in-cut: (stale-in-cut : :fixnum := 0))
  (using (ls csess :- epistemic-causal-cut-session)
    (let-values (((cplan _c4 _hit _mnt _pf _ev _pht)
                  (%resolve-and-mount-turn-cut! csess raw-query (if (pair? prompt-texts) (car prompt-texts) "")
                    query-vt query-kt active-branch max-hops tenant cert external-defeats enable-folding? stale-in-cut: stale-in-cut)))
      (if (not (epistemic-causal-cut-plan-admitted? cplan))
        (values #f '())
        (let* ((sess (epistemic-chat-driver-sess ls.drv)) (th-pr (%probe-empty-thought-suffixes! csess)))
          (%fire-nd10-trigger! csess cplan tenant active-branch external-defeats 'holedag-nodecode stale-in-cut query-vt query-kt)
          (values #t
            (map (lambda (pt)
                   (let* ((qr (fp-session-memo-encode-query! ls.fp-memo sess pt ls.active-cut-len #f ls.corpus-epoch))
                          (td (fg-empty-thought-closure-delta #t stale-in-cut #f (car th-pr) (cdr th-pr) qr)))
                     (if (pair? td) (append qr td) qr)))
                 prompt-texts)))))))

(.def EpistemicChatCausalCutSession.
  feature-name: 'law10-epistemic-causal-cut-emmu-kv-session implementation-name: 'uncompressed-causal-cut-mcone-and-anti-chatter-session
  zero-lossy-summary?: #t zero-chatter-kv?: #t
  open-corpus!: epistemic-chat-causal-cut-open-corpus! open-graph!: epistemic-chat-causal-cut-open-graph!
  reload-corpus!: epistemic-chat-causal-cut-reload-corpus! query!: epistemic-chat-causal-cut-query!
  collapse-closed-set!: epistemic-chat-causal-cut-collapse-closed-set! commit-turn-output!: epistemic-chat-causal-cut-commit-turn-output!
  execute-mcone!: epistemic-chat-causal-cut-execute-mcone! release!: epistemic-chat-causal-cut-release!)
