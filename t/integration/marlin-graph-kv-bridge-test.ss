;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Live Cross-Repo Integration Test:
;;; Pipes REAL `marlin-agent-core` outputs (`make-search-evidence-store`,
;;; `make-search-evidence-claim`, `admit-search-evidence-claim`,
;;; `reconcile-search-evidence-chain`) directly into Kontinuum's thin
;;; `Compiler.graph-kv-bridge` (zero duplicated search engine!).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        (only-in :marlin-agent-core/search-dsl/evidence-chain
                 make-search-evidence-store
                 make-search-evidence-claim
                 admit-search-evidence-claim
                 reconcile-search-evidence-chain))
(export marlin-graph-kv-bridge-test)

(def sample-edb-v1
  '((file . ((1 "rust" "src/parser.rs")
             (2 "rust" "src/allocator.rs")))
    ;; Marlin semantic-open-edb.v1 7-field entity: (eid fid line kind lang_kind name qual)
    (entity . (("fn:parse_hdr" 1 10 "function" "rust-fn" "parse_hdr" "parser::parse_hdr")
               ("fn:alloc_slab" 2 5 "function" "rust-fn" "alloc_slab" "allocator::alloc_slab")))
    ;; Marlin semantic-open-edb.v1 5-field edge: (src kind dst path line)
    (edge . (("fn:parse_hdr" "calls" "fn:alloc_slab" "src/parser.rs" 18)))
    (attr . (("fn:parse_hdr" "sig" "(str) -> Hdr")
             ("fn:alloc_slab" "sig" "(usize) -> SlabId")))))

;;; Structural edit in `src/allocator.rs` ONLY (signature changes); `src/parser.rs` untouched!
(def sample-edb-v2-structural
  '((file . ((1 "rust" "src/parser.rs")
             (2 "rust" "src/allocator.rs")))
    (entity . (("fn:parse_hdr" 1 10 "function" "rust-fn" "parse_hdr" "parser::parse_hdr")
               ("fn:alloc_slab" 2 5 "function" "rust-fn" "alloc_slab" "allocator::alloc_slab")))
    (edge . (("fn:parse_hdr" "calls" "fn:alloc_slab" "src/parser.rs" 18)))
    (attr . (("fn:parse_hdr" "sig" "(str) -> Hdr")
             ("fn:alloc_slab" "sig" "(usize, Fence) -> SlabId")))))

