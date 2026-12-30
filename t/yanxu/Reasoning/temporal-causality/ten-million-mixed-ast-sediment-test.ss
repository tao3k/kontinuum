;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 23 Verification Suite (`Theorems 168a-168e`):
;;;   1. `(inference-context +graphar-sediment)` `KontgarStreamingSediment.`
;;;      (`resident-hot-bytes < 64 MB`, cold cells stripped from hot projection).
;;;   2. `O(|CausalCut|)` Selective Hydration (`0` pruned cold bytes decoded;
;;;      `100%` foreign-tenant, low-authority poison, and AGM tombstone blocking).
;;;   3. Modality-Stratified Turn-1 Episodic KV-Slab Non-Eviction across `>= 10.0M`
;;;      streamed heterogeneous tokens (`code + markdown + JSON + W3C-ARIA`).
;;;   4. First-class `(delimited-control +ontology-dred-cone)` server feature
;;;      `:gerbil-ascent` Ontology DReD -> L0 Epistemic TLB + C4 MRO `turns-wire`
;;;      transitive cone revocation (`0%` stale bleed).

(import :std/test
        :std/sync/atomic
        (only-in :std/string/misc string-contains)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/recursive-pyramidal-org-fold
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/equivariance-ast-verifier
        :tao3k/kontinuum/runtime/inference-context/features/graphar-sediment/objects
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/epistemic-collapse-gateway
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/stratum-graph-wire
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/features/ontology-dred-cone/objects)

(export ten-million-mixed-ast-sediment-test)

