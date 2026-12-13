;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Proof-Carrying Merkle DAG Auditor & Exact Dirty-Cone Invalidation for Delta-Strata
;;; (`server/delta-strata/proof-audit.ss`, ADR-0099 x ADR-0105 x REQ-IDWR-52..54).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO edits to `server/delimited-control/`.
;;; Reuses Gerbil Scheme's native `:std/algorithm/{graph,scc,witness}` (`CompactGraph` CSR,
;;; iterative Tarjan `compact-graph-scc`, `scc-merkle-digests`, persistent `WitnessTree`,
;;; and exact `compact-graph-dirty-cone`) to deliver:
;;;   1. `audit-policy-layer-radix-receipt`: fail-closed `422` rejection whenever
;;;      `reuse-by-partition?: #t` reused approximate layer hashes (`hashes_layer_exact = #f`),
;;;      sealing exact per-layer hashes into a persistent `WitnessTree`.
;;;   2. `audit-policy-timeline-merkle-dag`: verifies all per-turn FNV-64 chains plus
;;;      `branch_edges`, `fork_edges`, `merge_nodes`, and `prune_edges`; proves acyclicity
;;;      via Tarjan SCC; computes `O(V+E)` transitive Merkle digests & `WitnessTree` root.
;;;   3. `diff-policy-timeline-witnesses`: `O(k log N)` exact changed-leaf witness diff.
;;;   4. `compute-sublayer-kv-dirty-range`: exact clean/dirty KV layer split across a 1-ULP
;;;      `.swap-package!` (honoring Phase 68 `sublayer_kv_split = #t` post-KV vs pre-KV seals).
;;;   5. `compute-policy-swap-dirty-cone`: tenant-isolated exact transitive dirty cone via
;;;      `compact-graph-dirty-cone` across sequential turns, forks, and diamond merges.

(import :std/algorithm/graph
        :std/algorithm/scc
        :std/algorithm/witness
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/delta-strata-fingerprint
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/cone)

(export fnv64-witness-mix
        audit-policy-layer-radix-receipt
        audit-policy-timeline-merkle-dag
        diff-policy-timeline-witnesses
        compute-sublayer-kv-dirty-range
        compute-policy-swap-dirty-cone
        dispatch-policy-proof-audit-route)

(def (fnv64-witness-mix a b) => :string
  (let ((sa (cond ((string? a) a) ((integer? a) (number->string a)) (else "_")))
        (sb (cond ((string? b) b) ((integer? b) (number->string b)) (else "_"))))
    (fnv64-hex (fnv64-string (string-append sa "|" sb)))))

(def %fnv64-mix-str fnv64-witness-mix)

(def (%combine-scc-fnv64 member-pairs child-digests) => :string
  (let ((acc "scc-v1"))
    (for-each
      (lambda (mp)
        (set! acc (%fnv64-mix-str acc (car mp)))
        (set! acc (%fnv64-mix-str acc (cdr mp))))
      member-pairs)
    (for-each
      (lambda (cd)
        (set! acc (%fnv64-mix-str acc cd)))
      child-digests)
    acc))

(def (%node-key (sid : :string) (tidx : :integer)) => :string
  (string-append sid ":" (number->string tidx)))

