;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Kontinuum Four-Plane Live Evolution + Marlin-Class Bi-Temporal Causal
;;; Thinking-Bypass Engine Substrate.
;;;
;;; Combines:
;;;   1. Declarative ASCENT Dusa (`relational-choice-program` / `relational-choice-solve`)
;;;      closed-set intersection for Live Evolution route admission and
;;;      Marlin 3-tier causal Thinking routing.
;;;   2. Graph-KV `ProducerDigest` contamination guards & bi-temporal
;;;      (`validTime x knowledgeTime`) causal-cone dirtiness checks.
;;;   3. Lock-free SRFI-230 atomic epoch publication & fail-closed hardware
;;;      fault latch, bridged to SRFI-226 one-shot Gerbil Actor turns.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 compiler-cap-metal-available
                 compiler-cap-metal-eval-reset-worker!
                 compiler-cap-metal-eval-is-healthy
                 compiler-cap-metal-eval-last-compile-us
                 compiler-cap-metal-eval-last-baseline-us
                 compiler-cap-metal-eval-last-candidate-us
                 compiler-cap-metal-eval-candidate-0ulp!)
        (only-in :clan/poo/object .o .ref)
        (only-in :gerbil-ascent/program/api
                 relational-choice-program
                 relational-choice-solve
                 relational-program-query)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/objects
                 agentic-ai-lab-temporal-instant
                 agentic-ai-lab-temporal-axes)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/bitemporal-cone
                 agentic-ai-lab-bitemporal-mutation
                 agentic-ai-lab-bitemporal-cone-assess)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/evidence/calibration
                 agentic-ai-lab-evidence-calibration-spec
                 agentic-ai-lab-evidence-broken-edges
                 agentic-ai-lab-evidence-calibrate
                 agentic-ai-lab-evidence-rank-candidates
                 agentic-ai-lab-solve-causal-tiers)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation
                 agentic-ai-lab-ai-agentic-context-memory-candidate
                 agentic-ai-lab-ai-agentic-context-admit-memory-promotion
                 agentic-ai-lab-ai-agentic-context-recall-memories)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-endorsement-receipt
                 agentic-ai-lab-ai-agentic-context-kv-prefix-admit)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/task-actor
                 make-open-focus-actor)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/marlin-handoff
                 make-graph-marlin-dispatch
                 graph-marlin-dispatch->c-abi-vector
                 make-marlin-execution-receipt
                 reconcile-marlin-execution-receipt)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 make-fx-counter
                 fx-counter-ref
                 fx-counter-cas!
                 make-oneshot-cell
                 oneshot-cell-state
                 oneshot-cell-claim!)
        "types.ss")

(export (struct-out producer-digest)
        (struct-out candidate-envelope)
        (struct-out kv-root-descriptor)
        (struct-out bitemporal-cut)
        (struct-out temporal-event)
        (struct-out causal-evidence-node)
        (struct-out epoch-handle)
        (struct-out epoch-reply)
        (struct-out marlin-tier-decision)
        (struct-out qualification-receipt)
        (struct-out metal-qualification-result)
        (struct-out context-graph-evidence)
        (struct-out evidence-weights)
        (struct-out candidate-metrics)
        (struct-out calibration-report)
        (struct-out quarantine-promotion-result)
        (struct-out marlin-dispatch-reconciliation)
        producer-digest-equal?
        kv-prefix-reusable?
        causal-cone-dirty?
        may-promote-causal-evidence?
        dusa-solve-evolution-routes
        dusa-solve-marlin-tiers
        evaluate-marlin-query-tier
        make-epoch-store
        epoch-store-current
        epoch-store-healthy?
        epoch-store-trip-fault!
        epoch-store-recreate-worker!
        admit-candidate-envelope!
        actor-epoch-adopt!
        qualify-metal-rmsnorm-candidate!
        qualify-metal-q4-gemm-candidate!
        reset-metal-eval-worker!
        broken-evidence-edges
        calibrate-self-evolution-candidate
        rank-admissible-candidates
        bitemporal-cut->lab-axes
        audit-calibration-with-lab-lineage
        admit-quarantined-evidence-promotion
        admit-governed-kv-prefix
        reconcile-marlin-epoch-dispatch)

;;; ── 1. Encoding Helpers & Pure Predicates ────────────────────────────────

(def +route-decline+            0)
(def +route-reuse-kv+      1)
(def +route-recompute-kv+  2)
(def +route-quiescent-reuse-kv+ 3)
(def +route-isolated-eval+      4)

