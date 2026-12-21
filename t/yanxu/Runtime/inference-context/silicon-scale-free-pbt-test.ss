;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Adversarial Red-Team Verification Suite for RFC-0006 Scale-Free
;;; Runtime Landing (`REQ-ICS-7..13`, `F6..F12`, `[RED-NEG ICS-11a..17b]`,
;;; `[RED-NEG 76..80]`):
;;;   1. F6 (`REQ-ICS-7`): Two-Stage Thermodynamic Anti-Dilution Routing
;;;      (`300` orthogonal `10K` regions at `3M` tokens: peak share lifted
;;;      from `25.1%` to `> 93%`) + strict `flat-strict-zero-ulp` track honesty.
;;;   2. F7 (`REQ-ICS-8`): `C4` Precedence Order (`Root -> Q -> A -> {B1, B2}`),
;;;      global `SCC = 0`, sibling orthogonality, Wait-Free CAS-COW Multi-Agent
;;;      MVCC zero-bleed isolation, and Epoch/QSBR zero-dangling slab reclamation.
;;;   3. F8 (`REQ-ICS-9`): Dynamic `:gerbil-parser` structural plugins (Org,
;;;      Streaming Prose Discourse, runtime ANTLR4 `.g4` & ISO-BNF), contiguous
;;;      lossless byte-span verification, BPE merge-free seam certification,
;;;      and live `:gerbil-ascent` epoch-fenced `SCC = 0` relational closure.
;;;   4. F9..F11 (`REQ-ICS-10..12`): Scale-Free `OrgGqlJumpMaterializer`
;;;      Dual-Channel Jump (`ISO GQL` U `Pyramidal`), `RESONATED_WITH` writeback
;;;      (`SCC = 0`), Six-Guard `KvNumericalWitness`, Discourse-Subtree
;;;      co-reference coherence, and Zero-LLM Maxwell-bounded incremental indexing.
;;;   5. F12 (`REQ-ICS-13`): Entropy-Gated Hot-Turn `R1-Hard`/AST GQL Trigger
;;;      Proposal under `Proposer != Endorser` (unique minimal AST repair only,
;;;      existential IDs, `C4 SCC = 0`, `ASCENT` consistency, primary `0-ULP`
;;;      side-channel isolation).

(import :std/test
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/std/testing/org-syntax
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/parser-plugins/plugin-engine
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-gql-jump
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/objects
        :tao3k/kontinuum/runtime/inference-context/system)

(export inference-context-scale-free-pbt-test)