(def (%node-key-session (k : :string))
  (let lp ((i (fx- (string-length k) 1)))
    (cond ((fx< i 0) k)
          ((char=? (string-ref k i) #\:) (substring k 0 i))
          (else (lp (fx- i 1))))))

(def (%u64vec-digest (v : :u64vector))
  (let ((n (u64vector-length v)))
    (let lp ((i 0) (acc "u64"))
      (if (fx>= i n)
        (fnv64-hex (fnv64-string acc))
        (lp (fx+ i 1)
            (fnv64-hex (fnv64-string (string-append acc "|" (number->string (u64vector-ref v i))))))))))

(def (%u32vec-digest (v : :u32vector))
  (let ((n (u32vector-length v)))
    (let lp ((i 0) (acc "u32"))
      (if (fx>= i n)
        (fnv64-hex (fnv64-string acc))
        (lp (fx+ i 1)
            (fnv64-hex (fnv64-string (string-append acc "|" (number->string (u32vector-ref v i))))))))))

(def (%dedup-sorted-strings (xs : :list))
  (let ((seen (make-hash-table))
        (out  '()))
    (for-each
      (lambda (s)
        (unless (hash-key? seen s)
          (hash-put! seen s #t)
          (set! out (cons s out))))
      xs)
    (tl-sort-strings out)))

;; Fail-closed proof witness auditor for `seal-and-dedup-layer-causal-radix!` receipts.
;; Rejects with `422 'non-exact-partition-reused-hashes` whenever `hashes_layer_exact` is
;; `#f` (or any per-layer receipt was cohort-partition reused), preventing approximate
;; hashes from entering the cryptographic proof ledger.
(def (audit-policy-layer-radix-receipt receipt)
  (if (not (hash-table? receipt))
    (values #f 400 (hash ("error" "invalid-radix-receipt")))
    (let ((nl    (hash-get receipt "n_layers"))
          (lrecs (hash-get receipt "layer_receipts"))
          (exact (hash-get receipt "hashes_layer_exact"))
          (reus  (or (hash-get receipt "cache_reused_layers") 0)))
      (cond
       ((not (and (fixnum? nl) (fx>= nl 1) (vector? lrecs) (fx= (vector-length lrecs) nl)))
        (values #f 400 (hash ("error" "malformed-layer-receipts"))))
       ((not (eq? exact #t))
        (values #f 422 (hash ("error"               "non-exact-partition-reused-hashes")
                             ("hashes_layer_exact"  #f)
                             ("cache_reused_layers" reus)
                             ("n_layers"            nl))))
       (else
        (let ((leaves (make-vector nl "")))
          (let lp ((l 0))
            (if (fx>= l nl)
              (let* ((wt   (make-witness-tree leaves combine: %fnv64-mix-str))
                     (root (or (witness-tree-root-digest wt) "")))
                (values #t 200
                        (hash ("n_layers"            nl)
                              ("hashes_layer_exact"  #t)
                              ("cache_reused_layers" 0)
                              ("witness_size"        (witness-tree-size wt))
                              ("witness_root_digest" root)
                              ("layer_digests"       leaves)
                              ("witness_tree"        wt))))
              (let ((lr (vector-ref lrecs l)))
                (cond
                 ((not (hash-table? lr))
                  (values #f 400 (hash ("error" "malformed-layer-entry") ("layer" l))))
                 ((or (eq? (hash-get lr "hashes_layer_exact") #f)
                      (eq? (hash-get lr "partition_reused") #t))
                  (values #f 422 (hash ("error"              "non-exact-partition-reused-hashes")
                                       ("hashes_layer_exact" #f)
                                       ("layer"              l))))
                 (else
                  (let* ((hs   (hash-get lr "hashes"))
                         (pmap (hash-get lr "phys_slot_map"))
                         (ded  (or (hash-get lr "dedup_blocks") 0))
                         (sav  (or (hash-get lr "saved_blocks") 0)))
                    (if (not (and (u64vector? hs) (u32vector? pmap)))
                      (values #f 400 (hash ("error" "missing-layer-hash-vectors") ("layer" l)))
                      (let ((dig (fnv64-hex
                                   (fnv64-string
                                     (string-append "radix-layer-v1|"
                                                    (number->string l) "|"
                                                    (number->string ded) "|"
                                                    (number->string sav) "|"
                                                    (%u64vec-digest hs) "|"
                                                    (%u32vec-digest pmap))))))
                        (vector-set! leaves l dig)
                        (lp (fx+ l 1))))))))))))))))

;; Deterministic Kahn causal topological ordering over sessions (parents before forked
;; children & materialized merge targets, tie-breaking lexicographically). Ensures all
;; `child -> parent` edges satisfy `ord(child) > ord(parent)` on acyclic timelines so
;; `:std/algorithm/graph` `compact-graph-acyclic-fast?` hits its `O(E)` fast path (`#t`).
;; Any remaining cyclic sessions are appended in sorted order for Tarjan SCC detection.
(def (%topo-sort-session-ids (raw-sids : :list) (fedges : :list) (mnodes : :list))
  (let* ((sorted   (tl-sort-strings raw-sids))
         (in-set   (make-hash-table))
         (indeg    (make-hash-table))
         (children (make-hash-table)))
    (for-each (lambda (s)
                (hash-put! in-set s #t)
                (hash-put! indeg s 0)
                (hash-put! children s '()))
              sorted)
    (def (link-parent! p c)
      (when (and (string? p) (string? c) (not (equal? p c))
                 (hash-key? in-set p) (hash-key? in-set c))
        (let ((cs (hash-get children p)))
          (unless (member c cs)
            (hash-put! children p (cons c cs))
            (hash-put! indeg c (fx+ (hash-get indeg c) 1))))))
    (for-each (lambda (fe)
                (when (hash-table? fe)
                  (link-parent! (hash-get fe "src_session") (hash-get fe "dst_session"))))
              fedges)
    (for-each (lambda (mn)
                (when (and (hash-table? mn) (hash-get mn "materialized"))
                  (let ((ts (hash-get mn "target_session")))
                    (link-parent! (hash-get mn "left_session") ts)
                    (link-parent! (hash-get mn "right_session") ts))))
              mnodes)
    (let ((emitted (make-hash-table)))
      (let lp ((ready (tl-sort-strings
                        (let rlp ((xs sorted) (acc '()))
                          (cond ((null? xs) acc)
                                ((fx= (hash-get indeg (car xs)) 0) (rlp (cdr xs) (cons (car xs) acc)))
                                (else (rlp (cdr xs) acc))))))
               (out-rev '()))
        (if (null? ready)
          (let ((rest (let flp ((xs sorted) (acc '()))
                        (cond ((null? xs) (tl-sort-strings acc))
                              ((hash-key? emitted (car xs)) (flp (cdr xs) acc))
                              (else (flp (cdr xs) (cons (car xs) acc)))))))
            (append (reverse out-rev) rest))
          (let* ((u (car ready))
                 (q (cdr ready))
                 (newly '()))
            (hash-put! emitted u #t)
            (for-each (lambda (c)
                        (let ((nd (fx- (hash-get indeg c) 1)))
                          (hash-put! indeg c nd)
                          (when (fx= nd 0) (set! newly (cons c newly)))))
                      (hash-get children u))
            (lp (if (null? newly) q (tl-sort-strings (append q newly)))
                (cons u out-rev))))))))

(def (%build-policy-timeline-graph tl dtag-filter)
  (let* ((summ    (.call tl .summary))
         (slist   (or (hash-get summ "sessions") '()))
         (bedges  (or (hash-get summ "branch_edges") '()))
         (fedges  (or (hash-get summ "fork_edges") '()))
         (mnodes  (or (hash-get summ "merge_nodes") '()))
         (pedges  (or (hash-get summ "prune_edges") '()))
         (all-sids (%topo-sort-session-ids
                     (map (lambda (s) (hash-get s "session_id")) slist)
                     fedges mnodes))
         (hist-ht  (make-hash-table))
         (sdom-ht  (make-hash-table))
         (node-ht  (make-hash-table))
         (seal-ht  (make-hash-table))
         (adj-ht   (make-hash-table))
         (keys-rev '())
         (bad-chains 0)
         (bad-branch 0)
         (bad-fork   0)
         (bad-merge  0)
         (bad-prune  0))
    ;; Load sessions & verify per-turn FNV-64 hash chains.
    (for-each
      (lambda (sid)
        (let* ((hist (or (.call tl .session-history sid) '()))
               (sdom (and (pair? hist) (hash-get (car hist) "domain_tag"))))
          (when sdom (hash-put! sdom-ht sid sdom))
          (when (or (not dtag-filter) (and (integer? sdom) (= sdom dtag-filter)))
            (hash-put! hist-ht sid hist)
            (unless (verify-chain-oldest-first hist)
              (set! bad-chains (fx+ bad-chains 1)))
            (for-each
              (lambda (e)
                (let* ((tidx  (hash-get e "turn_idx"))
                       (k     (%node-key sid tidx))
                       (cseal (hash-get e "cut_fnv64_seal")))
                  (hash-put! node-ht k e)
                  (when (string? cseal)
                    (hash-put! seal-ht (string-append sid "|" cseal) k))
                  (set! keys-rev (cons k keys-rev))))
              hist))))
      all-sids)
    ;; Sequential turn parent edges (`sid:t -> sid:(t-1)`).
    (for-each
      (lambda (sid)
        (let ((hist (or (hash-get hist-ht sid) '())))
          (let lp ((xs hist) (prev-k #f))
            (when (pair? xs)
              (let ((k (%node-key sid (hash-get (car xs) "turn_idx"))))
                (hash-put! adj-ht k (if prev-k (list prev-k) '()))
                (lp (cdr xs) k))))))
      (tl-sort-strings (hash-keys hist-ht)))
    ;; Helper to add a unique dependency edge `child -> parent`.
    (def (add-dep! child-k parent-k)
      (when (and child-k parent-k
                 (not (equal? child-k parent-k))
                 (hash-key? node-ht child-k)
                 (hash-key? node-ht parent-k))
        (let ((cur (or (hash-get adj-ht child-k) '())))
          (unless (member parent-k cur)
            (hash-put! adj-ht child-k (cons parent-k cur))))))
    ;; Verify branch edges.
    (for-each
      (lambda (ed)
        (let* ((sid  (and (hash-table? ed) (hash-get ed "session_id")))
               (sdom (and (string? sid) (hash-get sdom-ht sid))))
          (when (or (not dtag-filter) (and (integer? sdom) (= sdom dtag-filter)))
            (unless (verify-edge ed)
              (set! bad-branch (fx+ bad-branch 1))))))
      bedges)
    ;; Verify & link fork edges (`dst:at_turn -> src:at_turn`).
    (for-each
      (lambda (fe)
        (let ((fd (and (hash-table? fe) (hash-get fe "domain_tag"))))
          (when (or (not dtag-filter) (and (integer? fd) (= fd dtag-filter)))
            (if (not (verify-fork-edge fe))
              (set! bad-fork (fx+ bad-fork 1))
              (let ((src (hash-get fe "src_session"))
                    (dst (hash-get fe "dst_session"))
                    (at  (hash-get fe "at_turn")))
                (add-dep! (%node-key dst at) (%node-key src at)))))))
      fedges)
    ;; Verify & link materialized dual-parent merge nodes (`target:mat -> left_tip, right_tip`).
    (for-each
      (lambda (mn)
        (let ((md (and (hash-table? mn) (hash-get mn "domain_tag"))))
          (when (or (not dtag-filter) (and (integer? md) (= md dtag-filter)))
            (if (not (verify-merge-node mn))
              (set! bad-merge (fx+ bad-merge 1))
              (when (hash-get mn "materialized")
                (let* ((tsid (hash-get mn "target_session"))
                       (mt   (or (hash-get mn "materialized_turn")
                                 (+ (hash-get mn "lca_turn") 1)))
                       (tk   (%node-key tsid mt))
                       (lsid (hash-get mn "left_session"))
                       (rsid (hash-get mn "right_session"))
                       (ls   (hash-get mn "left_parent_seal"))
                       (rs   (hash-get mn "right_parent_seal"))
                       (lk   (hash-get seal-ht (string-append lsid "|" ls)))
                       (rk   (hash-get seal-ht (string-append rsid "|" rs))))
                  (add-dep! tk lk)
                  (add-dep! tk rk)))))))
      mnodes)
    ;; Verify prune audit edges (sealed failed-branch policy isolations).
    (for-each
      (lambda (pe)
        (let ((pd (and (hash-table? pe) (hash-get pe "domain_tag"))))
          (when (or (not dtag-filter) (and (integer? pd) (= pd dtag-filter)))
            (unless (verify-prune-edge pe)
              (set! bad-prune (fx+ bad-prune 1))))))
      pedges)
    (let* ((keys     (reverse keys-rev))
           (g        (make-compact-graph keys (lambda (k) (or (hash-get adj-ht k) '()))))
           (n        (compact-graph-node-count g))
           (self-vec (make-vector n ""))
           (all-ok?  (and (fx= bad-chains 0) (fx= bad-branch 0)
                          (fx= bad-fork 0) (fx= bad-merge 0) (fx= bad-prune 0))))
      (let lp ((ord 0))
        (when (fx< ord n)
          (let* ((k (compact-graph-key g ord))
                 (e (hash-get node-ht k))
                 (d (fnv64-hex
                      (fnv64-string
                        (string-append "cut-node-v1|" k "|"
                                       (number->string (hash-get e "domain_tag")) "|"
                                       (hash-get e "model_spec") "|"
                                       (hash-get e "kv_tier") "|"
                                       (hash-get e "policy_seal") "|"
                                       (hash-get e "cut_fnv64_seal"))))))
            (vector-set! self-vec ord d))
          (lp (fx+ ord 1))))
      (values g keys node-ht self-vec all-ok?
              (hash ("bad_chains"       bad-chains)
                    ("bad_branch_edges" bad-branch)
                    ("bad_fork_edges"   bad-fork)
                    ("bad_merge_nodes"  bad-merge)
                    ("bad_prune_edges"  bad-prune)
                    ("session_count"    (hash-length hist-ht))
                    ("prune_edge_count" (length pedges))
                    ("adj_ht"           adj-ht))))))

;; Full proof-carrying Merkle DAG audit of a `PolicyBoundTimelineProto.` via
;; `:std/algorithm/{graph,scc,witness}`. Fails closed with `422` if any FNV-64 chain,
;; branch/fork/merge/prune seal is tampered or if a dependency cycle exists.
(def (audit-policy-timeline-merkle-dag tl domain-tag: (dtag-filter #f))
  (let-values (((g keys _node-ht self-vec all-ok? counts)
                (%build-policy-timeline-graph tl dtag-filter)))
    (let* ((n       (compact-graph-node-count g))
           (e-cnt   (compact-graph-edge-count g))
           (part    (compact-graph-scc g))
           (acyc?   (scc-partition-acyclic? part))
           (fast?   (compact-graph-acyclic-fast? g))
           (mvec    (scc-merkle-digests part self-vec %combine-scc-fnv64))
           (leaves  (make-vector n "")))
      (let lp ((ord 0))
        (when (fx< ord n)
          (vector-set! leaves ord (scc-node-merkle-digest part mvec ord))
          (lp (fx+ ord 1))))
      (let* ((wt     (make-witness-tree leaves combine: %fnv64-mix-str))
             (root   (or (witness-tree-root-digest wt) "empty"))
             (valid? (and all-ok? acyc?))
             (rep    (hash ("domain_filter"       (or dtag-filter "all"))
                           ("session_count"       (hash-get counts "session_count"))
                           ("node_count"          n)
                           ("edge_count"          e-cnt)
                           ("scc_count"           (scc-partition-count part))
                           ("scc_acyclic"         acyc?)
                           ("acyclic_fast"        fast?)
                           ("all_seals_valid"     all-ok?)
                           ("chain_valid"         valid?)
                           ("bad_chains"          (hash-get counts "bad_chains"))
                           ("bad_branch_edges"    (hash-get counts "bad_branch_edges"))
                           ("bad_fork_edges"      (hash-get counts "bad_fork_edges"))
                           ("bad_merge_nodes"     (hash-get counts "bad_merge_nodes"))
                           ("bad_prune_edges"     (hash-get counts "bad_prune_edges"))
                           ("prune_edge_count"    (hash-get counts "prune_edge_count"))
                           ("witness_root_digest" root)
                           ("node_keys"           (list->vector keys))
                           ("node_digests"        leaves)
                           ("witness_tree"        wt)
                           ("compact_graph"       g))))
        (if valid?
          (values #t 200 rep)
          (begin
            (hash-put! rep "error" (if (not all-ok?)
                                     "tampered-timeline-or-edge-seal"
                                     "cyclic-timeline-dag"))
            (values #f 422 rep)))))))

;; `O(k log N)` exact leaf-ordinal diff between two equal-size audited `WitnessTree`s.
(def (diff-policy-timeline-witnesses audit-a audit-b)
  (let ((wta (and (hash-table? audit-a) (hash-get audit-a "witness_tree")))
        (wtb (and (hash-table? audit-b) (hash-get audit-b "witness_tree")))
        (ka  (and (hash-table? audit-a) (hash-get audit-a "node_keys"))))
    (if (not (and (WitnessTree? wta) (WitnessTree? wtb)
                  (fx= (witness-tree-size wta) (witness-tree-size wtb))))
      (values #f 400 (hash ("error" "incompatible-witness-tree-sizes")))
      (let* ((ords (witness-tree-diff wta wtb))
             (nks  (if (vector? ka)
                     (map (lambda (i) (vector-ref ka i)) ords)
                     '())))
        (values #t 200 (hash ("diff_count"    (length ords))
                             ("diff_ordinals" ords)
                             ("diff_keys"     nks)))))))

;; Exact sub-layer KV dirty-range computation across two `.layer-prefix-fingerprints`
;; hashes (from before and after a 1-ULP `.swap-package!`).
;;   - Post-KV (`o_proj`/MLP) swap at layer `L` keeps KV layers `0..L` CLEAN (`clean_kv = L+1`).
;;   - Final-layer `N-1` post-KV swap keeps ALL `N` KV layers CLEAN (`dirty_kv = 0`)!
;;   - Pre-KV (`q/k/v_proj` or unknown) swap at layer `L` invalidates `L..N-1` (`clean_kv = L`).
(def (compute-sublayer-kv-dirty-range old-fp new-fp)
  (let ((okv (and (hash-table? old-fp) (hash-get old-fp "layer_prefix_seals")))
        (nkv (and (hash-table? new-fp) (hash-get new-fp "layer_prefix_seals")))
        (oex (and (hash-table? old-fp) (hash-get old-fp "layer_exit_seals")))
        (nex (and (hash-table? new-fp) (hash-get new-fp "layer_exit_seals"))))
    (if (not (and (vector? okv) (vector? nkv)
                  (fx= (vector-length okv) (vector-length nkv))))
      (values #f 400 (hash ("error" "mismatched-layer-fingerprint-vectors")))
      (let* ((nl      (vector-length okv))
             (split?  (and (vector? oex) (vector? nex)
                           (fx= (vector-length oex) nl)
                           (fx= (vector-length nex) nl)))
             (first-kv (let lp ((l 0))
                         (cond ((fx>= l nl) -1)
                               ((not (equal? (vector-ref okv l) (vector-ref nkv l))) l)
                               (else (lp (fx+ l 1))))))
             (first-ex (if split?
                         (let lp ((l 0))
                           (cond ((fx>= l nl) -1)
                                 ((not (equal? (vector-ref oex l) (vector-ref nex l))) l)
                                 (else (lp (fx+ l 1)))))
                         first-kv))
             (clean-kv (if (fx= first-kv -1) nl first-kv))
             (dirty-kv (fx- nl clean-kv))
             (post-kv-only? (and split?
                                 (not (fx= first-ex -1))
                                 (or (fx= first-kv -1) (fx> first-kv first-ex)))))
        (values #t 200
                (hash ("n_layers"            nl)
                      ("sublayer_kv_split"   split?)
                      ("dirty_kv_from_layer" first-kv)
                      ("dirty_exit_from_layer" first-ex)
                      ("clean_kv_layers"     clean-kv)
                      ("dirty_kv_layers"     dirty-kv)
                      ("post_kv_swap_saved_layer" post-kv-only?)))))))

(def (%cut-uses-stale-bundle? cut-ht bid new-digest)
  (let ((bseals (or (hash-get cut-ht "bundle_seals") '())))
    (let lp ((xs bseals))
      (if (null? xs)
        #f
        (let* ((bs (car xs))
               (id (and (hash-table? bs) (hash-get bs "bundle_id")))
               (dg (and (hash-table? bs) (hash-get bs "content_fnv64"))))
          (if (and (equal? id bid)
                   (or (not new-digest) (not (equal? dg new-digest))))
            #t
            (lp (cdr xs))))))))

;; Exact transitive dirty-cone invalidation for a `PolicyBoundTimelineProto.` when a LoRA
;; bundle (`bundle-id:`) is hot-swapped (or `old-policy-seal:` drifts), strictly scoped to
;; `domain-tag:` when supplied so sibling tenants have ZERO false-positive invalidation.
;; Fails closed with `422` if any seal in the timeline DAG is tampered.
(def (compute-policy-swap-dirty-cone tl
                                     bundle-id: (bid-in #f)
                                     new-content-fnv64: (new-dig #f)
                                     old-policy-seal: (old-ps #f)
                                     domain-tag: (dtag #f)
                                     old-layer-fp: (old-lfp #f)
                                     new-layer-fp: (new-lfp #f))
  (let ((bid (cond ((symbol? bid-in) (symbol->string bid-in))
                   ((string? bid-in) bid-in)
                   (else #f))))
    (cond
     ((and bid-in (not bid))
      (values #f 400 (hash ("error" "invalid-bundle-id"))))
     ((and new-dig (not (string? new-dig)))
      (values #f 400 (hash ("error" "invalid-new-content-fnv64"))))
     ((and old-ps (not (string? old-ps)))
      (values #f 400 (hash ("error" "invalid-old-policy-seal"))))
     ((and (not bid) (not (string? old-ps)))
      (values #f 400 (hash ("error" "bundle-id-or-old-policy-seal-required"))))
     ((and dtag (not (and (integer? dtag) (exact? dtag) (> dtag 0) (<= dtag +rc-max-u32+))))
      (values #f 400 (hash ("error" "invalid-domain-tag"))))
     (else
      ;; Build full-timeline graph to prove cross-tenant edges never leak into `dtag`'s cone!
      (let-values (((g keys node-ht _sv all-ok? counts) (%build-policy-timeline-graph tl #f)))
        (let* ((part  (compact-graph-scc g))
               (acyc? (scc-partition-acyclic? part)))
          (if (not (and all-ok? acyc?))
            (values #f 422 (hash ("error"           (if (not all-ok?)
                                                      "tampered-timeline-or-edge-seal"
                                                      "cyclic-timeline-dag"))
                                 ("all_seals_valid" all-ok?)
                                 ("scc_acyclic"     acyc?)
                                 ("bad_chains"      (hash-get counts "bad_chains"))
                                 ("bad_prune_edges" (hash-get counts "bad_prune_edges"))))
            (let ((seeds-rev '()))
              (for-each
                (lambda (k)
                  (let* ((e  (hash-get node-ht k))
                         (ed (hash-get e "domain_tag")))
                    (when (or (not dtag) (= ed dtag))
                      (when (or (and bid (%cut-uses-stale-bundle? e bid new-dig))
                                (and (string? old-ps)
                                     (equal? (hash-get e "policy_seal") old-ps)))
                        (set! seeds-rev (cons k seeds-rev))))))
                keys)
              (let* ((seeds (tl-sort-strings seeds-rev))
                     (dirty (if (pair? seeds)
                              (tl-sort-strings (compact-graph-dirty-cone g seeds))
                              '()))
                     (dirty-ht (let ((h (make-hash-table)))
                                 (for-each (lambda (k) (hash-put! h k #t)) dirty)
                                 h))
                     (clean (let lp ((xs keys) (acc '()))
                              (cond ((null? xs) (tl-sort-strings acc))
                                    ((hash-key? dirty-ht (car xs)) (lp (cdr xs) acc))
                                    (else (lp (cdr xs) (cons (car xs) acc))))))
                     (iso?  (if (not dtag)
                              #t
                              (let lp ((xs dirty))
                                (cond ((null? xs) #t)
                                      ((not (= (hash-get (hash-get node-ht (car xs)) "domain_tag")
                                               dtag))
                                       #f)
                                      (else (lp (cdr xs)))))))
                     (dsess (%dedup-sorted-strings (map %node-key-session dirty)))
                     (dsh   (let ((h (make-hash-table)))
                              (for-each (lambda (s) (hash-put! h s #t)) dsess)
                              h))
                     (all-s (%dedup-sorted-strings (map %node-key-session keys)))
                     (csess (let lp ((xs all-s) (acc '()))
                              (cond ((null? xs) (tl-sort-strings acc))
                                    ((hash-key? dsh (car xs)) (lp (cdr xs) acc))
                                    (else (lp (cdr xs) (cons (car xs) acc))))))
                     (adj-ht (hash-get counts "adj_ht"))
                     (dep-edges
                       (let ((acc '()))
                         (for-each
                           (lambda (ck)
                             (for-each
                               (lambda (pk) (set! acc (cons (cons pk ck) acc)))
                               (or (and adj-ht (hash-get adj-ht ck)) '())))
                           keys)
                         acc))
                     (node-doms
                       (map (lambda (k) (cons k (hash-get (hash-get node-ht k) "domain_tag")))
                            keys))
                     (res   (hash ("total_nodes"      (length keys))
                                  ("seed_count"       (length seeds))
                                  ("dirty_count"      (length dirty))
                                  ("clean_count"      (length clean))
                                  ("seed_nodes"       seeds)
                                  ("dirty_cone_nodes" dirty)
                                  ("clean_nodes"      clean)
                                  ("dirty_sessions"   dsess)
                                  ("clean_sessions"   csess)
                                  ("tenant_isolated"  iso?)
                                  ("domain_tag"       (or dtag "all"))
                                  ("ascent_engine"    "gerbil-ascent-semi-naive"))))
                (when (and old-lfp new-lfp)
                  (let-values (((kv-ok? kv-code kv-rep)
                                (compute-sublayer-kv-dirty-range old-lfp new-lfp)))
                    (if kv-ok?
                      (hash-put! res "sublayer_kv_dirty" kv-rep)
                      (hash-put! res "sublayer_kv_dirty_error"
                                 (hash ("status" kv-code) ("detail" kv-rep))))))
                (let-values (((asc-ok? asc-code asc-rep)
                              (ascent-verify-dirty-cone-parity
                                keys dep-edges seeds node-doms dtag dirty)))
                  (hash-put! res "ascent_verified" (and asc-ok? #t))
                  (cond
                   ((not iso?)
                    (hash-put! res "error" "cross-tenant-dirty-cone-leak")
                    (values #f 403 res))
                   ((not asc-ok?)
                    (hash-put! res "error" (or (hash-get asc-rep "error") "ascent-dirty-cone-verification-failed"))
                    (hash-put! res "ascent_report" asc-rep)
                    (values #f asc-code res))
                   (else
                    (values #t 200 res)))))))))))))

(def (%json-audit-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (make-hash-table)))
    (for-each (lambda (k)
                (unless (or (equal? k "witness_tree") (equal? k "compact_graph"))
                  (let ((v (hash-get ht k)))
                    (hash-put! out k (if (vector? v) (vector->list v) v)))))
              (hash-keys ht))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable read-only IoC HTTP router for `/v1/timelines/audit` & `/v1/timelines/dirty-cone`.
(def (dispatch-policy-proof-audit-route tl (method : :string) (path : :string) (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/timelines/audit"))
    (let-values (((ok? code rep) (audit-policy-timeline-merkle-dag tl)))
      (%json-audit-resp ok? code rep)))
   ((and (equal? method "POST") (equal? path "/v1/timelines/dirty-cone"))
    (let ((j (tl-parse-json body)))
      (if (not j)
        (%json-audit-resp #f 400 (hash ("error" "invalid-json-body")))
        (let* ((bid  (rc-opt-string j "bundle_id" #f))
               (ndig (rc-opt-string j "new_content_fnv64" #f))
               (ops  (rc-opt-string j "old_policy_seal" #f))
               (dtag (rc-opt-exact-int j "domain_tag" #f 1 +rc-max-u32+)))
          (if (rc-any-invalid? (list bid ndig ops dtag))
            (%json-audit-resp #f 400 (hash ("error" "invalid-dirty-cone-parameter")))
            (let-values (((ok? code rep)
                          (compute-policy-swap-dirty-cone
                            tl
                            bundle-id: bid
                            new-content-fnv64: ndig
                            old-policy-seal: ops
                            domain-tag: dtag)))
              (%json-audit-resp ok? code rep)))))))
   (else #f)))
