;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Slow-Cadence Live Self-Evolution Closed-Loop Engine
;;; (`runtime/evolution/self-evolution-loop.ss`, ADR-0074 Phase 24).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP coupling):
;;;   Completes the Three-Cadence Control Loop (Fast C11/Metal -> Medium
;;;   Temporal Causality x `:gerbil-ascent` -> Slow Live Self-Evolution):
;;;     1. Ingests real live Fast+Medium `overclock-telemetry-window` snapshots.
;;;     2. Auto-synthesizes bottleneck-driven `:clan/poo/object` strategy
;;;        prototype mutations (Zipfian AMX saturation, thrash damping,
;;;        host-coexistence reserve guard, prefix/speculative boost).
;;;     3. Enforces Lean 4 Theorem 25 (`0-ULP`, 4-lane sum `<= 100`,
;;;        `cooldown >= min-cooldown`, `reserve >= min-host-reserve`) & Pareto
;;;        frontier selection with anti-oscillation taboo filtering.
;;;     4. Executes post-promotion regression watchdog (Lean 4 Theorem 26):
;;;        any `0-ULP` drop, OS CRIT pressure, or throughput regression
;;;        automatically rolls back to `previous-incumbent`, restores C11
;;;        substrate parameters, and adds the failed strategy to `taboo`.
;;;     5. Supports background async SMP actor execution & durable JSON
;;;        lineage persistence (`:std/encoding/json` + `path-expand`).

(import (only-in :clan/poo/object .def .o .@ .mix)
        :std/encoding/json
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/evolution/overclock-pareto)

(export (struct-out overclock-telemetry-window)
        (struct-out self-evolution-step-result)
        self-evolution-controller
        self-evolution-controller?
        new-self-evolution-controller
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
        stop-self-evolution-daemon!)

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

