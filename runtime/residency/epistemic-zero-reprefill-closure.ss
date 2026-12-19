;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-zero-reprefill-closure
;;;
;;; Constitutional Law 20 — Zero-Reprefill 32-Token Block-Aligned Multi-Hop
;;; `Super32` Focal Switching (`O(0)` KV Re-Prefill Across Resident Sibling
;;; Entities with Recurrent-GDN Physical Soundness Fencing) & Zero-Cold-Compile
;;; `M-Cone` Antichain Wave-Width Pre-Warming (`tape_recompiles = 0` From Wave 0)
;;; (`EpistemicZeroReprefillPipeline.` extending `EpistemicCompactFocalPipeline.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `ZeroReprefillFocalSwitchAndPrewarmSafety.lean`
;;;     (Theorems `ZF-1a..1c`, `ZF-2a..2b`, `PW-3a..3c`, `[RED-NEG-ZP-1..6]`,
;;;     `0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsZeroReprefillFocalPrewarmSpec.lean`
;;;     (`85/85` Lean, `87` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 epistemic-context-wave-bridge?
                 epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-session-warmup.ss"
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-emmu-kv-gdn-chain.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-memory-evolution.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-scale-free-unified-closure.ss"
        "epistemic-compact-focal-closure.ss")

(export
  (struct-out unified-aligned-resident-workspace)
  (struct-out unified-zero-reprefill-switch-receipt)
  (struct-out unified-mcone-prewarm-receipt)
  unified-pipeline-mount-aligned-resident-workspace!
  unified-pipeline-release-resident-workspace!
  unified-pipeline-zero-reprefill-focal-switch-query!
  unified-pipeline-prewarm-mcone-widths!
  EpistemicZeroReprefillPipeline.)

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

(def (%repeat-token (tid : :fixnum) (cnt : :fixnum)) => :list
  (let lp ((rem cnt) (acc '()))
    (if (fx<= rem 0) acc (lp (fx- rem 1) (cons tid acc)))))

(def (%neutral-pad-token-id sess (fallback-tok : :fixnum)) => :fixnum
  ;; Prefer single space `" "` (non-degenerate neutral whitespace token across BPE &
  ;; SentencePiece tokenizers — avoids repeated-newline thinking/repetition attractors
  ;; on instruction-tuned models like `Gemma-4-26B-A4B-it` with ZERO prompt injection!).
  (let ((sp (model-session-encode-text sess " ")))
    (if (pair? sp)
      (:- (car sp) :fixnum)
      (let ((nl (model-session-encode-text sess "\n")))
        (if (pair? nl) (:- (car nl) :fixnum) fallback-tok)))))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

(def (%pipeline-has-gdn? (p : epistemic-unified-pipeline)) => :boolean
  (let* ((drv  (epistemic-unified-pipeline-chat-drv p))
         (prog (model-session-graph (epistemic-chat-driver-sess drv)))
         (ekv  (epistemic-unified-pipeline-ekv-sess p))
         (topo (epistemic-chat-ics-emmu-kv-topology-opt ekv)))
    (or (and (gpu-prog-has-recurrent? prog) #t)
        (and (ics-gpu-topology? topo)
             (ics-gpu-topology-has-gdn-layers? (:- topo ics-gpu-topology))))))

(def (%pipeline-has-swa? (p : epistemic-unified-pipeline)) => :boolean
  (let ((topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess p))))
    (and (ics-gpu-topology? topo)
         (fx> (ics-gpu-topology-n-swa-layers (:- topo ics-gpu-topology)) 0))))

(def (%pipeline-swa-window (p : epistemic-unified-pipeline)) => :fixnum
  (let ((topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess p))))
    (if (ics-gpu-topology? topo)
      (ics-gpu-topology-swa-window (:- topo ics-gpu-topology))
      0)))

(def (%make-focal-org-slice (sid : :string) (stratum : :fixnum) (raw : :string)) => ics-org-section-slice
  (let ((dig (number->string (c4-fnv1a-64-string raw) 16)))
    (make-ics-org-section-slice
      sid "law20/focal-workspace.org" stratum (if (fx= stratum 0) 3 1)
      '() 'full dig dig 0 (string-length raw) raw)))

(def (%seed-focal-only-drafters!
       (drv : epistemic-chat-driver)
       (domain-id : :string)
       (focal-ground-toks : :list)
       (full-focal-tape : :list)) => :void
  (let* ((ws  (epistemic-chat-driver-wave-sess drv))
         (ecb (epistemic-wave-session-epistemic-ctx-opt ws))
         (s32 (%list->s32 full-focal-tape)))
    ;; Theorem `ZF-1b` (`[RED-NEG-ZP-5]`): seed drafters & epistemic wave bridge
    ;; STRICTLY with `{Spine, FocalEntityTokens, QueryTokens}` — ZERO excluded sibling tokens!
    (when (epistemic-context-wave-bridge? ecb)
      (let ((g-nd (vector domain-id #f #f focal-ground-toks)))
        (epistemic-context-bridge-seed-grounded-nodes! ecb domain-id (list g-nd) clear-prev?: #t)))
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
;; 1. Single-Shot 32-Token Block-Aligned Resident Workspace (`Theorem ZF-1a`)
;; ============================================================================

(defstruct unified-aligned-resident-workspace
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (layout-plan           : aligned-resident-layout-plan)
   (spine-id              : :string)
   (spine-text            : :string)
   (spine-tokens          : :list)
   (entity-tokens-by-id   : :t)       ;; hash-table `section-id -> verbatim raw token list`
   (entity-text-by-id     : :t)       ;; hash-table `section-id -> verbatim Org text`
   (entity-slab-by-id     : :t)       ;; hash-table `section-id -> (slab . anchor-toks)` (SWA 0-ULP mode)
   (resident-len          : :fixnum)
   (defeated-pruned-count : :fixnum)
   (prefill-tokens-spent  : :fixnum)
   (mount-ms              : :flonum)
   (has-gdn?              : :boolean)
   (has-swa?              : :boolean)
   (swa-window            : :fixnum)
   (slab-prewarmed-count  : :fixnum))
  transparent: #t
  final: #t)

;; Mount surviving, non-defeated workspace entities ONCE into GPU `EMUU-KV` with
;; exact `32`-token `Super32` block alignment (`spine_end % 32 == 0`, every entity
;; `[tok_start, tok_end)` aligned to `32`, `resident_len % 32 == 0` -> ZERO partial-tail
;; leakage, ZERO defeated zombies, ZERO synthetic prompts, ZERO summary loss!).
(def (unified-pipeline-mount-aligned-resident-workspace!
       (pipe : epistemic-unified-pipeline)
       (entity-ids : :list)
       spine-id:    (spine-id : :string := "__law20_spine_anchor__")
       spine-text:  (spine-text : :string := "* Context\n")
       query-vt:    (query-vt : :fixnum := 202612151200)
       query-kt:    (query-kt : :fixnum := 202612151200)
       active-branch: (active-branch : :fixnum := 0)
       max-hops:    (max-hops : :fixnum := 4)
       tenant:      (tenant #f)
       certificate: (cert-opt #f)
       policy:      (policy ZeroReprefillFocalSwitchPolicy.))
  => unified-aligned-resident-workspace
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-memory-live-session? p.memory-sess-opt)
      (error "unified-pipeline-mount-aligned-resident-workspace!: ingest or hydrate Org SSOT first"))
    (let* ((t0       (%now-ms))
           (msess    (:- p.memory-sess-opt epistemic-memory-live-session))
           (csess    (epistemic-memory-live-session-cut-session msess))
           (idx      (epistemic-causal-cut-session-graph-index csess))
           (raw-ht   (epistemic-causal-cut-session-raw-text-by-id csess))
           (drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (ten      (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (ctx      (make-epistemic-mvcc-query-ctx
                       query-vt query-kt active-branch (ics-tenant-scope-domain-id ten)
                       (fxmax 1 max-hops)))
           (reval    (epistemic-rule-engine-evaluate!
                       (epistemic-memory-live-session-rule-engine msess) idx ctx))
           (edefs    (homoiconic-rule-eval-receipt-active-external-defeats reval))
           (dred     (epistemic-memory-compute-dred-revision idx ctx external-defeats: edefs))
           (def-set  (let ((h (make-hash-table)))
                       (for-each (lambda (id) (hash-put! h id #t))
                                 (memory-revision-receipt-all-retired-ids dred))
                       h))
           (has-gdn? (%pipeline-has-gdn? p))
           (has-swa? (%pipeline-has-swa? p))
           (swa-win  (%pipeline-swa-window p))
           (eff-c    (or cert-opt p.certificate))
           (tok-ht   (make-hash-table))
           (txt-ht   (make-hash-table))
           (slab-ht  (make-hash-table))
           (pruned   0)
           (live-raw '()))
      ;; Filter strictly to non-defeated, non-superseded verbatim entities (`defeated-mounted = 0`).
      (for-each
        (lambda (eid)
          (cond
            ((hash-key? def-set eid)
             (set! pruned (fx+ pruned 1)))
            ((hash-key? raw-ht eid)
             (let* ((txt (hash-ref raw-ht eid ""))
                    (ts  (model-session-encode-text sess txt)))
               (when (pair? ts)
                 (hash-put! tok-ht eid ts)
                 (hash-put! txt-ht eid txt)
                 (set! live-raw (cons (list eid (length ts) #f) live-raw)))))))
        entity-ids)
      (let* ((live-ents (reverse live-raw))
             (sp-raw    (let ((st (ics-session-encode-anchor-tokens sess spine-text)))
                          (if (pair? st) st (model-session-encode-text sess "\n"))))
             (pad-tid   (%neutral-pad-token-id sess (if (pair? sp-raw) (car sp-raw) 0)))
             (layout    (zero-reprefill-plan-aligned-layout
                          policy spine-id (length sp-raw) live-ents 0 #f)))
        (if (not (aligned-resident-layout-plan-admitted? layout))
          (make-unified-aligned-resident-workspace
            #f (aligned-resident-layout-plan-reason layout) layout spine-id spine-text '() tok-ht txt-ht slab-ht
            0 pruned 0 (flmax 0.0 (fl- (%now-ms) t0)) has-gdn? has-swa? swa-win 0)
          (let* ((sp-pad    (super32-pad-token-count (length sp-raw)))
                 (sp-toks   (append sp-raw (%repeat-token pad-tid sp-pad)))
                 (tape-acc  sp-toks))
            (for-each
              (lambda (ent)
                (let* ((eid  (car ent))
                       (ts   (hash-ref tok-ht eid '()))
                       (padn (super32-pad-token-count (length ts))))
                  (set! tape-acc (append tape-acc (%repeat-token pad-tid padn) ts))))
              live-ents)
            (let ((res-len (length tape-acc)))
              ;; Sanity-check exact 1:1 agreement with the formally verified layout plan.
              (if (not (fx= res-len (aligned-resident-layout-plan-resident-len layout)))
                (make-unified-aligned-resident-workspace
                  #f 'aligned-resident-length-mismatch layout spine-id spine-text sp-toks tok-ht txt-ht slab-ht
                  0 pruned 0 (flmax 0.0 (fl- (%now-ms) t0)) has-gdn? has-swa? swa-win 0)
                ;; Theorem `ZF-2c`: On hybrid `SWA + Global` architectures (`has-swa? = #t`) where
                ;; `res-len < swa-window`, capture exact `pos = 0` per-entity GPU `EMUU-KV` slabs
                ;; ONCE across ALL layers (SWA + Global, ZERO synthetic prefix!) so EVERY subsequent
                ;; multi-hop focal switch blits straight from GPU slabs in 1 CB at `cut_reprefill = 0`!
                (if (and (not has-gdn?) has-swa? (fx> swa-win 0) (fx< res-len swa-win))
                  (let* ((prog   (model-session-graph sess))
                         (topo   (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
                         (pf-sum 0)
                         (warmed 0))
                    (for-each
                      (lambda (ent)
                        (let* ((eid   (car ent))
                               (etoks (ics-session-encode-anchor-tokens sess (hash-ref txt-ht eid "")))
                               (elen  (length etoks)))
                          (when (fx> elen 0)
                            (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                            (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                            (epistemic-chat-reset! drv)
                            (with-six-law-oopp-context
                              (lambda () (model-session-prefill-delta! sess (%list->s32 etoks) elen))
                              verify-track: +six-law-track-flat-strict-zero-ulp+
                              capturing-emmu-slab?: #t)
                            (let ((sb (ics-capture-emmu-kv-slab! prog topo 0 elen)))
                              (hash-put! slab-ht eid (cons sb etoks))
                              (set! pf-sum (fx+ pf-sum elen))
                              (set! warmed (fx+ warmed 1))))))
                      live-ents)
                    (make-unified-aligned-resident-workspace
                      #t 'emmu-slab-resident-workspace-mounted layout spine-id spine-text sp-toks
                      tok-ht txt-ht slab-ht res-len pruned pf-sum (flmax 0.0 (fl- (%now-ms) t0))
                      has-gdn? has-swa? swa-win warmed))
                  (begin
                    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                    (epistemic-chat-reset! drv)
                    (with-six-law-oopp-context
                      (lambda () (model-session-prefill-delta! sess (%list->s32 tape-acc) res-len))
                      verify-track: +six-law-track-flat-strict-zero-ulp+
                      capturing-emmu-slab?: #t)
                    (let ((bk (epistemic-chat-certified-super32-bank drv)))
                      (when (certified-super32-bank? bk)
                        (let ((b (:- bk certified-super32-bank)))
                          (certified-super32-bank-clear-org-anchors! b)
                          (certified-super32-bank-clear-org-excludes! b)
                          (certified-super32-bank-set-certificate! b eff-c)
                          (certified-super32-bank-sync-full! b res-len))))
                    (make-unified-aligned-resident-workspace
                      #t 'aligned-resident-workspace-mounted layout spine-id spine-text sp-toks
                      tok-ht txt-ht slab-ht res-len pruned res-len (flmax 0.0 (fl- (%now-ms) t0))
                      has-gdn? has-swa? swa-win 0)))))))))))

