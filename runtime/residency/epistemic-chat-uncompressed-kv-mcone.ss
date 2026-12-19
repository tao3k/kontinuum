;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-uncompressed-kv-mcone
;;;
;;; Constitutional Law 9C — Hardware `exclude_mask` Zero-Re-Prefill Retraction
;;; Over 100% Uncompressed `EMUU-KV` × `K = 1` `M-Cone` Multi-Hole Parallel
;;; Execution × Cross-Session `.org` SSOT Persistence of Calibrated LLM Enrichments
;;; (`epistemic-chat-uncompressed-kv-mcone.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `HardwareExcludeMaskMconeAndOrgEnrichPersistenceSafety.lean`
;;;     (Theorems `EX-1a..1c`, `EX-2a..2e`, `EX-3`, `EX-4a..4b`, `[RED-NEG-EX-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsHardwareExcludeMconeOrgEnrichSpec.lean` (6/6 PASS).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank
                 certified-super32-bank?
                 certified-super32-bank-set-certificate!
                 certified-super32-bank-set-org-anchors!
                 certified-super32-bank-set-org-excludes!
                 certified-super32-bank-clear-org-excludes!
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
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
                 execute-mcone-single-request!
                 thought-mcone-report-converged?
                 thought-mcone-report-total-tokens
                 thought-mcone-report-decode-ms
                 thought-mcone-report-bpat-gb
                 thought-mcone-report-bpat-reduction-x
                 thought-mcone-report-nan-count
                 thought-mcone-report-hole-outputs)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/uncompressed-kv-precision-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "cross-turn-cartridge.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss"
        "epistemic-chat-uncompressed-kv-search.ss")

(export
  EpistemicChatUncompressedKvMcone.
  (struct-out uncompressed-kv-exclude-query-report)
  (struct-out uncompressed-kv-mcone-report)
  epistemic-chat-uncompressed-kv-mount-aligned!
  epistemic-chat-uncompressed-kv-retract-sections!
  epistemic-chat-uncompressed-kv-query-with-exclude!
  epistemic-chat-uncompressed-kv-execute-mcone!
  epistemic-chat-uncompressed-kv-persist-enrichments!)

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

(def (%drop-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k))
    (if (or (fx<= rem 0) (null? cur))
      cur
      (lp (cdr cur) (fx- rem 1)))))

(def (%repeat-tok (tok : :fixnum) (cnt : :fixnum)) => :list
  (let lp ((k cnt) (acc '()))
    (if (fx<= k 0) acc (lp (fx- k 1) (cons tok acc)))))

;; Model-blind benign whitespace pad token discovery (ZERO hardcoded token IDs!).
(def (%discover-pad-token (sess : :t)) => :fixnum
  (let ((nl (model-session-encode-text sess "\n")))
    (if (pair? nl)
      (let lp ((xs nl)) (if (null? (cdr xs)) (:- (car xs) :fixnum) (lp (cdr xs))))
      (let ((sp (model-session-encode-text sess " ")))
        (if (pair? sp) (:- (car sp) :fixnum) 0)))))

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

;; Feed query tokens strictly through `CertifiedSuper32` (`run-lmhead = 1`, `B <= 16`)
;; so `cs32_is_excluded` masks every retracted block during query delta-prefill (`Theorem EX-2d`)!
(def (%masked-query-prefill-chunks! prog tenc (q-toks : :list)) => :void
  (let lp ((rem q-toks))
    (when (pair? rem)
      (let* ((n     (length rem))
             (cb    (fxmin 16 n))
             (chunk (%take-first rem cb))
             (rc    (gpu-prog-sync-forced-span! prog tenc (%list->s32 chunk) cb 1)))
        (when (fx< rc 0)
          (error "epistemic-chat-uncompressed-kv-query-with-exclude!: masked query prefill failed" cb rc))
        (lp (%drop-first rem cb)))))
  (void))

;; ============================================================================
;; 1. Records: Hardware-Excluded Query Report & Uncompressed `M-Cone` Report
;; ============================================================================

(defstruct uncompressed-kv-exclude-query-report
  ((admitted?            : :boolean)
   (mode                 : :symbol)
   (reason               : :symbol)
   (exclude-plan         : ics-hardware-exclude-retarget-plan)
   (cpu-index-ms         : :flonum)
   (mask-upload-ms       : :flonum)
   (query-prefill-ms     : :flonum)
   (decode-ms            : :flonum)
   (base-tokens          : :fixnum)
   (query-prefill-toks   : :fixnum)
   (base-re-prefill-toks : :fixnum)    ;; ALWAYS `0` when admitted!
   (exclude-block-count  : :fixnum)
   (anchor-block-count   : :fixnum)
   (prefill-skip-pct     : :flonum)
   (gen-tokens           : :fixnum)
   (tok-per-sec          : :flonum)
   (hw-skipped-blks      : :fixnum)
   (hw-eval-blks         : :fixnum)
   (hw-anchor-blks       : :fixnum)
   (hw-skip-pct          : :flonum)
   (kv-compression-loss  : :fixnum)    ;; ALWAYS `0`
   (reply-text           : :string)
   (reply-token-ids      : :list))
  transparent: #t
  final: #t)

(defstruct uncompressed-kv-mcone-report
  ((admitted?            : :boolean)
   (mode                 : :symbol)
   (reason               : :symbol)
   (exclude-plan         : ics-hardware-exclude-retarget-plan)
   (holes-completed      : :fixnum)
   (total-gen-tokens     : :fixnum)
   (decode-ms            : :flonum)
   (tok-per-sec          : :flonum)
   (bpat-gb              : :flonum)
   (bpat-gain-x          : :flonum)
   (nan-count            : :fixnum)
   (base-tokens          : :fixnum)
   (base-re-prefill-toks : :fixnum)    ;; ALWAYS `0`!
   (exclude-block-count  : :fixnum)
   (hw-skipped-blks      : :fixnum)
   (hw-eval-blks         : :fixnum)
   (hw-anchor-blks       : :fixnum)
   (kv-compression-loss  : :fixnum)    ;; ALWAYS `0`
   (hole-outputs         : :list))
  transparent: #t
  final: #t)

;; Discover revocable / overridable sections purely from the Org epistemic graph
;; (any section emitting `:CONTRADICTS:` / `:SUPERSEDES:` or declaring `:EPISTEMIC_REVOCABLE: true`
;; — ZERO hardcoded section IDs!).
(def (%discover-revocable-section-ids (g : epistemic-org-graph)) => :list
  (let ((ht (make-hash-table))
        (out '()))
    (for-each
      (lambda (ed)
        (let ((r (epistemic-lateral-edge-rel ed))
              (s (epistemic-lateral-edge-src-id ed)))
          (when (and (or (eq? r 'contradicts) (eq? r 'supersedes))
                     (not (hash-key? ht s)))
            (hash-put! ht s #t)
            (set! out (cons s out)))))
      (epistemic-org-graph-edges g))
    (for-each
      (lambda (nd)
        (using (n nd :- epistemic-org-node)
          (let lp ((ps n.props-alist))
            (when (pair? ps)
              (if (and (pair? (car ps)) (string? (caar ps))
                       (string-ci=? (caar ps) "EPISTEMIC_REVOCABLE")
                       (string? (cdar ps))
                       (or (string-ci=? (cdar ps) "true") (string-ci=? (cdar ps) "t") (string=? (cdar ps) "1")))
                (unless (hash-key? ht n.id)
                  (hash-put! ht n.id #t)
                  (set! out (cons n.id out)))
                (lp (cdr ps)))))))
      (epistemic-org-graph-nodes g))
    (reverse out)))

;; ============================================================================
;; 2. 32-Token Block-Aligned + Causal-Isolated Uncompressed Mount (`EX-2a & EX-2f`)
;; ============================================================================

(def (epistemic-chat-uncompressed-kv-mount-aligned!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       block-align-sections?: (block-align? : :boolean := #t)
       isolate-revocable?:    (isolate-revocable? : :boolean := #t)
       query-vt:  (query-vt : :fixnum := 10)
       query-kt:  (query-kt : :fixnum := 10)
       tenant:    (tenant (make-default-ics-tenant-scope))
       source-id: (source-id : :string := "session/law9c-uncompressed.org")
       certificate: (cert ArgmaxInvariantCert.)) => uncompressed-kv-mounted-handle
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((br   (:- e.bridge-opt epistemic-chat-ics-bridge))
           (drv  (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
           (sess (epistemic-chat-driver-sess drv))
           (prog (model-session-graph sess))
           (pool (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
           (topo (:- e.topology-opt ics-gpu-topology))
           (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
           (pad-tok  (%discover-pad-token sess))
           (ti0  (%now-ms))
           (scn  (org-scan-projection-document org-text))
           (ext  (ics-extract-org-epistemic-graph-from-scanned scn source-id))
           (g    (ics-org-sexpr-extracted-doc-epistemic-graph ext))
           (idx  (epistemic-build-org-graph-index g))
           (ib-ms (flmax 0.0 (fl- (%now-ms) ti0)))
           (ctx  (make-epistemic-mvcc-query-ctx query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
           (raw-ht (ics-org-sexpr-extracted-doc-raw-text-by-id ext))
           (vis-nodes (filter (lambda (n) (epistemic-mvcc-node-visible? n ctx)) (epistemic-org-graph-nodes g)))
           (rev-ids   (if (and isolate-revocable? block-align? (not has-gdn?))
                        (%discover-revocable-section-ids g)
                        '()))
           (rev-ht    (let ((t (make-hash-table))) (for-each (lambda (id) (hash-put! t id #t)) rev-ids) t))
           (all-toks  '())
           (sec-recs  '())   ;; list of `(sid toks start end rev?)`
           (spans     '())
           (cursor    0))
      (let lp ((xs vis-nodes) (first? #t))
        (when (pair? xs)
          (using (nd (car xs) :- epistemic-org-node)
            (let* ((txt   (hash-ref raw-ht nd.id ""))
                   (toks0 (if first?
                            (ics-session-encode-anchor-tokens sess txt)
                            (model-session-encode-text sess txt)))
                   (tlen0 (length toks0))
                   (rem   (if block-align? (fxmodulo (fx+ cursor tlen0) 32) 0))
                   (pad-n (if (fx> rem 0) (fx- 32 rem) 0))
                   (toks  (if (fx> pad-n 0) (append toks0 (%repeat-tok pad-tok pad-n)) toks0))
                   (next  (fx+ cursor (length toks)))
                   (rev?  (hash-key? rev-ht nd.id)))
              (set! all-toks (append all-toks toks))
              (set! sec-recs (cons (list nd.id toks cursor next rev?) sec-recs))
              (set! spans (cons (list nd.id nd.subtree-id nd.stratum cursor next nd.raw-bytes nd.epistemic-mode)
                                spans))
              (set! cursor next)
              (lp (cdr xs) #f)))))
      (let* ((ord-recs (reverse sec-recs))
             (iso-ids  (let ((acc '()))
                         (for-each (lambda (r) (when (list-ref r 4) (set! acc (cons (list-ref r 0) acc)))) ord-recs)
                         (reverse acc)))
             (dir      (ics-build-uncompressed-kv-directory (reverse spans) causal-isolated-ids: iso-ids))
             (tp0      (%now-ms))
             (saved-slabs '()))
        (model-session-reset! sess)
        (if (null? iso-ids)
          (when (fx> cursor 0)
            (with-six-law-oopp-context
              (lambda () (model-session-prefill-delta! sess (%list->s32 all-toks) cursor))
              verify-track: +six-law-track-flat-strict-zero-ulp+
              capturing-emmu-slab?: #t))
          ;; Theorem EX-2f Zero-Causal-Echo Mount:
          ;; Prefill each revocable section at its exact position, capture its Global-only KV slab,
          ;; overwrite its slot with neutral `\n` tokens so downstream sections have ZERO bits of
          ;; multi-layer causal echo, then blit the Global-only slabs back in `< 0.1 ms` DMA!
          (let ((pending-toks '())
                (pending-end  0))
            (def (flush-pending!)
              (when (pair? pending-toks)
                (with-six-law-oopp-context
                  (lambda () (model-session-prefill-delta! sess (%list->s32 pending-toks) pending-end))
                  verify-track: +six-law-track-flat-strict-zero-ulp+
                  capturing-emmu-slab?: #t)
                (set! pending-toks '())))
            (for-each
              (lambda (rec)
                (let ((toks (list-ref rec 1))
                      (st   (list-ref rec 2))
                      (en   (list-ref rec 3))
                      (rev? (list-ref rec 4)))
                  (if (not rev?)
                    (begin
                      (set! pending-toks (append pending-toks toks))
                      (set! pending-end en))
                    (let ((tlen (fx- en st)))
                      (flush-pending!)
                      (with-six-law-oopp-context
                        (lambda () (model-session-prefill-delta! sess (%list->s32 toks) en))
                        verify-track: +six-law-track-flat-strict-zero-ulp+
                        capturing-emmu-slab?: #t)
                      (let ((gslab (ics-capture-global-emmu-kv-slab! prog topo st tlen)))
                        (set! saved-slabs (cons (cons st gslab) saved-slabs))
                        (gpu-prog-set-pos! prog st)
                        (set! pending-toks (%repeat-tok pad-tok tlen))
                        (set! pending-end en))))))
              ord-recs)
            (flush-pending!)
            ;; Blit captured Global-only revocable slabs back into `[st .. en)` (`0` SWA disruption!)
            (for-each
              (lambda (pr)
                (ics-mount-global-emmu-kv-slab! prog topo (cdr pr) (car pr))
                (ics-free-emmu-kv-slab! prog (cdr pr)))
              (reverse saved-slabs))))
        (let* ((pf-ms (flmax 0.0 (fl- (%now-ms) tp0)))
               (gdn-slot
                (if (and has-gdn? pool (fx> cursor 0))
                  (gdn-pool-alloc-and-snapshot! pool -1 1 0)
                  -1))
               (te0 (%now-ms))
               (bk  (%active-super32-bank drv)))
          (when (and bk (certified-super32-bank? bk) (fx> cursor 32))
            (certified-super32-bank-clear-org-excludes! (:- bk certified-super32-bank))
            (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
            (certified-super32-bank-sync-full! (:- bk certified-super32-bank) cursor))
          (let ((ev-ms (flmax 0.0 (fl- (%now-ms) te0))))
            (make-uncompressed-kv-mounted-handle
              ekv drv ext idx dir all-toks cursor gdn-slot ib-ms pf-ms ev-ms 0)))))))

;; Retract one or more section IDs in-place inside `handle`'s `OrgGraphSearchIndex.`
;; (`< 0.5 ms` CPU, `0` GPU re-prefill, `0` KV compression!).
(def (epistemic-chat-uncompressed-kv-retract-sections!
       (handle : uncompressed-kv-mounted-handle)
       (retract-ids : :list)) => :fixnum
  (using (h handle :- uncompressed-kv-mounted-handle)
    (let* ((rht (let ((t (make-hash-table))) (for-each (lambda (id) (hash-put! t id #t)) retract-ids) t))
           (g0  (epistemic-org-graph-index-graph h.graph-index))
           (cnt 0)
           (new-nodes
            (map (lambda (nd)
                   (using (n nd :- epistemic-org-node)
                     (if (hash-key? rht n.id)
                       (begin
                         (set! cnt (fx+ cnt 1))
                         (make-epistemic-org-node
                           n.id n.parent-id n.subtree-id n.level n.stratum n.title
                           n.tags n.props-alist n.meta-alist n.babel-langs n.babel-names
                           n.has-materialized-results? +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+
                           n.branch-id n.valid-start n.valid-end n.tx-time n.authority
                           n.tenant n.raw-bytes n.l2-bytes n.l1-bytes n.fact-bindings))
                       n)))
                 (epistemic-org-graph-nodes g0)))
           (nht (let ((t (make-hash-table)))
                  (for-each (lambda (nd) (hash-put! t (epistemic-org-node-id nd) nd)) new-nodes)
                  t))
           (ng  (make-epistemic-org-graph new-nodes (epistemic-org-graph-edges g0) nht)))
      (set! h.graph-index (epistemic-build-org-graph-index ng))
      cnt)))

;; ============================================================================
;; 3. Hardware-Excluded Precision Query (`Theorems EX-1 & EX-2`, `0` Base Re-Prefill!)
;; ============================================================================

(def (epistemic-chat-uncompressed-kv-query-with-exclude!
       (handle : uncompressed-kv-mounted-handle)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:      (query-vt : :fixnum := 10)
       query-kt:      (query-kt : :fixnum := 10)
       active-branch: (active-branch : :fixnum := 0)
       lateral-rels:  (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops:      (max-hops : :fixnum := 2)
       tenant:        (tenant (make-default-ics-tenant-scope))
       certificate:   (cert ArgmaxInvariantCert.)
       calibrator:    (calibrator SymbioticMachineCalibrator.))
  => uncompressed-kv-exclude-query-report
  (using (h handle :- uncompressed-kv-mounted-handle)
    (let* ((topo     (:- (epistemic-chat-ics-emmu-kv-topology-opt h.ekv) ics-gpu-topology))
           (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
           (swa-win  (ics-gpu-topology-swa-window topo))
           (ctx      (make-epistemic-mvcc-query-ctx
                       query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (ti0      (%now-ms))
           (xplan    (ics-plan-uncompressed-kv-hardware-exclude-search
                       h.graph-index h.kv-directory ctx raw-query
                       has-gdn-layers?: has-gdn?
                       swa-window: swa-win
                       masked-query-prefill?: #t
                       lateral-rels: lateral-rels
                       max-hops: max-hops
                       calibrator: calibrator))
           (idx-ms   (flmax 0.0 (fl- (%now-ms) ti0))))
      (if (not (ics-hardware-exclude-retarget-plan-admitted? xplan))
        (make-uncompressed-kv-exclude-query-report
          #f (ics-hardware-exclude-retarget-plan-mode xplan)
          (ics-hardware-exclude-retarget-plan-reason xplan)
          xplan idx-ms 0.0 0.0 0.0
          h.base-token-len 0 (ics-hardware-exclude-retarget-plan-base-re-prefill-toks xplan)
          0 0 0.0 0 0.0 0 0 0 0.0 0 "" '())
        (let* ((drv    h.drv)
               (sess   (epistemic-chat-driver-sess drv))
               (prog   (model-session-graph sess))
               (tenc   (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
               (pool   (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
               (bk     (%active-super32-bank drv))
               (anc-b  (ics-hardware-exclude-retarget-plan-anchor-blocks xplan))
               (exc-b  (ics-hardware-exclude-retarget-plan-exclude-blocks xplan))
               (q-toks (model-session-encode-text sess prompt-text))
               (q-len  (length q-toks))
               (q-pf-n (fx- q-len 1)))
          (when (fx< q-len 2)
            (error "epistemic-chat-uncompressed-kv-query-with-exclude!: prompt must tokenize to >= 2 tokens" q-len))
          (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
          (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
          (gpu-prog-set-pos! prog h.base-token-len)
          (when (and pool (fx>= h.gdn-tip-slot-id 0) (null? exc-b))
            (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot! pool h.gdn-tip-slot-id 0)))
              (unless (fx= rc 0)
                (error "epistemic-chat-uncompressed-kv-query-with-exclude!: gdn restore failed" rc))))
          (let ((tm0 (%now-ms)))
            (when (and bk (certified-super32-bank? bk))
              (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
              (certified-super32-bank-set-org-anchors! (:- bk certified-super32-bank) anc-b)
              (certified-super32-bank-set-org-excludes! (:- bk certified-super32-bank) exc-b)
              (certified-super32-bank-reset-silicon-stats! (:- bk certified-super32-bank)))
            (let* ((mu-ms   (flmax 0.0 (fl- (%now-ms) tm0)))
                   (q-pfx   (%take-first q-toks q-pf-n))
                   (tot-pos (fx+ h.base-token-len q-pf-n))
                   (tp0     (%now-ms)))
              (if (pair? exc-b)
                ;; Theorem EX-2d: run query tokens strictly through masked CertifiedSuper32!
                (%masked-query-prefill-chunks! prog tenc q-pfx)
                (with-six-law-oopp-context
                  (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                  verify-track: +six-law-track-flat-strict-zero-ulp+
                  capturing-emmu-slab?: #t))
              (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                     (last-tok (list-ref q-toks q-pf-n))
                     (ftape    (if (pair? exc-b) q-toks (append h.base-token-ids q-toks))))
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
                      (make-uncompressed-kv-exclude-query-report
                        #t (ics-hardware-exclude-retarget-plan-mode xplan)
                        (ics-hardware-exclude-retarget-plan-reason xplan)
                        xplan idx-ms mu-ms qpf-ms dms
                        h.base-token-len q-pf-n 0
                        (length exc-b) (length anc-b) pf-sk-p
                        ntoks tps hw-sk hw-ev hw-an sk-pct 0
                        rtxt rids))))))))))))

;; ============================================================================
;; 4. Uncompressed `EMUU-KV` × `K = 1` `M-Cone` Multi-Hole Acceleration (`Theorem EX-3`)
;; ============================================================================

(def (epistemic-chat-uncompressed-kv-execute-mcone!
       (handle : uncompressed-kv-mounted-handle)
       raw-query
       (hole-prompts-alist : :list)
       max-gen-per-hole: (max-gen-per-hole : :fixnum := 32)
       max-lanes:        (max-lanes : :fixnum := 8)
       query-vt:         (query-vt : :fixnum := 10)
       query-kt:         (query-kt : :fixnum := 10)
       active-branch:    (active-branch : :fixnum := 0)
       lateral-rels:     (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops:         (max-hops : :fixnum := 2)
       tenant:           (tenant (make-default-ics-tenant-scope))
       certificate:      (cert ArgmaxInvariantCert.)
       calibrator:       (calibrator SymbioticMachineCalibrator.))
  => uncompressed-kv-mcone-report
  (using (h handle :- uncompressed-kv-mounted-handle)
    (let* ((topo     (:- (epistemic-chat-ics-emmu-kv-topology-opt h.ekv) ics-gpu-topology))
           (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
           (swa-win  (ics-gpu-topology-swa-window topo))
           (ctx      (make-epistemic-mvcc-query-ctx
                       query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (xplan    (ics-plan-uncompressed-kv-hardware-exclude-search
                       h.graph-index h.kv-directory ctx raw-query
                       has-gdn-layers?: has-gdn?
                       swa-window: swa-win
                       masked-query-prefill?: #t
                       lateral-rels: lateral-rels
                       max-hops: max-hops
                       calibrator: calibrator)))
      (if (not (ics-hardware-exclude-retarget-plan-admitted? xplan))
        (make-uncompressed-kv-mcone-report
          #f (ics-hardware-exclude-retarget-plan-mode xplan)
          (ics-hardware-exclude-retarget-plan-reason xplan)
          xplan 0 0 0.0 0.0 0.0 1.0 0
          h.base-token-len (ics-hardware-exclude-retarget-plan-base-re-prefill-toks xplan)
          0 0 0 0 0 '())
        (let* ((drv   h.drv)
               (sess  (epistemic-chat-driver-sess drv))
               (prog  (model-session-graph sess))
               (tenc  (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
               (pool  (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
               (bk    (%active-super32-bank drv))
               (anc-b (ics-hardware-exclude-retarget-plan-anchor-blocks xplan))
               (exc-b (ics-hardware-exclude-retarget-plan-exclude-blocks xplan))
               (eos   (filter (lambda (id) (and (fixnum? id) (fx>= id 0))) (model-session-eos-ids sess)))
               (b1b   (entropy-tree-governor-b1-bytes
                        (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
               (stems (map (lambda (pr)
                             (cons (:- (car pr) :symbol)
                                   (model-session-encode-text sess (:- (cdr pr) :string))))
                           hole-prompts-alist)))
          (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
          (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
          (gpu-prog-set-pos! prog h.base-token-len)
          (when (and pool (fx>= h.gdn-tip-slot-id 0) (null? exc-b))
            (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot! pool h.gdn-tip-slot-id 0)))
              (unless (fx= rc 0)
                (error "epistemic-chat-uncompressed-kv-execute-mcone!: gdn restore failed" rc))))
          (when (and bk (certified-super32-bank? bk))
            (certified-super32-bank-set-certificate! (:- bk certified-super32-bank) cert)
            (certified-super32-bank-set-org-anchors! (:- bk certified-super32-bank) anc-b)
            (certified-super32-bank-set-org-excludes! (:- bk certified-super32-bank) exc-b)
            (certified-super32-bank-reset-silicon-stats! (:- bk certified-super32-bank)))
          (let* ((rep (execute-mcone-single-request!
                        prog tenc h.base-token-ids stems
                        (lambda (ts) (model-session-decode-tokens->string sess ts))
                        max-gen-per-hole: max-gen-per-hole
                        max-lanes: (fxmin max-lanes (length stems))
                        eos-ids: eos
                        b1-bytes: b1b
                        reuse-live-prefix-pos: h.base-token-len
                        pending-dirty?: #f
                        gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool drv)))
                 (toks (thought-mcone-report-total-tokens rep))
                 (dms  (flmax 0.01 (thought-mcone-report-decode-ms rep)))
                 (tps  (fl/ (fl* (exact->inexact toks) 1000.0) dms)))
            (let-values (((hw-sk hw-ev hw-an)
                          (if (and bk (certified-super32-bank? bk))
                            (certified-super32-bank-read-silicon-stats! (:- bk certified-super32-bank))
                            (values 0 0 0))))
              (make-uncompressed-kv-mcone-report
                (thought-mcone-report-converged? rep)
                (ics-hardware-exclude-retarget-plan-mode xplan)
                'uncompressed-kv-mcone-executed
                xplan (length stems) toks dms tps
                (thought-mcone-report-bpat-gb rep)
                (thought-mcone-report-bpat-reduction-x rep)
                (thought-mcone-report-nan-count rep)
                h.base-token-len 0 (length exc-b)
                hw-sk hw-ev hw-an 0
                (thought-mcone-report-hole-outputs rep)))))))))

;; ============================================================================
;; 5. Cross-Session `.org` SSOT Persistence of Calibrated Enrichments (`Theorem EX-4`)
;; ============================================================================

(def (epistemic-chat-uncompressed-kv-persist-enrichments!
       (org-text : :string)
       (crec : symbiotic-enrichment-calibration-receipt))
  => ics-org-enrichment-persist-receipt
  (ics-persist-calibrated-enrichments-to-org org-text crec))

(.def EpistemicChatUncompressedKvMcone.
  feature-name:          'law9c-hardware-exclude-uncompressed-emmu-kv-mcone-and-org-persist
  implementation-name:   'poo-packed-exclude-mask-mcone-antichain-and-orgize-ssot-persister
  zero-kv-compression?:  #t
  zero-base-re-prefill?: #t
  zero-sidecars?:        #t
  mount-aligned!:        epistemic-chat-uncompressed-kv-mount-aligned!
  retract-sections!:     epistemic-chat-uncompressed-kv-retract-sections!
  query-with-exclude!:   epistemic-chat-uncompressed-kv-query-with-exclude!
  execute-mcone!:        epistemic-chat-uncompressed-kv-execute-mcone!
  persist-enrichments!:  epistemic-chat-uncompressed-kv-persist-enrichments!)
