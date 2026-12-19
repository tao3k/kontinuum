;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv
;;;
;;; Native `EMUU-KV` Non-Prefix Structural Slab Execution Bridge connecting
;;; `Runtime.InferenceContext` (Orgize / ISO GQL / 5-Mode Structural Lattice)
;;; DIRECTLY onto Kontinuum's real `Runtime.EmmuKv` (`emmu-direct-arena`
;;; Plane-A lock-free seqlock + `DRed` + `gdn-lineage-pool` + 1-CB Metal 3
;;; `EMUU-KV` physical slab blits).
;;;
;;; Formal Proofs: `SiliconEmmuKvSlabReuseSafety.lean` (Theorems 1..6 &
;;; `[RED-NEG 96..101]`) + `ics_silicon_emmu_kv_slab_spec.qnt`.
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals, ZERO hardcoded model dimensions or paths.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .ref)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack-active-certified-super32)
        (only-in :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
                 certified-super32-bank
                 certified-super32-bank?
                 certified-super32-bank-set-org-anchors!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+)
        (only-in :tao3k/kontinuum/runtime/oopp-prefill/six-law-prefill
                 six-law-compute-prefill-bpat)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/epistemic-chat-emmu-kv-gdn-chain
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge)

(export
  (import: :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store)
  epistemic-chat-emmu-kv-plan-org-turn
  epistemic-chat-emmu-kv-plan-org-layer
  epistemic-chat-emmu-kv-project-span-anchors
  epistemic-chat-emmu-kv-mount-org-sections!
  epistemic-chat-emmu-kv-run-org-turn!
  epistemic-chat-emmu-kv-run-org-layer!
  epistemic-chat-emmu-kv-dual-gql-jump
  epistemic-chat-emmu-kv-report-bpat
  EpistemicChatIcsEmmuKv.)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%emmu-verify-track->six-law (vtrack : :symbol)) => :symbol
  (if (eq? vtrack 'strict-bit-zero-ulp)
    +six-law-track-flat-strict-zero-ulp+
    +six-law-track-star-causal-routed-top-m+))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%restore-gdn-or-fail! pool (gid : :fixnum)) => :void
  (when (and pool (fx>= gid 0))
    (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot! pool gid 0)))
      (unless (fx= rc 0)
        (error "epistemic-chat-emmu-kv: gdn-pool-restore-slot! failed" gid rc))))
  (void))

