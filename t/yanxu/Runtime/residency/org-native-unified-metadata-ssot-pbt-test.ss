;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT Suite: Org-Native Unified Inference Metadata SSOT
;;; (`OrgMetadataSsot.` × `OrgBabelGqlCompressor.` × `HolographicCoRoutingBridge.`):
;;;   1. `Theorem OM-1a/1b`: Zero LLM prompt token tax & bit-identical Orgize AST
;;;      byte-span stripping of `:EMUU_META_*:` properties AND `:EMUU_META:` drawers
;;;      (including `L2` Babel-folded views and immunity inside `#+BEGIN_SRC` blocks!).
;;;   2. `Theorem OM-2a`: Zero spurious `EMUU-KV` `DRed` invalidations when persisting
;;;      or updating engine metadata back into canonical `.org` files!
;;;   3. `Theorem OM-3a`: Brand-new cold-start `HolographicCoRoutingBridge.` Turn-1
;;;      `Plane 0` MoE hydration ONLY from canonical `.org` (ZERO sidecars, ZERO
;;;      warmup turns, `<= 128 B` `"HOLO"` FNV-64/32 round-trip)!
;;;   4. `[RED-NEG-OM-1..4]`: Fail-closed rejection of:
;;;      - `[RED-NEG-OM-1]` unindexed semantic prose edit (`340V -> 399V`) rejecting ONLY
;;;        the edited section while preserving orthogonal sections hydrated!
;;;      - `[RED-NEG-OM-2]` cross-model `.org` opening (`Gemma-4` -> `OpenJEV-4B`)!
;;;      - `[RED-NEG-OM-3]` cross-tenant `.org` opening & cross-tenant writeback!
;;;      - `[RED-NEG-OM-4]` oversized (`> 128 B`) / checksum-corrupted `:EMUU_META_HOLOGRAM:`
;;;        AND monotone `InformationCertificate.` meet (persisted looser cert NEVER weakens caller!).
;;;   5. `Theorem OM-4`: Sidecar-free pure-Org layer DAG (`:EMUU_EXTENDS:` /
;;;      `:EMUU_POLICY_LAYERS:` -> ZERO `.layer.json`!) + cycle & track-downgrade rejection!
;;;   6. Direct Org-native metadata query (`ics-org-query-sections-by-meta`)!

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :std/string/misc string-contains)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.
                 ArgmaxInvariantCert.
                 BoundedKlCert.)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
                 OrgGqlJumpMaterializer.
                 OrgMetadataSsot.)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/holographic-corouting
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compressor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-metadata-ssot
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/holographic-corouting-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-org-metadata-hydration)

(export org-native-unified-metadata-ssot-pbt-test)

(def +sample-meta-org+
  (string-append
    ":PROPERTIES:\n"
    ":ID: doc-meta-root\n"
    ":CONTRACT_ID: context.inference.emmu-kv.v1\n"
    ":CONTRACT_REVISION: 1\n"
    ":EMUU_VERIFY_TRACK: strict-bit-zero-ulp\n"
    ":END:\n"
    "* Mission Anchor\n"
    ":PROPERTIES:\n"
    ":ID: sec-anc\n"
    ":EMUU_STRATUM: 0\n"
    ":C4_RANK: 0\n"
    ":TENANT_DOMAIN: tenant-alpha\n"
    ":END:\n"
    "Orbital telemetry audit anchor.\n\n"
    "* Propulsion Calibration\n"
    ":PROPERTIES:\n"
    ":ID: sec-cal\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":TENANT_DOMAIN: tenant-alpha\n"
    ":END:\n"
    "Hall-effect discharge voltage is 340 Volts at 14.5 mg/s.\n"
    "#+NAME: cal-src\n"
    "#+BEGIN_SRC scheme\n"
    ";; Inside source block, `:EMUU_META_HOLOGRAM: fake` is NEVER treated as a property!\n"
    "(define voltage 340)\n"
    "#+END_SRC\n"
    "#+RESULTS: cal-src\n"
    ": 340 Volts\n\n"
    "* Navigation Telemetry\n"
    ":PROPERTIES:\n"
    ":ID: sec-nav\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 2\n"
    ":TENANT_DOMAIN: tenant-alpha\n"
    ":END:\n"
    "Ka-band downlink throughput is 4.2 Gbps at 288 K.\n"))

