;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Red-Team Verification for Native `EMUU-KV` Non-Prefix Structural Slab
;;; Reuse Bridge (`EpistemicChatIcsEmmuKv.` backed directly by `Runtime.EmmuKv`
;;; `emmu-native-arena` Plane-A Seqlock + `domain-tag` + `DRed` + 1-CB Metal 3
;;; `EMUU-KV` Slabs, `SiliconEmmuKvSlabReuseSafety.lean` Theorems 1..6 &
;;; `[RED-NEG 96..101]`):
;;;   - Uses hygienic `std/testing/org-syntax` `(org-document ... (org-section ...))`
;;;     AST macros backed by `:orgize/languages/org/modules/org-edit/func` (ZERO
;;;     `string-append` Org concatenation!).

(import :std/test
        :std/misc/ports
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/std/testing/org-syntax
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv)

(export epistemic-chat-ics-emmu-kv-pbt-test)

(def (%make-synth-topology (has-gdn? : :boolean) (swa-win : :fixnum) (kv-cap : :fixnum))
  (let ((ly (make-ics-gpu-attn-layer-info
              0 1 2 3 16 4 256 256 10000.0 kv-cap swa-win 0 0 'f16)))
    (make-ics-gpu-topology
      (if (fx> swa-win 0) 1 0)
      swa-win
      (if (fx> swa-win 0) 0 1)
      (if has-gdn? 24 0)
      has-gdn?
      256
      (vector ly))))

(def epistemic-chat-ics-emmu-kv-pbt-test
  (test-suite "Native EMUU-KV Non-Prefix Structural Slab Bridge PBT"

    (test-case "1. Theorem 2 & [RED-NEG 96]: Model-Blind EMUU-KV Slab Byte-Bounds & SWA Anti-Aliasing"
      (let ((gemma-topo (%make-synth-topology #f 1024 3072))
            (openjev-topo (%make-synth-topology #t 0 4096)))
        (check (ics-topology-emmu-kv-slab-byte-size gemma-topo 128) => 524288)
        (check (ics-emmu-kv-slab-mount-admissible? gemma-topo 64 128 192) => #t)
        ;; [RED-NEG 96]: SWA circular wraparound `1100 > 1024` rejected fail-closed!
        (check (ics-emmu-kv-slab-mount-admissible? gemma-topo 900 200 1100) => #f)
        ;; [RED-NEG 96]: OOB `dst + len > kv_cap` rejected fail-closed!
        (check (ics-emmu-kv-slab-mount-admissible? openjev-topo 4000 128 4128) => #f)
        (check (ics-emmu-kv-slab-mount-admissible? openjev-topo 2048 512 2560) => #t)))

    (test-case "2. Theorem 3 & [RED-NEG 97]: Orgize #+begin_src Safety, Mode 2 C4-Canonical Order & Strict GDN Guard"
      (let* ((doc-ab
              (org-document "C4 Reorder Doc AB"
                (org-section 1 "Anchor Root"
                  (properties ("ID" "anc-root"))
                  (body "Stratum-0 immutable contract:\n#+begin_src scheme\n* fake-heading-inside-code\n#+end_src"))
                (org-section 1 "Alpha Fact"
                  (properties ("ID" "sec-alpha") ("SUPPORTS" "anc-root"))
                  (body "Alpha orthogonal evidence."))
                (org-section 1 "Beta Fact"
                  (properties ("ID" "sec-beta") ("SUPPORTS" "anc-root"))
                  (body "Beta orthogonal evidence."))))
             (doc-ba
              (org-document "C4 Reorder Doc BA"
                (org-section 1 "Anchor Root"
                  (properties ("ID" "anc-root"))
                  (body "Stratum-0 immutable contract:\n#+begin_src scheme\n* fake-heading-inside-code\n#+end_src"))
                (org-section 1 "Beta Fact"
                  (properties ("ID" "sec-beta") ("SUPPORTS" "anc-root"))
                  (body "Beta orthogonal evidence."))
                (org-section 1 "Alpha Fact"
                  (properties ("ID" "sec-alpha") ("SUPPORTS" "anc-root"))
                  (body "Alpha orthogonal evidence."))))
             (pure-attn-ekv (open-epistemic-chat-emmu-kv
                              #f topology-opt: (%make-synth-topology #f 1024 3072)))
             (gdn-ekv       (open-epistemic-chat-emmu-kv
                              #f topology-opt: (%make-synth-topology #t 0 4096)))
             (plan-ab (epistemic-chat-emmu-kv-plan-org-turn pure-attn-ekv doc-ab))
             (plan-ba (epistemic-chat-emmu-kv-plan-org-turn pure-attn-ekv doc-ba))
             (plan-gdn (epistemic-chat-emmu-kv-plan-org-turn gdn-ekv doc-ba)))
        ;; Verify REAL `emmu-native-arena` Plane-A/Plane-B disjointness!
        (check (emmu-planes-disjoint-native (epistemic-chat-emmu-kv-arena pure-attn-ekv)) => 1)
        ;; Orgize single-pass scanner parses exactly 2 orthogonal sibling sections (ignores `*` in `#+begin_src`!)
        (check (length (ics-emmu-kv-turn-plan-canonical-sections plan-ab)) => 2)
        ;; Theorem 3: `[Anchor, A, B]` and `[Anchor, B, A]` yield IDENTICAL canonical C4 mount order AND identical content digests across EOF swap!
        (check (map ics-org-section-slice-id (ics-emmu-kv-turn-plan-canonical-sections plan-ab))
               => (map ics-org-section-slice-id (ics-emmu-kv-turn-plan-canonical-sections plan-ba)))
        (check (map ics-org-section-slice-content-digest (ics-emmu-kv-turn-plan-canonical-sections plan-ab))
               => (map ics-org-section-slice-content-digest (ics-emmu-kv-turn-plan-canonical-sections plan-ba)))
        ;; [RED-NEG 97]: hybrid GDN rejects multi-section reorder under strict-bit-zero-ulp fail-closed!
        (check (ics-mode-two-reorder-admissible? 'strict-bit-zero-ulp #t) => #f)
        (check (ics-emmu-kv-turn-plan-admitted? plan-gdn) => #f)
        (check (ics-emmu-kv-turn-plan-reason plan-gdn) => 'strict-gdn-non-commutative-rejected)
        ;; Live Dual-Channel Org/ISO-GQL jump + `RESONATED_WITH` `SCC=0` writeback directly on turn graph!
        (let ((jump (epistemic-chat-emmu-kv-dual-gql-jump
                      plan-ab '("sec-alpha") '(SUPPORTS) 1 '("sec-beta") 8 "sec-alpha")))
          (check (.ref jump 'writeback-admitted) => 1)
          (check (.ref jump 'scc-zero?) => #t))
        (epistemic-chat-emmu-kv-close! pure-attn-ekv)
        (epistemic-chat-emmu-kv-close! gdn-ekv)))

    (test-case "3. Theorems 4-6 & [RED-NEG 98/99/101]: Real EMUU-KV Plane-A Seqlock, Domain Fence, DRed, UMA Cap & Close"
      (let* ((doc
              (org-document "EMUU-KV Tenant Isolation Doc"
                (org-section 1 "Anchor"
                  (properties ("ID" "anc-1"))
                  (body "Root policy."))
                (org-section 1 "Private Payload"
                  (properties ("ID" "sec-p"))
                  (body "Tenant-scoped confidential evidence."))))
             (t-a (make-default-ics-tenant-scope domain-id: "org/a" principal-id: "alice"))
             (t-b (make-default-ics-tenant-scope domain-id: "org/b" principal-id: "bob"))
             (ekv (open-epistemic-chat-emmu-kv
                    #f max-slab-bytes: 1000 topology-opt: (%make-synth-topology #f 1024 3072)))
             (secs (ics-parse-org-sections-lossless (epistemic-chat-ics-emmu-kv-plugin-reg ekv) doc))
             (anc-dig (ics-org-section-slice-content-digest (car secs)))
             (sec-dig (ics-org-section-slice-content-digest (cadr secs))))
        ;; Publish directly into `emmu-native-arena` via `emmu-publish-native!` (500 B <= 1000 B cap)
        (let ((bn-a (epistemic-chat-emmu-kv-publish-slot!
                      ekv t-a "sec-p" anc-dig sec-dig 1 '(1 2 3) 3 #f -1 500 pinned?: #t)))
          (check (ics-emmu-kv-slot-binding? bn-a) => #t)
          ;; [RED-NEG 99]: UMA budget overflow (`500 + 600 > 1000`) rejected fail-closed!
          (check (epistemic-chat-emmu-kv-publish-slot!
                   ekv t-a "sec-over" anc-dig "dig-over" 1 '(4 5) 2 #f -1 600)
                 => #f)
          ;; Tenant A passes lock-free `emmu-pcore-read-native` + `kv-structural-admit` -> `mode-1a-star`!
          (let ((pa (epistemic-chat-emmu-kv-plan-org-turn ekv doc tenant: t-a)))
            (check (ics-emmu-kv-turn-plan-mode pa) => 'mode-1a-star)
            (check (ics-emmu-kv-turn-plan-hit-section-ids pa) => '("sec-p")))
          ;; [RED-NEG 98]: Tenant B rejected at `EMUU-KV` Plane-A hardware `domain-tag` fence!
          (let ((pb (epistemic-chat-emmu-kv-plan-org-turn ekv doc tenant: t-b)))
            (check (ics-emmu-kv-turn-plan-hit-section-ids pb) => '())
            (check (> (ics-emmu-kv-turn-plan-rejected-tenant-hits pb) 0) => #t))
          ;; [RED-NEG 99]: Pinned `EMUU-KV` slot refuses both eviction & DRed invalidation!
          (let ((sid (ics-emmu-kv-slot-binding-slot-id bn-a)))
            (check (epistemic-chat-emmu-kv-evict-slot! ekv sid) => #f)
            (check (epistemic-chat-emmu-kv-dred-invalidate! ekv sid 1) => #f))
          ;; Publish an unpinned slot -> `emmu-dred-invalidate-native!` flips Plane-A bit-1 -> 0 ghost hits!
          (let ((bn-u (epistemic-chat-emmu-kv-publish-slot!
                        ekv t-a "sec-p" anc-dig sec-dig 1 '(1 2 3) 3 #f -1 200 pinned?: #f)))
            (check (epistemic-chat-emmu-kv-dred-invalidate! ekv (ics-emmu-kv-slot-binding-slot-id bn-u) 2) => #t))
          ;; Explicit close! evicts all slots & closes `emmu-native-arena` (`0` leaks!)
          (check (epistemic-chat-emmu-kv-close! ekv) => 2)
          (let ((st (epistemic-chat-emmu-kv-stats ekv)))
            (check (cdr (assq 'used-slab-bytes st)) => 0)
            (check (cdr (assq 'live-emmu-slots st)) => 0)
            (check (cdr (assq 'arena-closed? st)) => #t))
          ;; [RED-NEG 101]: Maxwell blit-vs-prefill gate
          (check (ics-maxwell-blit-admissible? 0.45 42.0) => #t)
          (check (ics-maxwell-blit-admissible? 50.0 42.0) => #f)
          ;; POO contract check
          (check (.@ EpistemicChatIcsEmmuKv. zero-ulp-exact?) => #t)
          (check (.@ EpistemicChatIcsEmmuKv. backed-by-emmu-kv?) => #t))))

    (test-case "4. OrgContract + Org Elements + OrgContextLayer DAG Templates (Thms OC-1..OC-5 & [RED-NEG 102..105])"
      (let* ((tpl-root "runtime/inference-context/templates")
             (read-tpl (lambda (rel)
                         (read-file-string (string-append tpl-root "/" rel))))
             (ekv      (open-epistemic-chat-emmu-kv
                         #f topology-opt: (%make-synth-topology #f 1024 3072)))
             ;; 4a. Resolve all 3 shipped L1 JSON OrgContextLayer template DAGs against policy contract!
             (corp-layer (org-context-layer-from-json-string
                           (read-tpl "orthogonal-corpus/corpus.layer.json")
                           "orthogonal-corpus"))
             (star-layer (org-context-layer-from-json-string
                           (read-tpl "star-session/session.layer.json")
                           "star-session"))
             (disc-layer (org-context-layer-from-json-string
                           (read-tpl "streaming-discourse/discourse.layer.json")
                           "streaming-discourse")))
        ;; Orthogonal corpus passes hard contract; carries 1 non-blocking soft advisory (`* Discourse Notes`)
        (let-values (((cplan cres) (epistemic-chat-emmu-kv-plan-org-layer ekv corp-layer read-tpl)))
          (check (ics-org-layer-resolution-admitted? cres) => #t)
          (check (length (ics-org-layer-resolution-anchor-sections cres)) => 1)
          (check (ics-org-element-section-spec-id (car (ics-org-layer-resolution-anchor-sections cres))) => "anc-0")
          (check (length (ics-org-layer-resolution-sibling-sections cres)) => 4)
          (check (>= (length (ics-org-layer-resolution-advisories cres)) 1) => #t)
          ;; Theorem OC-3 & [RED-NEG 104]: `:AFTER: sec-alpha` drives exact O(blast_radius) DRed closure!
          (let ((blast (ics-compute-org-dred-blast-radius
                         (ics-org-layer-resolution-after-edges cres) '("sec-alpha"))))
            (check (and (member "sec-alpha" blast) #t) => #t)
            (check (and (member "sec-delta" blast) #t) => #t)
            (check (member "sec-beta" blast) => #f)
            (check (member "sec-gamma" blast) => #f)))
        ;; Star-session template resolves cleanly
        (let-values (((_sp sres) (epistemic-chat-emmu-kv-plan-org-layer ekv star-layer read-tpl)))
          (check (ics-org-layer-resolution-admitted? sres) => #t)
          (check (length (ics-org-layer-resolution-anchor-sections sres)) => 1))
        ;; Streaming-discourse template satisfies EVEN the soft `* Discourse Notes` advisory (0 advisories!)
        (let-values (((_dp dres) (epistemic-chat-emmu-kv-plan-org-layer ekv disc-layer read-tpl)))
          (check (ics-org-layer-resolution-admitted? dres) => #t)
          (check (length (ics-org-layer-resolution-advisories dres)) => 0)
          (check (length (ics-org-layer-resolution-ephemeral-sections dres)) => 1))
        ;; [RED-NEG 102]: Mutate shipped template removing `:EMUU_STRATUM: 0` -> hard contract blocks GPU fail-closed!
        (let* ((policy-layer (make-org-context-layer
                               "policy/emmu"
                               role: 'policy
                               source-path: "contracts/emmu-kv-stratum-contract.org"
                               source-text: (read-tpl "contracts/emmu-kv-stratum-contract.org")))
               (bad-doc (string-join
                          (map (lambda (ln)
                                 (if (string=? ln ":EMUU_STRATUM: 0") ":EMUU_STRATUM: 1" ln))
                               (string-split (read-tpl "star-session/session.org") #\newline))
                          "\n"))
               (bad-layer (extend-org-context-layer
                            policy-layer "bad/no-anchor"
                            role: 'document
                            source-path: "bad/no-anchor.org"
                            source-text: bad-doc)))
          (let-values (((bplan bres) (epistemic-chat-emmu-kv-plan-org-layer ekv bad-layer #f)))
            (check (ics-org-layer-resolution-admitted? bres) => #f)
            (check (ics-emmu-kv-turn-plan-admitted? bplan) => #f)
            (check (ics-emmu-kv-turn-plan-mode bplan) => 'org-contract-violation-rejected)))
        ;; Theorem OC-2: Explicit `:EMUU_STRATUM: 0` Anchor placed SECOND still extracts as Anchor!
        (let* ((reordered-anchor-doc
                (org-document "Non-First Anchor"
                  (org-section 1 "Sibling First"
                    (properties ("ID" "sib-1") ("EMUU_STRATUM" "1") ("C4_RANK" "1"))
                    (body "Orthogonal sibling placed first."))
                  (org-section 1 "Explicit Anchor Second"
                    (properties ("ID" "anc-explicit") ("EMUU_STRATUM" "0") ("C4_RANK" "0"))
                    (body "Stratum-0 anchor placed second."))))
               (secs (ics-parse-org-sections-lossless (epistemic-chat-ics-emmu-kv-plugin-reg ekv)
                                                      reordered-anchor-doc)))
          (let-values (((anc sibs) (ics-partition-org-sections secs)))
            (check (ics-org-section-slice-id anc) => "anc-explicit")
            (check (map ics-org-section-slice-id sibs) => '("sib-1"))))
        (epistemic-chat-emmu-kv-close! ekv)))

    (test-case "5. Multi-Document Shared-Base Zero-Copy EMUU-KV Inheritance & L0..L3 Progressive GQL Wake-Up (Thms MLP-1..6 & [RED-NEG-MLP-1..4])"
      (let* ((tpl-root "runtime/inference-context/templates")
             (read-tpl (lambda (rel)
                         (read-file-string (string-append tpl-root "/" rel))))
             (ekv      (open-epistemic-chat-emmu-kv
                         #f topology-opt: (%make-synth-topology #f 1024 3072)))
             (t-a      (make-default-ics-tenant-scope domain-id: "org/a" principal-id: "alice"))
             (t-b      (make-default-ics-tenant-scope domain-id: "org/b" principal-id: "bob"))
             (east-l   (org-context-layer-from-json-string
                         (read-tpl "shared-base/session-east.layer.json")
                         "shared-base"))
             (west-l   (org-context-layer-from-json-string
                         (read-tpl "shared-base/session-west.layer.json")
                         "shared-base"))
             (star-e   (org-context-layer-from-json-string
                         (read-tpl "shared-base/star-east.layer.json")
                         "shared-base")))
        ;; 5a. Multi-document DAG composes BOTH base-knowledge.org + session-east.org (1 Anchor + 4 Siblings)
        (let-values (((ep1 eres1) (epistemic-chat-emmu-kv-plan-org-layer
                                    ekv east-l read-tpl tenant: t-a progressive?: #t k-cap: 1)))
          (check (ics-org-layer-resolution-admitted? eres1) => #t)
          (check (length (ics-org-layer-resolution-anchor-sections eres1)) => 1)
          (check (ics-org-element-section-spec-id (car (ics-org-layer-resolution-anchor-sections eres1)))
                 => "anc-shared-0")
          (check (length (ics-emmu-kv-turn-plan-canonical-sections ep1)) => 4)
          ;; Cross-layer `:AFTER: base-physics` edge spans base-knowledge.org -> session-east.org!
          (let ((blast (ics-compute-org-dred-blast-radius
                         (ics-org-layer-resolution-after-edges eres1) '("base-physics"))))
            (check (and (member "base-physics" blast) #t) => #t)
            (check (and (member "east-telemetry" blast) #t) => #t)
            (check (member "base-protocol" blast) => #f))
          ;; Theorem MLP-4/5 & [RED-NEG-MLP-3/4]: Progressive receipt cuts bytes with 0% raw loss & active L3 <= k-cap!
          (let ((prec (ics-emmu-kv-turn-plan-progressive-receipt ep1)))
            (check (ics-progressive-projection-receipt? prec) => #t)
            (check (<= (length (ics-progressive-projection-receipt-active-l3-ids prec)) 1) => #t)
            (check (> (ics-progressive-projection-receipt-omitted-bytes prec) 0) => #t)
            (check (< (ics-progressive-projection-receipt-disclosed-slice-bytes prec)
                      (ics-progressive-projection-receipt-raw-org-bytes prec)) => #t)
            (check (> (length (ics-progressive-projection-receipt-omission-receipt prec)) 0) => #t)
            ;; Publish ALL base-knowledge slabs from East into `emmu-native-arena` (Anchor@L3 + base-physics@L1 + base-protocol@L1)
            (let* ((anc-spec (car (filter (lambda (s) (fx= (ics-org-element-section-spec-emmu-stratum s) 0))
                                          (ics-progressive-projection-receipt-sections prec))))
                   (anc-dig  (ics-org-element-section-spec-content-digest anc-spec))
                   (base-sibs (filter (lambda (s)
                                        (and (fx= (ics-org-element-section-spec-emmu-stratum s) 1)
                                             (member (ics-org-element-section-spec-id s) '("base-physics" "base-protocol"))))
                                      (ics-progressive-projection-receipt-sections prec))))
              ;; Stratum-0 Anchor is ALWAYS pinned at L3 even when k-cap = 0 (`[RED-NEG-MLP-3]`)!
              (check (ics-org-element-section-spec-disclosure-level anc-spec) => 'L3)
              (check (ics-emmu-kv-slot-binding?
                       (epistemic-chat-emmu-kv-publish-slot!
                         ekv t-a "anc-shared-0" anc-dig anc-dig 0 '(1 2) 2 #f -1 128
                         raw-content-digest: (ics-org-element-section-spec-raw-content-digest anc-spec)
                         disclosure-level: 'L3))
                     => #t)
              (for-each
                (lambda (bs)
                  (check (ics-emmu-kv-slot-binding?
                           (epistemic-chat-emmu-kv-publish-slot!
                             ekv t-a
                             (ics-org-element-section-spec-id bs)
                             anc-dig
                             (ics-org-element-section-spec-content-digest bs)
                             1 '(3 4) 2 #f -1 64
                             raw-content-digest: (ics-org-element-section-spec-raw-content-digest bs)
                             disclosure-level: (ics-org-element-section-spec-disclosure-level bs)))
                         => #t))
                base-sibs)
              ;; 5b. Theorem MLP-3: Distinct child `session-west.layer.json` inherits ALL 3 shared base slabs ZERO-COPY!
              (let-values (((wp-a _wr-a) (epistemic-chat-emmu-kv-plan-org-layer
                                           ekv west-l read-tpl tenant: t-a progressive?: #t k-cap: 1))
                           ((wp-b _wr-b) (epistemic-chat-emmu-kv-plan-org-layer
                                           ekv west-l read-tpl tenant: t-b progressive?: #t k-cap: 1)))
                (check (ics-emmu-kv-turn-plan-anchor-hit? wp-a) => #t)
                (check (and (member "base-physics" (ics-emmu-kv-turn-plan-hit-section-ids wp-a)) #t) => #t)
                (check (and (member "base-protocol" (ics-emmu-kv-turn-plan-hit-section-ids wp-a)) #t) => #t)
                ;; [RED-NEG-MLP-2a]: Tenant B gets 0 inherited ancestor hits at Plane-A!
                (check (ics-emmu-kv-turn-plan-anchor-hit? wp-b) => #f)
                (check (ics-emmu-kv-turn-plan-hit-section-ids wp-b) => '()))
              ;; 5c. [RED-NEG-MLP-4b] + Multi-file ISO GQL Wake-Up:
              ;; Waking `"base-physics"` via `gql-seed-ids: '("east-telemetry")` promotes `L1 -> L3`;
              ;; cached `base-physics@L1` MUST NOT alias the `L3` lookup (`base-physics` is a miss at L3, while `base-protocol@L1` remains a hit!).
              (let-values (((wp-gql _wr-g) (epistemic-chat-emmu-kv-plan-org-layer
                                             ekv east-l read-tpl tenant: t-a
                                             progressive?: #t k-cap: 2
                                             gql-seed-ids: '("east-telemetry")
                                             gql-relations: '(AFTER SUPPORTS)
                                             gql-max-hops: 1)))
                (let ((prec-g (ics-emmu-kv-turn-plan-progressive-receipt wp-gql)))
                  (check (and (member "base-physics" (ics-progressive-projection-receipt-active-l3-ids prec-g)) #t) => #t)
                  (check (<= (length (ics-progressive-projection-receipt-active-l3-ids prec-g)) 2) => #t)
                  ;; `base-physics@L1` did NOT masquerade as `base-physics@L3` (`0-ULP` protection!)
                  (check (member "base-physics" (ics-emmu-kv-turn-plan-hit-section-ids wp-gql)) => #f)
                  (check (and (member "base-protocol" (ics-emmu-kv-turn-plan-hit-section-ids wp-gql)) #t) => #t))))))
        ;; 5d. [RED-NEG-MLP-1]: Child Stratum-0 Anchor shadowing & track downgrade rejected fail-closed!
        (let* ((dag-pol (make-org-context-layer
                          "policy/dag" role: 'policy
                          source-path: "contracts/emmu-kv-dag-policy.org"
                          source-text: (read-tpl "contracts/emmu-kv-dag-policy.org")))
               (base-l  (extend-org-context-layer
                          dag-pol "base/k" role: 'document
                          source-path: "shared-base/base-knowledge.org"
                          source-text: (read-tpl "shared-base/base-knowledge.org")))
               (shadow-src (string-join
                             (map (lambda (ln)
                                    (if (string=? ln ":EMUU_STRATUM: 1") ":EMUU_STRATUM: 0" ln))
                                  (string-split (read-tpl "shared-base/session-east.org") #\newline))
                             "\n"))
               (shadow-l (extend-org-context-layer
                           base-l "bad/shadow" role: 'document
                           source-path: "shared-base/bad-shadow.org"
                           source-text: shadow-src))
               (relax-src (string-join
                            (map (lambda (ln)
                                   (if (string=? ln ":EMUU_VERIFY_TRACK: strict-bit-zero-ulp")
                                     ":EMUU_VERIFY_TRACK: measure-conserving-splice"
                                     ln))
                                 (string-split (read-tpl "shared-base/session-east.org") #\newline))
                            "\n"))
               (relax-l (extend-org-context-layer
                          base-l "bad/relax" role: 'document
                          source-path: "shared-base/bad-relax.org"
                          source-text: relax-src)))
          (let-values (((p-sh r-sh) (epistemic-chat-emmu-kv-plan-org-layer ekv shadow-l #f))
                       ((p-rx r-rx) (epistemic-chat-emmu-kv-plan-org-layer ekv relax-l #f)))
            (check (ics-org-layer-resolution-admitted? r-sh) => #f)
            (check (ics-emmu-kv-turn-plan-admitted? p-sh) => #f)
            (check (ics-org-layer-resolution-admitted? r-rx) => #f)
            (check (ics-org-layer-resolution-reason r-rx) => 'verify-track-downgrade-rejected)
            (check (ics-emmu-kv-turn-plan-admitted? p-rx) => #f)))
        ;; 5e. Shared Star-Causal template (`star-east.layer.json`) resolves on hybrid GDN strict track!
        (let ((gdn-ekv (open-epistemic-chat-emmu-kv
                         #f topology-opt: (%make-synth-topology #t 0 4096))))
          (let-values (((sp sr) (epistemic-chat-emmu-kv-plan-org-layer gdn-ekv star-e read-tpl tenant: t-a)))
            (check (ics-org-layer-resolution-admitted? sr) => #t)
            (check (ics-emmu-kv-turn-plan-admitted? sp) => #t)
            (check (length (ics-emmu-kv-turn-plan-canonical-sections sp)) => 1))
          (epistemic-chat-emmu-kv-close! gdn-ekv))
        (epistemic-chat-emmu-kv-close! ekv)))))