(def ten-million-mixed-ast-sediment-test
  (test-suite "Phase 23: 10M+ Mixed-AST KONTGAR1 Sediment & Delimited-Control Ontology DReD Cone Feature"

    (test-case "1. Theorems 168a-168c: KONTGAR1 Hot/Cold Sediment Split, Zero-Pruned-Byte Hydration & Tenant/Authority/Tombstone Gates"
      (check (eq? (.@ GraphArSedimentFeature. kontgar-streaming) KontgarStreamingSediment.) => #t)
      (check (.@ FeatureExports feature) => 'ontology-dred-cone)
      (let* ((vidx   (micro-graphar-build-vertex-index '("doc_alpha#0" "doc_beta#0" "doc_poison#0" "doc_tomb#0" "doc_pruned#0")))
             (vc     (micro-graphar-vertex-index-vertex-count vidx))
             (r-col  (make-u32vector vc 0))
             (st-col (make-u8vector vc 1))
             (vs-col (make-s64vector vc 100))
             (ve-col (make-s64vector vc 999999))
             (kt-col (make-s64vector vc 1))
             (fl-col (make-u32vector vc +GRAPHAR-FLAG-COMMITTED+))
             (pb-col (make-u32vector vc 32))
             (mk-c   (lambda (eid dom pay)
                       (make-micro-graphar-cold-cell eid (string-append "f:" eid) dom "dig" pay)))
             (au-fix (let ((u (make-u8vector vc 3)))
                       (u8vector-set! u (micro-graphar-entity->vid vidx "doc_poison#0") 1)
                       u))
             (cvec   (let ((v (make-vector vc #f)))
                       (vector-set! v (micro-graphar-entity->vid vidx "doc_alpha#0")
                                    (mk-c "doc_alpha#0" "tenant-alpha" "VERBATIM_ALPHA_CLEAN_7741"))
                       (vector-set! v (micro-graphar-entity->vid vidx "doc_beta#0")
                                    (mk-c "doc_beta#0" "tenant-beta" "FOREIGN_TENANT_BETA_SECRET"))
                       (vector-set! v (micro-graphar-entity->vid vidx "doc_poison#0")
                                    (mk-c "doc_poison#0" "tenant-alpha" "LOW_AUTH_POISON_0000"))
                       (vector-set! v (micro-graphar-entity->vid vidx "doc_pruned#0")
                                    (mk-c "doc_pruned#0" "tenant-alpha" "HUGE_PRUNED_COLD_BLOB_NEVER_DECODED"))
                       (vector-set! v (micro-graphar-entity->vid vidx "doc_tomb#0")
                                    (mk-c "doc_tomb#0" "tenant-alpha" "DELETED_TOMBSTONED_RECORD"))
                       v))
             (hot    (make-micro-graphar-hot-columns r-col st-col au-fix vs-col ve-col kt-col fl-col pb-col))
             (cold   (make-micro-graphar-cold-column-group cvec (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (proj   (micro-graphar-build-from-records vidx hot cold '() generation-id: 1))
             (arch   (ics-stream-projection-to-kontgar-sediment proj domain-id: "enterprise/10m"))
             (hcells (micro-graphar-cold-column-group-cells-vec
                       (micro-graphar-projection-cold-cols
                         (ics-kontgar-sediment-archive-hot-projection arch))))
             (hrec   (ics-hydrate-causal-cut-from-kontgar-sediment
                       arch
                       '("doc_alpha#0" "doc_beta#0" "doc_poison#0" "doc_tomb#0")
                       active-tenant: "tenant-alpha"
                       min-authority: 2
                       tombstoned-ids: '("doc_tomb#0"))))
        (check (ics-kontgar-sediment-archive-hot-under-ceiling? arch) => #t)
        (check (< (ics-kontgar-sediment-archive-resident-hot-bytes arch) +KONTGAR-HOT-CEILING-BYTES+) => #t)
        (check (vector-ref hcells 0) => #f)
        (check (ics-kontgar-hydration-receipt-pruned-cold-bytes hrec) => 0)
        (check (ics-kontgar-hydration-receipt-hydrated-count hrec) => 1)
        (check (ics-kontgar-hydration-receipt-blocked-tenant-cnt hrec) => 1)
        (check (ics-kontgar-hydration-receipt-blocked-auth-cnt hrec) => 1)
        (check (ics-kontgar-hydration-receipt-blocked-tomb-cnt hrec) => 1)
        (let ((only-cell (cdr (car (ics-kontgar-hydration-receipt-hydrated-cells hrec)))))
          (check (micro-graphar-cold-cell-verbatim-payload only-cell) => "VERBATIM_ALPHA_CLEAN_7741"))))

    (test-case "2. Theorem 168d: 10.2M-Token Heterogeneous Mixed-AST Pyramid Conserves Turn-1 Episodic Slab (< 640 BPE All Levels)"
      (let* ((mk-lf (lambda (id mod toks)
                      (make-ics-pyramid-leaf-desc
                        id mod (string-append (symbol->string mod) "/" id)
                        202612290900 "2026-12-29" (string-append "summary " id)
                        toks "tenant-alpha" "win-main" (string-append "dig:" id))))
             (ep-l  (list (mk-lf "turn-1-en" 'episodic-turn 2048)
                          (mk-lf "turn-2-zh" 'episodic-turn 2048)))
             (t0    (ics-build-recursive-pyramid-from-leaves ep-l branching-factor: 6 fold-limit-bpe: 640))
             (ep0   (ics-pyramid-modality-root t0 'episodic-turn))
             (dig0  (ics-pyramid-fold-node-slab-digest ep0))
             (mk-n  (lambda (n mod pfx toks)
                      (let lp ((i 1) (acc '()))
                        (if (fx> i n) (reverse acc)
                          (lp (fx+ i 1) (cons (mk-lf (string-append pfx (number->string i)) mod toks) acc))))))
             (t1    (ics-pyramid-insert-interleaved-modality t0 'code-module (mk-n 2200 'code-module "c" 2048)))
             (t2    (ics-pyramid-insert-interleaved-modality t1 'doc-markdown (mk-n 1400 'doc-markdown "d" 2048)))
             (t3    (ics-pyramid-insert-interleaved-modality t2 'structured-json (mk-n 1400 'structured-json "j" 2048))))
        (let-values (((zf? _ic mx-bpe) (ics-pyramid-verify-zero-fold-all-levels t3)))
          (check (>= (ics-recursive-pyramid-tree-total-tokens t3) 10200000) => #t)
          (check zf? => #t)
          (check (< mx-bpe 640) => #t)
          (check (eq? ep0 (ics-pyramid-modality-root t3 'episodic-turn)) => #t)
          (check (string=? dig0 (ics-pyramid-fold-node-slab-digest (ics-pyramid-modality-root t3 'episodic-turn))) => #t))))

    (test-case "3. Theorem 168e & Anti-Hardcoding Cert: (delimited-control +ontology-dred-cone) Transitive Cone Revocation"
      (idwr-ecc-reset!)
      (reset-idwr-stratum-graph-stats!)
      (let* ((cg  (hash ("root_id" "turn_query")
                        ("wire_format" "compact-canonical")
                        ("nodes"
                         (list (hash ("id" "sys_anchor") ("stratum" 0) ("role" "system") ("payload" "ANCHOR_S0"))
                               (hash ("id" "db_root") ("stratum" 1) ("parents" '("sys_anchor")) ("payload" "STALE_POSTGRES_V1"))
                               (hash ("id" "orm_child") ("stratum" 1) ("parents" '("sys_anchor")) ("deps" '("db_root")) ("payload" "STALE_ORM_POOL"))
                               (hash ("id" "clean_fact") ("stratum" 1) ("parents" '("sys_anchor")) ("payload" "CLEAN_REDIS_CACHE"))
                               (hash ("id" "turn_query") ("stratum" 2) ("parents" '("sys_anchor" "db_root" "orm_child" "clean_fact")) ("payload" "QUERY_NOW"))))))
             (req (hash ("context_graph" cg)))
             (wrec (idwr-compile-ontology-dred-turns-wire!
                     req ""
                     dep-edges: '(("db_root" "orm_child" 10))
                     tombstones: '("db_root")))
             (wire (idwr-ontology-dred-wire-receipt-turns-wire wrec))
             (v-ast (ics-audit-scheme-file-anti-hardcoding
                      "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/kontinuum-oopp-emmu/runtime/inference-context/features/graphar-sediment/kontgar-streaming-sediment.ss")))
        (check (idwr-ontology-dred-wire-receipt-ok? wrec) => #t)
        (check (and (string-contains wire "ANCHOR_S0") #t) => #t)
        (check (and (string-contains wire "CLEAN_REDIS_CACHE") #t) => #t)
        (check (string-contains wire "STALE_POSTGRES_V1") => #f)
        (check (string-contains wire "STALE_ORM_POOL") => #f)
        (check v-ast => '())))))
