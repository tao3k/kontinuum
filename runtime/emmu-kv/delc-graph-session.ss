;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DELC-GraphKV Hardened Live Epistemic Session Engine (`REQ-DELC-1..13`).
;;; Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`, idiomatic POO + CLOS-MOP.

(import :std/format
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .@ .def .mix object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
                 c4-ascent-analyze-table
                 c4-ascent-analysis-cycle-nodes
                 c4-ascent-analysis-invalidated-nodes
                 c4-ascent-analysis-pic-eligible-nodes
                 c4-ascent-analysis-dead-overrides
                 c4-ascent-analysis-edb-fact-count)
        (only-in :tao3k/kontinuum/std/lease/memory-floor-governor
                 memory-floor-governor?
                 floor-governor-acquire-wave-borrow!
                 floor-governor-release-wave-borrow!
                 delc-session-residency-floor-telemetry)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 +emmu-direct-phase-liquid+
                 +emmu-direct-phase-symbolic+
                 +emmu-direct-flag-dred-alive+
                 emmu-direct-arena-capacity
                 emmu-direct-arena-seq-ver
                 emmu-direct-arena-domain-tag
                 emmu-direct-arena-epoch-gen
                 emmu-direct-arena-ghost-sig
                 emmu-direct-arena-thermo-phase
                 emmu-direct-arena-shadow-price
                 emmu-direct-arena-flags
                 emmu-arena-create-direct
                 emmu-planes-disjoint-direct
                 emmu-publish-direct!
                 emmu-pcore-read-direct
                 emmu-pricing-sweep-direct!
                 emmu-dred-invalidate-direct!
                 emmu-verify-milestone-direct!
                 emmu-symbolic-escape-direct!
                 emmu-deterministic-recall-direct!
                 emmu-firewall-quarantined-direct
                 emmu-ghost-scan-direct)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/objects
                 DelcGraphKvBase. DelcSplitMerkleHybridPolicy. DelcSymbolicEscapePolicy.)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
                 context-fact-entry-key
                 context-fact-entry-value
                 context-fact-entry-turn-num
                 context-fact-entry-superseded-by
                 context-ledger-state
                 context-ledger-state-active-facts
                 context-ledger-state-historical-facts
                 context-ledger-state-user-turns-seen
                 context-ledger-state-supersessions
                 certified-temporal-frame
                 certified-temporal-frame?
                 certified-temporal-frame-speech-act
                 certified-temporal-frame-delta-supersessions
                 certified-temporal-frame-hypothetical-shadow
                 certified-temporal-frame-zero-gpu-audit-cnl
                 certified-temporal-frame-ledger
                 context-ledger-prepare-frame
                 context-ledger-msg-role
                 context-ledger-msg-content)
        (only-in :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
                 semantic-open-ledger-create
                 semantic-build-certified-frame!
                 semantic-route-decision-margin-bp
                 semantic-route-decision-failed-closed?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/delc-jtms-superposition
                 delc-jtms-store delc-jtms-store-preserved-total delc-jtms-store-invalidated-total
                 delc-jtms-store-conflict-total delc-jtms-store-drift-repairs
                 delc-idwr-wave-verdict delc-idwr-wave-verdict-best-action
                 delc-idwr-wave-verdict-profile-slot delc-idwr-wave-verdict-witness-u64
                 delc-idwr-wave-verdict-early-exit-mode delc-idwr-wave-verdict-prefetch-admitted?
                 delc-idwr-wave-verdict-risk-milli delc-idwr-wave-verdict-halt-admitted?
                 delc-pillar2-turn-metrics delc-pillar2-turn-metrics-par-siblings-equidistant?
                 delc-pillar2-turn-metrics-par-virtual-rope-start delc-pillar2-turn-metrics-ast-bridge-bps
                 delc-pillar2-turn-metrics-ast-bridge-admitted? delc-jtms-store-create
                 delc-jtms-assert-just! delc-jtms-has-conflict? delc-jtms-clear-ephemeral-branches!
                 delc-compute-pillar2-turn-metrics delc-format-ledger-frontier-block
                 jtms-propagate-invalidation! idwr-govern-wavefront! DelcJtmsSuperpositionEngine.)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
                 delc-compute-pillar6-turn-metrics)
        "./delc-graph-session-arena.ss")

(export
  (struct-out delc-graph-node)
  (struct-out delc-graph-session)
  (struct-out delc-turn-projection)
  DelcGraphSessionEngine.
  delc-compile-and-project!
  delc-compile-with-frame!
  delc-session-make-custom-capacity
  delc-session-for-runtime
  delc-session-reset!
  delc-session-execute-turn!
  delc-session-execute-chat-request!
  delc-session-attach-floor-governor!
  delc-compute-h-spine-u8
  delc-projection-telemetry-hash)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; POO + CLOS-MOP DELC-GraphKV Session Compiler & Causal Frontier Projector
;; ============================================================================

(.def (DelcGraphSessionEngine. @ [DelcSplitMerkleHybridPolicy.])
  engine-id: 'delc-graph-kv-epistemic-session)

(for-each force-object (list DelcGraphKvBase. DelcSplitMerkleHybridPolicy. DelcSymbolicEscapePolicy. DelcGraphSessionEngine.))

(.defgeneric delc-compile-and-project! (engine sess msgs policy))

(def (%first-role-msg (msgs : :list) (role : :string))
  (let lp ((xs msgs))
    (cond
      ((null? xs) #f)
      ((equal? (context-ledger-msg-role (car xs)) role) (car xs))
      (else (lp (cdr xs))))))

(def (%fact-node-id (key : :string) (turn : :fixnum)) => :string
  (format "fact:%a:t%a" key turn))

;; Core DELC-GraphKV compilation & projection engine (caller holds `s.mu`!).
(def (%delc-compile-with-frame-locked! (sess : delc-graph-session)
                                       (msgs : :list)
                                       (policy : :t)
                                       (frame : certified-temporal-frame)
                                       (ref-context-opt : :t)
                                       (sem-gate-mode : :symbol)
                                       (sem-margin-bp : :fixnum))
  (using ((s sess :- delc-graph-session)
          (fr frame :- certified-temporal-frame)
          (led fr.ledger :- context-ledger-state))
    ;; Acquire live MemoryFloorGovernor wave-borrow when attached (fail-closed!).
    (let* ((fg-pair  (atomic-box-ref *delc-floor-gov-box* (memory-order acquire)))
           (fg       (and (pair? fg-pair) (car fg-pair)))
           (fg-slab  (and (pair? fg-pair) (cdr fg-pair)))
           (borrowed? (if fg (floor-governor-acquire-wave-borrow! fg 'delc-slab fg-slab) #t)))
      (unless borrowed?
        (error "delc-session wave-borrow denied by MemoryFloorGovernor" fg-slab))
      (unwind-protect
        (begin
        (set! s.total-steps (fx+ s.total-steps 1))
        (let* ((sys-m   (%first-role-msg msgs "system"))
               ;; Hardened Fix #6 (`REQ-DELC-8`): ZERO hardcoded `"option a"/"方案a"` keywords!
               ;; Reference scope is EITHER explicit `reference_context` OR the initial user context message.
               (ref-txt (cond
                          ((and (string? ref-context-opt) (fx> (string-length ref-context-opt) 0))
                           ref-context-opt)
                          (else
                           (let ((u0 (%first-role-msg msgs "user")))
                             (and u0
                                  (fx> (length msgs) 2)
                                  (context-ledger-msg-content u0))))))
               (rev     (reverse msgs))
               (last-m  (and (pair? rev) (car rev)))
               (last-tx (if last-m (context-ledger-msg-content last-m) ""))
               (sa      fr.speech-act)
               (escape? (.@ policy symbolic-escape-phase4?))
               (max-ham (.@ policy ghost-scan-max-hamming))
               (view-ids '())
               (mut-ids  '()))
          ;; 1. Publish immutable System Spine (stratum 0) & Reference Scope (stratum 1)
          (when sys-m
            (%delc-ensure-node! s "spine:system" 0 #f '() '() #f
                                +delc-role-spine+ (context-ledger-msg-content sys-m) 25000 #f)
            (set! view-ids (cons "spine:system" view-ids)))
          (when (string? ref-txt)
            (%delc-ensure-node! s "scope:reference" 1 #f '("spine:system") '() #f
                                +delc-role-scope-hdr+ ref-txt 18000 #f)
            (set! view-ids (cons "scope:reference" view-ids)))
          ;; 2. Hardened Fix #1 (`REQ-DELC-7`): Multi-Generation `v1 <- v2 <- v3` Transitive Chaining!
          ;;    Group historical entries by key in ascending turn order and link `v_{i+1} -> v_i`
          ;;    so `:gerbil-ascent` marks 100% of older generations `dead_override` (`0` ancestor leaks!).
          (let ((hist-by-key (make-hash-table)))
            (for-each
              (lambda (he)
                (let* ((k (context-fact-entry-key he))
                       (cur (or (hash-get hist-by-key k) '())))
                  (hash-put! hist-by-key k (cons he cur))))
              led.historical-facts)
            (let ((latest-hist-id (make-hash-table)))
              (hash-for-each
                (lambda (k entries)
                  (let ((ordered (%sort-entries-by-turn entries)))
                    (let lp ((xs ordered) (prev-id #f))
                      (when (pair? xs)
                        (let* ((he  (car xs))
                               (t   (context-fact-entry-turn-num he))
                               (v   (context-fact-entry-value he))
                               (nid (%fact-node-id k t)))
                          (%delc-ensure-node! s nid 3 #f '("spine:system") '() prev-id
                                              +delc-role-sibling-body+
                                              (format "[T%a] %a: %a" t k v)
                                              6000 #f)
                          (set! mut-ids (cons nid mut-ids))
                          (set! view-ids (cons nid view-ids))
                          (hash-put! latest-hist-id k nid)
                          (lp (cdr xs) nid))))))
                hist-by-key)
              (for-each
                (lambda (ae)
                  (let* ((k (context-fact-entry-key ae))
                         (t (context-fact-entry-turn-num ae))
                         (v (context-fact-entry-value ae))
                         (nid (%fact-node-id k t))
                         (prev-id (hash-get latest-hist-id k)))
                    (%delc-ensure-node! s nid 3 #f '("spine:system") '() prev-id
                                        +delc-role-sibling-body+
                                        (format "[T%a] %a: %a" t k v)
                                        40000 escape?)
                    (set! view-ids (cons nid view-ids))))
                led.active-facts)))
          ;; 3. Hardened Fix #4 (`REQ-DELC-7`): Run Phase-4 Symbolic Ghost-Scan BEFORE publishing
          ;;    current turn's noise tail -> ZERO self-hit masking!
          (let-values (((ghit? gslot gham gnd)
                        (%delc-symbolic-ghost-scan s (%compute-ghost-sig-128 last-tx) max-ham)))
            (let ((recalled-id #f))
              (when (and ghit? (delc-graph-node? gnd))
                (set! s.ghost-hits (fx+ s.ghost-hits 1))
                (when (not (eq? sa 'read-audit))
                  (when (fx= (emmu-deterministic-recall-direct!
                               s.arena gslot (delc-graph-node-h-spine-u8 gnd) (fx+ 500 gslot)) 1)
                    (set! s.ghost-recalls (fx+ s.ghost-recalls 1))
                    (set! recalled-id (delc-graph-node-id gnd))
                    ;; Re-condense immediately back to Phase-4 Symbolic Escape; log quarantine explicitly!
                    (unless (fx= (emmu-symbolic-escape-direct! s.arena gslot 1 (fx+ 9000 gslot)) 1)
                      (when (fx= (emmu-firewall-quarantined-direct s.arena) 1)
                        (set! s.quarantine-blocked-escapes (fx+ s.quarantine-blocked-escapes 1)))))))
              ;; 4. Now publish off-topic noise turn with LOW verification work (`0 us`) & tail stratum (`4`)
              (when (eq? sa 'noise)
                (let ((tid (format "tail:noise:t%a" led.user-turns-seen)))
                  (%delc-ensure-node! s tid 4 #t '("spine:system") '() #f
                                      +delc-role-tail+ last-tx 0 #f)
                  (when (delc-graph-node? (hash-get s.nodes tid))
                    (set! view-ids (cons tid view-ids)))))
              ;; 5. Live `:gerbil-ascent` Semi-Naive Datalog analysis (`REQ-DELC-1`, `REQ-DELC-3`, `REQ-DELC-7`)
              (let* ((spine-nd (hash-get s.nodes "spine:system"))
                     (sp-hash  (if (delc-graph-node? spine-nd) (delc-graph-node-h-spine-int spine-nd) 1))
                     (ana (c4-ascent-analyze-table
                            s.nodes view-ids mut-ids sp-hash '()
                            delc-graph-node-stratum
                            delc-graph-node-suffix?
                            delc-graph-node-parents
                            delc-graph-node-deps
                            delc-graph-node-supersedes))
                     (dead-ids (c4-ascent-analysis-dead-overrides ana))
                     (pic-ids  (c4-ascent-analysis-pic-eligible-nodes ana))
                     (inv-ids  (c4-ascent-analysis-invalidated-nodes ana))
                     (dred-now 0))
                ;; 6. Surgically DRed-invalidate ONLY Ascent `dead_override` slots!
                (when (pair? dead-ids)
                  (set! s.dred-epoch (fx+ s.dred-epoch 1))
                  (for-each
                    (lambda (did)
                      (let ((nd (hash-get s.nodes did)))
                        (when (delc-graph-node? nd)
                          (let* ((sl (delc-graph-node-arena-slot nd))
                                 (fl (u32vector-ref (emmu-direct-arena-flags s.arena) sl)))
                            (when (not (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0))
                              (when (fx= (emmu-dred-invalidate-direct! s.arena sl s.dred-epoch) 1)
                                (set! dred-now (fx+ dred-now 1))
                                (set! s.dred-invalidations (fx+ s.dred-invalidations 1)))
                              (jtms-propagate-invalidation! DelcJtmsSuperpositionEngine. s.jtms-store did))))))
                    dead-ids))
                ;; 7. Hardened Fix #5 (`REQ-DELC-7`) + Pillar 3 2-bit superposition lease:
                (let ((tc-cnt (length fr.hypothetical-shadow)))
                  (when (fx> tc-cnt 0)
                    (set! s.temp-lease-epoch (fx+ s.temp-lease-epoch 1))
                    (set! s.active-temp-causes fr.hypothetical-shadow)
                    (set! s.temp-causes-evaped (fx+ s.temp-causes-evaped tc-cnt))
                    (for-each (lambda (kv) (delc-jtms-assert-just! s.jtms-store (car kv) #t))
                              fr.hypothetical-shadow))
                  (unwind-protect
                    (let ((v-pmax 0.0) (n-pmax 0.0) (sym-tot 0)
                          (idwr-v (idwr-govern-wavefront!
                                    DelcJtmsSuperpositionEngine. sa sem-margin-bp
                                    (vector (eq? sem-gate-mode 'decision-head-fail-closed)
                                            (delc-jtms-has-conflict? s.jtms-store)
                                            s.total-steps 2))))
                      (hash-for-each
                        (lambda (_k nd)
                          (let* ((sl (delc-graph-node-arena-slot nd))
                                 (ph (u8vector-ref (emmu-direct-arena-thermo-phase s.arena) sl))
                                 (pr (f32vector-ref (emmu-direct-arena-shadow-price s.arena) sl)))
                            (when (fx= ph +emmu-direct-phase-symbolic+)
                              (set! sym-tot (fx+ sym-tot 1)))
                            (if (fx<= (delc-graph-node-stratum nd) 3)
                              (when (fl> pr v-pmax) (set! v-pmax pr))
                              (when (fl> pr n-pmax) (set! n-pmax pr)))))
                        s.nodes)
                      ;; 8. Project O(1)-Bounded Minimal Causal Frontier (ZERO 1D Radix history bloat!)
                      (let* ((cnl (and (eq? sa 'read-audit) fr.zero-gpu-audit-cnl))
                             (sys-part (if sys-m (list sys-m) '()))
                             (ref-part (if (and (string? ref-txt)
                                                (not (eq? sa 'noise))
                                                (not (string=? ref-txt last-tx)))
                                         (list (hash ("role" "user")
                                                     ("content" (string-append "Reference Context:\n" ref-txt)))
                                               (hash ("role" "assistant") ("content" "Noted.")))
                                         '()))
                             (ledger-block
                              (delc-format-ledger-frontier-block
                                sa
                                (map (lambda (e) (list (context-fact-entry-turn-num e)
                                                       (context-fact-entry-key e)
                                                       (context-fact-entry-value e)))
                                     led.active-facts)
                                (map (lambda (e) (list (context-fact-entry-turn-num e)
                                                       (context-fact-entry-superseded-by e)
                                                       (context-fact-entry-key e)
                                                       (context-fact-entry-value e)))
                                     led.historical-facts)
                                fr.hypothetical-shadow))
                             (p2-blks (map (lambda (e)
                                             (cons (context-fact-entry-key e)
                                                   (fxmax 8 (fxquotient (string-length (context-fact-entry-value e)) 2))))
                                           led.active-facts))
                             (p2-m    (delc-compute-pillar2-turn-metrics
                                        (if sys-m (string-length (context-ledger-msg-content sys-m)) 64)
                                        (if (string? ref-txt) (string-length ref-txt) 64)
                                        p2-blks
                                        (string-length last-tx)))
                             (user-part (list (hash ("role" "user")
                                                    ("content" (string-append last-tx ledger-block)))))
                             (frontier  (append sys-part ref-part user-part))
                             (raw-ch    (apply + (map (lambda (m) (string-length (context-ledger-msg-content m))) msgs)))
                             (fr-ch     (apply + (map (lambda (m) (string-length (context-ledger-msg-content m))) frontier))))
                        (when (string? cnl)
                          (set! s.silent-steps (fx+ s.silent-steps 1)))
                        (make-delc-turn-projection
                          frame frontier cnl
                          (length dead-ids) (length pic-ids) (length inv-ids)
                          (c4-ascent-analysis-edb-fact-count ana)
                          dred-now sym-tot ghit? gham recalled-id
                          v-pmax n-pmax raw-ch fr-ch tc-cnt
                          sem-gate-mode sem-margin-bp idwr-v p2-m s)))
                    ;; Guaranteed 0-leak evaporation of `TEMP_CAUSES` & ephemeral superposition lease!
                    (begin
                      (delc-jtms-clear-ephemeral-branches! s.jtms-store)
                      (set! s.active-temp-causes '())))))))))
        (when fg (floor-governor-release-wave-borrow! fg 'delc-slab fg-slab))))))

(def (%delc-compile-with-frame! (sess : delc-graph-session)
                                (msgs : :list)
                                (policy : :t)
                                (frame : certified-temporal-frame)
                                (ref-context-opt : :t)
                                (sem-gate-mode : :symbol)
                                (sem-margin-bp : :fixnum))
  (using (s sess :- delc-graph-session)
    (with-completion-fifo-gate s.mu
      (%delc-compile-with-frame-locked! sess msgs policy frame ref-context-opt sem-gate-mode sem-margin-bp))))

(def (delc-compile-with-frame! (sess : delc-graph-session)
                               (msgs : :list)
                               (policy : :t)
                               (frame : certified-temporal-frame)
                               (ref-context-opt : :t := #f)
                               (sem-gate-mode : :symbol := 'tier0-ledger)
                               (sem-margin-bp : :fixnum := 10000))
  (%delc-compile-with-frame! sess msgs policy frame ref-context-opt sem-gate-mode sem-margin-bp))

(.defmethod (delc-compile-and-project! (engine (prototype DelcGraphSessionEngine.))
                                       sess
                                       msgs
                                       policy)
  (let-values (((frame _aug-msgs _base-msgs) (context-ledger-prepare-frame msgs policy)))
    (%delc-compile-with-frame! sess msgs policy frame #f 'tier0-ledger 10000)))

(def (delc-session-execute-turn! rt (msgs : :list)
                                 (policy : :t := DelcSplitMerkleHybridPolicy.)
                                 (domain-tag : :fixnum := +delc-default-domain+)
                                 (frame-opt : :t := #f)
                                 (ref-context-opt : :t := #f)
                                 (sem-gate-mode : :symbol := 'tier0-ledger)
                                 (sem-margin-bp : :fixnum := 10000))
  (let ((sess (delc-session-for-runtime rt domain-tag)))
    (if (certified-temporal-frame? frame-opt)
      (%delc-compile-with-frame! sess msgs policy frame-opt ref-context-opt sem-gate-mode sem-margin-bp)
      (delc-compile-and-project! DelcGraphSessionEngine. sess msgs policy))))

;; Live HTTP entrypoint supporting BOTH zero-keyword `DecisionHead` semantic routing
;; (`"semantic_router": #t` or `"epistemic_deltas"` / `"hypothetical_deltas"`) and
;; legacy `epistemic_chat` requests, with composite `(rt, domain_tag)` tenant isolation.
(def (delc-session-execute-chat-request! rt head model-sess (msgs : :list) (obj :~ hash-table?))
  (let* ((dtag-raw (hash-get obj "domain_tag"))
         (dom-tag  (if (and (integer? dtag-raw) (fx> dtag-raw 0)) dtag-raw +delc-default-domain+))
         (ref-ctx  (let ((rc (hash-get obj "reference_context"))) (and (string? rc) rc)))
         (ep-delts (let ((ed (hash-get obj "epistemic_deltas"))) (if (list? ed) ed '())))
         (hy-delts (let ((hd (hash-get obj "hypothetical_deltas"))) (if (list? hd) hd '())))
         (use-sem? (or (eq? (hash-get obj "semantic_router") #t) (pair? ep-delts) (pair? hy-delts)))
         (sess     (delc-session-for-runtime rt dom-tag)))
    (if (and use-sem? head model-sess)
      ;; Serialize `open-ledger` frame build + graph compile inside ONE `s.mu` lock!
      (let* ((rev     (reverse msgs))
             (last-tx (if (pair? rev) (context-ledger-msg-content (car rev)) "")))
        (using (s sess :- delc-graph-session)
          (with-completion-fifo-gate s.mu
            (let-values (((frame route)
                          (semantic-build-certified-frame!
                            s.open-ledger head model-sess last-tx ep-delts hy-delts)))
              (%delc-compile-with-frame-locked!
                sess msgs DelcSplitMerkleHybridPolicy. frame ref-ctx
                (if (semantic-route-decision-failed-closed? route)
                  'decision-head-fail-closed
                  'decision-head-semantic-router)
                (semantic-route-decision-margin-bp route))))))
      (delc-session-execute-turn! rt msgs DelcSplitMerkleHybridPolicy. dom-tag #f ref-ctx))))

(def (delc-projection-telemetry-hash (p : delc-turn-projection))
  (using ((pr p :- delc-turn-projection)
          (s pr.session :- delc-graph-session))
    (let-values (((disj? n-nodes tot-st dred-tot ghits grecalls sev evfc qblk tc-len tc-ev sil-st j-pres j-inv j-conf j-drf)
                  (with-completion-fifo-gate s.mu
                    (values (fx= (emmu-planes-disjoint-direct s.arena) 1) (hash-length s.nodes)
                            s.total-steps s.dred-invalidations s.ghost-hits s.ghost-recalls
                            s.shadow-evictions s.eviction-fail-closed s.quarantine-blocked-escapes
                            (length s.active-temp-causes) s.temp-causes-evaped s.silent-steps
                            (delc-jtms-store-preserved-total s.jtms-store)
                            (delc-jtms-store-invalidated-total s.jtms-store)
                            (delc-jtms-store-conflict-total s.jtms-store)
                            (delc-jtms-store-drift-repairs s.jtms-store)))))
      (let ((p6 (delc-compute-pillar6-turn-metrics s.domain-tag tot-st (fxmax 1 n-nodes) #t #t))
            (rf (delc-session-residency-floor-telemetry)))
        (hash ("uses_1d_radix_prefix" #f)
              ("hmac_domain_isolated" #t)
              ("arena_planes_disjoint" disj?)
              ("domain_tag" s.domain-tag)
              ("graph_nodes_total" n-nodes)
              ("ascent_dead_overrides" pr.ascent-dead-overrides)
              ("ascent_pic_eligible" pr.ascent-pic-eligible)
              ("ascent_invalidated" pr.ascent-invalidated)
              ("ascent_edb_facts" pr.ascent-edb-facts)
              ("dred_invalidated_now" pr.dred-invalidated-now)
              ("dred_invalidated_total" dred-tot)
              ("symbolic_escaped_slots" pr.symbolic-escaped-total)
              ("ghost_scan_hit" pr.ghost-hit?)
              ("ghost_scan_hamming" pr.ghost-hamming)
              ("ghost_recalled_id" (or pr.ghost-recalled-id ""))
              ("ghost_hits_total" ghits)
              ("ghost_recalls_total" grecalls)
              ("verified_shadow_price_max" pr.verified-price-max)
              ("noise_shadow_price_max" pr.noise-price-max)
              ("shadow_evictions_total" sev)
              ("eviction_fail_closed_total" evfc)
              ("quarantine_blocked_escapes" qblk)
              ("active_temp_causes_post_turn" tc-len)
              ("temp_causes_ephemeral" pr.temp-causes-count)
              ("temp_causes_evaporated_total" tc-ev)
              ("semantic_gate_mode" (symbol->string pr.semantic-gate-mode))
              ("semantic_margin_bp" pr.semantic-margin-bp)
              ("raw_1d_chars" pr.raw-1d-chars)
              ("frontier_chars" pr.frontier-chars)
              ("raw_1d_chars_avoided" (fxmax 0 (fx- pr.raw-1d-chars pr.frontier-chars)))
              ("jtms_preserved_total" j-pres)
              ("jtms_invalidated_total" j-inv)
              ("superposition_conflict_total" j-conf)
              ("drift_repairs_total" j-drf)
              ("idwr_best_action" (delc-idwr-wave-verdict-best-action pr.idwr-verdict))
              ("idwr_profile_slot" (delc-idwr-wave-verdict-profile-slot pr.idwr-verdict))
              ("idwr_witness_u64" (delc-idwr-wave-verdict-witness-u64 pr.idwr-verdict))
              ("idwr_early_exit_mode" (delc-idwr-wave-verdict-early-exit-mode pr.idwr-verdict))
              ("idwr_prefetch_admitted" (delc-idwr-wave-verdict-prefetch-admitted? pr.idwr-verdict))
              ("idwr_risk_milli" (delc-idwr-wave-verdict-risk-milli pr.idwr-verdict))
              ("idwr_halt_admitted" (delc-idwr-wave-verdict-halt-admitted? pr.idwr-verdict))
              ("par_siblings_equidistant" (delc-pillar2-turn-metrics-par-siblings-equidistant? pr.pillar2-metrics))
              ("par_virtual_rope_start" (delc-pillar2-turn-metrics-par-virtual-rope-start pr.pillar2-metrics))
              ("ast_bridge_bps" (delc-pillar2-turn-metrics-ast-bridge-bps pr.pillar2-metrics))
              ("ast_bridge_admitted" (delc-pillar2-turn-metrics-ast-bridge-admitted? pr.pillar2-metrics))
              ("pillar6_wire_bytes" (cdr (assq 'pillar6_wire_bytes p6)))
              ("pillar6_kdf_kat_ok" (cdr (assq 'pillar6_kdf_kat_ok p6)))
              ("pillar6_sink_tail_ratio" (cdr (assq 'pillar6_sink_tail_ratio p6)))
              ("residency_floor_effective_mib" (cdr (assq 'effective-floor-mib rf)))
              ("residency_floor_conserved" (cdr (assq 'conserved? rf)))
              ("residency_floor_pressure" (symbol->string (cdr (assq 'pressure rf))))
              ("nsr_silent_steps" sil-st)
              ("total_steps" tot-st))))))
