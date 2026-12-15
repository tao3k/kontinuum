;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Adversarial PBT for `OrgContext` Core x `Org-Babel` (`#+NAME:`,
;;; `#+TBLNAME:`, `#+BEGIN_SRC`, `:var`, `:noweb` `<<ref>>`, `#+CALL:`, `#+RESULTS:`) x
;;; `ISO GQL` Four-Tier Lossless Compression (`L0 / L1 / L2 / L3`) x Unified `O(blast_radius)`
;;; Babel `DRed` x `CertifiedSuper32` Anchors x Orgize Parser-Verified `#+RESULTS:` Upsert
;;; (`OrgBabelGqlLosslessCompressionSafety.lean` OB-1a..4b & `[RED-NEG-OB-1..4]`).

(import :std/test
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-contains)
        (only-in :std/sync/atomic atomic-box-ref memory-order)
        (only-in :clan/poo/object .@)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-graph
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compressor
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv
        :tao3k/kontinuum/runtime/residency/holographic-corouting-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-org-gql-mcone
        :tao3k/kontinuum/runtime/residency/epistemic-chat-org-babel-gql)

(export org-babel-gql-lossless-compression-pbt-test)

(def (%repeat-lines (line : :string) (n : :fixnum)) => :string
  (let ((os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (display line os) (newline os))
    (get-output-string os)))

(def (%build-babel-corpus (cal-voltage : :string := "340 Volts")) => :string
  (let ((verbose-py (%repeat-lines "    acc += (idx * 0.0173) - (idx * 0.0041)  # calibrated finite-element sweep" 14))
        (verbose-orth (%repeat-lines "    grid[k] = (grid[k - 1] * 0.9912) + 0.0088  # unrelated archive simulation" 18)))
    (string-append
      "* System Anchor\n"
      ":PROPERTIES:\n:ID: anchor-root\n:EMUU_STRATUM: 0\n:C4_RANK: 0\n:END:\n"
      "Canonical reactor verification policy. Preserve exact verified Babel results.\n\n"

      "* Calibration Solver\n"
      ":PROPERTIES:\n:ID: cal-sec\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\n"
      "#+NAME: plasma-calibration\n"
      "#+BEGIN_SRC python\n"
      "def solve_chamber_envelope(samples):\n"
      "    acc = 0.0\n"
      "    for idx in range(len(samples)):\n"
      verbose-py
      "    return acc\n"
      "#+END_SRC\n\n"
      "#+RESULTS: plasma-calibration\n"
      ":RESULTS:\n"
      "Verified envelope: " cal-voltage ", 14.5 mg/s xenon, 0.18 Tesla.\n"
      ":END:\n\n"

      "* Noweb Math Kernel\n"
      ":PROPERTIES:\n:ID: noweb-sec\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\n"
      "#+NAME: noweb-kernel\n"
      "#+BEGIN_SRC scheme\n"
      "(define (thrust-gain v m) (* v m 0.92))\n"
      "#+END_SRC\n\n"

      "* Pending Unmaterialized Calc\n"
      ":PROPERTIES:\n:ID: pending-sec\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\n"
      "#+NAME: pending-calc\n"
      "#+BEGIN_SRC scheme\n"
      "(define safety-margin-kw 18.4)\n"
      "#+END_SRC\n\n"

      "* Sensor Table\n"
      ":PROPERTIES:\n:ID: table-sec\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\n"
      "#+TBLNAME: reactor-table\n"
      "| channel | nominal |\n"
      "|---------+---------|\n"
      "| coil-b  | 0.18 T  |\n\n"

      "* Target Synthesis Report\n"
      ":PROPERTIES:\n:ID: target-synthesis\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:END:\n"
      "#+NAME: final-audit\n"
      "#+BEGIN_SRC scheme :var cal=plasma-calibration :var p=pending-calc :var tbl=reactor-table :noweb yes\n"
      "<<noweb-kernel>>\n"
      "(audit-report cal p tbl)\n"
      "#+END_SRC\n\n"

      "* Orthogonal Archive A\n"
      ":PROPERTIES:\n:ID: orth-a\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\n"
      "#+NAME: archive-sim-a\n"
      "#+BEGIN_SRC python\n"
      "def simulate_archive_a(grid):\n"
      verbose-orth
      "    return grid\n"
      "#+END_SRC\n\n"
      "#+RESULTS: archive-sim-a\n"
      ":RESULTS:\n"
      "Archive A converged: 0.42.\n"
      ":END:\n\n"

      "* Orthogonal Archive B\n"
      ":PROPERTIES:\n:ID: orth-b\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\n"
      "#+NAME: archive-sim-b\n"
      "#+BEGIN_SRC python\n"
      "def simulate_archive_b(grid):\n"
      verbose-orth
      "    return grid\n"
      "#+END_SRC\n\n"
      "#+RESULTS: archive-sim-b\n"
      ":RESULTS:\n"
      "Archive B converged: 0.84.\n"
      ":END:\n")))

(def org-babel-gql-lossless-compression-pbt-test
  (test-suite "OrgContext Core x Org-Babel x ISO GQL Lossless Compression PBT"

    (test-case "OB-1a..1d & OB-3a/3b: Four-tier L0/L1/L2/L3 lossless compression, Noweb/unmaterialized L3 pin, L2 verbatim results, Super32 anchors & tier non-aliasing"
      (let* ((doc   (%build-babel-corpus))
             (scn   (org-scan-projection-document doc))
             (specs (ics-extract-org-element-sections-from-scanned scn "test/babel.org"))
             (cut   ((.@ OrgGqlJumpMaterializer. parse-org-document) "test/babel.org" 1 doc))
             (eg    ((.@ OrgGqlJumpMaterializer. build-org-element-graph) 'pbt/babel (list cut) #t))
             (crec  (ics-compress-org-babel-gql
                      eg (list (cons "test/babel.org" scn)) specs
                      gql-seed-ids: '("target-synthesis")
                      gql-max-hops: 2
                      prefer-l0-outside?: #f))
             (pspecs (ics-babel-gql-compression-receipt-projected-specs crec))
             (find-s (lambda (id) (find (lambda (s) (string=? (ics-org-element-section-spec-id s) id)) pspecs)))
             (cal-s  (find-s "cal-sec"))
             (cal-raw (find (lambda (s) (string=? (ics-org-element-section-spec-id s) "cal-sec")) specs))
             (orth-s (find-s "orth-a")))
        (check (ics-babel-gql-compression-receipt-admitted? crec) => #t)
        (check (ics-babel-gql-compression-receipt-extra-llm-calls crec) => 0)
        ;; OB-1a/1b: Anchor, direct target, BABEL_NOWEB provider, AND unmaterialized :var provider (`[RED-NEG-OB-2]`) MUST be L3!
        (check (and (member "anchor-root" (ics-babel-gql-compression-receipt-l3-ids crec)) #t) => #t)
        (check (and (member "target-synthesis" (ics-babel-gql-compression-receipt-l3-ids crec)) #t) => #t)
        (check (and (member "noweb-sec" (ics-babel-gql-compression-receipt-l3-ids crec)) #t) => #t)
        (check (and (member "pending-sec" (ics-babel-gql-compression-receipt-l3-ids crec)) #t) => #t)
        ;; OB-1c: Materialized `:var` provider (`cal-sec`) folded at L2 while preserving 100% verbatim `#+RESULTS:`!
        (check (and (member "cal-sec" (ics-babel-gql-compression-receipt-l2-babel-folded-ids crec)) #t) => #t)
        (check (and (string-contains (ics-org-element-section-spec-raw-text cal-s) "340 Volts, 14.5 mg/s xenon, 0.18 Tesla") #t) => #t)
        (check (and (string-contains (ics-org-element-section-spec-raw-text cal-s) "folded-L2") #t) => #t)
        (check (not (string-contains (ics-org-element-section-spec-raw-text cal-s) "finite-element sweep")) => #t)
        ;; Non-cone orthogonal sections collapse to L1 with Babel manifest & GQL drill pointer!
        (check (and (member "orth-a" (ics-babel-gql-compression-receipt-l1-stub-ids crec)) #t) => #t)
        (check (and (member "orth-b" (ics-babel-gql-compression-receipt-l1-stub-ids crec)) #t) => #t)
        (check (and (string-contains (ics-org-element-section-spec-raw-text orth-s) "BABEL: archive-sim-a(python") #t) => #t)
        ;; OB-1d: Strict monotone lossless compression (`> 2.0x`, zero LLM calls)
        (check (< (ics-babel-gql-compression-receipt-compressed-bytes crec)
                  (ics-babel-gql-compression-receipt-raw-bytes crec)) => #t)
        (check (> (ics-babel-gql-compression-receipt-compression-ratio-x crec) 2.0) => #t)
        ;; OB-3a: `super32-anchor-ids` covers EVERY L3 AND L2 section!
        (check (and (member "cal-sec" (ics-babel-gql-compression-receipt-super32-anchor-ids crec)) #t) => #t)
        (check (and (member "target-synthesis" (ics-babel-gql-compression-receipt-super32-anchor-ids crec)) #t) => #t)
        (check (not (member "orth-a" (ics-babel-gql-compression-receipt-super32-anchor-ids crec))) => #t)
        ;; OB-3b & [RED-NEG-OB-4]: L2 folded digest != L3 raw digest, while immutable `raw-content-digest` matches!
        (check (not (string=? (ics-org-element-section-spec-content-digest cal-s)
                              (ics-org-element-section-spec-content-digest cal-raw))) => #t)
        (check (string=? (ics-org-element-section-spec-raw-content-digest cal-s)
                         (ics-org-element-section-spec-raw-content-digest cal-raw)) => #t)
        ;; Unified Babel causal edges drive M-Cone antichain stratification (`cal-sec/noweb-sec` Wave 0 < `target-synthesis` Wave 1)!
        (let-values (((ok? _why waves)
                      (org-gql-stratify-antichain-waves
                        (map ics-org-element-spec->section-slice
                             (filter (lambda (s) (not (fx= (ics-org-element-section-spec-emmu-stratum s) 0))) pspecs)))))
          (check ok? => #t)
          (check (fx>= (length waves) 2) => #t)
          (check (and (member "cal-sec" (map ics-org-section-slice-id (car waves))) #t) => #t)
          (check (and (member "target-synthesis" (map ics-org-section-slice-id (cadr waves))) #t) => #t))))

    (test-case "OB-2a..2c & [RED-NEG-OB-1, 3]: Unified Babel DRed catches :var dependents while preserving orthogonal slabs & cyclic Noweb fails closed"
      (let* ((doc    (%build-babel-corpus))
             (scn    (org-scan-projection-document doc))
             (specs  (ics-extract-org-element-sections-from-scanned scn "test/dred.org"))
             (bgraph (ics-extract-org-babel-graph (list (cons "test/dred.org" scn)) specs))
             (blast  (ics-babel-compute-dred-blast-radius bgraph '("cal-sec"))))
        (check (ics-org-babel-graph-admitted? bgraph) => #t)
        ;; OB-2a/2b: editing `cal-sec` invalidates `cal-sec` + `target-synthesis` via BABEL_VAR, NOT `orth-a`/`orth-b`!
        (check (and (member "cal-sec" blast) #t) => #t)
        (check (and (member "target-synthesis" blast) #t) => #t)
        (check (not (member "orth-a" blast)) => #t)
        (check (not (member "orth-b" blast)) => #t))
      ;; [RED-NEG-OB-1]: Cyclic `<<noweb>>` across two sections MUST fail closed (`SCC != 0`)!
      (let* ((cyc-doc
              (string-append
                "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nRoot.\n\n"
                "* Cycle A\n:PROPERTIES:\n:ID: cyc-a\n:EMUU_STRATUM: 1\n:END:\n"
                "#+NAME: blk-a\n#+BEGIN_SRC scheme :noweb yes\n<<blk-b>>\n#+END_SRC\n\n"
                "* Cycle B\n:PROPERTIES:\n:ID: cyc-b\n:EMUU_STRATUM: 1\n:END:\n"
                "#+NAME: blk-b\n#+BEGIN_SRC scheme :noweb yes\n<<blk-a>>\n#+END_SRC\n"))
             (scn    (org-scan-projection-document cyc-doc))
             (specs  (ics-extract-org-element-sections-from-scanned scn "test/cyc.org"))
             (bgraph (ics-extract-org-babel-graph (list (cons "test/cyc.org" scn)) specs)))
        (check (ics-org-babel-graph-admitted? bgraph) => #f)
        (check (ics-org-babel-graph-reason bgraph) => 'org-babel-causal-cycle-rejected))
      ;; Strict unresolved `:var` reference fails closed!
      (let* ((bad-doc
              (string-append
                "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nRoot.\n\n"
                "* Broken Ref\n:PROPERTIES:\n:ID: brk\n:EMUU_STRATUM: 1\n:END:\n"
                "#+NAME: c1\n#+BEGIN_SRC python :var x=nonexistent-block\nreturn x\n#+END_SRC\n"))
             (scn    (org-scan-projection-document bad-doc))
             (specs  (ics-extract-org-element-sections-from-scanned scn "test/bad.org"))
             (bgraph (ics-extract-org-babel-graph (list (cons "test/bad.org" scn)) specs strict-refs?: #t)))
        (check (ics-org-babel-graph-admitted? bgraph) => #f)
        (check (ics-org-babel-graph-reason bgraph) => 'unresolved-babel-ref-rejected)))

    (test-case "OB-4a/4b: Orgize parser-verified #+RESULTS: upsert preserves sourceDigest and blocks cross-tenant Babel refs & upserts"
      (let* ((doc    (%build-babel-corpus))
             (scn0   (org-scan-projection-document doc))
             (specs0 (ics-extract-org-element-sections-from-scanned scn0 "test/up.org"))
             (bg0    (ics-extract-org-babel-graph (list (cons "test/up.org" scn0)) specs0))
             (p0     (cdr (assoc "pending-calc" (ics-org-babel-graph-blocks-by-name bg0)))))
        (check (ics-org-babel-block-has-results? p0) => #f)
        ;; Cross-tenant upsert rejected fail-closed (`OB-4b`)
        (let-values (((ok-x why-x _u)
                      (ics-org-babel-upsert-results-certified
                        doc "pending-calc" "18.4 kW"
                        owner-tenant: "tenant-alpha" caller-tenant: "tenant-beta")))
          (check ok-x => #f)
          (check why-x => 'cross-tenant-babel-upsert-rejected))
        ;; Authorized Orgize upsert updates `#+RESULTS:` while preserving `source-digest` (`OB-4a`)!
        (let-values (((ok-u why-u doc1)
                      (ics-org-babel-upsert-results-certified
                        doc "pending-calc" "Verified safety margin: 18.4 kW"
                        owner-tenant: "tenant-alpha" caller-tenant: "tenant-alpha")))
          (check ok-u => #t)
          (check why-u => 'babel-results-upserted)
          (let* ((scn1   (org-scan-projection-document doc1))
                 (specs1 (ics-extract-org-element-sections-from-scanned scn1 "test/up.org"))
                 (bg1    (ics-extract-org-babel-graph (list (cons "test/up.org" scn1)) specs1))
                 (p1     (cdr (assoc "pending-calc" (ics-org-babel-graph-blocks-by-name bg1)))))
            (check (ics-org-babel-block-has-results? p1) => #t)
            (check (string=? (ics-org-babel-block-source-digest p1)
                             (ics-org-babel-block-source-digest p0)) => #t)
            (check (and (string-contains (ics-org-babel-block-results-text p1) "18.4 kW") #t) => #t))))
      ;; Cross-tenant `:var` edge fails closed (`OB-4b`)!
      (let* ((xt-doc
              (string-append
                "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nRoot.\n\n"
                "* Tenant Alpha Src\n:PROPERTIES:\n:ID: s-a\n:EMUU_STRATUM: 1\n:TENANT_DOMAIN: alpha\n:END:\n"
                "#+NAME: secret-a\n#+BEGIN_SRC scheme\n42\n#+END_SRC\n\n"
                "* Tenant Beta Consumer\n:PROPERTIES:\n:ID: s-b\n:EMUU_STRATUM: 1\n:TENANT_DOMAIN: beta\n:END:\n"
                "#+NAME: leak-b\n#+BEGIN_SRC scheme :var s=secret-a\ns\n#+END_SRC\n"))
             (scn    (org-scan-projection-document xt-doc))
             (specs  (ics-extract-org-element-sections-from-scanned scn "test/xt.org"))
             (bgraph (ics-extract-org-babel-graph (list (cons "test/xt.org" scn)) specs)))
        (check (ics-org-babel-graph-admitted? bgraph) => #f)
        (check (ics-org-babel-graph-reason bgraph) => 'cross-tenant-babel-ref-rejected)))

    (test-case "Live Residency Bridge: epistemic-chat-org-babel-gql-dred-sync! invalidates EMUU-KV + Plane-0 holograms across BABEL_VAR blast cone only"
      (let* ((ekv    (open-epistemic-chat-emmu-kv #f arena-capacity: 32))
             (hbr    (open-holographic-corouting-bridge
                       ekv-opt: ekv model-fingerprint: 4242))
             (ten    (make-default-ics-tenant-scope))
             (doc0   (%build-babel-corpus "340 Volts"))
             (scn0   (org-scan-projection-document doc0))
             (specs0 (ics-extract-org-element-sections-from-scanned scn0 "test/live.org"))
             (doc1   (%build-babel-corpus "355 Volts"))
             (scn1   (org-scan-projection-document doc1))
             (specs1 (ics-extract-org-element-sections-from-scanned scn1 "test/live.org"))
             (bg1    (ics-extract-org-babel-graph (list (cons "test/live.org" scn1)) specs1))
             (anc-d  (ics-org-element-section-spec-content-digest (car specs0))))
        (dynamic-wind
          void
          (lambda ()
            ;; Register Turn-0 EMUU-KV slabs + Plane-0 holograms for `cal-sec`, `target-synthesis`, and `orth-a`.
            (for-each
              (lambda (sid)
                (let ((sp (find (lambda (s) (string=? (ics-org-element-section-spec-id s) sid)) specs0)))
                  (epistemic-chat-emmu-kv-publish-slot!
                    ekv ten sid anc-d (ics-org-element-section-spec-content-digest sp)
                    2 '(1 2 3) 3 #f -1 64
                    raw-content-digest: (ics-org-element-section-spec-raw-content-digest sp)
                    disclosure-level: 'L3)
                  (holographic-bridge-distill-turn!
                    hbr
                    (list (list sid anc-d (ics-org-element-section-spec-content-digest sp)
                                (ics-org-element-section-spec-raw-content-digest sp) '(0)))
                    tenant: ten caller-cert: ArgmaxInvariantCert.
                    observed-coords-override: '((0 . 3) (1 . 7)))))
              '("cal-sec" "target-synthesis" "orth-a"))
            ;; Edit `cal-sec` (`340 Volts -> 355 Volts`) and sync unified Babel `DRed`!
            (let-values (((blast h-inv)
                          (epistemic-chat-org-babel-gql-dred-sync!
                            ekv bg1 specs1 ten holo-bridge-opt: hbr)))
              (check (and (member "cal-sec" blast) #t) => #t)
              (check (and (member "target-synthesis" blast) #t) => #t)
              (check (not (member "orth-a" blast)) => #t)
              (check (fx>= h-inv 2) => #t)
              ;; Orthogonal `orth-a` EMUU-KV slab stays 100% WARM (`dred-inval == 0`) while `cal-sec` + `target-synthesis` are invalidated!
              (let* ((dv (emmu-direct-arena-dred-inval (epistemic-chat-ics-emmu-kv-arena ekv)))
                     (st (epistemic-chat-ics-emmu-kv-state-box ekv))
                     (bs (vector-ref (atomic-box-ref st (memory-order acquire)) 0))
                     (dred-of (lambda (sid)
                                (let ((bn (find (lambda (b) (string=? (ics-emmu-kv-slot-binding-section-id b) sid)) bs)))
                                  (u64vector-ref dv (ics-emmu-kv-slot-binding-slot-id bn))))))
                (check (> (dred-of "cal-sec") 0) => #t)
                (check (> (dred-of "target-synthesis") 0) => #t)
                (check (= (dred-of "orth-a") 0) => #t))))
          (lambda ()
            (holographic-bridge-close! hbr)
            (epistemic-chat-emmu-kv-close! ekv)))))))
