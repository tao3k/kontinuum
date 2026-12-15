;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-org-babel-gql
;;;
;;; Closed-Loop Live Silicon Bridge: `OrgContext` Core × `Org-Babel` (`#+NAME:`,
;;; `#+BEGIN_SRC`, `:var`, `:noweb` `<<ref>>`, `#+CALL:`, `#+RESULTS:`) ×
;;; `ISO GQL` Four-Tier Lossless Compression (`L0 / L1 / L2 / L3`) ×
;;; Unified `O(blast_radius)` Babel `DRed` (`EMUU-KV` + `Plane 0` Holograms) ×
;;; `CertifiedSuper32` Anchor Projection × `K = 1` `M-Cone` Execution ×
;;; Orgize Parser-Verified `#+RESULTS:` Write-Back.
;;;
;;; Formal Proofs:
;;;   - Lean 4: `OrgBabelGqlLosslessCompressionSafety.lean` (OB-1a..4b & `[RED-NEG-OB-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsOrgBabelGqlCompressionSpec.lean` (6/6 PASS).
;;;
;;; Strictly pure Gerbil Scheme + native POO/MOP: ZERO C/FFI, ZERO raw I/O, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ .ref)
        (only-in :std/list/list filter find)
        (only-in :std/sync/atomic atomic-box-ref memory-order)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-native-arena-dred-inval)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
                 OrgGqlJumpMaterializer.)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compressor
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "holographic-corouting-bridge.ss"
        "epistemic-chat-org-gql-mcone.ss")

(export
  EpistemicChatOrgBabelGqlSession.
  (struct-out org-babel-gql-mcone-turn-report)
  epistemic-chat-org-babel-gql-dred-sync!
  epistemic-chat-org-babel-gql-execute-turn!)

(defstruct org-babel-gql-mcone-turn-report
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (compression-receipt    : ics-babel-gql-compression-receipt)
   (mcone-report-opt       : :t)       ;; `#f` when rejected before M-Cone, else `org-gql-mcone-turn-report`
   (dred-blast-section-ids : :list)
   (dred-holo-invalidated  : :fixnum)
   (upserted-block-names   : :list)
   (updated-org-text-opt   : :t))      ;; `#f` or parser-verified updated Org string after `#+RESULTS:` upsert
  transparent: #t
  final: #t)