(defstruct self-evolution-controller
  ((mu                 : :mutex)
   (incumbent-b        :~ box?)
   (prev-incumbent-b   :~ box?)
   (pending-verify-b   :~ box?)
   (baseline-tok-s-b   :~ box?)
   (generation-b       : :t)      ;; atomic-fxbox
   (promotions-b       : :t)      ;; atomic-fxbox
   (rollbacks-b        : :t)      ;; atomic-fxbox
   (rejected-unsafe-b  : :t)      ;; atomic-fxbox
   (min-host-reserve   : :integer)
   (min-cooldown       : :fixnum)
   (taboo-tbl          : :t)      ;; hash-table-eq: strategy-name -> #t
   (lineage-b          :~ box?))  ;; immutable list of JSON-ready generation hash records
  final: #t)

(def (new-self-evolution-controller (initial-strat OverclockStrategyCandidate.)
                                    (min-host-reserve : :integer := (* 4 1024 1048576))
                                    (min-cooldown : :fixnum := 1))
  => self-evolution-controller
  (make-self-evolution-controller
    (make-mutex 'kont-self-evo-ctrl)
    (box initial-strat)
    (box initial-strat)
    (box #f)
    (box (:- (.@ initial-strat predicted-tok-s) :integer))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (max 0 min-host-reserve)
    (max 1 min-cooldown)
    (make-hash-table-eq)
    (box '())))

(def (%strategy-valid? cand (min-reserve : :integer) (min-cooldown : :fixnum)) => :boolean
  (let ((w0  (:- (.@ cand amx-pretrans-pct) :fixnum))
        (w1  (:- (.@ cand spec-tree-pct) :fixnum))
        (w2  (:- (.@ cand cow-prefix-pct) :fixnum))
        (w3  (:- (.@ cand lookahead-ring-pct) :fixnum))
        (cd  (:- (.@ cand cooldown-epochs) :fixnum))
        (res (:- (.@ cand host-reserve-bytes) :integer))
        (ha  (:- (.@ cand predicted-host-avail-bytes) :integer))
        (ok  (:- (.@ cand ulp0-clean?) :boolean)))
    (and ok
         (>= w0 0) (>= w1 0) (>= w2 0) (>= w3 0)
         (<= (+ w0 w1 w2 w3) 100)
         (>= cd min-cooldown)
         (>= res min-reserve)
         (>= ha min-reserve))))

(def (%normalize-4-pcts w0 w1 w2 w3) => :list
  (let* ((a0  (max 5 w0))
         (a1  (max 5 w1))
         (a2  (max 5 w2))
         (a3  (max 5 w3))
         (tot (+ a0 a1 a2 a3)))
    (if (<= tot 0)
      '(45 20 25 10)
      (let* ((d0  (quotient (* a0 100) tot))
             (d1  (quotient (* a1 100) tot))
             (d2  (quotient (* a2 100) tot))
             (d3  (quotient (* a3 100) tot))
             (rem (- 100 (+ d0 d1 d2 d3))))
        (list (+ d0 rem) d1 d2 d3)))))

;; Auto-synthesize bottleneck-driven `:clan/poo/object` strategy prototype mutations
;; directly from live Fast+Medium telemetry (filtered against anti-oscillation taboo!).
(def (synthesize-evolution-candidates incumbent
                                      (win : overclock-telemetry-window)
                                      (min-reserve : :integer)
                                      (min-cooldown : :fixnum)
                                      (taboo-tbl #f))
  => :list
  (let* ((w0     (:- (.@ incumbent amx-pretrans-pct) :fixnum))
         (w1     (:- (.@ incumbent spec-tree-pct) :fixnum))
         (w2     (:- (.@ incumbent cow-prefix-pct) :fixnum))
         (w3     (:- (.@ incumbent lookahead-ring-pct) :fixnum))
         (cd     (max min-cooldown (:- (.@ incumbent cooldown-epochs) :fixnum)))
         (res    (max min-reserve (:- (.@ incumbent host-reserve-bytes) :integer)))
         (base-t (max 1 (overclock-telemetry-window-tok-s win)))
         (ha     (overclock-telemetry-window-host-avail-bytes win))
         (pr     (overclock-telemetry-window-host-pressure-level win))
         (ok?    (overclock-telemetry-window-ulp0-clean? win))
         (cands  '())
         (add!
          (lambda (nm p0 p1 p2 p3 new-cd new-res pred-t pred-ha)
            (unless (and taboo-tbl (hash-key? taboo-tbl nm))
              (let ((ps (%normalize-4-pcts p0 p1 p2 p3)))
                (set! cands
                  (cons (.mix (.o name: nm
                                  amx-pretrans-pct: (list-ref ps 0)
                                  spec-tree-pct: (list-ref ps 1)
                                  cow-prefix-pct: (list-ref ps 2)
                                  lookahead-ring-pct: (list-ref ps 3)
                                  cooldown-epochs: (max min-cooldown new-cd)
                                  host-reserve-bytes: (max min-reserve new-res)
                                  predicted-tok-s: pred-t
                                  predicted-host-avail-bytes: pred-ha
                                  ulp0-clean?: ok?)
                              incumbent)
                        cands)))))))
    ;; 1. Zipfian Tier-1 AMX saturation -> boost AMX pretrans lane for higher hit rate
    (when (and (fx= pr 0)
               (or (> (overclock-telemetry-window-hot-pool-dispatch-hits win) 0)
                   (> (overclock-telemetry-window-hot-pool-evictions win) 0)))
      (add! 'auto-zipf-amx-boost (+ w0 20) w1 w2 w3 cd res (+ base-t 18) ha))
    ;; 2. Thrash / hysteresis contention -> increase Plane-3 cooldown & boost lookahead lane
    (when (and (fx= pr 0)
               (or (> (overclock-telemetry-window-hysteresis-skips win) 0)
                   (> (overclock-telemetry-window-lazy-loads win) 3)))
      (add! 'auto-thrash-dampen w0 w1 w2 (+ w3 15) (+ cd 2) res (+ base-t 14) ha))
    ;; 3. Host coexistence pressure/shedding -> fortify workstation host-reserve margin
    (when (or (> (overclock-telemetry-window-oc-shed-events win) 0) (fx>= pr 1))
      (add! 'auto-host-guard (- w0 10) w1 (+ w2 10) w3 (+ cd 1)
            (+ res (max (* 512 1048576) (quotient res 4)))
            (+ base-t 6) (+ ha (* 512 1048576))))
    ;; 4. Steady high-headroom state -> balanced prefix & speculative boost
    (when (and (fx= pr 0) (> ha (* 2 min-reserve)))
      (add! 'auto-prefix-spec-boost w0 (+ w1 8) (+ w2 12) w3 cd res (+ base-t 10) ha))
    (reverse cands)))

(def (%strategy->hash s)
  (hash ("name"               (symbol->string (:- (.@ s name) :symbol)))
        ("amx_pretrans_pct"   (:- (.@ s amx-pretrans-pct) :fixnum))
        ("spec_tree_pct"      (:- (.@ s spec-tree-pct) :fixnum))
        ("cow_prefix_pct"     (:- (.@ s cow-prefix-pct) :fixnum))
        ("lookahead_ring_pct" (:- (.@ s lookahead-ring-pct) :fixnum))
        ("cooldown_epochs"    (:- (.@ s cooldown-epochs) :fixnum))
        ("host_reserve_bytes" (:- (.@ s host-reserve-bytes) :integer))
        ("predicted_tok_s"    (:- (.@ s predicted-tok-s) :integer))
        ("ulp0_clean"         (:- (.@ s ulp0-clean?) :boolean))))

(def (%append-lineage! (ctrl : self-evolution-controller) (gen : :fixnum)
                       (action : :symbol) strat (win : overclock-telemetry-window))
  (let ((rec (hash ("generation"             gen)
                   ("action"                 (symbol->string action))
                   ("active_strategy"        (%strategy->hash strat))
                   ("obs_tok_s"              (overclock-telemetry-window-tok-s win))
                   ("obs_dispatch_hits"      (overclock-telemetry-window-hot-pool-dispatch-hits win))
                   ("obs_host_pressure"      (overclock-telemetry-window-host-pressure-level win))
                   ("obs_ulp0_clean"         (overclock-telemetry-window-ulp0-clean? win)))))
    (set-box! (self-evolution-controller-lineage-b ctrl)
              (cons rec (unbox (self-evolution-controller-lineage-b ctrl))))))

;; Execute one atomic Slow-Cadence Self-Evolution Closed-Loop step:
;;   Phase A: Post-promotion regression watchdog -> confirm OR fail-closed rollback + taboo!
;;   Phase B: Auto-synthesize + Pareto select + live apply-fn! actuation!
(def (self-evolution-step! (ctrl : self-evolution-controller)
                           (win : overclock-telemetry-window)
                           (extra-candidates : :list := '())
                           (apply-fn! #f))
  => self-evolution-step-result
  (mutex-lock! (self-evolution-controller-mu ctrl))
  (with-catch
    (lambda (e)
      (mutex-unlock! (self-evolution-controller-mu ctrl))
      (raise e))
    (lambda ()
      (let* ((inc      (unbox (self-evolution-controller-incumbent-b ctrl)))
             (prev     (unbox (self-evolution-controller-prev-incumbent-b ctrl)))
             (pending? (unbox (self-evolution-controller-pending-verify-b ctrl)))
             (base-tok (unbox (self-evolution-controller-baseline-tok-s-b ctrl)))
             (obs-tok  (overclock-telemetry-window-tok-s win))
             (obs-pr   (overclock-telemetry-window-host-pressure-level win))
             (obs-ulp? (overclock-telemetry-window-ulp0-clean? win))
             (taboo    (self-evolution-controller-taboo-tbl ctrl))
             (min-res  (self-evolution-controller-min-host-reserve ctrl))
             (min-cd   (self-evolution-controller-min-cooldown ctrl))
             (res
              (cond
               ;; Phase A1: Post-promotion regression detected -> immediate fail-closed rollback (Lean Thm 26)!
               ((and pending? (or (not obs-ulp?) (fx>= obs-pr 2) (< obs-tok base-tok)))
                (let* ((failed-name (:- (.@ inc name) :symbol))
                       (gen (fx+ 1 (atomic-fxbox-fetch-add!
                                     (self-evolution-controller-generation-b ctrl) 1 (memory-order acquire-release)))))
                  (hash-put! taboo failed-name #t)
                  (set-box! (self-evolution-controller-incumbent-b ctrl) prev)
                  (set-box! (self-evolution-controller-pending-verify-b ctrl) #f)
                  (atomic-fxbox-fetch-add! (self-evolution-controller-rollbacks-b ctrl) 1 (memory-order relaxed))
                  (when (procedure? apply-fn!) (apply-fn! prev))
                  (%append-lineage! ctrl gen 'regression-rollback prev win)
                  (make-self-evolution-step-result
                    gen 'regression-rollback (:- (.@ prev name) :symbol) prev #f #t 0 0 (hash-length taboo))))

               ;; Phase A2: Post-promotion window healthy & non-regressing -> confirm new baseline!
               (pending?
                (let ((gen (fx+ 1 (atomic-fxbox-fetch-add!
                                    (self-evolution-controller-generation-b ctrl) 1 (memory-order acquire-release)))))
                  (set-box! (self-evolution-controller-baseline-tok-s-b ctrl) obs-tok)
                  (set-box! (self-evolution-controller-pending-verify-b ctrl) #f)
                  (%append-lineage! ctrl gen 'promotion-confirmed inc win)
                  (make-self-evolution-step-result
                    gen 'promotion-confirmed (:- (.@ inc name) :symbol) inc #f #f 0 0 (hash-length taboo))))

               ;; Phase B: Synthesize bottleneck mutations + Pareto-select + live actuate (Lean Thm 25)!
               (else
                (let* ((synth  (synthesize-evolution-candidates inc win min-res min-cd taboo))
                       (all    (append synth extra-candidates))
                       (elig   '())
                       (rej    0))
                  (for-each
                    (lambda (c)
                      (let ((nm (:- (.@ c name) :symbol)))
                        (cond
                         ((hash-key? taboo nm) (void))
                         ((%strategy-valid? c min-res min-cd)
                          (set! elig (cons c elig)))
                         (else (set! rej (fx+ rej 1))))))
                    all)
                  (when (fx> rej 0)
                    (atomic-fxbox-fetch-add! (self-evolution-controller-rejected-unsafe-b ctrl)
                                             rej (memory-order relaxed)))
                  ;; Anchor incumbent baseline (tok/s, host_avail) to live observed window for fair comparison
                  (let* ((eval-inc (.mix (.o predicted-tok-s: obs-tok
                                             predicted-host-avail-bytes:
                                             (overclock-telemetry-window-host-avail-bytes win))
                                         inc))
                         (dec      (evolve-overclock-strategy eval-inc (reverse elig) min-res))
                         (gen      (fx+ 1 (atomic-fxbox-fetch-add!
                                            (self-evolution-controller-generation-b ctrl) 1 (memory-order acquire-release)))))
                    (if (evolution-pareto-decision-promoted? dec)
                      (let ((winner (evolution-pareto-decision-selected-strategy dec)))
                        (set-box! (self-evolution-controller-prev-incumbent-b ctrl) inc)
                        (set-box! (self-evolution-controller-incumbent-b ctrl) winner)
                        (set-box! (self-evolution-controller-baseline-tok-s-b ctrl) obs-tok)
                        (set-box! (self-evolution-controller-pending-verify-b ctrl) #t)
                        (atomic-fxbox-fetch-add! (self-evolution-controller-promotions-b ctrl) 1 (memory-order relaxed))
                        (when (procedure? apply-fn!) (apply-fn! winner))
                        (%append-lineage! ctrl gen 'pareto-promoted winner win)
                        (make-self-evolution-step-result
                          gen 'pareto-promoted (:- (.@ winner name) :symbol) winner #t #f
                          rej (length synth) (hash-length taboo)))
                      (let ((act (evolution-pareto-decision-reason dec)))
                        (set-box! (self-evolution-controller-baseline-tok-s-b ctrl) obs-tok)
                        (%append-lineage! ctrl gen act inc win)
                        (make-self-evolution-step-result
                          gen act (:- (.@ inc name) :symbol) inc #f #f
                          rej (length synth) (hash-length taboo))))))))))
        (mutex-unlock! (self-evolution-controller-mu ctrl))
        res))))

(def (self-evolution-controller-snapshot (ctrl : self-evolution-controller))
  (mutex-lock! (self-evolution-controller-mu ctrl))
  (let* ((inc   (unbox (self-evolution-controller-incumbent-b ctrl)))
         (prev  (unbox (self-evolution-controller-prev-incumbent-b ctrl)))
         (taboo (map symbol->string (hash-keys (self-evolution-controller-taboo-tbl ctrl))))
         (lin   (reverse (unbox (self-evolution-controller-lineage-b ctrl))))
         (snap  (hash ("generation"       (atomic-fxbox-ref (self-evolution-controller-generation-b ctrl) (memory-order acquire)))
                      ("promotions"       (atomic-fxbox-ref (self-evolution-controller-promotions-b ctrl) (memory-order acquire)))
                      ("rollbacks"        (atomic-fxbox-ref (self-evolution-controller-rollbacks-b ctrl) (memory-order acquire)))
                      ("rejected_unsafe"  (atomic-fxbox-ref (self-evolution-controller-rejected-unsafe-b ctrl) (memory-order acquire)))
                      ("pending_verify"   (unbox (self-evolution-controller-pending-verify-b ctrl)))
                      ("baseline_tok_s"   (unbox (self-evolution-controller-baseline-tok-s-b ctrl)))
                      ("active_strategy"  (%strategy->hash inc))
                      ("previous_name"    (symbol->string (:- (.@ prev name) :symbol)))
                      ("taboo_strategies" taboo)
                      ("lineage"          lin))))
    (mutex-unlock! (self-evolution-controller-mu ctrl))
    snap))

(def (self-evolution-save-lineage! (ctrl : self-evolution-controller) (path : :string)) => :void
  (let ((snap (self-evolution-controller-snapshot ctrl)))
    (call-with-output-file (list path: path create: 'maybe truncate: #t)
      (lambda (op)
        (write-json op snap)
        (newline op)))))

(def (self-evolution-load-lineage (path : :string))
  (call-with-input-file path
    (lambda (ip) (read-json ip %evo-json-read-opts))))

;; Cross-restart fail-closed warm-start recovery (Lean 4 Theorem 28):
;; Reloads persisted strategy & taboo table ONLY if every invariant STILL holds
;; on the CURRENT host (`0-ULP`, 4-lane sum <= 100, `cooldown >= min-cd`, `reserve >= min-res`).
;; Returns `#t` if restored, `#f` if missing/corrupt/unsafe (leaving safe baseline active).
(def (self-evolution-restore-lineage! (ctrl : self-evolution-controller)
                                      (path : :string)
                                      (apply-fn! #f))
  => :boolean
  (if (not (and (string? path) (file-exists? path)))
    #f
    (let ((loaded (with-catch (lambda (_) #f) (lambda () (self-evolution-load-lineage path)))))
      (if (not (hash-table? loaded))
        #f
        (let ((st (hash-get loaded "active_strategy")))
          (if (not (hash-table? st))
            #f
            (let* ((nm-s  (hash-get st "name"))
                   (w0    (hash-get st "amx_pretrans_pct"))
                   (w1    (hash-get st "spec_tree_pct"))
                   (w2    (hash-get st "cow_prefix_pct"))
                   (w3    (hash-get st "lookahead_ring_pct"))
                   (cd    (hash-get st "cooldown_epochs"))
                   (res   (hash-get st "host_reserve_bytes"))
                   (ptok  (or (hash-get st "predicted_tok_s") 100))
                   (ulp?  (eq? (hash-get st "ulp0_clean") #t))
                   (btok  (or (hash-get loaded "baseline_tok_s") ptok))
                   (taboo (hash-get loaded "taboo_strategies"))
                   (min-r (self-evolution-controller-min-host-reserve ctrl))
                   (min-c (self-evolution-controller-min-cooldown ctrl)))
              (if (not (and (string? nm-s) (fixnum? w0) (fixnum? w1) (fixnum? w2) (fixnum? w3)
                            (fixnum? cd) (integer? res) ulp?
                            (>= w0 0) (>= w1 0) (>= w2 0) (>= w3 0)
                            (<= (+ w0 w1 w2 w3) 100)
                            (>= cd min-c) (>= res min-r)))
                #f
                (let* ((nm       (string->symbol nm-s))
                       (restored (.mix (.o name: nm
                                           amx-pretrans-pct: w0
                                           spec-tree-pct: w1
                                           cow-prefix-pct: w2
                                           lookahead-ring-pct: w3
                                           cooldown-epochs: cd
                                           host-reserve-bytes: res
                                           predicted-tok-s: (if (integer? ptok) ptok 100)
                                           predicted-host-avail-bytes: (max res min-r)
                                           ulp0-clean?: #t)
                                       OverclockStrategyCandidate.)))
                  (mutex-lock! (self-evolution-controller-mu ctrl))
                  (set-box! (self-evolution-controller-incumbent-b ctrl) restored)
                  (set-box! (self-evolution-controller-prev-incumbent-b ctrl) restored)
                  (set-box! (self-evolution-controller-pending-verify-b ctrl) #f)
                  (set-box! (self-evolution-controller-baseline-tok-s-b ctrl)
                            (if (integer? btok) btok 100))
                  (when (list? taboo)
                    (for-each
                      (lambda (ts)
                        (when (string? ts)
                          (hash-put! (self-evolution-controller-taboo-tbl ctrl)
                                     (string->symbol ts) #t)))
                      taboo))
                  (mutex-unlock! (self-evolution-controller-mu ctrl))
                  (when (procedure? apply-fn!) (apply-fn! restored))
                  #t)))))))))

;;; =========================================================================
;;; Background Async Slow-Cadence Self-Evolution Actor Daemon
;;; =========================================================================

(defstruct self-evolution-daemon
  ((ctrl   : self-evolution-controller)
   (thread : :t)
   (stop-b : :t))
  final: #t)

(def (start-self-evolution-daemon! (ctrl : self-evolution-controller) (apply-fn! #f))
  => self-evolution-daemon
  (let* ((stop-b (make-atomic-fxbox 0))
         (th     (spawn/name 'kont-slow-self-evo
                   (lambda ()
                     (let lp ()
                       (when (fx= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
                         (let ((msg (thread-receive 0.05 #f)))
                           (cond
                            ((and (vector? msg) (eq? (vector-ref msg 0) 'tick))
                             (let* ((win   (:- (vector-ref msg 1) overclock-telemetry-window))
                                    (extra (:- (vector-ref msg 2) :list))
                                    (comp  (vector-ref msg 3))
                                    (res   (self-evolution-step! ctrl win extra apply-fn!)))
                               (when comp (completion-try-post! comp res))
                               (lp)))
                            ((and (vector? msg) (eq? (vector-ref msg 0) 'stop))
                             (atomic-fxbox-set! stop-b 1 (memory-order release)))
                            (else (lp))))))))))
    (make-self-evolution-daemon ctrl th stop-b)))

(def (trigger-self-evolution-tick! (d : self-evolution-daemon)
                                   (win : overclock-telemetry-window)
                                   (extra-candidates : :list := '()))
  => self-evolution-step-result
  (let ((comp (make-completion 'evo-tick-reply)))
    (thread-send (self-evolution-daemon-thread d) (vector 'tick win extra-candidates comp))
    (:- (completion-wait! comp) self-evolution-step-result)))

(def (stop-self-evolution-daemon! (d : self-evolution-daemon)) => :void
  (atomic-fxbox-set! (self-evolution-daemon-stop-b d) 1 (memory-order release))
  (with-catch void (lambda () (thread-send (self-evolution-daemon-thread d) (vector 'stop))))
  (with-catch void (lambda () (thread-join! (self-evolution-daemon-thread d))))
  (void))
