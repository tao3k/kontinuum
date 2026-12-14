;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-gql-jump
;;;
;;; RFC-0006 Part 8: `OrgGqlJumpMaterializer` (`REQ-ICS-10..13`, F9..F12):
;;;   - Scale-Free Lossless `OrgContext` + `ISO GQL` Graph Store (ZERO hardcoded
;;;     1M/3M window caps, ZERO lossy summarization, active GPU working set
;;;     strictly bounded by `k-cap`, Theorem ICS-12a).
;;;   - F9 (`REQ-ICS-10`): Dual-Channel Graph Jump (`ISO GQL + ASCENT` symbolic
;;;     traversal U `O(log |V_Org|)` Pyramidal semantic wake-up) + `C4`-rank-
;;;     certified `RESONATED_WITH` edge writeback preserving global `SCC = 0`.
;;;   - F10 (`REQ-ICS-11`): Six-Guard `KvNumericalWitness` admission (`gqlTextMatched`,
;;;     `sameModelWeights`, `sameContextCut`, `sameC4Origin`, `bpeSeamCertified`,
;;;     `discourseIntact`) + Discourse-Subtree co-reference validation.
;;;   - F11 (`REQ-ICS-12`): Zero-LLM Maxwell-Bounded Incremental Indexing
;;;     (`extra-llm-calls = 0`, Tier-0 CST + Tier-1 `Super32` peaks + Tier-2
;;;     `Marlin` `journal_after` dirty-cone delta inside `obsCost < savedWork`).
;;;   - F12 (`REQ-ICS-13`): Entropy-Gated Hot-Turn `R1-Hard`/AST GQL Trigger
;;;     Proposal & `Proposer != Endorser` Gate (unique minimal AST repair `<= 1`,
;;;     existential node IDs, `C4 SCC = 0`, `ASCENT` consistency, primary `0-ULP`
;;;     side-channel isolation).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref)
        (only-in "../../types.ss"
                 kv-numerical-witness)
        (only-in "../structural-kv-hit-lattice/lattice.ss"
                 org-gql-certify-kv-witness)
        (only-in "./materializer.ss"
                 org-indexing-satisfies-maxwell?)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/elements
                 context-org-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-projection
                 agentic-ai-lab-ai-agentic-context-org-element-graph)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-gql
                 agentic-ai-lab-ai-agentic-context-org-elements-select
                 agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable
                 agentic-ai-lab-ai-agentic-context-org-graph-scc-zero?
                 agentic-ai-lab-ai-agentic-context-org-graph-add-certified-edge)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-repair
                 agentic-ai-lab-ai-agentic-context-ast-auto-repair
                 agentic-ai-lab-ai-agentic-context-endorse-org-trigger-proposal)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-endorsement-receipt)
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        "../../ics-types.ss"
        "../dynamic-parser-plugins/parser-plugin-bridge.ss"
        "../../causal-mvcc-ascent.ss")

(export
  (struct-out ics-org-gql-store)
  create-ics-org-gql-store
  ics-org-gql-upsert-node!
  ics-org-gql-add-edge!
  ics-org-gql-node-count
  ics-org-gql-edge-count
  ics-org-gql-durable-bytes
  ics-org-gql-edges
  ics-kv-numerical-witness-admissible?
  ics-org-gql-symbolic-jump
  ics-org-gql-dual-channel-jump!
  ics-org-graph-dual-channel-jump
  ics-zero-llm-incremental-index-step
  ics-endorse-hot-trigger-proposal!)

