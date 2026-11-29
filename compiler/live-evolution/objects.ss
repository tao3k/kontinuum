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

(import (only-in :clan/poo/object .ref)
        (only-in :gerbil-ascent/program/api
                 relational-choice-program
                 relational-choice-solve
                 relational-program-query)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/objects
                 agentic-ai-lab-temporal-instant
                 agentic-ai-lab-temporal-axes)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/funs
                 agentic-ai-lab-temporal-compare)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/evidence/funs
                 agentic-ai-lab-evidence-retrieval
                 agentic-ai-lab-evidence-use
                 agentic-ai-lab-evidence-assessment
                 agentic-ai-lab-evidence-lineage
                 agentic-ai-lab-evidence-use-audit)
        :kontinuum-substrate/ffi
        (only-in "../../runtime/concurrency/atomic.ss"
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
        audit-calibration-with-lab-lineage)

;;; ── 1. Encoding Helpers & Pure Predicates ────────────────────────────────

(def +route-decline+            0)
(def +route-live-reuse-kv+      1)
(def +route-live-recompute-kv+  2)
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
    ((fx= code +route-live-reuse-kv+)      'live-reuse-kv)
    ((fx= code +route-live-recompute-kv+)  'live-recompute-kv)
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

;;; Bi-temporal event invalidation check on BOTH `valid-time` and `knowledge-time`
;;; axes, delegated directly to `tao3k/agentic-ai-lab` `agentic-ai-lab-temporal-compare`.
(def (%event-invalidates-since? (sealed : bitemporal-cut)
                                (query : bitemporal-cut)
                                (ev : temporal-event))
  => :boolean
  (using (e ev :- temporal-event)
    (let* ((s-ax (bitemporal-cut->lab-axes "sealed" sealed))
           (q-ax (bitemporal-cut->lab-axes "query" query))
           (e-ax (bitemporal-cut->lab-axes
                   "event" (make-bitemporal-cut e.valid-time e.knowledge-time)))
           (s-vt (.ref s-ax 'event-instant))
           (s-kt (.ref s-ax 'ingress-instant))
           (q-vt (.ref q-ax 'event-instant))
           (q-kt (.ref q-ax 'ingress-instant))
           (e-vt (.ref e-ax 'event-instant))
           (e-kt (.ref e-ax 'ingress-instant)))
      (and (and (memq (agentic-ai-lab-temporal-compare e-vt q-vt) '(before equal)) #t)
           (and (memq (agentic-ai-lab-temporal-compare e-kt q-kt) '(before equal)) #t)
           (or (eq? (agentic-ai-lab-temporal-compare s-vt e-vt) 'before)
               (eq? (agentic-ai-lab-temporal-compare s-kt e-kt) 'before))))))

(def (causal-cone-dirty? (dep-keys : :list)
                         (sealed : bitemporal-cut)
                         (query : bitemporal-cut)
                         (events : :list))
  => :boolean
  (let loop ((rest events))
    (cond
      ((null? rest) #f)
      (else
       (let ((ev (car rest)))
         (using (e ev :- temporal-event)
           (if (and (%event-invalidates-since? sealed query e)
                    (and (memv e.subject-key dep-keys) #t))
             #t
             (loop (cdr rest)))))))))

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

;;; Declarative ASCENT Dusa closed-set intersection for Marlin 3-Tier Thinking.
;;; Mirrors `Kontinuum.MarlinCausalBypass.marlinThinkingChoices`.
(def (dusa-solve-marlin-tiers (ev : causal-evidence-node)
                              (req-query : :fixnum)
                              (req-producer : producer-digest)
                              (cone-dirty? : :boolean)
                              (kv-prefix-clean? : :boolean)
                              (policy-authorized? : :boolean))
  => :list
  (using (n ev :- causal-evidence-node)
    (let* ((auth-bit  (%bool->bit policy-authorized?))
           (taint-bit (%bool->bit n.taint-clean?))
           (dirty-bit (%bool->bit cone-dirty?))
           (ulp-bit   (%bool->bit n.from-0ulp?))
           (q-bit     (%bool->bit (fx= n.query-digest req-query)))
           (p-bit     (%bool->bit (producer-digest-equal? n.producer req-producer)))
           (kv-bit    (%bool->bit kv-prefix-clean?))
           (row       (list auth-bit taint-bit dirty-bit ulp-bit q-bit p-bit kv-bit))
           (prog
            (relational-choice-program
              (relation mctx (auth taint dirty ulp qmatch pmatch kvok) (list row))
              (choice tier (slot code))
              (rule (closed (tier 0) (0 1 2 3)))
              ;; Guard B: Unauthorized or tainted fails closed uniquely to decline (0)
              (rule (closed (tier 0) (0)) (mctx 0 ?_ ?_ ?_ ?_ ?_ ?_))
              (rule (closed (tier 0) (0)) (mctx ?_ 0 ?_ ?_ ?_ ?_ ?_))
              ;; Guard A: Bi-temporal cone dirty forbids Tier-0 bypass (1)
              (rule (closed (tier 0) (0 2 3)) (mctx ?_ ?_ 1 ?_ ?_ ?_ ?_))
              ;; Guard C: Missing Track-C 0-ULP provenance forbids Tier-0 bypass (1)
              (rule (closed (tier 0) (0 2 3)) (mctx ?_ ?_ ?_ 0 ?_ ?_ ?_))
              ;; Query or ProducerDigest mismatch forbids Tier-0 bypass (1)
              (rule (closed (tier 0) (0 2 3)) (mctx ?_ ?_ ?_ ?_ 0 ?_ ?_))
              (rule (closed (tier 0) (0 2 3)) (mctx ?_ ?_ ?_ ?_ ?_ 0 ?_))
              ;; Dirty Graph-KV prefix forbids Tier-1 linear delta (2)
              (rule (closed (tier 0) (0 1 3)) (mctx ?_ ?_ ?_ ?_ ?_ ?_ 0))
              (limits 64 64 64)))
           (models (relational-choice-solve prog state-budget: 32))
           (codes  (%extract-slot0-codes models 'tier)))
      (map %code->tier codes))))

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
  ((epoch-counter    : :t)         ; SRFI-230 atomic fixnum epoch id
   (health-flag      : :t)         ; SRFI-230 atomic fixnum: 1 = healthy, 0 = broken latch
   (peer-b-reserve   : :fixnum)
   (free-cells       : :fixnum)
   (current-handle   : epoch-handle)
   (eval-active-sha  : :t)         ; #f or sha256 string in isolated eval worker
   (publish-mutex    : :t))
  final: #t
  id: tao3k/kontinuum#epoch-store)

(def (make-epoch-store (initial-producer : producer-digest)
                       (total-cells : :fixnum)
                       (peer-b-reserve : :fixnum))
  (let* ((init-handle (make-epoch-handle
                        1 "epoch-0-genesis" 1 initial-producer 'managed-logic #t 1))
         (free (fxmax 0 (fx- total-cells 1))))
    (make-%epoch-store
      (make-fx-counter 1)
      (make-fx-counter 1)
      peer-b-reserve
      free
      init-handle
      #f
      (make-mutex 'kontinuum-epoch-store))))

(def (epoch-store-current (store : %epoch-store))
  => epoch-handle
  (using (s store :- %epoch-store)
    ;; Acquire barrier on epoch-counter ensures visibility of frozen EpochHandle
    (let ((_ep (fx-counter-ref s.epoch-counter)))
      s.current-handle)))

(def (epoch-store-healthy? (store : %epoch-store))
  => :boolean
  (using (s store :- %epoch-store)
    (fx= (fx-counter-ref s.health-flag) 1)))

(def (epoch-store-trip-fault! (store : %epoch-store))
  (using (s store :- %epoch-store)
    (fx-counter-cas! s.health-flag 1 0)
    (set! s.eval-active-sha #f)
    #f))

(def (epoch-store-recreate-worker! (store : %epoch-store))
  (using (s store :- %epoch-store)
    (mutex-lock! s.publish-mutex)
    (set! s.eval-active-sha #f)
    (fx-counter-cas! s.health-flag 0 1)
    (mutex-unlock! s.publish-mutex)
    #t))

(def (%select-best-evolution-route (routes : :list))
  => :symbol
  (cond
    ((memq 'quiescent-reuse-kv routes) 'quiescent-reuse-kv)
    ((memq 'live-reuse-kv routes)      'live-reuse-kv)
    ((memq 'live-recompute-kv routes)  'live-recompute-kv)
    ((memq 'isolated-eval routes)      'isolated-eval)
    (else                              'decline)))

;;; Engine-side admission gate for external `marlin-agent-core` CandidateEnvelopes.
;;; Enforces Peer-B budget, Trust Domain, ProducerDigest KV legality, ASCENT Dusa
;;; closed-set intersection, and SRFI-230 atomic CAS epoch publication.
(def (admit-candidate-envelope! (store : %epoch-store)
                                (env : candidate-envelope)
                                (root : kv-root-descriptor)
                                (expected-epoch : :fixnum)
                                (peer-b-protected? : :boolean)
                                (quiescent? : :boolean))
  => qualification-receipt
  (using ((s store :- %epoch-store)
          (e env   :- candidate-envelope))
    (mutex-lock! s.publish-mutex)
    (let* ((healthy?   (fx= (fx-counter-ref s.health-flag) 1))
           (cur-ep     (fx-counter-ref s.epoch-counter))
           (extra-ws   e.extra-workspace-cells)
           (budget-ok? (and (fx>= extra-ws 0)
                            (if peer-b-protected?
                              (fx>= (fx- s.free-cells extra-ws) s.peer-b-reserve)
                              (fx>= (fx- s.free-cells extra-ws) 0))))
           (kv-ok?     (kv-prefix-reusable? root e.producer))
           (routes     (dusa-solve-evolution-routes e root budget-ok? quiescent? healthy?))
           (chosen     (%select-best-evolution-route routes)))
      (cond
        ;; Contested/stale expected-epoch CAS fails with zero state mutation
        ((not (fx= cur-ep expected-epoch))
         (mutex-unlock! s.publish-mutex)
         (make-qualification-receipt
           e.artifact-sha256 'decline routes cur-ep kv-ok? budget-ok? healthy? 'declined))
        ((eq? chosen 'decline)
         (mutex-unlock! s.publish-mutex)
         (make-qualification-receipt
           e.artifact-sha256 'decline routes cur-ep kv-ok? budget-ok? healthy? 'declined))
        ;; Unverified native candidate routed strictly to isolated eval worker
        ((eq? chosen 'isolated-eval)
         (set! s.eval-active-sha e.artifact-sha256)
         (mutex-unlock! s.publish-mutex)
         (make-qualification-receipt
           e.artifact-sha256 chosen routes cur-ep kv-ok? budget-ok? healthy? 'sandboxed))
        ;; Production rollout (managedLogic or certified nativeProd): publish via SRFI-230 CAS
        (else
         (let* ((next-ep (fx+ cur-ep 1))
                (next-ws (fx+ (epoch-handle-workspace-cells s.current-handle) extra-ws))
                (next-h  (make-epoch-handle
                           next-ep e.artifact-sha256 e.parser-rev
                           e.producer e.trust-domain e.certified? next-ws))
                (prev    (fx-counter-cas! s.epoch-counter cur-ep next-ep)))
           (if (fx= prev cur-ep)
             (begin
               (set! s.free-cells (fx- s.free-cells extra-ws))
               (set! s.current-handle next-h)
               (mutex-unlock! s.publish-mutex)
               (make-qualification-receipt
                 e.artifact-sha256 chosen routes next-ep kv-ok? budget-ok? healthy? 'published))
             (begin
               (mutex-unlock! s.publish-mutex)
               (make-qualification-receipt
                 e.artifact-sha256 'decline routes prev kv-ok? budget-ok? healthy? 'declined)))))))))

;;; Gerbil Actor safe-point adoption turn (mirrors `actorEpochTurn` in
;;; `LiveEvolutionActorHandoff.lean`):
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
  (c-kont-metal-eval-reset-worker)
  (fx= (c-kont-metal-eval-is-healthy) 1))

(def (%pack-metal-qualification (rc : :fixnum))
  => metal-qualification-result
  (let* ((healthy (fx= (c-kont-metal-eval-is-healthy) 1))
         (comp-us (c-kont-metal-eval-last-compile-us))
         (base-us (c-kont-metal-eval-last-baseline-us))
         (cand-us (c-kont-metal-eval-last-candidate-us))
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
  (if (not (fx= (c-kont-metal-available) 1))
    (make-metal-qualification-result 'metal-unavailable #f #t #f 0 0 0)
    (%pack-metal-qualification
      (c-kont-metal-eval-rmsnorm-candidate-0ulp msl-source fn-name dim batch-size))))

(def (qualify-metal-q4-gemm-candidate! (msl-source : :string)
                                       (fn-name : :string)
                                       (dim : :fixnum)
                                       (batch-size : :fixnum))
  => metal-qualification-result
  (if (not (fx= (c-kont-metal-available) 1))
    (make-metal-qualification-result 'metal-unavailable #f #t #f 0 0 0)
    (%pack-metal-qualification
      (c-kont-metal-eval-q4-gemm-candidate-0ulp msl-source fn-name dim batch-size))))

;;; ── 5. Context-Graph Anti-Hallucination Calibration & Weighted Ranking ───
;;; Mirrors `Kontinuum.SelfEvolutionEval` (Lean 4) & `SelfEvolutionEval` (SysML v2).
;;; Uses real ASCENT Dusa `relational-choice-program` with `provenance?: #t`.

(def +verdict-decline+           0)
(def +verdict-calibrated-reject+ 1)
(def +verdict-promote+           2)

(def (%code->verdict (code : :fixnum))
  => :symbol
  (cond
    ((fx= code +verdict-promote+)           'promote)
    ((fx= code +verdict-calibrated-reject+) 'calibrated-reject)
    (else                                   'decline)))

;;; Exact broken-edge extractor (`broken_edges_empty_iff_verified`).
(def (broken-evidence-edges (ev : context-graph-evidence))
  => :list
  (using (g ev :- context-graph-evidence)
    (let ((acc '()))
      (unless g.taint-clean?
        (set! acc (cons 'tainted acc)))
      (unless g.bitemporal-clean?
        (set! acc (cons 'bitemporal-dirty acc)))
      (unless g.user-spec-ok?
        (set! acc (cons 'spec-violated acc)))
      (unless g.hw-receipt-ok?
        (set! acc (cons 'hw-unverified acc)))
      (unless g.cmd-receipt-ok?
        (set! acc (cons 'cmd-unverified acc)))
      (unless (producer-digest-equal? g.receipt-producer g.expected-producer)
        (set! acc (cons 'producer-mismatch acc)))
      (unless (string=? g.receipt-sha g.expected-sha)
        (set! acc (cons 'sha-mismatch acc)))
      acc)))

(def (%raw-weighted-score (w : evidence-weights) (m : candidate-metrics))
  => :integer
  (using ((wt w :- evidence-weights)
          (mt m :- candidate-metrics))
    (+ (* wt.w-token-saving mt.token-saving)
       (* wt.w-latency-gain mt.latency-gain)
       (* wt.w-kv-reuse mt.kv-reuse-bonus)
       (* wt.w-peer-headroom mt.peer-headroom))))

;;; Declarative ASCENT Dusa calibration with live `provenance?: #t` extraction.
;;; LLM self-claim is intentionally excluded from the Dusa admission rules
;;; (`promotion_independent_of_llm_claim`, `hallucination_never_promoted`).
(def (calibrate-self-evolution-candidate (llm-claimed-pass? : :boolean)
                                         (ev : context-graph-evidence)
                                         (weights : evidence-weights)
                                         (metrics : candidate-metrics))
  => calibration-report
  (using (g ev :- context-graph-evidence)
    (let* ((edges    (broken-evidence-edges ev))
           (gt-ok?   (null? edges))
           (row      (list (%bool->bit g.taint-clean?) (%bool->bit gt-ok?)))
           (prog
            (relational-choice-program
              (relation cgctx (taint-ok gt-ok) (list row))
              (choice verdict (slot code))
              ;; 0=decline, 1=calibrated-reject, 2=promote
              (rule (closed (verdict 0) (0 1 2)))
              ;; Tainted evidence collapses uniquely to decline (0)
              (rule (closed (verdict 0) (0)) (cgctx 0 ?_))
              ;; Verified ground truth admits (decline, promote)
              (rule (closed (verdict 0) (0 2)) (cgctx 1 1))
              ;; Falsified ground truth forbids promote -> (decline, calibrated-reject)
              (rule (closed (verdict 0) (0 1)) (cgctx 1 0))
              (limits 64 64 64)))
           (models   (relational-choice-solve prog state-budget: 32))
           (codes    (%extract-slot0-codes models 'verdict))
           (verdicts (map %code->verdict codes))
           (chosen   (cond
                       ((memq 'promote verdicts)           'promote)
                       ((memq 'calibrated-reject verdicts) 'calibrated-reject)
                       (else                               'decline)))
           (prov     (if (pair? models)
                       (relational-program-query (car models) 'verdict provenance?: #t)
                       '()))
           (halluc?  (and llm-claimed-pass? (not gt-ok?)))
           (eff-sc   (if (eq? chosen 'promote)
                       (%raw-weighted-score weights metrics)
                       0)))
      (make-calibration-report chosen verdicts halluc? eff-sc edges prov))))

;;; Divergence-preserving weighted ranking over multiple candidate proposals:
;;; Each entry in `candidates` is `(list id llm-claimed? evidence metrics)`.
;;; Inadmissible/hallucinated candidates are excluded regardless of raw metric
;;; magnitude; all verified candidates remain admissible and are sorted by
;;; descending Context-Graph weighted score.
(def (rank-admissible-candidates (weights : evidence-weights) (candidates : :list))
  => :list
  (let* ((scored
          (let loop ((xs candidates) (acc '()))
            (if (null? xs)
              acc
              (let* ((entry (car xs))
                     (cid   (car entry))
                     (claim (cadr entry))
                     (ev    (caddr entry))
                     (met   (cadddr entry))
                     (rep   (calibrate-self-evolution-candidate claim ev weights met)))
                (if (eq? (calibration-report-verdict rep) 'promote)
                  (loop (cdr xs)
                        (cons (cons cid (calibration-report-effective-score rep)) acc))
                  (loop (cdr xs) acc)))))))
    ;; Insertion sort descending by effective weighted score
    (let sort-loop ((xs scored) (sorted '()))
      (if (null? xs)
        sorted
        (let ((item (car xs)))
          (sort-loop
            (cdr xs)
            (let insert ((ys sorted))
              (cond
                ((null? ys) (list item))
                ((>= (cdr item) (cdr (car ys))) (cons item ys))
                (else (cons (car ys) (insert (cdr ys))))))))))))

;;; Project a Kontinuum Context-Graph calibration verdict into an upstream
;;; SHA-256 content-addressed `tao3k/agentic-ai-lab` `PooFlowEvidenceLineage`
;;; and execute `agentic-ai-lab-evidence-use-audit`.
(def (audit-calibration-with-lab-lineage (candidate-id : :string)
                                         (ev : context-graph-evidence)
                                         (report : calibration-report))
  (using ((g ev :- context-graph-evidence)
          (r report :- calibration-report))
    (let* ((ev-id    (string-append "ev:" candidate-id))
           (claim-id (string-append "claim:" candidate-id))
           (ret      (agentic-ai-lab-evidence-retrieval
                       (string-append "ret:" candidate-id)
                       (string-append "query:" candidate-id)
                       ev-id
                       g.receipt-sha))
           (use      (agentic-ai-lab-evidence-use
                       (string-append "use:" candidate-id)
                       ev-id
                       claim-id
                       g.receipt-sha
                       g.expected-sha))
           (verdict  (if (eq? r.verdict 'promote) 'supports 'refutes))
           (basis    (if (null? r.broken-edges)
                       "ground-truth-verified"
                       (string-append "broken-edges:" (number->string (length r.broken-edges)))))
           (assess   (agentic-ai-lab-evidence-assessment
                       (string-append "assess:" candidate-id)
                       use
                       "kontinuum.live-evolution"
                       "ascent-dusa-context-graph"
                       verdict
                       basis))
           (lineage  (agentic-ai-lab-evidence-lineage
                       (string-append "lineage:" candidate-id)
                       (list ret)
                       (list use)
                       (list assess)
                       '())))
      (agentic-ai-lab-evidence-use-audit
        (string-append "audit:" candidate-id)
        lineage))))
