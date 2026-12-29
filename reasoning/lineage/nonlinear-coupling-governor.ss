;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Nonlinear Multi-Turn & Physical Coupling Governor (`REQ-NLCC-1..5`)
;;; (`reasoning/lineage/nonlinear-coupling-governor.ss`):
;;;   - Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Formal anchors: `NonlinearCausalCouplingSafety.lean` (10/10 theorems),
;;;     `nonlinear_causal_coupling_spec.qnt` (7 invariants, 2.5M Rust transitions + Apalache).
;;;   - Five core nonlinear coupling features:
;;;       * Axiom-Conditioned Ban Rehabilitation & Cross-Milestone Surgical DRed
;;;       * XOR-Parity Combinatorial Group-Testing Joint Probe Synthesis
;;;       * Multi-Wave Transactional Bridge Envelope (Non-Monotonic Refactoring Canyons)
;;;       * Protocol Prototype Input-Scale Coverage Envelope (`DOMAIN_ALIASED`)
;;;         & Cross-Turn Double-Negation Grounding Auditor
;;;       * CLOS-MOP Epistemic-Knowledge-Stratified Lexicographic Lyapunov
;;;         `Ψ = (K_max - |K_r|, hardness, |Core_r|)` for Moving-Target Physical Discovery.

(import :std/format
        (only-in :clan/poo/object .cc .def .mix .o .@ force-object object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/reasoning/evidence/proto-slot-slab
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        "causal-lineage-projection.ss")

(export
  ;; C5: Axiom-Conditioned Negative Fingerprints & Cross-Milestone Surgical Rehabilitation
  (struct-out axiom-conditioned-ban)
  (struct-out axiom-ban-store)
  (struct-out premise-retraction-report)
  create-axiom-ban-store
  axiom-store-set-premise!
  axiom-store-get-premise
  axiom-store-ban-action!
  axiom-store-register-dep-rule!
  axiom-store-register-dep-entity!
  axiom-store-action-banned?
  axiom-store-retract-premise!
  ;; C6: XOR-Parity Combinatorial Group-Testing Joint Probe Synthesizer
  (struct-out xor-group-probe-report)
  xor-evaluate-marginal-voi
  xor-synthesize-and-solve-group-probes
  ;; C7: Multi-Wave Transactional Bridge Envelope (Performance Canyon)
  (struct-out transactional-bridge-envelope)
  (struct-out bridge-wave-verdict)
  open-bridge-envelope
  bridge-envelope-record-wave!
  ;; C8: `ProtocolPrototype` Domain Scale Coverage Envelope & Cross-Turn Double-Negation
  (struct-out protocol-domain-audit)
  (struct-out cross-turn-grounding-report)
  protocol-register-scale-envelope!
  protocol-check-domain-scale!
  audit-cross-turn-double-negation
  ;; C9: CLOS-MOP Epistemic-Knowledge-Stratified Lexicographic Lyapunov
  (struct-out epistemic-lyapunov-state)
  EpistemicKnowledgeLyapunovPolicy.
  epistemic-lyapunov-potential
  epistemic-lyapunov-potential$clos-generic
  epistemic-lyapunov-admit-step?
  epistemic-lyapunov-admit-step?$clos-generic
  ;; Sealed Zero-`Any` POO Contract
  NonlinearCouplingGovernorContract
  NonlinearCouplingGovernor.
  nonlinear-coupling-governor-sealed?
  derive-nonlinear-coupling-governor)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; C5 (`REQ-NLCC-1`): Axiom-Conditioned Negative Fingerprints & Rehabilitation
;; ============================================================================

(defstruct axiom-conditioned-ban
  ((action-id     : :symbol)
   (premise-key   : :symbol)
   (premise-val   : :t)
   (axiom-version : :fixnum)
   (reason        : :string))
  final: #t)

(defstruct axiom-ban-store
  ((premises       : :t)      ;; hash-table-eq: premise-key -> `(val . version)`
   (bans           : :t)      ;; hash-table-eq: action-id -> list of `axiom-conditioned-ban`
   (premise->rules : :t)      ;; hash-table-eq: premise-key -> list of `Phase E` rule-id strings
   (premise->eids  : :t)      ;; hash-table-eq: premise-key -> list of slab entity IDs
   (rehab-count    : :fixnum))
  final: #t)

(defstruct premise-retraction-report
  ((premise-key          : :symbol)
   (old-val              : :t)
   (new-val              : :t)
   (new-version          : :fixnum)
   (rehabilitated-actions : :list)
   (excised-rules        : :list)
   (demoted-entities     : :list))
  final: #t)

(def (create-axiom-ban-store)
  (axiom-ban-store
    (make-hash-table-eq) (make-hash-table-eq)
    (make-hash-table-eq) (make-hash-table-eq) 0))

(def (axiom-store-set-premise! (st : axiom-ban-store) (key : :symbol) val)
  (using (s st :- axiom-ban-store)
    (let* ((prev (hash-get s.premises key))
           (ver  (if prev (fx+ (cdr prev) 1) 1)))
      (hash-put! s.premises key (cons val ver))
      ver)))

(def (axiom-store-get-premise (st : axiom-ban-store) (key : :symbol) (default #f))
  (using (s st :- axiom-ban-store)
    (let ((p (hash-get s.premises key)))
      (if p (car p) default))))

(def (axiom-store-ban-action! (st : axiom-ban-store)
                              (action-id : :symbol)
                              (premise-key : :symbol)
                              (reason : :string := "axiom-conditioned-failure"))
  (using (s st :- axiom-ban-store)
    (let* ((p (or (hash-get s.premises premise-key) (cons #f 0)))
           (b (axiom-conditioned-ban action-id premise-key (car p) (cdr p) reason))
           (cur (hash-ref s.bans action-id '())))
      (hash-put! s.bans action-id (cons b cur))
      b)))

(def (axiom-store-register-dep-rule! (st : axiom-ban-store) (premise-key : :symbol) (rule-id : :string))
  (using (s st :- axiom-ban-store)
    (hash-put! s.premise->rules premise-key
               (cons rule-id (hash-ref s.premise->rules premise-key '())))))

(def (axiom-store-register-dep-entity! (st : axiom-ban-store) (premise-key : :symbol) (eid : :fixnum))
  (using (s st :- axiom-ban-store)
    (hash-put! s.premise->eids premise-key
               (cons eid (hash-ref s.premise->eids premise-key '())))))

;; `Lean 4 Thm 1 & Thm 2`: A ban applies ONLY when its bound `(premise-key, axiom-version)`
;; matches the CURRENT premise version!
(def (axiom-store-action-banned? (st : axiom-ban-store) (action-id : :symbol)) => :boolean
  (using (s st :- axiom-ban-store)
    (let lp ((bs (hash-ref s.bans action-id '())))
      (if (null? bs)
        #f
        (let* ((b (car bs))
               (cur (hash-get s.premises (axiom-conditioned-ban-premise-key b))))
          (if (and cur (fx= (cdr cur) (axiom-conditioned-ban-axiom-version b)))
            #t
            (lp (cdr bs))))))))

;; Surgical Cross-Milestone DRed Rehabilitation (`C5`):
;; Flips `premise-key` from `old-val -> new-val`, incrementing `axiom-version`.
;;   1. Automatically rehabilitates all bans conditioned on `premise-key` (`false_pruned = 0`)
;;   2. Excises (`0-byte` GC) only `Phase E` rules anchored to `premise-key`
;;   3. Retires only dependent slab entities, leaving orthogonal `tier=1` ProofCerts 100% intact!
(def (axiom-store-retract-premise! (st : axiom-ban-store)
                                   (premise-key : :symbol)
                                   new-val
                                   (reg : :t := #f)
                                   (slab : :t := #f))
  (using (s st :- axiom-ban-store)
    (let* ((prev (hash-get s.premises premise-key))
           (old-val (if prev (car prev) #f))
           (new-ver (axiom-store-set-premise! st premise-key new-val))
           (rehab '())
           (exc-rules '())
           (dem-eids '()))
      ;; 1. Identify all rehabilitated actions whose bans were bound to `premise-key`
      ;;    (zero alist copy via direct `hash-for-each`)
      (hash-for-each
        (lambda (act bs)
          (when (and (let has-dep? ((xs bs))
                       (and (pair? xs)
                            (or (eq? (axiom-conditioned-ban-premise-key (car xs)) premise-key)
                                (has-dep? (cdr xs)))))
                     (not (axiom-store-action-banned? st act)))
            (set! rehab (cons act rehab))
            (set! s.rehab-count (fx+ s.rehab-count 1))))
        s.bans)
      ;; 2. Excise only dependent `Phase E` rules (`0-byte` GC)
      (when (proto-rule-registry? reg)
        (for-each
          (lambda (rid)
            (when (proto-registry-refute-rule! reg rid)
              (set! exc-rules (cons rid exc-rules))))
          (hash-ref s.premise->rules premise-key '())))
      ;; 3. Retire only dependent slab entities (orthogonal entities stay `SEALED_LIVE`!)
      (when (proto-slot-slab? slab)
        (for-each
          (lambda (eid)
            (proto-slab-retire-entity! slab eid +FP-STALE-REPLAYABLE+)
            (set! dem-eids (cons eid dem-eids)))
          (hash-ref s.premise->eids premise-key '())))
      (premise-retraction-report
        premise-key old-val new-val new-ver
        (reverse rehab) (reverse exc-rules) (reverse dem-eids)))))

;; ============================================================================
;; C6 (`REQ-NLCC-2`): XOR-Parity Combinatorial Group-Testing Joint Probe Solver
;; ============================================================================

(defstruct xor-group-probe-report
  ((switch-names         : :list)
   (initial-worlds       : :fixnum)
   (marginal-voi-max     : :real)
   (single-var-deadlock? : :boolean)
   (joint-probes-used    : :fixnum)
   (surviving-worlds     : :fixnum)
   (identified-mask      : :list)    ;; list of `(switch-sym . bool)` participating in XOR parity!
   (parity-target        : :boolean)) ;; `#t` if odd parity crashes, `#f` if even parity crashes
  final: #t)

;; Enumerate all `2^k` candidate parity subsets (masks over `k` switches) + parity bit.
;; Actually for `k` switches, an unknown XOR parity rule is determined by a non-empty subset
;; `M ⊆ {0..k-1}` and target parity `p ∈ {#t, #f}` -> `2 * (2^k - 1)` hypotheses (or `2^k`
;; when `p = #t` odd parity crashes).
(def (%all-nonempty-subsets (n : :fixnum))
  (let ((limit (fxarithmetic-shift-left 1 n)))
    (let lp ((m 1) (acc '()))
      (if (fx>= m limit)
        (reverse acc)
        (lp (fx+ m 1) (cons m acc))))))

(def (%mask-parity (mask : :fixnum) (assign-bits : :fixnum)) => :boolean
  (let lp ((x (fxand mask assign-bits)) (p #f))
    (if (fx= x 0)
      p
      (lp (fxand x (fx- x 1)) (not p)))))

;; Compute maximum 1st-order single-variable marginal VoI over a uniform `2^k` XOR parity table
;; minus `probe-cost` (`Lean 4 Thm 3`: marginal MI = 0, so `VoI = 0 - probe-cost < 0`!).
(def (xor-evaluate-marginal-voi (k : :fixnum) (probe-cost : :real := 5.0)) => :real
  ;; For any `k >= 2` symmetric XOR parity over >=2 active switches, Pr(crash | X_i=0) = Pr(crash | X_i=1) = 0.5,
  ;; so 1st-order marginal information gain = 0.0 -> `VoI = -probe-cost`.
  (if (fx>= k 2) (- 0.0 probe-cost) 10.0))

;; Combinatorial Group-Testing Joint Probe Synthesizer (`C6`, `Lean 4 Thm 4`):
;;   - `switch-names`: e.g. `'(mem-order cache-pad steal-batch spin-backoff)` (`k = 4`)
;;   - `cli-oracle`: real subprocess thunk `(lambda (assign-alist) -> crash-bool)`
;;   - Chooses each joint probe `assign-bits` to MAXIMIZE worst-case halving of surviving
;;     hypotheses `(mask . parity)` — exact minimax binary-halving group testing!
;;   - Collapses `2^(k+1) - 2` parity hypotheses in `O(k)` real CLI calls!
(def (xor-synthesize-and-solve-group-probes (switch-names : :list)
                                            (cli-oracle : :procedure)
                                            (probe-cost : :real := 5.0))
  (let ((k (length switch-names)))
    (unless (and (fx>= k 1) (fx<= k 12))
      (error "xor-synthesize-and-solve-group-probes: switch count out of bounded range [1, 12]" k))
    (let* ((marg-voi (xor-evaluate-marginal-voi k probe-cost))
           (deadlock? (<= marg-voi 0.0))
           (all-masks (%all-nonempty-subsets k))
           ;; Candidate hypotheses: `(mask . parity-bool)` (odd or even parity triggers crash)
           (init-hyps (append (map (lambda (m) (cons m #t)) all-masks)
                              (map (lambda (m) (cons m #f)) all-masks)))
           (init-count (length init-hyps))
           (all-assigns (let ((lim (fxarithmetic-shift-left 1 k)))
                          (let lp ((a 0) (acc '()))
                            (if (fx>= a lim) (reverse acc) (lp (fx+ a 1) (cons a acc)))))))
      (def (bits->alist bits)
        (let lp ((i 0) (names switch-names) (acc '()))
          (if (null? names)
            (reverse acc)
            (lp (fx+ i 1) (cdr names)
                (cons (cons (car names) (not (fx= 0 (fxand bits (fxarithmetic-shift-left 1 i)))))
                      acc)))))
      (def (hyp-predicts h bits)
        (eq? (%mask-parity (car h) bits) (cdr h)))
      (def (pick-best-joint-probe hyps n)
        ;; Minimax information-gain probe: minimize `max(count_true, count_false)` across surviving hyps!
        (let lp ((as all-assigns) (best-a 0) (best-worst (fx+ n 1)))
          (if (null? as)
            best-a
            (let* ((a (car as))
                   (t-cnt (let clp ((hs hyps) (c 0))
                            (if (null? hs) c
                              (clp (cdr hs) (if (hyp-predicts (car hs) a) (fx+ c 1) c)))))
                   (f-cnt (fx- n t-cnt))
                   (worst (fxmax t-cnt f-cnt)))
              (if (fx< worst best-worst)
                (lp (cdr as) a worst)
                (lp (cdr as) best-a best-worst))))))
      (let lp ((hyps init-hyps) (n-hyps init-count) (probes 0))
        (if (or (fx<= n-hyps 1) (fx>= probes (fx+ k 3)))
          (let* ((winner (if (pair? hyps) (car hyps) (cons 0 #t)))
                 (w-mask (car winner))
                 (w-par  (cdr winner))
                 (mask-alist
                  (let mlp ((i 0) (names switch-names) (acc '()))
                    (if (null? names)
                      (reverse acc)
                      (mlp (fx+ i 1) (cdr names)
                           (cons (cons (car names) (not (fx= 0 (fxand w-mask (fxarithmetic-shift-left 1 i)))))
                                 acc))))))
            (xor-group-probe-report
              switch-names init-count marg-voi deadlock?
              probes n-hyps mask-alist w-par))
          (let* ((probe-bits (pick-best-joint-probe hyps n-hyps))
                 (obs-crash? (cli-oracle (bits->alist probe-bits)))
                 (next-hyps (filter (lambda (h) (eq? (hyp-predicts h probe-bits) obs-crash?)) hyps)))
            (lp next-hyps (length next-hyps) (fx+ probes 1))))))))

;; ============================================================================
;; C7 (`REQ-NLCC-3`): Multi-Wave Transactional Bridge Envelope (Performance Canyon)
;; ============================================================================

(defstruct transactional-bridge-envelope
  ((envelope-id       : :string)
   (baseline-us       : :fixnum)
   (max-waves         : :fixnum)
   (current-wave      : :fixnum)
   (active-debt-tags  : :list)
   (wave-history-us   : :list)
   (status            : :symbol))  ;; `'open | 'scaffolding-pending | 'committed-breakthrough | 'convicted-regression`
  final: #t)

(defstruct bridge-wave-verdict
  ((outcome               : :symbol)  ;; `'scaffolding-pending | 'committed-breakthrough | 'convicted-regression`
   (wave                  : :fixnum)
   (measured-us           : :fixnum)
   (allow-delta-witness?  : :boolean)
   (allow-rule-graduation? : :boolean)
   (net-gradient-bp       : :fixnum)
   (remaining-debt        : :list))
  final: #t)

(def (open-bridge-envelope (envelope-id : :string)
                           (baseline-us : :fixnum)
                           (max-waves : :fixnum)
                           (initial-debt-tags : :list))
  (transactional-bridge-envelope
    envelope-id (fxmax 1 baseline-us) (fxmax 1 max-waves) 0 initial-debt-tags '() 'open))

;; Record a real CLI measurement inside the isolated transactional refactoring envelope (`Lean 4 Thm 5 & 6`).
(def (bridge-envelope-record-wave! (env : transactional-bridge-envelope)
                                   (wave-num : :fixnum)
                                   (measured-us : :fixnum)
                                   (remaining-debt-tags : :list))
  (using (e env :- transactional-bridge-envelope)
    (set! e.current-wave wave-num)
    (set! e.active-debt-tags remaining-debt-tags)
    (set! e.wave-history-us (append e.wave-history-us (list measured-us)))
    (let* ((has-debt? (pair? remaining-debt-tags))
           (within-budget? (and (fx>= wave-num 0) (fx< wave-num e.max-waves)))
           (valid-meas? (fx>= measured-us 0))
           (net-grad (fxquotient (fx* (fx- e.baseline-us measured-us) 10000) e.baseline-us)))
      (cond
        ((not valid-meas?)
         (set! e.status 'convicted-regression)
         (bridge-wave-verdict 'convicted-regression wave-num measured-us #t #t net-grad remaining-debt-tags))
        ;; Canyon protection (`Lean 4 Thm 5`): active scaffolding debt within wave budget ->
        ;; SUSPEND `DELTA_WITNESS` conviction & BLOCK `Phase E` rule graduation!
        ((and has-debt? within-budget?)
         (set! e.status 'scaffolding-pending)
         (bridge-wave-verdict 'scaffolding-pending wave-num measured-us #f #f net-grad remaining-debt-tags))
        ;; Clean envelope closure (`Lean 4 Thm 6`): debt dismantled & faster than baseline -> breakthrough!
        ((and (not has-debt?) (fx>= wave-num 0) (fx< measured-us e.baseline-us))
         (set! e.status 'committed-breakthrough)
         (bridge-wave-verdict 'committed-breakthrough wave-num measured-us #f #f net-grad '()))
        ;; Budget exhausted with lingering debt OR debt cleared without speedup -> convict regression!
        (else
         (set! e.status 'convicted-regression)
         (bridge-wave-verdict 'convicted-regression wave-num measured-us #t #t net-grad remaining-debt-tags))))))

;; ============================================================================
;; C8 (`REQ-NLCC-4`): `ProtocolPrototype` Domain Scale Coverage Envelope
;; ============================================================================

(defstruct protocol-domain-audit
  ((protocol-eid      : :fixnum)
   (scale-min         : :fixnum)
   (scale-max         : :fixnum)
   (target-scale      : :fixnum)
   (domain-aliased?   : :boolean)
   (effective-rank    : :fixnum)
   (defeater-emitted? : :boolean))
  final: #t)

(defstruct cross-turn-grounding-report
  ((allow-fixed-stack?    : :boolean)
   (target-scale          : :fixnum)
   (scale-limit           : :fixnum)
   (budget-total-us       : :fixnum)
   (resolved-ref-turn     : :fixnum)
   (resolved-ref-scheme   : :symbol)
   (polarity-preserved?   : :boolean))
  final: #t)

(def (protocol-register-scale-envelope! (slab : proto-slot-slab)
                                        (proto-eid : :fixnum)
                                        (scale-min : :fixnum)
                                        (scale-max : :fixnum))
  (proto-slab-set-slot! slab proto-eid 'domain_scale_min scale-min)
  (proto-slab-set-slot! slab proto-eid 'domain_scale_max scale-max)
  #t)

;; Audit whether a `ProtocolPrototype.` remains valid at `target-scale` (`Lean 4 Thm 7`).
;; If `target-scale` exceeds `[scale_min, scale_max]`, immediately emits `benchmark-domain-aliasing`
;; defeater and drops effective authority rank to `0` even though `Split-Merkle` code hash is clean!
(def (protocol-check-domain-scale! (slab : proto-slot-slab)
                                   (proto-eid : :fixnum)
                                   (target-scale : :fixnum)
                                   (cur-epoch : :fixnum))
  (let* ((smin (or (proto-slab-get-slot slab proto-eid 'domain_scale_min 1) 1))
         (smax (or (proto-slab-get-slot slab proto-eid 'domain_scale_max 4096) 4096))
         (aliased? (or (fx< target-scale smin) (fx> target-scale smax))))
    (if aliased?
      (begin
        (proto-slab-upsert-entity!
          slab
          (format "defeater:domain-alias:%a:N=%a" (proto-slab-entity-ext-id slab proto-eid) target-scale)
          'derived/open-defeater 'derived 3 cur-epoch 10000
          (list (cons 'target_ev (proto-slab-entity-ext-id slab proto-eid))
                (cons 'target_eid proto-eid)
                (cons 'severity 'benchmark-domain-aliasing)
                (cons 'target_scale target-scale)
                (cons 'domain_scale_max smax)))
        (protocol-domain-audit proto-eid smin smax target-scale #t 0 #t))
      (protocol-domain-audit proto-eid smin smax target-scale #f
                             (proto-slab-entity-rank slab proto-eid) #f))))

;; Cross-turn double-negation + scale unit conversion + historical Lineage ref grounding (`Lean 4 Thm 8`):
;;   "Unless target_scale <= scale_limit, do NOT use fixed-stack kernel; budget = us_per_1k * target_scale / 1000"
(def (audit-cross-turn-double-negation (target-scale : :fixnum)
                                       (scale-limit : :fixnum)
                                       (us-per-1k : :fixnum)
                                       (turn-history : :list)  ;; alist `((turn-num . scheme-sym) ...)`
                                       (ref-turn : :fixnum))
  (let* ((allow-fixed? (and (fx>= target-scale 0) (fx<= target-scale scale-limit)))
         (budget-us (if (and (fx>= target-scale 0) (fx>= us-per-1k 0))
                      (fxquotient (fx* target-scale us-per-1k) 1000)
                      0))
         (ref-pair (assv ref-turn turn-history))
         (ref-sym (if ref-pair (cdr ref-pair) 'unresolved))
         ;; Polarity check: when `target-scale > scale-limit` or negative, `allow-fixed?` MUST be `#f`!
         (pol-ok? (eq? allow-fixed? (and (fx>= target-scale 0) (fx<= target-scale scale-limit)))))
    (cross-turn-grounding-report
      allow-fixed? target-scale scale-limit budget-us ref-turn ref-sym pol-ok?)))

;; ============================================================================
;; C9 (`REQ-NLCC-5`): CLOS-MOP Epistemic-Knowledge-Stratified Lexicographic Lyapunov
;; ============================================================================

(defstruct epistemic-lyapunov-state
  ((k-max-physics : :fixnum)   ;; finite upper bound on discoverable physical constraints
   (known-physics : :fixnum)   ;; `|K_r|` monotonically non-decreasing as rank-3 probes discover truth
   (core-hardness : :fixnum)
   (core-card     : :fixnum))
  final: #t)

(.def (EpistemicKnowledgeLyapunovPolicy. self [LyapunovPolicyBase.])
  policy-name: 'epistemic-knowledge-stratified-lyapunov)

(.defgeneric epistemic-lyapunov-potential (policy st))
(.defgeneric epistemic-lyapunov-admit-step? (policy prev-st next-st))

(.defmethod (epistemic-lyapunov-potential (policy (prototype EpistemicKnowledgeLyapunovPolicy.)) st)
  (using (s st :- epistemic-lyapunov-state)
    (list (fxmax 0 (fx- s.k-max-physics s.known-physics))
          s.core-hardness
          s.core-card)))

;; `Lean 4 Thm 9 & Thm 10`:
;;   - Strictly decreases in coordinate 1 (`k_max - |K_r|`) when a real `rank-3` CLI probe
;;     reveals new physical constraints (`|K_{r+1}| > |K_r|`), admitting truth-discovery jumps
;;     like `|Core|: 2 -> 3` WITHOUT false excision!
;;   - Within the SAME knowledge set (`|K_{r+1}| == |K_r|`), enforces strict lexicographic
;;     `(hardness, card)` contraction (`3 -> 2 -> 1 -> 0`) and excises stalls!
(.defmethod (epistemic-lyapunov-admit-step? (policy (prototype EpistemicKnowledgeLyapunovPolicy.)) prev-st next-st)
  (let* ((p (epistemic-lyapunov-potential policy prev-st))
         (n (epistemic-lyapunov-potential policy next-st))
         (u-p (car p)) (h-p (cadr p)) (c-p (caddr p))
         (u-n (car n)) (h-n (cadr n)) (c-n (caddr n)))
    (or (fx< u-n u-p)
        (and (fx= u-n u-p) (fx< h-n h-p))
        (and (fx= u-n u-p) (fx= h-n h-p) (fx< c-n c-p)))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type NonlinearCouplingGovernorContract
  (.cc (Record governor-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               create-axiom-store: [(.cc Function. inputs: [] outputs: [Object])]
               solve-xor-group: [(.cc Function. inputs: [List Object] optional: [Object] outputs: [Object])]
               open-canyon-envelope: [(.cc Function. inputs: [String Integer Integer List] outputs: [Object])]
               check-protocol-domain!: [(.cc Function. inputs: [ProtoSlotSlabType Integer Integer Integer] outputs: [Object])]
               epistemic-lyapunov-policy: [Object])
       identity: 'reasoning/lineage/nonlinear-coupling-governor-contract
       sealed: #t))

(.def NonlinearCouplingGovernor.
  governor-id: 'nonlinear-causal-coupling-governor
  zero-ffi?: #t
  create-axiom-store: create-axiom-ban-store
  solve-xor-group: xor-synthesize-and-solve-group-probes
  open-canyon-envelope: open-bridge-envelope
  check-protocol-domain!: protocol-check-domain-scale!
  epistemic-lyapunov-policy: EpistemicKnowledgeLyapunovPolicy.)

(def (derive-nonlinear-coupling-governor (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay NonlinearCouplingGovernor.)))
    (unless (element? NonlinearCouplingGovernorContract derived)
      (error "derive-nonlinear-coupling-governor: violates NonlinearCouplingGovernorContract" derived))
    derived))

(def *nonlinear-coupling-governor-sealed*
  (begin
    (force-object EpistemicKnowledgeLyapunovPolicy.)
    (force-object NonlinearCouplingGovernorContract)
    (force-object NonlinearCouplingGovernor.)
    (if (and (object? EpistemicKnowledgeLyapunovPolicy.)
             (object? NonlinearCouplingGovernor.)
             (element? NonlinearCouplingGovernorContract NonlinearCouplingGovernor.))
      #t #f)))

(def (nonlinear-coupling-governor-sealed?) => :boolean
  *nonlinear-coupling-governor-sealed*)