;; Wait-free CAS-COW Scale-Free Lossless OrgContext + ISO GQL Store.
(defstruct ics-org-gql-store
  ((nodes-box :~ atomic-box?)  ;; immutable hash-table `id -> ics-org-gql-node`
   (edges-box :~ atomic-box?)  ;; immutable list of `ics-org-gql-edge`
   (epoch-box :~ atomic-box?)) ;; monotonic fixnum epoch
  final: #t)

(def (%copy-node-ht-with (ht :~ hash-table?) (k : :string) (v : ics-org-gql-node)) => :t
  (let ((cp (make-hash-table)))
    (hash-for-each (lambda (ek ev) (hash-put! cp ek ev)) ht)
    (hash-put! cp k v)
    cp))

(def (create-ics-org-gql-store) => ics-org-gql-store
  (make-ics-org-gql-store
    (make-atomic-box (make-hash-table))
    (make-atomic-box '())
    (make-atomic-box 1)))

(def (%bump-store-epoch! (store : ics-org-gql-store)) => :fixnum
  (let ((ebox (ics-org-gql-store-epoch-box store)))
    (let loop ()
      (let* ((old (atomic-box-ref ebox (memory-order acquire)))
             (nxt (fx+ old 1)))
        (if (eq? (atomic-box-compare-and-swap! ebox old nxt (memory-order acquire-release)) old)
          nxt
          (loop))))))

(def (ics-org-gql-upsert-node!
       (store : ics-org-gql-store)
       (node : ics-org-gql-node)) => :string
  (let ((nbox (ics-org-gql-store-nodes-box store))
        (nid  (ics-org-gql-node-id node)))
    (let loop ()
      (let* ((old (atomic-box-ref nbox (memory-order acquire)))
             (nxt (%copy-node-ht-with old nid node)))
        (if (eq? (atomic-box-compare-and-swap! nbox old nxt (memory-order acquire-release)) old)
          (begin (%bump-store-epoch! store) nid)
          (loop))))))

(def (ics-org-gql-node-count (store : ics-org-gql-store)) => :fixnum
  (hash-length (atomic-box-ref (ics-org-gql-store-nodes-box store) (memory-order acquire))))

(def (ics-org-gql-edges (store : ics-org-gql-store)) => :list
  (atomic-box-ref (ics-org-gql-store-edges-box store) (memory-order acquire)))

(def (ics-org-gql-edge-count (store : ics-org-gql-store)) => :fixnum
  (length (ics-org-gql-edges store)))

(def (ics-org-gql-durable-bytes (store : ics-org-gql-store)) => :integer
  (let ((ht  (atomic-box-ref (ics-org-gql-store-nodes-box store) (memory-order acquire)))
        (tot 0))
    (hash-for-each
      (lambda (_k n)
        (set! tot (+ tot (u8vector-length (string->utf8 (ics-org-gql-node-raw-text n))))))
      ht)
    tot))

;; Certify strict C4 rank monotonicity (`rank(src) < rank(dst)` -> global `SCC = 0`)
;; and existential endpoints before admitting any edge into the OrgContext GQL graph.
(def (ics-org-gql-add-edge!
       (store : ics-org-gql-store)
       (src-id : :string)
       (dst-id : :string)
       (label : :symbol)
       (provenance : :symbol)) => :boolean
  (let* ((nodes (atomic-box-ref (ics-org-gql-store-nodes-box store) (memory-order acquire)))
         (sn    (hash-ref nodes src-id #f))
         (dn    (hash-ref nodes dst-id #f)))
    (if (and sn dn
             (fx< (ics-org-gql-node-c4-rank sn)
                  (ics-org-gql-node-c4-rank dn)))
      (let* ((ep   (%bump-store-epoch! store))
             (edge (make-ics-org-gql-edge src-id dst-id label ep provenance))
             (ebox (ics-org-gql-store-edges-box store)))
        (let loop ()
          (let* ((old (atomic-box-ref ebox (memory-order acquire)))
                 (dup? (ormap (lambda (e)
                                (and (string=? (ics-org-gql-edge-src-id e) src-id)
                                     (string=? (ics-org-gql-edge-dst-id e) dst-id)
                                     (eq? (ics-org-gql-edge-label e) label)))
                              old)))
            (if dup?
              #t
              (let ((nxt (cons edge old)))
                (if (eq? (atomic-box-compare-and-swap! ebox old nxt (memory-order acquire-release)) old)
                  #t
                  (loop)))))))
      #f)))

;; ============================================================================
;; 1. F10: Six-Guard Numerical EMUU-KV Witness (Theorem ICS-14a, [RED-NEG ICS-15a])
;; ============================================================================

(def (ics-kv-numerical-witness-admissible? (w : ics-kv-numerical-witness)) => :boolean
  ;; Single Source of Truth delegation to standalone `Runtime.InferenceContext`.
  (using (g w :- ics-kv-numerical-witness)
    (org-gql-certify-kv-witness
      (kv-numerical-witness
        g.gql-text-matched?
        g.same-model-weights?
        g.same-context-cut?
        g.same-c4-origin?
        g.bpe-seam-certified?
        g.discourse-intact?))))

;; ============================================================================
;; 2. F9: Dual-Channel Graph Jump (`ISO GQL + ASCENT` U `Pyramidal`) & Writeback
;; ============================================================================

;; Execute bounded multi-hop symbolic traversal from `seed-ids` matching `allowed-labels`
;; (empty `allowed-labels` matches all typed ISO GQL edge labels).
(def (ics-org-gql-symbolic-jump
       (store : ics-org-gql-store)
       (seed-ids : :list)
       (allowed-labels : :list)
       (max-hops : :fixnum)) => :list
  (let* ((nodes   (atomic-box-ref (ics-org-gql-store-nodes-box store) (memory-order acquire)))
         (edges   (ics-org-gql-edges store))
         (visited (make-hash-table)))
    (let loop ((frontier (filter (lambda (id) (hash-key? nodes id)) seed-ids))
               (hop 0))
      (for-each (lambda (id) (hash-put! visited id #t)) frontier)
      (if (or (null? frontier) (fx>= hop max-hops))
        (c4-stable-sort (hash-keys visited) string<?)
        (let ((next-f '()))
          (for-each
            (lambda (u)
              (for-each
                (lambda (e)
                  (using (ed e :- ics-org-gql-edge)
                    (when (and (string=? ed.src-id u)
                               (or (null? allowed-labels)
                                   (memq ed.label allowed-labels))
                               (hash-key? nodes ed.dst-id)
                               (not (hash-key? visited ed.dst-id)))
                      (set! next-f (cons ed.dst-id next-f)))))
                edges))
            frontier)
          (loop next-f (fx+ hop 1)))))))

;; Fuse symbolic ISO GQL + ASCENT jump with O(log |V_Org|) Pyramidal semantic wake-up
;; (`pyramidal-wake-ids`), enforce `k-cap` active GPU residency bound (Theorem ICS-12a),
;; gate strict `0-ULP` KV mounting on all 6 `KvNumericalWitness` guards (F10), and
;; write back newly awakened links as `C4`-rank-certified `RESONATED_WITH` edges (F9).
(def (ics-org-gql-dual-channel-jump!
       (store : ics-org-gql-store)
       (seed-ids : :list)
       (allowed-labels : :list)
       (max-hops : :fixnum)
       (pyramidal-wake-ids : :list)
       (k-cap : :fixnum)
       (writeback-source-id : :string)) => ics-dual-jump-result
  (let* ((nodes    (atomic-box-ref (ics-org-gql-store-nodes-box store) (memory-order acquire)))
         (sym-ids  (ics-org-gql-symbolic-jump store seed-ids allowed-labels max-hops))
         (pyr-ids  (c4-stable-sort (filter (lambda (id) (hash-key? nodes id)) pyramidal-wake-ids) string<?))
         (seen     (make-hash-table))
         (union-l  '()))
    (for-each
      (lambda (id)
        (unless (hash-key? seen id)
          (hash-put! seen id #t)
          (set! union-l (cons id union-l))))
      (append sym-ids pyr-ids))
    ;; Enforce scale-free active working-set bound `kActive <= kCap` independent of `|V_Org|`.
    (let* ((sorted-u (c4-stable-sort union-l string<?))
           (bounded  (if (and (fx>= k-cap 0) (fx> (length sorted-u) k-cap))
                       (let loop ((r sorted-u) (k k-cap) (acc '()))
                         (if (or (null? r) (fx<= k 0))
                           (reverse acc)
                           (loop (cdr r) (fx- k 1) (cons (car r) acc))))
                       sorted-u))
           (mounted  '())
           (rejected '())
           (act-kv   0)
           (wb-ok    0)
           (wb-rej   0))
      (for-each
        (lambda (id)
          (let ((n (hash-ref nodes id #f)))
            (when n
              (using (nd n :- ics-org-gql-node)
                (if (ics-kv-numerical-witness-admissible? nd.witness)
                  (begin
                    (set! mounted (cons id mounted))
                    (set! act-kv (+ act-kv nd.kv-bytes)))
                  (set! rejected (cons id rejected)))))))
        bounded)
      ;; Certified `RESONATED_WITH` edge writeback for newly awakened pyramidal hits (`SCC = 0`).
      (when (and (not (string=? writeback-source-id ""))
                 (hash-key? nodes writeback-source-id))
        (for-each
          (lambda (pid)
            (when (not (member pid sym-ids))
              (if (ics-org-gql-add-edge! store writeback-source-id pid 'RESONATED_WITH 'resonated-writeback)
                (set! wb-ok (fx+ wb-ok 1))
                (set! wb-rej (fx+ wb-rej 1)))))
          pyr-ids))
      (make-ics-dual-jump-result
        sym-ids
        pyr-ids
        bounded
        (reverse mounted)
        (reverse rejected)
        wb-ok
        wb-rej
        act-kv
        (ics-org-gql-durable-bytes store)))))

;; Bridge `agentic-ai-lab`'s real `AiAgenticContextOrgElementGraph.` directly to
;; Kontinuum's Pyramidal semantic wake-up (`pyramidal-wake-ids`) & `k-cap` hardware
;; residency bound, writing back certified `SCC = 0` `RESONATED_WITH` edges via
;; `agentic-ai-lab-ai-agentic-context-org-graph-add-certified-edge` (Rule 4d!).
(def (ics-org-graph-dual-channel-jump
       elem-graph
       (seed-ids : :list)
       (allowed-relations : :t)
       (max-hops : :fixnum)
       (pyramidal-wake-ids : :list)
       (k-cap : :fixnum)
       (writeback-source-ref : :string))
  (let* ((sym-ids (agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable
                    elem-graph seed-ids allowed-relations max-hops))
         (pyr-ids (agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable
                    elem-graph pyramidal-wake-ids '() 0))
         (seen (make-hash-table))
         (union-l '()))
    (for-each
      (lambda (id)
        (unless (hash-key? seen id)
          (hash-put! seen id #t)
          (set! union-l (cons id union-l))))
      (append sym-ids pyr-ids))
    (let* ((sorted-u (c4-stable-sort union-l string<?))
           (bounded (if (and (fx>= k-cap 0) (fx> (length sorted-u) k-cap))
                      (let lp ((r sorted-u) (k k-cap) (acc '()))
                        (if (or (null? r) (fx<= k 0))
                          (reverse acc)
                          (lp (cdr r) (fx- k 1) (cons (car r) acc))))
                      sorted-u)))
      (let lp-wb ((rest pyr-ids) (cur-g elem-graph) (wb-ok 0) (wb-rej 0))
        (if (or (null? rest) (string=? writeback-source-ref ""))
          (.o symbolic-ids: sym-ids
              pyramidal-ids: pyr-ids
              mounted-ids: bounded
              writeback-admitted: wb-ok
              writeback-rejected: wb-rej
              scc-zero?: (agentic-ai-lab-ai-agentic-context-org-graph-scc-zero? cur-g)
              graph: cur-g)
          (let ((pid (car rest)))
            (if (member pid sym-ids)
              (lp-wb (cdr rest) cur-g wb-ok wb-rej)
              (let ((dec (agentic-ai-lab-ai-agentic-context-org-graph-add-certified-edge
                           cur-g writeback-source-ref pid 'RESONATED_WITH)))
                (if (.ref dec 'admitted?)
                  (lp-wb (cdr rest) (.ref dec 'graph) (fx+ wb-ok 1) wb-rej)
                  (lp-wb (cdr rest) cur-g wb-ok (fx+ wb-rej 1)))))))))))

;; ============================================================================
;; 3. F11: Zero-LLM Maxwell-Bounded Incremental Indexing (Theorems ICS-15a/15b)
;; ============================================================================

(def (ics-zero-llm-incremental-index-step
       (base-work : :fixnum)
       (saved-work : :fixnum)
       (dirty-nodes : :fixnum)
       (total-nodes : :fixnum)
       (l0-cst-cost : :fixnum)
       (l1-piggyback-cost : :fixnum)
       (l2-dirty-cone-cost : :fixnum)
       (extra-llm-calls : :fixnum)) => ics-zero-llm-index-report
  (let* ((obs-cost   (fx+ l0-cst-cost (fx+ l1-piggyback-cost l2-dirty-cone-cost)))
         (net-work   (fx+ (fxmax 0 (fx- base-work saved-work)) obs-cost))
         (maxwell-ok? (and (org-indexing-satisfies-maxwell?
                             extra-llm-calls l0-cst-cost l1-piggyback-cost l2-dirty-cone-cost saved-work)
                           (fx<= saved-work base-work)
                           (fx< net-work base-work)
                           (fx<= dirty-nodes total-nodes))))
    (make-ics-zero-llm-index-report
      extra-llm-calls
      dirty-nodes
      total-nodes
      obs-cost
      saved-work
      base-work
      net-work
      maxwell-ok?)))

;; ============================================================================
;; 4. F12: Hot-Turn `R1-Hard`/AST Trigger Proposal & `Proposer != Endorser` Gate
;; ============================================================================

(def (ics-endorse-hot-trigger-proposal!
       (store : ics-org-gql-store)
       (prop : ics-hot-trigger-proposal)) => ics-hot-trigger-verdict
  (using (p prop :- ics-hot-trigger-proposal)
    (let* ((nodes (atomic-box-ref (ics-org-gql-store-nodes-box store) (memory-order acquire)))
           (sn    (hash-ref nodes p.src-id #f))
           (dn    (hash-ref nodes p.dst-id #f)))
      (cond
        ((string=? p.proposer-id p.endorser-id)
         (make-ics-hot-trigger-verdict #f 'self-endorsement-rejected p.src-id p.dst-id p.edge-label))
        ((fx> p.repair-choices 1)
         (make-ics-hot-trigger-verdict #f 'ambiguous-ast-repair-rejected p.src-id p.dst-id p.edge-label))
        ((or (not sn) (not dn))
         (make-ics-hot-trigger-verdict #f 'hallucinated-node-id-rejected p.src-id p.dst-id p.edge-label))
        ((not p.ascent-consistent?)
         (make-ics-hot-trigger-verdict #f 'ascent-contradiction-rejected p.src-id p.dst-id p.edge-label))
        ((not p.side-channel-isolated?)
         (make-ics-hot-trigger-verdict #f 'primary-stream-contamination-rejected p.src-id p.dst-id p.edge-label))
        ((fx>= p.semantic-cost p.saved-work)
         (make-ics-hot-trigger-verdict #f 'maxwell-observer-bound-exceeded p.src-id p.dst-id p.edge-label))
        ((fx>= (ics-org-gql-node-c4-rank sn) (ics-org-gql-node-c4-rank dn))
         (make-ics-hot-trigger-verdict #f 'c4-cycle-rank-inversion-rejected p.src-id p.dst-id p.edge-label))
        (else
         (if (ics-org-gql-add-edge! store p.src-id p.dst-id p.edge-label 'hot-r1-trigger)
           (make-ics-hot-trigger-verdict #t 'endorsed-hot-r1-trigger p.src-id p.dst-id p.edge-label)
           (make-ics-hot-trigger-verdict #f 'edge-admission-failed p.src-id p.dst-id p.edge-label)))))))