(def marlin-graph-kv-bridge-test
  (test-suite "Integration: Live Marlin evidence-chain -> Kontinuum Compiler.graph-kv-bridge"

    (test-case "Comment-only drift preserves KV; structural AST drift triggers selective Lever B zombie reclaim and decoupled Frontier audit"
      (let* ((bridge (.get Compiler graph-kv-bridge))
             (make-coord (.get bridge create-shared-org-epoch-coordinator))
             (to-sig (.get bridge marlin-receipt->consultation-signals))
             (select-act (.get bridge select-consultation-action))
             (writeback! (.get bridge apply-frontier-feedback-writeback!))
             (make-mgr (.get bridge create-graph-kv-custody-manager))
             (reg! (.get bridge kv-custody-register-backbone!))
             (fork! (.get bridge kv-custody-fork-session!))
             (ingest-rec! (.get bridge kv-custody-ingest-marlin-reconcile!))
             (live? (.get bridge kv-custody-session-live?))
             (reclaimed? (.get bridge kv-custody-session-reclaimed?))
             (destroy! (.get bridge kv-custody-destroy!))
             ;; 1. Build REAL Marlin evidence store & admit two oracle-verified M1 claims
             (s0 (make-search-evidence-store sample-edb-v1 epoch: 1 generation: "gen-1"))
             (c-parser (make-search-evidence-claim
                         "claim-parser-sig" 'dusa-tier "fn:parse_hdr" "m1-safe"
                         file-deps: '("src/parser.rs")
                         content-sensitive?: #f
                         oracle-receipt: "oracle-ast-1"))
             (c-alloc (make-search-evidence-claim
                        "claim-alloc-sig" 'dusa-tier "fn:alloc_slab" "m1-safe"
                        file-deps: '("src/allocator.rs")
                        content-sensitive?: #f
                        oracle-receipt: "oracle-ast-2"))
             (s1 (.ref (admit-search-evidence-claim s0 c-parser edb: sample-edb-v1) 'store))
             (s2 (.ref (admit-search-evidence-claim s1 c-alloc edb: sample-edb-v1) 'store))
             ;; 2. Register Kontinuum KV sessions bound to Marlin claim IDs
             (mgr (make-mgr 32))
             (coord (make-coord 'live-marlin-org "* Shared Repo Backbone\n")))
        (reg! mgr 'shared-backbone '("sys0" "sys1") '())
        (fork! mgr 'shared-backbone 'sess-parser '("p0" "p1") '("claim-parser-sig"))
        (fork! mgr 'shared-backbone 'sess-alloc '("a0" "a1") '("claim-alloc-sig"))

        ;; Step A: Comment-only edit on `src/allocator.rs` (content-override only, AST identical!)
        (let* ((rec-comment
                (reconcile-search-evidence-chain
                  s2 sample-edb-v1
                  content-overrides: '(("src/allocator.rs" . "sha256:comment-only-change"))))
               (kv-comment (ingest-rec! mgr rec-comment)))
          ;; Marlin's dual-digest proves structural-drifted is EMPTY -> ZERO KV invalidated!
          (check (.ref rec-comment 'structural-drifted) => '())
          (check (.ref rec-comment 'invalidated-claims) => '())
          (check (cdr (assq 'reclaimed-sessions kv-comment)) => '())
          (check (live? mgr 'sess-parser) => #t)
          (check (live? mgr 'sess-alloc) => #t)
          ;; Clean structural-local query bypasses LLM completely!
          (check (select-act (to-sig rec-comment 'structural-local #t #t)) => 'bypass-m1)
          ;; Deep code audit capability on same clean evidence still consults Frontier once distilled!
          (check (select-act (to-sig rec-comment 'deep-code-audit #t #t)) => 'consult-frontier))

        ;; Step B: Real structural AST edit in `src/allocator.rs` ONLY!
        (let* ((rec-struct (reconcile-search-evidence-chain s2 sample-edb-v2-structural))
               (kv-struct (ingest-rec! mgr rec-struct)))
          ;; Marlin detects structural drift in src/allocator.rs and invalidates ONLY claim-alloc-sig!
          ;; Note: Marlin `invalidated-claims` returns Ascent rows `(claim-id reason ...)`.
          (check (member "src/allocator.rs" (.ref rec-struct 'structural-drifted)) => '("src/allocator.rs"))
          (check (and (member "claim-alloc-sig" (map car (.ref rec-struct 'invalidated-claims))) #t) => #t)
          (check (member "claim-parser-sig" (.ref rec-struct 'reusable-claims)) => '("claim-parser-sig"))
          ;; Kontinuum Lever B proactively reclaims ONLY sess-alloc's 2 private slabs,
          ;; leaving sess-parser AND shared-backbone 100% live and untouched!
          (check (cdr (assq 'reclaimed-sessions kv-struct)) => '(sess-alloc))
          (check (cdr (assq 'freed-slabs kv-struct)) => 2)
          (check (reclaimed? mgr 'sess-alloc) => #t)
          (check (live? mgr 'sess-parser) => #t)
          (check (live? mgr 'shared-backbone) => #t)
          ;; Frontier adversarial audit feedback writes back safely into shared Org context
          (check (writeback! coord 1 'audit-alloc-fence 'audit-finding "fn:alloc_slab"
                             "verify-fence-parameter-order" #f 'frontier-auditor)
                 => 'm2-frontier-advisory))
        (destroy! mgr)))))