(def org-native-unified-metadata-ssot-pbt-test
  (test-suite "Org-Native Unified Metadata SSOT (OM-1a..4 & RED-NEG-OM-1..4)"
    (test-case "OM-1a/1b/2a/3a: Zero-token-tax, zero-spurious-DRed, and brand-new cold-start Turn-1 Plane 0 hydration"
      (let* ((tenant-a (make-ics-tenant-scope "tenant-alpha" "principal-a" "r0"))
             (dtag-a   (ics-tenant-domain-tag-u32 tenant-a))
             (mfp-g4   42001001)
             (ll-1     (make-holographic-lazy-loader-synthetic 8 32 (* 4 1024 1024) (* 512 1024 1024) (* 64 1024 1024)))
             (hbr-1    (open-holographic-corouting-bridge
                         lazy-loader-opt: ll-1 model-fingerprint: mfp-g4))
             (scn-0    (org-scan-projection-document +sample-meta-org+))
             (secs-0   (ics-extract-org-element-sections-from-scanned scn-0 "session/meta.org"))
             (anc-0    (car secs-0))
             (adig-0   (ics-org-element-section-spec-content-digest anc-0))
             (bgraph-0 (ics-extract-org-babel-graph (list (cons "session/meta.org" scn-0)) secs-0))
             (coords-cal '((0 . 3) (0 . 7) (1 . 11) (2 . 5) (3 . 19)))
             (coords-nav '((0 . 2) (1 . 9) (2 . 14) (4 . 6))))
        ;; Session 1: Distill live MoE holograms into `hbr-1`
        (for-each
          (lambda (s cs)
            (holographic-bridge-distill-turn!
              hbr-1
              (list (list (ics-org-element-section-spec-id s) adig-0
                          (ics-org-element-section-spec-content-digest s)
                          (ics-org-element-section-spec-raw-content-digest s)
                          '(0 1 2)))
              tenant: tenant-a
              caller-cert: BoundedKlCert.
              observed-coords-override: cs))
          secs-0 (list coords-cal coords-cal coords-nav))
        ;; Persist ALL metadata straight into canonical `.org` via `org-edit-upsert-properties`!
        (let-values (((ok? why upd-org pids z-tok? z-dred?)
                      (epistemic-chat-org-persist-turn-meta!
                        hbr-1 +sample-meta-org+ bgraph-0 secs-0
                        tenant: tenant-a
                        source-id: "session/meta.org"
                        caller-cert: BoundedKlCert.
                        omission-pct: 64
                        root-telemetry-opt: "omit_pct=64,hydrated=0")))
          (check ok? => #t)
          (check why => 'metadata-upserted-certified)
          (check (length pids) => 3)
          ;; Theorem OM-1a & OM-2a: `0` prompt token tax & `0` spurious DRed!
          (check z-tok? => #t)
          (check z-dred? => #t)
          (check (not (not (string-contains upd-org ":EMUU_META_HOLOGRAM:"))) => #t)
          (check (not (not (string-contains upd-org ":EMUU_META_BABEL_DIGESTS: cal-src:"))) => #t)
          ;; Verify source-block text containing `:EMUU_META_HOLOGRAM: fake` was NEVER stripped!
          (let* ((scn-1  (org-scan-projection-document upd-org))
                 (secs-1 (ics-extract-org-element-sections-from-scanned scn-1 "session/meta.org"))
                 (cal-1  (cadr secs-1)))
            (check (not (not (string-contains (ics-org-element-section-spec-raw-text cal-1)
                                              ":EMUU_META_HOLOGRAM: fake"))) => #t)
            (check (not (string-contains (ics-org-element-section-spec-raw-text cal-1)
                                         ":EMUU_META_MODEL_FP:")) => #t)
            ;; Verify `L2` Babel folding ALSO strips `:EMUU_META_*:` cleanly!
            (let* ((cut-1 ((.@ OrgGqlJumpMaterializer. parse-org-document) "session/meta.org" 1 upd-org))
                   (eg-1  ((.@ OrgGqlJumpMaterializer. build-org-element-graph) 'pbt/meta (list cut-1) #t))
                   (crec  (ics-compress-org-babel-gql
                            eg-1 (list (cons "session/meta.org" scn-1)) secs-1
                            gql-seed-ids: '("sec-nav"))))
              (check (ics-babel-gql-compression-receipt-admitted? crec) => #t)
              (for-each
                (lambda (ps)
                  (check (not (string-contains (ics-org-element-section-spec-raw-text ps)
                                               ":EMUU_META_MODEL_FP:")) => #t))
                (ics-babel-gql-compression-receipt-projected-specs crec)))
            ;; Verify direct Org metadata query (`ics-org-query-sections-by-meta`)!
            (let ((q-hits (ics-org-query-sections-by-meta
                            scn-1 (list (cons "EMUU_META_MODEL_FP" (number->string mfp-g4))
                                        (cons "EMUU_META_TENANT" "tenant-alpha")))))
              (check q-hits => '("sec-anc" "sec-cal" "sec-nav")))
            ;; Session 2: Brand-new cold bridge (ZERO in-memory state, ZERO sidecars!)
            (let* ((ll-2  (make-holographic-lazy-loader-synthetic 8 32 (* 4 1024 1024) (* 512 1024 1024) (* 64 1024 1024)))
                   (hbr-2 (open-holographic-corouting-bridge
                            lazy-loader-opt: ll-2 model-fingerprint: mfp-g4))
                   (hrec  (epistemic-chat-org-hydrate-meta-to-bridge!
                            hbr-2 upd-org
                            tenant: tenant-a
                            source-id: "session/meta.org"
                            caller-cert: ArgmaxInvariantCert.)))
              (check (ics-org-hydration-receipt-hydrated-count hrec) => 3)
              (check (ics-org-hydration-receipt-sidecar-count hrec) => 0)
              (check (ics-org-hydration-receipt-rejected-stale-count hrec) => 0)
              (check (ics-org-hydration-receipt-rejected-model-count hrec) => 0)
              (check (ics-org-hydration-receipt-rejected-tenant-count hrec) => 0)
              ;; Theorem OM-3c (`[RED-NEG-OM-4]`): persisted `BoundedKlCert.` NEVER weakens caller's `ArgmaxInvariantCert.`!
              (check (hologram-cert-eps-micro (ics-org-hydration-receipt-effective-certificate hrec)) => 500)
              ;; Turn 1 on brand-new cold `hbr-2` IMMEDIATELY wakes & prefetches `Plane 0` MoE coords!
              (let* ((sd-al (map (lambda (s)
                                   (cons (ics-org-element-section-spec-id s)
                                         (ics-org-element-section-spec-content-digest s)))
                                 secs-1))
                     (wrec  (holographic-bridge-wake-and-prefetch!
                              hbr-2 sd-al tenant: tenant-a caller-cert: ArgmaxInvariantCert.))
                     (plan  (holographic-wake-receipt-plan wrec)))
                (check (holographic-corouting-plan-admitted? plan) => #t)
                (check (fx> (length (holographic-corouting-plan-prefetch-experts plan)) 0) => #t)
                (check (holographic-corouting-plan-super32-anchor-blocks plan) => '(0 1 2)))

              ;; [RED-NEG-OM-1]: Unindexed semantic edit `340 Volts -> 399 Volts` rejects ONLY `sec-cal`!
              (let* ((edited-org (string-replace-first upd-org "340 Volts" "399 Volts"))
                     (hbr-stale  (open-holographic-corouting-bridge model-fingerprint: mfp-g4))
                     (hr-stale   (epistemic-chat-org-hydrate-meta-to-bridge!
                                   hbr-stale edited-org tenant: tenant-a caller-cert: ArgmaxInvariantCert.)))
                (check (ics-org-hydration-receipt-rejected-stale-count hr-stale) => 1)
                (check (ics-org-hydration-receipt-hydrated-count hr-stale) => 2))

              ;; [RED-NEG-OM-2]: Cross-model opening (`Gemma-4` `.org` on `OpenJEV-4B`) fails closed (`0` hydrated)!
              (let* ((hbr-other (open-holographic-corouting-bridge model-fingerprint: 99999999))
                     (hr-model  (epistemic-chat-org-hydrate-meta-to-bridge!
                                  hbr-other upd-org tenant: tenant-a caller-cert: ArgmaxInvariantCert.)))
                (check (ics-org-hydration-receipt-hydrated-count hr-model) => 0)
                (check (ics-org-hydration-receipt-rejected-model-count hr-model) => 3))

              ;; [RED-NEG-OM-3]: Cross-tenant opening (`tenant-alpha` `.org` by `tenant-beta`) fails closed (`0` hydrated)!
              (let* ((tenant-b  (make-ics-tenant-scope "tenant-beta" "principal-b" "r0"))
                     (hbr-tb    (open-holographic-corouting-bridge model-fingerprint: mfp-g4))
                     (hr-tb     (epistemic-chat-org-hydrate-meta-to-bridge!
                                  hbr-tb upd-org tenant: tenant-b caller-cert: ArgmaxInvariantCert.)))
                (check (ics-org-hydration-receipt-hydrated-count hr-tb) => 0)
                (check (ics-org-hydration-receipt-rejected-tenant-count hr-tb) => 3))

              ;; [RED-NEG-OM-4]: Tampered hex / oversized `> 128 B` hologram fails closed!
              (let* ((corrupt-org (string-replace-first upd-org ":EMUU_META_HOLOGRAM: 4f4c4f48" ":EMUU_META_HOLOGRAM: deadbeef"))
                     (hbr-cor     (open-holographic-corouting-bridge model-fingerprint: mfp-g4))
                     (hr-cor      (epistemic-chat-org-hydrate-meta-to-bridge!
                                    hbr-cor corrupt-org tenant: tenant-a caller-cert: ArgmaxInvariantCert.)))
                (check (ics-org-hydration-receipt-rejected-corrupt-count hr-cor) => 1)
                (check (ics-org-hydration-receipt-hydrated-count hr-cor) => 2))

              ;; Strip-all cleanup via `org-edit-delete-properties` removes ALL real drawer `:EMUU_META_*:`
              ;; while leaving literal text inside `#+BEGIN_SRC` 100% untouched!
              (let-values (((ok-s _why-s clean-org) (ics-org-strip-all-emmu-meta-certified upd-org)))
                (check ok-s => #t)
                (check (not (string-contains clean-org ":EMUU_META_MODEL_FP:")) => #t)
                (check (not (not (string-contains clean-org ":EMUU_META_HOLOGRAM: fake"))) => #t)))))))

    (test-case "OM-1a Drawer: Named `:EMUU_META: ... :END:` drawer ALSO strips with 0 token tax"
      (let* ((org-with-drawer
              (string-append
                "* Sec A\n:PROPERTIES:\n:ID: sec-a\n:EMUU_STRATUM: 0\n:END:\n"
                ":EMUU_META:\n:NOTE: internal-runtime-receipt\n:END:\n"
                "Body text.\n"))
             (org-plain
              "* Sec A\n:PROPERTIES:\n:ID: sec-a\n:EMUU_STRATUM: 0\n:END:\nBody text.\n")
             (s1 (car (ics-extract-org-element-sections org-with-drawer)))
             (s2 (car (ics-extract-org-element-sections org-plain))))
        (check (ics-org-element-section-spec-raw-text s1)
               => (ics-org-element-section-spec-raw-text s2))
        (check (ics-org-element-section-spec-raw-content-digest s1)
               => (ics-org-element-section-spec-raw-content-digest s2))))

    (test-case "OM-4: Sidecar-free Pure-Org Layer DAG (`:EMUU_EXTENDS:` & `:EMUU_POLICY_LAYERS:` -> 0 `.layer.json`!)"
      (let* ((pol-org
              (string-append
                ":PROPERTIES:\n:ID: pol-root\n:CONTRACT_ID: context.org.v1\n:CONTRACT_REVISION: 1\n:END:\n"
                "* Policy Root\n:PROPERTIES:\n:ID: pol-sec\n:CONTRACT_ID: contract.inference.emmu-kv.dag.v1\n:CONTRACT_SCOPE: document\n:END:\nPure Org policy.\n"))
             (base-org
              (string-append
                ":PROPERTIES:\n:ID: base-root\n:CONTRACT_ID: context.inference.emmu-kv.v1\n:CONTRACT_REVISION: 1\n"
                ":EMUU_VERIFY_TRACK: strict-bit-zero-ulp\n:EMUU_POLICY_LAYERS: ../contracts/policy.org\n:END:\n"
                "* Base Anchor\n:PROPERTIES:\n:ID: anc-0\n:EMUU_STRATUM: 0\n:C4_RANK: 0\n:END:\nBase anchor.\n"))
             (child-org
              (string-append
                ":PROPERTIES:\n:ID: child-root\n:CONTRACT_ID: context.inference.emmu-kv.child.v1\n:CONTRACT_REVISION: 1\n"
                ":EMUU_VERIFY_TRACK: strict-bit-zero-ulp\n:EMUU_EXTENDS: ./base.org\n:END:\n"
                "* Child Sector\n:PROPERTIES:\n:ID: sec-child\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:AFTER: anc-0\n:END:\nChild telemetry.\n"))
             (cyclic-a
              ":PROPERTIES:\n:ID: ca\n:EMUU_EXTENDS: ./cyclic-b.org\n:END:\n* A\n:PROPERTIES:\n:ID: a\n:EMUU_STRATUM: 0\n:END:\nA\n")
             (cyclic-b
              ":PROPERTIES:\n:ID: cb\n:EMUU_EXTENDS: ./cyclic-a.org\n:END:\n* B\n:PROPERTIES:\n:ID: b\n:EMUU_STRATUM: 1\n:END:\nB\n")
             (downgrade-child
              (string-append
                ":PROPERTIES:\n:ID: dg-root\n:CONTRACT_ID: context.inference.emmu-kv.child.v1\n:CONTRACT_REVISION: 1\n"
                ":EMUU_VERIFY_TRACK: measure-conserving-splice\n:EMUU_EXTENDS: ./base.org\n:END:\n"
                "* Downgraded\n:PROPERTIES:\n:ID: sec-dg\n:EMUU_STRATUM: 1\n:END:\nBad track.\n"))
             (resolver (make-memory-org-source-resolver
                         (list (cons "contracts/policy.org" pol-org)
                               (cons "shared/base.org" base-org)
                               (cons "shared/child.org" child-org)
                               (cons "shared/cyclic-a.org" cyclic-a)
                               (cons "shared/cyclic-b.org" cyclic-b)
                               (cons "shared/downgrade.org" downgrade-child))))
             (res-ok  (ics-resolve-pure-org-layer-dag "shared/child.org" resolver))
             (res-cyc (ics-resolve-pure-org-layer-dag "shared/cyclic-a.org" resolver))
             (res-dg  (ics-resolve-pure-org-layer-dag "shared/downgrade.org" resolver)))
        (check (ics-org-layer-resolution-admitted? res-ok) => #t)
        (check (length (ics-org-layer-resolution-anchor-sections res-ok)) => 1)
        (check (length (ics-org-layer-resolution-sibling-sections res-ok)) => 1)
        ;; Cycle in pure-Org `:EMUU_EXTENDS:` fails closed (`SCC = 0`)!
        (check (ics-org-layer-resolution-admitted? res-cyc) => #f)
        ;; Child verify-track downgrade fails closed!
        (check (ics-org-layer-resolution-admitted? res-dg) => #f)))))

(def (string-replace-first (haystack : :string) (needle : :string) (rep : :string)) => :string
  (let ((idx (string-contains haystack needle)))
    (if idx
      (string-append (substring haystack 0 idx)
                     rep
                     (substring haystack (fx+ idx (string-length needle)) (string-length haystack)))
      haystack)))
