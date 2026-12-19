;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-org-metadata-hydration
;;;
;;; Closed-Loop Live Silicon Bridge for Org-Native Unified Metadata SSOT:
;;;   1. **Cold-Start Turn-0/1 Hydration (`epistemic-chat-org-hydrate-meta-to-bridge!`)**:
;;;      Parses canonical `.org` `:EMUU_META_*:` properties single-pass, verifies
;;;      ALL 4+1 fail-closed witnesses (`"HOLO"` wire <= 128 B & FNV-32 checksum,
;;;      `model_fingerprint`, `semantic_raw_digest & anchor_digest`, `tenant_domain`,
;;;      monotone `InformationCertificate.` meet), and populates `HolographicCoRoutingBridge.`
;;;      `holo-store` (`Plane 0`) BEFORE Turn 1 executes (`0` warmup turns, `0` sidecars!).
;;;   2. **Closed-Loop Write-Back (`epistemic-chat-org-persist-turn-meta!`)**:
;;;      Persists distilled `<= 128 B` FNV-64 `Plane 0` MoE holograms, `CertifiedSuper32`
;;;      cert, `DRed` epoch, `Org-Babel` block digests, and omission telemetry straight back
;;;      into canonical `.org` `:PROPERTIES:` via `orgize`'s parser-verified
;;;      `org-edit-upsert-properties` + `org-apply-edits` — mechanically verifying `0` prompt
;;;      token tax (`Theorem OM-1a`) and `0` spurious `EMUU-KV` `DRed` (`Theorem OM-2a`)!
;;;   3. **End-to-End Self-Contained Session (`EpistemicChatOrgMetadataSsotSession.`)**:
;;;      Composes `EpistemicChatOrgBabelGqlSession.` + `OrgMetadataSsot.` so any brand-new
;;;      cold session given ONLY an `.org` string wakes `Plane 0` on Turn 1!
;;;
;;; Formal Proofs:
;;;   - Lean 4: `OrgNativeUnifiedMetadataSsotSafety.lean` (OM-1a..4 & `[RED-NEG-OM-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsOrgNativeUnifiedMetadataSpec.lean` (6/6 PASS).
;;;
;;; Strictly pure Gerbil Scheme + native POO/MOP: ZERO C/FFI, ZERO raw I/O, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        (only-in :std/list/list filter find)
        (only-in :std/sync/atomic atomic-box-ref memory-order)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
                 OrgGqlJumpMaterializer.)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/holographic-corouting
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compressor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-metadata-ssot
        "epistemic-chat-ics-emmu-kv-store.ss"
        "holographic-corouting-bridge.ss"
        "epistemic-chat-org-gql-mcone.ss"
        "epistemic-chat-org-babel-gql.ss")

(export
  EpistemicChatOrgMetadataSsotSession.
  (struct-out org-metadata-ssot-turn-report)
  epistemic-chat-org-hydrate-meta-to-bridge!
  epistemic-chat-org-persist-turn-meta!
  epistemic-chat-org-metadata-ssot-execute-turn!)

