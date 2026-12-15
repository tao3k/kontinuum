;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Live Self-Evolution Closed-Loop Engine
;;; (`reasoning/evolution/self-evolution-loop.ss`, ADR-0074).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP coupling):
;;;   Open, extensible closed-loop strategy evolution with zero hardcoded
;;;   cadence count, zero hardcoded lane count, zero hardcoded mutator set,
;;;   and composable domain safety/regression guards:
;;;     1. Pluggable `EvolutionMutatorProto.` prototypes synthesize candidate
;;;        mutations over arbitrary N-lane `lane-weights` maps & open `extra-metrics`.
;;;     2. Enforces Lean 4 Theorems 25 & 29 (`0-ULP`, N-lane weight sum `<= 100`,
;;;        `cooldown >= min-cooldown`, `reserve >= min-host-reserve`) & Pareto
;;;        frontier selection with anti-oscillation taboo filtering.
;;;     3. Enforces Lean 4 Theorems 26 & 30 post-promotion watchdog: core invariants
;;;        (`0-ULP`, `pressure < 2`, `tok/s >= baseline`) conjoined with ANY number
;;;        of registered `RegressionGuardProto.` guards; any breach rolls back
;;;        fail-closed to `previous-incumbent` and taboos the failed strategy.
;;;     4. Async background fan-out daemon + durable `:std/encoding/json` N-lane
;;;        lineage persistence & cross-restart/cross-machine fail-closed warm-start
;;;        recovery (`self-evolution-restore-lineage!`, Lean 4 Theorem 28).

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :std/encoding/json
        :std/error
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/std/ops/completion-gate
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-governor
                 evolve-policy-safe
                 policy-within-envelope?
                 make-default-sealed-policy)
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!))

(export (struct-out overclock-telemetry-window)
        (struct-out self-evolution-step-result)
        EvolutionMutatorProto.
        RegressionGuardProto.
        ZipfAmxMutator.
        ThrashDampenMutator.
        HostGuardMutator.
        BalancedPrefixMutator.
        default-evolution-mutators
        self-evolution-controller
        self-evolution-controller?
        new-self-evolution-controller
        self-evolution-register-mutator!
        self-evolution-register-guard!
        synthesize-evolution-candidates
        self-evolution-step!
        self-evolution-controller-snapshot
        self-evolution-save-lineage!
        self-evolution-load-lineage
        self-evolution-restore-lineage!
        self-evolution-daemon
        self-evolution-daemon?
        start-self-evolution-daemon!
        trigger-self-evolution-tick!
        stop-self-evolution-daemon!
        self-evolution-evolve-epistemic-policy self-evolution-loop-fault-count reset-self-evolution-loop-fault-count!)