(def +tier-decline+      0)
(def +tier-bypass+       1)
(def +tier-linear-delta+ 2)
(def +tier-full-cold+    3)

(def (%bool->bit (b : :boolean))
  => :fixnum
  (if b 1 0))

(def (%domain->code (dom : :symbol))
  => :fixnum
  (cond
    ((eq? dom 'managed-logic) 0)
    ((eq? dom 'native-prod)   1)
    ((eq? dom 'native-eval)   2)
    (else 2)))

(def (%code->route (code : :fixnum))
  => :symbol
  (cond
    ((fx= code +route-reuse-kv+)      'live-reuse-kv)
    ((fx= code +route-recompute-kv+)  'live-recompute-kv)
    ((fx= code +route-quiescent-reuse-kv+) 'quiescent-reuse-kv)
    ((fx= code +route-isolated-eval+)      'isolated-eval)
    (else                                  'decline)))

(def (%code->tier (code : :fixnum))
  => :symbol
  (cond
    ((fx= code +tier-bypass+)       'tier-bypass)
    ((fx= code +tier-linear-delta+) 'tier-linear-delta)
    ((fx= code +tier-full-cold+)    'tier-full-cold)
    (else                           'tier-decline)))

(def (producer-digest-equal? (a : producer-digest) (b : producer-digest))
  => :boolean
  (using ((pa a :- producer-digest)
          (pb b :- producer-digest))
    (and (fx= pa.weights-id pb.weights-id)
         (fx= pa.prefix-layer pb.prefix-layer)
         (fx= pa.numeric-mode pb.numeric-mode)
         (fx= pa.kv-layout pb.kv-layout))))

;;; Graph-KV ProducerDigest contamination guard (mirrors `kv_reuse_safe_iff`).
(def (kv-prefix-reusable? (root : kv-root-descriptor) (target : producer-digest))
  => :boolean
  (using (r root :- kv-root-descriptor)
    (and r.readable?
         (fx> r.token-count 0)
         (producer-digest-equal? r.producer target))))

;;; Project a Kontinuum `(valid-time, knowledge-time)` cut into an upstream
;;; `tao3k/agentic-ai-lab` `AgenticAILabTemporalAxes` object so clock-domain
;;; ordering uses `agentic-ai-lab-temporal-compare` directly.
(def (bitemporal-cut->lab-axes (id : :string) (cut : bitemporal-cut))
  (using (c cut :- bitemporal-cut)
    (agentic-ai-lab-temporal-axes
      id
      (agentic-ai-lab-temporal-instant
        (string-append id ":valid") "kontinuum.valid-time" c.valid-time
        "kontinuum.temporal-causality" 'observed)
      (agentic-ai-lab-temporal-instant
        (string-append id ":knowledge") "kontinuum.knowledge-time" c.knowledge-time
        "kontinuum.temporal-causality" 'observed)
      #f)))

;;; Delegate bi-temporal causal-cone dirtiness directly to upstream
;;; `tao3k/agentic-ai-lab` `agentic-ai-lab-bitemporal-cone-assess`.
(def (causal-cone-dirty? (dep-keys : :list)
                         (sealed : bitemporal-cut)
                         (query : bitemporal-cut)
                         (events : :list))
  => :boolean
  (let* ((s-ax (bitemporal-cut->lab-axes "sealed" sealed))
         (q-ax (bitemporal-cut->lab-axes "query" query))
         (deps (map number->string dep-keys))
         (muts
          (let loop ((xs events) (idx 0) (acc '()))
            (if (null? xs)
              (reverse acc)
              (using (e (car xs) :- temporal-event)
                (let* ((mid (string-append "ev-" (number->string idx)))
                       (ax  (bitemporal-cut->lab-axes
                              mid (make-bitemporal-cut e.valid-time e.knowledge-time))))
                  (loop (cdr xs) (fx+ idx 1)
                        (cons (agentic-ai-lab-bitemporal-mutation
                                mid (number->string e.subject-key) ax)
                              acc)))))))
         (receipt (agentic-ai-lab-bitemporal-cone-assess
                    "kontinuum-cone" deps s-ax q-ax muts)))
    (and (.ref receipt 'cone-dirty?) #t)))

;;; Track-C 0-ULP evidence promotion gate (`promotion_requires_0ulp_and_clean`).
(def (may-promote-causal-evidence? (is-0ulp? : :boolean)
                                   (taint-clean? : :boolean)
                                   (policy-authorized? : :boolean))
  => :boolean
  (and is-0ulp? taint-clean? policy-authorized?))

;;; ── 2. Declarative ASCENT Dusa Solvers ───────────────────────────────────

(def (%extract-slot0-codes (models : :list) (rel-name : :symbol))
  => :list
  (let loop ((ms models) (acc '()))
    (if (null? ms)
      (reverse acc)
      (let* ((rows (relational-program-query (car ms) rel-name))
             (code (if (pair? rows) (cadr (car rows)) 0)))
        (loop (cdr ms)
              (if (memv code acc) acc (cons code acc)))))))

;;; Declarative ASCENT Dusa closed-set intersection for Live Evolution routes.
;;; Mirrors `Kontinuum.LiveEvolutionChoice.admissibleActions` and all 4 Lean guards.
(def (dusa-solve-evolution-routes (env : candidate-envelope)
                                  (root : kv-root-descriptor)
                                  (peer-budget-ok? : :boolean)
                                  (quiescent? : :boolean)
                                  (worker-healthy? : :boolean))
  => :list
  (using (e env :- candidate-envelope)
    (let* ((dom-code (%domain->code e.trust-domain))
           (cert-bit (%bool->bit e.certified?))
           (hlth-bit (%bool->bit worker-healthy?))
           (kv-bit   (%bool->bit (kv-prefix-reusable? root e.producer)))
           (bgt-bit  (%bool->bit peer-budget-ok?))
           (q-bit    (%bool->bit quiescent?))
           (row      (list dom-code cert-bit hlth-bit kv-bit bgt-bit q-bit))
           (prog
            (relational-choice-program
              (relation ctx (dom cert hlth kv bgt quiesc) (list row))
              (choice route (slot action))
              (rule (closed (route 0) (0 1 2 3 4)))
              ;; Guard 3b: Faulted worker collapses uniquely to decline (0)
              (rule (closed (route 0) (0)) (ctx ?_ ?_ 0 ?_ ?_ ?_))
              ;; Guard 3a: Trust-domain isolation (native-eval never enters prod)
              (rule (closed (route 0) (0 4)) (ctx 2 ?_ ?_ ?_ ?_ ?_))
              (rule (closed (route 0) (0)) (ctx 1 0 ?_ ?_ ?_ ?_))
              (rule (closed (route 0) (0 1 2 3)) (ctx 0 ?_ ?_ ?_ ?_ ?_))
              (rule (closed (route 0) (0 1 2 3)) (ctx 1 1 ?_ ?_ ?_ ?_))
              ;; Guard 2: Contaminated Graph-KV forbids reuse routes (1, 3)
              (rule (closed (route 0) (0 2 4)) (ctx ?_ ?_ ?_ 0 ?_ ?_))
              ;; Guard 1: Insufficient peer-B budget forbids live rollout (1, 2)
              (rule (closed (route 0) (0 3 4)) (ctx ?_ ?_ ?_ ?_ 0 ?_))
              ;; Non-quiescent state forbids quiescent-reuse-kv (3)
              (rule (closed (route 0) (0 1 2 4)) (ctx ?_ ?_ ?_ ?_ ?_ 0))
              (limits 64 64 64)))
           (models (relational-choice-solve prog state-budget: 32))
           (codes  (%extract-slot0-codes models 'route)))
      (map %code->route codes))))

;;; Delegate 3-Tier Causal Thinking ASCENT Dusa solver directly to upstream
;;; `tao3k/agentic-ai-lab` `agentic-ai-lab-solve-causal-tiers`.
(def (dusa-solve-marlin-tiers (ev : causal-evidence-node)
                              (req-query : :fixnum)
                              (req-producer : producer-digest)
                              (cone-dirty? : :boolean)
                              (kv-prefix-clean? : :boolean)
                              (policy-authorized? : :boolean))
  => :list
  (using (n ev :- causal-evidence-node)
    (let ((receipt
           (agentic-ai-lab-solve-causal-tiers
             "kontinuum-marlin-tiers"
             policy-authorized?
             n.taint-clean?
             cone-dirty?
             n.from-0ulp?
             (fx= n.query-digest req-query)
             (producer-digest-equal? n.producer req-producer)
             kv-prefix-clean?)))
      (.ref receipt 'admissible-tiers))))

;;; Rank admissible Marlin tiers strictly by Token & Compute leverage:
;;;   tier-bypass (0 tok) > tier-linear-delta (delta tok) > tier-full-cold > tier-decline.
(def (evaluate-marlin-query-tier (ev : causal-evidence-node)
                                 (req-query : :fixnum)
                                 (req-producer : producer-digest)
                                 (query-cut : bitemporal-cut)
                                 (events : :list)
                                 (kv-prefix-clean? : :boolean)
                                 (policy-authorized? : :boolean)
                                 (delta-tokens : :fixnum)
                                 (full-tokens : :fixnum))
  => marlin-tier-decision
  (using (n ev :- causal-evidence-node)
    (let* ((dirty? (causal-cone-dirty? n.dep-keys n.sealed-cut query-cut events))
           (tiers  (dusa-solve-marlin-tiers
                     ev req-query req-producer dirty? kv-prefix-clean? policy-authorized?))
           (best   (cond
                     ((memq 'tier-bypass tiers)       'tier-bypass)
                     ((memq 'tier-linear-delta tiers) 'tier-linear-delta)
                     ((memq 'tier-full-cold tiers)    'tier-full-cold)
                     (else                            'tier-decline)))
           (toks   (cond
                     ((eq? best 'tier-bypass)       0)
                     ((eq? best 'tier-linear-delta) delta-tokens)
                     ((eq? best 'tier-full-cold)    full-tokens)
                     (else                          0)))
           (saved  (cond
                     ((eq? best 'tier-bypass)       full-tokens)
                     ((eq? best 'tier-linear-delta) (fxmax 0 (fx- full-tokens delta-tokens)))
                     (else                          0)))
           (payload (if (eq? best 'tier-bypass) n.payload #f)))
      (make-marlin-tier-decision best tiers dirty? toks saved payload))))

;;; ── 3. Lock-Free SRFI-230 Epoch Store & SRFI-226 Actor Safe-Point Turn ───

(defstruct %epoch-store
  (epoch-counter                    ; atomic fixnum epoch id
   health-flag                      ; atomic fixnum: 1 = healthy, 0 = broken latch
   (peer-b-reserve   : :fixnum)
   (free-cells       : :fixnum)
   current-handle-box               ; atomic-box holding frozen epoch-handle (release before advance)
   eval-active-sha-box              ; atomic-box holding #f or sha256 string in isolated eval worker
   (publish-gate     : :object))
  final: #t
  id: tao3k/kontinuum#epoch-store)

(def (make-epoch-store (initial-producer : producer-digest)
                       (total-cells : :fixnum)
                       (peer-b-reserve : :fixnum))
  (let* ((eff-total   (fxmax 0 total-cells))
         (eff-reserve (fxmax 0 peer-b-reserve))
         (init-handle (make-epoch-handle
                        1 "epoch-0-genesis" 1 initial-producer 'managed-logic #t
                        (if (fx> eff-total 0) 1 0)))
         (free        (fxmax 0 (fx- eff-total 1))))
    (make-%epoch-store
      (make-fx-counter 1)
      (make-fx-counter 1)
      eff-reserve
      free
      (make-atomic-box init-handle)
      (make-atomic-box #f)
      (make-completion-fifo-gate 'kontinuum-epoch-store))))

(def (epoch-store-current (store : %epoch-store))
  => epoch-handle
  (using (s store :- %epoch-store)
    ;; Acquire load on atomic-box guarantees tear-free visibility of frozen epoch-handle
    (:- (atomic-box-ref s.current-handle-box (memory-order acquire)) epoch-handle)))

(def (epoch-store-healthy? (store : %epoch-store))
  => :boolean
  (using (s store :- %epoch-store)
    (fx= (fx-counter-ref s.health-flag) 1)))

(def (epoch-store-trip-fault! (store : %epoch-store))
  (using (s store :- %epoch-store)
    (fx-counter-cas! s.health-flag 1 0)
    (atomic-box-set! s.eval-active-sha-box #f (memory-order release))
    #f))

(def (epoch-store-recreate-worker! (store : %epoch-store))
  (using (s store :- %epoch-store)
    (with-completion-fifo-gate s.publish-gate
      (atomic-box-set! s.eval-active-sha-box #f (memory-order release))
      (fx-counter-cas! s.health-flag 0 1)
      #t)))

(def (%select-best-evolution-route (routes : :list))
  => :symbol
  (cond
    ((memq 'quiescent-reuse-kv routes) 'quiescent-reuse-kv)
    ((memq 'live-reuse-kv routes)      'live-reuse-kv)
    ((memq 'live-recompute-kv routes)  'live-recompute-kv)
    ((memq 'isolated-eval routes)      'isolated-eval)
    (else                              'decline)))

;;; Engine-side admission gate for external CandidateEnvelopes.
;;; Enforces Peer-B budget, Trust Domain, ProducerDigest KV legality, ASCENT Dusa
;;; closed-set intersection, escape-safe completion-fifo-gate serialization, and
;;; release-before-advance atomic EpochHandle publication.
(def (admit-candidate-envelope! (store : %epoch-store)
                                (env : candidate-envelope)
                                (root : kv-root-descriptor)
                                (expected-epoch : :fixnum)
                                (peer-b-protected? : :boolean)
                                (quiescent? : :boolean))
  => qualification-receipt
  (using ((s store :- %epoch-store)
          (e env   :- candidate-envelope))
    (with-completion-fifo-gate s.publish-gate
      (let* ((healthy?   (fx= (fx-counter-ref s.health-flag) 1))
             (cur-ep     (fx-counter-ref s.epoch-counter))
             (cur-h      (:- (atomic-box-ref s.current-handle-box (memory-order acquire)) epoch-handle))
             (extra-ws   e.extra-workspace-cells)
             (budget-ok? (and (fx>= extra-ws 0)
                              (if peer-b-protected?
                                (fx>= (fx- s.free-cells extra-ws) s.peer-b-reserve)
                                (fx>= (fx- s.free-cells extra-ws) 0))))
             (kv-ok?     (kv-prefix-reusable? root e.producer))
             (routes     (dusa-solve-evolution-routes e root budget-ok? quiescent? healthy?))
             (chosen     (%select-best-evolution-route routes)))
        (cond
          ;; Contested/stale expected-epoch fails closed with zero state mutation
          ((not (fx= cur-ep expected-epoch))
           (make-qualification-receipt
             e.artifact-sha256 'decline routes cur-ep kv-ok? budget-ok? healthy? 'declined))
          ((eq? chosen 'decline)
           (make-qualification-receipt
             e.artifact-sha256 'decline routes cur-ep kv-ok? budget-ok? healthy? 'declined))
          ;; Unverified native candidate routed strictly to isolated eval worker
          ((eq? chosen 'isolated-eval)
           (atomic-box-set! s.eval-active-sha-box e.artifact-sha256 (memory-order release))
           (make-qualification-receipt
             e.artifact-sha256 chosen routes cur-ep kv-ok? budget-ok? healthy? 'sandboxed))
          ;; Production rollout: publish frozen handle with release fence BEFORE advancing epoch-counter
          (else
           (let* ((next-ep (fx+ cur-ep 1))
                  (next-ws (fx+ (epoch-handle-workspace-cells cur-h) extra-ws))
                  (next-h  (make-epoch-handle
                             next-ep e.artifact-sha256 e.parser-rev
                             e.producer e.trust-domain e.certified? next-ws)))
             (atomic-box-set! s.current-handle-box next-h (memory-order release))
             (let ((prev (fx-counter-cas! s.epoch-counter cur-ep next-ep)))
               (if (fx= prev cur-ep)
                 (begin
                   (set! s.free-cells (fx- s.free-cells extra-ws))
                   (make-qualification-receipt
                     e.artifact-sha256 chosen routes next-ep kv-ok? budget-ok? healthy? 'published))
                 (begin
                   (atomic-box-set! s.current-handle-box cur-h (memory-order release))
                   (make-qualification-receipt
                     e.artifact-sha256 'decline routes prev kv-ok? budget-ok? healthy? 'declined)))))))))))

;;; Gerbil Actor safe-point adoption turn (mirrors `actorEpochTurn` in
;;; `EvolutionActorHandoffSafety.lean`):
;;;   1. Rejects immediately if fail-closed `worker-broken` latch tripped;
;;;   2. Rejects foreign actor/branch replies without touching one-shot cell;
;;;   3. Rejects cross-epoch/parser skew unless `cut-migratable?` is certified;
;;;   4. Rejects promoted multi-shot continuations (`oneshot-cell-state != 'live`);
;;;   5. Atomically consumes SRFI-226 one-shot cell (`live -> consumed`) and
;;;      returns `(cons 'adopted payload)`, absorbing all future replays.
(def (actor-epoch-adopt! (store : %epoch-store)
                         (expected-actor : :fixnum)
                         (expected-branch : :fixnum)
                         oneshot-cell
                         (reply : epoch-reply)
                         (cut-migratable? : :boolean))
  (using ((s store :- %epoch-store)
          (r reply :- epoch-reply))
    (let* ((healthy? (fx= (fx-counter-ref s.health-flag) 1))
           (cur      (epoch-store-current store))
           (same-ep? (and (fx= r.epoch-id (epoch-handle-epoch-id cur))
                          (fx= r.parser-rev (epoch-handle-parser-rev cur)))))
      (cond
        ((not healthy?)
         '(rejected . worker-broken))
        ((not (and (fx= r.actor-id expected-actor)
                   (fx= r.branch-id expected-branch)))
         '(rejected . foreign-binding))
        ((not (or same-ep? cut-migratable?))
         '(rejected . cross-epoch-skew))
        ((not (eq? (oneshot-cell-state oneshot-cell) 'live))
         '(rejected . oneshot-unavailable))
        ((oneshot-cell-claim! oneshot-cell)
         (cons 'adopted r.payload))
        (else
         '(rejected . oneshot-race))))))

;;; ── 4. Live Apple Metal GPU Candidate PSO Hot-Compile & 0-ULP Diff Gate ──

(def (reset-metal-eval-worker!)
  => :boolean
  (compiler-cap-metal-eval-reset-worker!)
  (fx= (compiler-cap-metal-eval-is-healthy) 1))

(def (%pack-metal-qualification (rc : :fixnum))
  => metal-qualification-result
  (let* ((healthy (fx= (compiler-cap-metal-eval-is-healthy) 1))
         (comp-us (compiler-cap-metal-eval-last-compile-us))
         (base-us (compiler-cap-metal-eval-last-baseline-us))
         (cand-us (compiler-cap-metal-eval-last-candidate-us))
         (status  (cond
                    ((fx= rc 1)  'qualified-0ulp)
                    ((fx= rc 0)  'diff-mismatch)
                    ((fx= rc -1) 'compile-failed)
                    ((fx= rc -2) 'worker-broken)
                    ((fx= rc -3) 'weight-mutated-fault)
                    (else        'gpu-fault))))
    (make-metal-qualification-result
      status (fx= rc 1) (not (fx= rc -3)) healthy comp-us base-us cand-us)))

(def (qualify-metal-rmsnorm-candidate! (msl-source : :string)
                                       (fn-name : :string)
                                       (dim : :fixnum)
                                       (batch-size : :fixnum))
  => metal-qualification-result
  (cond
    ((not (fx= (compiler-cap-metal-eval-is-healthy) 1))
     (%pack-metal-qualification -2))
    ((not (fx= (compiler-cap-metal-available) 1))
     (make-metal-qualification-result 'metal-unavailable #f #t #f 0 0 0))
    (else
     (%pack-metal-qualification
       (compiler-cap-metal-eval-candidate-0ulp! "rmsnorm_f32" msl-source fn-name dim batch-size)))))

(def (qualify-metal-q4-gemm-candidate! (msl-source : :string)
                                       (fn-name : :string)
                                       (dim : :fixnum)
                                       (batch-size : :fixnum))
  => metal-qualification-result
  (cond
    ((not (fx= (compiler-cap-metal-eval-is-healthy) 1))
     (%pack-metal-qualification -2))
    ((not (fx= (compiler-cap-metal-available) 1))
     (make-metal-qualification-result 'metal-unavailable #f #t #f 0 0 0))
    (else
     (%pack-metal-qualification
       (compiler-cap-metal-eval-candidate-0ulp! "gemm_q4_0" msl-source fn-name dim batch-size)))))

;;; ── 5. Context-Graph Anti-Hallucination Calibration & Weighted Ranking ───
;;; Directly delegates to upstream `tao3k/agentic-ai-lab`
;;; (`agentic-ai-lab-evidence-calibration-spec`, `agentic-ai-lab-evidence-broken-edges`,
;;; `agentic-ai-lab-evidence-calibrate`, `agentic-ai-lab-evidence-rank-candidates`).

(def (%producer-digest->string (p : producer-digest))
  => :string
  (using (pd p :- producer-digest)
    (string-append
      (number->string pd.weights-id) ":"
      (number->string pd.prefix-layer) ":"
      (number->string pd.numeric-mode) ":"
      (number->string pd.kv-layout))))

(def (%evidence->lab-calibration-spec (cid : :string) (ev : context-graph-evidence))
  (using (g ev :- context-graph-evidence)
    (agentic-ai-lab-evidence-calibration-spec
      (string-append "spec:" cid)
      cid
      (if (fx> (string-length g.expected-sha) 0) g.expected-sha "sha256:empty-expected")
      (if (fx> (string-length g.receipt-sha) 0) g.receipt-sha "sha256:empty-receipt")
      (%producer-digest->string g.expected-producer)
      (%producer-digest->string g.receipt-producer)
      g.cmd-receipt-ok?
      g.hw-receipt-ok?
      g.user-spec-ok?
      g.bitemporal-clean?
      g.taint-clean?)))

;;; Exact broken-edge extractor delegated to upstream `agentic-ai-lab`.
(def (broken-evidence-edges (ev : context-graph-evidence))
  => :list
  (agentic-ai-lab-evidence-broken-edges
    (%evidence->lab-calibration-spec "kontinuum-candidate" ev)))

(def (%raw-weighted-score (w : evidence-weights) (m : candidate-metrics))
  => :integer
  (using ((wt w :- evidence-weights)
          (mt m :- candidate-metrics))
    (+ (* wt.w-token-saving mt.token-saving)
       (* wt.w-latency-gain mt.latency-gain)
       (* wt.w-kv-reuse mt.kv-reuse-bonus)
       (* wt.w-peer-headroom mt.peer-headroom))))

;;; Declarative ASCENT Dusa calibration delegated directly to upstream
;;; `agentic-ai-lab-evidence-calibrate` (`provenance?: #t` + `PooFlowEvidenceLineage`).
(def (calibrate-self-evolution-candidate (llm-claimed-pass? : :boolean)
                                         (ev : context-graph-evidence)
                                         (weights : evidence-weights)
                                         (metrics : candidate-metrics))
  => calibration-report
  (let* ((spec ( %evidence->lab-calibration-spec "kontinuum-candidate" ev))
         (raw  (max 0 (%raw-weighted-score weights metrics)))
         (rec  (agentic-ai-lab-evidence-calibrate
                 "kontinuum-calibration" spec llm-claimed-pass? raw)))
    (make-calibration-report
      (.ref rec 'verdict)
      (.ref rec 'admissible-verdicts)
      (.ref rec 'hallucination-caught?)
      (.ref rec 'effective-score)
      (.ref rec 'broken-edges)
      (.ref rec 'dusa-provenance))))

;;; Divergence-preserving weighted ranking delegated directly to upstream
;;; `agentic-ai-lab-evidence-rank-candidates`.
(def (rank-admissible-candidates (weights : evidence-weights) (candidates : :list))
  => :list
  (let* ((entries
          (map (lambda (entry)
                 (let* ((cid     (car entry))
                        (cid-str (if (symbol? cid) (symbol->string cid) cid))
                        (claim   (cadr entry))
                        (ev      (caddr entry))
                        (met     (cadddr entry)))
                   (list (%evidence->lab-calibration-spec cid-str ev)
                         claim
                         (max 0 (%raw-weighted-score weights met)))))
               candidates))
         (ranked (agentic-ai-lab-evidence-rank-candidates entries)))
    (map (lambda (rec)
           (cons (string->symbol (.ref rec 'candidate-identity))
                 (.ref rec 'effective-score)))
         ranked)))

;;; Return the SHA-256 content-addressed upstream `PooFlowEvidenceUseAudit`
;;; directly from `agentic-ai-lab-evidence-calibrate`.
(def (audit-calibration-with-lab-lineage (candidate-id : :string)
                                         (ev : context-graph-evidence)
                                         (report : calibration-report))
  (using (r report :- calibration-report)
    (let* ((spec (%evidence->lab-calibration-spec candidate-id ev))
           (rec  (agentic-ai-lab-evidence-calibrate
                   candidate-id spec r.hallucination-caught? (max 0 r.effective-score))))
      (.ref rec 'lineage-audit))))

;;; ── 6. Upstream `ai-agentic-context` Quarantine-Before-Recall & KV-Prefix
;;;       + `graph-engine/marlin-handoff` Fencing-Epoch Reconciliation ─────

;;; Enforce upstream Slice 51 Quarantine-Before-Recall directly:
;;; Any untrusted candidate starts `'quarantined` even if `llm-claimed-pass? = #t`;
;;; promotion to `'recallable` requires zero open defeaters and an independent
;;; `EndorsementReceipt` (`proposer != endorser`) bound to `live-cut`.
(def (admit-quarantined-evidence-promotion (candidate-id : :string)
                                           (payload-digest : :string)
                                           (live-cut : :string)
                                           (llm-claimed-pass? : :boolean)
                                           (proposer : :string)
                                           endorser
                                           (open-defeaters : :list))
  => quarantine-promotion-result
  (let* ((cand (agentic-ai-lab-ai-agentic-context-memory-candidate
                 candidate-id 'untrusted-ingest payload-digest
                 self-claimed-success?: llm-claimed-pass?
                 open-defeaters: open-defeaters
                 proposer: proposer))
         (self-endorse? (and (string? endorser) (string=? proposer endorser)))
         (receipt (and (string? endorser)
                       (not self-endorse?)
                       (agentic-ai-lab-ai-agentic-context-endorsement-receipt
                         payload-digest live-cut proposer endorser 'observed-fact)))
         (dec (if self-endorse?
                #f
                (agentic-ai-lab-ai-agentic-context-admit-memory-promotion
                  cand live-cut receipt)))
         (final-cand (if dec (.ref dec 'candidate) cand))
         (recall (agentic-ai-lab-ai-agentic-context-recall-memories (list final-cand))))
    (if self-endorse?
      (make-quarantine-promotion-result
        #f 'self-endorsement-forbidden 'quarantined (.ref recall 'recalled-count))
      (make-quarantine-promotion-result
        (and (.ref dec 'promoted?) #t)
        (.ref dec 'reason)
        (.ref dec 'memory-tier)
        (.ref recall 'recalled-count)))))

;;; Jointly verify Context trust-lattice KV prefix admission (`domain`, `principal`,
;;; `restriction-digest`, and Kontinuum `ProducerDigest`) via upstream
;;; `agentic-ai-lab-ai-agentic-context-kv-prefix-admit`.
(def (admit-governed-kv-prefix (cached-domain : :string)
                               (cached-principal : :string)
                               (cached-restriction : :string)
                               (cached-producer : producer-digest)
                               (req-domain : :string)
                               (req-principal : :string)
                               (req-restriction : :string)
                               (req-producer : producer-digest))
  => :boolean
  (let ((dec (agentic-ai-lab-ai-agentic-context-kv-prefix-admit
               cached-domain cached-principal cached-restriction
               (%producer-digest->string cached-producer)
               req-domain req-principal req-restriction
               (%producer-digest->string req-producer))))
    (and (.ref dec 'reuse-admitted?) #t)))

;;; Bridge a live Kontinuum `EpochHandle` into upstream `graph-engine/marlin-handoff`:
;;; emits a validated `MarlinDispatchEnvelope.` + 7-slot POO-free C-ABI vector and
;;; reconciles an inbound `MarlinExecutionReceipt.` against `handle.epoch-id`
;;; (catching split-brain stale receipts as `'stale-fencing-epoch`).
(def (reconcile-marlin-epoch-dispatch (task-id : :string)
                                      (handle : epoch-handle)
                                      (receipt-epoch : :fixnum)
                                      (receipt-status : :symbol))
  => marlin-dispatch-reconciliation
  (using (h handle :- epoch-handle)
    (let* ((actor (make-open-focus-actor
                    task-id
                    '("kontinuum.compiler-evolution")
                    '(read-evidence execute-frontier)
                    scope-mode: 'project
                    shared-context-cut: h.epoch-id
                    kv-prefix-digest: (string-append "prod:" (%producer-digest->string h.producer))))
           ;; Bind actor's fencing-epoch to the live EpochHandle epoch-id
           (fenced-actor
            (let ((ep h.epoch-id))
              (.o (:: @ actor) (fencing-epoch := ep))))
           (dispatch (make-graph-marlin-dispatch
                       fenced-actor
                       operation: 'execute-frontier
                       substrate-target: 'none))
           (admitted? (and (.ref dispatch 'admitted?) #t))
           (env (.ref dispatch 'envelope))
           (abi-vec (if env (graph-marlin-dispatch->c-abi-vector env) '#()))
           (rid (if env (.ref env 'request-id) "none"))
           (receipt (make-marlin-execution-receipt
                      rid task-id receipt-epoch status: receipt-status))
           (rec (reconcile-marlin-execution-receipt fenced-actor receipt)))
      (make-marlin-dispatch-reconciliation
        admitted?
        (vector-length abi-vec)
        (and (.ref rec 'accepted?) #t)
        (.ref rec 'reason)
        (.ref fenced-actor 'fencing-epoch)))))
