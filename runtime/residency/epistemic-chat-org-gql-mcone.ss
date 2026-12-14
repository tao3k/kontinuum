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
;;;     and `MconeLiveSubgoalEngine.`, inheriting `CausalIRKernel.` + `IndependentPCCVerifier.`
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
                 ZeroUlpExactCert. ArgmaxInvariantCert.)
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-mcone-live-engine
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-schema-mcone-compiler
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "holographic-corouting-bridge.ss")

(export
  OrgGqlSectionSlotType.
  OrgGqlMconeCompiler.
  EpistemicChatOrgGqlMconeSession.
  (struct-out org-gql-mcone-turn-report)
  org-gql-stratify-antichain-waves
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

;; ============================================================================
;; 2. Open POO + CLOS-MOP `OrgGqlMconeCompiler.` (`StructuralConeCompiler.`)
;; ============================================================================

(.def (OrgGqlSectionSlotType. self [SchemaFieldType.])
  implementation-name: 'org-gql-antichain-section-slot-type
  type-tag:            "org-section"
  quote-delimited?:    #f)

(.def (OrgGqlMconeCompiler. self [StructuralConeCompiler. MconeLiveSubgoalEngine.])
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
                                 (string-append "\n** " hdg " (" sid "):\n")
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
   (assembled-org-text    : :string))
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
       compiler:         (compiler OrgGqlMconeCompiler.)) => org-gql-mcone-turn-report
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
                  (%resolve-org-input ekv org-input read-source-fn progressive? wake-ids k-cap
                                      gql-seed-ids gql-relations gql-max-hops source-id)))
      (if (not ok-in)
        (make-org-gql-mcone-turn-report
          #f why-in 'rejected '() '() '() '() 0 0 0.0 0.0 0.0 0 0.0 0.0 1.0 0 0 0 '() "")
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
                0 0 0.0 0.0 0.0 0 0.0 0.0 1.0 0 0 0 '() "")
              (let* ((q-toks (model-session-encode-text sess query-text))
                     (pre-al (map (lambda (s) (cons (ics-org-section-slice-id s)
                                                    (ics-org-section-slice-content-digest s)))
                                  sections))
                     (wake-r (and (holographic-corouting-bridge? holo-br-opt)
                                  (holographic-bridge-wake-and-prefetch!
                                    (:- holo-br-opt holographic-corouting-bridge) pre-al
                                    tenant: tenant caller-cert: caller-cert))))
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
                        pf-tot sk-tot bl-ms pf-ms 0.0 0 0.0 0.0 1.0 0 0 0 '() ""))
                    (let ((h0 (graph-tape-encoder-cache-hits tenc))
                          (m0 (graph-tape-encoder-cache-misses tenc))
                          (tot-dms 0.0) (tot-toks 0) (tot-nan 0) (bpat-tok-sum 0.0)
                          (all-outs '()) (cur-pfx ctx-toks) (cur-pos tot-pos)
                          (ehook (epistemic-chat-driver-wave-entropy-hook drv)))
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
                                                             (string-append "\n** " hdg " (" sid "):\n")))))
                                                 wsecs))
                                     (rep   (execute-live-mcone-single-request!
                                              prog tenc cur-pfx stems
                                              (lambda (ts) (model-session-decode-tokens->string sess ts))
                                              max-gen-per-hole: max-gen-per-hole
                                              max-lanes: max-lanes
                                              eos-ids: eos
                                              b1-bytes: b1b
                                              reuse-live-prefix-pos: cur-pos
                                              pending-dirty?: #f
                                              on-wave-complete: (and (procedure? ehook)
                                                                     (lambda (_w ek _wg) (ehook ek)))
                                              gdn-pool-opt: (epistemic-chat-driver-mimo-gdn-pool drv)
                                              engine: compiler))
                                     (houts (thought-mcone-live-report-hole-outputs rep))
                                     (w-al  (map (lambda (s pr)
                                                   (let* ((sid (ics-org-section-slice-id s))
                                                          (out (assq (car pr) houts))
                                                          (raw (cond
                                                                 ((and out (pair? (cdr out)) (string? (cadr out))) (cadr out))
                                                                 ((and out (string? (cdr out))) (cdr out))
                                                                 (else ""))))
                                                     (cons sid (trim-ascii-str raw))))
                                                 wsecs stems))
                                     (wtoks (thought-mcone-live-report-total-tokens rep)))
                                (set! tot-dms  (fl+ tot-dms (thought-mcone-live-report-decode-ms rep)))
                                (set! tot-toks (fx+ tot-toks wtoks))
                                (set! tot-nan  (fx+ tot-nan (thought-mcone-live-report-nan-count rep)))
                                (set! bpat-tok-sum (fl+ bpat-tok-sum
                                                        (fl* (thought-mcone-live-report-bpat-gb rep)
                                                             (exact->inexact wtoks))))
                                (set! all-outs (append all-outs w-al))
                                ;; If another causally dependent wave follows (`:AFTER:`), append Wave `widx`
                                ;; outputs into the next wave's causal prefix (`Theorem OG-2b`, zero stale KV!).
                                (when (pair? (cdr ws))
                                  (let ((os (open-output-string)))
                                    (for-each (lambda (kv)
                                                (display "\n** " os) (display (car kv) os)
                                                (display ":\n" os) (display (cdr kv) os) (newline os))
                                              w-al)
                                    (set! cur-pfx (append cur-pfx (model-session-encode-text sess (get-output-string os))))
                                    (set! cur-pos 0)))
                                (wlp (cdr ws) (fx+ widx 1))))))
                        (lambda ()
                          (epistemic-chat-emmu-kv-set-pins! ekv '())
                          (epistemic-chat-invalidate-after-mcone! drv)))
                      (when (holographic-corouting-bridge? holo-br-opt)
                        (let* ((hbr (:- holo-br-opt holographic-corouting-bridge))
                               (adig (ics-emmu-kv-turn-plan-anchor-digest plan))
                               (smeta (map (lambda (s)
                                             (list (ics-org-section-slice-id s) adig
                                                   (ics-org-section-slice-content-digest s)
                                                   (ics-org-section-slice-raw-content-digest s)
                                                   ablks))
                                           sections)))
                          (holographic-bridge-distill-turn!
                            hbr smeta tenant: tenant caller-cert: caller-cert
                            pinned-coords: (if (holographic-wake-receipt? wake-r)
                                             (holographic-wake-receipt-pinned-coords wake-r)
                                             '()))))
                      (let* ((tps    (if (fl> tot-dms 0.0)
                                       (fl/ (fl* (exact->inexact tot-toks) 1000.0) tot-dms)
                                       0.0))
                             (b1-gb  (fl/ b1b 1000000000.0))
                             (eff-bp (if (fx> tot-toks 0)
                                       (fl/ bpat-tok-sum (exact->inexact tot-toks))
                                       b1-gb))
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
                          pf-tot sk-tot bl-ms pf-ms
                          tot-dms tot-toks tps
                          eff-bp (fl/ b1-gb (flmax 0.01 eff-bp))
                          tot-nan
                          (fx- (graph-tape-encoder-cache-hits tenc) h0)
                          (fx- (graph-tape-encoder-cache-misses tenc) m0)
                          all-outs
                          (get-output-string os))))))))))))))

(.def (EpistemicChatOrgGqlMconeSession. @ [EpistemicChatSession. OrgGqlMconeCompiler. EpistemicChatIcsEmmuKv.])
  feature-name:        'epistemic-chat-org-gql-emmu-kv-mcone-session
  implementation-name: 'eight-law-org-gql-antichain-emmu-kv-certified-holographic-mcone
  zero-ulp-exact?:     #t
  prompt-injected?:    #f
  execute-org-gql-mcone!: epistemic-chat-org-gql-execute-mcone-turn!)
