;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-sedimentation
;;;
;;; Constitutional Law 13 — Live Metal 3 `EMUU-KV` Infinite-Horizon Epistemic
;;; Sedimentation, Flat Columnar Micro-GraphAr & Cross-Model Zero-Trust Hydration
;;; Session (`epistemic-chat-sedimentation.ss`).
;;;
;;; Unifies:
;;;   1. Live `EpistemicMemoryEvolutionSession.` (Laws 10–12 + GPU `EMUU-KV` + `M-Cone`),
;;;   2. In-Engine Flat Columnar `MicroGraphArCompiler.` (`ordered_by_source` CSR +
;;;      `ordered_by_dest` CSC + Split Hot/Cold Property Column Groups, `REQ-DELC-4`),
;;;   3. `EpistemicSedimentPortCap.` (`tao3k/mrr-data` `mrr.data.snapshot` v1 +
;;;      GraphAr YAML metadata + rebuildable DuckDB/DuckPGQ `GraphArQuerySource`),
;;;   4. `RemoteEmmuKvSlabPortCap.` (disposable model-digest-fenced physical
;;;      `EMUU-KV` tensor accelerator — cleanly misses on model upgrade with `0`
;;;      semantic truth loss, breaking both `tair-kvcache` and 30d/130d TTL shackles!).
;;;
;;; Strictly pure Gerbil Scheme: ZERO built-in prompts, ZERO `eval`, ZERO C/FFI,
;;; ZERO raw I/O, ZERO `with-catch`, ZERO raw `box`.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-memory-evolution.ss")

(export
  (struct-out epistemic-sediment-session-handle)
  (struct-out epistemic-cross-model-hydration-bundle)
  EpistemicSedimentSession.
  epistemic-sediment-session-attach
  epistemic-sediment-session-compile-graphar
  epistemic-sediment-session-publish!
  epistemic-sediment-session-advance-defeat-closure!
  epistemic-sediment-session-put-kv-slab!
  epistemic-sediment-session-lookup-kv-slab
  epistemic-sediment-session-evict-kv-slabs!
  epistemic-sediment-session-hydrate-cold-into-model!
  epistemic-sediment-session-audit-bitemporal-as-of
  epistemic-sediment-session-verify-view-rebuild-parity)