(def *self-evolution-loop-fault-count* (make-atomic-fxbox 0))
(def (self-evolution-loop-fault-count) => :fixnum (atomic-fxbox-ref *self-evolution-loop-fault-count* (memory-order acquire)))
(def (reset-self-evolution-loop-fault-count!) => :void (atomic-fxbox-set! *self-evolution-loop-fault-count* 0 (memory-order release)) (void))
(def (%self-evolution-loop-record-fault! _e) (atomic-fxbox-fetch-add! *self-evolution-loop-fault-count* 1 (memory-order relaxed)) (void)) (def (%self-evolution-loop-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *self-evolution-loop-fault-count* 1 (memory-order relaxed)) #f)

(def %evo-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct overclock-telemetry-window
  ((tok-s                  : :integer)
   (hot-pool-dispatch-hits : :integer)
   (hot-pool-evictions     : :integer)
   (lazy-loads             : :integer)
   (hysteresis-skips       : :integer)
   (oc-shed-events         : :integer)
   (host-avail-bytes       : :integer)
   (host-pressure-level    : :fixnum)
   (ulp0-clean?            : :boolean))
  final: #t
  id: tao3k/kontinuum#overclock-telemetry-window)

(defstruct self-evolution-step-result
  ((generation      : :fixnum)
   (action          : :symbol)   ;; 'pareto-promoted | 'promotion-confirmed | 'regression-rollback | 'keep-incumbent | 'fail-closed-rollback
   (active-name     : :symbol)
   active-strategy
   (promoted?       : :boolean)
   (rolled-back?    : :boolean)
   (rejected-unsafe : :fixnum)
   (synthesized-n   : :fixnum)
   (taboo-count     : :fixnum))
  final: #t
  id: tao3k/kontinuum#self-evolution-step-result)

;;; =========================================================================
;;; Open Pluggable Mutator & Regression-Guard Prototypes
;;; =========================================================================

(.def (EvolutionMutatorProto. self [])
  name: 'noop-mutator
  ;; Signature: `(incumbent win min-reserve min-cooldown extra-metrics add-candidate!)`
  ;; where `(add-candidate! name lane-weights-alist new-cd new-res pred-tok-s pred-host-avail)`
  .propose:
    (lambda (inc win min-res min-cd extra-metrics add!) (void)))

(.def (RegressionGuardProto. self [])
  name: 'noop-guard
  ;; Signature: `(win baseline-tok-s extra-metrics) -> boolean` (`#f` forces fail-closed rollback)
  .allow?:
    (lambda (win baseline-tok-s extra-metrics) #t))

(.def (ZipfAmxMutator. self [EvolutionMutatorProto.])
  name: 'zipf-amx-boost
  .propose:
    (lambda (inc win min-res min-cd _extra add!)
      (let ((pr (overclock-telemetry-window-host-pressure-level win)))
        (when (and (fx= pr 0)
                   (or (> (overclock-telemetry-window-hot-pool-dispatch-hits win) 0)
                       (> (overclock-telemetry-window-hot-pool-evictions win) 0)))
          (let* ((lw     (adjust-named-lane-weight (strategy-lane-weights inc) 'amx-pretrans 20))
                 (cd     (max min-cd (:- (.@ inc cooldown-epochs) :fixnum)))
                 (res    (max min-res (:- (.@ inc host-reserve-bytes) :integer)))
                 (base-t (max 1 (overclock-telemetry-window-tok-s win)))
                 (ha     (overclock-telemetry-window-host-avail-bytes win)))
            (add! 'auto-zipf-amx-boost lw cd res (+ base-t 18) ha))))))

(.def (ThrashDampenMutator. self [EvolutionMutatorProto.])
  name: 'thrash-dampen
  .propose:
    (lambda (inc win min-res min-cd _extra add!)
      (let ((pr (overclock-telemetry-window-host-pressure-level win)))
        (when (and (fx= pr 0)
                   (or (> (overclock-telemetry-window-hysteresis-skips win) 0)
                       (> (overclock-telemetry-window-lazy-loads win) 3)))
          (let* ((lw     (adjust-named-lane-weight (strategy-lane-weights inc) 'lookahead-ring 15))
                 (cd     (+ (max min-cd (:- (.@ inc cooldown-epochs) :fixnum)) 2))
                 (res    (max min-res (:- (.@ inc host-reserve-bytes) :integer)))
                 (base-t (max 1 (overclock-telemetry-window-tok-s win)))
                 (ha     (overclock-telemetry-window-host-avail-bytes win)))
            (add! 'auto-thrash-dampen lw cd res (+ base-t 14) ha))))))

(.def (HostGuardMutator. self [EvolutionMutatorProto.])
  name: 'host-guard
  .propose:
    (lambda (inc win min-res min-cd _extra add!)
      (let ((pr (overclock-telemetry-window-host-pressure-level win)))
        (when (or (> (overclock-telemetry-window-oc-shed-events win) 0) (fx>= pr 1))
          (let* ((lw1    (adjust-named-lane-weight (strategy-lane-weights inc) 'amx-pretrans -10))
                 (lw2    (adjust-named-lane-weight lw1 'cow-prefix 10))
                 (cd     (+ (max min-cd (:- (.@ inc cooldown-epochs) :fixnum)) 1))
                 (res    (max min-res (:- (.@ inc host-reserve-bytes) :integer)))
                 (nres   (+ res (max (* 512 1048576) (quotient res 4))))
                 (base-t (max 1 (overclock-telemetry-window-tok-s win)))
                 (ha     (overclock-telemetry-window-host-avail-bytes win)))
            (add! 'auto-host-guard lw2 cd nres (+ base-t 6) (+ ha (* 512 1048576))))))))

(.def (BalancedPrefixMutator. self [EvolutionMutatorProto.])
  name: 'balanced-prefix-boost
  .propose:
    (lambda (inc win min-res min-cd _extra add!)
      (let ((pr (overclock-telemetry-window-host-pressure-level win))
            (ha (overclock-telemetry-window-host-avail-bytes win)))
        (when (and (fx= pr 0) (> ha (* 2 min-res)))
          (let* ((lw1    (adjust-named-lane-weight (strategy-lane-weights inc) 'spec-tree 8))
                 (lw2    (adjust-named-lane-weight lw1 'cow-prefix 12))
                 (cd     (max min-cd (:- (.@ inc cooldown-epochs) :fixnum)))
                 (res    (max min-res (:- (.@ inc host-reserve-bytes) :integer)))
                 (base-t (max 1 (overclock-telemetry-window-tok-s win))))
            (add! 'auto-prefix-spec-boost lw2 cd res (+ base-t 10) ha))))))

(def default-evolution-mutators
  (list ZipfAmxMutator. ThrashDampenMutator. HostGuardMutator. BalancedPrefixMutator.))

;;; =========================================================================
;;; Controller & Composable Mutator/Guard Registry
;;; =========================================================================

(defstruct self-evolution-controller
  ((mu                 : :object)
   (incumbent-b        : :t)      ;; atomic-box
   (prev-incumbent-b   : :t)      ;; atomic-box
   (pending-verify-b   : :t)      ;; atomic-box
   (baseline-tok-s-b   : :t)      ;; atomic-fxbox
   (generation-b       : :t)      ;; atomic-fxbox
   (promotions-b       : :t)      ;; atomic-fxbox
   (rollbacks-b        : :t)      ;; atomic-fxbox
   (rejected-unsafe-b  : :t)      ;; atomic-fxbox
   (min-host-reserve   : :integer)
   (min-cooldown       : :fixnum)
   (taboo-tbl          : :t)      ;; hash-table-eq: strategy-name -> (expiry-gen . strikes)
   (lineage-b          : :t)      ;; atomic-box of JSON-ready generation hash records
   (mutators-b         : :t)      ;; atomic-box of `EvolutionMutatorProto.`
   (guards-b           : :t)      ;; atomic-box of `RegressionGuardProto.`
   (utility-tbl        : :t)      ;; hash-table-eq: strategy-name -> latest empirical utility [50..200]
   (content-utility-tbl : :t)     ;; hash-table: "name|weights-key" -> exact content empirical utility
   (evidence-tbl       : :t)      ;; hash-table-eq: strategy-name -> confirmed/evaluated sample count
   (taboo-base-ttl     : :fixnum) ;; exponential-backoff base TTL in generations (0 = permanent)
   (taboo-max-ttl      : :fixnum) ;; exponential-backoff cap in generations
   (utility-alpha-x100 : :fixnum) ;; integer EMA weight for empirical utility updates
   (content-addressed? : :boolean));; #t = isolate taboo/utility by `(name, canonical-lane-weights-key)`
  final: #t)

(def (new-self-evolution-controller (initial-strat OverclockStrategyCandidate.)
                                    (min-host-reserve : :integer := (* 4 1024 1048576))
                                    (min-cooldown : :fixnum := 1)
                                    (mutators : :list := default-evolution-mutators)
                                    (guards : :list := '())
                                    (taboo-base-ttl : :fixnum := 4)
                                    (taboo-max-ttl : :fixnum := 64)
                                    (utility-alpha-x100 : :fixnum := 40)
                                    (content-addressed? : :boolean := #f))
  => self-evolution-controller
  (make-self-evolution-controller
    (make-completion-fifo-gate 'kont-self-evo-ctrl)
    (make-atomic-box initial-strat)
    (make-atomic-box initial-strat)
    (make-atomic-box #f)
    (make-atomic-fxbox (:- (.@ initial-strat predicted-tok-s) :integer))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (if (> min-host-reserve 0) min-host-reserve 0)
    (if (fx> min-cooldown 1) min-cooldown 1)
    (make-hash-table-eq)
    (make-atomic-box '())
    (make-atomic-box mutators)
    (make-atomic-box guards)
    (make-hash-table-eq)
    (make-hash-table)
    (make-hash-table-eq)
    (if (fx>= taboo-base-ttl 0) taboo-base-ttl 0)
    (if (fx> taboo-max-ttl 0) taboo-max-ttl 64)
    (max 0 (min 100 utility-alpha-x100))
    (and content-addressed? #t)))

(def (self-evolution-register-mutator! (ctrl : self-evolution-controller) mutator) => :void
  (with-completion-fifo-gate (self-evolution-controller-mu ctrl)
    (atomic-box-set! (self-evolution-controller-mutators-b ctrl)
                     (append (atomic-box-ref (self-evolution-controller-mutators-b ctrl) (memory-order acquire)) (list mutator))
                     (memory-order release)))
  (void))

(def (self-evolution-register-guard! (ctrl : self-evolution-controller) guard) => :void
  (with-completion-fifo-gate (self-evolution-controller-mu ctrl)
    (atomic-box-set! (self-evolution-controller-guards-b ctrl)
                     (append (atomic-box-ref (self-evolution-controller-guards-b ctrl) (memory-order acquire)) (list guard))
                     (memory-order release)))
  (void))

(def (%lane-get (lw : :list) (k : :symbol) (defv : :fixnum)) => :fixnum
  (let ((p (assq k lw)))
    (if (and p (fixnum? (cdr p))) (:- (cdr p) :fixnum) defv)))

(def (%strategy-valid? cand (min-reserve : :integer) (min-cooldown : :fixnum)) => :boolean
  (let ((lw  (strategy-lane-weights cand))
        (cd  (:- (.@ cand cooldown-epochs) :fixnum))
        (res (:- (.@ cand host-reserve-bytes) :integer))
        (ha  (:- (.@ cand predicted-host-avail-bytes) :integer))
        (ok  (:- (.@ cand ulp0-clean?) :boolean)))
    (and ok
         (lane-weights-valid? lw)
         (>= cd min-cooldown)
         (>= res min-reserve)
         (>= ha min-reserve))))

(def (%taboo-entry-active? entry (cur-gen : :fixnum)) => :boolean
  (cond
   ((not entry) #f)
   ((pair? entry)
    (let ((exp (:- (car entry) :fixnum)))
      (or (fx<= exp 0) (fx< cur-gen exp))))
   (else #t)))

(def (%content-key (nm : :symbol) (lw : :list)) => :string
  (string-append (symbol->string nm) "|" (canonical-lane-weights-key lw)))

;; Content-addressed taboo predicate (`FederatedConsensusAndAdaptiveCadence.lean` Thm 9):
;; blocks exact `(name, canonical-lane-weights-key)` re-selection while allowing distinct
;; content vectors sharing the same rule name to be explored freely!
(def (%taboo-active? taboo-tbl (nm : :symbol) (cur-gen : :fixnum := 0) (lw #f)) => :boolean
  (if (not (hash-table? taboo-tbl))
    #f
    (let ((v (hash-get taboo-tbl nm)))
      (cond
       ((not v) #f)
       ((hash-table? v)
        (cond
         ((%taboo-entry-active? (hash-get v "*") cur-gen) #t)
         ((pair? lw)
          (%taboo-entry-active? (hash-get v (canonical-lane-weights-key lw)) cur-gen))
         (else
          (let lp ((vals (hash-values v)))
            (cond
             ((null? vals) #f)
             ((%taboo-entry-active? (car vals) cur-gen) #t)
             (else (lp (cdr vals))))))))
       (else (%taboo-entry-active? v cur-gen))))))

(def (%active-taboo-names taboo-tbl (cur-gen : :fixnum)) => :list
  (filter (lambda (nm) (%taboo-active? taboo-tbl nm cur-gen))
          (hash-keys taboo-tbl)))

(def (%record-taboo-strike! (ctrl : self-evolution-controller)
                            (nm : :symbol)
                            (gen : :fixnum)
                            (lw #f))
  => :void
  (let* ((tbl     (self-evolution-controller-taboo-tbl ctrl))
         (sub     (let ((cur (hash-get tbl nm)))
                    (if (hash-table? cur)
                      cur
                      (let ((h (make-hash-table)))
                        (hash-put! tbl nm h)
                        h))))
         (ck      (if (and (self-evolution-controller-content-addressed? ctrl) (pair? lw))
                    (canonical-lane-weights-key lw)
                    "*"))
         (old     (hash-get sub ck))
         (prev-st (if (pair? old) (:- (cdr old) :fixnum) 0))
         (strikes (fx+ prev-st 1))
         (ttl     (compute-taboo-backoff-gens
                    (self-evolution-controller-taboo-base-ttl ctrl)
                    strikes
                    (self-evolution-controller-taboo-max-ttl ctrl)))
         (expiry  (if (fx<= ttl 0) 0 (fx+ gen ttl))))
    (hash-put! sub ck (cons expiry strikes))
    (void)))

(def (%record-empirical-utility! (ctrl : self-evolution-controller)
                                 (nm : :symbol)
                                 (obs-tok : :integer)
                                 (base-tok : :integer)
                                 (lw #f))
  => :integer
  (let* ((utbl  (self-evolution-controller-utility-tbl ctrl))
         (cutbl (self-evolution-controller-content-utility-tbl ctrl))
         (etbl  (self-evolution-controller-evidence-tbl ctrl))
         (ck    (and (pair? lw) (%content-key nm lw)))
         (prev  (or (and ck (hash-get cutbl ck))
                    (and (not ck) (hash-get utbl nm))
                    100))
         (cnt   (or (hash-get etbl nm) 0))
         (nxt   (update-empirical-utility-x100
                  (:- prev :integer) obs-tok base-tok
                  (self-evolution-controller-utility-alpha-x100 ctrl))))
    (hash-put! utbl nm nxt)
    (when ck (hash-put! cutbl ck nxt))
    (hash-put! etbl nm (+ (:- cnt :integer) 1))
    nxt))

;; Invoke all registered `EvolutionMutatorProto.` prototypes to synthesize candidate
;; strategies over arbitrary N-lane weights and open `extra-metrics` (content-taboo-filtered).
(def (synthesize-evolution-candidates incumbent
                                      (win : overclock-telemetry-window)
                                      (min-reserve : :integer)
                                      (min-cooldown : :fixnum)
                                      (taboo-tbl #f)
                                      (mutators : :list := default-evolution-mutators)
                                      (extra-metrics #f)
                                      (current-gen : :fixnum := 0))
  => :list
  (let* ((ok?   (overclock-telemetry-window-ulp0-clean? win))
         (cands '())
         (add!
          (lambda (nm raw-lw new-cd new-res pred-t pred-ha)
            (let ((nlw (if (and (lane-weights-valid? raw-lw)
                                (= (apply + (map cdr raw-lw)) 100))
                         raw-lw
                         (normalize-named-lane-weights raw-lw))))
              (unless (%taboo-active? taboo-tbl nm current-gen nlw)
                (set! cands
                  (cons (.mix (.o name: nm
                                  lane-weights: nlw
                                  amx-pretrans-pct: (%lane-get nlw 'amx-pretrans 0)
                                  spec-tree-pct: (%lane-get nlw 'spec-tree 0)
                                  cow-prefix-pct: (%lane-get nlw 'cow-prefix 0)
                                  lookahead-ring-pct: (%lane-get nlw 'lookahead-ring 0)
                                  cooldown-epochs: (max min-cooldown new-cd)
                                  host-reserve-bytes: (max min-reserve new-res)
                                  predicted-tok-s: pred-t
                                  predicted-host-avail-bytes: pred-ha
                                  ulp0-clean?: ok?)
                              incumbent)
                        cands)))))))
    (for-each
      (lambda (m)
        (.call m .propose incumbent win min-reserve min-cooldown extra-metrics add!))
      mutators)
    (reverse cands)))

(def (%append-lineage! (ctrl : self-evolution-controller) (gen : :fixnum)
                       (action : :symbol) strat (win : overclock-telemetry-window))
  (let ((rec (hash ("generation"             gen)
                   ("action"                 (symbol->string action))
                   ("active_strategy"        (strategy->json-hash strat))
                   ("obs_tok_s"              (overclock-telemetry-window-tok-s win))
                   ("obs_dispatch_hits"      (overclock-telemetry-window-hot-pool-dispatch-hits win))
                   ("obs_host_pressure"      (overclock-telemetry-window-host-pressure-level win))
                   ("obs_ulp0_clean"         (overclock-telemetry-window-ulp0-clean? win)))))
    (atomic-box-set! (self-evolution-controller-lineage-b ctrl)
                     (cons rec (atomic-box-ref (self-evolution-controller-lineage-b ctrl) (memory-order acquire)))
                     (memory-order release))))

(def (%all-guards-pass? (guards : :list) (win : overclock-telemetry-window)
                        (base-tok : :integer) extra-metrics)
  => :boolean
  (if (let lp ((gs guards))
        (cond
         ((null? gs) #t)
         ((not (.call (car gs) .allow? win base-tok extra-metrics)) #f)
         (else (lp (cdr gs)))))
    #t
    #f))

;; Execute one atomic Self-Evolution Closed-Loop step:
;;   Phase A: Post-promotion watchdog (core Lean Thm 26 + pluggable guards Lean Thm 30).
;;   Phase B: Pluggable mutators + N-lane Pareto selection (Lean Thms 25 & 29) + live actuation.
(def (self-evolution-step! (ctrl : self-evolution-controller)
                           (win : overclock-telemetry-window)
                           (extra-candidates : :list := '())
                           (apply-fn! #f)
                           (extra-metrics #f))
  => self-evolution-step-result
  ;; Hoist user apply-fn! strictly outside ctrl.mu (flat depth-one locking).
  (let-values (((res apply-target)
                (with-completion-fifo-gate (self-evolution-controller-mu ctrl)
                  (let* ((inc      (atomic-box-ref (self-evolution-controller-incumbent-b ctrl) (memory-order acquire)))
                         (prev     (atomic-box-ref (self-evolution-controller-prev-incumbent-b ctrl) (memory-order acquire)))
                         (pending? (atomic-box-ref (self-evolution-controller-pending-verify-b ctrl) (memory-order acquire)))
                         (base-tok (:- (atomic-fxbox-ref (self-evolution-controller-baseline-tok-s-b ctrl) (memory-order acquire)) :integer))
                         (muts     (atomic-box-ref (self-evolution-controller-mutators-b ctrl) (memory-order acquire)))
                         (guards   (atomic-box-ref (self-evolution-controller-guards-b ctrl) (memory-order acquire)))
                         (obs-tok  (overclock-telemetry-window-tok-s win))
                         (obs-pr   (overclock-telemetry-window-host-pressure-level win))
                         (obs-ulp? (overclock-telemetry-window-ulp0-clean? win))
                         (taboo    (self-evolution-controller-taboo-tbl ctrl))
                         (utbl     (self-evolution-controller-utility-tbl ctrl))
                         (cutbl    (self-evolution-controller-content-utility-tbl ctrl))
                         (caddr?   (self-evolution-controller-content-addressed? ctrl))
                         (cur-gen  (atomic-fxbox-ref (self-evolution-controller-generation-b ctrl) (memory-order acquire)))
                         (min-res  (self-evolution-controller-min-host-reserve ctrl))
                         (min-cd   (self-evolution-controller-min-cooldown ctrl))
                         (guards-ok? (%all-guards-pass? guards win base-tok extra-metrics)))
                    (cond
                     ;; Post-promotion guard breach -> fail-closed rollback + content-addressed taboo
                     ((and pending? (or (not obs-ulp?) (fx>= obs-pr 2) (< obs-tok base-tok) (not guards-ok?)))
                      (let* ((failed-name (:- (.@ inc name) :symbol))
                             (failed-lw   (strategy-lane-weights inc))
                             (gen (fx+ 1 (atomic-fxbox-fetch-add!
                                           (self-evolution-controller-generation-b ctrl) 1 (memory-order acquire-release)))))
                        (%record-taboo-strike! ctrl failed-name gen failed-lw)
                        (%record-empirical-utility! ctrl failed-name obs-tok base-tok failed-lw)
                        (atomic-box-set! (self-evolution-controller-incumbent-b ctrl) prev (memory-order release))
                        (atomic-box-set! (self-evolution-controller-pending-verify-b ctrl) #f (memory-order release))
                        (atomic-fxbox-fetch-add! (self-evolution-controller-rollbacks-b ctrl) 1 (memory-order relaxed))
                        (%append-lineage! ctrl gen 'regression-rollback prev win)
                        (values
                          (make-self-evolution-step-result
                            gen 'regression-rollback (:- (.@ prev name) :symbol) prev #f #t 0 0
                            (length (%active-taboo-names taboo gen)))
                          prev)))
                     ;; Post-promotion window healthy -> confirm baseline & credit utility
                     (pending?
                      (let* ((inc-name (:- (.@ inc name) :symbol))
                             (inc-lw   (strategy-lane-weights inc))
                             (gen (fx+ 1 (atomic-fxbox-fetch-add!
                                           (self-evolution-controller-generation-b ctrl) 1 (memory-order acquire-release)))))
                        (%record-empirical-utility! ctrl inc-name obs-tok base-tok inc-lw)
                        (atomic-fxbox-set! (self-evolution-controller-baseline-tok-s-b ctrl) obs-tok (memory-order release))
                        (atomic-box-set! (self-evolution-controller-pending-verify-b ctrl) #f (memory-order release))
                        (%append-lineage! ctrl gen 'promotion-confirmed inc win)
                        (values
                          (make-self-evolution-step-result
                            gen 'promotion-confirmed inc-name inc #f #f 0 0
                            (length (%active-taboo-names taboo gen)))
                          #f)))
                     ;; Synthesize via pluggable mutators + calibrated N-lane Pareto select
                     (else
                      (let* ((synth  (synthesize-evolution-candidates inc win min-res min-cd taboo muts extra-metrics cur-gen))
                             (all    (append synth extra-candidates))
                             (elig   '())
                             (rej    0))
                        (for-each
                          (lambda (c)
                            (let ((nm (:- (.@ c name) :symbol))
                                  (clw (strategy-lane-weights c)))
                              (cond
                               ((%taboo-active? taboo nm cur-gen clw) (void))
                               ((%strategy-valid? c min-res min-cd)
                                (let* ((u  (if caddr?
                                             (or (hash-get cutbl (%content-key nm clw))
                                                 (and (not (hash-key? taboo nm)) (hash-get utbl nm)))
                                             (hash-get utbl nm)))
                                       (cc (if (and (integer? u) (not (= u 100)))
                                             (.mix (.o predicted-tok-s:
                                                       (calibrate-predicted-tok-s
                                                         (:- (.@ c predicted-tok-s) :integer)
                                                         (:- u :integer)))
                                                   c)
                                             c)))
                                  (set! elig (cons cc elig))))
                               (else (set! rej (fx+ rej 1))))))
                          all)
                        (when (fx> rej 0)
                          (atomic-fxbox-fetch-add! (self-evolution-controller-rejected-unsafe-b ctrl)
                                                   rej (memory-order relaxed)))
                        (let* ((eval-inc (.mix (.o predicted-tok-s: obs-tok
                                                   predicted-host-avail-bytes:
                                                   (overclock-telemetry-window-host-avail-bytes win))
                                               inc))
                               (dec      (evolve-overclock-strategy eval-inc (reverse elig) min-res))
                               (gen      (fx+ 1 (atomic-fxbox-fetch-add!
                                                  (self-evolution-controller-generation-b ctrl) 1 (memory-order acquire-release)))))
                          (if (evolution-pareto-decision-promoted? dec)
                            (let ((winner (evolution-pareto-decision-selected-strategy dec)))
                              (atomic-box-set! (self-evolution-controller-prev-incumbent-b ctrl) inc (memory-order release))
                              (atomic-box-set! (self-evolution-controller-incumbent-b ctrl) winner (memory-order release))
                              (atomic-fxbox-set! (self-evolution-controller-baseline-tok-s-b ctrl) obs-tok (memory-order release))
                              (atomic-box-set! (self-evolution-controller-pending-verify-b ctrl) #t (memory-order release))
                              (atomic-fxbox-fetch-add! (self-evolution-controller-promotions-b ctrl) 1 (memory-order relaxed))
                              (%append-lineage! ctrl gen 'pareto-promoted winner win)
                              (values
                                (make-self-evolution-step-result
                                  gen 'pareto-promoted (:- (.@ winner name) :symbol) winner #t #f
                                  rej (length synth) (length (%active-taboo-names taboo gen)))
                                winner))
                            (let ((act (evolution-pareto-decision-reason dec)))
                              (atomic-fxbox-set! (self-evolution-controller-baseline-tok-s-b ctrl) obs-tok (memory-order release))
                              (%append-lineage! ctrl gen act inc win)
                              (values
                                (make-self-evolution-step-result
                                  gen act (:- (.@ inc name) :symbol) inc #f #f
                                  rej (length synth) (length (%active-taboo-names taboo gen)))
                                #f)))))))))))
    (when (and apply-target (procedure? apply-fn!))
      (apply-fn! apply-target))
    res))

(def +evo-lineage-max-file-bytes+ 16777216) ;; 16 MiB fail-closed read ceiling
(def %evo-loop-atomic-seq (make-atomic-fxbox 0))

(def (%evo-lstat-info (path : :string))
  (with-catch %self-evolution-loop-record-fault-false! (lambda () (host-storage-file-info path #f))))

(def (self-evolution-controller-snapshot (ctrl : self-evolution-controller))
  (with-completion-fifo-gate (self-evolution-controller-mu ctrl)
    (let* ((gen   (atomic-fxbox-ref (self-evolution-controller-generation-b ctrl) (memory-order acquire)))
           (inc   (atomic-box-ref (self-evolution-controller-incumbent-b ctrl) (memory-order acquire)))
           (prev  (atomic-box-ref (self-evolution-controller-prev-incumbent-b ctrl) (memory-order acquire)))
           (act-t (%active-taboo-names (self-evolution-controller-taboo-tbl ctrl) gen))
           (taboo (map symbol->string act-t))
           (utbl  (self-evolution-controller-utility-tbl ctrl))
           (etbl  (self-evolution-controller-evidence-tbl ctrl))
           (uhash (let ((h (make-hash-table)))
                    (for-each (lambda (k) (hash-put! h (symbol->string k) (hash-get utbl k)))
                              (hash-keys utbl))
                    h))
           (ehash (let ((h (make-hash-table)))
                    (for-each (lambda (k) (hash-put! h (symbol->string k) (hash-get etbl k)))
                              (hash-keys etbl))
                    h))
           (muts  (map (lambda (m) (symbol->string (:- (.@ m name) :symbol)))
                       (atomic-box-ref (self-evolution-controller-mutators-b ctrl) (memory-order acquire))))
           (grds  (map (lambda (g) (symbol->string (:- (.@ g name) :symbol)))
                       (atomic-box-ref (self-evolution-controller-guards-b ctrl) (memory-order acquire))))
           (lin   (reverse (atomic-box-ref (self-evolution-controller-lineage-b ctrl) (memory-order acquire)))))
      (hash ("generation"               gen)
            ("promotions"               (atomic-fxbox-ref (self-evolution-controller-promotions-b ctrl) (memory-order acquire)))
            ("rollbacks"                (atomic-fxbox-ref (self-evolution-controller-rollbacks-b ctrl) (memory-order acquire)))
            ("rejected_unsafe"          (atomic-fxbox-ref (self-evolution-controller-rejected-unsafe-b ctrl) (memory-order acquire)))
            ("pending_verify"           (atomic-box-ref (self-evolution-controller-pending-verify-b ctrl) (memory-order acquire)))
            ("baseline_tok_s"           (atomic-fxbox-ref (self-evolution-controller-baseline-tok-s-b ctrl) (memory-order acquire)))
            ("active_strategy"          (strategy->json-hash inc))
            ("previous_name"            (symbol->string (:- (.@ prev name) :symbol)))
            ("taboo_strategies"         taboo)
            ("active_taboo_count"       (length act-t))
            ("empirical_utility"        uhash)
            ("evidence_counts"          ehash)
            ("learned_strategies_count" (hash-length utbl))
            ("mutators"                 muts)
            ("guards"                   grds)
            ("lineage"                  lin)))))

(def (self-evolution-save-lineage! (ctrl : self-evolution-controller) (path : :string)) => :void
  (let ((existing (%evo-lstat-info path)))
    (when (and existing (not (eq? (host-file-info-type existing) 'regular)))
      (error "self-evolution-save-lineage!: refusing non-regular target path" path)))
  (let* ((snap     (self-evolution-controller-snapshot ctrl))
         (seq      (fx+ 1 (atomic-fxbox+/fetch! %evo-loop-atomic-seq 1 (memory-order acquire-release))))
         (tmp      (string-append path ".lin." (number->string (host-process-current-pid)) "."
                                  (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (op)
          (write-json op snap)
          (newline op)
          (force-output op)))
      (let ((cur (%evo-lstat-info path)))
        (when (and cur (not (eq? (host-file-info-type cur) 'regular)))
          (error "self-evolution-save-lineage!: refusing non-regular target path" path)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      (void)
      (finally
        (unless renamed?
          (with-catch %self-evolution-loop-record-fault! (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (self-evolution-load-lineage (path : :string))
  (let ((info (%evo-lstat-info path)))
    (unless (and info
                 (eq? (host-file-info-type info) 'regular)
                 (>= (host-file-info-size info) 0)
                 (<= (host-file-info-size info) +evo-lineage-max-file-bytes+))
      (error "self-evolution-load-lineage: refusing non-regular or oversize lineage file" path))
    (host-storage-call-with-input-file path
      (lambda (ip) (read-json ip %evo-json-read-opts)))))

;; Cross-restart fail-closed warm-start recovery for arbitrary N-lane lineages (Lean Thms 28 & 29).
(def (self-evolution-restore-lineage! (ctrl : self-evolution-controller)
                                      (path : :string)
                                      (apply-fn! #f))
  => :boolean
  (let ((info (and (string? path) (%evo-lstat-info path))))
    (if (not (and info
                  (eq? (host-file-info-type info) 'regular)
                  (>= (host-file-info-size info) 0)
                  (<= (host-file-info-size info) +evo-lineage-max-file-bytes+)))
      #f
      (let ((loaded (with-catch
                      (lambda (e)
                        (display "[self-evolution-loop] lineage load failed: " (host-console-error-port))
                        (display-exception e (host-console-error-port))
                        #f)
                      (lambda () (self-evolution-load-lineage path)))))
      (if (not (hash-table? loaded))
        #f
        (let ((st (hash-get loaded "active_strategy")))
          (if (not (hash-table? st))
            #f
            (let* ((nm-s  (hash-get st "name"))
                   (lw    (parse-json-lane-weights st))
                   (cd    (hash-get st "cooldown_epochs"))
                   (res   (hash-get st "host_reserve_bytes"))
                   (ptok  (or (hash-get st "predicted_tok_s") 100))
                   (ulp?  (eq? (hash-get st "ulp0_clean") #t))
                   (btok  (or (hash-get loaded "baseline_tok_s") ptok))
                   (taboo (hash-get loaded "taboo_strategies"))
                   (min-r (self-evolution-controller-min-host-reserve ctrl))
                   (min-c (self-evolution-controller-min-cooldown ctrl)))
              (if (not (and (string? nm-s) (lane-weights-valid? lw)
                            (fixnum? cd) (integer? res) ulp?
                            (>= cd min-c) (>= res min-r)))
                #f
                (let* ((nm       (string->symbol nm-s))
                       (restored (.mix (.o name: nm
                                           lane-weights: lw
                                           amx-pretrans-pct: (%lane-get lw 'amx-pretrans 0)
                                           spec-tree-pct: (%lane-get lw 'spec-tree 0)
                                           cow-prefix-pct: (%lane-get lw 'cow-prefix 0)
                                           lookahead-ring-pct: (%lane-get lw 'lookahead-ring 0)
                                           cooldown-epochs: cd
                                           host-reserve-bytes: res
                                           predicted-tok-s: (if (integer? ptok) ptok 100)
                                           predicted-host-avail-bytes: (max res min-r)
                                           ulp0-clean?: #t)
                                       OverclockStrategyCandidate.)))
                  (with-completion-fifo-gate (self-evolution-controller-mu ctrl)
                    (atomic-box-set! (self-evolution-controller-incumbent-b ctrl) restored (memory-order release))
                    (atomic-box-set! (self-evolution-controller-prev-incumbent-b ctrl) restored (memory-order release))
                    (atomic-box-set! (self-evolution-controller-pending-verify-b ctrl) #f (memory-order release))
                    (atomic-fxbox-set! (self-evolution-controller-baseline-tok-s-b ctrl)
                                       (if (integer? btok) btok 100) (memory-order release))
                    (when (list? taboo)
                      (let* ((cur-g (atomic-fxbox-ref (self-evolution-controller-generation-b ctrl) (memory-order acquire)))
                             (bttl  (self-evolution-controller-taboo-base-ttl ctrl))
                             (exp   (if (fx<= bttl 0) 0 (fx+ cur-g bttl))))
                        (for-each
                          (lambda (ts)
                            (when (string? ts)
                              (hash-put! (self-evolution-controller-taboo-tbl ctrl)
                                         (string->symbol ts) (cons exp 1))))
                          taboo)))
                    (let ((u-map (hash-get loaded "empirical_utility"))
                          (e-map (hash-get loaded "evidence_counts")))
                      (when (hash-table? u-map)
                        (for-each
                          (lambda (k)
                            (let ((v (hash-get u-map k)))
                              (when (and (string? k) (integer? v))
                                (hash-put! (self-evolution-controller-utility-tbl ctrl)
                                           (string->symbol k)
                                           (max 50 (min 200 (:- v :integer)))))))
                          (hash-keys u-map)))
                      (when (hash-table? e-map)
                        (for-each
                          (lambda (k)
                            (let ((v (hash-get e-map k)))
                              (when (and (string? k) (integer? v) (>= v 0))
                                (hash-put! (self-evolution-controller-evidence-tbl ctrl)
                                           (string->symbol k)
                                           (:- v :integer)))))
                          (hash-keys e-map)))))
                  (when (procedure? apply-fn!) (apply-fn! restored))
                  #t))))))))))

;;; =========================================================================
;;; Background Async Self-Evolution Actor Daemon (Channel-Drained Once-Stopped)
;;; =========================================================================

(defstruct self-evolution-daemon
  ((ctrl : self-evolution-controller)
   (mu   : :object)
   req-ch
   thread
   stop-b)
  final: #t)

(def (start-self-evolution-daemon! (ctrl : self-evolution-controller) (apply-fn! #f))
  => self-evolution-daemon
  (let* ((mu     (make-completion-fifo-gate 'kont-self-evo-daemon-mu))
         (ch     (make-channel))
         (stop-b (make-atomic-fxbox 0))
         (th     (host-thread-start!
                   (host-thread-make
                     (lambda ()
                       (let lp ()
                         (let ((msg (channel-get ch)))
                           (unless (eof-object? msg)
                             (let* ((win   (:- (vector-ref msg 0) overclock-telemetry-window))
                                    (extra (:- (vector-ref msg 1) :list))
                                    (mets  (vector-ref msg 2))
                                    (comp  (vector-ref msg 3))
                                    (done? #f))
                               (unwind-protect
                                 (with-catch
                                   (lambda (e)
                                     (set! done? #t)
                                     (when comp (completion-try-post! comp (cons 'evo-error e))))
                                   (lambda ()
                                     (let ((res (self-evolution-step! ctrl win extra apply-fn! mets)))
                                       (set! done? #t)
                                       (when comp (completion-try-post! comp res)))))
                                 (unless done?
                                   (when comp
                                     (completion-try-post!
                                       comp (cons 'evo-error (Error "self-evolution-tick-aborted")))))))
                             (lp)))))
                     'kont-self-evo-daemon
                     (make-detached-thread-group 'kont-self-evo-daemon)))))
    (make-self-evolution-daemon ctrl mu ch th stop-b)))

(def (trigger-self-evolution-tick! (d : self-evolution-daemon)
                                   (win : overclock-telemetry-window)
                                   (extra-candidates : :list := '())
                                   (extra-metrics #f))
  => self-evolution-step-result
  (let ((comp (make-completion 'evo-tick-reply)))
    (with-completion-fifo-gate (self-evolution-daemon-mu d)
      (let ((ch (self-evolution-daemon-req-ch d)))
        (when (or (fx= (atomic-fxbox-ref (self-evolution-daemon-stop-b d) (memory-order acquire)) 1)
                  (not ch))
          (error "trigger-self-evolution-tick!: daemon stopped"))
        (channel-put ch (vector win extra-candidates extra-metrics comp))))
    (let ((out (completion-wait! comp)))
      (if (and (pair? out) (eq? (car out) 'evo-error))
        (raise (cdr out))
        (:- out self-evolution-step-result)))))

(def (stop-self-evolution-daemon! (d : self-evolution-daemon)) => :void
  (let ((th (with-completion-fifo-gate (self-evolution-daemon-mu d)
              (let ((ch (self-evolution-daemon-req-ch d))
                    (t  (self-evolution-daemon-thread d)))
                (atomic-fxbox-set! (self-evolution-daemon-stop-b d) 1 (memory-order release))
                (set! (self-evolution-daemon-req-ch d) #f)
                (set! (self-evolution-daemon-thread d) #f)
                (when ch (channel-close ch))
                t))))
    (when th
      (with-catch %self-evolution-loop-record-fault! (lambda () (host-thread-join! th)))))
  (void))

;; Sealed local entropy-driven epistemic policy evolution (`+epistemic-governor`).
;; Enforces `kMin >= 3`, shrink-only `trustRadius <= 16`, `1 <= treeWidth <= 16`,
;; `800 <= sliceUs <= 1500`, and `distributedActive == #f` (single-machine sealed).
(def (self-evolution-evolve-epistemic-policy cur-policy prop-policy)
  (let ((next (evolve-policy-safe cur-policy prop-policy)))
    (if (policy-within-envelope? next)
      next
      cur-policy)))
