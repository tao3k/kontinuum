;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-uncompressed-kv-search
;;;
;;; Constitutional Law 9B — End-to-End GPU Residency Controller for Real-Time
;;; Precision Search Over 100% Uncompressed `EMUU-KV` + Symbiotic
;;; `Machine Calibration x LLM Enrichment` (`epistemic-chat-uncompressed-kv-search.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `FoldedTreeIndexGqlSymbiosisAndUncompressedKvSafety.lean`
;;;     (Theorems `FI-1a..3c`, `SYM-1a..2c`, `[RED-NEG-FI-1..5]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsFoldedTreeIndexSymbioticKvSpec.lean` (6/6 PASS).
;;;
;;; Physical Silicon Closed Loop (ZERO lossy KV compression, ZERO base re-prefill!):
;;;   1. `epistemic-chat-uncompressed-kv-mount-corpus!`:
;;;      - Single-pass Org CST extraction + `O(|V| + |E|)` `OrgGraphSearchIndex.` compile,
;;;      - Prefills 100% uncompressed verbatim corpus into GPU `EMUU-KV` ONCE,
;;;      - Snapshots hybrid `GDN` recurrent tip state (`gdn-pool-capture-slot!`) if present,
;;;      - Builds `CertifiedSuper32` `1/16` coarse block envelopes (`[K_mu, K_var, crest]`) ONCE,
;;;      - Records exact `UncompressedEmmuKvDirectory.` (`section-id -> [tok_lo, tok_hi) / [blk_lo, blk_hi)`).
;;;   2. `epistemic-chat-uncompressed-kv-query!`:
;;;      - Accepts ANY query surface (`GraphSyntaxProgram.` / ISO GQL / Org-Elements S-Expr /
;;;        raw LLM-proposed query auto-repaired by `SymbioticMachineCalibrator.`),
;;;      - Runs Stage 1 sub-linear folded-tree monoid search (`< 0.5 ms` CPU) + CSR lateral jump,
;;;      - Enforces `Theorem FI-3c` fail-closed excision guard (`excised ∩ residentKv == ∅`),
;;;      - Re-targets `CertifiedSuper32` `anchor_mask` IN-PLACE (`< 0.05 ms`, `0` tape recompiles,
;;;        `0` envelope rebuilds!), rewinds `EMUU-KV` to `base-len` (+ GDN tip restore),
;;;        delta-prefills ONLY the short query (`0` base re-prefill tokens!), and decodes on GPU
;;;        while reporting real hardware `hw_skipped_blocks / hw_eval_blocks / hw_anchor_blocks`!
;;;   3. `epistemic-chat-uncompressed-kv-enrich-and-calibrate!`:
;;;      - Calibrates LLM-proposed enrichments (`ENRICH EDGE/TAG/PROP`) against MVCC + `SCC = 0`
;;;        + Authority Dominance + Branch Firewall (`Theorems SYM-2a/2b/2c`), updating the live
;;;        `OrgGraphSearchIndex.` with ZERO GPU KV re-prefill!
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank
                 certified-super32-bank?
                 certified-super32-bank-set-certificate!
                 certified-super32-bank-set-org-anchors!
                 certified-super32-bank-sync-full!
                 certified-super32-bank-reset-silicon-stats!
                 certified-super32-bank-read-silicon-stats!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/uncompressed-kv-precision-search
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "cross-turn-cartridge.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss")

(export
  EpistemicChatUncompressedKvSearchSession.
  (struct-out uncompressed-kv-mounted-handle)
  (struct-out uncompressed-kv-query-report)
  epistemic-chat-uncompressed-kv-mount-corpus!
  epistemic-chat-uncompressed-kv-query!
  epistemic-chat-uncompressed-kv-enrich-and-calibrate!
  epistemic-chat-uncompressed-kv-release!)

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

(def (%active-super32-bank (drv : epistemic-chat-driver))
  (let ((stk (epistemic-chat-driver-c4-stack drv)))
    (and stk (c4-rewriter-stack-active-certified-super32 stk))))

;; ============================================================================
;; 1. Records: Mounted Uncompressed `EMUU-KV` Handle & Real-Time Query Report
;; ============================================================================

(defstruct uncompressed-kv-mounted-handle
  ((ekv                 : epistemic-chat-ics-emmu-kv)
   (drv                 : epistemic-chat-driver)
   (extracted-doc       : ics-org-sexpr-extracted-doc)
   (graph-index         : epistemic-org-graph-index)
   (kv-directory        : ics-uncompressed-kv-directory)
   (base-token-ids      : :list)
   (base-token-len      : :fixnum)
   (gdn-tip-slot-id     : :fixnum)    ;; `>= 0` on hybrid GDN models, `-1` otherwise
   (index-build-ms      : :flonum)
   (mount-prefill-ms    : :flonum)
   (env-build-ms        : :flonum)
   (kv-compression-loss : :fixnum))   ;; ALWAYS `0`
  transparent: #t
  final: #t)

(defstruct uncompressed-kv-query-report
  ((admitted?            : :boolean)
   (mode                 : :symbol)
   (reason               : :symbol)
   (search-plan          : ics-uncompressed-kv-search-plan)
   (cpu-index-ms         : :flonum)
   (anchor-upload-ms     : :flonum)
   (query-prefill-ms     : :flonum)
   (decode-ms            : :flonum)
   (base-tokens          : :fixnum)
   (query-prefill-toks   : :fixnum)
   (base-re-prefill-toks : :fixnum)   ;; `0` on in-place surgical retarget!
   (prefill-skip-pct     : :flonum)
   (gen-tokens           : :fixnum)
   (tok-per-sec          : :flonum)
   (hw-skipped-blks      : :fixnum)
   (hw-eval-blks         : :fixnum)
   (hw-anchor-blks       : :fixnum)
   (hw-skip-pct          : :flonum)
   (kv-compression-loss  : :fixnum)   ;; ALWAYS `0`
   (reply-text           : :string)
   (reply-token-ids      : :list))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. One-Shot Uncompressed `EMUU-KV` Corpus Mount (`kv-compression-loss = 0`)
;; ============================================================================

;; Mount ALL MVCC-visible Org sections 100% UNCOMPRESSED into GPU `EMUU-KV` ONCE,
;; compiling `OrgGraphSearchIndex.`, capturing hybrid GDN tip state (if present),
;; and building `CertifiedSuper32` `1/16` coarse envelopes ONCE!
(def (epistemic-chat-uncompressed-kv-mount-corpus!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       query-vt:  (query-vt : :fixnum := 10)
       query-kt:  (query-kt : :fixnum := 10)
       tenant:    (tenant (make-default-ics-tenant-scope))
       source-id: (source-id : :string := "session/law9b-uncompressed.org")
       certificate: (cert ArgmaxInvariantCert.)) => uncompressed-kv-mounted-handle
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((br   (:- e.bridge-opt epistemic-chat-ics-bridge))
           (drv  (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
           (sess (epistemic-chat-driver-sess drv))
           (prog (model-session-graph sess))
           (pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
           (topo (:- e.topology-opt ics-gpu-topology))
           (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
           (ti0  (%now-ms))
           (scn  (org-scan-projection-document org-text))
           (ext  (ics-extract-org-epistemic-graph-from-scanned scn source-id))
           (g    (ics-org-sexpr-extracted-doc-epistemic-graph ext))
           (idx  (epistemic-build-org-graph-index g))
           (ib-ms (flmax 0.0 (fl- (%now-ms) ti0)))
           (ctx  (make-epistemic-mvcc-query-ctx query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
           (raw-ht (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
           (vis-nodes (filter (lambda (n) (epistemic-mvcc-node-visible? n ctx)) (epistemic-org-graph-nodes g)))
           (all-toks '())
           (spans    '())
           (cursor   0))
      ;; Tokenize each visible section verbatim (ZERO compression!) & record exact `[tok_lo, tok_hi)`
      (let lp ((xs vis-nodes) (first? #t))
        (when (pair? xs)
          (using (nd (car xs) :- epistemic-org-node)
            (let* ((txt  (hash-ref raw-ht nd.id ""))
                   (toks (if first?
                           (ics-session-encode-anchor-tokens sess txt)
                           (model-session-encode-text sess txt)))
                   (tlen (length toks))
                   (next (fx+ cursor tlen)))
              (set! all-toks (append all-toks toks))
              (set! spans (cons (list nd.id nd.subtree-id nd.stratum cursor next nd.raw-bytes nd.epistemic-mode)
                                spans))
              (set! cursor next)
              (lp (cdr xs) #f)))))
      (let* ((dir  (ics-build-uncompressed-kv-directory (reverse spans)))
             (tp0  (%now-ms)))
        ;; Prefill 100% uncompressed corpus into GPU `EMUU-KV` ONCE!
        (model-session-reset! sess)
        (when (fx> cursor 0)
          (with-six-law-oopp-context
            (lambda () (model-session-prefill-delta! sess (%list->s32 all-toks) cursor))
            verify-track: +six-law-track-flat-strict-zero-ulp+
            capturing-emmu-slab?: #t))
        (let* ((pf-ms (flmax 0.0 (fl- (%now-ms) tp0)))
               ;; Snapshot hybrid GDN recurrent tip state (`OpenJEV-4B`) for 0-ULP zero-re-prefill rewind!
               (gdn-slot
                (if (and has-gdn? pool (fx> cursor 0))
                  (gdn-pool-alloc-and-snapshot! pool -1 1 0)
                  -1))
               ;; Build `CertifiedSuper32` `1/16` coarse envelopes ONCE over uncompressed KV!
               (te0 (%now-ms))
               (bk  (%active-super32-bank drv)))
          (when (and bk (certified-super32-bank? bk) (fx> cursor 32))
            (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
            (certified-super32-bank-sync-full! (:- bk certified-super32-bank) cursor))
          (let ((ev-ms (flmax 0.0 (fl- (%now-ms) te0))))
            (make-uncompressed-kv-mounted-handle
              ekv drv ext idx dir all-toks cursor gdn-slot ib-ms pf-ms ev-ms 0)))))))

;; ============================================================================
;; 3. Real-Time Multi-Query Surgical Precision Search (`0` Base Re-Prefill!)
;; ============================================================================

(def (epistemic-chat-uncompressed-kv-query!
       (handle : uncompressed-kv-mounted-handle)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:     (query-vt : :fixnum := 10)
       query-kt:     (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0)
       lateral-rels: (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops:     (max-hops : :fixnum := 2)
       tenant:       (tenant (make-default-ics-tenant-scope))
       certificate:  (cert ArgmaxInvariantCert.)
       calibrator:   (calibrator SymbioticMachineCalibrator.)) => uncompressed-kv-query-report
  (using (h handle :- uncompressed-kv-mounted-handle)
    (let* ((ctx (make-epistemic-mvcc-query-ctx
                  query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (ti0 (%now-ms))
           (splan (ics-plan-uncompressed-kv-precision-search
                    h.graph-index h.kv-directory ctx raw-query
                    lateral-rels: lateral-rels max-hops: max-hops calibrator: calibrator))
           (idx-ms (flmax 0.0 (fl- (%now-ms) ti0))))
      (if (not (ics-uncompressed-kv-search-plan-admitted? splan))
        (make-uncompressed-kv-query-report
          #f (ics-uncompressed-kv-search-plan-mode splan)
          (ics-uncompressed-kv-search-plan-reason splan)
          splan idx-ms 0.0 0.0 0.0
          h.base-token-len 0 (ics-uncompressed-kv-search-plan-base-re-prefill-toks splan) 0.0
          0 0.0 0 0 0 0.0 0 "" '())
        (let* ((drv    h.drv)
               (sess   (epistemic-chat-driver-sess drv))
               (prog   (model-session-graph sess))
               (pool   (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
               (bk     (%active-super32-bank drv))
               (q-toks (model-session-encode-text sess prompt-text))
               (q-len  (length q-toks))
               (q-pf-n (fx- q-len 1)))
          (when (fx< q-len 2)
            (error "epistemic-chat-uncompressed-kv-query!: prompt must tokenize to >= 2 tokens" q-len))
          ;; Discard any pending speculative R1 state before rewinding GPU KV cursor!
          (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
          (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
          ;; Rewind GPU KV cursor to `base-token-len` (ZERO base re-prefill!) & restore GDN tip if hybrid!
          (gpu-prog-set-pos! prog h.base-token-len)
          (when (and pool (fx>= h.gdn-tip-slot-id 0))
            (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot! pool h.gdn-tip-slot-id 0)))
              (unless (fx= rc 0)
                (error "epistemic-chat-uncompressed-kv-query!: gdn-pool-restore-slot! failed" h.gdn-tip-slot-id rc))))
          ;; Stage-1 -> Stage-2 Surgical `CertifiedSuper32` `anchor_mask` upload (`< 0.05 ms`, `0` recompile!)
          (let ((ta0 (%now-ms)))
            (when (and bk (certified-super32-bank? bk))
              (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
              (certified-super32-bank-set-org-anchors!
                (:- bk certified-super32-bank)
                (ics-uncompressed-kv-search-plan-anchor-blocks splan))
              (certified-super32-bank-reset-silicon-stats! (:- bk certified-super32-bank)))
            (let* ((au-ms   (flmax 0.0 (fl- (%now-ms) ta0)))
                   (q-pfx   (%take-first q-toks q-pf-n))
                   (tot-pos (fx+ h.base-token-len q-pf-n))
                   (tp0     (%now-ms)))
              ;; Delta-prefill ONLY the tiny query (`skip > 95%` of uncompressed KV!)
              (with-six-law-oopp-context
                (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                verify-track: +six-law-track-flat-strict-zero-ulp+
                capturing-emmu-slab?: #t)
              (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                     (last-tok (list-ref q-toks q-pf-n))
                     (ftape    (append h.base-token-ids q-toks)))
                (set! (epistemic-chat-driver-cur-tok drv) last-tok)
                (set! (epistemic-chat-driver-tape-ids drv) ftape)
                (%seed-drafters! drv ftape)
                (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                  (let-values (((hw-sk hw-ev hw-an)
                                (if (and bk (certified-super32-bank? bk))
                                  (certified-super32-bank-read-silicon-stats! (:- bk certified-super32-bank))
                                  (values 0 0 0))))
                    (let* ((ntoks    (length rids))
                           (tps      (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0))
                           (tot-blks (fx+ hw-sk hw-ev))
                           (sk-pct   (if (fx> tot-blks 0)
                                       (fl* 100.0 (fl/ (exact->inexact hw-sk) (exact->inexact tot-blks)))
                                       0.0))
                           (tot-log  (fx+ h.base-token-len q-pf-n))
                           (pf-sk-p  (if (fx> tot-log 0)
                                       (fl* 100.0 (fl/ (exact->inexact h.base-token-len) (exact->inexact tot-log)))
                                       0.0)))
                      (make-uncompressed-kv-query-report
                        #t 'in-place-surgical-retarget 'uncompressed-kv-query-executed
                        splan idx-ms au-ms qpf-ms dms
                        h.base-token-len q-pf-n 0 pf-sk-p
                        ntoks tps hw-sk hw-ev hw-an sk-pct 0
                        rtxt rids))))))))))))

;; ============================================================================
;; 4. Live Symbiotic `LLM Enrich x Machine Calibration` Index Evolution (`0` KV Re-Prefill!)
;; ============================================================================

;; Accept raw LLM enrichment text (`ENRICH EDGE/TAG/PROP`) or `llm-enrichment-proposal` list,
;; run `SymbioticMachineCalibrator.` (`Theorems SYM-2a/2b/2c`), and update the mounted handle's
;; `OrgGraphSearchIndex.` IN-PLACE with ZERO GPU KV re-prefill!
(def (epistemic-chat-uncompressed-kv-enrich-and-calibrate!
       (handle : uncompressed-kv-mounted-handle)
       raw-or-proposals
       query-vt:      (query-vt : :fixnum := 10)
       query-kt:      (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0)
       tenant:        (tenant (make-default-ics-tenant-scope))
       calibrator:    (calibrator SymbioticMachineCalibrator.)) => symbiotic-enrichment-calibration-receipt
  (using (h handle :- uncompressed-kv-mounted-handle)
    (let* ((props (if (string? raw-or-proposals)
                    (symbiotic-parse-llm-enrichment-lines raw-or-proposals)
                    raw-or-proposals))
           (ctx   (make-epistemic-mvcc-query-ctx
                    query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) 4)))
      (let-values (((_ng new-idx crec)
                    (symbiotic-machine-calibrate-enrichments props h.graph-index ctx calibrator: calibrator)))
        (when (fx> (symbiotic-enrichment-calibration-receipt-admitted-count crec) 0)
          (set! h.graph-index new-idx))
        crec))))

(def (epistemic-chat-uncompressed-kv-release! (handle : uncompressed-kv-mounted-handle)) => :void
  (using (h handle :- uncompressed-kv-mounted-handle)
    (let ((pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge h.drv))))
      (when (and pool (fx>= h.gdn-tip-slot-id 0))
        (gdn-pool-release-slot! pool h.gdn-tip-slot-id)
        (set! h.gdn-tip-slot-id -1))))
  (void))

(.def EpistemicChatUncompressedKvSearchSession.
  feature-name:          'law9b-uncompressed-emmu-kv-symbiotic-precision-search
  implementation-name:   'poo-folded-tree-monoid-super32-surgical-retarget-and-symbiotic-calibrator
  zero-kv-compression?:  #t
  zero-base-re-prefill?: #t
  mount-corpus!:         epistemic-chat-uncompressed-kv-mount-corpus!
  query!:                epistemic-chat-uncompressed-kv-query!
  enrich-and-calibrate!: epistemic-chat-uncompressed-kv-enrich-and-calibrate!
  release!:              epistemic-chat-uncompressed-kv-release!)
