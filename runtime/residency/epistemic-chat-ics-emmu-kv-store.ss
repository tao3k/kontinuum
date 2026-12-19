;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
;;;
;;; Native `EMUU-KV` Plane-A/Plane-B Store & Algebraic Gates connecting
;;; `Runtime.InferenceContext` directly onto Kontinuum's real `Runtime.EmmuKv`
;;; (`emmu-direct-arena` still-pinned wait-free seqlock + hardware `domain-tag`
;;; tenant fence + `DRed` causal invalidation + `emmu-evict-slot-direct!`).
;;;
;;; Formal Proofs: `SiliconEmmuKvSlabReuseSafety.lean` (Theorems 1..6 &
;;; `[RED-NEG 96..101]`) + `ics_silicon_emmu_kv_slab_spec.qnt`.
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals, ZERO hardcoded model dimensions or paths.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .ref)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/parser-plugin-bridge
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/objects
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge)

(export
  (struct-out ics-tenant-scope)
  (struct-out ics-org-section-slice)
  (struct-out ics-emmu-kv-slot-binding)
  (struct-out ics-emmu-kv-turn-plan)
  (struct-out ics-emmu-kv-turn-report)
  (struct-out epistemic-chat-ics-emmu-kv)
  make-default-ics-tenant-scope
  ics-tenant-domain-tag-u32
  ics-make-emmu-h-spine-u8
  ics-org-element-spec->section-slice
  ics-parse-org-sections-lossless
  ics-partition-org-sections
  ics-org-sections-after-edges
  ics-canonical-sort-sections
  ics-mode-two-reorder-admissible?
  ics-maxwell-blit-admissible?
  open-epistemic-chat-emmu-kv
  epistemic-chat-emmu-kv-arena
  epistemic-chat-emmu-kv-lookup-certified
  epistemic-chat-emmu-kv-bump-counter!
  epistemic-chat-emmu-kv-set-pins!
  epistemic-chat-emmu-kv-publish-slot!
  epistemic-chat-emmu-kv-dred-invalidate!
  epistemic-chat-emmu-kv-evict-slot!
  epistemic-chat-emmu-kv-close!
  epistemic-chat-emmu-kv-stats)

