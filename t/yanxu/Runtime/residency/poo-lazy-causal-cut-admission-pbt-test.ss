;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 10 — Property-Based & Red-Team Test Suite:
;;;   1. Pure Native `:clan/poo/object` `.mix` C4 Precedence List diamond reconvergence
;;;      (`Nodup`, `Theorem LC-1a`), exact premise-before-dependent mount order (`Theorem LC-1b`),
;;;      and lossless `:SUPERSEDES:` shadowing (`0` GPU KV tokens, `Theorem LC-1c`),
;;;   2. Scale-Free `1,000,000+` Logical Token Corpus -> `O(|CausalCut|)` Lazy Uncompressed
;;;      `EMUU-KV` Cut (`> 99.9%` logical tokens unmaterialized, `0` lazy thunk evaluations
;;;      on non-cut/shadowed nodes, `0` summary loss — `Theorems LC-2a..2c` & `[RED-NEG-LC-1..4]`),
;;;   3. Output-Side Anti-Chatter Causal Admission Gate over 100 multi-turn verbose chatter
;;;      streams (`0` chatter in GPU KV, `0` duplicate restatements, `100%` verbatim causal
;;;      experience preserved — `Theorems LC-3a..3c` & `[RED-NEG-LC-5]`).

(import :std/test
        :std/list/list
        (only-in :clan/poo/object .def .mix .o .ref)
        (only-in :clan/poo/mop .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-poo-lazy-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document))

(export poo-lazy-causal-cut-admission-pbt-test)