(defstruct epistemic-sediment-session-handle
  ((memory-session  : epistemic-memory-live-session)
   (model-digest    : :string)
   (kv-dtype        : :string)
   (domain-id       : :string)
   (sediment-port   : :t)       ;; `EpistemicSedimentPortCap.`
   (kv-slab-port    : :t))      ;; `RemoteEmmuKvSlabPortCap.`
  transparent: #t
  final: #t)

(defstruct epistemic-cross-model-hydration-bundle
  ((admitted?           : :boolean)
   (reason              : :symbol)
   (hydration-receipt   : sediment-hydration-receipt)
   (reconstructed-org   : :string)
   (live-memory-session : :t)   ;; `#f` or hydrated `epistemic-memory-live-session`
   (kv-slab-hit?        : :boolean)
   (view-descriptor     : :t))
  transparent: #t
  final: #t)

(def (%collect-section-payloads-and-digests (csess : epistemic-causal-cut-session))
  (let* ((p-ht (epistemic-causal-cut-session-raw-text-by-id csess))
         (d-ht (make-hash-table)))
    (when (hash-table? p-ht)
      (hash-for-each
        (lambda (sid txt)
          (when (and (string? sid) (string? txt))
            (hash-put! d-ht sid (ics-sediment-sha256-hex txt))))
        p-ht))
    (values p-ht d-ht)))

(def (%rule-engine->sediment-rule-records
       (eng : epistemic-homoiconic-rule-engine) (default-dom : :string)) => :list
  (let ((metas (epistemic-rule-engine-all-metas eng))
        (out '()))
    (for-each
      (lambda (m)
        (let* ((rid   (homoiconic-rule-meta-rule-id m))
               (end   (homoiconic-rule-meta-endorser m))
               (erank (homoiconic-rule-meta-endorser-rank m))
               (dom   (if (string? (homoiconic-rule-meta-tenant-scope m))
                        (homoiconic-rule-meta-tenant-scope m)
                        default-dom))
               (lc    (if (and (string? end) (fx>= erank 3))
                        'active-persistent
                        'quarantined)))
          (set! out
            (cons (make-sediment-rule-record
                    rid
                    (homoiconic-rule-meta-proposer m)
                    end erank
                    (homoiconic-rule-meta-rule-authority m)
                    dom lc
                    (homoiconic-rule-meta-canonical-sexpr m))
                  out))))
      metas)
    (reverse out)))

;; Attach Law-13 infinite-horizon sedimentation + disposable KV accelerator ports
;; onto a live `EpistemicMemoryEvolutionSession.` (`0` extra GPU allocations!).
(def (epistemic-sediment-session-attach
       (msess : epistemic-memory-live-session)
       (model-digest : :string)
       kv-dtype:      (kv-dtype : :string := "q4_0")
       domain-id:     (dom-id : :string := "kontinuum/default")
       sediment-port: (sport #f)
       kv-slab-port:  (kport #f)) => epistemic-sediment-session-handle
  (make-epistemic-sediment-session-handle
    msess model-digest kv-dtype dom-id
    (or sport (active-epistemic-sediment-port-capability) (make-verified-memory-sediment-port))
    (or kport (active-remote-emmu-kv-slab-port-capability) (make-disposable-emmu-kv-slab-port))))

;; Compile live session's `OrgGraphIndex` into Flat Columnar Micro-GraphAr
;; (`ordered_by_source` CSR + `ordered_by_dest` CSC + Split Hot/Cold Columns).
(def (epistemic-sediment-session-compile-graphar
       (sh : epistemic-sediment-session-handle)
       generation-id: (gen-id : :fixnum := 1)
       defeated-ids:  (def-ids : :list := '())) => micro-graphar-projection
  (let* ((msess (epistemic-sediment-session-handle-memory-session sh))
         (csess (epistemic-memory-live-session-cut-session msess))
         (idx   (epistemic-causal-cut-session-graph-index csess)))
    (let-values (((p-ht d-ht) (%collect-section-payloads-and-digests csess)))
      (micro-graphar-compile-index
        idx
        generation-id: gen-id
        domain-id: (epistemic-sediment-session-handle-domain-id sh)
        defeated-ids: def-ids
        payload-by-id: p-ht
        digest-by-id: d-ht))))

;; Publish an immutable `mrr.data.snapshot` v1 + GraphAr sediment bundle through
;; `EpistemicSedimentPortCap.` (children-before-root, zero wall-clock TTL!).
(def (epistemic-sediment-session-publish!
       (sh : epistemic-sediment-session-handle)
       generation-id: (gen-id : :fixnum := 1)
       root-path:     (root-path : :string := "sediment/graphar")
       created-kt:    (created-kt : :fixnum := 1)
       query-vt:      (query-vt : :fixnum := 25)
       query-kt:      (query-kt : :fixnum := 25)
       chatter-ids:   (chatter-ids : :list := '())
       tenant:        (tenant (make-default-ics-tenant-scope)))
  (let* ((msess  (epistemic-sediment-session-handle-memory-session sh))
         (dom-id (epistemic-sediment-session-handle-domain-id sh))
         (rev    (epistemic-memory-session-audit-revision
                   msess query-vt: query-vt query-kt: query-kt tenant: tenant))
         (proj   (epistemic-sediment-session-compile-graphar
                   sh generation-id: gen-id
                   defeated-ids: (memory-revision-receipt-all-retired-ids rev)))
         (rules  (%rule-engine->sediment-rule-records
                   (epistemic-memory-live-session-rule-engine msess) dom-id))
         (man    (sediment-build-snapshot-manifest
                   proj ics-sediment-sha256-hex
                   root-path: root-path
                   domain-id: dom-id
                   created-kt: created-kt
                   revision-opt: rev
                   chatter-ids: chatter-ids
                   rules: rules))
         (sport  (epistemic-sediment-session-handle-sediment-port sh))
         (pub-fn (.@ sport publish-snapshot!))
         (rcpt   (pub-fn man)))
    (values rcpt man proj)))

;; Monotonically record later upstream fixes/defeats into the global DefeatClosure
;; so historical sediment snapshots can NEVER resurrect defeated facts (`SD-4b`).
(def (epistemic-sediment-session-advance-defeat-closure!
       (sh : epistemic-sediment-session-handle)
       (new-gen-id : :fixnum)
       (newly-defeated-fact-ids : :list)
       (newly-defeated-entity-ids : :list)
       (reasons-alist : :list)
       (updated-kt : :fixnum)) => sediment-defeat-closure
  (let* ((sport  (epistemic-sediment-session-handle-sediment-port sh))
         (dom-id (epistemic-sediment-session-handle-domain-id sh))
         (cl-fn  (.@ sport read-defeat-closure))
         (prev   (cl-fn dom-id))
         (next   (sediment-advance-defeat-closure
                   prev new-gen-id newly-defeated-fact-ids
                   newly-defeated-entity-ids reasons-alist updated-kt)))
    (cl-fn dom-id next)
    next))

;; Store a disposable model-bound physical `EMUU-KV` accelerator slab.
(def (epistemic-sediment-session-put-kv-slab!
       (sh : epistemic-sediment-session-handle)
       (h-spine-hex : :string)
       (payload-u8 : :u8vector)) => :string
  (let* ((kport (epistemic-sediment-session-handle-kv-slab-port sh))
         (key   (make-physical-emmu-kv-slab-key
                  (epistemic-sediment-session-handle-model-digest sh)
                  (epistemic-sediment-session-handle-kv-dtype sh)
                  h-spine-hex
                  (epistemic-sediment-session-handle-domain-id sh)))
         (put-f (.@ kport put-slab!)))
    (put-f key payload-u8)))

;; Look up a disposable physical `EMUU-KV` slab for `(target-model-digest, h-spine)`.
;; Cleanly returns `#f` on model upgrade (`Theorem SD-3b`!).
(def (epistemic-sediment-session-lookup-kv-slab
       (kv-slab-port : :t)
       (target-model-digest : :string)
       (kv-dtype : :string)
       (h-spine-hex : :string)
       (domain-id : :string))
  (let* ((key   (make-physical-emmu-kv-slab-key
                  target-model-digest kv-dtype h-spine-hex domain-id))
         (get-f (.@ kv-slab-port get-slab)))
    (get-f key)))

(def (epistemic-sediment-session-evict-kv-slabs! (kv-slab-port : :t)) => :fixnum
  (let ((ev-f (.@ kv-slab-port evict-slab!)))
    (ev-f 'all)))

;; Zero-trust cold hydration across centuries (`age-days >= 180`) & across models
;; (`OpenJEV-4B -> Gemma-4-26B-A4B`):
;;   1. Checks disposable physical `EMUU-KV` accelerator (clean miss on model upgrade!),
;;   2. Restores immutable `mrr.data.snapshot` v1 + latest `DefeatClosure`,
;;   3. Verifies SHA-256 digest, `domain-id`, Anti-Zombie defeat closure, and
;;      Law-12 4-Gate + `Proposer != Endorser` rules (`Theorems SD-4a..5b`),
;;   4. Reconstructs native `.org` SSOT via `orgize` and mounts onto target `ekv`!
(def (epistemic-sediment-session-hydrate-cold-into-model!
       (sediment-port : :t)
       (kv-slab-port : :t)
       (target-ekv : :t)
       (root-cid : :string)
       (target-model-digest : :string)
       (expected-domain : :string)
       kv-dtype:           (kv-dtype : :string := "q4_0")
       h-spine-probe-hex:  (h-probe : :string := "spine-probe")
       simulated-age-days: (age-days : :fixnum := 180)
       title:              (title : :string := "Hydrated Long-Horizon Epistemic SSOT")
       manifest-override:  (man-ov #f))
  => epistemic-cross-model-hydration-bundle
  (let* ((slab-hit? (if (u8vector? (epistemic-sediment-session-lookup-kv-slab
                                     kv-slab-port target-model-digest kv-dtype h-probe expected-domain))
                      #t #f))
         (rest-fn   (.@ sediment-port restore-snapshot))
         (qsrc-fn   (.@ sediment-port query-graphar-src))
         (cl-fn     (.@ sediment-port read-defeat-closure))
         (manifest  (or man-ov (rest-fn root-cid)))
         (dc        (cl-fn expected-domain)))
    (if (not (sediment-snapshot-manifest? manifest))
      (make-epistemic-cross-model-hydration-bundle
        #f 'snapshot-not-found
        (make-sediment-hydration-receipt #f 'snapshot-not-found 0 age-days 'current-truth '() 0 0 0 0 0 '() '())
        "" #f slab-hit? #f)
      (let* ((hrcpt (sediment-hydrate-zero-trust
                      manifest expected-domain ics-sediment-sha256-hex
                      defeat-closure: dc
                      rule-verify-fn: ics-sediment-verify-law12-rule
                      simulated-age-days: age-days)))
        (if (not (sediment-hydration-receipt-admitted? hrcpt))
          (make-epistemic-cross-model-hydration-bundle
            #f (sediment-hydration-receipt-reason hrcpt) hrcpt "" #f slab-hit? #f)
          (let* ((org-doc (ics-sediment-hydrate-to-org-ssot hrcpt title))
                 (vdesc   (or (qsrc-fn root-cid) (ics-mrr-build-duckdb-view-descriptor manifest)))
                 (live    (if target-ekv
                            (epistemic-memory-session-open!
                              target-ekv org-doc
                              source-id: (string-append "sediment://" root-cid))
                            #f)))
            (make-epistemic-cross-model-hydration-bundle
              #t 'ok hrcpt org-doc live slab-hit? vdesc)))))))

(def (epistemic-sediment-session-audit-bitemporal-as-of
       (sediment-port : :t)
       (root-cid : :string)
       (expected-domain : :string)
       (as-of-vt : :fixnum)
       (as-of-kt : :fixnum)) => :list
  (let* ((rest-fn  (.@ sediment-port restore-snapshot))
         (manifest (rest-fn root-cid)))
    (if (sediment-snapshot-manifest? manifest)
      (sediment-query-bitemporal-as-of manifest expected-domain as-of-vt as-of-kt)
      '())))

(def (epistemic-sediment-session-verify-view-rebuild-parity
       (sediment-port : :t)
       (root-cid : :string)
       (expected-domain : :string)) => :boolean
  (let* ((rest-fn  (.@ sediment-port restore-snapshot))
         (cl-fn    (.@ sediment-port read-defeat-closure))
         (manifest (rest-fn root-cid))
         (dc       (cl-fn expected-domain)))
    (if (sediment-snapshot-manifest? manifest)
      (sediment-verify-view-rebuild-parity
        manifest expected-domain ics-sediment-sha256-hex defeat-closure: dc)
      #f)))

(.def EpistemicSedimentSession.
  feature-name:               'law13-infinite-horizon-epistemic-sediment-session
  implementation-name:        'micro-graphar-mrr-data-decoupled-emmu-kv-session
  zero-second-ssot?:          #t
  anti-ttl-infinite-horizon?: #t
  anti-zombie-defeat?:        #t
  cross-model-immune?:        #t
  zero-prompt-injection?:     #t
  attach:                     epistemic-sediment-session-attach
  compile-graphar:            epistemic-sediment-session-compile-graphar
  publish!:                   epistemic-sediment-session-publish!
  advance-defeat-closure!:    epistemic-sediment-session-advance-defeat-closure!
  put-kv-slab!:               epistemic-sediment-session-put-kv-slab!
  lookup-kv-slab:             epistemic-sediment-session-lookup-kv-slab
  evict-kv-slabs!:            epistemic-sediment-session-evict-kv-slabs!
  hydrate-cold-into-model!:   epistemic-sediment-session-hydrate-cold-into-model!
  audit-bitemporal-as-of:     epistemic-sediment-session-audit-bitemporal-as-of
  verify-view-rebuild-parity: epistemic-sediment-session-verify-view-rebuild-parity)
