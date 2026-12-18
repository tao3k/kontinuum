;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Objects: `server/http-plane/features/causal-operator/objects.ss`
;;;
;;; Pure-Scheme multi-platform `:clan/poo` + tracked CLOS-MOP implementation of
;;; `server/http-plane` `CausalOperator` (`REQ-DELC-60`):
;;;   1. Schema-keyed `StarRootPrefixPool` eliminating cross-domain root thrashing
;;;      and replacing raw `(vector-ref sess ...)` with official `model-session-*`
;;;      accessors.
;;;   2. Strictly isolated `TenantLineageRegistry` (per-world/per-tenant `estore`
;;;      and `op-mu`, lock-free COW lookup, bounded FIFO eviction) eliminating
;;;      cross-tenant global singleton contamination.
;;;   3. Fail-closed JSON `domain_schema` parser turning wire JSON into a
;;;      `declarative-operator-schema`.
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO raw `mutex-lock!`.

(import :std/format
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .mix .o force-object object?)
        (only-in :clan/poo/mop .defgeneric prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/types
        :tao3k/kontinuum/reasoning/temporal-causality/features/declarative-operator/objects
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge
        :tao3k/kontinuum/server/wire/http-json
        "types.ss")

(export
  +DEFAULT-STAR-ROOT-MAX-SCHEMAS+
  +DEFAULT-TENANT-LINEAGE-MAX-SLOTS+
  ;; Star-Root Schema-Keyed Prefix Pool
  create-star-root-prefix-pool
  star-root-pool-size
  star-root-pool-lookup
  star-root-pool-insert!
  star-root-pool-release-all!
  star-root-slot-release-fault-count
  reset-star-root-slot-release-fault-count!
  star-root-pool-begin-chat-locked!
  ;; Per-Tenant Isolated Lineage Registry
  create-tenant-lineage-registry
  tenant-lineage-count
  tenant-lineage-get-or-create!
  tenant-lineage-evict!
  tenant-lineage-endorse-and-step!
  tenant-lineage-reset!
  ;; Fail-closed JSON Domain Schema Parser
  parse-domain-schema-json
  ;; Tracked CLOS-MOP & `:clan/poo` Serving Causal Operator Prototype
  causal-operator-resolve-schema
  causal-operator-acquire-tenant-lineage
  CausalOperatorServingEngine.
  derive-causal-operator-serving-engine
  CausalOperatorExports
  EnableCausalOperator)

(declare (block) (standard-bindings) (extended-bindings))

(def +DEFAULT-STAR-ROOT-MAX-SCHEMAS+    16)
(def +DEFAULT-TENANT-LINEAGE-MAX-SLOTS+ 128)

;; ============================================================================
;; 1. Schema-Digest-Keyed Star-Root Prefix Pool (Zero Raw `vector-ref`!)
;; ============================================================================

