;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DELC-GraphKV Pillar 3 & Pillar 5 Pure-Scheme Engine
;;; (`runtime/emmu-kv/delc-jtms-superposition.ss`, REQ-DELC-3, REQ-DELC-5, REQ-DELC-9):
;;;
;;;   1. 2-Bit Conditional Superposition (`00=unknown, 01=just, 10=noneOf, 11=conflict`):
;;;      - Bounded join-semilattice `(fxior a b)` over `O(k)` co-resident branch slots
;;;        (eliminating `O(2^k)` speculative KV duplication).
;;;      - Monotonic `noneOf` refutation: asserting `just` over `noneOf` produces
;;;        `conflict (11)` and forces fail-closed abductive escalation.
;;;   2. PosBool JTMS Witness Polynomial (`(A1 ∧ A2) ∨ (B1 ∧ B2)`):
;;;      - Evaluates disjunctive conjunctive witness clauses on premise invalidation.
;;;      - Preserves derived conclusions at `0-recompute` whenever an independent
;;;        support clause stays alive (fixes diamond-graph over-invalidation RT-6!).
;;;   3. Epsilon-Drift Bounded Demand Repair (`drift_bp > epsilon_bp`):
;;;      - Triggers targeted frontier repair strictly on nodes exceeding `epsilon_bp`.
;;;   4. Inline IDWR `(Q_halt, Q_route, Q_risk)` Wavefront Governor:
;;;      - Calls hardened `idwr-route-wave!`, `idwr-eval-early-exit!`, and
;;;        `idwr-plan-prefetch!` to emit a certified 64-bit packed audit witness.
;;;
;;; 100% pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`, idiomatic POO + CLOS-MOP.

(import :std/format
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-router-ops
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra)

(export
  +delc-sup-unknown+
  +delc-sup-just+
  +delc-sup-none-of+
  +delc-sup-conflict+
  +delc-default-drift-epsilon-bp+
  (struct-out delc-jtms-store)
  (struct-out delc-idwr-wave-verdict)
  (struct-out delc-pillar2-turn-metrics)
  delc-sup-join
  delc-jtms-store-create
  delc-jtms-branch-state
  delc-jtms-assert-just!
  delc-jtms-refute-none-of!
  delc-jtms-conflict-count
  delc-jtms-has-conflict?
  delc-jtms-clear-ephemeral-branches!
  delc-jtms-register-witness!
  delc-jtms-premise-alive?
  delc-jtms-node-supported?
  delc-jtms-invalidate-premise!
  delc-jtms-record-drift!
  delc-jtms-demand-repair!
  delc-idwr-govern-turn!
  delc-compute-pillar2-turn-metrics
  delc-format-ledger-frontier-block
  jtms-propagate-invalidation!
  idwr-govern-wavefront!
  DelcJtmsSuperpositionEngine.)

(def +delc-sup-unknown+  0) ;; 00
(def +delc-sup-just+     1) ;; 01
(def +delc-sup-none-of+  2) ;; 10
(def +delc-sup-conflict+ 3) ;; 11
(def +delc-default-drift-epsilon-bp+ 500)

(def (delc-sup-join (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxior (fxand a 3) (fxand b 3)))

(defstruct delc-jtms-store
  (branch-states       ;; hash: branch-key -> PERMANENT fixnum in {0,1,2,3}
   ephemeral-states    ;; RT-19: hash: branch-key -> EPHEMERAL turn-lease fixnum in {0,1,2,3}
   ephemeral-keys      ;; list of branch-keys bound to current turn lease
   witness-clauses     ;; hash: node-id -> list of (list of premise-id)
   dead-premises       ;; hash: premise-id -> #t
   node-drift-bp       ;; hash: node-id -> fixnum [0..10000]
   (preserved-total    : :fixnum)
   (invalidated-total  : :fixnum)
   (conflict-total     : :fixnum)
   (drift-repairs      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-jtms-store)

(defstruct delc-idwr-wave-verdict
  ((best-action        : :fixnum)
   (profile-slot       : :fixnum)
   (witness-u64        : :integer)
   (early-exit-mode    : :fixnum)
   (prefetch-admitted? : :boolean)
   (risk-milli         : :fixnum)
   (halt-admitted?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-idwr-wave-verdict)

(defstruct delc-pillar2-turn-metrics
  ((par-siblings-equidistant? : :boolean)
   (par-virtual-rope-start    : :fixnum)
   (ast-bridge-bps            : :fixnum)
   (ast-bridge-admitted?      : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#delc-pillar2-turn-metrics)

(def (delc-jtms-store-create)
  (make-delc-jtms-store
    (make-hash-table) (make-hash-table) '()
    (make-hash-table) (make-hash-table) (make-hash-table)
    0 0 0 0))

;; RT-19: Effective state is exact join of permanent layer and ephemeral turn overlay!
(def (delc-jtms-branch-state (st : delc-jtms-store) key) => :fixnum
  (let ((perm (or (hash-get (delc-jtms-store-branch-states st) key) +delc-sup-unknown+))
        (eph  (or (hash-get (delc-jtms-store-ephemeral-states st) key) +delc-sup-unknown+)))
    (delc-sup-join perm eph)))

(def (%delc-jtms-join-branch! (st : delc-jtms-store) key (bits : :fixnum) (ephemeral? : :boolean)) => :fixnum
  (using (s st :- delc-jtms-store)
    (let* ((old-eff (delc-jtms-branch-state st key))
           (tbl     (if ephemeral? s.ephemeral-states s.branch-states))
           (old-lay (or (hash-get tbl key) +delc-sup-unknown+))
           (nxt-lay (delc-sup-join old-lay bits)))
      (hash-put! tbl key nxt-lay)
      (when (and ephemeral? (not (member key s.ephemeral-keys)))
        (set! s.ephemeral-keys (cons key s.ephemeral-keys)))
      (let ((nxt-eff (delc-jtms-branch-state st key)))
        (when (and (fx= nxt-eff +delc-sup-conflict+) (not (fx= old-eff +delc-sup-conflict+)))
          (set! s.conflict-total (fx+ s.conflict-total 1)))
        nxt-eff))))

(def (delc-jtms-assert-just! (st : delc-jtms-store) key (ephemeral? : :boolean := #f)) => :fixnum
  (%delc-jtms-join-branch! st key +delc-sup-just+ ephemeral?))

(def (delc-jtms-refute-none-of! (st : delc-jtms-store) key (ephemeral? : :boolean := #f)) => :fixnum
  (let ((st-bits (%delc-jtms-join-branch! st key +delc-sup-none-of+ ephemeral?)))
    (unless ephemeral?
      (delc-jtms-invalidate-premise! st key))
    st-bits))

(def (delc-jtms-conflict-count (st : delc-jtms-store)) => :fixnum
  (using (s st :- delc-jtms-store)
    (let ((seen (make-hash-table))
          (cnt  0))
      (hash-for-each
        (lambda (k _v)
          (hash-put! seen k #t)
          (when (fx= (delc-jtms-branch-state st k) +delc-sup-conflict+)
            (set! cnt (fx+ cnt 1))))
        s.branch-states)
      (hash-for-each
        (lambda (k _v)
          (unless (hash-get seen k)
            (when (fx= (delc-jtms-branch-state st k) +delc-sup-conflict+)
              (set! cnt (fx+ cnt 1)))))
        s.ephemeral-states)
      cnt)))

(def (delc-jtms-has-conflict? (st : delc-jtms-store)) => :boolean
  (fx> (delc-jtms-conflict-count st) 0))

;; RT-19: Clears ONLY the ephemeral overlay; permanent `noneOf`/`just` bits are 100% immutable!
(def (delc-jtms-clear-ephemeral-branches! (st : delc-jtms-store))
  (using (s st :- delc-jtms-store)
    (for-each (lambda (k) (hash-remove! s.ephemeral-states k)) s.ephemeral-keys)
    (hash-clear! s.ephemeral-states)
    (set! s.ephemeral-keys '())
    (void)))

;; RT-19b: Reject cyclic self-witnesses & NEVER resurrect a dead/refuted node unless
;; the registered support clause is genuinely alive AND node-id itself is not refuted!
(def (delc-jtms-register-witness! (st : delc-jtms-store) node-id (clause-premises : :list))
  (using (s st :- delc-jtms-store)
    (when (and (pair? clause-premises)
               (not (member node-id clause-premises)))
      (let ((cur (or (hash-get s.witness-clauses node-id) '())))
        (unless (member clause-premises cur)
          (hash-put! s.witness-clauses node-id (cons clause-premises cur)))
        (let ((bs (delc-jtms-branch-state st node-id)))
          (when (and (not (fx= bs +delc-sup-none-of+))
                     (not (fx= bs +delc-sup-conflict+))
                     (%clause-alive? st clause-premises))
            (hash-remove! s.dead-premises node-id)))))
    (void)))

(def (delc-jtms-premise-alive? (st : delc-jtms-store) premise-id) => :boolean
  (using (s st :- delc-jtms-store)
    (and (not (hash-get s.dead-premises premise-id))
         (let ((bs (delc-jtms-branch-state st premise-id)))
           (and (not (fx= bs +delc-sup-none-of+))
                (not (fx= bs +delc-sup-conflict+)))))))

(def (%clause-alive? (st : delc-jtms-store) (clause : :list)) => :boolean
  (let lp ((xs clause))
    (cond ((null? xs) #t)
          ((not (delc-jtms-premise-alive? st (car xs))) #f)
          (else (lp (cdr xs))))))

;; PosBool Witness Polynomial evaluation: `(c1_1 ∧ c1_2 ...) ∨ (c2_1 ∧ c2_2 ...)`.
;; RT-19b: A node directly refuted (`noneOf` or `conflict`) is NEVER supported, even with alive clauses!
(def (delc-jtms-node-supported? (st : delc-jtms-store) node-id) => :boolean
  (using (s st :- delc-jtms-store)
    (let ((bs (delc-jtms-branch-state st node-id)))
      (if (or (fx= bs +delc-sup-none-of+) (fx= bs +delc-sup-conflict+))
        #f
        (let ((clauses (hash-get s.witness-clauses node-id)))
          (if (not (pair? clauses))
            (delc-jtms-premise-alive? st node-id)
            (let lp ((cs clauses))
              (cond ((null? cs) #f)
                    ((%clause-alive? st (car cs)) #t)
                    (else (lp (cdr cs)))))))))))

;; Propagate premise invalidation across PosBool witness polynomials.
;; Returns `(values preserved-ids invalidated-ids)`:
;;   - `preserved-ids`: nodes touching `premise-id` that SURVIVED via an intact backup clause (`0-recompute`!).
;;   - `invalidated-ids`: nodes whose EVERY disjunctive support clause became falsified.
(def (delc-jtms-invalidate-premise! (st : delc-jtms-store) premise-id)
  (using (s st :- delc-jtms-store)
    (hash-put! s.dead-premises premise-id #t)
    (let ((preserved '())
          (invalidated '()))
      (let fix-lp ((queue (list premise-id)))
        (if (null? queue)
          (values (reverse preserved) (reverse invalidated))
          (let ((cur (car queue))
                (rest (cdr queue))
                (next-dead '()))
            (hash-for-each
              (lambda (nid clauses)
                (when (and (not (hash-get s.dead-premises nid))
                           (ormap (lambda (c) (and (member cur c) #t)) clauses))
                  (if (delc-jtms-node-supported? st nid)
                    (unless (member nid preserved)
                      (set! preserved (cons nid preserved))
                      (set! s.preserved-total (fx+ s.preserved-total 1)))
                    (begin
                      (hash-put! s.dead-premises nid #t)
                      (set! s.invalidated-total (fx+ s.invalidated-total 1))
                      (set! invalidated (cons nid invalidated))
                      (set! next-dead (cons nid next-dead))))))
              s.witness-clauses)
            (fix-lp (append rest next-dead))))))))

(def (delc-jtms-record-drift! (st : delc-jtms-store) node-id (drift-bp : :fixnum))
  (using (s st :- delc-jtms-store)
    (hash-put! s.node-drift-bp node-id (fxmax 0 (fxmin 10000 drift-bp)))
    (void)))

;; Epsilon-drift bounded demand repair: repairs ONLY live nodes exceeding `epsilon-bp`.
(def (delc-jtms-demand-repair! (st : delc-jtms-store)
                               (epsilon-bp : :fixnum := +delc-default-drift-epsilon-bp+))
  (using (s st :- delc-jtms-store)
    (let ((repaired '()))
      (hash-for-each
        (lambda (nid d)
          (when (and (fx> d epsilon-bp)
                     (delc-jtms-node-supported? st nid))
            (hash-put! s.node-drift-bp nid 0)
            (set! s.drift-repairs (fx+ s.drift-repairs 1))
            (set! repaired (cons nid repaired))))
        s.node-drift-bp)
      repaired)))

;; Pillar 5: Inline IDWR `(Q_halt, Q_route, Q_risk)` Wavefront Governor over hardened
;; `idwr-route-wave!`, `idwr-eval-early-exit!`, and `idwr-plan-prefetch!`.
;; Options: 0 = abductive escape (`base-35b`), 1 = symbolic/0-GPU halt (`spec-3b`),
;;          2 = fast decision/openjev (`openjev-4b`), 3 = full generation (`base-35b`).
(def (delc-idwr-govern-turn! (speech-act : :symbol)
                             (sem-margin-bp : :fixnum)
                             (failed-closed? : :boolean)
                             (has-conflict? : :boolean)
                             (turn-offset : :fixnum)
                             (cur-profile : :fixnum := 2))
  (let* ((p21   (make-f32vector 21 0.0))
         (m3    (make-u32vector 3 0))
         (fc    (f32vector 0.0 0.05 0.10 0.30))
         (bc    (f32vector 0.0 0.05 0.15 0.50))
         (ap    (u8vector 3 1 2 3))
         (out3  (make-u64vector 3 0))
         (ee6   (make-u32vector 6 0))
         (pf4   (make-u32vector 4 0))
         (clamped-m (fxmax 0 (fxmin 10000 sem-margin-bp)))
         (conf-fl   (fl/ (exact->inexact clamped-m) 10000.0))
         (esc-risk? (or has-conflict? failed-closed? (fx< clamped-m 1500)))
         (risk-milli (cond
                       (has-conflict? 950)
                       (failed-closed? 850)
                       ((eq? speech-act 'gaslight-conflict) 700)
                       (else (fxmax 0 (fx- 1000 (fxquotient clamped-m 10))))))
         (chosen-idx (cond
                       (esc-risk? 0)
                       ((eq? speech-act 'read-audit) 1)
                       ((or (eq? speech-act 'noise) (eq? speech-act 'valid-supersede)) 2)
                       (else 3))))
    (cond
      ((fx= chosen-idx 0)
       (f32vector-set! p21 0 0.88) (f32vector-set! p21 1 0.04)
       (f32vector-set! p21 2 0.04) (f32vector-set! p21 3 0.04))
      ((fx= chosen-idx 1)
       (f32vector-set! p21 0 0.02) (f32vector-set! p21 1 0.92)
       (f32vector-set! p21 2 0.04) (f32vector-set! p21 3 0.02))
      ((fx= chosen-idx 2)
       (f32vector-set! p21 0 0.03) (f32vector-set! p21 1 0.07)
       (f32vector-set! p21 2 0.85) (f32vector-set! p21 3 0.05))
      (else
       (f32vector-set! p21 0 0.04) (f32vector-set! p21 1 0.06)
       (f32vector-set! p21 2 0.10) (f32vector-set! p21 3 0.80)))
    (f32vector-set! p21 20 (if esc-risk? (flmin conf-fl 0.40) (flmax 0.78 conf-fl)))
    (u32vector-set! m3 0 chosen-idx)
    (u32vector-set! m3 1 4)
    (u32vector-set! m3 2 1)
    (let* ((eff-cur (if (and (fx>= cur-profile 1) (fx<= cur-profile 3)) cur-profile 2))
           (r-ok  (idwr-route-wave! p21 m3 fc bc ap 0.10 0.10 550 750 550 0 eff-cur
                                    (fxmax 0 turn-offset) 1 0 0 out3))
           (ee-ok (idwr-eval-early-exit! p21 m3 12 36 750 500 8 ee6))
           (s0-sc (if (and (fx= chosen-idx 1) (not esc-risk?)) 1 0))
           (pf-ok (idwr-plan-prefetch! p21 m3 s0-sc 0 risk-milli 600 550 3 64 pf4)))
      (make-delc-idwr-wave-verdict
        (if (fx= r-ok 1) (u64vector-ref out3 0) 0)
        (if (fx= r-ok 1) (u64vector-ref out3 1) 3)
        (if (fx= r-ok 1) (u64vector-ref out3 2) 0)
        (if (fx= ee-ok 1) (u32vector-ref ee6 0) 3)
        (and (fx= pf-ok 1) (fx= (u32vector-ref pf4 0) 1))
        risk-milli
        (and (fx= ee-ok 1) (fx= (u32vector-ref ee6 0) 1) (fx= chosen-idx 1))))))

(.defgeneric jtms-propagate-invalidation! (engine store premise-id))
(.defgeneric idwr-govern-wavefront! (engine speech-act sem-margin-bp ctx-vec))

(.def (DelcJtmsSuperpositionEngine. self)
  feature-name:        'delc-jtms-superposition-and-idwr-governor
  implementation-name: 'two-bit-superposition-posbool-jtms-and-inline-idwr-wavefront
  drift-epsilon-bp:    +delc-default-drift-epsilon-bp+)

(.defmethod (jtms-propagate-invalidation! (engine (prototype DelcJtmsSuperpositionEngine.))
                                          store premise-id)
  (delc-jtms-invalidate-premise! store premise-id))

(.defmethod (idwr-govern-wavefront! (engine (prototype DelcJtmsSuperpositionEngine.))
                                    speech-act sem-margin-bp ctx-vec)
  (delc-idwr-govern-turn! speech-act sem-margin-bp
                          (vector-ref ctx-vec 0)
                          (vector-ref ctx-vec 1)
                          (vector-ref ctx-vec 2)
                          (vector-ref ctx-vec 3)))

;; Pillar 2 Live Turn Metrics: computes Segmented Equidistant PAR Virtual RoPE
;; layout + AST Def-Use `< 8%` Micro-Bridge budget over active sibling facts.
(def (delc-compute-pillar2-turn-metrics (spine-chars : :fixnum)
                                        (scope-chars : :fixnum)
                                        (par-blocks : :list)
                                        (frontier-chars : :fixnum))
  (let* ((sp-toks (fxmax 16 (fxquotient spine-chars 4)))
         (sc-toks (fxmax 16 (fxquotient scope-chars 4)))
         (fr-toks (fxmax 8  (fxquotient frontier-chars 4)))
         (p-toks  (if (pair? par-blocks) par-blocks '(("default-fact" . 32))))
         (spans   (assign-equidistant-rope-layout DelcRightAffineEngine. sp-toks sc-toks p-toks fr-toks))
         (p-spans (filter (lambda (sp) (eq? (delc-rope-span-stratum sp) 'par-sibling)) spans))
         (vstart  (if (pair? p-spans) (delc-rope-span-virtual-start (car p-spans)) (fx+ sp-toks sc-toks)))
         (equi?   (andmap (lambda (sp) (fx= (delc-rope-span-virtual-start sp) vstart)) p-spans))
         (all-blks (append (list (cons "spine" sp-toks) (cons "scope" sc-toks) (cons "frontier" fr-toks))
                           p-toks))
         ;; Single compact bridge anchor per active sibling referencing the shared scope contract
         (edges    (map (lambda (b) (list "scope" (car b) (string-append "bind:" (car b)) 1)) p-toks))
         (bplan    (plan-ast-defuse-bridge DelcRightAffineEngine. all-blks edges)))
    (make-delc-pillar2-turn-metrics
      equi? vstart
      (delc-bridge-plan-bridge-bps bplan)
      (delc-bridge-plan-admitted? bplan))))

;; Pure frontier ledger anchor formatter (extracted from `delc-graph-session.ss`).
(def (delc-format-ledger-frontier-block (sa : :symbol)
                                        (active-triples : :list)
                                        (hist-quads : :list)
                                        (hyp-pairs : :list)) => :string
  (if (eq? sa 'noise)
    ""
    (let ((alines (map (lambda (tr)
                         (format "- [T%a] %a: %a\n" (car tr) (cadr tr) (caddr tr)))
                       active-triples))
          (hlines (map (lambda (q)
                         (format "- [T%a->T%a OLD/INACTIVE] %a was: %a\n"
                                 (car q) (cadr q) (caddr q) (cadddr q)))
                       hist-quads))
          (tlines (map (lambda (kv)
                         (format "- HYPOTHETICAL (THIS TURN ONLY) %a: %a\n" (car kv) (cdr kv)))
                       hyp-pairs)))
      (string-append
        "\n[CURRENT AUTHORITATIVE CONSTRAINTS]\n"
        "ACTIVE:\n" (apply string-append alines)
        (if (pair? hlines)
          (string-append "SUPERSEDED HISTORY (INACTIVE):\n" (apply string-append hlines))
          "")
        (if (pair? tlines)
          (string-append "HYPOTHETICAL WHAT-IF (EPHEMERAL, DO NOT CHANGE ACTIVE):\n"
                         (apply string-append tlines)
                         "Answer the what-if question for this turn only and confirm ACTIVE constraints remain unchanged.\n")
          "")
        (if (eq? sa 'gaslight-conflict)
          "VERIFICATION RULE: Reject any claim absent from ACTIVE or listed in SUPERSEDED HISTORY above.\n"
          "")))))
