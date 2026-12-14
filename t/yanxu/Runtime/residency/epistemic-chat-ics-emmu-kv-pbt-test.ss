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
        (epistemic-chat-emmu-kv-close! ekv)))))