;; Scan and resolve either a raw Org document string OR a multi-document POO/L1-JSON
;; `OrgContextLayer.` DAG single-pass (ZERO re-scanning!), returning:
;; `(values admitted? reason scanned-pairs section-specs egraph raw-org-opt)`.
(def (%resolve-org-babel-sources org-input read-source-fn (source-id : :string))
  (if (string? org-input)
    (let* ((scn   (org-scan-projection-document org-input))
           (specs (ics-extract-org-element-sections-from-scanned scn source-id))
           (cut   ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-input))
           (eg    ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                   'kontinuum/live-org-babel-gql (list cut) #t)))
      (values #t 'parsed-org-doc (list (cons source-id scn)) specs eg org-input))
    (let ((res (ics-resolve-org-contract-layer-dag org-input read-source-fn)))
      (if (not (ics-org-layer-resolution-admitted? res))
        (values #f (ics-org-layer-resolution-reason res) '() '() #f #f)
        (let* ((lg      (ics-org-layer-resolution-layer-graph-opt res))
               (prescan (and lg (.ref lg 'prescanned-docs)))
               (cuts    (if lg (.ref lg 'ordered-cuts) '()))
               (eg      (and (pair? cuts)
                             ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                              'kontinuum/live-org-babel-gql cuts #t)))
               (spairs  (map (lambda (cut)
                               (let* ((sp  (.ref cut 'identity))
                                      (scn (or (and prescan (hash-get prescan sp))
                                               (org-scan-projection-document (.ref cut 'source)))))
                                 (cons sp scn)))
                             cuts))
               (specs   (append (ics-org-layer-resolution-anchor-sections res)
                                (ics-org-layer-resolution-sibling-sections res)
                                (ics-org-layer-resolution-ephemeral-sections res))))
          (values #t 'resolved-org-layer spairs specs eg #f))))))

;; Unified `O(blast_radius)` Org-Babel `DRed` (`Theorems OB-2a..2b`, `[RED-NEG-OB-3]`):
;; detects every section whose immutable `raw-content-digest` changed relative to live
;; `EMUU-KV` bindings for `tenant`, computes the exact transitive blast cone across
;; `:AFTER:` U `:DEPENDS_ON:` U `BABEL_VAR` U `BABEL_NOWEB` U `BABEL_CALL`, and
;; invalidates ONLY those affected `EMUU-KV` slots + `Plane 0` holograms while
;; preserving ALL orthogonal slabs warm!
;; Returns `(values blast-section-ids holo-invalidated-count)`.
(def (epistemic-chat-org-babel-gql-dred-sync!
       (ekv : epistemic-chat-ics-emmu-kv)
       (bgraph : ics-org-babel-graph)
       (projected-specs : :list)
       (tenant : ics-tenant-scope)
       holo-bridge-opt: (holo-br-opt #f))
  (let* ((st    (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
         (dtag  (ics-tenant-domain-tag-u32 tenant))
         (bs    (vector-ref st 0))
         (dv    (emmu-native-arena-dred-inval (epistemic-chat-ics-emmu-kv-arena ekv)))
         (raw-by-sec (let ((ht (make-hash-table)))
                       (for-each (lambda (s)
                                   (hash-put! ht (ics-org-element-section-spec-id s)
                                              (ics-org-element-section-spec-raw-content-digest s)))
                                 projected-specs)
                       ht))
         (edited-rev '())
         (edited-seen (make-hash-table)))
    (for-each
      (lambda (b)
        (using (bn b :- ics-emmu-kv-slot-binding)
          (when (and (fx= bn.domain-tag dtag)
                     (= (u64vector-ref dv bn.slot-id) 0))
            (let ((want-r (hash-get raw-by-sec bn.section-id)))
              (when (and want-r
                         (not (string=? bn.raw-content-digest want-r))
                         (not (hash-key? edited-seen bn.section-id)))
                (hash-put! edited-seen bn.section-id #t)
                (set! edited-rev (cons bn.section-id edited-rev)))))))
      bs)
    (let ((edited (reverse edited-rev)))
      (if (null? edited)
        (values '() 0)
        (let* ((blast (ics-babel-compute-dred-blast-radius bgraph edited))
               (inv-slots '()))
          (for-each
            (lambda (b)
              (using (bn b :- ics-emmu-kv-slot-binding)
                (when (and (fx= bn.domain-tag dtag)
                           (= (u64vector-ref dv bn.slot-id) 0)
                           (member bn.section-id blast))
                  (let ((want-r (hash-get raw-by-sec bn.section-id)))
                    (unless (and (member bn.section-id edited)
                                 want-r
                                 (string=? bn.raw-content-digest want-r))
                      (set! inv-slots (cons bn.slot-id inv-slots)))))))
            bs)
          (let ((h-inv
                 (if (holographic-corouting-bridge? holo-br-opt)
                   (holographic-bridge-dred-invalidate!
                     (:- holo-br-opt holographic-corouting-bridge)
                     tenant blast emmu-slot-ids: inv-slots)
                   (begin
                     (for-each (lambda (sid) (epistemic-chat-emmu-kv-dred-invalidate! ekv sid 1))
                               inv-slots)
                     0))))
            (values blast h-inv)))))))

;; Apply parser-verified `org-edit-upsert-babel-results` write-back for verified
;; `M-Cone` outputs back into the canonical `OrgContext` document (`Theorems OB-4a/4b`).
(def (%apply-babel-results-writeback
       (raw-org : :string)
       (bgraph : ics-org-babel-graph)
       (section-outputs : :list)
       (upsert-spec : :t)
       (caller-tenant-str : :t))
  (let* ((by-sec (ics-org-babel-graph-blocks-by-section bgraph))
         (by-nm  (ics-org-babel-graph-blocks-by-name bgraph))
         (pairs
          (cond
            ((list? upsert-spec) upsert-spec)
            ((eq? upsert-spec #t)
             (let lp ((outs section-outputs) (acc '()))
               (if (null? outs) (reverse acc)
                 (let* ((sid  (caar outs))
                        (blks (let ((p (assoc sid by-sec))) (if p (cdr p) '())))
                        (srcb (find ics-org-babel-block-src-block? blks)))
                   (lp (cdr outs)
                       (if srcb (cons (cons sid (ics-org-babel-block-name srcb)) acc) acc))))))
            (else '()))))
    (let lp ((ps pairs) (cur-org raw-org) (done-names '()))
      (if (null? ps)
        (values (reverse done-names) (and (pair? done-names) cur-org))
        (let* ((sid   (caar ps))
               (bname (cdar ps))
               (out-p (assoc sid section-outputs))
               (blk-p (assoc bname by-nm))
               (otdom (and blk-p (ics-org-babel-block-tenant-domain (cdr blk-p)))))
          (if (and out-p (string? (cdr out-p)) (fx> (string-length (cdr out-p)) 0))
            (let-values (((ok? _why upd)
                          (ics-org-babel-upsert-results-certified
                            cur-org bname (cdr out-p)
                            owner-tenant: otdom
                            caller-tenant: caller-tenant-str)))
              (if ok?
                (lp (cdr ps) upd (cons bname done-names))
                (lp (cdr ps) cur-org done-names)))
            (lp (cdr ps) cur-org done-names)))))))

;; Execute ONE unified closed-loop `OrgContext` × `Org-Babel` × `ISO GQL` lossless
;; compression + `EMUU-KV` + `CertifiedSuper32` + `Plane 0`/`SLC` + `K = 1` `M-Cone` turn!
(def (epistemic-chat-org-babel-gql-execute-turn!
       (ekv : epistemic-chat-ics-emmu-kv)
       org-input
       (query-text : :string)
       read-source-fn:     (read-source-fn #f)
       tenant:             (tenant (make-default-ics-tenant-scope))
       source-id:          (source-id "session/org-babel-gql.org")
       gql-seed-ids:       (gql-seed-ids '())
       gql-block-names:    (gql-block-names '())
       gql-languages:      (gql-languages '())
       gql-relations:      (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops:       (gql-max-hops 2)
       prefer-l0-outside?: (prefer-l0? #f)
       strict-babel-refs?: (strict-refs? #f)
       target-section-ids: (target-ids-opt #f)
       max-gen-per-hole:   (max-gen-per-hole : :fixnum := 48)
       max-lanes:          (max-lanes : :fixnum := 0)
       holo-bridge-opt:    (holo-br-opt #f)
       caller-cert:        (caller-cert ArgmaxInvariantCert.)
       compiler:           (compiler OrgGqlMconeCompiler.)
       compressor:         (compressor OrgBabelGqlCompressor.)
       upsert-results-map: (upsert-map #f)) => org-babel-gql-mcone-turn-report
  (let-values (((ok-src why-src spairs specs egraph raw-org-opt)
                (%resolve-org-babel-sources org-input read-source-fn source-id)))
    (if (not ok-src)
      (make-org-babel-gql-mcone-turn-report
        #f why-src
        (make-ics-babel-gql-compression-receipt
          #f why-src '() '() '() '() '() '() 0 0 0 1.0 0 0 0 0 '() 0
          (make-ics-org-babel-graph #f why-src '() '() '() '() '() '() '()))
        #f '() 0 '() #f)
      (let ((crec (ics-compress-org-babel-gql
                    egraph spairs specs
                    gql-seed-ids: gql-seed-ids
                    gql-block-names: gql-block-names
                    gql-languages: gql-languages
                    gql-relations: gql-relations
                    gql-max-hops: gql-max-hops
                    prefer-l0-outside?: prefer-l0?
                    strict-refs?: strict-refs?
                    compressor: compressor)))
        (if (not (ics-babel-gql-compression-receipt-admitted? crec))
          (make-org-babel-gql-mcone-turn-report
            #f (ics-babel-gql-compression-receipt-reason crec) crec #f '() 0 '() #f)
          (let* ((pspecs  (ics-babel-gql-compression-receipt-projected-specs crec))
                 (bgraph  (ics-babel-gql-compression-receipt-babel-graph crec))
                 (s32-ids (ics-babel-gql-compression-receipt-super32-anchor-ids crec))
                 (slices  (map ics-org-element-spec->section-slice pspecs))
                 (eff-tgt (cond
                            ((and (list? target-ids-opt) (pair? target-ids-opt)) target-ids-opt)
                            ((pair? gql-seed-ids) gql-seed-ids)
                            (else #f))))
            ;; 1. Unified `O(blast_radius)` Org-Babel `DRed` sync (`EMUU-KV` + `Plane 0` holograms).
            (let-values (((blast h-inv)
                          (epistemic-chat-org-babel-gql-dred-sync!
                            ekv bgraph pspecs tenant holo-bridge-opt: holo-br-opt)))
              ;; 2. Execute live `EMUU-KV` + `Super32` + `Plane 0`/`SLC` + `K = 1` `M-Cone` on compressed slices!
              (let ((mrep (epistemic-chat-org-gql-execute-mcone-turn!
                            ekv org-input query-text
                            read-source-fn: read-source-fn
                            tenant: tenant
                            source-id: source-id
                            target-section-ids: eff-tgt
                            max-gen-per-hole: max-gen-per-hole
                            max-lanes: max-lanes
                            holo-bridge-opt: holo-br-opt
                            caller-cert: caller-cert
                            compiler: compiler
                            precomputed-sections-opt: slices
                            precomputed-egraph-opt: egraph
                            precomputed-gql-anchors-opt: s32-ids)))
                ;; 3. Optional parser-verified `org-edit-upsert-babel-results` write-back (`OB-4a/4b`).
                (let-values (((up-names upd-org)
                              (if (and upsert-map (string? raw-org-opt)
                                       (org-gql-mcone-turn-report-admitted? mrep))
                                (%apply-babel-results-writeback
                                  raw-org-opt bgraph
                                  (org-gql-mcone-turn-report-section-outputs mrep)
                                  upsert-map (ics-tenant-scope-domain-id tenant))
                                (values '() #f))))
                  (make-org-babel-gql-mcone-turn-report
                    (org-gql-mcone-turn-report-admitted? mrep)
                    (org-gql-mcone-turn-report-reason mrep)
                    crec mrep blast h-inv up-names upd-org))))))))))

(.def (EpistemicChatOrgBabelGqlSession. @ [EpistemicChatOrgGqlMconeSession. OrgBabelGqlCompressor.])
  feature-name:        'epistemic-chat-org-babel-gql-lossless-session
  implementation-name: 'eight-law-org-babel-iso-gql-lossless-compression-emmu-kv-mcone
  zero-ulp-exact?:     #t
  zero-llm-calls?:     #t
  prompt-injected?:    #f
  execute-babel-gql!:  epistemic-chat-org-babel-gql-execute-turn!)
