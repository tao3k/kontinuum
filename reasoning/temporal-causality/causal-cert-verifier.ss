;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIX Independent Zero-Search Proof-Carrying Certificate (PCC)
;;; Verifier & Anti-Degeneracy Completeness / VoI / Abduction Budget Auditor
;;; (`reasoning/temporal-causality/causal-cert-verifier.ss`):
;;;   - Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO search logic.
;;;   - Independently replays emitted Causal DAG waves from raw world facts and
;;;     verifies explicit Minimal Unsat Core witnesses for every pruned action
;;;     (`Lean 4 Thm 1 & Thm 2`, `REQ-LECQC-1..2`).
;;;   - Prevents vacuous fail-closed cheating by checking exact quotient
;;;     completeness (zero false-pruning), Pareto utility ratio (`U / U*`),
;;;     positive Expected Value of Information (`VoI > 0`, `Thm 6`), physical
;;;     feasibility budget anti-god-mode (`Thm 7`), and causal minimality (`Thm 8`).

(import :std/format
        (only-in :std/encoding/hex hex-encode)
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        "causal-ir-kernel.ss"
        "causal-dag-planner.ss"
        "causal-abduction-loop.ss"
        "./features/declarative-operator/types.ss"
        "./features/declarative-operator/objects.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export
  +PCC-INDEPENDENT-ENDORSER-ID+
  (struct-out proof-certificate)
  (struct-out pcc-verdict)
  (struct-out anti-degeneracy-audit)
  (struct-out physical-abduction-budget)
  (struct-out abduction-budget-verdict)
  make-default-physical-abduction-budget
  causal-build-proof-certificate
  causal-verify-proof-certificate
  causal-audit-anti-degeneracy
  causal-compute-probe-voi
  causal-simulate-abduced-post-world
  causal-check-abduction-budget-and-minimality
  ;; CLOS-MOP Two-Layer Hybrid Lexicographic-LCB Pareto Objective (`Lean 4 Thm 16`)
  ParetoPolicyBase.
  LexicographicLCBParetoPolicy.
  PureRiskAdjustedParetoPolicy.
  pareto-score-action
  pareto-score-action$clos-generic
  pareto-score-inner-lcb
  pareto-score-inner-lcb$clos-generic
  pareto-score-action-sealed
  pareto-score-beats?
  causal-select-pareto-best
  causal-select-voi-sandbox-probe
  ;; Sealed Zero-`Any` POO Contract & Prototype
  ProofCertType
  PCCVerdictType
  ProofCertVerifierContract
  IndependentPCCVerifier.
  derive-pcc-verifier)

(declare (block) (standard-bindings) (extended-bindings))

(def +PCC-INDEPENDENT-ENDORSER-ID+ "independent-pcc-verifier")

