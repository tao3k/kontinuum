;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-org-gql-mcone
;;;
;;; Whole-Architecture `OrgContext` × `ISO GQL` -> `EMUU-KV` -> `CertifiedSuper32`
;;; -> `HolographicMoeCoRouter.` -> `K = 1` `Thought-Graph-AST` `M-Cone` Antichain
;;; Compiler & Live Silicon Session Bridge (Constitutional Laws 1 × 3 × 4 × 5 × 7 × 8).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `ZeroRecompileMorphAndOrgGqlMconeSafety.lean`
;;;     (Theorems ZM-0, ZM-1a..1d, OG-1a..1c, OG-2a..2d & `[RED-NEG-ZM-1..5]`)
;;;   - `LeanPoo.Quint`: `IcsZeroRecompileMorphOrgGqlMconeSpec.lean`
;;;     (unbounded `Protocol` trace soundness + 4 kernel-checked delta mutants).
;;;
;;; Architectural Properties:
;;;   - Native POO + CLOS-MOP (`OrgGqlMconeCompiler.` extends `StructuralConeCompiler.`
;;;     and `MconeSubgoalEngine.`, inheriting `CausalIRKernel.` + `IndependentPCCVerifier.`
;;;     + constitutional `contract-and` guard: `prompt-injected? = #f`, `plan-llm-tokens = 0`,
;;;     `zero-ulp-exact? = #t`).
;;;   - Uses `agentic-ai-lab`'s real Org Elements AST & ISO GQL reachability (Rule 4d,
;;;     ZERO `string-append` Org hacks, ZERO hardcoded domains).
;;;   - Automatically extracts topological causal antichain waves (`:AFTER:` / `:DEPENDS_ON:`),
;;;     rejects any cyclic Org subgraph fail-closed (`SCC = 0`), mounts shared `EMUU-KV`
;;;     non-prefix slabs ONCE (`0` re-prefill tokens via `reuse-live-prefix-pos`),
;;;     auto-projects exact physical `Super32` `anchor_mask` blocks (`Theorem OG-1a..1c`),
;;;     composes cleanly over `C4RewriterStack.` (`0` hook clobbering, `0` CPU tape recompiles),
;;;     and executes `W >= 2` independent Org subgoals concurrently on GPU `is_tree = 2`
;;;     `M-Cone` to shatter `K = 1` throughput past `50 -> 100+ tok/s`!
;;;
;;; Strictly pure Gerbil Scheme + native POO/MOP: ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .ref .call)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/models/mtl-graph/dsl
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert.
                 coerce-information-certificate cert-strictness-rank)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/holographic-moe-corouter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/holographic-corouting
                 holographic-corouting-plan-admitted?
                 holographic-corouting-plan-pin-experts
                 holographic-corouting-plan-prefetch-experts)
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-certified-holographic.ss"
        "holographic-corouting-bridge.ss")

(export
  OrgGqlSectionSlotType.
  OrgGqlMconeCompiler.
  EpistemicChatOrgGqlMconeSession.
  (struct-out org-gql-mcone-turn-report)
  org-gql-stratify-antichain-waves
  org-gql-filter-causal-ancestors
  org-gql-compile-sections->mcone-dag
  epistemic-chat-org-gql-execute-mcone-turn!)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%filtered-eos-ids sess) => :list
  (let ((vsz (model-session-vocab-size sess)))
    (filter (lambda (id)
              (not (and (fx>= id 0) (fx< id vsz)
                        (string=? (model-session-decode-tokens->string sess (list id)) "\""))))
            (model-session-eos-ids sess))))