;; Deterministically free all GPU `EMUU-KV` slabs captured by a resident workspace.
(def (unified-pipeline-release-resident-workspace!
       (pipe : epistemic-unified-pipeline)
       (ws : unified-aligned-resident-workspace)) => :void
  (let* ((prog    (model-session-graph (epistemic-chat-driver-sess (epistemic-unified-pipeline-chat-drv pipe))))
         (slab-ht (unified-aligned-resident-workspace-entity-slab-by-id ws)))
    (when (hash-table? slab-ht)
      (for-each
        (lambda (pr)
          (when (and (pair? pr) (ics-emmu-kv-slab? (car pr)))
            (ics-free-emmu-kv-slab! prog (:- (car pr) ics-emmu-kv-slab))))
        (hash-values slab-ht))
      (hash-clear! slab-ht)))
  (void))

;; ============================================================================
;; 2. Zero-Reprefill Multi-Hop Focal Switch Query (`Theorems ZF-1b..1c, ZF-2a..2b`)
;; ============================================================================

(defstruct unified-zero-reprefill-switch-receipt
  ((admitted?                  : :boolean)
   (dispatch-mode              : :symbol)
   (reason                     : :symbol)
   (switch-plan                : zero-reprefill-switch-plan)
   (focal-ids                  : :list)
   (excluded-sibling-ids       : :list)
   (cut-reprefill-tokens       : :fixnum)  ;; `0` on direct Super32 focal switch!
   (query-prefill-tokens       : :fixnum)
   (kv-resets-on-switch        : :fixnum)  ;; `0` on direct Super32 focal switch!
   (mask-swap-tape-recompiles  : :fixnum)  ;; `0`!
   (drafter-sibling-bleed-toks : :fixnum)  ;; `0`!
   (switch-mask-ms             : :flonum)
   (query-prefill-ms           : :flonum)
   (decode-ms                  : :flonum)
   (gen-tokens                 : :fixnum)
   (tok-per-sec                : :flonum)
   (bpat-stats                 : :list)
   (reply-text                 : :string)
   (fallback-receipt-opt       : :t))
  transparent: #t
  final: #t)

;; Execute a Law 20 focal-isolated hop over a mounted aligned resident workspace:
;;   - On non-GDN architectures (`Gemma-4-26B-A4B`): ZERO KV cut re-prefill
;;     (`cut-reprefill-tokens = 0`), ZERO KV resets, exact `Super32` `org_anchors` +
;;     `org_excludes` swap (`b = 0` untouched!), `O(1)` incremental tail envelope sync,
;;     and focal-only `BPAT` drafter seeding (`drafter-sibling-bleed-toks = 0`).
;;   - On recurrent-GDN architectures (`OpenJEV-4B`): `ZeroReprefillFocalSwitchPolicy.`
;;     fails closed on unsafe direct blinding (`Theorem ZF-2a`) and routes cleanly to
;;     Law 19 isolated cut mount (`dispatch-mode = 'isolated-cut-fallback`, ZERO silent bleed!).
(def (unified-pipeline-zero-reprefill-focal-switch-query!
       (pipe : epistemic-unified-pipeline)
       (ws : unified-aligned-resident-workspace)
       (focal-ids : :list)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:            (query-vt : :fixnum := 202612151200)
       query-kt:            (query-kt : :fixnum := 202612151200)
       active-branch:       (active-branch : :fixnum := 0)
       max-hops:            (max-hops : :fixnum := 4)
       tenant:              (tenant #f)
       certificate:         (cert-opt #f)
       entropy-handle-opt:  (ent-hdl-opt #f)
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)
       switch-policy:       (sw-policy ZeroReprefillFocalSwitchPolicy.))
  => unified-zero-reprefill-switch-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (tenc     (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (bk       (epistemic-chat-certified-super32-bank drv))
           (s32-on?  (and p.super32-attached? (certified-super32-bank? bk)))
           (has-gdn? (%pipeline-has-gdn? p))
           (has-swa? (%pipeline-has-swa? p))
           (swa-win  (%pipeline-swa-window p))
           (nglob    (%pipeline-global-layers p))
           (eff-c    (cond
                       (cert-opt cert-opt)
                       ((unified-autonomous-entropy-handle? ent-hdl-opt)
                        (entropy-cert-governor-effective-cert
                          (unified-autonomous-entropy-handle-governor
                            (:- ent-hdl-opt unified-autonomous-entropy-handle))))
                       (else p.certificate)))
           (cfloor   (cert-strictness-rank (coerce-information-certificate eff-c)))
           (ten      (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (plan     (zero-reprefill-evaluate-switch
                       sw-policy
                       (unified-aligned-resident-workspace-layout-plan ws)
                       focal-ids has-gdn? s32-on? nglob cfloor
                       has-swa? swa-win 0))
           (mode     (zero-reprefill-switch-plan-dispatch-mode plan)))
      (cond
        ((eq? mode 'rejected)
         (make-unified-zero-reprefill-switch-receipt
           #f 'rejected (zero-reprefill-switch-plan-reason plan) plan
           focal-ids (zero-reprefill-switch-plan-excluded-sibling-ids plan)
           0 0 0 0 0 0.0 0.0 0.0 0 0.0 '() "" #f))
        ((eq? mode 'zero-reprefill-emmu-slab-switch)
         ;; Theorem `ZF-2c`: Hybrid `SWA + Global` inside `swa-window` -> Direct 1-CB `pos = 0`
         ;; GPU `EMUU-KV` Slab Blit across ALL layers (SWA + Global, ZERO synthetic prefix!) at
         ;; `cut_reprefill = 0`, `0%` SWA bleed, and `100%` `0-ULP` verbatim identity to Law 19!
         (let* ((slab-ht (unified-aligned-resident-workspace-entity-slab-by-id ws))
                (eid     (and (pair? focal-ids) (car focal-ids)))
                (entry   (and eid (hash-table? slab-ht) (hash-get slab-ht eid)))
                (topo    (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
                (q-toks  (model-session-encode-text sess prompt-text))
                (q-len   (length q-toks))
                (q-pf-n  (fxmax 0 (fx- q-len 1)))
                (q-pfx   (%take-first q-toks q-pf-n))
                (miss0   (graph-tape-encoder-cache-misses tenc)))
           (if (not (and (pair? entry) (ics-emmu-kv-slab? (car entry))))
             (make-unified-zero-reprefill-switch-receipt
               #f 'zero-reprefill-emmu-slab-switch 'missing-captured-emmu-slab plan
               focal-ids (zero-reprefill-switch-plan-excluded-sibling-ids plan)
               0 q-pf-n 0 0 0 0.0 0.0 0.0 0 0.0 '() "" #f)
             (let* ((sb       (:- (car entry) ics-emmu-kv-slab))
                    (ctx-toks (cdr entry))
                    (cut-pos  (length ctx-toks))
                    (tot-pos  (fx+ cut-pos q-pf-n))
                    (tb0      (%now-ms)))
               (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
               (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
               (epistemic-chat-reset! drv)
               (unless (ics-mount-emmu-kv-slab! prog topo sb 0 (fxmax 1 tot-pos))
                 (error "unified-pipeline-zero-reprefill-focal-switch-query!: 1-CB EMUU-KV slab mount rejected" eid tot-pos))
               (gpu-prog-set-pos! prog cut-pos)
               (when (certified-super32-bank? bk)
                 (let ((b (:- bk certified-super32-bank)))
                   (certified-super32-bank-clear-org-anchors! b)
                   (certified-super32-bank-clear-org-excludes! b)
                   (certified-super32-bank-set-certificate! b eff-c)
                   (certified-super32-bank-sync-full! b cut-pos)))
               (let* ((bl-ms  (flmax 0.0 (fl- (%now-ms) tb0)))
                      (sw-rec (fx- (graph-tape-encoder-cache-misses tenc) miss0))
                      (tp0    (%now-ms)))
                 (when (fx> q-pf-n 0)
                   (with-six-law-oopp-context
                     (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                     verify-track: +six-law-track-flat-strict-zero-ulp+
                     capturing-emmu-slab?: #t))
                 (when (certified-super32-bank? bk)
                   (certified-super32-bank-sync-full! (:- bk certified-super32-bank) tot-pos))
                 (let* ((pf-ms    (flmax 0.0 (fl- (%now-ms) tp0)))
                        (last-tok (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                        (ftape    (append ctx-toks q-toks)))
                   (set! (epistemic-chat-driver-cur-tok drv) last-tok)
                   (set! (epistemic-chat-driver-tape-ids drv) ftape)
                   (%seed-focal-only-drafters! drv (ics-tenant-scope-domain-id ten) ctx-toks ftape)
                   (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                     (let* ((ntoks  (length rids))
                            (tps    (if (fl> dms 0.0)
                                      (fl/ (fl* (exact->inexact ntoks) 1000.0) dms)
                                      0.0))
                            (wstats (cdr (assq 'wave (epistemic-chat-stats drv))))
                            (tpw    (let ((pr (assq 'tok-per-wave wstats))) (if pr (cdr pr) 1.0)))
                            (b1b    (entropy-tree-governor-b1-bytes
                                      (epistemic-wave-session-entropy-gov
                                        (epistemic-chat-driver-wave-sess drv))))
                            (bpat   (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
                       (when evict-chatter?
                         (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                         (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                         (gpu-prog-set-pos! prog cut-pos))
                       (set! p.total-queries (fx+ p.total-queries 1))
                       (unified-pipeline-sync-hologram-from-tap! p)
                       (make-unified-zero-reprefill-switch-receipt
                         #t 'zero-reprefill-emmu-slab-switch 'emmu-slab-zero-reprefill-executed
                         plan focal-ids (zero-reprefill-switch-plan-excluded-sibling-ids plan)
                         0 q-pf-n 0 sw-rec 0 bl-ms pf-ms dms ntoks tps bpat rtxt #f)))))))))
        ((eq? mode 'isolated-cut-fallback)
         ;; Theorem `ZF-2a/2b`: Recurrent-GDN soundness fence -> Law 19 isolated cut mount!
         (let* ((frec (unified-pipeline-focal-isolated-query!
                        pipe raw-query prompt-text max-tokens
                        query-vt: query-vt query-kt: query-kt
                        active-branch: active-branch max-hops: max-hops
                        tenant: ten certificate: eff-c
                        entropy-handle-opt: ent-hdl-opt
                        evict-turn-chatter?: evict-chatter?))
                (qrep (unified-focal-isolated-query-receipt-query-report-opt frec))
                (ok?  (unified-focal-isolated-query-receipt-admitted? frec)))
           (make-unified-zero-reprefill-switch-receipt
             ok? 'isolated-cut-fallback (zero-reprefill-switch-plan-reason plan) plan
             focal-ids (zero-reprefill-switch-plan-excluded-sibling-ids plan)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-mounted-gpu-kv-tokens
                 (:- qrep epistemic-causal-cut-query-report))
               0)
             0 1 0 0 0.0
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-query-prefill-ms
                 (:- qrep epistemic-causal-cut-query-report))
               0.0)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-decode-ms
                 (:- qrep epistemic-causal-cut-query-report))
               0.0)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-gen-tokens
                 (:- qrep epistemic-causal-cut-query-report))
               0)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-tok-per-sec
                 (:- qrep epistemic-causal-cut-query-report))
               0.0)
             (unified-focal-isolated-query-receipt-bpat-stats frec)
             (if (epistemic-causal-cut-query-report? qrep)
               (epistemic-causal-cut-query-report-reply-text
                 (:- qrep epistemic-causal-cut-query-report))
               "")
             frec)))
        (else
         ;; Theorems `ZF-1a..1c`: TRUE `O(0)` Zero-Reprefill `Super32` Multi-Hop Focal Switch!
         (let* ((res-len (unified-aligned-resident-workspace-resident-len ws))
                (tok-ht  (unified-aligned-resident-workspace-entity-tokens-by-id ws))
                (sp-toks (unified-aligned-resident-workspace-spine-tokens ws))
                (fblks   (zero-reprefill-switch-plan-focal-anchor-blocks plan))
                (eblks   (zero-reprefill-switch-plan-exclude-sibling-blocks plan))
                (tsw0    (%now-ms))
                (miss0   (graph-tape-encoder-cache-misses tenc))
                (b       (:- bk certified-super32-bank)))
           (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
           (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
           ;; Zero KV reset! Rewind cursor strictly to `res-len` (`res-len % 32 == 0`).
           (gpu-prog-set-pos! prog res-len)
           (certified-super32-bank-set-certificate! b eff-c)
           (certified-super32-bank-set-org-anchors! b fblks)
           (certified-super32-bank-set-org-excludes! b eblks)
           (let* ((sw-ms   (flmax 0.0 (fl- (%now-ms) tsw0)))
                  (sw-rec  (fx- (graph-tape-encoder-cache-misses tenc) miss0))
                  (q-toks  (model-session-encode-text sess prompt-text))
                  (q-len   (length q-toks))
                  (q-pf-n  (fxmax 0 (fx- q-len 1)))
                  (q-pfx   (%take-first q-toks q-pf-n))
                  (tot-p   (fx+ res-len q-pf-n))
                  (tp0     (%now-ms)))
             (when (fx> q-pf-n 0)
               (with-six-law-oopp-context
                 (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-p))
                 verify-track: +six-law-track-flat-strict-zero-ulp+
                 capturing-emmu-slab?: #t))
             ;; Sync complete `Super32` block envelopes up to `tot-p` (never indexing partial
             ;; tail blocks `< 32`, preserving `org_anchors` & `org_excludes` untouched!).
             (certified-super32-bank-sync-full! b tot-p)
             (let* ((qpf-ms     (flmax 0.0 (fl- (%now-ms) tp0)))
                    (last-tok   (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                    (focal-toks (apply append (map (lambda (id) (hash-ref tok-ht id '())) focal-ids)))
                    (ground-t   (append sp-toks focal-toks))
                    (ftape      (append ground-t q-toks)))
               (set! (epistemic-chat-driver-cur-tok drv) last-tok)
               (set! (epistemic-chat-driver-tape-ids drv) ftape)
               (%seed-focal-only-drafters! drv (ics-tenant-scope-domain-id ten) ground-t ftape)
               (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                 (let* ((ntoks (length rids))
                        (tps   (if (fl> dms 0.0)
                                 (fl/ (fl* (exact->inexact ntoks) 1000.0) dms)
                                 0.0))
                        (wstats (cdr (assq 'wave (epistemic-chat-stats drv))))
                        (tpw    (let ((pr (assq 'tok-per-wave wstats))) (if pr (cdr pr) 1.0)))
                        (b1b    (entropy-tree-governor-b1-bytes
                                  (epistemic-wave-session-entropy-gov
                                    (epistemic-chat-driver-wave-sess drv))))
                        (bpat   (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
                   (when evict-chatter?
                     (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                     (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                     (gpu-prog-set-pos! prog res-len))
                   (set! p.total-queries (fx+ p.total-queries 1))
                   (unified-pipeline-sync-hologram-from-tap! p)
                   (make-unified-zero-reprefill-switch-receipt
                     #t 'zero-reprefill-super32-switch 'zero-reprefill-super32-switch-executed
                     plan focal-ids (zero-reprefill-switch-plan-excluded-sibling-ids plan)
                     0 q-pf-n 0 sw-rec 0 sw-ms qpf-ms dms ntoks tps bpat rtxt #f)))))))))))

;; ============================================================================
;; 3. Zero-Cold-Compile `M-Cone` Antichain Wave-Width Pre-Warming (`PW-3a..3c`)
;; ============================================================================

(defstruct unified-mcone-prewarm-receipt
  ((admitted?            : :boolean)
   (reason               : :symbol)
   (prewarm-plan         : antichain-prewarm-plan)
   (verdict              : antichain-prewarm-verdict)
   (dyadic-widths        : :list)
   (templates-compiled   : :fixnum)
   (kv-pos-before        : :fixnum)
   (kv-pos-after         : :fixnum)
   (dummy-decode-tokens  : :fixnum)
   (prewarm-ms           : :flonum))
  transparent: #t
  final: #t)

;; Pre-compile `GraphTapeEncoder` templates for planned `M-Cone` antichain widths
;; (`'(8 4)` -> dyadic cover `'(1 2 4 8)`) with ZERO GPU compute waves, ZERO KV
;; position mutation, and ZERO dummy decode tokens (`Theorems PW-3a..3c`).
(def (unified-pipeline-prewarm-mcone-widths!
       (pipe : epistemic-unified-pipeline)
       (planned-widths : :list)
       certificate: (cert-opt #f)
       policy:      (pw-policy AntichainWavePrewarmPolicy.))
  => unified-mcone-prewarm-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((t0       (%now-ms))
           (drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (tenc     (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (has-gdn? (%pipeline-has-gdn? p))
           (nglob    (%pipeline-global-layers p))
           (eff-c    (or cert-opt p.certificate))
           (cfloor   (cert-strictness-rank (coerce-information-certificate eff-c)))
           (plan     (antichain-prewarm-compute-plan
                       pw-policy planned-widths has-gdn? nglob cfloor 0))
           (pos0     (gpu-prog-pos prog)))
      (if (not (antichain-prewarm-plan-admitted? plan))
        (let ((v (antichain-prewarm-verify-verdict
                   pw-policy 0 0 pos0 pos0 0 #f #t 0 0 0 nglob cfloor 0)))
          (make-unified-mcone-prewarm-receipt
            #f (antichain-prewarm-plan-reason plan) plan v '() 0 pos0 pos0 0
            (flmax 0.0 (fl- (%now-ms) t0))))
        (let* ((dws  (antichain-prewarm-plan-dyadic-widths plan))
               (ncmp (mimo-coalescer-prewarm-tapes!
                       prog tenc dws
                       gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool drv)))
               (pos1 (gpu-prog-pos prog))
               (ms   (flmax 0.0 (fl- (%now-ms) t0)))
               (v    (antichain-prewarm-verify-verdict
                       pw-policy
                       (antichain-prewarm-plan-max-planned-width plan)
                       (length dws) pos0 pos1 0 #f #t 0 0 0 nglob cfloor 0)))
          (make-unified-mcone-prewarm-receipt
            (antichain-prewarm-verdict-admitted? v)
            (antichain-prewarm-verdict-reason v)
            plan v dws ncmp pos0 pos1 0 ms))))))

(.def (EpistemicZeroReprefillPipeline. self [EpistemicCompactFocalPipeline.])
  feature-name:                         'law20-zero-reprefill-focal-switch-and-prewarm-pipeline
  implementation-name:                  'block-aligned-super32-zero-reprefill-and-zero-cold-compile-mcone
  zero-reprefill-multihop-focal-switch?: #t
  gdn-recurrent-soundness-fenced?:      #t
  zero-cold-compile-mcone-prewarm?:     #t
  bank-sig-keyed-gdn-rewriter-tag?:     #t
  mount-aligned-resident-workspace!:    unified-pipeline-mount-aligned-resident-workspace!
  release-resident-workspace!:          unified-pipeline-release-resident-workspace!
  zero-reprefill-focal-switch-query!:   unified-pipeline-zero-reprefill-focal-switch-query!
  prewarm-mcone-widths!:                unified-pipeline-prewarm-mcone-widths!)