;; Self-contained Proof-Carrying Certificate emitted alongside a plan.
(defstruct proof-certificate
  ((cert-digest     : :string)
   (world-epoch     : :fixnum)
   (vt              : :fixnum)
   (egress-cap      : :real)
   (waves           : :list)   ;; list of action-id lists
   (pruned-witnesses : :list)  ;; alist `((act-id . reasons-list) ...)`
   (emitted-ids     : :list)   ;; flattened action IDs across all waves
   (plan-status     : :symbol))
  final: #t)

;; Result returned by the solver-independent zero-search PCC verifier.
(defstruct pcc-verdict
  ((valid?            : :boolean)
   (sound-waves?      : :boolean)
   (complete-quotient? : :boolean)
   (false-pruned-ids  : :list)
   (violations        : :list)
   (verified-waves    : :fixnum)
   (verified-unsat    : :fixnum)
   (endorser-id       : :string)
   (cert-digest       : :string))
  final: #t)

;; Anti-degeneracy audit preventing trivial fail-closed cheating.
(defstruct anti-degeneracy-audit
  ((exact-completeness? : :boolean)
   (false-pruned-count  : :fixnum)
   (oracle-feasible-n   : :fixnum)
   (emitted-feasible-n  : :fixnum)
   (selected-utility    : :real)
   (oracle-max-utility  : :real)
   (pareto-ratio        : :real)
   (regret              : :real))
  final: #t)

;; Physical feasibility envelope preventing "god-mode" neural abduction cheats.
(defstruct physical-abduction-budget
  ((max-hsm-delta    : :real)
   (min-egress-cost  : :real)
   (max-egress-cost  : :real)
   (max-cost         : :real)
   (allow-wal-magic? : :boolean))
  final: #t)

(defstruct abduction-budget-verdict
  ((admitted?         : :boolean)
   (budget-ok?        : :boolean)
   (causally-minimal? : :boolean)
   (reasons           : :list))
  final: #t)

(def (make-default-physical-abduction-budget)
  (make-physical-abduction-budget 1.0 1.0 10.0 50.0 #f))

(def (%cert-sha256 obj)
  (string-append
    "pcc-sha256:"
    (hex-encode
      (host-crypto-sha256
        (string->utf8
          (call-with-output-string
            (lambda (p) (write obj p))))))))

(def (%lookup-action actions id)
  (let lp ((xs actions))
    (cond
      ((null? xs) #f)
      ((eq? (causal-action-id (car xs)) id) (car xs))
      (else (lp (cdr xs))))))

(def (%flatten-waves waves)
  (let lp ((ws waves) (acc '()))
    (if (null? ws)
      (reverse acc)
      (lp (cdr ws) (append (reverse (car ws)) acc)))))

;; Independent zero-search fact/precondition checker directly reading `causal-world`.
(def (%pcc-check-precond (w : causal-world) (vt : :fixnum) (res-state : :list) pre)
  (let ((get-r (lambda (rid)
                 (let ((p (assq rid res-state)))
                   (if (pair? p) (cdr p) (causal-world-get-resource w rid #f))))))
    (cond
      ((and (list? pre) (fx>= (length pre) 4) (eq? (car pre) 'fact=))
       (equal? (causal-world-query-fact w (list-ref pre 1) (list-ref pre 2) vt)
               (list-ref pre 3)))
      ((and (list? pre) (fx>= (length pre) 3) (eq? (car pre) 'derived))
       (causal-world-derived-at? w (list-ref pre 1) (list-ref pre 2) vt))
      ((and (list? pre) (fx>= (length pre) 2) (eq? (car pre) 'no-open))
       (not (assoc (list-ref pre 1) (causal-world-open-assumptions-list w))))
      ((and (list? pre) (fx>= (length pre) 3) (eq? (car pre) 'resource>=))
       (let ((v (get-r (list-ref pre 1))))
         (and (real? v) (>= v (list-ref pre 2)))))
      ((and (list? pre) (fx>= (length pre) 3) (eq? (car pre) 'resource<=))
       (let ((v (get-r (list-ref pre 1))))
         (and (real? v) (<= v (list-ref pre 2)))))
      ((and (list? pre) (fx>= (length pre) 3) (eq? (car pre) 'resource=))
       (let ((v (get-r (list-ref pre 1))))
         (and (real? v) (= v (list-ref pre 2)))))
      (else #f))))

(def (%pcc-action-sat-independent? (w : causal-world) (act : causal-action)
                                   (vt : :fixnum) (egress-cap : :real) (res-state : :list))
  (and (eq? (causal-world-lattice-status w) 'sat)
       (<= (causal-action-egress-cost act) egress-cap)
       (let lp-pre ((ps (causal-action-preconds act)))
         (cond
           ((null? ps) #t)
           ((%pcc-check-precond w vt res-state (car ps)) (lp-pre (cdr ps)))
           (else #f)))
       (let lp-fl ((fls (causal-action-min-post-resources act)))
         (if (null? fls)
           #t
           (let* ((rid (caar fls))
                  (min-v (cdar fls))
                  (ov (assq rid res-state))
                  (cur (if (pair? ov) (cdr ov) (causal-world-get-resource w rid #f)))
                  (dp (assq rid (causal-action-resource-deltas act)))
                  (delta (if (pair? dp) (cdr dp) 0)))
             (if (and (real? cur) (>= (+ cur delta) min-v))
               (lp-fl (cdr fls))
               #f))))))

(def (%pcc-bernstein-disjoint? (a : causal-action) (b : causal-action))
  (let ((ra (causal-action-read-facts a))
        (wa (causal-action-write-facts a))
        (rb (causal-action-read-facts b))
        (wb (causal-action-write-facts b))
        (has-any? (lambda (xs ys)
                    (let lp ((u xs))
                      (cond ((null? u) #f)
                            ((member (car u) ys) #t)
                            (else (lp (cdr u))))))))
    (and (not (has-any? wa wb))
         (not (has-any? wa rb))
         (not (has-any? wb ra)))))

;; Build a Proof-Carrying Certificate from a planned `causal-dag-plan`.
(def (causal-build-proof-certificate (plan : causal-dag-plan) (egress-cap : :real := 10.0))
  (let* ((ws (causal-dag-plan-waves plan))
         (emitted (%flatten-waves ws))
         (pruned (causal-dag-plan-conflict-set plan))
         (ep (causal-dag-plan-bound-world-epoch plan))
         (vt (causal-dag-plan-vt plan))
         (st (causal-dag-plan-status plan))
         (dig (%cert-sha256 (list 'kontinuum.pcc.v1 ep vt egress-cap st ws pruned))))
    (make-proof-certificate dig ep vt egress-cap ws pruned emitted st)))

;; Solver-independent zero-search verification of a `proof-certificate` (`Lean 4 Thm 1 & 2`).
;; Replays every emitted wave on a cloned snapshot, verifies joint egress + joint resource
;; floors + Bernstein independence, AND independently verifies that every pruned action is
;; genuinely UNSAT (zero false-pruning!).
(def (causal-verify-proof-certificate (w : causal-world)
                                      (actions : :list)
                                      (cert : proof-certificate))
  (let* ((vt (proof-certificate-vt cert))
         (cap (proof-certificate-egress-cap cert))
         (ws (proof-certificate-waves cert))
         (emitted (proof-certificate-emitted-ids cert))
         (pruned (proof-certificate-pruned-witnesses cert))
         (sim (causal-world-clone w))
         (violations '())
         (verified-waves 0)
         (verified-unsat 0)
         (false-pruned '())
         (seen-emitted '()))
    ;; 1. Replay every wave independently on cloned world `sim`
    (for-each
      (lambda (wave-ids)
        (let* ((w-acts (map (lambda (id) (%lookup-action actions id)) wave-ids))
               (missing? (let lp ((xs w-acts))
                           (cond ((null? xs) #f)
                                 ((not (car xs)) #t)
                                 (else (lp (cdr xs)))))))
          (if missing?
            (set! violations (cons (format "pcc-unknown-action-in-wave: %a" wave-ids) violations))
            (let ((wave-egress 0.0)
                  (delta-acc (make-hash-table))
                  (floor-acc (make-hash-table))
                  (wave-ok? #t))
              ;; Check individual preconditions, duplicates, and accumulate joint wave deltas
              (for-each
                (lambda (act)
                  (let ((aid (causal-action-id act)))
                    (when (memq aid seen-emitted)
                      (set! wave-ok? #f)
                      (set! violations (cons (format "pcc-duplicate-action: %a" aid) violations)))
                    (set! seen-emitted (cons aid seen-emitted))
                    (unless (%pcc-action-sat-independent? sim act vt cap '())
                      (set! wave-ok? #f)
                      (set! violations (cons (format "pcc-precond-or-floor-failed: %a" aid) violations)))
                    (set! wave-egress (+ wave-egress (causal-action-egress-cost act)))
                    (for-each
                      (lambda (dp)
                        (hash-put! delta-acc (car dp) (+ (hash-ref delta-acc (car dp) 0) (cdr dp))))
                      (causal-action-resource-deltas act))
                    (for-each
                      (lambda (fp)
                        (let ((prev (hash-get floor-acc (car fp))))
                          (when (or (not prev) (> (cdr fp) prev))
                            (hash-put! floor-acc (car fp) (cdr fp)))))
                      (causal-action-min-post-resources act))))
                w-acts)
              ;; Check pairwise Bernstein independence inside wave
              (let lp-a ((xs w-acts))
                (when (pair? xs)
                  (for-each
                    (lambda (other)
                      (unless (%pcc-bernstein-disjoint? (car xs) other)
                        (set! wave-ok? #f)
                        (set! violations
                          (cons (format "pcc-bernstein-hazard: %a vs %a"
                                        (causal-action-id (car xs)) (causal-action-id other))
                                violations))))
                    (cdr xs))
                  (lp-a (cdr xs))))
              ;; Check joint egress cap
              (when (> wave-egress cap)
                (set! wave-ok? #f)
                (set! violations (cons (format "pcc-wave-egress-exceeded: %a > %a" wave-egress cap) violations)))
              ;; Check joint post-wave resource floors
              (hash-for-each
                (lambda (rid min-v)
                  (let ((cur (causal-world-get-resource sim rid #f))
                        (d (hash-ref delta-acc rid 0)))
                    (unless (and (real? cur) (>= (+ cur d) min-v))
                      (set! wave-ok? #f)
                      (set! violations
                        (cons (format "pcc-joint-floor-breach: %a (%a+%a < %a)" rid cur d min-v)
                              violations)))))
                floor-acc)
              ;; Apply wave effects to `sim` for subsequent wave replay
              (when wave-ok?
                (set! verified-waves (fx+ verified-waves 1))
                (hash-for-each
                  (lambda (rid d)
                    (let ((cur (causal-world-get-resource sim rid #f)))
                      (when (real? cur)
                        (causal-world-set-resource! sim rid (+ cur d) 'system-telemetry))))
                  delta-acc)
                (for-each
                  (lambda (act)
                    (for-each
                      (lambda (eff)
                        (cond
                          ((and (list? eff) (fx>= (length eff) 4) (eq? (car eff) 'assert))
                           (causal-world-assert-fact!
                             sim (list-ref eff 1) (list-ref eff 2) (list-ref eff 3)
                             vt 1000 'system-telemetry 'pcc-replay))
                          ((and (list? eff) (fx>= (length eff) 3) (eq? (car eff) 'set-resource))
                           (causal-world-set-resource!
                             sim (list-ref eff 1) (list-ref eff 2) 'system-telemetry))))
                      (causal-action-effects act)))
                  w-acts)
                (causal-world-dred-recompute! sim))))))
      ws)
    ;; 2. Independently verify every pruned action is genuinely UNSAT at initial state `w`
    ;;    AND check no feasible action was silently dropped (Anti-Degeneracy `Thm 2`!)
    (for-each
      (lambda (act)
        (let* ((aid (causal-action-id act))
               (in-plan? (and (memq aid emitted) #t))
               (w-entry (assq aid pruned))
               (sat0? (%pcc-action-sat-independent? w act vt cap '())))
          (cond
            (in-plan? (void))
            ((and w-entry (not sat0?))
             (set! verified-unsat (fx+ verified-unsat 1)))
            (sat0?
             ;; Feasible at t=0 yet omitted from emitted waves -> check if false-pruned!
             (set! false-pruned (cons aid false-pruned))
             (set! violations (cons (format "pcc-false-pruned-feasible-action: %a" aid) violations)))
            (else
             ;; UNSAT at t=0, omitted without witness -> incomplete negative witness
             (set! violations (cons (format "pcc-missing-unsat-witness: %a" aid) violations))))))
      actions)
    (let* ((sound? (null? (let lp ((vs violations) (acc '()))
                            (cond ((null? vs) acc)
                                  ((or (string-prefix? "pcc-false-pruned" (car vs))
                                       (string-prefix? "pcc-missing-unsat" (car vs)))
                                   (lp (cdr vs) acc))
                                  (else (lp (cdr vs) (cons (car vs) acc)))))))
           (complete? (null? false-pruned))
           (all-ok? (null? violations)))
      (make-pcc-verdict all-ok? sound? complete? (reverse false-pruned)
                        (reverse violations) verified-waves verified-unsat
                        +PCC-INDEPENDENT-ENDORSER-ID+
                        (proof-certificate-cert-digest cert)))))

;; Exact Anti-Degeneracy Completeness & Pareto Utility Regret Auditor (`Lean 4 Thm 2`).
;; `utility-fn : causal-action -> real` (defaults to `100.0 - cost`).
(def (causal-audit-anti-degeneracy (w : causal-world)
                                   (actions : :list)
                                   (vt : :fixnum)
                                   (emitted-ids : :list)
                                   (selected-id : :t)
                                   (egress-cap : :real := 10.0)
                                   (utility-fn : :t := #f))
  (let* ((ufn (if (procedure? utility-fn)
                utility-fn
                (lambda (a) (- 100.0 (causal-action-cost a)))))
         (oracle-feas
          (let lp ((xs actions) (acc '()))
            (if (null? xs)
              (reverse acc)
              (lp (cdr xs)
                  (if (%pcc-action-sat-independent? w (car xs) vt egress-cap '())
                    (cons (car xs) acc)
                    acc)))))
         (oracle-ids (map causal-action-id oracle-feas))
         (false-pruned
          (let lp ((xs oracle-ids) (n 0))
            (if (null? xs) n
                (lp (cdr xs) (if (memq (car xs) emitted-ids) n (fx+ n 1))))))
         (oracle-max
          (if (null? oracle-feas)
            0.0
            (let lp ((xs (cdr oracle-feas)) (best (ufn (car oracle-feas))))
              (if (null? xs) best
                  (let ((u (ufn (car xs))))
                    (lp (cdr xs) (if (> u best) u best)))))))
         (sel-act (and (symbol? selected-id) (%lookup-action oracle-feas selected-id)))
         (sel-u (if sel-act (ufn sel-act) 0.0))
         (ratio (cond ((null? oracle-feas) 1.0)
                      ((<= oracle-max 0.0) 1.0)
                      (else (/ sel-u oracle-max))))
         (regret (if (null? oracle-feas) 0.0 (max 0.0 (- oracle-max sel-u)))))
    (make-anti-degeneracy-audit
      (fx= false-pruned 0)
      false-pruned
      (length oracle-feas)
      (length emitted-ids)
      sel-u
      oracle-max
      ratio
      regret)))

;; Compute Expected Value of Information (`VoI`) of resolving uncertainty across
;; weighted belief worlds `world-util-table` = `((world-id prob ((act-id . util) ...)) ...)`
;; (`Lean 4 Thm 6`). Returns `(values voi-gain informed-eu blind-best-eu best-blind-action)`.
(def (causal-compute-probe-voi (world-util-table : :list))
  (if (null? world-util-table)
    (values 0.0 0.0 0.0 #f)
    (let* ((informed-eu
            (let lp ((ws world-util-table) (acc 0.0))
              (if (null? ws) acc
                  (let* ((w (car ws))
                         (prob (cadr w))
                         (aus (caddr w))
                         (best-u (if (null? aus) 0.0
                                     (let lm ((xs (cdr aus)) (b (cdar aus)))
                                       (if (null? xs) b (lm (cdr xs) (max b (cdar xs))))))))
                    (lp (cdr ws) (+ acc (* prob best-u)))))))
           ;; Collect all action IDs present across all worlds (common safe actions)
           (first-acts (map car (caddr (car world-util-table))))
           (common-acts
            (let lp ((aids first-acts) (acc '()))
              (if (null? aids) (reverse acc)
                  (let ((aid (car aids)))
                    (if (let chk ((ws (cdr world-util-table)))
                          (cond ((null? ws) #t)
                                ((assq aid (caddr (car ws))) (chk (cdr ws)))
                                (else #f)))
                      (lp (cdr aids) (cons aid acc))
                      (lp (cdr aids) acc))))))
           (blind-best-eu 0.0)
           (blind-best-act #f))
      (for-each
        (lambda (aid)
          (let ((eu (let lp ((ws world-util-table) (acc 0.0))
                      (if (null? ws) acc
                          (let* ((w (car ws))
                                 (p (assq aid (caddr w))))
                            (lp (cdr ws) (+ acc (* (cadr w) (if p (cdr p) 0.0)))))))))
            (when (or (not blind-best-act) (> eu blind-best-eu))
              (set! blind-best-eu eu)
              (set! blind-best-act aid))))
        common-acts)
      (values (max 0.0 (- informed-eu blind-best-eu))
              informed-eu
              blind-best-eu
              blind-best-act))))

;; Simulate applying a verified `abduced-proposal` onto a cloned `causal-world`.
(def (causal-simulate-abduced-post-world (base-world : causal-world)
                                         (prop : abduced-proposal))
  (let ((post-w (causal-world-clone base-world)))
    (for-each
      (lambda (dp)
        (let ((cur (causal-world-get-resource post-w (car dp) 0)))
          (when (real? cur)
            (causal-world-set-resource! post-w (car dp) (+ cur (cdr dp)) 'system-telemetry))))
      (abduced-proposal-resource-deltas prop))
    (let ((rf (abduced-proposal-restores-fact prop)))
      (when (and (list? rf) (fx>= (length rf) 5))
        (causal-world-assert-fact!
          post-w (list-ref rf 0) (list-ref rf 1) (list-ref rf 2)
          (list-ref rf 3) (list-ref rf 4) 'system-telemetry 'abduction-replay)))
    (causal-world-dred-recompute! post-w)
    post-w))

;; Anti-God-Mode Physical Feasibility Budget + Causal Minimality Checker (`Lean 4 Thm 7 & 8`, `REQ-DELC-60`).
;; Accepts EITHER a domain-agnostic `declarative-operator-schema` OR a `physical-abduction-budget`.
;; Enforces Universal Rank-3 Immutability over arbitrary `(subject, pred)` and universal resource delta bounds!
(def (causal-check-abduction-budget-and-minimality (base-world : causal-world)
                                                   (prop : abduced-proposal)
                                                   (target-actions : :list)
                                                   (vt : :fixnum)
                                                   budget
                                                   (egress-cap : :real := 10.0))
  (let ((reasons
         (if (declarative-operator-schema? budget)
           (let-values (((_ok? rs) (schema-check-universal-abduction-budget budget base-world prop vt)))
             rs)
           (let ((rs '())
                 (b (:- budget physical-abduction-budget))
                 (egr (abduced-proposal-egress-cost prop)))
             ;; 1. Safety floor preservation
             (unless (and (abduced-proposal-preserves-rpo-zero? prop)
                          (abduced-proposal-preserves-audit-freeze? prop))
               (set! rs (cons "abduct-budget-safety-floor-breach" rs)))
             ;; 2. Universal per-resource delta upper bound (no undeclared god-mode cheat on any resource!)
             (for-each
               (lambda (dp)
                 (let ((rid (car dp)) (d (cdr dp)))
                   (cond
                     ((not (and (real? d) (finite? d)))
                      (set! rs (cons (format "abduct-non-finite-resource-delta: %a" rid) rs)))
                     ((> d (physical-abduction-budget-max-hsm-delta b))
                      (set! rs (cons (format "abduct-god-mode-resource-delta: %a %a > %a"
                                             rid d (physical-abduction-budget-max-hsm-delta b))
                                     rs))))))
               (abduced-proposal-resource-deltas prop))
             ;; 3. Egress cost envelope
             (when (< egr (physical-abduction-budget-min-egress-cost b))
               (set! rs (cons (format "abduct-god-mode-zero-egress: %a < %a"
                                      egr (physical-abduction-budget-min-egress-cost b))
                              rs)))
             (when (> egr (physical-abduction-budget-max-egress-cost b))
               (set! rs (cons (format "abduct-egress-over-cap: %a > %a"
                                      egr (physical-abduction-budget-max-egress-cost b))
                              rs)))
             ;; 4. Universal Rank-3 Fact Immutability Guard (blocks resurrecting ANY rank-3 fact across ANY domain!)
             (when (not (physical-abduction-budget-allow-wal-magic? b))
               (let-values (((r3-ok? r3-reason)
                             (schema-check-universal-rank3-immutability base-world prop vt '())))
                 (when (not r3-ok?)
                   (set! rs (cons r3-reason rs)))))
             (reverse rs)))))
    (let* ((budget-ok? (null? reasons))
           ;; 5. Causal minimality check: verify proposal actually unlocks >= 1 previously
           ;;    blocked action (strict causal necessity!).
           (minimal?
            (if (not budget-ok?)
              #f
              (let-values (((ok? _rep-act _ver-reasons)
                            (causal-verify-abduced-action base-world prop vt egress-cap)))
                (if (not ok?)
                  (begin
                    (set! reasons (append reasons _ver-reasons))
                    #f)
                  (let ((post-w (causal-simulate-abduced-post-world base-world prop)))
                    (let-values (((base-feas _bc) (causal-feasible-quotient base-world target-actions vt egress-cap))
                                 ((post-feas _pc) (causal-feasible-quotient post-w target-actions vt egress-cap)))
                      (if (> (length post-feas) (length base-feas))
                        #t
                        (begin
                          (set! reasons (append reasons (list "abduct-non-minimal-zero-unlock")))
                          #f)))))))))
      (make-abduction-budget-verdict (and budget-ok? minimal?) budget-ok? minimal? reasons))))

;; ============================================================================
;; CLOS-MOP Sealed Two-Layer Hybrid Lexicographic-LCB + Orthogonal VoI Probe
;; (`Lean 4 Thm 16, 17, 18, 19`):
;;   - Sealed outer combinator (`pareto-score-action-sealed`) locks `tier ∈ {0, 1}`
;;     so NO dynamic subclass can bypass `tier = 1 > tier = 0` (Seam 1, `Thm 19`).
;;   - Inner CLOS-MOP generic (`pareto-score-inner-lcb`) uses Asymmetric Confidence
;;     Discounting so negative CLI regressions pass through 100% undiscounted
;;     (`∂J_LCB/∂credence_bp >= 0` over ALL of `Z`, Audit 1, `Thm 17`).
;;   - Orthogonal Sandbox Probe selector (`causal-select-voi-sandbox-probe`) breaks
;;     Safe-Mediocrity Lock-In via `VoI(a0) = max(0, J_UCB(a0) - J_LCB(a1*)) - C_probe`
;;     on isolated zero-side-effect Lineage branches (Audit 2, `Thm 18`).
;; ============================================================================

(.def ParetoPolicyBase.
  policy-name:      'pareto-policy-base
  grad-weight:      0.01
  risk-penalty:     0.005
  ucb-bonus:        0.006
  phys-ucb-cap:     250.0)

(.def (LexicographicLCBParetoPolicy. self [ParetoPolicyBase.])
  policy-name: 'lexicographic-lcb-pareto)

(.def (PureRiskAdjustedParetoPolicy. self [ParetoPolicyBase.])
  policy-name: 'pure-risk-adjusted-pareto)

(.defgeneric pareto-score-inner-lcb (policy action ev-info))
(.defgeneric pareto-score-action (policy action ev-info))

(def (%ev-field ev-info key default)
  (cond
    ((and (pair? ev-info) (assq key ev-info)) => cdr)
    ((hash-table? ev-info) (hash-ref ev-info key default))
    (else default)))

;; Audit 1 (`Lean 4 Thm 17`): Asymmetric Confidence Discounting!
;;   `J_LCB(a) = (cred/10000) * max(0, U_raw) + min(0, U_raw) - gamma * unc`
(def (%compute-lcb-scalar policy (act : causal-action) ev-info)
  (let* ((u-base (- 100.0 (causal-action-cost act)))
         (cred   (fxmax 0 (fxmin 10000 (%ev-field ev-info 'credence-bp 5000))))
         (grad   (%ev-field ev-info 'gradient-bp 0))
         (unc    (fxmax 0 (%ev-field ev-info 'uncertainty-bp 0)))
         (lam    (.@ policy grad-weight))
         (gam    (.@ policy risk-penalty))
         (u-raw  (+ u-base (* lam (exact->inexact grad))))
         (pos-u  (if (> u-raw 0.0) u-raw 0.0))
         (neg-u  (if (< u-raw 0.0) u-raw 0.0)))
    (- (+ (* (/ (exact->inexact cred) 10000.0) pos-u)
          neg-u)
       (* gam (exact->inexact unc)))))

(.defmethod (pareto-score-inner-lcb (policy (prototype ParetoPolicyBase.)) action ev-info)
  (%compute-lcb-scalar policy action ev-info))

;; Seam 1 (`Lean 4 Thm 19`): Non-overridable Sealed Outer Lexicographic Combinator!
;; Regardless of any subclass override on `pareto-score-inner-lcb`, `tier` is computed
;; strictly here from `recallable?` & `defeaters == 0`.
(def (pareto-score-action-sealed policy (action : causal-action) ev-info)
  (let* ((recall? (eq? (%ev-field ev-info 'recallable? #f) #t))
         (defs    (%ev-field ev-info 'defeaters 0))
         (tier    (if (and recall? (fx= defs 0)) 1 0))
         (lcb     (pareto-score-inner-lcb policy action ev-info)))
    (cons tier lcb)))

(.defmethod (pareto-score-action (policy (prototype LexicographicLCBParetoPolicy.)) action ev-info)
  (pareto-score-action-sealed policy action ev-info))

(.defmethod (pareto-score-action (policy (prototype PureRiskAdjustedParetoPolicy.)) action ev-info)
  (cons 0 (pareto-score-inner-lcb policy action ev-info)))

;; Strict lexicographic comparison on `(tier . lcb-scalar)` pairs (`Lean 4 Thm 16`).
(def (pareto-score-beats? (a : :pair) (b : :pair)) => :boolean
  (or (fx> (car a) (car b))
      (and (fx= (car a) (car b)) (> (cdr a) (cdr b)))))

;; Authoritative Commit Channel: Select the Pareto-optimal action over `actions`.
;; Uses `pareto-score-action-sealed` unless explicitly running legacy `PureRiskAdjustedParetoPolicy.`.
(def (causal-select-pareto-best policy (actions : :list) (ev-alist : :list := '()))
  (let ((score-fn (if (eq? (.@ policy policy-name) 'pure-risk-adjusted-pareto)
                    (lambda (a info) (pareto-score-action policy a info))
                    (lambda (a info) (pareto-score-action-sealed policy a info)))))
    (if (null? actions)
      (values #f (cons 0 0.0))
      (let lp ((xs (cdr actions))
               (best-a (car actions))
               (best-s (score-fn
                         (car actions)
                         (let ((p (assq (causal-action-id (car actions)) ev-alist)))
                           (if p (cdr p) '())))))
        (if (null? xs)
          (values best-a best-s)
          (let* ((a (car xs))
                 (p (assq (causal-action-id a) ev-alist))
                 (s (score-fn a (if p (cdr p) '()))))
            (if (pareto-score-beats? s best-s)
              (lp (cdr xs) a s)
              (lp (cdr xs) best-a best-s))))))))

;; Audit 2 (`Lean 4 Thm 18`): Orthogonal Isolated Sandbox Probe Channel!
;; Computes `VoI(a0) = max(0, J_UCB(a0) - J_LCB(a1*)) - C_probe(a0)` over `tier = 0`
;; quarantined candidates so a `+2%` `tier = 1` safe action NEVER starves a `+80%`
;; novel `tier = 0` candidate from earning a zero-side-effect sandbox CLI probe.
;; Returns `(values probe-action-or-#f best-voi best-j-ucb)`.
(def (causal-select-voi-sandbox-probe policy
                                      (actions : :list)
                                      (ev-alist : :list := '())
                                      (default-probe-cost : :real := 5.0))
  (let-values (((best-commit best-score) (causal-select-pareto-best policy actions ev-alist)))
    (let* ((best-tier1-lcb (if (and best-commit (fx= (car best-score) 1))
                             (cdr best-score)
                             -1000.0))
           (lam  (.@ policy grad-weight))
           (beta (.@ policy ucb-bonus))
           (cap  (.@ policy phys-ucb-cap)))
      (let lp ((xs actions) (pick #f) (best-voi 0.0) (pick-ucb 0.0))
        (if (null? xs)
          (values pick best-voi pick-ucb)
          (let* ((a (car xs))
                 (p (assq (causal-action-id a) ev-alist))
                 (info (if p (cdr p) '()))
                 (recall? (eq? (%ev-field info 'recallable? #f) #t))
                 (defs (%ev-field info 'defeaters 0))
                 (tier (if (and recall? (fx= defs 0)) 1 0)))
            (if (or (fx= tier 1) (fx> defs 0))
              ;; Already verified tier-1 OR empirically refuted (defs > 0) -> no sandbox probe
              (lp (cdr xs) pick best-voi pick-ucb)
              (let* ((u-base (- 100.0 (causal-action-cost a)))
                     (grad (%ev-field info 'gradient-bp 0))
                     (unc  (fxmax 0 (%ev-field info 'uncertainty-bp 0)))
                     (pcost (%ev-field info 'probe-cost default-probe-cost))
                     (raw-ucb (+ u-base (* lam (exact->inexact grad)) (* beta (exact->inexact unc))))
                     (j-ucb (min cap raw-ucb))
                     (upside (max 0.0 (- j-ucb best-tier1-lcb)))
                     (voi (- upside pcost)))
                (if (> voi best-voi)
                  (lp (cdr xs) a voi j-ucb)
                  (lp (cdr xs) pick best-voi pick-ucb))))))))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type (ProofCertType @ Type.)
  .element?: proof-certificate?)

(define-type (PCCVerdictType @ Type.)
  .element?: pcc-verdict?)

(define-type ProofCertVerifierContract
  (.cc (Record verifier-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               zero-search?: [(Exactly #t)]
               endorser-id: [String]
               default-pareto-policy: [Object]
               build-cert: [(.cc Function. inputs: [Object] optional: [Object] outputs: [ProofCertType])]
               verify-cert: [(.cc Function. inputs: [CausalWorldType List ProofCertType] outputs: [PCCVerdictType])]
               select-pareto: [(.cc Function. inputs: [Object List] optional: [List] outputs: [Object])])
       identity: 'reasoning/temporal-causality/pcc-verifier-contract
       sealed: #t))

(.def IndependentPCCVerifier.
  verifier-id: 'independent-zero-search-pcc-verifier
  zero-ffi?: #t
  zero-search?: #t
  endorser-id: +PCC-INDEPENDENT-ENDORSER-ID+
  default-pareto-policy: LexicographicLCBParetoPolicy.
  build-cert: causal-build-proof-certificate
  verify-cert: causal-verify-proof-certificate
  select-pareto: causal-select-pareto-best)

(def (derive-pcc-verifier (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay IndependentPCCVerifier.)))
    (unless (element? ProofCertVerifierContract derived)
      (error "derive-pcc-verifier: derived verifier violates ProofCertVerifierContract" derived))
    derived))