(defstruct org-metadata-ssot-turn-report
  ((admitted?                   : :boolean)
   (reason                      : :symbol)
   (hydration-receipt           : :t)       ;; `#f` or `ics-org-hydration-receipt`
   (babel-turn-report           : org-babel-gql-mcone-turn-report)
   (persisted-section-ids       : :list)
   (updated-org-text-opt        : :t)       ;; `#f` or parser-verified `.org` string with `:EMUU_META_*:`
   (zero-token-tax-verified?    : :boolean)
   (zero-spurious-dred-verified? : :boolean))
  transparent: #t
  final: #t)

;; Hydrate certified Org-native `:EMUU_META_*:` holograms directly into a
;; `HolographicCoRoutingBridge.`'s wait-free `holographic-signature-store` (`Plane 0`)
;; BEFORE Turn 1 executes (zero sidecars, zero warmup turns!).
(def (epistemic-chat-org-hydrate-meta-to-bridge!
       (hbr : holographic-corouting-bridge)
       (org-text : :string)
       tenant: (tenant (make-default-ics-tenant-scope))
       source-id: (source-id : :string := "session/org-meta-ssot.org")
       caller-cert: (caller-cert ArgmaxInvariantCert.)
       scanned-opt: (scanned-opt #f)
       live-sections-opt: (live-sections-opt #f)
       codec: (codec OrgMetadataSsot.)) => ics-org-hydration-receipt
  (let* ((scn   (or scanned-opt (org-scan-projection-document org-text)))
         (secs  (or live-sections-opt (ics-extract-org-element-sections-from-scanned scn source-id)))
         (mfp   (holographic-corouting-bridge-model-fingerprint hbr))
         (tid   (ics-tenant-scope-domain-id tenant))
         (dtag  (ics-tenant-domain-tag-u32 tenant))
         (hrec  (ics-org-hydrate-certified-metadata
                  scn secs mfp tid dtag
                  caller-cert: caller-cert
                  codec: codec))
         (store (holographic-corouting-bridge-holo-store hbr)))
    (for-each
      (lambda (entry)
        (let ((sig (cadr entry)))
          (when (holographic-corouting-signature? sig)
            (hologram-store-publish! store sig))))
      (ics-org-hydration-receipt-admitted-signatures hrec))
    hrec))

(def (%collect-live-bridge-sigs-by-section
       (hbr : holographic-corouting-bridge)
       (dtag : :fixnum)
       (mfp : :integer))
  (let* ((store (holographic-corouting-bridge-holo-store hbr))
         (st    (atomic-box-ref (holographic-signature-store-state-box store) (memory-order acquire)))
         (sigs  (vector-ref st 0))
         (ht    (make-hash-table)))
    (for-each
      (lambda (s)
        (using (sg s :- holographic-corouting-signature)
          (when (and (not sg.dred-invalidated?)
                     (fx= sg.tenant-domain-tag dtag)
                     (= sg.model-fingerprint mfp))
            (let ((prev (hash-get ht sg.section-id)))
              (when (or (not prev)
                        (fx>= sg.epoch (holographic-corouting-signature-epoch prev)))
                (hash-put! ht sg.section-id sg))))))
      sigs)
    ht))

;; Persist all live distilled `Plane 0` MoE holograms, `CertifiedSuper32` cert,
;; `DRed` epoch, `Org-Babel` digests, and omission telemetry directly into canonical
;; `.org` `:PROPERTIES:` drawers via `orgize`'s parser-verified `org-edit-upsert-properties`.
;; Returns `(values ok? reason updated-org persisted-section-ids zero-tok? zero-dred?)`.
(def (epistemic-chat-org-persist-turn-meta!
       (hbr : holographic-corouting-bridge)
       (org-text : :string)
       (bgraph-opt : :t)
       (projected-specs : :list)
       tenant: (tenant (make-default-ics-tenant-scope))
       source-id: (source-id : :string := "session/org-meta-ssot.org")
       caller-cert: (caller-cert ArgmaxInvariantCert.)
       omission-pct: (omission-pct : :fixnum := 0)
       root-telemetry-opt: (root-telemetry-opt #f)
       reproject-on-change-fn: (reproject-fn #f)
       codec: (codec OrgMetadataSsot.))
  (let* ((tid       (ics-tenant-scope-domain-id tenant))
         (dtag      (ics-tenant-domain-tag-u32 tenant))
         (mfp       (holographic-corouting-bridge-model-fingerprint hbr))
         (scn-pre   (org-scan-projection-document org-text))
         (pre-secs  (ics-extract-org-element-sections-from-scanned scn-pre source-id))
         (pre-ht    (let ((ht (make-hash-table)))
                      (for-each (lambda (s) (hash-put! ht (ics-org-element-section-spec-id s) s)) pre-secs)
                      ht))
         (proj-secs (if (procedure? reproject-fn)
                      (or (reproject-fn scn-pre pre-secs) projected-specs)
                      projected-specs))
         (proj-ht   (let ((ht (make-hash-table)))
                      (for-each (lambda (s) (hash-put! ht (ics-org-element-section-spec-id s) s)) proj-secs)
                      ht))
         (anc-sec   (find (lambda (s) (fx= (ics-org-element-section-spec-emmu-stratum s) 0)) pre-secs))
         (anc-dig   (if anc-sec (ics-org-element-section-spec-content-digest anc-sec) ""))
         (sig-ht    (%collect-live-bridge-sigs-by-section hbr dtag mfp))
         (by-sec-bg (if (ics-org-babel-graph? bgraph-opt)
                      (ics-org-babel-graph-blocks-by-section bgraph-opt)
                      '()))
         (own-al    (map (lambda (s)
                           (cons (ics-org-element-section-spec-id s)
                                 (ics-org-element-section-spec-tenant-domain s)))
                         pre-secs))
         (cert-sym  (string->symbol (ics-cert->meta-string caller-cert)))
         (recs-rev  '()))
    (for-each
      (lambda (s)
        (using (sp s :- ics-org-element-section-spec)
          (let ((sig (hash-get sig-ht sp.id)))
            (when (holographic-corouting-signature? sig)
              (let* ((sg    (:- sig holographic-corouting-signature))
                     (psp   (or (hash-get proj-ht sp.id) sp))
                     (cdig  (ics-org-element-section-spec-content-digest psp))
                     (dlev  (ics-org-element-section-spec-disclosure-level psp))
                     (bound-sig
                      (if (and (string=? (holographic-corouting-signature-anchor-digest sg) anc-dig)
                               (string=? (holographic-corouting-signature-content-digest sg) cdig)
                               (string=? (holographic-corouting-signature-raw-content-digest sg) sp.raw-content-digest))
                        sg
                        ;; Re-seal wire digest to the post-writeback `org-text` digests while
                        ;; preserving the exact live GPU-harvested MoE expert coords & anchors!
                        (make-holographic-corouting-signature
                          sp.id dtag mfp anc-dig cdig sp.raw-content-digest #f
                          (holographic-corouting-signature-hot-expert-coords sg)
                          (holographic-corouting-signature-super32-anchor-blocks sg)
                          (holographic-corouting-signature-cert-eps-micro sg)
                          (holographic-corouting-signature-observation-count sg)
                          (holographic-corouting-signature-epoch sg)
                          (holographic-corouting-signature-wire-bytes sg))))
                     (bv    (hologram-encode-signature-u8 bound-sig))
                     (hhex  (ics-bytes->hex-lower bv))
                     (sblks (let ((p (assoc sp.id by-sec-bg))) (if p (cdr p) '())))
                     (bman  (ics-org-format-babel-digests-manifest sblks)))
                (set! recs-rev
                  (cons (make-ics-org-section-metadata
                          sp.id hhex mfp sp.raw-content-digest anc-dig cdig dlev
                          cert-sym (holographic-corouting-signature-epoch bound-sig)
                          tid bman omission-pct (u8vector-length bv) bound-sig)
                        recs-rev)))))))
      pre-secs)
    (let ((recs (reverse recs-rev))
          (root-ps (if (and (string? root-telemetry-opt) (fx> (string-length root-telemetry-opt) 0))
                     (list (cons "EMUU_META_LAST_TURN" root-telemetry-opt))
                     '())))
      (let-values (((ok? why upd-org up-ids)
                    (ics-org-upsert-section-metadata-certified
                      org-text recs
                      caller-tenant: tid
                      owner-tenants-alist: own-al
                      root-meta-pairs: root-ps
                      codec: codec)))
        (if (not ok?)
          (values #f why org-text '() #f #f)
          ;; Mechanically verify `Theorem OM-1a` (`0` prompt token tax) & `Theorem OM-2a` (`0` spurious DRed)!
          (let* ((scn-post  (org-scan-projection-document upd-org))
                 (post-secs (ics-extract-org-element-sections-from-scanned scn-post source-id))
                 (z-tok?    (equal? (map ics-org-element-section-spec-raw-text pre-secs)
                                    (map ics-org-element-section-spec-raw-text post-secs)))
                 (z-dred?   (equal? (map ics-org-element-section-spec-raw-content-digest pre-secs)
                                    (map ics-org-element-section-spec-raw-content-digest post-secs))))
            (values #t why upd-org up-ids z-tok? z-dred?)))))))

;; Full closed-loop self-contained Org-Native SSOT execution turn:
;;   Cold-Start Org `:EMUU_META_*:` Hydration -> `Org-Babel` × `ISO GQL` Compression
;;   + `EMUU-KV` + `Super32` + `Plane 0`/`SLC` + `K = 1` `M-Cone` + optional `#+RESULTS:`
;;   Write-Back -> Parser-Verified `:EMUU_META_*:` Persistence Back Into `.org`!
(def (epistemic-chat-org-metadata-ssot-execute-turn!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       (query-text : :string)
       tenant:              (tenant (make-default-ics-tenant-scope))
       source-id:           (source-id : :string := "session/org-meta-ssot.org")
       gql-seed-ids:        (gql-seed-ids '())
       gql-block-names:     (gql-block-names '())
       gql-languages:       (gql-languages '())
       gql-relations:       (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops:        (gql-max-hops 2)
       prefer-l0-outside?:  (prefer-l0? #f)
       strict-babel-refs?:  (strict-refs? #f)
       target-section-ids:  (target-ids-opt #f)
       max-gen-per-hole:    (max-gen-per-hole : :fixnum := 48)
       max-lanes:           (max-lanes : :fixnum := 0)
       holo-bridge-opt:     (holo-br-opt #f)
       caller-cert:         (caller-cert ArgmaxInvariantCert.)
       compiler:            (compiler OrgGqlMconeCompiler.)
       compressor:          (compressor OrgBabelGqlCompressor.)
       codec:               (codec OrgMetadataSsot.)
       upsert-results-map:  (upsert-map #f)
       hydrate-from-org?:   (hydrate? #t)
       persist-meta-to-org?: (persist? #t)) => org-metadata-ssot-turn-report
  (let* ((scn-in  (org-scan-projection-document org-text))
         (in-secs (ics-extract-org-element-sections-from-scanned scn-in source-id))
         ;; 1. Turn-0/1 Cold-Start Hydration directly from canonical `.org` (`Theorems OM-3a..3c`)!
         (hrec    (and hydrate? (holographic-corouting-bridge? holo-br-opt)
                       (epistemic-chat-org-hydrate-meta-to-bridge!
                         (:- holo-br-opt holographic-corouting-bridge)
                         org-text
                         tenant: tenant
                         source-id: source-id
                         caller-cert: caller-cert
                         scanned-opt: scn-in
                         live-sections-opt: in-secs
                         codec: codec)))
         ;; 2. Live `Org-Babel` × `ISO GQL` + `EMUU-KV` + `Super32` + `Plane 0` + `M-Cone` turn!
         (brep    (epistemic-chat-org-babel-gql-execute-turn!
                    ekv org-text query-text
                    tenant: tenant
                    source-id: source-id
                    gql-seed-ids: gql-seed-ids
                    gql-block-names: gql-block-names
                    gql-languages: gql-languages
                    gql-relations: gql-relations
                    gql-max-hops: gql-max-hops
                    prefer-l0-outside?: prefer-l0?
                    strict-babel-refs?: strict-refs?
                    target-section-ids: target-ids-opt
                    max-gen-per-hole: max-gen-per-hole
                    max-lanes: max-lanes
                    holo-bridge-opt: holo-br-opt
                    caller-cert: caller-cert
                    compiler: compiler
                    compressor: compressor
                    upsert-results-map: upsert-map)))
    (if (or (not (org-babel-gql-mcone-turn-report-admitted? brep))
            (not persist?)
            (not (holographic-corouting-bridge? holo-br-opt)))
      (make-org-metadata-ssot-turn-report
        (org-babel-gql-mcone-turn-report-admitted? brep)
        (org-babel-gql-mcone-turn-report-reason brep)
        hrec brep '() (org-babel-gql-mcone-turn-report-updated-org-text-opt brep) #t #t)
      ;; 3. Persist distilled `Plane 0` holograms + `Super32` + `Babel` digests back into `.org`!
      (let* ((base-org (or (org-babel-gql-mcone-turn-report-updated-org-text-opt brep) org-text))
             (crec     (org-babel-gql-mcone-turn-report-compression-receipt brep))
             (changed? (not (string=? base-org org-text)))
             (reproj   (and changed?
                            (lambda (scn-post secs-post)
                              (let* ((cut ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 base-org))
                                     (eg  ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                                           'kontinuum/live-org-meta-reproj (list cut) #t))
                                     (r2  (ics-compress-org-babel-gql
                                            eg (list (cons source-id scn-post)) secs-post
                                            gql-seed-ids: gql-seed-ids
                                            gql-block-names: gql-block-names
                                            gql-languages: gql-languages
                                            gql-relations: gql-relations
                                            gql-max-hops: gql-max-hops
                                            prefer-l0-outside?: prefer-l0?
                                            strict-refs?: strict-refs?
                                            compressor: compressor)))
                                (and (ics-babel-gql-compression-receipt-admitted? r2)
                                     (ics-babel-gql-compression-receipt-projected-specs r2))))))
             (om-pct   (ics-babel-gql-compression-receipt-compression-ratio-pct crec))
             (rtel     (string-append "omit_pct=" (number->string om-pct)
                                      ",hydrated=" (number->string (if hrec (ics-org-hydration-receipt-hydrated-count hrec) 0)))))
        (let-values (((ok-p why-p upd-org pids z-tok? z-dred?)
                      (epistemic-chat-org-persist-turn-meta!
                        (:- holo-br-opt holographic-corouting-bridge)
                        base-org
                        (ics-babel-gql-compression-receipt-babel-graph crec)
                        (ics-babel-gql-compression-receipt-projected-specs crec)
                        tenant: tenant
                        source-id: source-id
                        caller-cert: caller-cert
                        omission-pct: om-pct
                        root-telemetry-opt: rtel
                        reproject-on-change-fn: reproj
                        codec: codec)))
          (make-org-metadata-ssot-turn-report
            ok-p why-p hrec brep pids (and ok-p upd-org) z-tok? z-dred?))))))

(.def (EpistemicChatOrgMetadataSsotSession. @ [EpistemicChatOrgBabelGqlSession. OrgMetadataSsot.])
  feature-name:        'epistemic-chat-org-native-unified-metadata-ssot-session
  implementation-name: 'eight-law-zero-sidecar-zero-token-tax-org-metadata-ssot-session
  zero-sidecars?:      #t
  zero-token-tax?:     #t
  zero-spurious-dred?: #t
  hydrate-from-org!:   epistemic-chat-org-hydrate-meta-to-bridge!
  persist-meta!:       epistemic-chat-org-persist-turn-meta!
  execute-ssot-turn!:  epistemic-chat-org-metadata-ssot-execute-turn!)