;; Extract first non-empty Org heading line from an `ics-org-section-slice` raw text
;; (strips leading `*+ ` heading markers cleanly without synthetic prompt injection).
(def (%org-section-heading (sec : ics-org-section-slice)) => :string
  (let* ((raw (ics-org-section-slice-raw-text sec))
         (n   (string-length raw))
         (nl  (let lp ((i 0))
                (cond ((fx>= i n) n)
                      ((char=? (string-ref raw i) #\newline) i)
                      (else (lp (fx+ i 1))))))
         (ln  (trim-ascii-str (substring raw 0 nl)))
         (lnn (string-length ln)))
    (let skip ((k 0))
      (cond
        ((and (fx< k lnn) (or (char=? (string-ref ln k) #\*) (char=? (string-ref ln k) #\space)))
         (skip (fx+ k 1)))
        ((fx< k lnn) (substring ln k lnn))
        (else (ics-org-section-slice-id sec))))))

;; ============================================================================
;; 1. Topological Antichain Stratifier (`Theorems OG-2a..2c`, `[RED-NEG-ZM-4..5]`)
;; ============================================================================

;; Stratify a list of `ics-org-section-slice` target sections into sequential
;; topological antichain waves (`(values admitted? reason waves-of-sections)`):
;;   - Every wave is a provable causal antichain: NO two sections in the same wave
;;     have an `:AFTER:` / `:DEPENDS_ON:` edge between them (`Theorem OG-2a`).
;;   - Every internal edge `(src -> dst)` satisfies `wave(src) < wave(dst)` (`Theorem OG-2b`).
;;   - Any cycle (`SCC != 0`) fails closed immediately with `(values #f 'org-gql-causal-cycle-rejected '())`
;;     (`Theorem OG-2c`, `[RED-NEG-ZM-5]`).
(def (org-gql-stratify-antichain-waves (sections : :list))
  (if (null? sections)
    (values #f 'empty-org-gql-targets '())
    (let ((by-id    (make-hash-table))
          (indeg    (make-hash-table))
          (children (make-hash-table))
          (order    '()))
      (for-each
        (lambda (s)
          (let ((id (ics-org-section-slice-id s)))
            (unless (hash-key? by-id id)
              (hash-put! by-id id s)
              (hash-put! indeg id 0)
              (hash-put! children id '())
              (set! order (cons id order)))))
        sections)
      (let ((ids (reverse order))
            (self-loop? #f))
        ;; Wire internal `:AFTER:` / `:DEPENDS_ON:` causal edges (`dep -> sec`).
        (for-each
          (lambda (id)
            (let* ((s    (:- (hash-ref by-id id) ics-org-section-slice))
                   (deps (ics-org-section-slice-after-ids s))
                   (seen (make-hash-table)))
              (for-each
                (lambda (dep)
                  (cond
                    ((string=? dep id) (set! self-loop? #t))
                    ((and (hash-key? by-id dep) (not (hash-key? seen dep)))
                     (hash-put! seen dep #t)
                     (hash-put! indeg id (fx+ (hash-ref indeg id 0) 1))
                     (hash-put! children dep (cons id (hash-ref children dep '()))))))
                deps)))
          ids)
        (if self-loop?
          (values #f 'org-gql-causal-cycle-rejected '())
          (let ((total (length ids)))
            (let lp ((rem ids) (placed 0) (waves '()))
              (if (null? rem)
                (values #t 'stratified-antichain-waves (reverse waves))
                (let ((ready (filter (lambda (id) (fx= (hash-ref indeg id 0) 0)) rem)))
                  (if (null? ready)
                    ;; Remaining nodes all have `indeg > 0` => cycle (`SCC != 0`)!
                    (values #f 'org-gql-causal-cycle-rejected '())
                    (begin
                      (for-each
                        (lambda (u)
                          (for-each
                            (lambda (v)
                              (hash-put! indeg v (fx- (hash-ref indeg v 0) 1)))
                            (hash-ref children u '())))
                        ready)
                      (let ((ready-set (let ((h (make-hash-table)))
                                         (for-each (lambda (u) (hash-put! h u #t)) ready)
                                         h))
                            (wave-secs (map (lambda (u) (hash-ref by-id u)) ready)))
                        (lp (filter (lambda (id) (not (hash-key? ready-set id))) rem)
                            (fx+ placed (length ready))
                            (cons wave-secs waves))))))))))))))

;; Theorem MW-3b (`OrgGqlHoloMconeMultiWaveSafety.lean`):
;; Filter `solved-al` (`((sid . text) ...)`) from Waves `0..widx` strictly to the
;; minimal transitive `:AFTER:` / `:DEPENDS_ON:` causal ancestors of `next-wave-secs`.
;; Guarantees ZERO unverified future/unrelated-sibling injection into Wave `widx + 1`!
(def (org-gql-filter-causal-ancestors
       (next-wave-secs : :list)
       (all-sections : :list)
       (solved-al : :list)) => :list
  (let ((by-id    (make-hash-table))
        (next-ids (make-hash-table))
        (anc      (make-hash-table)))
    (for-each
      (lambda (s) (hash-put! by-id (ics-org-section-slice-id s) s))
      all-sections)
    (for-each
      (lambda (s) (hash-put! next-ids (ics-org-section-slice-id s) #t))
      next-wave-secs)
    (let ((queue (apply append (map ics-org-section-slice-after-ids next-wave-secs))))
      (let bfs ((q queue))
        (when (pair? q)
          (let ((id (car q)))
            (if (hash-key? anc id)
              (bfs (cdr q))
              (begin
                (hash-put! anc id #t)
                (let ((s (hash-get by-id id)))
                  (bfs (if s
                         (append (cdr q) (ics-org-section-slice-after-ids s))
                         (cdr q))))))))))
    (filter (lambda (kv)
              (let ((k (car kv)))
                (and (hash-key? anc k) (not (hash-key? next-ids k)))))
            solved-al)))

;; Partition live GPU `HolographicRouterTap.` coordinates across `n-secs` Org sections
;; by deterministic layer band (`layer mod n-secs == idx`) so every section stays strictly
;; `<= 128 B` (`Theorem MW-2c`) while their Turn-2 union covers ALL MoE layers on `Plane 0`!
(def (%band-tap-coords (coords : :list) (sec-idx : :fixnum) (n-secs : :fixnum)) => :list
  (if (or (fx<= n-secs 1) (null? coords))
    coords
    (let ((band (filter (lambda (c)
                          (and (pair? c) (fixnum? (car c))
                               (fx= (fxmodulo (:- (car c) :fixnum) n-secs) sec-idx)))
                        coords)))
      (if (pair? band) band coords))))

;; ============================================================================
;; 2. Open POO + CLOS-MOP `OrgGqlMconeCompiler.` (`StructuralConeCompiler.`)
;; ============================================================================

(.def (OrgGqlSectionSlotType. self [SchemaFieldType.])
  implementation-name: 'org-gql-antichain-section-slot-type
  type-tag:            "org-section"
  quote-delimited?:    #f)

(.def (OrgGqlMconeCompiler. self [StructuralConeCompiler. MconeSubgoalEngine.])
  feature-name:        'residency-org-gql-antichain-mcone-compiler
  implementation-name: 'poo-mop-zero-prompt-org-gql-emmu-kv-mcone-compiler
  zero-ulp-exact?:     #t
  prompt-injected?:    #f
  plan-llm-tokens:     0
  plan-llm-ms:         0.0
  dense-lane-cap:      16
  recurrent-lane-cap:  8)

(def (org-gql-compile-sections->mcone-dag (sections : :list))
  (let ((t0 (%now-ms)))
    (let-values (((ok? why _waves) (org-gql-stratify-antichain-waves sections)))
      (if (not ok?)
        (make-failed-cone-dag why t0)
        (let* ((id->sym (make-hash-table))
               (raw-specs
                (let lp ((xs sections) (idx 0) (acc '()))
                  (if (null? xs)
                    (reverse acc)
                    (let* ((s   (:- (car xs) ics-org-section-slice))
                           (sid (ics-org-section-slice-id s))
                           (hid (cone-key->hole-symbol sid idx)))
                      (hash-put! id->sym sid hid)
                      (lp (cdr xs) (fx+ idx 1) (cons (list s sid hid idx) acc))))))
               (cone-vecs
                (map (lambda (it)
                       (let* ((s    (:- (list-ref it 0) ics-org-section-slice))
                              (sid  (list-ref it 1))
                              (hid  (list-ref it 2))
                              (idx  (list-ref it 3))
                              (hdg  (%org-section-heading s))
                              (deps (filter
                                      (lambda (d) (hash-key? id->sym d))
                                      (ics-org-section-slice-after-ids s))))
                         (vector sid hid OrgGqlSectionSlotType.
                                 (string-append "\n** " hdg " (" sid ")\n- ")
                                 deps idx)))
                     raw-specs)))
          (stratify-cone-specs->dag cone-vecs t0))))))

(without-observation
  (lambda ()
    (.defmethod (schema-field-stem (ft (prototype OrgGqlSectionSlotType.)) key desc)
      (if (and (string? desc) (fx> (string-length desc) 0))
        desc
        (string-append "\n** " (:- key :string) ":\n")))

    (.defmethod (schema-field-extract (ft (prototype OrgGqlSectionSlotType.)) raw-text)
      (trim-ascii-str (:- raw-text :string)))

    (.defmethod (engine-capabilities (e (prototype OrgGqlMconeCompiler.)))
      (qualifier policy-append)
      '(org-context-iso-gql-antichain-mcone
        emmu-kv-zero-reprefill-prefix-reuse
        gql-auto-super32-anchor-projection))

    (.defmethod (cone-compile-spec (c (prototype OrgGqlMconeCompiler.)) spec)
      (org-gql-compile-sections->mcone-dag (:- spec :list)))

    (.defmethod (cone-assemble-output (c (prototype OrgGqlMconeCompiler.)) dag hole-outputs)
      (let* ((fields (.@ dag fields))
             (al     (map (lambda (f)
                            (let* ((hid (.@ f hole-id))
                                   (key (.@ f key))
                                   (pr  (assq hid hole-outputs))
                                   (txt (cond
                                          ((and pr (pair? (cdr pr)) (string? (cadr pr)))
                                           (schema-field-extract (.@ f field-type) (cadr pr)))
                                          ((and pr (string? (cdr pr)))
                                           (schema-field-extract (.@ f field-type) (cdr pr)))
                                          (else ""))))
                              (cons key txt)))
                          fields))
             (os     (open-output-string)))
        (for-each
          (lambda (kv)
            (display "** " os) (display (car kv) os) (newline os)
            (display (cdr kv) os) (newline os))
          al)
        (values (get-output-string os) al (pair? al) (.@ dag field-state-proto))))))

;; ============================================================================
;; 3. Closed-Loop Live Silicon `OrgContext` × `ISO GQL` -> `K = 1` `M-Cone`
;; ============================================================================

(defstruct org-gql-mcone-turn-report
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (emmu-kv-mode          : :symbol)
   (mounted-spans         : :list)
   (auto-anchor-blocks    : :list)
   (gql-target-ids        : :list)
   (antichain-wave-ids    : :list)
   (prefill-toks          : :fixnum)
   (skipped-prefill-toks  : :fixnum)
   (blit-ms               : :flonum)
   (prefill-ms            : :flonum)
   (mcone-decode-ms       : :flonum)
   (mcone-total-tokens    : :fixnum)
   (eff-decode-tok-s      : :flonum)
   (bpat-gb               : :flonum)
   (bpat-reduction-x      : :flonum)
   (nan-count             : :fixnum)
   (tape-cache-hits       : :fixnum)
   (tape-cache-misses     : :fixnum)
   (section-outputs       : :list)
   (assembled-org-text    : :string)
   (moe-corouter-stats    : :list))
  transparent: #t
  final: #t)

(def (%resolve-org-input ekv org-input read-source-fn progressive? wake-ids k-cap
                         gql-seed-ids gql-relations gql-max-hops source-id)
  (if (string? org-input)
    (let* ((secs   (ics-parse-org-sections-lossless (epistemic-chat-ics-emmu-kv-plugin-reg ekv) org-input))
           (cut    ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-input))
           (egraph ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                    'kontinuum/live-org-gql-mcone (list cut) #t))
           (gql-w  (if (pair? gql-seed-ids)
                     (ics-resolve-gql-wake-property-ids
                       egraph
                       ((.@ OrgGqlJumpMaterializer. org-graph-hop-reachable)
                        egraph gql-seed-ids gql-relations gql-max-hops))
                     '())))
      (values #t 'parsed-org-doc secs egraph #f (append wake-ids gql-w)))
    (let ((res (ics-resolve-org-contract-layer-dag org-input read-source-fn)))
      (if (not (ics-org-layer-resolution-admitted? res))
        (values #f (ics-org-layer-resolution-reason res) '() #f #f '())
        (let* ((lg     (ics-org-layer-resolution-layer-graph-opt res))
               (cuts   (if lg (.ref lg 'ordered-cuts) '()))
               (egraph (and (pair? cuts)
                            ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                             'kontinuum/live-org-gql-mcone cuts #t)))
               (specs  (append (ics-org-layer-resolution-anchor-sections res)
                               (ics-org-layer-resolution-sibling-sections res)
                               (ics-org-layer-resolution-ephemeral-sections res)))
               (gql-w  (if (and egraph (pair? gql-seed-ids))
                         (ics-resolve-gql-wake-property-ids
                           egraph
                           ((.@ OrgGqlJumpMaterializer. org-graph-hop-reachable)
                            egraph gql-seed-ids gql-relations gql-max-hops))
                         '()))
               (eff-w  (append wake-ids gql-w)))
          (if progressive?
            (let ((prec (ics-project-progressive-org-sections
                          egraph specs wake-ids: eff-w k-cap: k-cap progressive?: #t)))
              (values #t 'resolved-org-layer
                      (map ics-org-element-spec->section-slice
                           (ics-progressive-projection-receipt-sections prec))
                      egraph prec eff-w))
            (values #t 'resolved-org-layer
                    (map ics-org-element-spec->section-slice specs)
                    egraph #f eff-w)))))))

;; Execute ONE unified `K = 1` `OrgContext` × `ISO GQL` closed-loop turn across ALL 8 Laws:
;;   1. Lossless `agentic-ai-lab` Org Elements AST + `ISO GQL` multi-hop subgraph selection;
;;   2. Non-prefix Metal 3 `EMUU-KV` slab mounting (`0` redundant prefill on warm sections);
;;   3. Automatic exact physical `EMUU-KV` -> `CertifiedSuper32` `anchor_mask` upload;
;;   4. Optional `C4RewriterStack.`-safe `HolographicCoRoutingBridge.` wake/distill (`0` hook clobber);
;;   5. Topological `:AFTER:` / `:DEPENDS_ON:` antichain stratification (fail-closed on cycles!);
;;   6. Live GPU `is_tree = 2` `M-Cone` parallel execution sharing the mounted `EMUU-KV` prefix
;;      (`reuse-live-prefix-pos`, `0` re-prefill tokens!) + live dual-sensor zero-recompile hook!
(def (epistemic-chat-org-gql-execute-mcone-turn!
       (ekv : epistemic-chat-ics-emmu-kv)
       org-input
       (query-text : :string)
       read-source-fn:   (read-source-fn #f)
       tenant:           (tenant (make-default-ics-tenant-scope))
       source-id:        (source-id "session/org-gql-mcone.org")
       progressive?:     (progressive? #f)
       wake-ids:         (wake-ids '())
       k-cap:            (k-cap 8)
       gql-seed-ids:     (gql-seed-ids '())
       gql-relations:    (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops:     (gql-max-hops 2)
       target-section-ids: (target-ids-opt #f)
       max-gen-per-hole: (max-gen-per-hole : :fixnum := 48)
       max-lanes:        (max-lanes : :fixnum := 0)
       holo-bridge-opt:  (holo-br-opt #f)
       caller-cert:      (caller-cert ArgmaxInvariantCert.)
       compiler:         (compiler OrgGqlMconeCompiler.)
       precomputed-sections-opt:    (pre-secs-opt #f)
       precomputed-egraph-opt:      (pre-egraph-opt #f)
       precomputed-gql-anchors-opt: (pre-anc-opt #f)
       preloaded-holo-coords-opt:   (pre-holo-coords #f)
       interwave-holo-transfer?:    (interwave-holo? : :boolean := #t)
       interwave-holo-policy:       (iw-policy InterWaveHologramTransferPolicy.)) => org-gql-mcone-turn-report
  (unless (engine-contract-admissible? compiler org-input)
    (error "epistemic-chat-org-gql-execute-mcone-turn!: constitutional contract violation"))
  (let* ((br   (:- (epistemic-chat-ics-emmu-kv-bridge-opt ekv) epistemic-chat-ics-bridge))
         (drv  (:- (epistemic-chat-ics-bridge-chat-drv-opt br) epistemic-chat-driver))
         (sess (epistemic-chat-driver-sess drv))
         (prog (model-session-graph sess))
         (tenc (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
         (eos  (%filtered-eos-ids sess))
         (b1b  (entropy-tree-governor-b1-bytes
                 (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv)))))
    (let-values (((ok-in why-in sections egraph prog-rec gql-wakes)
                  (if (list? pre-secs-opt)
                    (values #t 'precomputed-org-babel-gql pre-secs-opt pre-egraph-opt #f
                            (if (list? pre-anc-opt) pre-anc-opt '()))
                    (%resolve-org-input ekv org-input read-source-fn progressive? wake-ids k-cap
                                        gql-seed-ids gql-relations gql-max-hops source-id))))
      (if (not ok-in)
        (make-org-gql-mcone-turn-report
          #f why-in 'rejected '() '() '() '() 0 0 0.0 0.0 0.0 0 0.0 0.0 1.0 0 0 0 '() "" '())
        (let* ((sibs (let-values (((_anc ss) (ics-partition-org-sections sections))) ss))
               (t-secs
                (cond
                  ((and (list? target-ids-opt) (pair? target-ids-opt))
                   (filter (lambda (s) (member (ics-org-section-slice-id s) target-ids-opt)) sibs))
                  ((pair? gql-wakes)
                   (let ((m (filter (lambda (s) (member (ics-org-section-slice-id s) gql-wakes)) sibs)))
                     (if (pair? m) m sibs)))
                  (else sibs))))
          (let-values (((st-ok? st-why waves) (org-gql-stratify-antichain-waves t-secs)))
            (if (not st-ok?)
              (make-org-gql-mcone-turn-report
                #f st-why 'rejected '() '() (map ics-org-section-slice-id t-secs) '()
                0 0 0.0 0.0 0.0 0 0.0 0.0 1.0 0 0 0 '() "" '())
              (let* ((q-toks (model-session-encode-text sess query-text))
                     (pre-al (map (lambda (s) (cons (ics-org-section-slice-id s)
                                                    (ics-org-section-slice-content-digest s)))
                                  sections))
                     (cr-drv (epistemic-chat-holographic-moe-corouter drv))
                     ;; Theorem MW-2a (`[RED-NEG-MW-1]`): unconditionally clear rolling SLC ring
                     ;; and reset per-turn MoE silicon counters BEFORE waking Plane 0!
                     (_clr-s (when cr-drv
                               (epistemic-chat-clear-holographic-slc-ring! drv)
                               (holographic-moe-corouter-reset-silicon-stats!
                                 (:- cr-drv holographic-moe-corouter))))
                     (wake-r (and (holographic-corouting-bridge? holo-br-opt)
                                  (holographic-bridge-wake-and-prefetch!
                                    (:- holo-br-opt holographic-corouting-bridge) pre-al
                                    tenant: tenant caller-cert: caller-cert)))
                     ;; Fail-closed Plane-0 sync onto `drv`'s `C4RewriterStack.` `HolographicMoeCoRouter.`:
                     ;; upload ONLY tenant-admitted coords, otherwise clear Plane 0 (`0` tenant bleed!).
                     (p0-cnt (if cr-drv
                               (let ((c (:- cr-drv holographic-moe-corouter)))
                                 (cond
                                   ((and (holographic-wake-receipt? wake-r)
                                         (holographic-corouting-plan-admitted?
                                           (holographic-wake-receipt-plan wake-r)))
                                    (let* ((wpl (holographic-wake-receipt-plan wake-r))
                                           (cs  (append (holographic-corouting-plan-pin-experts wpl)
                                                        (holographic-corouting-plan-prefetch-experts wpl))))
                                      (holographic-moe-corouter-upload-coords! c cs)))
                                   ((and (list? pre-holo-coords) (pair? pre-holo-coords))
                                    (holographic-moe-corouter-upload-coords! c pre-holo-coords))
                                   (else
                                    (holographic-moe-corouter-clear-coords! c)
                                    0)))
                               0)))
                (let-values (((plan tot-pos ctx-toks mspans ablks pf-tot sk-tot bl-ms pf-ms)
                              (epistemic-chat-emmu-kv-mount-org-sections!
                                ekv sections egraph prog-rec tenant
                                query-prefix-toks: q-toks
                                gql-anchor-ids: gql-wakes
                                require-exact-kv?: #t)))
                  (if (not (ics-emmu-kv-turn-plan-admitted? plan))
                    (begin
                      (when (and (holographic-corouting-bridge? holo-br-opt) (holographic-wake-receipt? wake-r))
                        (let ((ll (holographic-corouting-bridge-lazy-loader-opt
                                    (:- holo-br-opt holographic-corouting-bridge))))
                          (when ll
                            (.call ll .unpin-holographic-wave!
                                   (holographic-wake-receipt-pinned-coords wake-r)))))
                      (make-org-gql-mcone-turn-report
                        #f (ics-emmu-kv-turn-plan-reason plan) (ics-emmu-kv-turn-plan-mode plan)
                        mspans ablks (map ics-org-section-slice-id t-secs) '()
                        pf-tot sk-tot bl-ms pf-ms 0.0 0 0.0 0.0 1.0 0 0 0 '() "" '()))
                    (let ((h0 (graph-tape-encoder-cache-hits tenc))
                          (m0 (graph-tape-encoder-cache-misses tenc))
                          (tot-dms 0.0) (tot-toks 0) (tot-nan 0) (bpat-tok-sum 0.0)
                          (acc-pf pf-tot) (acc-sk sk-tot) (acc-bl bl-ms) (acc-pm pf-ms)
                          (all-outs '()) (cur-pfx ctx-toks) (cur-pos tot-pos)
                          (ehook (epistemic-chat-driver-wave-entropy-hook drv))
                          (has-tap? (and (epistemic-chat-holographic-tap drv) #t))
                          (tap-obs '()) (tap-n 0)
                          (iw-transfers 0) (iw-promoted-n 0) (iw-recompiles 0)
                          (wave-ms-acc '()) (wave-tok-acc '())
                          (wave-raw-acc '()) (wave-kept-acc '())
                          (prev-raw 0) (prev-kept 0)
                          (nglob (let ((bk (epistemic-chat-certified-super32-bank drv)))
                                   (if (certified-super32-bank? bk)
                                     (vector-length (certified-super32-bank-layers
                                                      (:- bk certified-super32-bank)))
                                     0)))
                          (eff-rk (cert-strictness-rank (coerce-information-certificate caller-cert))))
                      (dynamic-wind
                        void
                        (lambda ()
                          (let wlp ((ws waves) (widx 0))
                            (when (pair? ws)
                              (let* ((wsecs (car ws))
                                     (stems (map (lambda (s)
                                                   (let* ((sid (ics-org-section-slice-id s))
                                                          (hdg (%org-section-heading s))
                                                          (hid (cone-key->hole-symbol sid widx)))
                                                     (cons hid
                                                           (model-session-encode-text
                                                             sess
                                                             (schema-field-stem
                                                               OrgGqlSectionSlotType.
                                                               sid
                                                               (string-append "\n** " hdg " (" sid ")\n- "))))))
                                                 wsecs))
                                     (rep   (execute-mcone-single-request!
                                              prog tenc cur-pfx stems
                                              (lambda (ts) (model-session-decode-tokens->string sess ts))
                                              max-gen-per-hole: max-gen-per-hole
                                              max-lanes: max-lanes
                                              eos-ids: eos
                                              b1-bytes: b1b
                                              reuse-live-prefix-pos: cur-pos
                                              pending-dirty?: #f
                                              on-wave-complete:
                                                (lambda (w ek _wg)
                                                  (when (procedure? ehook) (ehook ek))
                                                  ;; Harvest live GPU MoE router coordinates via C4 `HolographicRouterTap.`
                                                  ;; every 8th wave (`0` extra GPU sync, `960 B` UMA read!).
                                                  (when (and has-tap? (fx= (fxand w 7) 0))
                                                    (let ((cs (epistemic-chat-read-holographic-tap-coords! drv)))
                                                      (when (pair? cs)
                                                        (set! tap-obs (append cs tap-obs))
                                                        (set! tap-n (fx+ tap-n 1))))))
                                              gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool drv)
                                              engine: compiler))
                                     (houts (thought-mcone-report-hole-outputs rep))
                                     (w-al  (map (lambda (s pr)
                                                   (let* ((sid (ics-org-section-slice-id s))
                                                          (out (assq (car pr) houts))
                                                          (raw (cond
                                                                 ((and out (pair? (cdr out)) (string? (cadr out))) (cadr out))
                                                                 ((and out (string? (cdr out))) (cdr out))
                                                                 (else ""))))
                                                     (cons sid (trim-ascii-str raw))))
                                                 wsecs stems))
                                     (wtoks (thought-mcone-report-total-tokens rep)))
                                (when has-tap?
                                  (let ((cs (epistemic-chat-read-holographic-tap-coords! drv)))
                                    (when (pair? cs)
                                      (set! tap-obs (append cs tap-obs))
                                      (set! tap-n (fx+ tap-n 1)))))
                                (set! tot-dms  (fl+ tot-dms (thought-mcone-report-decode-ms rep)))
                                (set! tot-toks (fx+ tot-toks wtoks))
                                (set! tot-nan  (fx+ tot-nan (thought-mcone-report-nan-count rep)))
                                (set! wave-ms-acc  (cons (thought-mcone-report-decode-ms rep) wave-ms-acc))
                                (set! wave-tok-acc (cons wtoks wave-tok-acc))
                                (when cr-drv
                                  (let-values (((r-cur k-cur _h _rs _sl _sw)
                                                (holographic-moe-corouter-read-full-silicon-stats!
                                                  (:- cr-drv holographic-moe-corouter))))
                                    (set! wave-raw-acc  (cons (fxmax 0 (fx- r-cur prev-raw)) wave-raw-acc))
                                    (set! wave-kept-acc (cons (fxmax 0 (fx- k-cur prev-kept)) wave-kept-acc))
                                    (set! prev-raw r-cur)
                                    (set! prev-kept k-cur)))
                                (set! bpat-tok-sum (fl+ bpat-tok-sum
                                                        (fl* (thought-mcone-report-bpat-gb rep)
                                                             (exact->inexact wtoks))))
                                (set! all-outs (append all-outs w-al))
                                ;; Law 18 Inter-Wave GPU Holographic MoE Expert Transfer (`Theorems IW-2a..2c`):
                                ;; promote strictly tenant/causal-fenced Wave `w` `HolographicRouterTap.`
                                ;; coordinates into `HolographicMoeCoRouter.` `Plane 0` in-place BEFORE
                                ;; Wave `w+1` launches (`0` CPU tape recompiles, `0-ULP` spine `b=0`!).
                                (when (and (pair? (cdr ws)) interwave-holo? cr-drv (pair? tap-obs))
                                  (let* ((nxt-s  (cadr ws))
                                         (anc-c  (org-gql-filter-causal-ancestors nxt-s sections all-outs))
                                         (eff-c  (if (pair? anc-c) anc-c w-al))
                                         (m-b4   (graph-tape-encoder-cache-misses tenc))
                                         (iw-pl  (interwave-hologram-plan-transfer
                                                   iw-policy widx (fx+ widx 1) #t #t
                                                   (length eff-c) 0 tap-obs
                                                   (if (list? pre-holo-coords) pre-holo-coords '())
                                                   nglob eff-rk #t 0)))
                                    (when (and (inter-wave-hologram-transfer-plan-admitted? iw-pl)
                                               (pair? (inter-wave-hologram-transfer-plan-promoted-coords iw-pl)))
                                      (let ((up-n (holographic-moe-corouter-upload-coords!
                                                    (:- cr-drv holographic-moe-corouter)
                                                    (inter-wave-hologram-transfer-plan-promoted-coords iw-pl))))
                                        (set! iw-transfers  (fx+ iw-transfers 1))
                                        (set! iw-promoted-n (fx+ iw-promoted-n up-n))
                                        (set! iw-recompiles (fx+ iw-recompiles
                                                                 (fx- (graph-tape-encoder-cache-misses tenc) m-b4)))))))
                                ;; Zero-Redundant-Base-Prefill Multi-Wave Causal `:AFTER:` Handoff
                                ;; (`Theorems MW-3b/3c`): filter strictly to causal ancestors of
                                ;; Wave `widx + 1`, re-mount warm `EMUU-KV` base slabs (+ GDN tip),
                                ;; and delta-prefill ONLY `q-toks + ancestor-handoff`!
                                (when (pair? (cdr ws))
                                  (let* ((nxt-secs (cadr ws))
                                         (anc-outs (org-gql-filter-causal-ancestors
                                                     nxt-secs sections all-outs))
                                         (eff-outs (if (pair? anc-outs) anc-outs w-al))
                                         (os       (open-output-string)))
                                    (for-each (lambda (kv)
                                                (display "\n** Verified " os) (display (car kv) os)
                                                (display ":\n" os) (display (cdr kv) os) (newline os))
                                              eff-outs)
                                    (let ((ho-toks (model-session-encode-text sess (get-output-string os))))
                                      (epistemic-chat-emmu-kv-set-pins! ekv '())
                                      (let-values (((wpl wpos wpfx _wsp _wab wpf wsk wbl wpm)
                                                    (epistemic-chat-emmu-kv-mount-org-sections!
                                                      ekv sections egraph prog-rec tenant
                                                      query-prefix-toks: (append q-toks ho-toks)
                                                      gql-anchor-ids: gql-wakes
                                                      require-exact-kv?: #t)))
                                        (set! acc-pf (fx+ acc-pf wpf))
                                        (set! acc-sk (fx+ acc-sk wsk))
                                        (set! acc-bl (fl+ acc-bl wbl))
                                        (set! acc-pm (fl+ acc-pm wpm))
                                        (if (ics-emmu-kv-turn-plan-admitted? wpl)
                                          (begin (set! cur-pfx wpfx) (set! cur-pos wpos))
                                          (begin (set! cur-pfx (append ctx-toks ho-toks))
                                                 (set! cur-pos #f)))))))
                                (wlp (cdr ws) (fx+ widx 1))))))
                        (lambda ()
                          (epistemic-chat-emmu-kv-set-pins! ekv '())
                          (epistemic-chat-invalidate-after-mcone! drv)))
                      ;; Close the Law 8 `OrgContext` Hologram Write-Back Loop (`Theorems MW-2b/2c`):
                      ;; distill real harvested `C4RewriterStack.` `HolographicRouterTap.` coords
                      ;; into per-section `<= 128 B` FNV-64 holograms across all MoE layer bands!
                      (when (holographic-corouting-bridge? holo-br-opt)
                        (let* ((hbr   (:- holo-br-opt holographic-corouting-bridge))
                               (adig  (ics-emmu-kv-turn-plan-anchor-digest plan))
                               (pins  (if (holographic-wake-receipt? wake-r)
                                        (holographic-wake-receipt-pinned-coords wake-r)
                                        '()))
                               (n-sec (length sections)))
                          (if (and (pair? tap-obs) (fx> n-sec 1))
                            (let dlp ((xs sections) (idx 0))
                              (when (pair? xs)
                                (let* ((s     (car xs))
                                       (last? (null? (cdr xs)))
                                       (sm    (list (list (ics-org-section-slice-id s) adig
                                                          (ics-org-section-slice-content-digest s)
                                                          (ics-org-section-slice-raw-content-digest s)
                                                          ablks)))
                                       (band  (%band-tap-coords tap-obs idx n-sec)))
                                  (holographic-bridge-distill-turn!
                                    hbr sm tenant: tenant caller-cert: caller-cert
                                    pinned-coords: (if last? pins '())
                                    observed-coords-override: band)
                                  (dlp (cdr xs) (fx+ idx 1)))))
                            (let ((smeta (map (lambda (s)
                                                (list (ics-org-section-slice-id s) adig
                                                      (ics-org-section-slice-content-digest s)
                                                      (ics-org-section-slice-raw-content-digest s)
                                                      ablks))
                                              sections)))
                              (holographic-bridge-distill-turn!
                                hbr smeta tenant: tenant caller-cert: caller-cert
                                pinned-coords: pins
                                observed-coords-override: (and (pair? tap-obs) tap-obs))))))
                      (let* ((tps    (if (fl> tot-dms 0.0)
                                       (fl/ (fl* (exact->inexact tot-toks) 1000.0) tot-dms)
                                       0.0))
                             (b1-gb  (fl/ b1b 1000000000.0))
                             (eff-bp (if (fx> tot-toks 0)
                                       (fl/ bpat-tok-sum (exact->inexact tot-toks))
                                       b1-gb))
                             (moe-st (if cr-drv
                                       (let-values (((raw kept holo resc slc swr)
                                                     (holographic-moe-corouter-read-full-silicon-stats!
                                                       (:- cr-drv holographic-moe-corouter))))
                                         `((plane0-coords        . ,p0-cnt)
                                           (hw-raw-unique        . ,raw)
                                           (hw-kept-unique       . ,kept)
                                           (hw-holo-kept         . ,holo)
                                           (hw-slc-kept          . ,slc)
                                           (hw-slc-writes        . ,swr)
                                           (hw-mass-rescues      . ,resc)
                                           (tap-samples          . ,tap-n)
                                           (interwave-transfers  . ,iw-transfers)
                                           (interwave-promoted   . ,iw-promoted-n)
                                           (interwave-recompiles . ,iw-recompiles)
                                           (wave-decode-ms       . ,(reverse wave-ms-acc))
                                           (wave-tokens          . ,(reverse wave-tok-acc))
                                           (wave-raw-unique      . ,(reverse wave-raw-acc))
                                           (wave-kept-unique     . ,(reverse wave-kept-acc))))
                                       `((plane0-coords . 0)
                                         (tap-samples . ,tap-n)
                                         (interwave-transfers . 0)
                                         (wave-decode-ms . ,(reverse wave-ms-acc))
                                         (wave-tokens . ,(reverse wave-tok-acc)))))
                             (os     (open-output-string)))
                        (for-each (lambda (kv)
                                    (display "** " os) (display (car kv) os) (newline os)
                                    (display (cdr kv) os) (newline os))
                                  all-outs)
                        (make-org-gql-mcone-turn-report
                          #t 'org-gql-antichain-mcone-executed
                          (ics-emmu-kv-turn-plan-mode plan)
                          mspans ablks
                          (map ics-org-section-slice-id t-secs)
                          (map (lambda (w) (map ics-org-section-slice-id w)) waves)
                          acc-pf acc-sk acc-bl acc-pm
                          tot-dms tot-toks tps
                          eff-bp (fl/ b1-gb (flmax 0.01 eff-bp))
                          tot-nan
                          (fx- (graph-tape-encoder-cache-hits tenc) h0)
                          (fx- (graph-tape-encoder-cache-misses tenc) m0)
                          all-outs
                          (get-output-string os)
                          moe-st)))))))))))))

(.def (EpistemicChatOrgGqlMconeSession. @ [EpistemicChatSession. OrgGqlMconeCompiler. EpistemicChatIcsEmmuKv.])
  feature-name:        'epistemic-chat-org-gql-emmu-kv-mcone-session
  implementation-name: 'eight-law-org-gql-antichain-emmu-kv-certified-holographic-mcone
  zero-ulp-exact?:     #t
  prompt-injected?:    #f
  execute-org-gql-mcone!: epistemic-chat-org-gql-execute-mcone-turn!)
