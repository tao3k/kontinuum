;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-mvcc-mcone-interlock
;;;
;;; Constitutional Law 9 — End-to-End Silicon Residency Bridge for the 4-Plane
;;; Folded-Tree Lateral-Association Interlock:
;;;   `Org-Elements Adaptive S-Expr Searcher × ISO GQL × Tri-Modal Epistemic MVCC × M-Cone`
;;;   + Direct `reasoning/temporal-causality` (`causal-world` / `belief-branch`) Closure!
;;;
;;; Composes cleanly atop:
;;;   - `reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock.ss` (Pure Domain Kernel)
;;;   - `runtime/inference-context/.../org-elements-sexpr-search.ss` (Hierarchical CST & MVCC)
;;;   - `runtime/residency/epistemic-chat-org-metadata-hydration.ss` (`Plane 0` Org SSOT)
;;;   - `runtime/residency/epistemic-chat-org-gql-mcone.ss` (`EMUU-KV` + `Super32` + `M-Cone`)
;;;
;;; Enforces on live Apple M2 Pro Metal 3 silicon (`Theorems LM-1a..4`, `[RED-NEG-LM-1..4]`):
;;;   1. Surgical Cross-Subtree Lateral Bridge over Folded Hierarchies (`L1` siblings stay
;;;      folded, `L2`/`L3` lateral witnesses lifted & pinned in physical `Super32` `anchor_mask`).
;;;   2. Tri-Modal Epistemic MVCC:
;;;      - `RETRACTED_SUPERSEDED` / out-of-window / cross-tenant nodes excised BEFORE
;;;        tokenization & `EMUU-KV` mounting + unified Tree+Lateral `O(blast_radius)` `DRed`,
;;;      - `EPHEMERAL_WHATIF` (`active-branch > 0`) keeps `COMMITTED` prefix chain first for
;;;        **zero-copy `EMUU-KV` base slab inheritance**, while fencing `Plane 0` hologram
;;;        distillation and `.org` write-back fail-closed (`0` committed store pollution!).
;;;   3. `K = 1` `SCC = 0` Multi-Wave `M-Cone` Execution + Monotone Adaptive S-Expr Feedback
;;;      Refinement + `reasoning/temporal-causality` `causal-world` / `belief-branch` sync!
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        (only-in :std/list/list filter find)
        (only-in :std/sync/atomic atomic-box-ref memory-order)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-direct-arena-dred-inval)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
                 causal-world?)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-bridge
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
                 OrgGqlJumpMaterializer.)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compressor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-metadata-ssot
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "holographic-corouting-bridge.ss"
        "epistemic-chat-org-gql-mcone.ss"
        "epistemic-chat-org-metadata-hydration.ss")

(export
  EpistemicChatMvccMconeInterlockSession.
  (struct-out mvcc-mcone-interlock-turn-report)
  epistemic-chat-mvcc-mcone-dred-sync!
  epistemic-chat-mvcc-mcone-execute-turn!)

;; End-to-end Law 9 turn telemetry & verification receipt.
(defstruct mvcc-mcone-interlock-turn-report
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (interlock-receipt          : ics-org-sexpr-interlock-receipt)
   (mcone-report-opt           : :t)       ;; `#f` or `org-gql-mcone-turn-report`
   (hydration-receipt-opt      : :t)       ;; `#f` or `ics-org-hydration-receipt`
   (dred-blast-ids             : :list)
   (dred-holos-invalidated     : :fixnum)
   (active-branch              : :fixnum)
   (whatif-isolated?           : :boolean) ;; `#t` iff `active-branch > 0` fenced from committed/Plane0
   (committed-writeback-done?  : :boolean)
   (refinement-rounds          : :fixnum)
   (final-sexpr                : :t)
   (persisted-section-ids      : :list)
   (updated-org-text-opt       : :t))
  transparent: #t
  final: #t)