(def (%cas-update! (box :~ atomic-box?) (fn : :procedure))
  (let loop ()
    (let* ((old (atomic-box-ref box (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
        nxt
        (loop)))))

(def (%u8-eq32? (a : :u8vector) (b : :u8vector)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i 32) #t)
      ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
      (else #f))))

(def (%put-u64-le! (dst : :u8vector) (off : :fixnum) (val : :integer)) => :void
  (do ((k 0 (fx+ k 1))) ((fx>= k 8))
    (u8vector-set! dst (fx+ off k) (bitwise-and (arithmetic-shift val (fx* -8 k)) #xFF)))
  (void))

;; Cross-tenant & anchor-digest isolation scope (`[RED-NEG 98]`, `EMUU-KV` + Lab).
(defstruct ics-tenant-scope
  ((domain-id          : :string)
   (principal-id       : :string)
   (restriction-digest : :string))
  transparent: #t
  final: #t)

(def (make-default-ics-tenant-scope
       domain-id: (dom "kontinuum/default")
       principal-id: (prin "local-user")
       restriction-digest: (rest "restrict-none")) => ics-tenant-scope
  (make-ics-tenant-scope dom prin rest))

;; Deterministic positive 32-bit `EMUU-KV` Plane-A hardware `domain-tag` (`>= 1`).
(def (ics-tenant-domain-tag-u32 (tenant : ics-tenant-scope)) => :fixnum
  (let ((h (c4-fnv1a-64-string (ics-tenant-scope-domain-id tenant))))
    (fx+ 1 (bitwise-and h #x3FFFFFFE))))

;; Deterministic 32-byte `EMUU-KV` Plane-A `h-spine` (`u8vector 32`) from
;; `(anchor-digest, content-digest)` across 4 domain-separated FNV-64 lanes.
(def (ics-make-emmu-h-spine-u8 (anchor-dig : :string) (content-dig : :string)) => :u8vector
  (let ((out (make-u8vector 32 0)))
    (%put-u64-le! out 0  (c4-fnv1a-64-string (string-append "sp0|" anchor-dig "|" content-dig)))
    (%put-u64-le! out 8  (c4-fnv1a-64-string (string-append "sp1|" content-dig "|" anchor-dig)))
    (%put-u64-le! out 16 (c4-fnv1a-64-string (string-append "sp2|" anchor-dig)))
    (%put-u64-le! out 24 (c4-fnv1a-64-string (string-append "sp3|" content-dig)))
    out))

(def (%make-ghost-sig-u8 (content-dig : :string)) => :u8vector
  (let ((out (make-u8vector 16 0)))
    (%put-u64-le! out 0 (c4-fnv1a-64-string (string-append "gh0|" content-dig)))
    (%put-u64-le! out 8 (c4-fnv1a-64-string (string-append "gh1|" content-dig)))
    out))

;; One Org Elements section projected single-pass via `agentic-ai-lab` Orgize
;; `org-scan-projection-document` with explicit `:EMUU_STRATUM:`, `:C4_RANK:`,
;; `:AFTER:` / `:DEPENDS_ON:` causal edges, and disclosure-level-tagged digest
;; (`raw-content-digest` stays immutable for exact Mode-3 DRed across L1->L3 wake-up!).
(defstruct ics-org-section-slice
  ((id                 : :string)
   (source-path        : :string)
   (emmu-stratum       : :fixnum)
   (c4-rank            : :fixnum)
   (after-ids          : :list)
   (disclosure-level   : :symbol)
   (content-digest     : :string)
   (raw-content-digest : :string)
   (byte-start         : :fixnum)
   (byte-end           : :fixnum)
   (raw-text           : :string))
  transparent: #t
  final: #t)

;; Binding pairing one live `emmu-direct-arena` slot (`slot-id`) with its
;; Metal 3 `EMUU-KV` physical slab (`ics-emmu-kv-slab`) and optional GDN slot.
(defstruct ics-emmu-kv-slot-binding
  ((slot-id            : :fixnum)
   (arena-gen          : :integer)
   (section-id         : :string)
   (content-digest     : :string)
   (raw-content-digest : :string)
   (disclosure-level   : :symbol)
   (anchor-digest      : :string)
   (domain-id          : :string)
   (principal-id       : :string)
   (restriction-digest : :string)
   (domain-tag         : :fixnum)
   (h-spine            : :u8vector)
   (token-ids          : :list)
   (token-len          : :fixnum)
   (emmu-slab-opt      : :t)
   (gdn-slot-id        : :fixnum)
   (slab-bytes         : :integer)
   (pinned?            : :boolean))
  transparent: #t
  final: #t)

(defstruct ics-emmu-kv-turn-plan
  ((mode                 : :symbol)
   (admitted?            : :boolean)
   (reason               : :symbol)
   (anchor-digest        : :string)
   (anchor-hit?          : :boolean)
   (canonical-sections   : :list)
   (hit-section-ids      : :list)
   (miss-section-ids     : :list)
   (rejected-tenant-hits : :fixnum)
   (dred-rejected-hits   : :fixnum)
   (org-element-graph    : :t)
   (progressive-receipt  : :t))
  transparent: #t
  final: #t)

(defstruct ics-emmu-kv-turn-report
  ((plan                 : ics-emmu-kv-turn-plan)
   (reply-text           : :string)
   (reply-ids            : :list)
   (logical-prompt-toks  : :fixnum)
   (prefill-toks         : :fixnum)
   (skipped-prefill-toks : :fixnum)
   (blit-ms              : :flonum)
   (prefill-ms           : :flonum)
   (decode-ms            : :flonum)
   (nan-count            : :fixnum)
   (used-slab-bytes      : :integer)
   (live-emmu-slots      : :fixnum)
   (dred-invalidations   : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-chat-ics-emmu-kv
  ((bridge-opt          : :t)
   (topology-opt        : :t)
   (arena               : emmu-direct-arena)
   (arena-cap           : :fixnum)
   (verify-track        : :symbol)
   (max-slab-bytes      : :integer)
   (plugin-reg          : ics-plugin-registry)
   ;; Wait-free CAS-COW state:
   ;; `(vector bindings-list used-bytes next-slot hits misses tenant-rejs dred-invals gdn-rejs)`
   (state-box           : :t))
  final: #t)

;; ============================================================================
;; 1. Algebraic Gates Mirroring `SiliconEmmuKvSlabReuseSafety.lean`
;; ============================================================================

(def (ics-mode-two-reorder-admissible?
       (verify-track : :symbol)
       (has-gdn? : :boolean)) => :boolean
  (cond
    ((not has-gdn?) #t)
    ((eq? verify-track 'measure-conserving-splice) #t)
    (else #f)))

(def (ics-maxwell-blit-admissible? (blit-ms : :flonum) (prefill-ms : :flonum)) => :boolean
  (fl< blit-ms prefill-ms))

(def (ics-canonical-sort-sections (sections : :list)) => :list
  (c4-stable-sort
    sections
    (lambda (a b)
      (using ((sa a :- ics-org-section-slice)
              (sb b :- ics-org-section-slice))
        (or (fx< sa.c4-rank sb.c4-rank)
            (and (fx= sa.c4-rank sb.c4-rank)
                 (string<? sa.content-digest sb.content-digest)))))))

(def (ics-org-element-spec->section-slice (sp : ics-org-element-section-spec)) => ics-org-section-slice
  (using (s sp :- ics-org-element-section-spec)
    (make-ics-org-section-slice
      s.id s.source-path s.emmu-stratum s.c4-rank s.after-ids s.disclosure-level
      s.content-digest s.raw-content-digest s.byte-start s.byte-end s.raw-text)))

;; Single-pass lossless Org Elements section extraction honoring explicit
;; `:EMUU_STRATUM:`, `:C4_RANK:`, and `:AFTER:` / `:DEPENDS_ON:` properties.
(def (ics-parse-org-sections-lossless
       (reg : ics-plugin-registry)
       (org-text : :string)) => :list
  (let* ((bv    (string->utf8 org-text))
         (plug  (ics-lookup-parser-plugin reg 'org-subtree-cst))
         (spans ((ics-parser-plugin-split-fn (:- plug ics-parser-plugin)) org-text)))
    (unless (ics-verify-contiguous-byte-spans spans (u8vector-length bv))
      (error "ics-parse-org-sections-lossless: non-contiguous Orgize byte spans rejected"))
    (map ics-org-element-spec->section-slice
         (ics-extract-org-element-sections org-text))))

;; Explicit Stratum-driven partition (`Theorem OC-2`): returns `(values anchor-or-#f siblings)`
;; using `:EMUU_STRATUM: 0` rather than positional `(car sections)`.
(def (ics-partition-org-sections (sections : :list))
  (let ((anc (let lp ((xs sections))
               (cond
                 ((null? xs) #f)
                 ((fx= (ics-org-section-slice-emmu-stratum (car xs)) 0) (car xs))
                 (else (lp (cdr xs)))))))
    (if (not anc)
      (values #f sections)
      (let ((aid (ics-org-section-slice-id anc)))
        (values anc
                (filter (lambda (s) (not (string=? (ics-org-section-slice-id s) aid)))
                        sections))))))

;; Build causal edge list `(src-id . dst-id)` from Org Elements `:AFTER:` / `:DEPENDS_ON:`.
(def (ics-org-sections-after-edges (sections : :list)) => :list
  (apply append
         (map (lambda (s)
                (let ((dst (ics-org-section-slice-id s)))
                  (map (lambda (src) (cons src dst))
                       (ics-org-section-slice-after-ids s))))
              sections)))

;; ============================================================================
;; 2. Native `EMUU-KV` Plane-A Lock-Free Seqlock Lookup, Publish, DRed & Evict
;; ============================================================================

;; Double defense-in-depth (`Theorem 4` & `[RED-NEG 98]`):
;;   1. Executes REAL lock-free `emmu-pcore-read-direct` on `emmu-direct-arena`
;;      Plane-A (seqlock evenness, `DRed` bit-1 == 0, u32 `domain-tag` fence,
;;      and 32-byte `h-spine` equality).
;;   2. Confirms full `(domain, principal, restriction, anchor)` isolation via
;;      `agentic-ai-lab` `kv-structural-admit` (`StructuralKvHitLattice.`).
(def (epistemic-chat-emmu-kv-lookup-certified
       (arena : emmu-direct-arena)
       (bindings : :list)
       (tenant : ics-tenant-scope)
       (anchor-dig : :string)
       (content-dig : :string)
       (hit-mode : :symbol)
       (verify-track : :symbol)
       (has-gdn? : :boolean))
  (let* ((admit-fn (.@ StructuralKvHitLattice. admit-tenant-kv))
         (req-dom  (ics-tenant-domain-tag-u32 tenant))
         (want-sp  (ics-make-emmu-h-spine-u8 anchor-dig content-dig))
         (out-sp   (make-u8vector 32 0))
         (out-m4   (make-u32vector 4 0)))
    (using (t tenant :- ics-tenant-scope)
      (let lp ((xs bindings) (trejs 0) (drejs 0))
        (if (null? xs)
          (values #f trejs drejs)
          (let ((b (car xs)))
            (using (bn b :- ics-emmu-kv-slot-binding)
              (if (not (string=? bn.content-digest content-dig))
                (lp (cdr xs) trejs drejs)
                (let ((rc (emmu-pcore-read-direct arena bn.slot-id req-dom 8 out-sp out-m4)))
                  (cond
                    ((fx= rc 0)
                     (let ((dred? (not (= (u64vector-ref (emmu-direct-arena-dred-inval arena) bn.slot-id) 0))))
                       (if dred?
                         (lp (cdr xs) trejs (fx+ drejs 1))
                         (lp (cdr xs) (fx+ trejs 1) drejs))))
                    ((not (%u8-eq32? out-sp want-sp))
                     (lp (cdr xs) (fx+ trejs 1) drejs))
                    (else
                     (let ((dec (admit-fn
                                  t.domain-id t.principal-id t.restriction-digest anchor-dig
                                  bn.domain-id bn.principal-id bn.restriction-digest bn.anchor-digest
                                  hit-mode verify-track
                                  (not has-gdn?) #t)))
                       (if (.ref dec 'reuse-admitted?)
                         (values bn trejs drejs)
                         (lp (cdr xs) (fx+ trejs 1) drejs))))))))))))))

(def (open-epistemic-chat-emmu-kv
       bridge-opt
       arena-capacity: (arena-cap : :fixnum := 64)
       verify-track:   (verify-track 'strict-bit-zero-ulp)
       max-slab-bytes: (max-slab-bytes (* 512 1024 1024))
       topology-opt:   (topo-override #f)) => epistemic-chat-ics-emmu-kv
  (let* ((arena (emmu-arena-create-direct arena-cap))
         (_chk  (unless (and (emmu-direct-arena? arena)
                             (fx= (emmu-planes-disjoint-direct arena) 1))
                  (error "open-epistemic-chat-emmu-kv: emmu-direct-arena init/disjointness failed")))
         (topo  (or topo-override
                    (and (epistemic-chat-ics-bridge? bridge-opt)
                         (epistemic-chat-ics-bridge-topology-opt
                           (:- bridge-opt epistemic-chat-ics-bridge)))))
         (reg   (create-ics-plugin-registry (list (ics-make-org-subtree-plugin)))))
    (make-epistemic-chat-ics-emmu-kv
      bridge-opt topo arena arena-cap verify-track max-slab-bytes reg
      (make-atomic-box (vector '() 0 0 0 0 0 0 0)))))

(def (epistemic-chat-emmu-kv-arena (ekv : epistemic-chat-ics-emmu-kv)) => emmu-direct-arena
  (epistemic-chat-ics-emmu-kv-arena ekv))

(def (epistemic-chat-emmu-kv-bump-counter!
       (ekv : epistemic-chat-ics-emmu-kv)
       (idx : :fixnum)
       (delta : :fixnum)) => :void
  (when (and (fx>= idx 3) (fx<= idx 7) (fx> delta 0))
    (%cas-update!
      (epistemic-chat-ics-emmu-kv-state-box ekv)
      (lambda (cur)
        (let ((nxt (vector-copy cur)))
          (vector-set! nxt idx (fx+ (vector-ref cur idx) delta))
          nxt))))
  (void))

(def (%allocate-free-slot (bindings : :list) (cap : :fixnum) (hint : :fixnum)) => :fixnum
  (let ((used (make-hash-table)))
    (for-each (lambda (b) (hash-put! used (ics-emmu-kv-slot-binding-slot-id b) #t)) bindings)
    (let lp ((k 0))
      (if (fx>= k cap)
        -1
        (let ((cand (fxmodulo (fx+ hint k) cap)))
          (if (hash-key? used cand)
            (lp (fx+ k 1))
            cand))))))

(def (epistemic-chat-emmu-kv-publish-slot!
       (ekv : epistemic-chat-ics-emmu-kv)
       (tenant : ics-tenant-scope)
       (section-id : :string)
       (anchor-dig : :string)
       (content-dig : :string)
       (segment-role : :fixnum)
       (token-ids : :list)
       (token-len : :fixnum)
       emmu-slab-opt
       (gdn-slot-id : :fixnum)
       (slab-bytes : :integer)
       pinned?: (pinned? #f)
       raw-content-digest: (raw-dig-opt #f)
       disclosure-level: (dlev : :symbol := 'L3))
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((dtag  (ics-tenant-domain-tag-u32 tenant))
           (hsp   (ics-make-emmu-h-spine-u8 anchor-dig content-dig))
           (gsig  (%make-ghost-sig-u8 content-dig))
           (rdig  (if (string? raw-dig-opt) raw-dig-opt content-dig))
           (out-b #f))
      (%cas-update!
        e.state-box
        (lambda (st)
          (let* ((bs   (vector-ref st 0))
                 (used (vector-ref st 1))
                 (hint (vector-ref st 2))
                 (slot (%allocate-free-slot bs e.arena-cap hint)))
            (if (or (fx< slot 0) (> (+ used slab-bytes) e.max-slab-bytes))
              (begin (set! out-b #f) st)
              (let ((gen (emmu-publish-direct!
                           e.arena slot hsp gsig dtag token-len 0 segment-role slot 0)))
                (if (= gen 0)
                  (begin (set! out-b #f) st)
                  (let ((nb (using (t tenant :- ics-tenant-scope)
                              (make-ics-emmu-kv-slot-binding
                                slot gen section-id content-dig rdig dlev anchor-dig
                                t.domain-id t.principal-id t.restriction-digest
                                dtag hsp token-ids token-len emmu-slab-opt gdn-slot-id
                                slab-bytes pinned?))))
                    (set! out-b nb)
                    (vector (cons nb bs) (+ used slab-bytes) (fxmodulo (fx+ slot 1) e.arena-cap)
                            (vector-ref st 3) (vector-ref st 4)
                            (vector-ref st 5) (vector-ref st 6) (vector-ref st 7)))))))))
      out-b)))

(def (epistemic-chat-emmu-kv-set-pins! (ekv : epistemic-chat-ics-emmu-kv) (slot-ids : :list)) => :void
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (%cas-update!
      e.state-box
      (lambda (st)
        (let ((bs (map (lambda (b)
                         (using (bn b :- ics-emmu-kv-slot-binding)
                           (make-ics-emmu-kv-slot-binding
                             bn.slot-id bn.arena-gen bn.section-id bn.content-digest
                             bn.raw-content-digest bn.disclosure-level bn.anchor-digest
                             bn.domain-id bn.principal-id bn.restriction-digest bn.domain-tag bn.h-spine
                             bn.token-ids bn.token-len bn.emmu-slab-opt bn.gdn-slot-id bn.slab-bytes
                             (and (memv bn.slot-id slot-ids) #t))))
                       (vector-ref st 0))))
          (vector bs (vector-ref st 1) (vector-ref st 2) (vector-ref st 3)
                  (vector-ref st 4) (vector-ref st 5) (vector-ref st 6) (vector-ref st 7))))))
  (void))

(def (epistemic-chat-emmu-kv-dred-invalidate!
       (ekv : epistemic-chat-ics-emmu-kv)
       (slot-id : :fixnum)
       (dred-epoch : :fixnum := 1)) => :boolean
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((st  (atomic-box-ref e.state-box (memory-order acquire)))
           (hit (let lp ((xs (vector-ref st 0)))
                  (cond ((null? xs) #f)
                        ((fx= (ics-emmu-kv-slot-binding-slot-id (car xs)) slot-id) (car xs))
                        (else (lp (cdr xs)))))))
      (if (or (not hit)
              (ics-emmu-kv-slot-binding-pinned? hit)
              (not (= (u64vector-ref (emmu-direct-arena-dred-inval e.arena) slot-id) 0)))
        #f
        (let ((rc (emmu-dred-invalidate-direct! e.arena slot-id dred-epoch)))
          (if (fx= rc 1)
            (begin
              (epistemic-chat-emmu-kv-bump-counter! ekv 6 1)
              #t)
            #f))))))

(def (epistemic-chat-emmu-kv-evict-slot!
       (ekv : epistemic-chat-ics-emmu-kv)
       (slot-id : :fixnum)) => :boolean
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let ((evicted #f) (ok? #f))
      (%cas-update!
        e.state-box
        (lambda (st)
          (let* ((bs   (vector-ref st 0))
                 (used (vector-ref st 1))
                 (hit  (let lp ((xs bs))
                         (cond ((null? xs) #f)
                               ((fx= (ics-emmu-kv-slot-binding-slot-id (car xs)) slot-id) (car xs))
                               (else (lp (cdr xs)))))))
            (if (or (not hit) (ics-emmu-kv-slot-binding-pinned? hit))
              (begin (set! ok? #f) (set! evicted #f) st)
              (let ((rem (filter (lambda (b) (not (fx= (ics-emmu-kv-slot-binding-slot-id b) slot-id))) bs))
                    (sz  (ics-emmu-kv-slot-binding-slab-bytes hit)))
                (set! ok? #t)
                (set! evicted hit)
                (vector rem (max 0 (- used sz)) (vector-ref st 2)
                        (vector-ref st 3) (vector-ref st 4)
                        (vector-ref st 5) (vector-ref st 6) (vector-ref st 7)))))))
      (when (and ok? evicted)
        (emmu-evict-slot-direct! e.arena slot-id)
        (when (epistemic-chat-ics-bridge? e.bridge-opt)
          (let* ((drv  (epistemic-chat-ics-bridge-chat-drv-opt (:- e.bridge-opt epistemic-chat-ics-bridge)))
                 (prog (and (epistemic-chat-driver? drv)
                            (model-session-graph (epistemic-chat-driver-sess (:- drv epistemic-chat-driver)))))
                 (pool (and (epistemic-chat-driver? drv)
                            (cross-turn-cartridge-manager-pool
                              (epistemic-chat-driver-cartridge (:- drv epistemic-chat-driver)))))
                 (gsb  (ics-emmu-kv-slot-binding-emmu-slab-opt evicted))
                 (gid  (ics-emmu-kv-slot-binding-gdn-slot-id evicted)))
            (when (and prog (ics-emmu-kv-slab? gsb))
              (ics-free-emmu-kv-slab! prog gsb))
            (when (and pool (fx>= gid 0))
              (gdn-pool-release-slot! pool gid)))))
      ok?)))

(def (epistemic-chat-emmu-kv-close! (ekv : epistemic-chat-ics-emmu-kv)) => :integer
  (epistemic-chat-emmu-kv-set-pins! ekv '())
  (let* ((st    (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
         (sids  (map ics-emmu-kv-slot-binding-slot-id (vector-ref st 0)))
         (freed 0))
    (for-each
      (lambda (sid)
        (when (epistemic-chat-emmu-kv-evict-slot! ekv sid)
          (set! freed (fx+ freed 1))))
      sids)
    (emmu-arena-free-direct! (epistemic-chat-ics-emmu-kv-arena ekv))
    freed))

(def (epistemic-chat-emmu-kv-stats (ekv : epistemic-chat-ics-emmu-kv)) => :list
  (let ((st (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
        (ar (epistemic-chat-ics-emmu-kv-arena ekv)))
    `((live-emmu-slots    . ,(length (vector-ref st 0)))
      (used-slab-bytes    . ,(vector-ref st 1))
      (max-slab-bytes     . ,(epistemic-chat-ics-emmu-kv-max-slab-bytes ekv))
      (arena-closed?      . ,(emmu-arena-closed-direct? ar))
      (planes-disjoint?   . ,(fx= (emmu-planes-disjoint-direct ar) 1))
      (emmu-hits          . ,(vector-ref st 3))
      (emmu-misses        . ,(vector-ref st 4))
      (tenant-rejects     . ,(vector-ref st 5))
      (dred-invalidations . ,(vector-ref st 6))
      (gdn-rejects        . ,(vector-ref st 7)))))