(def (create-star-root-prefix-pool (max-schemas : :fixnum := +DEFAULT-STAR-ROOT-MAX-SCHEMAS+))
  (make-star-root-prefix-pool
    (fxmax 1 max-schemas)
    (make-atomic-box '())
    (make-atomic-fxbox 0)))

(def (star-root-pool-size (pool : star-root-prefix-pool)) => :fixnum
  (length (atomic-box-ref (star-root-prefix-pool-entries-box pool) 'acquire)))

(def (star-root-pool-lookup (pool : star-root-prefix-pool) (schema-digest : :string))
  (let lp ((xs (atomic-box-ref (star-root-prefix-pool-entries-box pool) 'acquire)))
    (cond
      ((null? xs) #f)
      ((string=? (star-root-slot-entry-schema-digest (car xs)) schema-digest) (car xs))
      (else (lp (cdr xs))))))

(def (%drop-digest (xs : :list) (digest : :string)) => :list
  (filter (lambda (e) (not (string=? (star-root-slot-entry-schema-digest e) digest))) xs))

(def (%take-first-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((cur xs) (k n) (acc '()))
    (if (or (null? cur) (fx<= k 0))
      (reverse acc)
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

(def (%drop-first-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((cur xs) (k n))
    (if (or (null? cur) (fx<= k 0))
      cur
      (lp (cdr cur) (fx- k 1)))))

;; Insert/update a schema-keyed root slot entry; evicts oldest entries past `max-schemas`
;; and returns the list of evicted `star-root-slot-entry` records for caller release.
(def (star-root-pool-insert! (pool : star-root-prefix-pool)
                             (schema-digest : :string)
                             (slot-id : :fixnum)
                             (root-toks : :list))
  (let* ((cap   (star-root-prefix-pool-max-schemas pool))
         (cur   (atomic-box-ref (star-root-prefix-pool-entries-box pool) 'acquire))
         (old   (star-root-pool-lookup pool schema-digest))
         (entry (make-star-root-slot-entry
                  schema-digest slot-id root-toks
                  (make-atomic-fxbox 0)
                  (make-atomic-fxbox 0)))
         (next  (cons entry (%drop-digest cur schema-digest)))
         (kept  (%take-first-n next cap))
         (evict (%drop-first-n next cap)))
    (atomic-box-update! (star-root-prefix-pool-entries-box pool) (lambda (_cur) kept))
    (when (pair? evict)
      (atomic-fxbox-fetch-add! (star-root-prefix-pool-evicts-box pool) (length evict) 'acquire-release))
    (if old (cons old evict) evict)))

(def %star-root-slot-release-faults-box (make-atomic-fxbox 0))

(def (star-root-slot-release-fault-count) => :fixnum
  (:- (atomic-fxbox-ref %star-root-slot-release-faults-box 'acquire) :fixnum))

(def (reset-star-root-slot-release-fault-count!) => :void
  (atomic-fxbox-set! %star-root-slot-release-faults-box 0 'release)
  (void))

(def (%star-root-release-slot-safe! gdn-pool (sid : :fixnum)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %star-root-slot-release-faults-box 1 'acquire-release)
      (void))
    (lambda ()
      (gdn-pool-release-slot! gdn-pool sid)
      (void))))

(def (star-root-pool-release-all! (pool : star-root-prefix-pool) gdn-pool)
  (let ((entries (atomic-box-swap! (star-root-prefix-pool-entries-box pool) '() 'acquire-release)))
    (for-each
      (lambda (e)
        (let ((sid (star-root-slot-entry-slot-id e)))
          (when (and gdn-pool (fx>= sid 0))
            (%star-root-release-slot-safe! gdn-pool sid))))
      entries)
    (length entries)))

(def (%toks-prefix? (pfx : :list) (full : :list)) => :boolean
  (let lp ((a pfx) (b full))
    (cond
      ((null? a) #t)
      ((null? b) #f)
      ((fx= (car a) (car b)) (lp (cdr a) (cdr b)))
      (else #f))))

(def (%toks-lcp (a : :list) (b : :list)) => :list
  (let lp ((x a) (y b) (acc '()))
    (if (and (pair? x) (pair? y) (fx= (car x) (car y)))
      (lp (cdr x) (cdr y) (cons (car x) acc))
      (reverse acc))))

;; Schema-digest-keyed hybrid GDN + Full-Attention Star-Root restore/seed.
;; Strictly uses official `model-session-last-prompt-ids` & `model-session-next-input-tok`
;; accessors (ZERO raw `vector-ref` into `model-session`!).
(def (star-root-pool-begin-chat-locked! sess
                                        (sr-pool : star-root-prefix-pool)
                                        (active? : :boolean)
                                        (schema-digest : :string)
                                        (root-sys : :string)
                                        (full-wire : :string))
  (if (not active?)
    (values (model-session-begin-chat-ex! sess full-wire #f) 0)
    (let* ((gdn-pool  (model-session-gdn-pool sess))
           (entry     (star-root-pool-lookup sr-pool schema-digest))
           (slot-id   (if entry (star-root-slot-entry-slot-id entry) -1))
           (rtoks     (if entry (star-root-slot-entry-root-toks entry) '()))
           (live-kv   (model-session-last-prompt-ids sess))
           (full-toks (model-session-encode-chat-tokens sess full-wire #f))
           (kv-coherent? (and (fx>= slot-id 0) (pair? rtoks)
                              (list? live-kv) (%toks-prefix? rtoks live-kv)
                              (fx< (length rtoks) (length full-toks))
                              (%toks-prefix? rtoks full-toks))))
      (if kv-coherent?
        (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot-async! gdn-pool slot-id 0)))
          (if (= rc 0)
            (let-values (((tot saved) (model-session-begin-chat-with-prefix! sess rtoks full-wire #f)))
              (gdn-pool-drain-tickets! gdn-pool)
              (when (and entry (fx> saved 0))
                (atomic-fxbox-fetch-add! (star-root-slot-entry-hits-box entry) 1 'acquire-release)
                (atomic-fxbox-fetch-add! (star-root-slot-entry-saved-box entry) saved 'acquire-release))
              (values tot saved))
            (values (model-session-begin-chat-ex! sess full-wire #f) 0)))
        (let* ((probe-toks (model-session-encode-chat-tokens
                             sess (format "%a\x01;user\x02;__DCO_STAR_ROOT_PROBE__" root-sys) #f))
               (pfx-toks   (%toks-lcp probe-toks full-toks)))
          (if (and (pair? pfx-toks) (fx< (length pfx-toks) (fx- (length full-toks) 1)))
            (begin
              (model-session-reset! sess)
              (model-session-forward-hidden! sess pfx-toks)
              (let ((nsid (gdn-pool-alloc-and-snapshot-async!
                            gdn-pool -1 1 (model-session-next-input-tok sess))))
                (gdn-pool-drain-tickets! gdn-pool)
                (when (fx>= nsid 0)
                  (let ((evicted (star-root-pool-insert! sr-pool schema-digest nsid pfx-toks)))
                    (for-each
                      (lambda (old-e)
                        (let ((osid (star-root-slot-entry-slot-id old-e)))
                          (when (and (fx>= osid 0) (not (fx= osid nsid)))
                            (%star-root-release-slot-safe! gdn-pool osid))))
                      evicted)))
                (let-values (((tot _sv) (model-session-begin-chat-with-prefix! sess pfx-toks full-wire #f)))
                  (values tot 0))))
            (values (model-session-begin-chat-ex! sess full-wire #f) 0)))))))

;; ============================================================================
;; 2. Strictly Isolated Per-Tenant Lineage Registry (Kills Cross-Tenant Pollution)
;; ============================================================================

(def (create-tenant-lineage-registry (max-tenants : :fixnum := +DEFAULT-TENANT-LINEAGE-MAX-SLOTS+))
  (make-tenant-lineage-registry
    (fxmax 1 max-tenants)
    (make-completion-fifo-gate 'kont-tenant-lineage-registry)
    (make-atomic-box (make-hash-table-eq))
    '()
    (make-atomic-fxbox 0)))

(def (tenant-lineage-count (reg : tenant-lineage-registry)) => :fixnum
  (hash-length (atomic-box-ref (tenant-lineage-registry-table-box reg) 'acquire)))

(def (%copy-eq-table src)
  (let ((dst (make-hash-table-eq)))
    (hash-for-each (lambda (k v) (hash-put! dst k v)) src)
    dst))

(def (tenant-lineage-get-or-create! (reg : tenant-lineage-registry) tenant-key)
  (let* ((snap (atomic-box-ref (tenant-lineage-registry-table-box reg) 'acquire))
         (hit  (hash-get snap tenant-key)))
    (if hit
      hit
      (with-completion-fifo-gate (tenant-lineage-registry-mu reg)
        (let* ((cur  (atomic-box-ref (tenant-lineage-registry-table-box reg) 'acquire))
               (hit2 (hash-get cur tenant-key)))
          (if hit2
            hit2
            (let* ((tbl  (%copy-eq-table cur))
                   (ord  (tenant-lineage-registry-fifo-order reg))
                   (cap  (tenant-lineage-registry-max-tenants reg)))
              (let evlp ((o ord))
                (if (and (fx>= (hash-length tbl) cap) (pair? o))
                  (let ((victim (car o)))
                    (hash-remove! tbl victim)
                    (atomic-fxbox-fetch-add! (tenant-lineage-registry-evicts-box reg) 1 'acquire-release)
                    (evlp (cdr o)))
                  (let ((slot (make-tenant-lineage-slot
                                tenant-key
                                (create-causal-lineage-session 8 3)
                                (make-completion-fifo-gate 'kont-tenant-lineage-op)
                                (make-atomic-fxbox 1))))
                    (hash-put! tbl tenant-key slot)
                    (set! (tenant-lineage-registry-fifo-order reg) (append o (list tenant-key)))
                    (atomic-box-set! (tenant-lineage-registry-table-box reg) tbl 'release)
                    slot))))))))))

(def (tenant-lineage-evict! (reg : tenant-lineage-registry) tenant-key) => :boolean
  (with-completion-fifo-gate (tenant-lineage-registry-mu reg)
    (let ((cur (atomic-box-ref (tenant-lineage-registry-table-box reg) 'acquire)))
      (if (not (hash-get cur tenant-key))
        #f
        (let ((tbl (%copy-eq-table cur)))
          (hash-remove! tbl tenant-key)
          (set! (tenant-lineage-registry-fifo-order reg)
                (filter (lambda (k) (not (eq? k tenant-key)))
                        (tenant-lineage-registry-fifo-order reg)))
          (atomic-box-set! (tenant-lineage-registry-table-box reg) tbl 'release)
          #t)))))

(def (tenant-lineage-reset! (reg : tenant-lineage-registry) tenant-key)
  (let ((slot (tenant-lineage-get-or-create! reg tenant-key)))
    (with-completion-fifo-gate (tenant-lineage-slot-op-mu slot)
      (set! (tenant-lineage-slot-session slot) (create-causal-lineage-session 8 3))
      (atomic-fxbox-fetch-add! (tenant-lineage-slot-generation-box slot) 1 'release))
    slot))

;; Endorse + step strictly within `tenant-key`'s isolated lineage session.
;; Tenant A NEVER acquires Tenant B's lock or mutates Tenant B's `estore` / `qdig-seq`.
(def (tenant-lineage-endorse-and-step! (reg : tenant-lineage-registry)
                                       tenant-key
                                       (w : causal-world)
                                       (actions : :list)
                                       (cert : proof-certificate)
                                       (proposer-id : :string)
                                       (endorser-id : :string)
                                       (model-name : :string))
  (let ((slot (tenant-lineage-get-or-create! reg tenant-key)))
    (with-completion-fifo-gate (tenant-lineage-slot-op-mu slot)
      (let* ((sess (tenant-lineage-slot-session slot))
             (qdig (fx+ (causal-lineage-session-qdig-seq sess) 1))
             (_    (causal-lineage-session-qdig-seq-set! sess qdig))
             (sr   (evidence-endorse-and-seal-pcc!
                     (causal-lineage-session-estore sess)
                     w actions cert qdig proposer-id endorser-id '() model-name)))
        (causal-lineage-step-and-seal! sess 1 (fxmodulo qdig 40) #f)
        (values sr (causal-lineage-session-summary sess)
                (atomic-fxbox-ref (tenant-lineage-slot-generation-box slot) 'acquire))))))

;; ============================================================================
;; 3. Fail-Closed JSON `domain_schema` Parser (Zero Hardcoded Domains)
;; ============================================================================

(def (%jsym x (fb 'unknown))
  (cond ((symbol? x) x)
        ((and (string? x) (fx> (string-length x) 0)) (string->symbol x))
        (else fb)))

(def (%jint x (fb 0))
  (if (and (integer? x) (exact? x)) x fb))

(def (%jreal x (fb 0.0))
  (if (and (real? x) (finite? x)) (exact->inexact x) fb))

(def (%parse-slot-spec-json obj)
  (and (hash-table? obj)
       (let ((wkey (json-get obj "wire_key"))
             (kind (%jsym (json-get obj "kind") 'fact-enum)))
         (and (string? wkey) (fx> (string-length wkey) 0)
              (memq kind '(fact-enum resource-int))
              (let* ((subj (%jsym (json-get obj "subject") 'world))
                     (pred (%jsym (or (json-get obj "pred") (json-get obj "resource")) 'unknown))
                     (raw-em (json-get obj "enum_map"))
                     (em   (if (hash-table? raw-em)
                             (let ((out '()))
                               (hash-for-each
                                 (lambda (k v)
                                   (when (string? k)
                                     (set! out (cons (cons (string-downcase k) (%jsym v 'unknown)) out))))
                                 raw-em)
                               (reverse out))
                             '()))
                     (mn   (%jint (json-get obj "min_val") 0))
                     (mx   (%jint (json-get obj "max_val") 1000000))
                     (req? (if (hash-key? obj "required")
                             (not (eq? (json-get obj "required") #f))
                             #t))
                     (wb   (%jint (json-get obj "window_before") 5))
                     (wa   (%jint (json-get obj "window_after") 15)))
                (make-causal-slot-spec wkey kind subj pred em mn (fxmax mn mx) req? wb wa))))))

(def (%parse-resource-envelope-json obj)
  (and (hash-table? obj)
       (let ((r (%jsym (json-get obj "resource") #f)))
         (and (symbol? r)
              (let ((lo (%jreal (json-get obj "min_delta") 0.0))
                    (hi (%jreal (json-get obj "max_delta") 0.0)))
                (make-resource-delta-envelope r lo (max lo hi)))))))

(def (parse-domain-schema-json raw)
  (if (not (hash-table? raw))
    #f
    (let* ((sid   (%jsym (json-get raw "schema_id") 'custom-domain))
           (sfloor (let ((sf (json-get raw "safety_floor")))
                     (if (list? sf) (map (lambda (x) (%jsym x 'inv)) sf) '())))
           (slots (let ((xs (json-get raw "slots")))
                    (if (list? xs) (filter causal-slot-spec? (map %parse-slot-spec-json xs)) '())))
           (envs  (let ((xs (json-get raw "resource_envelopes")))
                    (if (list? xs) (filter resource-delta-envelope? (map %parse-resource-envelope-json xs)) '())))
           (reps  (let ((xs (json-get raw "repairable_predicates")))
                    (if (list? xs)
                      (filter pair?
                        (map (lambda (p)
                               (cond
                                 ((and (hash-table? p) (json-get p "subject") (json-get p "pred"))
                                  (cons (%jsym (json-get p "subject")) (%jsym (json-get p "pred"))))
                                 ((and (list? p) (fx>= (length p) 2))
                                  (cons (%jsym (car p)) (%jsym (cadr p))))
                                 (else #f)))
                             xs))
                      '())))
           (min-e (%jreal (json-get raw "min_egress_cost") 1.0))
           (max-e (max min-e (%jreal (json-get raw "max_egress_cost") 10.0)))
           (fb    (%jsym (json-get raw "default_fallback_action") 'no-op-safe-hold))
           (atpl  (let ((t (json-get raw "abduction_template"))) (if (string? t) t ""))))
      (build-declarative-operator-schema
        sid sfloor slots envs reps min-e max-e fb atpl))))

;; ============================================================================
;; 4. Tracked CLOS-MOP & `:clan/poo` Serving Causal Operator Prototype
;; ============================================================================

(.defgeneric causal-operator-resolve-schema (eng cir-json fallback-schema))
(.defgeneric causal-operator-acquire-tenant-lineage (eng reg tenant-key))

(.def (CausalOperatorServingEngine. self [AlgorithmEngineBase.])
  feature-name:           'causal-operator-serving
  implementation-name:    'schema-keyed-tenant-isolated-causal-operator
  default-render-mode:    'proof-ast
  zero-ffi?:              #t
  zero-raw-vector-ref?:   #t
  zero-cross-tenant-leak?: #t)

(defmethod/tracked (causal-operator-resolve-schema (eng (prototype CausalOperatorServingEngine.))
                                                   cir-json fallback-schema)
  (or (and (hash-table? cir-json)
           (parse-domain-schema-json (json-get cir-json "domain_schema")))
      fallback-schema))

(defmethod/tracked (causal-operator-acquire-tenant-lineage (eng (prototype CausalOperatorServingEngine.))
                                                           reg tenant-key)
  (tenant-lineage-get-or-create! reg tenant-key))

(defmethod/tracked (engine-capabilities (eng (prototype CausalOperatorServingEngine.)))
  (qualifier policy-append)
  '(schema-keyed-star-root-prefix-pool
    per-tenant-isolated-lineage-registry
    minimal-device-lock-scope-per-abduction-round
    proof-ast-zero-gpu-default-render-with-invariant-guard))

(force-object CausalOperatorServingEngine.)

(def (derive-causal-operator-serving-engine overrides)
  (let ((inst (.mix overrides CausalOperatorServingEngine.)))
    (force-object inst)
    inst))

(def CausalOperatorExports
  (.o (feature := 'causal-operator)
      (implementation := 'schema-keyed-tenant-isolated-causal-operator)
      (engine := CausalOperatorServingEngine.)
      (derive-causal-operator-serving-engine := derive-causal-operator-serving-engine)
      (create-star-root-prefix-pool := create-star-root-prefix-pool)
      (star-root-pool-begin-chat-locked! := star-root-pool-begin-chat-locked!)
      (star-root-pool-release-all! := star-root-pool-release-all!)
      (create-tenant-lineage-registry := create-tenant-lineage-registry)
      (tenant-lineage-endorse-and-step! := tenant-lineage-endorse-and-step!)
      (tenant-lineage-evict! := tenant-lineage-evict!)
      (parse-domain-schema-json := parse-domain-schema-json)))

(force-object CausalOperatorExports)

(def (EnableCausalOperator (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (causal-operator := CausalOperatorExports))))
    (force-object obj)
    obj))