(def (%make-perfect-witness) => ics-kv-numerical-witness
  (make-ics-kv-numerical-witness #t #t #t #t #t #t))

(def inference-context-scale-free-pbt-test
  (test-suite "RFC-0006 Scale-Free F6-F12 Runtime & Red-Team PBT"

    (test-case "1. F6 (REQ-ICS-7): 3M Two-Stage Thermodynamic Top-M Anti-Dilution & Track Honesty"
      ;; Build 300 orthogonal 10K regions (3,000,000 tokens total): 1 relevant needle
      ;; with exp mass 100.0 + 299 background orthogonal regions with exp mass 1.0 each.
      (let* ((regions
              (cons (cons "needle-region" 100.0)
                    (let loop ((i 0) (acc '()))
                      (if (fx>= i 299)
                        acc
                        (loop (fx+ i 1)
                              (cons (cons (string-append "bg-" (number->string i)) 1.0)
                                    acc))))))
             (routed (ics-two-stage-thermodynamic-route
                       +ics-routing-star-causal-routed-top-m+ regions 8 0.0001))
             (strict (ics-two-stage-thermodynamic-route
                       +ics-routing-flat-strict-zero-ulp+ regions 8 0.0001))
             (bad-m  (ics-two-stage-thermodynamic-route
                       +ics-routing-star-causal-routed-top-m+ regions 0 0.0001)))
        ;; [RED-NEG ICS-11a]: flat peak diluted to 100/399 (~25.06%) < 50%
        (check (fl< (ics-thermodynamic-route-result-flat-peak-share routed) 0.50) => #t)
        ;; Theorem ICS-9a: Top-8 lifts peak share to 100/107 (> 93%), > 3.7x gain!
        (check (ics-thermodynamic-route-result-admitted? routed) => #t)
        (check (length (ics-thermodynamic-route-result-selected-ids routed)) => 8)
        (check (fl> (ics-thermodynamic-route-result-routed-peak-share routed) 0.93) => #t)
        (check (fl> (ics-thermodynamic-route-result-concentration-gain routed) 3.7) => #t)
        ;; [RED-NEG ICS-11b] / [RED-NEG 76]: flat-strict-zero-ulp refuses to drop
        ;; non-annihilated background regions (keeps all 300 with dropped-mass = 0.0 <= floor)
        (check (ics-thermodynamic-route-result-admitted? strict) => #t)
        (check (length (ics-thermodynamic-route-result-selected-ids strict)) => 300)
        (check (ics-routing-drop-admissible? +ics-routing-flat-strict-zero-ulp+ 0.5 0.0001) => #f)
        (check (ics-thermodynamic-route-result-admitted? bad-m) => #f)))

    (test-case "2. F7 (REQ-ICS-8): C4 Precedence SCC=0, Multi-Agent MVCC Zero-Bleed & QSBR"
      (let* ((ranks (make-hash-table))
             (edges '(("root" . "q") ("q" . "a") ("a" . "branch-1") ("a" . "branch-2")))
             (cyc   (cons '("branch-1" . "root") edges)))
        (hash-put! ranks "root" 0)
        (hash-put! ranks "q" 1)
        (hash-put! ranks "a" 2)
        (hash-put! ranks "branch-1" 3)
        (hash-put! ranks "branch-2" 4)
        ;; Theorem ICS-10a/10b: valid C4 precedence + orthogonal siblings
        (check (ics-verify-c4-precedence-order edges ranks) => #t)
        (check (ics-nodes-c4-orthogonal? edges "branch-1" "branch-2") => #t)
        ;; [RED-NEG ICS-12a]: cycle rejected fail-closed
        (check (ics-verify-c4-precedence-order cyc ranks) => #f)

        ;; Theorem ICS-10c: Multi-Agent concurrent COW MVCC zero-bleed isolation
        (let* ((store (create-ics-mvcc-qsbr-store "anchor-digest-stratum0"))
               (base  (ics-mvcc-current-snapshot store))
               (v1    (ics-mvcc-fork-agent-view base "agent-a" "atom-x" "dig-x-v1"))
               (v2    (ics-mvcc-fork-agent-view base "agent-b" "atom-y" "dig-y-v2")))
          (check (ics-mvcc-snapshot-anchor-digest v1) => "anchor-digest-stratum0")
          (check (ics-mvcc-snapshot-anchor-digest v2) => "anchor-digest-stratum0")
          (check (hash-ref (ics-mvcc-snapshot-stratum-one v1) "atom-x" #f) => "dig-x-v1")
          (check (hash-ref (ics-mvcc-snapshot-stratum-one v1) "atom-y" #f) => #f)
          (check (hash-ref (ics-mvcc-snapshot-stratum-one v2) "atom-y" #f) => "dig-y-v2")
          (check (hash-ref (ics-mvcc-snapshot-stratum-one v2) "atom-x" #f) => #f)

          ;; Theorem ICS-10d / [RED-NEG ICS-12b] / [RED-NEG 77]: QSBR zero-dangling reclamation
          (let* ((r-ep (ics-mvcc-pin-reader! store "gpu-reader-1"))
                 (_ret (ics-qsbr-retire-slab! store "slab-old-1" 4194304))
                 (_c1  (ics-mvcc-commit-stratum-one! store "agent-a" "atom-x" "dig-x-v2"))
                 (res1 (ics-qsbr-reclaim-safe-slabs! store)))
            (check r-ep => 1)
            ;; Reader still pins epoch 1 == retire-epoch 1 -> MUST NOT reclaim!
            (check (length (car res1)) => 0)
            (check (length (cdr res1)) => 1)
            ;; Advance reader past epoch 1 (re-pin at epoch 2) -> safe to reclaim!
            (check (ics-mvcc-pin-reader! store "gpu-reader-1") => 2)
            (let ((res2 (ics-qsbr-reclaim-safe-slabs! store)))
              (check (length (car res2)) => 1)
              (check (length (cdr res2)) => 0))
            (check (ics-mvcc-unpin-reader! store "gpu-reader-1") => #t)))))

    (test-case "3. F8 (REQ-ICS-9): Dynamic :gerbil-parser Plugins, BPE Seam & Live ASCENT Closure"
      (let* ((reg (create-ics-plugin-registry
                    (list (ics-make-org-subtree-plugin)
                          (ics-make-discourse-prose-plugin))))
             ;; Dynamically attach a runtime ANTLR4 `.g4` plugin (zero hardcoded format whitelist!)
             (g4  "grammar MiniKv;\npair : ID '=' NUM ;\nID : [a-z]+ ;\nNUM : [0-9]+ ;\n")
             (p4  (ics-make-antlr4-grammar-plugin
                    'runtime-kv-antlr4
                    g4
                    (lambda (s)
                      (let ((n (u8vector-length (string->utf8 s))))
                        (list (make-ics-byte-span "kv-whole" 'kv-doc 0 n -1 -1))))))
             (_r  (ics-register-parser-plugin! reg p4))
             ;; Dynamically attach an ISO-BNF plugin (reusing native `:gerbil-parser` ISO-BNF)
             (bnf "<query> ::= 'MATCH' <node> ;\n<node> ::= 'n' ;\n")
             (pb  (ics-make-iso-bnf-grammar-plugin
                    'runtime-iso-bnf
                    bnf
                    (lambda (s)
                      (let ((n (u8vector-length (string->utf8 s))))
                        (list (make-ics-byte-span "bnf-whole" 'iso-bnf 0 n -1 -1)))))))
        (ics-register-parser-plugin! reg pb)
        (check (length (ics-list-parser-plugins reg)) => 4)

        ;; Theorem ICS-11a: lossless contiguous byte-span partition on Org & Discourse prose
        (let* ((org-doc "* Anchor\nSystem spec.\n* Proof\nLean 4 closure.\n* Silicon\nMetal 3.\n")
               (atoms   (ics-run-plugin-to-c4-atoms reg 'org-subtree-cst org-doc "root" 1 0 0 #t)))
          (check (length atoms) => 3))

        ;; [RED-NEG ICS-13a] / [RED-NEG 78]: gapped & overlapping spans rejected fail-closed
        (check (ics-verify-contiguous-byte-spans
                 (list (make-ics-byte-span "a" 'x 0 10 -1 -1)
                       (make-ics-byte-span "b" 'x 12 20 -1 -1))
                 20)
               => #f)
        (check (ics-verify-contiguous-byte-spans
                 (list (make-ics-byte-span "a" 'x 0 12 -1 -1)
                       (make-ics-byte-span "b" 'x 10 20 -1 -1))
                 20)
               => #f)

        ;; Theorem ICS-11c / [RED-NEG ICS-13c]: BPE merge-free seam certification
        (let ((merges (make-hash-table)))
          (hash-put! merges (string-append "foo" "\x0;" "bar") #t)
          (let ((bad-seam (ics-certify-bpe-seam "A" "B" "foo" "bar" 5 7 #f merges))
                (ok-delim (ics-certify-bpe-seam "A" "B" "foo" "bar" 5 7 #t merges))
                (ok-free  (ics-certify-bpe-seam "A" "B" "foo" "baz" 5 7 #f merges)))
            (check (ics-bpe-seam-cert-certified? bad-seam) => #f)
            (check (ics-bpe-seam-cert-actual-concat bad-seam) => 11)
            (check (ics-bpe-seam-cert-certified? ok-delim) => #t)
            (check (ics-bpe-seam-cert-actual-concat ok-delim) => 12)
            (check (ics-bpe-seam-cert-certified? ok-free) => #t)))

        ;; Theorem ICS-11b / [RED-NEG ICS-13b]: Epoch-fenced SCC=0 live `:gerbil-ascent` closure
        (let ((ranks (make-hash-table)))
          (hash-put! ranks "n0" 0)
          (hash-put! ranks "n1" 1)
          (hash-put! ranks "n2" 2)
          (check (ics-ascent-edge-verdict-admitted?
                   (ics-admit-ascent-relation ranks 10 "n0" "n2" 12))
                 => #t)
          (check (ics-ascent-edge-verdict-admitted?
                   (ics-admit-ascent-relation ranks 10 "n2" "n0" 12))
                 => #f)
          (check (ics-ascent-edge-verdict-admitted?
                   (ics-admit-ascent-relation ranks 10 "n0" "n2" 9))
                 => #f)
          ;; Live Datalog transitive reachability & zero-cycle witness
          (let* ((res-ok  (ics-ascent-derive-reachable-and-cycles '(("n0" . "n1") ("n1" . "n2"))))
                 (res-cyc (ics-ascent-derive-reachable-and-cycles '(("n0" . "n1") ("n1" . "n0")))))
            (check (and (member '("n0" . "n2") (car res-ok)) #t) => #t)
            (check (null? (cdr res-ok)) => #t)
            (check (not (null? (cdr res-cyc))) => #t)))))

    (test-case "4. F9-F11 (REQ-ICS-10..12): OrgGqlJumpMaterializer, 6-Guard Witness & Zero-LLM Maxwell"
      (let ((store (create-ics-org-gql-store)))
        (ics-org-gql-upsert-node! store
          (make-ics-org-gql-node "org-root" 0 0 "Anchor contract" "d0" 64 131072 '() (%make-perfect-witness)))
        (ics-org-gql-upsert-node! store
          (make-ics-org-gql-node "org-spec" 1 1 "Explicit GQL linked spec" "d1" 128 262144 '() (%make-perfect-witness)))
        ;; Implicit streaming-prose block (no symbolic edge yet!)
        (ics-org-gql-upsert-node! store
          (make-ics-org-gql-node "prose-implicit" 1 2
            "The theorem implies zero ULP. It holds globally." "d2" 128 262144 '((4 . 30)) (%make-perfect-witness)))
        ;; Node with symbolic GQL text match ONLY (missing same-c4-origin -> MUST fail strict 0-ULP!)
        (ics-org-gql-upsert-node! store
          (make-ics-org-gql-node "origin-mismatch" 1 3
            "Stale origin slab" "d3" 128 262144 '()
            (make-ics-kv-numerical-witness #t #t #t #f #t #t)))
        (check (ics-org-gql-add-edge! store "org-root" "org-spec" 'DEPENDS_ON 'symbolic-gql) => #t)
        ;; Reverse edge would violate C4 rank -> rejected fail-closed (`SCC = 0`)
        (check (ics-org-gql-add-edge! store "org-spec" "org-root" 'DEPENDS_ON 'symbolic-gql) => #f)

        ;; [RED-NEG ICS-14b] + Theorem ICS-13a/13b: Dual-Channel Jump catches implicit prose & writes back RESONATED_WITH
        (let ((jump1 (ics-org-gql-dual-channel-jump!
                       store '("org-root") '(DEPENDS_ON RESONATED_WITH) 2
                       '("prose-implicit" "origin-mismatch") 8 "org-root")))
          (check (and (member "prose-implicit" (ics-dual-jump-result-symbolic-ids jump1)) #t) => #f)
          (check (and (member "prose-implicit" (ics-dual-jump-result-union-ids jump1)) #t) => #t)
          ;; [RED-NEG ICS-15a] / [RED-NEG 79]: origin-mismatch rejected by 6-guard witness!
          (check (and (member "origin-mismatch" (ics-dual-jump-result-rejected-witness jump1)) #t) => #t)
          (check (and (member "prose-implicit" (ics-dual-jump-result-mounted-zero-ulp jump1)) #t) => #t)
          ;; RESONATED_WITH edges written back with SCC=0 preserved
          (check (fx>= (ics-dual-jump-result-writeback-admitted jump1) 1) => #t))

        ;; Next symbolic-only GQL jump hits `prose-implicit` directly via certified RESONATED_WITH!
        (let ((sym2 (ics-org-gql-symbolic-jump store '("org-root") '(DEPENDS_ON RESONATED_WITH) 2)))
          (check (and (member "prose-implicit" sym2) #t) => #t))

        ;; [RED-NEG ICS-15b] / Theorem ICS-14b: Discourse-Subtree co-reference boundary check
        (check (ics-discourse-coref-preserved? 4 30 15) => #f)
        (check (ics-discourse-coref-preserved? 4 30 31) => #t)

        ;; [RED-NEG ICS-16] / Theorem ICS-15a/15b: Zero-LLM Maxwell net gain vs GraphRAG violation
        (let ((ok-idx  (ics-zero-llm-incremental-index-step 5000 1200 12 1000 40 30 50 0))
              (bad-llm (ics-zero-llm-incremental-index-step 5000 800 12 1000 40 30 50 1))
              (bad-tax (ics-zero-llm-incremental-index-step 5000 800 12 1000 600 400 200 0)))
          (check (ics-zero-llm-index-report-maxwell-ok? ok-idx) => #t)
          (check (fx< (ics-zero-llm-index-report-net-work ok-idx) 5000) => #t)
          (check (ics-zero-llm-index-report-maxwell-ok? bad-llm) => #f)
          (check (ics-zero-llm-index-report-maxwell-ok? bad-tax) => #f))))

    (test-case "5. F12 (REQ-ICS-13): Hot-Model R1/AST Trigger Proposal & Proposer != Endorser Gate"
      (let ((store (create-ics-org-gql-store)))
        (ics-org-gql-upsert-node! store
          (make-ics-org-gql-node "turn-1" 1 10 "Initial claim" "t1" 32 65536 '() (%make-perfect-witness)))
        (ics-org-gql-upsert-node! store
          (make-ics-org-gql-node "turn-2" 1 20 "Follow-up theorem" "t2" 32 65536 '() (%make-perfect-witness)))
        ;; [RED-NEG ICS-17a] / [RED-NEG 80]: ambiguous AST repair (>= 2) rejected
        (let ((v-amb (ics-endorse-hot-trigger-proposal!
                       store
                       (make-ics-hot-trigger-proposal
                         "hot-r1" "ascent-endorser" 2 "turn-1" "turn-2" 'SUPPORTS #t #t 10 200))))
          (check (ics-hot-trigger-verdict-endorsed? v-amb) => #f)
          (check (ics-hot-trigger-verdict-reason v-amb) => 'ambiguous-ast-repair-rejected))
        ;; [RED-NEG 80]: self-endorsement rejected
        (let ((v-self (ics-endorse-hot-trigger-proposal!
                        store
                        (make-ics-hot-trigger-proposal
                          "hot-r1" "hot-r1" 0 "turn-1" "turn-2" 'SUPPORTS #t #t 10 200))))
          (check (ics-hot-trigger-verdict-endorsed? v-self) => #f)
          (check (ics-hot-trigger-verdict-reason v-self) => 'self-endorsement-rejected))
        ;; [RED-NEG ICS-17b]: hallucinated node ID, cycle, ASCENT conflict, or primary-stream leak rejected
        (check (ics-hot-trigger-verdict-endorsed?
                 (ics-endorse-hot-trigger-proposal!
                   store
                   (make-ics-hot-trigger-proposal
                     "hot-r1" "ascent-endorser" 0 "turn-1" "ghost-id" 'SUPPORTS #t #t 10 200)))
               => #f)
        (check (ics-hot-trigger-verdict-endorsed?
                 (ics-endorse-hot-trigger-proposal!
                   store
                   (make-ics-hot-trigger-proposal
                     "hot-r1" "ascent-endorser" 0 "turn-2" "turn-1" 'SUPPORTS #t #t 10 200)))
               => #f)
        (check (ics-hot-trigger-verdict-endorsed?
                 (ics-endorse-hot-trigger-proposal!
                   store
                   (make-ics-hot-trigger-proposal
                     "hot-r1" "ascent-endorser" 0 "turn-1" "turn-2" 'SUPPORTS #f #t 10 200)))
               => #f)
        (check (ics-hot-trigger-verdict-endorsed?
                 (ics-endorse-hot-trigger-proposal!
                   store
                   (make-ics-hot-trigger-proposal
                     "hot-r1" "ascent-endorser" 0 "turn-1" "turn-2" 'SUPPORTS #t #f 10 200)))
               => #f)
        ;; Theorem ICS-16a/16b: certified unique minimal AST repair (repair-choices = 1) endorsed cleanly!
        (let ((v-ok (ics-endorse-hot-trigger-proposal!
                      store
                      (make-ics-hot-trigger-proposal
                        "hot-r1" "ascent-endorser" 1 "turn-1" "turn-2" 'SUPPORTS #t #t 10 200))))
          (check (ics-hot-trigger-verdict-endorsed? v-ok) => #t)
          (check (ics-org-gql-edge-count store) => 1))
        ;; Verify full 8-part POO wiring on `InferenceContextSystem.`
        (check (.@ InferenceContextSystem. parser-bridge zero-hardcoded-format-whitelist?) => #t)
        (check (.@ InferenceContextSystem. mvcc-ascent global-scc-zero?) => #t)
        (check (.@ InferenceContextSystem. gql-jump zero-auxiliary-llm-indexing?) => #t)))

    (test-case "6. Direct Upstream Reuse: STD Org AST Macros + Lab Org/GQL/Repair/KV-Structural-Admit"
      (let ((doc
             (org-document "Kontinuum Direct Lab Reuse"
               (org-section 1 "Root Anchor"
                 (properties ("ID" "anc-0"))
                 (body "System anchor with Org src block:\n#+begin_src scheme\n* not-a-heading\n#+end_src"))
               (org-section 1 "Settled Turn"
                 (properties ("ID" "turn-a") ("ANSWERS" "anc-0"))
                 (body "Zero-ULP settled answer."))
               (org-section 1 "Implicit Needle"
                 (properties ("ID" "needle-z"))
                 (body "Latent prose connection.")))))
        ;; 1. Orgize single-pass scanner (`org-scan-headlines`) NEVER splits on `*` inside `#+begin_src`!
        (let* ((reg (create-ics-plugin-registry (list (ics-make-org-subtree-plugin))))
               (atoms (ics-run-plugin-to-c4-atoms reg 'org-subtree-cst doc "anc-0" 1 0 0 #t)))
          ;; Preamble + 3 real headlines = 4 spans (not 5!)
          (check (length atoms) => 4))
        ;; 2. Hygienic `with-org-context-graph` + Dual-Channel Jump + `RESONATED_WITH` writeback + real ISO GQL!
        (with-org-context-graph (eg 'kontinuum/direct-reuse "session/live.org" doc)
          (check-org-gql-select eg '(org-elements headline (answers target)) 1)
          (let* ((jump ((.@ InferenceContextSystem. gql-jump org-graph-dual-channel-jump)
                        eg '("turn-a") '(ANSWERS) 1 '("needle-z") 8 "turn-a"))
                 (eg2 (.ref jump 'graph))
                 ;; 3. Real Lab `endorse-org-trigger` (ast-auto-repair + Proposer != Endorser + SCC=0)
                 (end-ok ((.@ InferenceContextSystem. gql-jump endorse-org-trigger)
                          eg2 "hot-r1" "ascent-endorser" "cut-live"
                          "*Turn B\n:PROPERTIES:\n:SUPPORTS: anc-0\n"
                          "needle-z" "anc-0" 'SUPPORTS #t #t))
                 ;; 4. Real Lab `kv-structural-admit` exposed on `StructuralKvHitLattice.`
                 (kv-ok ((.@ InferenceContextSystem. hits admit-tenant-kv)
                         "tenant-a" "user-1" "rest-1" "anc-0"
                         "tenant-a" "user-1" "rest-1" "anc-0"
                         'mode-2-sibling 'strict-bit-zero-ulp #t #t))
                 (kv-bad ((.@ InferenceContextSystem. hits admit-tenant-kv)
                          "tenant-a" "user-1" "rest-1" "anc-0"
                          "tenant-b" "user-1" "rest-1" "anc-0"
                          'mode-2-sibling 'strict-bit-zero-ulp #t #t)))
            (check (.ref jump 'writeback-admitted) => 1)
            (check (.ref jump 'scc-zero?) => #t)
            (check-org-gql-select eg2 '(org-elements headline (resonated-with target)) 1)
            (check (.ref end-ok 'endorsed?) => #t)
            (check (.ref end-ok 'repairChoiceCount) => 1)
            (check (.ref kv-ok 'reuse-admitted?) => #t)
            (check (.ref kv-bad 'reuse-admitted?) => #f)))))))
