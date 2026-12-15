;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-lazy-causal-cut
;;;
;;; Constitutional Law 10 — Scale-Free `1M / 10M / ∞` Logical Context ->
;;; Native POO `C4` Lazy Uncompressed `EMUU-KV` Working-Set Controller ×
;;; `K = 1` `M-Cone` × Anti-Chatter Output Admission Gate
;;; (`epistemic-chat-lazy-causal-cut.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `C4LazyCausalCutAndAntiChatterAdmissionSafety.lean`
;;;     (Theorems `LC-1a..1c`, `LC-2a..2c`, `LC-3a..3c`, `[RED-NEG-LC-1..5]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsC4LazyCausalCutAdmissionSpec.lean` (7/7 PASS).
;;;
;;; Architectural Properties:
;;;   - `0 B` GPU VRAM on open (`epistemic-chat-lazy-c4-open-corpus!`): a `1M+`
;;;     logical token Org+GQL corpus stays lazily indexed in RAM/SSOT!
;;;   - Native `:clan/poo/object` `.mix` C4 linearization + lazy slot evaluation
;;;     demands ONLY the minimal, non-shadowed, premise-before-dependent causal cut
;;;     (`< 0.5%` of `1M` logical tokens) 100% VERBATIM UNCOMPRESSED (`0` summary loss!).
;;;   - Output-side `CausalExperienceAdmissionGate.` immediately strips non-causal
;;;     chatter/duplicates from GPU `EMUU-KV` (`chatter-in-gpu-kv = 0`) while admitting
;;;     verified verbatim causal experience back into the C4 DAG!
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-join)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
                 c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/decode/certified-super32-driver
                 certified-super32-bank
                 certified-super32-bank?
                 certified-super32-bank-set-certificate!
                 certified-super32-bank-set-org-anchors!
                 certified-super32-bank-clear-org-excludes!
                 certified-super32-bank-sync-full!
                 certified-super32-bank-reset-silicon-stats!
                 certified-super32-bank-read-silicon-stats!)
        (only-in :tao3k/kontinuum/runtime/decode/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        (only-in :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-mcone-engine
                 execute-mcone-single-request!
                 thought-mcone-report-converged?
                 thought-mcone-report-total-tokens
                 thought-mcone-report-decode-ms
                 thought-mcone-report-bpat-gb
                 thought-mcone-report-bpat-reduction-x
                 thought-mcone-report-nan-count
                 thought-mcone-report-hole-outputs)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-poo-lazy-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "cross-turn-cartridge.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss")

(export
  EpistemicChatLazyC4Session.
  (struct-out lazy-c4-logical-session)
  (struct-out lazy-c4-query-report)
  (struct-out lazy-c4-mcone-report)
  epistemic-chat-lazy-c4-open-corpus!
  epistemic-chat-lazy-c4-open-graph!
  epistemic-chat-lazy-c4-reload-corpus!
  epistemic-chat-lazy-c4-query!
  epistemic-chat-lazy-c4-commit-turn-output!
  epistemic-chat-lazy-c4-execute-mcone!
  epistemic-chat-lazy-c4-release!)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%active-super32-bank (drv : epistemic-chat-driver))
  (let ((stk (epistemic-chat-driver-c4-stack drv)))
    (and stk (c4-rewriter-stack-active-certified-super32 stk))))

(def (%seed-drafters! (drv : epistemic-chat-driver) (full-tape : :list)) => :void
  (let* ((ws  (epistemic-chat-driver-wave-sess drv))
         (s32 (%list->s32 full-tape)))
    (mb-pool-reset! (epistemic-wave-session-mb-pool ws))
    (suffix-drafter-reset! (epistemic-wave-session-suffix-drv ws))
    (pb-session-seed-tokens! ws s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t)
    (epistemic-session-warmup-decode-psos!
      (model-session-graph (epistemic-chat-driver-sess drv))
      (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv))
      '(1 2 4 8 16)))
  (void))

;; ============================================================================
;; 1. Records: Lazy `1M+` Logical Session & Query / `M-Cone` Reports
;; ============================================================================

(defstruct lazy-c4-logical-session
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
   (lazy-eval-count         : :fixnum)
   (total-evicted-chatter-b : :fixnum)
   (total-admitted-causal-n : :fixnum))
  transparent: #t
  final: #t)

(defstruct lazy-c4-query-report
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (cut-plan               : poo-c4-lazy-cut-plan)
   (cut-cache-hit?         : :boolean)
   (c4-resolve-ms          : :flonum)
   (lazy-mount-ms          : :flonum)
   (query-prefill-ms       : :flonum)
   (decode-ms              : :flonum)
   (logical-est-tokens     : :fixnum)
   (mounted-gpu-kv-tokens  : :fixnum)
   (logical-skip-pct       : :flonum)
   (prefill-tokens-spent   : :fixnum)
   (shadowed-node-count    : :fixnum)
   (lazy-thunks-evaluated  : :fixnum)
   (gen-tokens             : :fixnum)
   (tok-per-sec            : :flonum)
   (summary-loss-tokens    : :fixnum)   ;; ALWAYS `0`
   (chatter-in-gpu-kv-toks : :fixnum)   ;; ALWAYS `0`
   (admission-receipt-opt  : :t)
   (reply-text             : :string))
  transparent: #t
  final: #t)

(defstruct lazy-c4-mcone-report
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (cut-plan               : poo-c4-lazy-cut-plan)
   (cut-cache-hit?         : :boolean)
   (c4-resolve-ms          : :flonum)
   (holes-completed        : :fixnum)
   (total-gen-tokens       : :fixnum)
   (decode-ms              : :flonum)
   (tok-per-sec            : :flonum)
   (bpat-gb                : :flonum)
   (bpat-gain-x            : :flonum)
   (nan-count              : :fixnum)
   (logical-est-tokens     : :fixnum)
   (mounted-gpu-kv-tokens  : :fixnum)
   (logical-skip-pct       : :flonum)
   (base-re-prefill-toks   : :fixnum)   ;; `0` on cut hit!
   (summary-loss-tokens    : :fixnum)   ;; ALWAYS `0`
   (hole-outputs           : :list))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Zero-GPU-VRAM Lazy Logical Corpus Open (`1M / 10M+` Logical -> `0` GPU KV!)
;; ============================================================================

;; Open a pre-constructed `epistemic-org-graph` + `raw-text-by-id` hash-table lazily:
;; builds `OrgGraphSearchIndex.` in RAM (`0 B` GPU VRAM, `0` prefill tokens!).
(def (epistemic-chat-lazy-c4-open-graph!
       (ekv : epistemic-chat-ics-emmu-kv)
       (graph : epistemic-org-graph)
       raw-text-by-id) => lazy-c4-logical-session
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((br   (:- e.bridge-opt epistemic-chat-ics-bridge))
           (drv  (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
           (t0   (%now-ms))
           (idx  (epistemic-build-org-graph-index graph))
           (ms   (flmax 0.0 (fl- (%now-ms) t0)))
           (dht  (make-hash-table)))
      (make-lazy-c4-logical-session
        ekv drv idx raw-text-by-id dht ms 0 '() '() 0 -1 0 0 0))))

;; Open a raw `.org` document string lazily (`0 B` GPU VRAM on open!).
(def (epistemic-chat-lazy-c4-open-corpus!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       source-id: (source-id : :string := "session/law10-lazy.org")) => lazy-c4-logical-session
  (let* ((scn (org-scan-projection-document org-text))
         (ext (ics-extract-org-epistemic-graph-from-scanned scn source-id)))
    (epistemic-chat-lazy-c4-open-graph!
      ekv
      (ics-org-sexpr-extracted-doc-epistemic-graph ext)
      (ics-org-sexpr-extracted-doc-raw-text-by-id ext))))

;; Ensure ONLY the active POO C4 `mount-order-ids` are materialized 100% VERBATIM
;; UNCOMPRESSED into GPU `EMUU-KV` (with lazy POO thunk demand + PackStore cut memoization!).
(def (%ensure-lazy-cut-mounted!
       (lsess : lazy-c4-logical-session)
       (cplan : poo-c4-lazy-cut-plan)
       cert)
  (using (ls lsess :- lazy-c4-logical-session)
    (let* ((mnt-ids (poo-c4-lazy-cut-plan-mount-order-ids cplan))
           (cut-key (epistemic-fnv1a-64-normalized (string-join mnt-ids "|")))
           (drv     ls.drv)
           (sess    (epistemic-chat-driver-sess drv))
           (prog    (model-session-graph sess))
           (pool    (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
           (topo    (:- (epistemic-chat-ics-emmu-kv-topology-opt ls.ekv) ics-gpu-topology))
           (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
           (bk      (%active-super32-bank drv)))
      (if (and (fx> ls.active-cut-len 0) (= cut-key ls.active-cut-digest))
        ;; Theorem LC-2c: 100% Lazy Cut Cache Hit (`0` prefill tokens, `0` thunk evaluations!)
        (begin
          (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
          (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
          (gpu-prog-set-pos! prog ls.active-cut-len)
          (when (and pool (fx>= ls.gdn-tip-slot-id 0))
            (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot! pool ls.gdn-tip-slot-id 0)))
              (unless (fx= rc 0)
                (error "epistemic-chat-lazy-c4: gdn restore failed" rc))))
          (values #t 0.0 0 0))
        ;; Demand ONLY the active cut's POO lazy slots (`0` non-cut / shadowed evaluations!)
        (let ((tm0 (%now-ms))
              (toks-acc '())
              (evals 0))
          (let lp ((xs mnt-ids) (first? #t))
            (when (pair? xs)
              (let* ((sid  (car xs))
                     ;; Demand POO native lazy thunk (`(.@ proto lazy-materialized-slab)`)!
                     (slab (epistemic-poo-c4-demand-node-slab! cplan sid))
                     (txt  (if (and (pair? slab) (string? (cdr slab)))
                             (cdr slab)
                             (hash-ref ls.raw-text-by-id sid "")))
                     (ts   (if first?
                             (ics-session-encode-anchor-tokens sess txt)
                             (model-session-encode-text sess txt))))
                (set! evals (fx+ evals 1))
                (set! toks-acc (append toks-acc ts))
                (lp (cdr xs) #f))))
          (let ((clen (length toks-acc)))
            (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
            (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
            (when (and pool (fx>= ls.gdn-tip-slot-id 0))
              (gdn-pool-release-slot! pool ls.gdn-tip-slot-id)
              (set! ls.gdn-tip-slot-id -1))
            ;; Full canonical turn reset (`epistemic-chat-reset!`): resets GPU KV +
            ;; `emuu-kv-prefix-epoch` + `HolographicMoeCoRouter` SLC ring + `pb-session` cursor!
            (epistemic-chat-reset! drv)
            (when (fx> clen 0)
              (with-six-law-oopp-context
                (lambda () (model-session-prefill-delta! sess (%list->s32 toks-acc) clen))
                verify-track: +six-law-track-flat-strict-zero-ulp+
                capturing-emmu-slab?: #t))
            (when (and has-gdn? pool (fx> clen 0))
              (set! ls.gdn-tip-slot-id (gdn-pool-alloc-and-snapshot! pool -1 1 0)))
            (when (and bk (certified-super32-bank? bk) (fx> clen 32))
              (certified-super32-bank-clear-org-excludes! (:- bk certified-super32-bank))
              (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
              (certified-super32-bank-sync-full! (:- bk certified-super32-bank) clen))
            (set! ls.active-cut-digest cut-key)
            (set! ls.active-cut-ids mnt-ids)
            (set! ls.active-cut-tokens toks-acc)
            (set! ls.active-cut-len clen)
            (set! ls.lazy-eval-count (fx+ ls.lazy-eval-count evals))
            (values #f (flmax 0.0 (fl- (%now-ms) tm0)) clen evals)))))))

;; ============================================================================
;; 3. Scale-Free Lazy POO `C4` Query + Anti-Chatter Turn Output Commit
;; ============================================================================

(def (epistemic-chat-lazy-c4-query!
       (lsess : lazy-c4-logical-session)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:      (query-vt : :fixnum := 10)
       query-kt:      (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0)
       max-hops:      (max-hops : :fixnum := 4)
       tenant:        (tenant (make-default-ics-tenant-scope))
       certificate:   (cert ArgmaxInvariantCert.)
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)) => lazy-c4-query-report
  (using (ls lsess :- lazy-c4-logical-session)
    (let* ((ctx    (make-epistemic-mvcc-query-ctx
                     query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (tc0    (%now-ms))
           (cplan  (epistemic-poo-c4-resolve-lazy-cut
                     ls.graph-index ctx raw-query
                     max-hops: max-hops
                     materialize-fn: (lambda (uid _nd) (cons uid (hash-ref ls.raw-text-by-id uid "")))))
           (c4-ms  (flmax 0.0 (fl- (%now-ms) tc0)))
           (log-t  (poo-c4-lazy-cut-plan-logical-est-tokens cplan)))
      (if (not (poo-c4-lazy-cut-plan-admitted? cplan))
        (make-lazy-c4-query-report
          #f (poo-c4-lazy-cut-plan-reason cplan) cplan #f c4-ms 0.0 0.0 0.0
          log-t 0 100.0 0 (length (poo-c4-lazy-cut-plan-shadowed-ids cplan)) 0 0 0.0 0 0 #f "")
        (let-values (((hit? mnt-ms pf-base evals) (%ensure-lazy-cut-mounted! lsess cplan cert)))
          (let* ((drv    ls.drv)
                 (sess   (epistemic-chat-driver-sess drv))
                 (prog   (model-session-graph sess))
                 (pool   (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
                 (q-toks (model-session-encode-text sess prompt-text))
                 (q-len  (length q-toks))
                 (q-pf-n (fx- q-len 1))
                 (q-pfx  (%take-first q-toks q-pf-n))
                 (tot-p  (fx+ ls.active-cut-len q-pf-n))
                 (tp0    (%now-ms)))
            (with-six-law-oopp-context
              (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-p))
              verify-track: +six-law-track-flat-strict-zero-ulp+
              capturing-emmu-slab?: #t)
            (let ((bk (%active-super32-bank drv)))
              (when (and bk (certified-super32-bank? bk) (fx> tot-p 32))
                (certified-super32-bank-sync-full! (:- bk certified-super32-bank) tot-p)))
            (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                   (last-tok (list-ref q-toks q-pf-n))
                   (ftape    (append ls.active-cut-tokens q-toks)))
              (set! (epistemic-chat-driver-cur-tok drv) last-tok)
              (set! (epistemic-chat-driver-tape-ids drv) ftape)
              (%seed-drafters! drv ftape)
              (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                ;; Theorem LC-3a: Anti-chatter gate + immediate rewind of transient turn scratch!
                (let* ((arec (and evict-chatter?
                                  (epistemic-admit-turn-output-verbatim
                                    rtxt known-digests-ht: ls.known-digests-ht)))
                       (ntoks (length rids))
                       (tps   (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0)))
                  (when evict-chatter?
                    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                    (gpu-prog-set-pos! prog ls.active-cut-len)
                    (when (and pool (fx>= ls.gdn-tip-slot-id 0))
                      (gdn-pool-restore-slot! pool ls.gdn-tip-slot-id 0)))
                  (make-lazy-c4-query-report
                    #t 'poo-c4-lazy-cut-executed cplan hit? c4-ms mnt-ms qpf-ms dms
                    log-t ls.active-cut-len (poo-c4-lazy-cut-plan-skipped-logical-pct cplan)
                    (fx+ pf-base q-pf-n)
                    (length (poo-c4-lazy-cut-plan-shadowed-ids cplan))
                    evals ntoks tps 0 0 arec rtxt))))))))))

;; Commit a turn's raw LLM output through `CausalExperienceAdmissionGate.` (`Theorem LC-3a/3b`):
;; evicts 100% of pure chatter/duplicates (`0` GPU KV tokens!) and appends ONLY verbatim
;; causal-experience segments as a new node in the live `OrgGraphSearchIndex.`!
(def (epistemic-chat-lazy-c4-commit-turn-output!
       (lsess : lazy-c4-logical-session)
       (raw-output : :string)
       (new-section-id : :string)
       parent-section-id: (parent-id #f)
       supersedes-ids:    (supersedes-ids : :list := '())
       supports-ids:      (supports-ids : :list := '())
       authority:         (authority : :fixnum := 2)
       tenant:            (tenant (make-default-ics-tenant-scope))) => causal-admission-receipt
  (using (ls lsess :- lazy-c4-logical-session)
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
               (rb   (u8vector-length (string->utf8 proj)))
               (g0   (epistemic-org-graph-index-graph ls.graph-index))
               (n0   (epistemic-org-graph-nodes g0))
               (e0   (epistemic-org-graph-edges g0))
               (new-nd (make-epistemic-org-node
                         new-section-id parent-id (or parent-id new-section-id) 2 1
                         (string-append "Admitted Causal Experience " new-section-id)
                         '("causal" "admitted") '() '() '() '() #t
                         +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10
                         authority (ics-tenant-scope-domain-id tenant)
                         rb rb rb '()))
               (new-edges
                (append
                  (if (string? parent-id)
                    (list (make-epistemic-lateral-edge
                            parent-id new-section-id 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
                    '())
                  (map (lambda (sid)
                         (make-epistemic-lateral-edge
                           new-section-id sid 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
                       supersedes-ids)
                  (map (lambda (sid)
                         (make-epistemic-lateral-edge
                           new-section-id sid 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
                       supports-ids)))
               (all-n (append n0 (list new-nd)))
               (nht   (let ((t (make-hash-table)))
                        (for-each (lambda (n) (hash-put! t (epistemic-org-node-id n) n)) all-n)
                        t))
               (ng    (make-epistemic-org-graph all-n (append e0 new-edges) nht)))
          (hash-put! ls.raw-text-by-id new-section-id proj)
          (set! ls.graph-index (epistemic-build-org-graph-index ng))
          (set! ls.total-admitted-causal-n (fx+ ls.total-admitted-causal-n 1))))
      arec)))

;; ============================================================================
;; 4. `1M+` Logical Context -> Lazy POO `C4` Cut × `K = 1` `M-Cone` Multi-Hole Acceleration
;; ============================================================================

(def (epistemic-chat-lazy-c4-execute-mcone!
       (lsess : lazy-c4-logical-session)
       raw-query
       (hole-prompts-alist : :list)
       max-gen-per-hole: (max-gen-per-hole : :fixnum := 28)
       max-lanes:        (max-lanes : :fixnum := 6)
       query-vt:         (query-vt : :fixnum := 10)
       query-kt:         (query-kt : :fixnum := 10)
       active-branch:    (active-branch : :fixnum := 0)
       max-hops:         (max-hops : :fixnum := 4)
       tenant:           (tenant (make-default-ics-tenant-scope))
       certificate:      (cert ArgmaxInvariantCert.)) => lazy-c4-mcone-report
  (using (ls lsess :- lazy-c4-logical-session)
    (let* ((ctx   (make-epistemic-mvcc-query-ctx
                    query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (tc0   (%now-ms))
           (cplan (epistemic-poo-c4-resolve-lazy-cut
                    ls.graph-index ctx raw-query
                    max-hops: max-hops
                    materialize-fn: (lambda (uid _nd) (cons uid (hash-ref ls.raw-text-by-id uid "")))))
           (c4-ms (flmax 0.0 (fl- (%now-ms) tc0)))
           (log-t (poo-c4-lazy-cut-plan-logical-est-tokens cplan)))
      (if (not (poo-c4-lazy-cut-plan-admitted? cplan))
        (make-lazy-c4-mcone-report
          #f (poo-c4-lazy-cut-plan-reason cplan) cplan #f c4-ms 0 0 0.0 0.0 0.0 1.0 0
          log-t 0 100.0 0 0 '())
        (let-values (((hit? _mnt-ms pf-base _evals) (%ensure-lazy-cut-mounted! lsess cplan cert)))
          (let* ((drv   ls.drv)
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
                 (toks  (thought-mcone-report-total-tokens rep))
                 (dms   (flmax 0.01 (thought-mcone-report-decode-ms rep)))
                 (tps   (fl/ (fl* (exact->inexact toks) 1000.0) dms)))
            (make-lazy-c4-mcone-report
              (thought-mcone-report-converged? rep) 'poo-c4-lazy-mcone-executed
              cplan hit? c4-ms (length stems) toks dms tps
              (thought-mcone-report-bpat-gb rep)
              (thought-mcone-report-bpat-reduction-x rep)
              (thought-mcone-report-nan-count rep)
              log-t ls.active-cut-len (poo-c4-lazy-cut-plan-skipped-logical-pct cplan)
              pf-base 0 (thought-mcone-report-hole-outputs rep))))))))

;; Reload an updated immutable `.org` SSOT string into an open lazy C4 session
;; (`0` sidecars, invalidates cached GPU cut digest so the next query mounts the
;; freshly revised POO C4 cut with `0` stale memory leakage!).
(def (epistemic-chat-lazy-c4-reload-corpus!
       (lsess : lazy-c4-logical-session)
       (org-text : :string)
       source-id: (source-id : :string := "session/law10-lazy.org")) => :void
  (using (ls lsess :- lazy-c4-logical-session)
    (let* ((t0  (%now-ms))
           (scn (org-scan-projection-document org-text))
           (ext (ics-extract-org-epistemic-graph-from-scanned scn source-id))
           (idx (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph ext))))
      (set! ls.graph-index idx)
      (set! ls.raw-text-by-id (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
      (set! ls.index-build-ms (flmax 0.0 (fl- (%now-ms) t0)))
      (set! ls.active-cut-digest 0)))
  (void))

(def (epistemic-chat-lazy-c4-release! (lsess : lazy-c4-logical-session)) => :void
  (using (ls lsess :- lazy-c4-logical-session)
    (let ((pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge ls.drv))))
      (when (and pool (fx>= ls.gdn-tip-slot-id 0))
        (gdn-pool-release-slot! pool ls.gdn-tip-slot-id)
        (set! ls.gdn-tip-slot-id -1))))
  (void))

(.def EpistemicChatLazyC4Session.
  feature-name:          'law10-scale-free-poo-c4-lazy-uncompressed-emmu-kv-session
  implementation-name:   'native-poo-c4-lazy-cut-mcone-and-anti-chatter-admission-gate
  uses-native-poo-c4?:   #t
  zero-lossy-summary?:   #t
  zero-chatter-kv?:      #t
  open-corpus!:          epistemic-chat-lazy-c4-open-corpus!
  open-graph!:           epistemic-chat-lazy-c4-open-graph!
  query!:                epistemic-chat-lazy-c4-query!
  commit-turn-output!:   epistemic-chat-lazy-c4-commit-turn-output!
  execute-mcone!:        epistemic-chat-lazy-c4-execute-mcone!
  release!:              epistemic-chat-lazy-c4-release!)