(def (%seed-wave-drafters! (drv : epistemic-chat-driver) (full-tape : :list)) => :void
  (let* ((ws  (epistemic-chat-driver-wave-sess drv))
         (s32 (%list->s32 full-tape)))
    (mb-pool-reset! (epistemic-wave-session-mb-pool ws))
    (suffix-drafter-reset! (epistemic-wave-session-suffix-drv ws))
    (pb-session-seed-tokens! ws s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t)
    (epistemic-session-warmup-decode-psos!
      (model-session-graph (epistemic-chat-driver-sess drv))
      (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv))
      '(1 2 4 8 16)))
  (void))

;; ============================================================================
;; 1. Planning Over Native `EMUU-KV` Plane-A + Multi-Document Org/GQL Graph
;; ============================================================================

(def (%plan-org-sections
       (ekv : epistemic-chat-ics-emmu-kv)
       (sections : :list)
       egraph
       prog-rec
       (tenant : ics-tenant-scope)
       has-gdn-ov) => ics-emmu-kv-turn-plan
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((has-gdn? (if (eq? has-gdn-ov 'auto)
                       (and (ics-gpu-topology? e.topology-opt)
                            (ics-gpu-topology-has-gdn-layers? (:- e.topology-opt ics-gpu-topology)))
                       (not (not has-gdn-ov))))
           (st       (atomic-box-ref e.state-box (memory-order acquire)))
           (bindings (vector-ref st 0)))
      (if (null? sections)
        (make-ics-emmu-kv-turn-plan
          'cold-prefill #f 'empty-org-document "" #f '() '() '() 0 0 egraph prog-rec)
        (let-values (((anchor siblings) (ics-partition-org-sections sections)))
          (if (not anchor)
            (make-ics-emmu-kv-turn-plan
              'missing-stratum-zero-anchor #f 'missing-stratum-zero-anchor "" #f '() '() '() 0 0 egraph prog-rec)
            (let* ((anc-dig    (ics-org-section-slice-content-digest anchor))
                   (n-sib      (length siblings))
                   (canon      (if (fx>= n-sib 2) (ics-canonical-sort-sections siblings) siblings))
                   (reordered? (and (fx>= n-sib 2)
                                    (not (equal? (map ics-org-section-slice-id siblings)
                                                 (map ics-org-section-slice-id canon))))))
              (if (and (fx>= n-sib 2)
                       (not (ics-mode-two-reorder-admissible? e.verify-track has-gdn?)))
                (begin
                  (epistemic-chat-emmu-kv-bump-counter! ekv 7 1)
                  (make-ics-emmu-kv-turn-plan
                    'strict-gdn-non-commutative-rejected #f 'strict-gdn-non-commutative-rejected
                    anc-dig #f siblings '() (map ics-org-section-slice-id siblings) 0 0 egraph prog-rec))
                (if (and has-gdn? (fx>= n-sib 2))
                  (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                    ekv anchor siblings tenant egraph prog-rec)
                  (let-values (((anc-hit anc-tr anc-dr)
                                (epistemic-chat-emmu-kv-lookup-certified
                                  e.arena bindings tenant anc-dig anc-dig
                                  'mode-0-prefix e.verify-track has-gdn?)))
                    (let lp ((xs canon) (hits '()) (misses '()) (trejs anc-tr) (drejs anc-dr))
                      (if (null? xs)
                        (let* ((h-ids (reverse hits))
                               (m-ids (reverse misses))
                               (mode  (cond
                                        ((and (fx= n-sib 1) (pair? h-ids)) 'mode-1a-star)
                                        ((and (fx>= n-sib 2) (null? m-ids))
                                         (if reordered? 'mode-2-reorder 'mode-1a-star))
                                        ((and (fx>= n-sib 2) (pair? h-ids) (pair? m-ids)) 'mode-3-diff)
                                        (anc-hit 'mode-0-prefix)
                                        (else 'cold-prefill))))
                          (epistemic-chat-emmu-kv-bump-counter! ekv 5 trejs)
                          (make-ics-emmu-kv-turn-plan
                            mode #t mode anc-dig (and anc-hit #t) canon h-ids m-ids trejs drejs egraph prog-rec))
                        (let* ((sec   (car xs))
                               (hmode (if (fx>= n-sib 2) 'mode-2-sibling 'mode-1-star)))
                          (let-values (((hit-b tr dr)
                                        (epistemic-chat-emmu-kv-lookup-certified
                                          e.arena bindings tenant anc-dig
                                          (ics-org-section-slice-content-digest sec)
                                          hmode e.verify-track has-gdn?)))
                            (if hit-b
                              (lp (cdr xs) (cons (ics-org-section-slice-id sec) hits) misses
                                  (fx+ trejs tr) (fx+ drejs dr))
                              (lp (cdr xs) hits (cons (ics-org-section-slice-id sec) misses)
                                  (fx+ trejs tr) (fx+ drejs dr)))))))))))))))))

;; Compose ALL `'document` cuts in a resolved `OrgContextLayer.` DAG into ONE
;; multi-cut `OrgElementGraph`, optionally executing live ISO GQL multi-hop wake-up
;; and Shannon-Entropy `L0..L3` progressive disclosure (`funs-org-progressive-render` SSOT).
(def (%compose-layer-sections-and-graph
       (res : ics-org-layer-resolution)
       (progressive? : :boolean)
       (wake-ids : :list)
       (k-cap : :fixnum)
       (gql-seed-ids : :list)
       (gql-relations : :t)
       (gql-max-hops : :fixnum))
  (let* ((lg     (ics-org-layer-resolution-layer-graph-opt res))
         (cuts   (if lg (.ref lg 'ordered-cuts) '()))
         (egraph (and (pair? cuts)
                      ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                       'kontinuum/live-emmu-kv cuts #t)))
         (specs  (append (ics-org-layer-resolution-anchor-sections res)
                         (ics-org-layer-resolution-sibling-sections res)
                         (ics-org-layer-resolution-ephemeral-sections res)))
         (gql-wake
          (if (and egraph (pair? gql-seed-ids))
            (ics-resolve-gql-wake-property-ids
              egraph
              ((.@ OrgGqlJumpMaterializer. org-graph-hop-reachable)
               egraph gql-seed-ids gql-relations gql-max-hops))
            '()))
         (eff-wake (append wake-ids gql-wake)))
    (if progressive?
      (let ((prec (ics-project-progressive-org-sections
                    egraph specs wake-ids: eff-wake k-cap: k-cap progressive?: #t)))
        (values (map ics-org-element-spec->section-slice
                     (ics-progressive-projection-receipt-sections prec))
                egraph prec))
      (values (map ics-org-element-spec->section-slice specs) egraph #f))))

(def (epistemic-chat-emmu-kv-plan-org-turn
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-doc-text : :string)
       tenant: (tenant (make-default-ics-tenant-scope))
       source-id: (source-id "session/org-live.org")
       has-gdn-override?: (has-gdn-ov 'auto)) => ics-emmu-kv-turn-plan
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((sections (ics-parse-org-sections-lossless e.plugin-reg org-doc-text))
           (cut      ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-doc-text))
           (egraph   ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                      'kontinuum/live-emmu-kv (list cut) #t)))
      (%plan-org-sections ekv sections egraph #f tenant has-gdn-ov))))

;; Plan directly from a single- or multi-document POO / L1-JSON `OrgContextLayer.` DAG:
;; enforces `InferenceContextEmmuKvContractSchema.` + `InferenceContextEmmuKvChildContractSchema.`
;; + inherited inline `:org-contract` rules FAIL-CLOSED BEFORE any Metal 3 `EMUU-KV` slab blit,
;; composes ALL `ordered-cuts` for zero-copy cross-session ancestor slab inheritance, and
;; optionally applies Shannon-Entropy `L0..L3` progressive disclosure + ISO GQL wake-up.
;; Returns `(values turn-plan layer-resolution)`.
(def (epistemic-chat-emmu-kv-plan-org-layer
       (ekv : epistemic-chat-ics-emmu-kv)
       entry-spec
       (read-source-fn #f)
       tenant: (tenant (make-default-ics-tenant-scope))
       has-gdn-override?: (has-gdn-ov 'auto)
       progressive?: (progressive? #f)
       wake-ids: (wake-ids '())
       k-cap: (k-cap 8)
       gql-seed-ids: (gql-seed-ids '())
       gql-relations: (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops: (gql-max-hops 1))
  (let ((res (ics-resolve-org-contract-layer-dag entry-spec read-source-fn)))
    (if (not (ics-org-layer-resolution-admitted? res))
      (values (make-ics-emmu-kv-turn-plan
                'org-contract-violation-rejected #f (ics-org-layer-resolution-reason res)
                "" #f '() '() '() 0 0 #f #f)
              res)
      (let-values (((sections egraph prog-rec)
                    (%compose-layer-sections-and-graph
                      res progressive? wake-ids k-cap gql-seed-ids gql-relations gql-max-hops)))
        (values (%plan-org-sections ekv sections egraph prog-rec tenant has-gdn-ov) res)))))

;; ============================================================================
;; 2. Live Metal 3 `EMUU-KV` Non-Prefix Org Turn Execution (`K = 1`)
;; ============================================================================

;; Exact `O(blast_radius)` `EMUU-KV` `DRed` causal invalidation (`Theorem OC-3`,
;; `Theorem MLP-3`, `[RED-NEG 104]` / `[RED-NEG-MLP-2]`):
;; compares immutable `raw-content-digest` so `L1 -> L3` progressive wake-up causes
;; ZERO spurious invalidations, while a true raw CST edit invalidates EVERY disclosure
;; variant (`L0..L3`) of the edited section AND all cross-layer `:AFTER:` dependents!
(def (%dred-invalidate-superseded-section!
       (ekv : epistemic-chat-ics-emmu-kv)
       (tenant : ics-tenant-scope)
       (anchor-dig : :string)
       (section-id : :string)
       (new-raw-dig : :string)
       (after-edges : :list)) => :void
  (let* ((st    (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
         (dtag  (ics-tenant-domain-tag-u32 tenant))
         (bs    (vector-ref st 0))
         (edited?
          (let lp ((xs bs))
            (and (pair? xs)
                 (let ((bn (:- (car xs) ics-emmu-kv-slot-binding)))
                   (or (and (fx= (ics-emmu-kv-slot-binding-domain-tag bn) dtag)
                            (string=? (ics-emmu-kv-slot-binding-anchor-digest bn) anchor-dig)
                            (string=? (ics-emmu-kv-slot-binding-section-id bn) section-id)
                            (not (string=? (ics-emmu-kv-slot-binding-raw-content-digest bn) new-raw-dig)))
                       (lp (cdr xs))))))))
    (when edited?
      (let ((blast (ics-compute-org-dred-blast-radius after-edges (list section-id))))
        (for-each
          (lambda (b)
            (using (bn b :- ics-emmu-kv-slot-binding)
              (when (and (fx= bn.domain-tag dtag)
                         (string=? bn.anchor-digest anchor-dig)
                         (member bn.section-id blast)
                         (not (and (string=? bn.section-id section-id)
                                   (string=? bn.raw-content-digest new-raw-dig))))
                (epistemic-chat-emmu-kv-dred-invalidate! ekv bn.slot-id 1))))
          bs))))
  (void))

(def (%ensure-anchor-emmu-mounted!
       (ekv : epistemic-chat-ics-emmu-kv)
       sess prog pool topo
       (tenant : ics-tenant-scope)
       (anchor : ics-org-section-slice)
       (has-gdn? : :boolean))
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((anc-dig (ics-org-section-slice-content-digest anchor))
           (st      (atomic-box-ref e.state-box (memory-order acquire))))
      (let-values (((hit-b _tr _dr)
                    (epistemic-chat-emmu-kv-lookup-certified
                      e.arena (vector-ref st 0) tenant anc-dig anc-dig
                      'mode-0-prefix e.verify-track has-gdn?)))
        (if (and hit-b (ics-emmu-kv-slab? (ics-emmu-kv-slot-binding-emmu-slab-opt hit-b)))
          ;; Deferred single-pass mount: Anchor slab will be mounted ONCE either before
          ;; a missed sibling prefill or during the final assembly mount (zero redundant CB!).
          (values hit-b 0 (ics-emmu-kv-slot-binding-token-len hit-b) 0.0 0.0)
          (let* ((tp0  (%now-ms))
                 (toks (ics-session-encode-anchor-tokens sess (ics-org-section-slice-raw-text anchor)))
                 (len  (length toks))
                 (s32  (%list->s32 toks)))
            (model-session-reset! sess)
            ;; Theorem SL-3 & `[RED-NEG-SL-2]`: slab capture MUST enforce uniform per-layer KV geometry!
            (with-six-law-oopp-context
              (lambda () (model-session-prefill-delta! sess s32 len))
              verify-track: (%emmu-verify-track->six-law e.verify-track)
              capturing-emmu-slab?: #t)
            (let* ((pfms (flmax 0.0 (fl- (%now-ms) tp0)))
                   (tb0  (%now-ms))
                   (gsb  (ics-capture-emmu-kv-slab! prog topo 0 len))
                   (gid  (if (and has-gdn? pool)
                           (gdn-pool-alloc-and-snapshot!
                             pool -1 1 (if (pair? toks) (car (reverse toks)) 0))
                           -1))
                   (bms  (flmax 0.0 (fl- (%now-ms) tb0)))
                   (bn   (epistemic-chat-emmu-kv-publish-slot!
                           ekv tenant (ics-org-section-slice-id anchor) anc-dig anc-dig
                           0 toks len gsb gid (ics-emmu-kv-slab-total-bytes gsb)
                           raw-content-digest: (ics-org-section-slice-raw-content-digest anchor)
                           disclosure-level: (ics-org-section-slice-disclosure-level anchor))))
              (unless bn
                (ics-free-emmu-kv-slab! prog gsb)
                (when (and pool (fx>= gid 0)) (gdn-pool-release-slot! pool gid))
                (error "epistemic-chat-emmu-kv: UMA budget / EMUU-KV arena full on Anchor"))
              (values bn len 0 bms pfms))))))))

(def (%resolve-section-emmu-binding!
       (ekv : epistemic-chat-ics-emmu-kv)
       sess prog pool topo
       (tenant : ics-tenant-scope)
       (anc-bn : ics-emmu-kv-slot-binding)
       (sec : ics-org-section-slice)
       (hmode : :symbol)
       (has-gdn? : :boolean)
       (after-edges : :list))
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((anc-dig (ics-emmu-kv-slot-binding-anchor-digest anc-bn))
           (p-anc   (ics-emmu-kv-slot-binding-token-len anc-bn))
           (sid     (ics-org-section-slice-id sec))
           (sdig    (ics-org-section-slice-content-digest sec))
           (rdig    (ics-org-section-slice-raw-content-digest sec))
           (dlev    (ics-org-section-slice-disclosure-level sec))
           (st      (atomic-box-ref e.state-box (memory-order acquire))))
      (let-values (((hit-b _tr _dr)
                    (epistemic-chat-emmu-kv-lookup-certified
                      e.arena (vector-ref st 0) tenant anc-dig sdig
                      hmode e.verify-track has-gdn?)))
        (if (and hit-b (ics-emmu-kv-slab? (ics-emmu-kv-slot-binding-emmu-slab-opt hit-b)))
          (begin
            (epistemic-chat-emmu-kv-bump-counter! ekv 3 1)
            (values hit-b 0 (ics-emmu-kv-slot-binding-token-len hit-b) 0.0 0.0))
          (begin
            (%dred-invalidate-superseded-section! ekv tenant anc-dig sid rdig after-edges)
            (let ((tb0 (%now-ms)))
              (unless (ics-mount-emmu-kv-slab!
                        prog topo (ics-emmu-kv-slot-binding-emmu-slab-opt anc-bn) 0 p-anc)
                (error "epistemic-chat-emmu-kv: anchor mount failed before section prefill" sid))
              (when has-gdn?
                (%restore-gdn-or-fail! pool (ics-emmu-kv-slot-binding-gdn-slot-id anc-bn)))
              (gpu-prog-set-pos! prog p-anc)
              (let* ((b1   (flmax 0.0 (fl- (%now-ms) tb0)))
                     (tp0  (%now-ms))
                     (toks (model-session-encode-text sess (ics-org-section-slice-raw-text sec)))
                     (slen (length toks))
                     (s32  (%list->s32 toks)))
                ;; Theorem SL-3 & `[RED-NEG-SL-2]`: slab capture MUST enforce uniform per-layer KV geometry!
                (with-six-law-oopp-context
                  (lambda () (model-session-prefill-delta! sess s32 (fx+ p-anc slen)))
                  verify-track: (%emmu-verify-track->six-law e.verify-track)
                  capturing-emmu-slab?: #t)
                (let* ((pm1 (flmax 0.0 (fl- (%now-ms) tp0)))
                       (tb1 (%now-ms))
                       (gsb (ics-capture-emmu-kv-slab! prog topo p-anc slen))
                       (gid (if (and has-gdn? pool)
                              (gdn-pool-alloc-and-snapshot!
                                pool -1 1 (if (pair? toks) (car (reverse toks)) 0))
                              -1))
                       (b2  (flmax 0.0 (fl- (%now-ms) tb1)))
                       (nb  (epistemic-chat-emmu-kv-publish-slot!
                              ekv tenant sid anc-dig sdig
                              1 toks slen gsb gid (ics-emmu-kv-slab-total-bytes gsb)
                              raw-content-digest: rdig
                              disclosure-level: dlev)))
                  (epistemic-chat-emmu-kv-bump-counter! ekv 4 1)
                  (unless nb
                    (ics-free-emmu-kv-slab! prog gsb)
                    (when (and pool (fx>= gid 0)) (gdn-pool-release-slot! pool gid))
                    (error "epistemic-chat-emmu-kv: UMA budget / EMUU-KV arena full on section" sid))
                  (values nb slen 0 (fl+ b1 b2) pm1))))))))))

;; Theorem OG-1a..1c (`ZeroRecompileMorphAndOrgGqlMconeSafety.lean`):
;; Project exact mounted `EMUU-KV` token spans `((section-id tok-start tok-end stratum dlevel) ...)`
;; for Stratum-0 anchors, awakened `L3` sections, and explicit ISO GQL-reachable IDs into sorted
;; unique physical `Super32` block indices `[floor(tok-start/32) .. floor((tok-end - 1)/32)]`.
(def (epistemic-chat-emmu-kv-project-span-anchors
       (mounted-spans : :list)
       gql-anchor-ids: (gql-ids : :list := '())) => :list
  (let ((seen (make-hash-table-eqv))
        (out  '()))
    (for-each
      (lambda (sp)
        (let* ((sid  (list-ref sp 0))
               (t0   (:- (list-ref sp 1) :fixnum))
               (t1   (:- (list-ref sp 2) :fixnum))
               (str  (:- (list-ref sp 3) :fixnum))
               (dlv  (list-ref sp 4)))
          (when (and (fx< t0 t1)
                     (or (fx= str 0)
                         (eq? dlv 'l3)
                         (member sid gql-ids)))
            (let ((b0 (fxarithmetic-shift-right t0 5))
                  (b1 (fxarithmetic-shift-right (fx- t1 1) 5)))
              (do ((b b0 (fx+ b 1))) ((fx> b b1))
                (unless (hash-get seen b)
                  (hash-put! seen b #t)
                  (set! out (cons b out))))))))
      mounted-spans)
    (c4-stable-sort out fx<)))

;; Auto-sync exact mounted `ISO GQL` + `Stratum-0` `Super32` anchor blocks into `drv`'s
;; attached Law 7 `CertifiedSuper32AttentionBank.` (if present on `C4RewriterStack.`).
(def (%sync-certified-org-anchors! (drv : epistemic-chat-driver) (anchor-blocks : :list)) => :fixnum
  (let ((bank (c4-rewriter-stack-active-certified-super32 (epistemic-chat-driver-c4-stack drv))))
    (if (certified-super32-bank? bank)
      (certified-super32-bank-set-org-anchors! (:- bank certified-super32-bank) anchor-blocks)
      0)))

;; Single-Source-of-Truth Metal 3 `EMUU-KV` Mounting of Resolved OrgContext Sections:
;; mounts Stratum-0 Anchor + canonical sibling slabs (reusing warm slabs with `0` prefill),
;; optionally prefills a trailing `query-prefix-toks`, computes exact physical `mounted-spans`,
;; and AUTOMATICALLY uploads `ISO GQL` + `Stratum-0` `Super32` anchor blocks to silicon!
;; Shared by BOTH `B = 1` serial `%run-org-sections!` AND `K = 1` `OrgGqlMconeCompiler.`!
(def (epistemic-chat-emmu-kv-mount-org-sections!
       (ekv : epistemic-chat-ics-emmu-kv)
       (sections : :list)
       egraph
       prog-rec
       (tenant : ics-tenant-scope)
       query-prefix-toks: (q-pf-toks : :list := '())
       gql-anchor-ids:    (gql-anchor-ids : :list := '())
       require-exact-kv?: (req-exact-kv? : :boolean := #f))
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (unless (and (epistemic-chat-ics-bridge? e.bridge-opt)
                 (epistemic-chat-driver?
                   (epistemic-chat-ics-bridge-chat-drv-opt (:- e.bridge-opt epistemic-chat-ics-bridge)))
                 (ics-gpu-topology? e.topology-opt))
      (error "epistemic-chat-emmu-kv-mount-org-sections!: requires live EpistemicChatIcsBridge"))
    (let* ((br       (:- e.bridge-opt epistemic-chat-ics-bridge))
           (drv      (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (pool     (cross-turn-cartridge-manager-pool (epistemic-chat-driver-cartridge drv)))
           (topo     (:- e.topology-opt ics-gpu-topology))
           (has-gdn? (ics-gpu-topology-has-gdn-layers? topo))
           (plan     (%plan-org-sections ekv sections egraph prog-rec tenant 'auto)))
      (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
      (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
      (if (not (ics-emmu-kv-turn-plan-admitted? plan))
        (values plan 0 '() '() '() 0 0 0.0 0.0)
        (let-values (((anchor _sibs) (ics-partition-org-sections sections)))
            (let ((plan (if (and req-exact-kv? (not has-gdn?) (fx>= (length (ics-emmu-kv-turn-plan-canonical-sections plan)) 2))
                          (let-values (((a0 s0) (ics-partition-org-sections sections)))
                            (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                              ekv a0 (ics-emmu-kv-turn-plan-canonical-sections plan) tenant egraph prog-rec has-gdn?: #f))
                          plan)))
              (let* ((after-edges (ics-org-sections-after-edges sections))
                     (canon       (ics-emmu-kv-turn-plan-canonical-sections plan))
                     (exact-chn?  (and (or has-gdn? req-exact-kv?) (fx>= (length canon) 2)))
                     (hmode       (if (fx>= (length canon) 2) 'mode-2-sibling 'mode-1-star))
                     (keep-unif?  (or req-exact-kv?
                                      (certified-super32-bank?
                                        (c4-rewriter-stack-active-certified-super32
                                          (epistemic-chat-driver-c4-stack drv)))))
                     ;; Pre-check SWA wraparound BEFORE capturing slabs (`0` wasted prefill / UMA RAM!):
                     (swa-over?   (let ((m-swa (ics-gpu-topology-swa-window topo)))
                                    (and (fx> m-swa 0)
                                         (let* ((all-s  (cons anchor canon))
                                                (stoks  (cons (ics-session-encode-anchor-tokens sess (ics-org-section-slice-raw-text anchor))
                                                              (map (lambda (s) (model-session-encode-text sess (ics-org-section-slice-raw-text s))) canon)))
                                                (tot-c  (let lp ((xs stoks) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (length (car xs)))))))
                                                (tot-a  (fx+ tot-c (length q-pf-toks))))
                                           (and (not (ics-emmu-kv-slab-mount-admissible? topo 0 tot-c (fxmax 1 tot-a)))
                                                (vector all-s stoks tot-c tot-a)))))))
                (if swa-over?
                  (let* ((all-s (vector-ref swa-over? 0))
                         (stoks (vector-ref swa-over? 1))
                         (tot-a (vector-ref swa-over? 3))
                         (msp   (let lp ((ss all-s) (ts stoks) (cur 0) (acc '()))
                                  (if (null? ss) (reverse acc)
                                    (let* ((s  (:- (car ss) ics-org-section-slice))
                                           (ln (length (car ts))))
                                      (lp (cdr ss) (cdr ts) (fx+ cur ln)
                                          (cons (list (ics-org-section-slice-id s) cur (fx+ cur ln)
                                                      (ics-org-section-slice-emmu-stratum s)
                                                      (ics-org-section-slice-disclosure-level s))
                                                acc))))))
                         (ablks (epistemic-chat-emmu-kv-project-span-anchors msp gql-anchor-ids: gql-anchor-ids))
                         (ctoks (append (apply append stoks) q-pf-toks))
                         (tp0   (%now-ms)))
                    (model-session-reset! sess)
                    (when (fx> tot-a 0)
                      (with-six-law-oopp-context
                        (lambda () (model-session-prefill-delta! sess (%list->s32 ctoks) tot-a))
                        verify-track: (if keep-unif? +six-law-track-flat-strict-zero-ulp+ (%emmu-verify-track->six-law e.verify-track))
                        capturing-emmu-slab?: keep-unif?))
                    (%sync-certified-org-anchors! drv ablks)
                    (values plan tot-a ctoks msp ablks tot-a 0 0.0 (flmax 0.0 (fl- (%now-ms) tp0))))
                  (let-values (((anc-bn ordered-bns pf-tot sk-tot bl-ms pf-ms)
                                (if exact-chn?
                                  (epistemic-chat-emmu-kv-mount-gdn-prefix-chain!
                                    ekv sess prog pool topo tenant anchor canon after-edges (length q-pf-toks)
                                    has-gdn?: has-gdn?)
                                  (let ((pf 0) (sk 0) (bl 0.0) (pm 0.0) (sbs '()))
                                    (let-values (((ab ap as abl apm)
                                                  (%ensure-anchor-emmu-mounted! ekv sess prog pool topo tenant anchor has-gdn?)))
                                      (set! pf (fx+ pf ap)) (set! sk (fx+ sk as))
                                      (set! bl (fl+ bl abl)) (set! pm (fl+ pm apm))
                                      (let ((ad (ics-emmu-kv-slot-binding-anchor-digest ab)))
                                        (for-each
                                          (lambda (sec)
                                            (%dred-invalidate-superseded-section!
                                              ekv tenant ad (ics-org-section-slice-id sec)
                                              (ics-org-section-slice-raw-content-digest sec) after-edges))
                                          canon))
                                      (for-each
                                        (lambda (sec)
                                          (let-values (((bn spf ssk sbl spm)
                                                        (%resolve-section-emmu-binding!
                                                          ekv sess prog pool topo tenant ab sec hmode has-gdn? after-edges)))
                                            (set! pf (fx+ pf spf)) (set! sk (fx+ sk ssk))
                                            (set! bl (fl+ bl sbl)) (set! pm (fl+ pm spm))
                                            (set! sbs (cons bn sbs))))
                                        canon)
                                      (values ab (reverse sbs) pf sk bl pm))))))
                    (let* ((p-anc       (ics-emmu-kv-slot-binding-token-len anc-bn))
                           (sum-sec     (let lp ((xs ordered-bns) (acc 0))
                                          (if (null? xs) acc
                                              (lp (cdr xs) (fx+ acc (ics-emmu-kv-slot-binding-token-len (car xs)))))))
                           (tot-ctx     (fx+ p-anc sum-sec))
                           (q-pf-n      (length q-pf-toks))
                           (tot-all     (fx+ tot-ctx q-pf-n))
                           (pin-ids     (cons (ics-emmu-kv-slot-binding-slot-id anc-bn)
                                              (map ics-emmu-kv-slot-binding-slot-id ordered-bns)))
                           (mounted-sp
                            (let lp-m ((xs ordered-bns) (cur p-anc)
                                       (acc (list (list (ics-emmu-kv-slot-binding-section-id anc-bn)
                                                        0 p-anc 0
                                                        (ics-emmu-kv-slot-binding-disclosure-level anc-bn)))))
                              (if (null? xs)
                                (reverse acc)
                                (let* ((bn (car xs))
                                       (ln (ics-emmu-kv-slot-binding-token-len bn)))
                                  (lp-m (cdr xs) (fx+ cur ln)
                                        (cons (list (ics-emmu-kv-slot-binding-section-id bn)
                                                    cur (fx+ cur ln) 1
                                                    (ics-emmu-kv-slot-binding-disclosure-level bn))
                                              acc))))))
                           (anc-blks    (epistemic-chat-emmu-kv-project-span-anchors
                                          mounted-sp gql-anchor-ids: gql-anchor-ids))
                           (ctx-toks    (append (ics-emmu-kv-slot-binding-token-ids anc-bn)
                                                (apply append (map ics-emmu-kv-slot-binding-token-ids ordered-bns))
                                                q-pf-toks)))
                      (epistemic-chat-emmu-kv-set-pins! ekv pin-ids)
                      (unless exact-chn?
                        (let ((tb0 (%now-ms)))
                          (unless (ics-mount-emmu-kv-slab!
                                    prog topo (ics-emmu-kv-slot-binding-emmu-slab-opt anc-bn) 0 (fxmax 1 tot-all))
                            (error "epistemic-chat-emmu-kv: final anchor EMUU-KV mount rejected" tot-all))
                          (let lp ((xs ordered-bns) (cursor p-anc))
                            (when (pair? xs)
                              (let* ((bn  (car xs))
                                     (len (ics-emmu-kv-slot-binding-token-len bn)))
                                (unless (ics-mount-emmu-kv-slab!
                                          prog topo (ics-emmu-kv-slot-binding-emmu-slab-opt bn) cursor (fxmax 1 tot-all))
                                  (error "epistemic-chat-emmu-kv: section EMUU-KV mount rejected" cursor len tot-all))
                                (when (and has-gdn? (fx= (length ordered-bns) 1))
                                  (%restore-gdn-or-fail! pool (ics-emmu-kv-slot-binding-gdn-slot-id bn)))
                                (lp (cdr xs) (fx+ cursor len)))))
                          (gpu-prog-set-pos! prog tot-ctx)
                          (set! bl-ms (fl+ bl-ms (flmax 0.0 (fl- (%now-ms) tb0))))))
                      (when (fx> q-pf-n 0)
                        (let* ((q-s32     (%list->s32 q-pf-toks))
                               (org-spans (let lp-sp ((xs mounted-sp) (acc '()))
                                            (if (null? xs) (reverse acc)
                                              (let ((sp (car xs)))
                                                (lp-sp (cdr xs)
                                                       (if (or (fx= (list-ref sp 3) 0) (eq? (list-ref sp 4) 'l3))
                                                         (cons (cons (list-ref sp 1) (list-ref sp 2)) acc)
                                                         acc))))))
                               (tp0       (%now-ms)))
                          (with-six-law-oopp-context
                            (lambda () (model-session-prefill-delta! sess q-s32 tot-all))
                            verify-track: (if keep-unif?
                                            +six-law-track-flat-strict-zero-ulp+
                                            (%emmu-verify-track->six-law e.verify-track))
                            capturing-emmu-slab?: keep-unif?
                            org-spine-spans: org-spans)
                          (set! pf-ms  (fl+ pf-ms (flmax 0.0 (fl- (%now-ms) tp0))))
                          (set! pf-tot (fx+ pf-tot q-pf-n))))
                      (%sync-certified-org-anchors! drv anc-blks)
                      (values plan tot-all ctx-toks mounted-sp anc-blks pf-tot sk-tot bl-ms pf-ms)))))))))))

(def (%run-org-sections!
       (ekv : epistemic-chat-ics-emmu-kv)
       (sections : :list)
       egraph
       prog-rec
       (fallback-text : :t)
       (query-text : :string)
       (max-tokens : :fixnum)
       (tenant : ics-tenant-scope)
       gql-anchor-ids: (gql-anchor-ids : :list := '())) => ics-emmu-kv-turn-report
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (unless (and (epistemic-chat-ics-bridge? e.bridge-opt)
                 (epistemic-chat-driver?
                   (epistemic-chat-ics-bridge-chat-drv-opt (:- e.bridge-opt epistemic-chat-ics-bridge)))
                 (ics-gpu-topology? e.topology-opt))
      (error "epistemic-chat-emmu-kv: requires live EpistemicChatIcsBridge"))
    (let* ((br     (:- e.bridge-opt epistemic-chat-ics-bridge))
           (drv    (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
           (sess   (epistemic-chat-driver-sess drv))
           (q-toks (model-session-encode-text sess query-text))
           (q-len  (length q-toks))
           (q-pf-n (fx- q-len 1)))
      (when (fx< q-len 2)
        (error "epistemic-chat-emmu-kv: query must tokenize to >= 2 tokens" q-len))
      (let-values (((plan tot-all ctx-toks _msp _ablks pf-tot sk-tot bl-ms pf-ms)
                    (epistemic-chat-emmu-kv-mount-org-sections!
                      ekv sections egraph prog-rec tenant
                      query-prefix-toks: (%take-first q-toks q-pf-n)
                      gql-anchor-ids: gql-anchor-ids)))
        (if (not (ics-emmu-kv-turn-plan-admitted? plan))
          (let* ((tp0      (%now-ms))
                 (raw-txt  (if (string? fallback-text)
                             fallback-text
                             (string-join (map ics-org-section-slice-raw-text sections) "")))
                 (all-toks (append (model-session-encode-text sess raw-txt) q-toks))
                 (n        (length all-toks))
                 (n-pf     (fx- n 1))
                 (s32      (%list->s32 (%take-first all-toks n-pf))))
            (model-session-reset! sess)
            (with-six-law-oopp-context
              (lambda () (model-session-prefill-delta! sess s32 n-pf))
              verify-track: (%emmu-verify-track->six-law e.verify-track)
              capturing-emmu-slab?: #f)
            (let ((fpfms (flmax 0.0 (fl- (%now-ms) tp0))))
              (set! (epistemic-chat-driver-cur-tok drv) (list-ref all-toks n-pf))
              (set! (epistemic-chat-driver-tape-ids drv) all-toks)
              (%seed-wave-drafters! drv all-toks)
              (let-values (((rtxt rids dms nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                (let ((st (atomic-box-ref e.state-box (memory-order acquire))))
                  (make-ics-emmu-kv-turn-report
                    plan rtxt rids n n-pf 0 0.0 fpfms dms nanc
                    (vector-ref st 1) (length (vector-ref st 0)) (vector-ref st 6))))))
          (let ((full-tape (append ctx-toks (list (list-ref q-toks q-pf-n)))))
            (set! (epistemic-chat-driver-cur-tok drv) (list-ref q-toks q-pf-n))
            (set! (epistemic-chat-driver-tape-ids drv) full-tape)
            (%seed-wave-drafters! drv full-tape)
            (let-values (((rtxt rids dms nanc) (epistemic-chat-generate-turn! drv max-tokens)))
              (epistemic-chat-emmu-kv-set-pins! ekv '())
              (let ((st (atomic-box-ref e.state-box (memory-order acquire))))
                (make-ics-emmu-kv-turn-report
                  plan rtxt rids (fx+ tot-all 1) pf-tot sk-tot
                  bl-ms pf-ms dms nanc
                  (vector-ref st 1) (length (vector-ref st 0)) (vector-ref st 6))))))))))

(def (epistemic-chat-emmu-kv-run-org-turn!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-doc-text : :string)
       (query-text : :string)
       (max-tokens : :fixnum)
       tenant: (tenant (make-default-ics-tenant-scope))
       source-id: (source-id "session/org-live.org")) => ics-emmu-kv-turn-report
  (let* ((sections (ics-parse-org-sections-lossless (epistemic-chat-ics-emmu-kv-plugin-reg ekv) org-doc-text))
         (cut      ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-doc-text))
         (egraph   ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                    'kontinuum/live-emmu-kv (list cut) #t)))
    (%run-org-sections! ekv sections egraph #f org-doc-text query-text max-tokens tenant)))

;; Execute a live `EMUU-KV` turn directly from a single- or multi-document POO / L1-JSON
;; `OrgContextLayer.` DAG (e.g. `shared-base/session-east.layer.json` + `session-west.layer.json`).
;; Hard `:org-contract`, child-shadow, or track-downgrade violations fail closed with ZERO GPU
;; prefill/blit (`[RED-NEG 102]`, `[RED-NEG-MLP-1]`). Supports cross-session zero-copy ancestor
;; slab inheritance and Shannon-Entropy `L0..L3` progressive disclosure + ISO GQL wake-up!
(def (epistemic-chat-emmu-kv-run-org-layer!
       (ekv : epistemic-chat-ics-emmu-kv)
       entry-spec
       read-source-fn
       (query-text : :string)
       (max-tokens : :fixnum)
       tenant: (tenant (make-default-ics-tenant-scope))
       progressive?: (progressive? #f)
       wake-ids: (wake-ids '())
       k-cap: (k-cap 8)
       gql-seed-ids: (gql-seed-ids '())
       gql-relations: (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops: (gql-max-hops 1))
  (let ((res (ics-resolve-org-contract-layer-dag entry-spec read-source-fn)))
    (if (not (ics-org-layer-resolution-admitted? res))
      (let ((st   (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
            (plan (make-ics-emmu-kv-turn-plan
                    'org-contract-violation-rejected #f (ics-org-layer-resolution-reason res)
                    "" #f '() '() '() 0 0 #f #f)))
        (values (make-ics-emmu-kv-turn-report
                  plan "" '() 0 0 0 0.0 0.0 0.0 0
                  (vector-ref st 1) (length (vector-ref st 0)) (vector-ref st 6))
                res))
      (let-values (((sections egraph prog-rec)
                    (%compose-layer-sections-and-graph
                      res progressive? wake-ids k-cap gql-seed-ids gql-relations gql-max-hops)))
        (let ((gql-aids (if (and egraph (pair? gql-seed-ids))
                          (ics-resolve-gql-wake-property-ids
                            egraph
                            ((.@ OrgGqlJumpMaterializer. org-graph-hop-reachable)
                             egraph gql-seed-ids gql-relations gql-max-hops))
                          wake-ids)))
          (values (%run-org-sections! ekv sections egraph prog-rec #f query-text max-tokens tenant
                                      gql-anchor-ids: gql-aids)
                  res))))))

(def (epistemic-chat-emmu-kv-dual-gql-jump
       (plan : ics-emmu-kv-turn-plan)
       (seed-ids : :list)
       (allowed-relations : :t)
       (max-hops : :fixnum)
       (pyramidal-wake-ids : :list)
       (k-cap : :fixnum)
       (writeback-src : :string))
  ((.@ OrgGqlJumpMaterializer. org-graph-dual-channel-jump)
   (ics-emmu-kv-turn-plan-org-element-graph plan)
   seed-ids allowed-relations max-hops pyramidal-wake-ids k-cap writeback-src))

;; Law 1 (`BPAT`) Exact Prefill Receipt for any `ics-emmu-kv-turn-report`.
(def (epistemic-chat-emmu-kv-report-bpat
       (ekv : epistemic-chat-ics-emmu-kv)
       (rep : ics-emmu-kv-turn-report)
       (model-weight-bytes : :integer)
       observer-bytes: (observer-bytes : :integer := 0))
  (let* ((topo    (epistemic-chat-ics-emmu-kv-topology-opt ekv))
         (kv-bpt  (if (ics-gpu-topology? topo)
                    (ics-topology-emmu-kv-slab-byte-size (:- topo ics-gpu-topology) 1)
                    0))
         (sk-toks (ics-emmu-kv-turn-report-skipped-prefill-toks rep))
         (blit-b  (* sk-toks kv-bpt)))
    (six-law-compute-prefill-bpat
      (ics-emmu-kv-turn-report-logical-prompt-toks rep)
      (ics-emmu-kv-turn-report-prefill-toks rep)
      sk-toks
      model-weight-bytes
      kv-bpt
      blit-b
      observer-bytes)))

(.def (EpistemicChatIcsEmmuKv. self [AlgorithmEngineBase.])
  feature-name:           'residency-epistemic-chat-ics-native-emmu-kv
  implementation-name:    'emmu-direct-arena-seqlock-dred-and-metal-slab-bridge
  zero-ulp-exact?:        #t
  zero-prefix-shackle?:   #t
  backed-by-emmu-kv?:     #t
  open:                   open-epistemic-chat-emmu-kv
  arena:                  epistemic-chat-emmu-kv-arena
  parse-org-sections:     ics-parse-org-sections-lossless
  canonical-sort:         ics-canonical-sort-sections
  publish-slot!:          epistemic-chat-emmu-kv-publish-slot!
  dred-invalidate!:       epistemic-chat-emmu-kv-dred-invalidate!
  evict-slot!:            epistemic-chat-emmu-kv-evict-slot!
  plan-org-turn:          epistemic-chat-emmu-kv-plan-org-turn
  plan-org-layer:         epistemic-chat-emmu-kv-plan-org-layer
  run-org-turn!:          epistemic-chat-emmu-kv-run-org-turn!
  run-org-layer!:         epistemic-chat-emmu-kv-run-org-layer!
  dual-gql-jump:          epistemic-chat-emmu-kv-dual-gql-jump
  close!:                 epistemic-chat-emmu-kv-close!
  stats:                  epistemic-chat-emmu-kv-stats)