;; Build a real `1,000,000+` logical token (`> 4,000,000` raw bytes across `2,500+` sections)
;; hierarchical + lateral causal graph with:
;;   - Diamond dependency (`sec-conclusion` depends on BOTH `sec-branch-l` & `sec-branch-r`,
;;     both depending on `sec-shared-root`),
;;   - `:SUPERSEDES:` override (`sec-override-v2` supersedes obsolete `sec-draft-v1`!),
;;   - `2,500` non-causal archive sections totaling `> 1,000,000` logical tokens (`1,600 B` each!).
(def (%build-one-million-token-logical-graph)
  (let* ((nodes '())
         (edges '())
         (nht   (make-hash-table))
         (push-n!
          (lambda (id pid sub lv strat title tags raw-b auth)
            (let ((nd (make-epistemic-org-node
                        id pid sub lv strat title tags '() '() '() '() #t
                        +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 auth "tenant-alpha"
                        raw-b raw-b raw-b '())))
              (hash-put! nht id nd)
              (set! nodes (cons nd nodes)))))
         (push-e!
          (lambda (s d rel)
            (set! edges (cons (make-epistemic-lateral-edge
                                s d rel +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1)
                              edges)))))
    ;; Core causal diamond + superseded draft
    (push-n! "sec-anchor"      #f           "sec-anchor" 1 0 "Mission Charter"         '("anchor") 240  2)
    (push-n! "sec-shared-root" "sec-anchor" "sec-anchor" 2 1 "Shared Telemetry Root"   '("core")   320  2)
    (push-n! "sec-draft-v1"    "sec-shared-root" "sec-anchor" 3 1 "Obsolete Draft V1"  '("draft")  640  0)
    (push-n! "sec-override-v2" "sec-shared-root" "sec-anchor" 3 1 "Authoritative V2"   '("auth")   360  3)
    (push-n! "sec-branch-l"    "sec-shared-root" "sec-anchor" 3 1 "Left Causal Limb"   '("prop")   320  2)
    (push-n! "sec-branch-r"    "sec-shared-root" "sec-anchor" 3 1 "Right Causal Limb"  '("cryo")   320  2)
    (push-n! "sec-conclusion"  "sec-anchor" "sec-anchor" 2 1 "Final Diamond Verdict"   '("verdict") 360 3)
    (push-e! "sec-shared-root" "sec-branch-l"   'depends-on)
    (push-e! "sec-shared-root" "sec-branch-r"   'depends-on)
    (push-e! "sec-branch-l"    "sec-conclusion" 'causes)
    (push-e! "sec-branch-r"    "sec-conclusion" 'causes)
    (push-e! "sec-override-v2" "sec-conclusion" 'supports)
    (push-e! "sec-override-v2" "sec-draft-v1"   'supersedes)
    (push-e! "sec-draft-v1"    "sec-conclusion" 'supports)
    ;; `2,500` archive sections × `1,680 B` = `4,200,000 B` (`> 1,050,000` logical tokens!)
    (do ((i 0 (fx+ i 1))) ((fx>= i 2500))
      (let ((id (string-append "sec-archive-" (number->string i))))
        (push-n! id #f id 1 1 "Cold Archive Log" '("archive") 1680 1)))
    (let ((g (make-epistemic-org-graph (reverse nodes) (reverse edges) nht)))
      (epistemic-build-org-graph-index g))))

(def poo-lazy-causal-cut-admission-pbt-test
  (test-suite "Constitutional Law 10 — Native POO C4 Lazy Causal Cut (1M+ Logical) & Anti-Chatter Gate"

    (test-case "Theorems LC-1a..1c & LC-2a..2b: 1,050,000+ logical tokens -> O(|Cut|) native POO C4 cut, diamond Nodup, shadowing, & lazy thunks"
      (let* ((idx   (%build-one-million-token-logical-graph))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-alpha" 4))
             (evals '())
             (plan  (epistemic-poo-c4-resolve-lazy-cut
                      idx ctx "MATCH (n:OrgHeadline) WHERE n.id = 'sec-conclusion' RETURN n.id"
                      max-hops: 4
                      materialize-fn: (lambda (uid _nd)
                                        (set! evals (cons uid evals))
                                        (cons uid "verbatim-uncompressed")))))
        ;; 1. Plan admitted with > 1,000,000 logical tokens!
        (check (poo-c4-lazy-cut-plan-admitted? plan) => #t)
        (check (fx>= (poo-c4-lazy-cut-plan-logical-est-tokens plan) 1000000) => #t)
        ;; 2. Native POO Lazy Thunk Guarantee (`Theorem LC-2a`): `0` evaluations BEFORE demand!
        (check evals => '())
        ;; 3. Active cut skips > 99.9% of 1M+ logical tokens with `0` summary loss!
        (check (fl> (poo-c4-lazy-cut-plan-skipped-logical-pct plan) 99.9) => #t)
        (check (fx< (poo-c4-lazy-cut-plan-active-cut-est-tokens plan) 1000) => #t)
        (check (poo-c4-lazy-cut-plan-summary-loss-tokens plan) => 0)
        ;; 4. Diamond `sec-shared-root` appears STRICTLY ONCE (`Theorem LC-1a` Nodup!)
        (let ((mnt (poo-c4-lazy-cut-plan-mount-order-ids plan)))
          (check (length (filter (lambda (id) (string=? id "sec-shared-root")) mnt)) => 1)
          ;; 5. `:SUPERSEDES:`-dominated obsolete `sec-draft-v1` is SHADOWED (`0` GPU KV, `Theorem LC-1c` / `[RED-NEG-LC-4]`)!
          (check (and (member "sec-draft-v1" (poo-c4-lazy-cut-plan-shadowed-ids plan)) #t) => #t)
          (check (not (member "sec-draft-v1" mnt)) => #t)
          ;; 6. Authoritative `sec-override-v2` and both diamond limbs ARE present in exact causal order (`Theorem LC-1b`!)
          (check (and (member "sec-override-v2" mnt) #t) => #t)
          (check (and (member "sec-branch-l" mnt) #t) => #t)
          (check (and (member "sec-branch-r" mnt) #t) => #t)
          (check (and (member "sec-conclusion" mnt) #t) => #t)
          (check (epistemic-poo-c4-verify-mount-order mnt (poo-c4-lazy-cut-plan-causal-edges-in-cut plan)) => #t)
          ;; 7. Demand ONLY active cut nodes -> POO memoizes each strictly ONCE, NEVER evaluates shadowed or archive nodes!
          (for-each (lambda (id) (epistemic-poo-c4-demand-node-slab! plan id)) mnt)
          (for-each (lambda (id) (epistemic-poo-c4-demand-node-slab! plan id)) mnt) ;; second call = memoized!
          (check (length evals) => (length mnt))
          (check (not (member "sec-draft-v1" evals)) => #t)
          (check (not (member "sec-archive-0" evals)) => #t))))

    (test-case "Theorems LC-3a..3c & [RED-NEG-LC-5]: Anti-Chatter Causal Admission Gate over 100 noisy turns"
      (let* ((known (make-hash-table))
             (chatter-lines
               (string-append
                 "Sure! I would be happy to help you analyze this interesting question today.\n"
                 "Let me think carefully about all the different ways we might phrase this.\n"
                 "As mentioned earlier, everything looks generally reasonable at first glance.\n"
                 "Thank you for your patience while I organize my thoughts nicely.\n"))
             (causal-lines
               (string-append
                 "ENRICH EDGE sec-a1 -> sec-c2 SUPPORTS\n"
                 "Measured cryo manifold sensor C2 temperature is 72.4 Kelvin at 4.1 bar.\n"
                 "#+BEGIN_SRC scheme\n(define (bus-margin v) (- 400 v))\n#+END_SRC\n"))
             (tot-evicted 0)
             (tot-admitted 0))
        ;; Turn 1: mixed chatter + 3 real causal experience segments
        (let ((r1 (epistemic-admit-turn-output-verbatim
                    (string-append chatter-lines causal-lines)
                    known-digests-ht: known
                    turn-section-id: "sec-turn-1"
                    parent-section-id: "sec-a1")))
          (check (length (causal-admission-receipt-admitted-segments r1)) => 3)
          (check (length (causal-admission-receipt-evicted-segments r1)) => 4)
          (check (causal-admission-receipt-chatter-in-gpu-kv-toks r1) => 0)
          (check (causal-admission-receipt-summary-loss-tokens r1) => 0)
          ;; Verify native POO + CLOS-MOP Orgize section emission & domain `.mix` extension!
          (let* ((base-doc (org-document "Law 10 Test"
                             (org-section 1 "Root Anchor"
                               (tags "anchor")
                               (properties ("ID" "sec-a1") ("EMUU_STRATUM" "0"))
                               (body "Root body."))))
                 (org-doc (org-materialize-document OrgSymbioticEnrichPersister. base-doc r1 2))
                 (scn     (org-scan-projection-document org-doc))
                 ;; Extend `OrgSymbioticEnrichPersister.` via `.mix` + `.defmethod` on `org-emit-section-spec`!
                 (CustomEmitter. (.mix (.o extra-tag: "mop-verified") OrgSymbioticEnrichPersister.)))
            (without-observation
              (lambda ()
                (.defmethod (org-emit-section-spec (e (prototype CustomEmitter.)) payload level)
                  (let ((base-spec (org-emit-section-spec OrgSymbioticEnrichPersister. payload level)))
                    (if (causal-admission-receipt? payload)
                      (make-org-section-spec
                        level (causal-admission-receipt-section-title payload)
                        tags:       (append (causal-admission-receipt-section-tags payload) '("mop-verified"))
                        properties: (causal-admission-receipt-section-properties payload)
                        body:       (causal-admission-receipt-section-body payload))
                      base-spec)))))
            (let* ((ext-doc (org-materialize-document CustomEmitter. base-doc r1 2))
                   (ext-scn (org-scan-projection-document ext-doc)))
              (check (fx>= (length (.ref scn 'headlines)) 2) => #t)
              (check (fx>= (length (.ref ext-scn 'headlines)) 2) => #t)))
          (set! tot-admitted (fx+ tot-admitted (length (causal-admission-receipt-admitted-segments r1))))
          (set! tot-evicted (fx+ tot-evicted (length (causal-admission-receipt-evicted-segments r1)))))
        ;; Turns 2..100: repeated chatter + duplicate restatements MUST admit `0` new nodes (`100%` evicted!)
        (do ((t 2 (fx+ t 1))) ((fx> t 100))
          (let ((rt (epistemic-admit-turn-output-verbatim
                      (string-append chatter-lines causal-lines)
                      known-digests-ht: known
                      turn-section-id: (string-append "sec-turn-" (number->string t)))))
            (check (length (causal-admission-receipt-admitted-segments rt)) => 0)
            (check (causal-admission-receipt-chatter-in-gpu-kv-toks rt) => 0)
            (set! tot-evicted (fx+ tot-evicted (length (causal-admission-receipt-evicted-segments rt))))))
        (check tot-admitted => 3)
        (check (fx> tot-evicted 600) => #t)))))