;; Unified Tree + Lateral `O(blast_radius)` `DRed` synchronization across BOTH
;; `epistemic-chat-ics-emmu-kv` slabs and `HolographicCoRoutingBridge.` `Plane 0` holograms:
;;   - Detects mutated sections (changed `raw-content-digest`) AND newly excised
;;     (`RETRACTED_SUPERSEDED`) sections still bound in `ekv`.
;;   - Propagates exact transitive `O(blast_radius)` invalidation across tree descendants
;;     AND lateral causal/Babel dependents (`Theorem LM-2c`).
;;   - Never mutates `COMMITTED` `ekv`/`Plane 0` state during an `EPHEMERAL_WHATIF` turn!
(def (epistemic-chat-mvcc-mcone-dred-sync!
       (ekv : epistemic-chat-ics-emmu-kv)
       (irec : ics-org-sexpr-interlock-receipt)
       (tenant : ics-tenant-scope)
       holo-bridge-opt: (holo-br-opt #f)
       active-branch: (active-branch : :fixnum := 0))
  (if (fx> active-branch 0)
    ;; `EPHEMERAL_WHATIF` branch NEVER invalidates `COMMITTED` slabs or `Plane 0` (`Theorem LM-2b`)!
    (values '() 0)
    (let* ((dtag    (ics-tenant-domain-tag-u32 tenant))
           (specs   (ics-org-sexpr-interlock-receipt-projected-specs irec))
           (excised (ics-org-sexpr-interlock-receipt-excised-ids irec))
           (nht     (epistemic-org-graph-nodes-by-id
                      (ics-org-sexpr-extracted-doc-epistemic-graph
                        (ics-org-sexpr-interlock-receipt-extracted-doc irec))))
           (raw-ht  (let ((ht (make-hash-table)))
                      (for-each
                        (lambda (sp)
                          (hash-put! ht (ics-org-element-section-spec-id sp)
                                     (ics-org-element-section-spec-raw-content-digest sp)))
                        specs)
                      ht))
           ;; Only genuinely retracted/superseded or temporally-invalid committed nodes
           ;; trigger committed `DRed` — NEVER hidden `ephemeral-whatif` delta nodes!
           (exc-ht  (let ((ht (make-hash-table)))
                      (for-each
                        (lambda (id)
                          (let ((nd (hash-ref nht id #f)))
                            (when (or (not nd)
                                      (not (eq? (epistemic-org-node-epistemic-mode nd)
                                                +EPISTEMIC-MODE-EPHEMERAL-WHATIF+)))
                              (hash-put! ht id #t))))
                        excised)
                      ht))
           (st      (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
           (bs      (vector-ref st 0))
           (dv      (emmu-direct-arena-dred-inval (epistemic-chat-ics-emmu-kv-arena ekv)))
           (mut-ids '()))
      ;; Detect edited or retracted/excised sections currently bound in `ekv`
      (for-each
        (lambda (b)
          (using (bn b :- ics-emmu-kv-slot-binding)
            (when (and (fx= bn.domain-tag dtag)
                       (= (u64vector-ref dv bn.slot-id) 0))
              (cond
                ((hash-key? exc-ht bn.section-id)
                 (unless (member bn.section-id mut-ids)
                   (set! mut-ids (cons bn.section-id mut-ids))))
                (else
                 (let ((cur-raw (hash-ref raw-ht bn.section-id #f)))
                   (when (and cur-raw
                              (string? bn.raw-content-digest)
                              (fx> (string-length bn.raw-content-digest) 0)
                              (not (string=? cur-raw bn.raw-content-digest)))
                     (unless (member bn.section-id mut-ids)
                       (set! mut-ids (cons bn.section-id mut-ids))))))))))
        bs)
      (if (null? mut-ids)
        (values '() 0)
        (let* ((blast     (ics-org-sexpr-unified-dred-blast-radius
                            (ics-org-sexpr-interlock-receipt-extracted-doc irec)
                            mut-ids))
               (blast-ht  (let ((ht (make-hash-table)))
                            (for-each (lambda (id) (hash-put! ht id #t)) blast)
                            ht))
               (inv-slots '()))
          (for-each
            (lambda (b)
              (using (bn b :- ics-emmu-kv-slot-binding)
                (when (and (fx= bn.domain-tag dtag)
                           (= (u64vector-ref dv bn.slot-id) 0)
                           (hash-key? blast-ht bn.section-id))
                  (unless (member bn.slot-id inv-slots)
                    (set! inv-slots (cons bn.slot-id inv-slots))))))
            bs)
          (let ((h-inv
                 (if (holographic-corouting-bridge? holo-br-opt)
                   (holographic-bridge-dred-invalidate!
                     (:- holo-br-opt holographic-corouting-bridge)
                     tenant blast emmu-slot-ids: inv-slots)
                   (begin
                     (for-each (lambda (sid) (epistemic-chat-emmu-kv-dred-invalidate! ekv sid 1))
                               inv-slots)
                     0))))
            (values blast h-inv)))))))

;; Order projected specs so ALL `COMMITTED` sections precede `EPHEMERAL_WHATIF`
;; delta sections (guaranteeing zero-copy `mode-0-prefix-chain` `EMUU-KV` base
;; slab inheritance on `EPHEMERAL_WHATIF` branches — `Theorem LM-2b`!).
;; Also keeps Stratum-0 Anchor first (`stratum == 0`).
(def (%order-specs-for-zero-copy-prefix
       (specs : :list)
       (whatif-ids : :list)) => :list
  (let ((wif-ht (let ((ht (make-hash-table)))
                  (for-each (lambda (id) (hash-put! ht id #t)) whatif-ids)
                  ht))
        (anchors '())
        (committed '())
        (deltas '()))
    (for-each
      (lambda (sp)
        (let ((id (ics-org-element-section-spec-id sp))
              (st (ics-org-element-section-spec-emmu-stratum sp)))
          (cond
            ((fx= st 0) (set! anchors (cons sp anchors)))
            ((hash-key? wif-ht id) (set! deltas (cons sp deltas)))
            (else (set! committed (cons sp committed))))))
      specs)
    (append (reverse anchors) (reverse committed) (reverse deltas))))

;; Execute ONE unified closed-loop Law 9 turn:
;;   1. Single-pass hierarchical Org CST extraction (`level = 1, 2, 3, ...`) + `Org-Babel` DAG,
;;   2. Adaptive `Org-Elements` S-Expression Searcher + Tri-Modal Epistemic MVCC filter
;;      + Surgical Folded-Tree × Lateral-Bridge projection (with optional monotone
;;      adaptive refinement when `causal-world` detects unresolved contradictions/premises!),
;;   3. Unified Tree + Lateral `O(blast_radius)` `DRed` sync (committed turns only),
;;   4. Optional Turn-0/1 cold-start `Plane 0` Org metadata hydration (committed turns only),
;;   5. Live GPU `EMUU-KV` (zero-copy `COMMITTED` base inheritance for `EPHEMERAL_WHATIF`!)
;;      + `CertifiedSuper32` (pinning ALL `L2`/`L3` lateral witnesses!) + `K = 1` `M-Cone`,
;;   6. Strict `Theorem LM-2b` Write-Back Firewall: ONLY `COMMITTED` turns (`active-branch = 0`)
;;      may distill into `Plane 0` or persist `:EMUU_META_*:` back into `.org`!
(def (epistemic-chat-mvcc-mcone-execute-turn!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       (query-text : :string)
       (focal-sexpr : :t)
       query-vt:            (query-vt : :fixnum := 10)
       query-kt:            (query-kt : :fixnum := 10)
       active-branch:       (active-branch : :fixnum := 0)
       lateral-rels:        (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops:            (max-hops : :fixnum := 2)
       tenant:              (tenant (make-default-ics-tenant-scope))
       source-id:           (source-id : :string := "session/law9-interlock.org")
       target-section-ids:  (target-ids-opt #f)
       max-gen-per-hole:    (max-gen-per-hole : :fixnum := 48)
       max-lanes:           (max-lanes : :fixnum := 0)
       holo-bridge-opt:     (holo-br-opt #f)
       caller-cert:         (caller-cert ArgmaxInvariantCert.)
       causal-world-opt:    (causal-world-opt #f)
       retract-excised?:    (retract-excised? #t)
       adaptive-refine?:    (adaptive-refine? #t)
       max-refine-rounds:   (max-refine-rounds : :fixnum := 2)
       hydrate-from-org?:   (hydrate? #t)
       persist-meta-to-org?: (persist? #f)
       searcher:            (searcher OrgElementsSexprSearcher.)
       compressor:          (compressor OrgBabelGqlCompressor.)
       compiler:            (compiler OrgGqlMconeCompiler.)
       codec:               (codec OrgMetadataSsot.)) => mvcc-mcone-interlock-turn-report
  (let* ((scn       (org-scan-projection-document org-text))
         (extracted (ics-extract-org-epistemic-graph-from-scanned scn source-id))
         (tid       (ics-tenant-scope-domain-id tenant))
         (ctx       (make-epistemic-mvcc-query-ctx query-vt query-kt active-branch tid max-hops))
         (whatif?   (fx> active-branch 0))
         (wb-allow? (epistemic-mvcc-committed-writeback-admitted?
                      (if whatif? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ +EPISTEMIC-MODE-COMMITTED+)
                      active-branch)))
    ;; Iterative monotone adaptive S-expression refinement (`Theorem LM-3b`):
    ;; expands surgical lateral witnesses when `causal-world` discovers new
    ;; contradiction/supersession/open-assumption seeds without unfolding foreign siblings!
    (let refine-lp ((cur-expr focal-sexpr) (round 0))
      (let* ((irec   (ics-project-org-sexpr-mvcc-interlock
                       extracted ctx cur-expr
                       lateral-rels: lateral-rels
                       max-hops: max-hops
                       causal-world-opt: (and (not whatif?) causal-world-opt)
                       retract-excised?: (and (not whatif?) retract-excised?)
                       searcher: searcher
                       compressor: compressor))
             (cw-rec (ics-org-sexpr-interlock-receipt-causal-receipt-opt irec))
             (nxt-ex (and adaptive-refine?
                          (fx< round max-refine-rounds)
                          (epistemic-causal-projection-receipt? cw-rec)
                          (epistemic-causal-projection-receipt-next-refined-sexpr cw-rec))))
        (if (and nxt-ex
                 (ics-org-sexpr-interlock-receipt-admitted? irec)
                 (let ((irec2 (ics-project-org-sexpr-mvcc-interlock
                                extracted ctx nxt-ex
                                lateral-rels: lateral-rels
                                max-hops: max-hops
                                searcher: searcher
                                compressor: compressor)))
                   (fx> (length (ics-org-sexpr-interlock-receipt-super32-anchor-ids irec2))
                        (length (ics-org-sexpr-interlock-receipt-super32-anchor-ids irec)))))
          (refine-lp nxt-ex (fx+ round 1))
          ;; Fixed point reached (or cycle rejected fail-closed!)
          (if (not (ics-org-sexpr-interlock-receipt-admitted? irec))
            (make-mvcc-mcone-interlock-turn-report
              #f (ics-org-sexpr-interlock-receipt-reason irec)
              irec #f #f '() 0 active-branch whatif? #f round cur-expr '() #f)
            (let* ((ord-specs (%order-specs-for-zero-copy-prefix
                                (ics-org-sexpr-interlock-receipt-projected-specs irec)
                                (ics-org-sexpr-interlock-receipt-whatif-delta-ids irec)))
                   (slices    (map ics-org-element-spec->section-slice ord-specs))
                   (s32-ids   (ics-org-sexpr-interlock-receipt-super32-anchor-ids irec))
                   (cut       ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-text))
                   (egraph    ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                               'kontinuum/law9-interlock (list cut) #t))
                   ;; Pick explicit targets OR focal+lateral non-anchor witnesses
                   (eff-tgts  (cond
                                ((and (list? target-ids-opt) (pair? target-ids-opt))
                                 target-ids-opt)
                                (else
                                 (let ((w-flat (apply append
                                                      (ics-org-sexpr-interlock-receipt-mcone-antichain-waves irec))))
                                   (if (pair? w-flat) w-flat #f)))))
                   ;; Strictly fence `Plane 0` hologram hydration & distillation on `EPHEMERAL_WHATIF`!
                   (eff-hbr   (if wb-allow? holo-br-opt #f))
                   (hrec      (and hydrate? wb-allow? (holographic-corouting-bridge? holo-br-opt)
                                   (epistemic-chat-org-hydrate-meta-to-bridge!
                                     (:- holo-br-opt holographic-corouting-bridge)
                                     org-text
                                     tenant: tenant
                                     source-id: source-id
                                     caller-cert: caller-cert
                                     scanned-opt: scn
                                     codec: codec))))
              ;; 1. Unified Tree + Lateral `O(blast_radius)` `DRed` sync (committed turns only)
              (let-values (((blast h-inv)
                            (epistemic-chat-mvcc-mcone-dred-sync!
                              ekv irec tenant
                              holo-bridge-opt: eff-hbr
                              active-branch: active-branch)))
                ;; 2. Live GPU `EMUU-KV` + `CertifiedSuper32` + `Plane 0` + `K = 1` `M-Cone`!
                (let ((mrep (epistemic-chat-org-gql-execute-mcone-turn!
                              ekv org-text query-text
                              tenant: tenant
                              source-id: source-id
                              target-section-ids: eff-tgts
                              max-gen-per-hole: max-gen-per-hole
                              max-lanes: max-lanes
                              holo-bridge-opt: eff-hbr
                              caller-cert: caller-cert
                              compiler: compiler
                              precomputed-sections-opt: slices
                              precomputed-egraph-opt: egraph
                              precomputed-gql-anchors-opt: s32-ids)))
                  ;; 3. Strict Write-Back Firewall (`Theorem LM-2b`): ONLY `COMMITTED` turns
                  ;;    may persist `:EMUU_META_*:` back into `.org`!
                  (if (and persist? wb-allow?
                           (org-gql-mcone-turn-report-admitted? mrep)
                           (holographic-corouting-bridge? holo-br-opt))
                    (let-values (((ok-p _why-p upd-org pids _zt _zd)
                                  (epistemic-chat-org-persist-turn-meta!
                                    (:- holo-br-opt holographic-corouting-bridge)
                                    org-text
                                    (ics-org-sexpr-extracted-doc-babel-graph extracted)
                                    ord-specs
                                    tenant: tenant
                                    source-id: source-id
                                    caller-cert: caller-cert
                                    codec: codec)))
                      (make-mvcc-mcone-interlock-turn-report
                        (org-gql-mcone-turn-report-admitted? mrep)
                        (org-gql-mcone-turn-report-reason mrep)
                        irec mrep hrec blast h-inv active-branch whatif?
                        ok-p round cur-expr pids (and ok-p upd-org)))
                    (make-mvcc-mcone-interlock-turn-report
                      (org-gql-mcone-turn-report-admitted? mrep)
                      (org-gql-mcone-turn-report-reason mrep)
                      irec mrep hrec blast h-inv active-branch whatif?
                      #f round cur-expr '() #f)))))))))))

(.def (EpistemicChatMvccMconeInterlockSession. @ [EpistemicChatOrgMetadataSsotSession. EpistemicMvccOrgInterlock.])
  feature-name:        'epistemic-chat-law9-mvcc-mcone-interlock-session
  implementation-name: 'nine-law-org-sexpr-iso-gql-trimodal-mvcc-mcone-session
  zero-ulp-exact?:     #t
  zero-llm-calls?:     #t
  zero-eval?:          #t
  prompt-injected?:    #f
  dred-sync!:          epistemic-chat-mvcc-mcone-dred-sync!
  execute-interlock!:  epistemic-chat-mvcc-mcone-execute-turn!)
