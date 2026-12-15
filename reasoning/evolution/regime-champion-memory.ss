;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Domain Module: Open Contextual Regime Champion Memory
;;; (`reasoning/evolution/regime-champion-memory.ss`, ADR-0074).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO hardcoded regime enums):
;;;   - `classify-workload-regime`: derives a canonical, order-independent regime
;;;     fingerprint from ANY open list of `WorkloadRuleProto.` instances.
;;;   - `age-utility-toward-neutral-x100`: pure-integer convex contraction of stale
;;;     empirical utility toward neutral `100` (`RegimeMemoryAgingAndAntiFlap.lean` Thm 1).
;;;   - `make-regime-champion-memory`: `EvolutionMutatorProto.` offering O(1) instant
;;;     contextual champion recall, evidence-weighted aging, rollback self-invalidation,
;;;     atomic JSON cross-restart durability with fail-closed local safety re-validation,
;;;     Byzantine-resilient quorum negative-evidence suppression, and anti-flapping
;;;     per-`(regime, strategy)` suppression cooldown (`RegimeMemoryAgingAndAntiFlap.lean` Thms 1–3).

(import (only-in :clan/poo/object .o .@ .call .mix)
        :std/encoding/json
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/regime-markov-predictor
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export classify-workload-regime
        age-utility-toward-neutral-x100
        blend-lane-weights-convex
        update-adaptive-prestage-alpha
        scale-alpha-by-confidence-x100
        encode-order2-transition-hint
        parse-transition-hint
        make-regime-champion-memory regime-champion-memory-fault-count reset-regime-champion-memory-fault-count!)
(def *regime-champion-memory-fault-count* (make-atomic-fxbox 0)) (def (regime-champion-memory-fault-count) => :fixnum (atomic-fxbox-ref *regime-champion-memory-fault-count* (memory-order acquire))) (def (reset-regime-champion-memory-fault-count!) => :void (atomic-fxbox-set! *regime-champion-memory-fault-count* 0 (memory-order release)) (void)) (def (%regime-champion-memory-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *regime-champion-memory-fault-count* 1 (memory-order relaxed)) #f)

(def %rcm-tmp-seq-b (make-atomic-fxbox 0))

(def %regime-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%sort-strings (xs : :list)) => :list
  (:- (list-sort string<? xs) :list))

(def (%strategy-identity-str strat) => :string
  (string-append (symbol->string (:- (.@ strat name) :symbol))
                 "@"
                 (canonical-lane-weights-key (strategy-lane-weights strat))))

(def (%strategy-same-identity? a b) => :boolean
  (string=? (%strategy-identity-str a) (%strategy-identity-str b)))

(def (%suppression-key (reg : :string) strat) => :string
  (string-append reg "|" (%strategy-identity-str strat)))

(def (%json-hash->champion-strategy h)
  (if (not (hash-table? h))
    #f
    (let* ((nms (hash-get h "name"))
           (lw  (parse-json-lane-weights h))
           (cd  (hash-get h "cooldown_epochs"))
           (res (hash-get h "host_reserve_bytes"))
           (pt  (hash-get h "predicted_tok_s"))
           (pa  (hash-get h "predicted_host_avail_bytes"))
           (ulp (hash-get h "ulp0_clean")))
      (if (not (and (string? nms) (> (string-length nms) 0)
                    (pair? lw) (lane-weights-valid? lw)
                    (fixnum? cd) (integer? res) (boolean? ulp)))
        #f
        (.mix (.o name: (string->symbol nms)
                  lane-weights: lw
                  cooldown-epochs: cd
                  host-reserve-bytes: res
                  predicted-tok-s: (if (integer? pt) (max 1 pt) 1)
                  predicted-host-avail-bytes: (if (integer? pa) (max 0 pa) 0)
                  ulp0-clean?: ulp)
              OverclockStrategyCandidate.)))))

;; Derive an open, canonical, order-independent workload-regime fingerprint directly from
;; ANY list of `WorkloadRuleProto.` instances (ZERO hardcoded regime tables or enums!).
(def (classify-workload-regime (rule-list : :list) extra-metrics) => :string
  (if (not (hash-table? extra-metrics))
    "steady"
    (let ((names '()))
      (for-each
        (lambda (r)
          (when (.call r .matches? extra-metrics)
            (set! names (cons (symbol->string (:- (.@ r rule-name) :symbol)) names))))
        rule-list)
      (if (null? names)
        "steady"
        (let ((sorted (%sort-strings names)))
          (let lp ((xs (cdr sorted)) (out (car sorted)))
            (if (null? xs)
              out
              (lp (cdr xs) (string-append out "+" (car xs))))))))))

;; Pure-integer neutral-mean utility aging (`RegimeMemoryAgingAndAntiFlap.lean` Thm 1):
;; Contracts clamped empirical utility `u in [50, 200]` monotonically toward neutral `100`
;; as logical generations elapse (`100 + quotient((u - 100) * H, H + elapsed)`), preventing
;; ancient champions from permanently locking out fresher superior calibrations.
(def (age-utility-toward-neutral-x100 (utility-x100 : :integer)
                                      (elapsed-gens : :integer)
                                      (half-life-gens : :integer := 64))
  => :integer
  (let ((u (max 50 (min 200 utility-x100))))
    (if (or (<= elapsed-gens 0) (<= half-life-gens 0) (= u 100))
      u
      (+ 100 (quotient (* (- u 100) half-life-gens) (+ half-life-gens elapsed-gens))))))

;; Contextual Regime Champion Memory (`EvolutionMutatorProto.`):
;; Each regime slot stores `#(strategy utility-x100 evidence-count last-gen)`.
;; Delegates bounded 2nd-order -> 1st-order backoff Markov transitions and cross-epoch
;; per-peer Sybil transition quotas to `regime-markov-table` (`RegimeMemoryAgingAndAntiFlap.lean` Thms 4–15).
(def (make-regime-champion-memory (rule-list : :list)
                                  (mut-name : :symbol := 'regime-champion-recall)
                                  (aging-half-life : :integer := 64)
                                  (suppress-cooldown : :integer := 8)
                                  (prestage-alpha-x100 : :integer := 30)
                                  (prestage-min-obs : :integer := 3)
                                  (prestage-min-conf-x100 : :integer := 75)
                                  (markov-row-cap : :integer := 32)
                                  (fed-tx-peer-cap : :integer := 2)
                                  (max-tx2-rows : :integer := 64)
                                  (max-tx1-rows : :integer := 64)
                                  (max-champions : :integer := 64)
                                  (local-auth-min-obs : :integer := 6)
                                  (drift-ttl-transitions : :integer := 16))
  (let* ((mu           (make-completion-fifo-gate 'kont-regime-champ))
         (champs       (make-hash-table))
         (supp-until   (make-hash-table))
         (markov-tbl   (new-regime-markov-table markov-row-cap fed-tx-peer-cap
                                                max-tx2-rows max-tx1-rows
                                                local-auth-min-obs drift-ttl-transitions))
         (gen-b        (make-atomic-fxbox 0))
         (recalls-b    (make-atomic-fxbox 0))
         (prestage-b   (make-atomic-fxbox 0))
         (phits-b      (make-atomic-fxbox 0))
         (pmiss-b      (make-atomic-fxbox 0))
         (shprobe-b    (make-atomic-fxbox 0))
         (fedtx-b      (make-atomic-fxbox 0))
         (o2hits-b     (make-atomic-fxbox 0))
         (chev-b       (make-atomic-fxbox 0))
         (inval-b      (make-atomic-fxbox 0))
         (fedseed-b    (make-atomic-fxbox 0))
         (fedsupp-b    (make-atomic-fxbox 0))
         (antiflap-b   (make-atomic-fxbox 0))
         (restored-b   (make-atomic-fxbox 0))
         (load-faults-b (make-atomic-fxbox 0))
         (prev2-reg-b  (make-atomic-box ""))
         (last-reg-b   (make-atomic-box "steady"))
         (pend-pred-b  (make-atomic-box #f))
         (pend-row-b   (make-atomic-box #f))
         (eff-hl       (if (> aging-half-life 0) aging-half-life 64))
         (eff-cd       (if (> suppress-cooldown 0) suppress-cooldown 0))
         (eff-mch      (if (>= max-champions 2) max-champions 2))
         (max-pa       (max 0 (min 100 prestage-alpha-x100)))
         (eff-pa-b     (make-atomic-fxbox (:- max-pa :fixnum)))
         (eff-pobs     (if (> prestage-min-obs 0) prestage-min-obs 3))
         (eff-pconf    (max 1 (min 100 prestage-min-conf-x100)))
         (cur-gen      (lambda () (atomic-fxbox-ref gen-b (memory-order acquire))))
         (cur-pa       (lambda () (atomic-fxbox-ref eff-pa-b (memory-order acquire))))
         (feedback-pa! (lambda (hit?)
                         (let lp ()
                           (let* ((old (cur-pa))
                                  (nxt (update-adaptive-prestage-alpha old max-pa hit?)))
                             (if (fx= (atomic-fxbox-compare-and-swap!
                                        eff-pa-b old (:- nxt :fixnum) (memory-order acquire-release))
                                      old)
                               (begin
                                 (if hit?
                                   (atomic-fxbox-fetch-add! phits-b 1 (memory-order relaxed))
                                   (atomic-fxbox-fetch-add! pmiss-b 1 (memory-order relaxed)))
                                 nxt)
                               (lp))))))
         (aged-u       (lambda (ent now-g)
                         (age-utility-toward-neutral-x100
                           (:- (vector-ref ent 1) :integer)
                           (max 0 (- now-g (:- (vector-ref ent 3) :integer)))
                           eff-hl)))
         ;; Hard O(1) memory closure on `supp-until`: prune expired entries first, then
         ;; evict earliest-expiring entry so `|supp-until| <= eff-mch` always holds.
         (bound-supp!  (lambda (skey now-g)
                         (for-each
                           (lambda (sk)
                             (let ((exp (hash-get supp-until sk)))
                               (when (or (not (integer? exp)) (<= exp now-g))
                                 (hash-remove! supp-until sk))))
                           (hash-keys supp-until))
                         (when (and (not (hash-key? supp-until skey))
                                    (>= (hash-length supp-until) eff-mch))
                           (let ((victim #f) (vexp 0))
                             (for-each
                               (lambda (sk)
                                 (let ((exp (hash-get supp-until sk)))
                                   (when (and (integer? exp)
                                              (or (not victim)
                                                  (< exp vexp)
                                                  (and (= exp vexp) (string<? sk victim))))
                                     (set! victim sk)
                                     (set! vexp exp))))
                               (hash-keys supp-until))
                             (when victim
                               (hash-remove! supp-until victim))))))
         ;; Full-subsystem O(1) memory closure (`ContextualMarkovFederatedBounds.lean` Thm 5):
         ;; evicts lowest `(aged-utility, last-gen, regime)` champion before exceeding `eff-mch`
         ;; and prunes expired suppression cooldown entries opportunistically.
         (ensure-ch!   (lambda (reg now-g)
                         (when (> (hash-length supp-until) eff-mch)
                           (bound-supp! "" now-g))
                         (when (and (not (hash-key? champs reg)) (>= (hash-length champs) eff-mch))
                           (let ((victim #f) (vu 0) (vg 0))
                             (for-each
                               (lambda (r)
                                 (let ((ent (hash-get champs r)))
                                   (when (vector? ent)
                                     (let ((au (aged-u ent now-g))
                                           (lg (:- (vector-ref ent 3) :integer)))
                                       (when (or (not victim)
                                                 (< au vu)
                                                 (and (= au vu) (< lg vg))
                                                 (and (= au vu) (= lg vg) (string<? r victim)))
                                         (set! victim r)
                                         (set! vu au)
                                         (set! vg lg))))))
                               (hash-keys champs))
                             (when victim
                               (hash-remove! champs victim)
                               (atomic-fxbox-fetch-add! chev-b 1 (memory-order relaxed)))))))
         (export-impl  (lambda ()
                         (let ((cmap (make-hash-table))
                               (smap (make-hash-table))
                               (nowg (cur-gen)))
                           (let-values (((tmap1 tmap2)
                                         (with-completion-fifo-gate mu
                                           (for-each
                                             (lambda (reg)
                                               (let ((ent (hash-get champs reg)))
                                                 (when (vector? ent)
                                                   (hash-put! cmap reg
                                                              (hash ("utility_x100"   (vector-ref ent 1))
                                                                    ("evidence_count" (vector-ref ent 2))
                                                                    ("last_gen"       (vector-ref ent 3))
                                                                    ("strategy"       (strategy->json-hash (vector-ref ent 0))))))))
                                             (hash-keys champs))
                                           (for-each
                                             (lambda (sk)
                                               (let ((exp (hash-get supp-until sk)))
                                                 (when (and (integer? exp) (> exp nowg))
                                                   (hash-put! smap sk exp))))
                                             (hash-keys supp-until))
                                           (markov-export-json markov-tbl))))
                             (hash ("version"                   4)
                                   ("logical_gen"               nowg)
                                   ("effective_prestage_alpha"  (cur-pa))
                                   ("champions"                 cmap)
                                   ("suppressed_until"          smap)
                                   ("transitions"               tmap1)
                                   ("transitions2"              tmap2))))))
         (restore-impl (lambda (h min-res min-cd)
                         (let ((cmap  (and (hash-table? h) (hash-get h "champions")))
                               (smap  (and (hash-table? h) (hash-get h "suppressed_until")))
                               (tmap1 (and (hash-table? h) (hash-get h "transitions")))
                               (tmap2 (and (hash-table? h) (hash-get h "transitions2")))
                               (lgen  (and (hash-table? h) (hash-get h "logical_gen")))
                               (epa   (and (hash-table? h) (hash-get h "effective_prestage_alpha")))
                               (cnt   0))
                           (when (fixnum? lgen)
                             (atomic-fxbox-max! gen-b lgen))
                           (when (and (integer? epa) (>= epa 0))
                             (atomic-fxbox-set! eff-pa-b (:- (min max-pa epa) :fixnum) (memory-order release)))
                           (let ((nowg (cur-gen)))
                             (when (and (hash-table? smap) (> eff-cd 0))
                               (with-completion-fifo-gate mu
                                 (for-each
                                   (lambda (sk)
                                     (let ((exp (hash-get smap sk)))
                                       (when (and (string? sk) (> (string-length sk) 0)
                                                  (integer? exp) (> exp nowg))
                                         (let ((clamped (min exp (+ nowg eff-cd)))
                                               (prev    (hash-get supp-until sk)))
                                           (when (or (not (integer? prev)) (> clamped prev))
                                             (bound-supp! sk nowg)
                                             (hash-put! supp-until sk clamped))))))
                                   (hash-keys smap))))
                             (when (or (hash-table? tmap1) (hash-table? tmap2))
                               (with-completion-fifo-gate mu
                                 (markov-restore-json! markov-tbl tmap1 tmap2)))
                             (when (hash-table? cmap)
                               (for-each
                                 (lambda (reg)
                                   (when (and (string? reg) (> (string-length reg) 0))
                                     (let* ((ent (hash-get cmap reg))
                                            (uv  (and (hash-table? ent) (hash-get ent "utility_x100")))
                                            (ev  (and (hash-table? ent) (hash-get ent "evidence_count")))
                                            (lg  (and (hash-table? ent) (hash-get ent "last_gen")))
                                            (st  (and (hash-table? ent)
                                                      (%json-hash->champion-strategy (hash-get ent "strategy")))))
                                       (when (and st (integer? uv))
                                         (let ((res  (:- (.@ st host-reserve-bytes) :integer))
                                               (cd   (:- (.@ st cooldown-epochs) :fixnum))
                                               (ulp? (:- (.@ st ulp0-clean?) :boolean))
                                               (u    (max 50 (min 200 uv)))
                                               (en   (if (and (integer? ev) (> ev 0)) (min 64 ev) 1))
                                               (eg   (if (and (integer? lg) (>= lg 0)) (min lg nowg) nowg))
                                               (skey (%suppression-key reg st)))
                                           (when (and ulp? (>= res min-res) (fx>= cd min-cd))
                                             (let ((blocked?
                                                    (with-completion-fifo-gate mu
                                                      (let ((sexp (hash-get supp-until skey)))
                                                        (if (and (integer? sexp) (< nowg sexp))
                                                          #t
                                                          (let* ((old   (hash-get champs reg))
                                                                 (old-u (if (vector? old) (aged-u old nowg) 0)))
                                                            (when (or (not old) (>= u old-u))
                                                              (ensure-ch! reg nowg)
                                                              (hash-put! champs reg (vector st u en eg))
                                                              (set! cnt (fx+ cnt 1)))
                                                            #f))))))
                                               (when blocked?
                                                 (atomic-fxbox-fetch-add! antiflap-b 1 (memory-order relaxed))))))))))
                                 (hash-keys cmap))))
                           (when (fx> cnt 0)
                             (atomic-fxbox-fetch-add! restored-b cnt (memory-order relaxed)))
                           cnt))))
    (.mix (.o name: mut-name
              rules: rule-list
              .classify:
                (lambda (extra-metrics)
                  (classify-workload-regime rule-list extra-metrics))
              .record-transition!:
                (lambda ((from-reg : :string) (to-reg : :string) (prev-reg : :string := ""))
                  (with-completion-fifo-gate mu
                    (markov-record-local! markov-tbl prev-reg from-reg to-reg))
                  (void))
              ;; Anti-Sybil bounded federated Markov transition hint seeding (1st-order `"to"` OR
              ;; 2nd-order `"prev=>to"`, `ContextualMarkovFederatedBounds.lean` Thms 3, 8 & 11):
              ;; uses row-scoped drift self-thaw (`drifting-rows`) so ONLY rows that missed locally
              ;; thaw while unrelated settled rows remain 100% locked behind the authority shield!
              .seed-federated-transition!:
                (lambda ((from-reg : :string) (hint : :string)
                         (weight : :integer := 1) (origin-id : :string := ""))
                  (let ((granted (with-completion-fifo-gate mu
                                   (markov-seed-federated-hint! markov-tbl from-reg hint weight origin-id #f))))
                    (if granted
                      (begin
                        (atomic-fxbox-fetch-add! fedtx-b 1 (memory-order relaxed))
                        #t)
                      #f)))
              ;; Round-robin gossip hint selector: 1st-order `"next"` if confident, else 2nd-order `"prev=>next"`.
              .next-gossip-transition-hint:
                (lambda ((from-reg : :string)
                         (min-obs : :integer := eff-pobs)
                         (min-conf-x100 : :integer := eff-pconf))
                  (with-completion-fifo-gate mu
                    (markov-next-gossip-hint! markov-tbl from-reg min-obs min-conf-x100)))
              .predict-next-regime:
                (lambda ((from-reg : :string)
                         (min-obs : :integer := eff-pobs)
                         (min-conf-x100 : :integer := eff-pconf)
                         (prev-reg : :string := ""))
                  (let-values (((pred conf tot _ord)
                                (with-completion-fifo-gate mu
                                  (markov-predict-backoff markov-tbl prev-reg from-reg min-obs min-conf-x100))))
                    (values pred conf tot)))
              .advance-gen!:
                (lambda ((delta : :fixnum := 1))
                  (let ((d (if (fx> delta 0) delta 0)))
                    (if (fx> d 0)
                      (fx+ d (atomic-fxbox-fetch-add! gen-b d (memory-order acquire-release)))
                      (cur-gen))))
              .record-confirmed!:
                (lambda (strat extra-metrics (utility-x100 : :integer := 100)
                         (min-res : :integer := 0) (ev-count : :integer := 1))
                  (let* ((reg  (classify-workload-regime rule-list extra-metrics))
                         (lw   (strategy-lane-weights strat))
                         (res  (:- (.@ strat host-reserve-bytes) :integer))
                         (ulp? (:- (.@ strat ulp0-clean?) :boolean))
                         (u    (max 50 (min 200 utility-x100)))
                         (incn (max 1 (min 64 ev-count)))
                         (nowg (fx+ 1 (atomic-fxbox-fetch-add! gen-b 1 (memory-order acquire-release)))))
                    (with-completion-fifo-gate mu
                      (let ((prev (atomic-box-ref last-reg-b)))
                        (when (not (string=? prev reg))
                          (atomic-box-set! prev2-reg-b prev)
                          (atomic-box-set! last-reg-b reg)))
                      (if (not (and ulp? (>= res min-res) (lane-weights-valid? lw)))
                        #f
                        (begin
                          (hash-remove! supp-until (%suppression-key reg strat))
                          (let* ((old   (hash-get champs reg))
                                 (same? (and (vector? old) (%strategy-same-identity? (vector-ref old 0) strat)))
                                 (old-u (if (vector? old) (aged-u old nowg) 0))
                                 (keep? (or (not old) same? (>= u old-u))))
                            (when keep?
                              (ensure-ch! reg nowg)
                              (let ((new-en (if same?
                                              (min 64 (+ (:- (vector-ref old 2) :integer) incn))
                                              incn))
                                    (new-u  (if same? (max u old-u) u)))
                                (hash-put! champs reg (vector strat new-u new-en nowg))))
                            keep?))))))
              ;; Self-invalidation on regression rollback (Lean 4 Consensus Thm 15) +
              ;; installs anti-flapping cooldown to block lagging peer re-seeds (Aging/AntiFlap Thm 2)!
              .invalidate-on-rollback!:
                (lambda (failed-strat (extra-metrics #f))
                  (let* ((nowg      (fx+ 1 (atomic-fxbox-fetch-add! gen-b 1 (memory-order acquire-release))))
                         (prestage? (eq? (:- (.@ failed-strat name) :symbol) 'predictive-regime-prestage))
                         (evicted
                          (with-completion-fifo-gate mu
                            (when prestage?
                              (let ((pr (atomic-box-ref pend-row-b)))
                                (atomic-box-set! pend-pred-b #f)
                                (atomic-box-set! pend-row-b #f)
                                (when (string? pr)
                                  (markov-mark-row-drift! markov-tbl pr))))
                            (let ((ev 0))
                              (if (hash-table? extra-metrics)
                                (let* ((reg (classify-workload-regime rule-list extra-metrics))
                                       (hit (hash-get champs reg))
                                       (sk  (%suppression-key reg failed-strat)))
                                  (when (> eff-cd 0)
                                    (bound-supp! sk nowg)
                                    (hash-put! supp-until sk (+ nowg eff-cd)))
                                  (when (and (vector? hit) (%strategy-same-identity? (vector-ref hit 0) failed-strat))
                                    (hash-remove! champs reg)
                                    (set! ev (fx+ ev 1))))
                                (for-each
                                  (lambda (reg)
                                    (let ((hit (hash-get champs reg)))
                                      (when (and (vector? hit) (%strategy-same-identity? (vector-ref hit 0) failed-strat))
                                        (when (> eff-cd 0)
                                          (let ((sk (%suppression-key reg failed-strat)))
                                            (bound-supp! sk nowg)
                                            (hash-put! supp-until sk (+ nowg eff-cd))))
                                        (hash-remove! champs reg)
                                        (set! ev (fx+ ev 1)))))
                                  (hash-keys champs)))
                              ev))))
                    (when prestage?
                      (feedback-pa! #f))
                    (when (fx> evicted 0)
                      (atomic-fxbox-fetch-add! inval-b evicted (memory-order relaxed)))
                    evicted))
              ;; Zero-shot cross-node federated regime pre-warming (Consensus Thm 17 + Aging/AntiFlap Thm 2):
              ;; enforces active anti-flapping cooldown, strictly positive shrunk utility > 100, and local safety!
              .seed-federated-champion!:
                (lambda ((regime-sig : :string) strat (shrunk-u-x100 : :integer)
                         (min-res : :integer := 0) (min-cd : :fixnum := 1) (ev-count : :integer := 2))
                  (let* ((lw   (strategy-lane-weights strat))
                         (res  (:- (.@ strat host-reserve-bytes) :integer))
                         (cd   (:- (.@ strat cooldown-epochs) :fixnum))
                         (ulp? (:- (.@ strat ulp0-clean?) :boolean))
                         (u    (max 50 (min 200 shrunk-u-x100)))
                         (en   (max 1 (min 64 ev-count)))
                         (nowg (cur-gen)))
                    (if (not (and (> (string-length regime-sig) 0)
                                  (> u 100)
                                  ulp?
                                  (>= res min-res)
                                  (fx>= cd min-cd)
                                  (lane-weights-valid? lw)))
                      #f
                      (let ((skey (%suppression-key regime-sig strat)))
                        (let-values (((blocked? keep?)
                                      (with-completion-fifo-gate mu
                                        (let ((exp (hash-get supp-until skey)))
                                          (cond
                                           ((and (integer? exp) (< nowg exp))
                                            (values #t #f))
                                           (else
                                            (when (integer? exp) (hash-remove! supp-until skey))
                                            (let* ((old   (hash-get champs regime-sig))
                                                   (old-u (if (vector? old) (aged-u old nowg) 0)))
                                              (if (or (not old) (> u old-u))
                                                (begin
                                                  (ensure-ch! regime-sig nowg)
                                                  (hash-put! champs regime-sig (vector strat u en nowg))
                                                  (values #f #t))
                                                (values #f #f)))))))))
                          (when blocked?
                            (atomic-fxbox-fetch-add! antiflap-b 1 (memory-order relaxed)))
                          (when keep?
                            (atomic-fxbox-fetch-add! fedseed-b 1 (memory-order relaxed)))
                          keep?)))))
              .export-hash:
                (lambda () (export-impl))
              .restore-hash!:
                (lambda (h (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (restore-impl h min-res min-cd))
              .save-json!:
                (lambda ((path : :string))
                  (let* ((data (export-impl))
                         (seq  (fx+ 1 (atomic-fxbox-fetch-add! %rcm-tmp-seq-b 1 (memory-order relaxed))))
                         (tmp  (string-append path ".rcm." (number->string (host-process-current-pid)) "." (number->string seq) ".tmp"))
                         (ok?  #f))
                    (try
                      (host-storage-call-with-output-file (list path: tmp truncate: #t)
                        (lambda (p) (write-json p data) (force-output p)))
                      (host-storage-rename-file tmp path)
                      (set! ok? #t)
                      #t
                      (finally
                        (unless ok?
                          (with-catch %regime-champion-memory-record-fault-false!
                            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))
              .load-json!:
                (lambda ((path : :string) (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (if (not (host-storage-file-exists? path))
                    0
                    (let ((res (with-catch (lambda (e) (cons 'err e))
                                 (lambda ()
                                   (cons 'ok
                                         (host-storage-call-with-input-file path
                                           (lambda (p) (read-json p %regime-json-read-opts))))))))
                      (if (and (eq? (car res) 'ok) (hash-table? (cdr res)))
                        (restore-impl (cdr res) min-res min-cd)
                        (begin
                          (atomic-fxbox-fetch-add! load-faults-b 1 (memory-order acquire-release))
                          0)))))
              .propose:
                (lambda (inc win min-res min-cd extra add!)
                  (let* ((reg  (classify-workload-regime rule-list extra))
                         (nowg (cur-gen))
                         (tok  (max 1 (overclock-telemetry-window-tok-s win)))
                         (ha   (overclock-telemetry-window-host-avail-bytes win))
                         (ilw  (strategy-lane-weights inc)))
                    (let-values (((hit cur-a pred-reg pred-conf next-hit act-row fb-hit)
                                  (with-completion-fifo-gate mu
                                    (let* ((prev     (atomic-box-ref last-reg-b))
                                           (prev2    (atomic-box-ref prev2-reg-b))
                                           (cur-prev prev2)
                                           (fb       'none))
                                      (when (not (string=? prev reg))
                                        (markov-record-local! markov-tbl prev2 prev reg)
                                        (atomic-box-set! prev2-reg-b prev)
                                        (atomic-box-set! last-reg-b reg)
                                        (set! cur-prev prev)
                                        (let ((pp (atomic-box-ref pend-pred-b))
                                              (pr (atomic-box-ref pend-row-b)))
                                          (when (string? pp)
                                            (let ((hit? (string=? pp reg)))
                                              (atomic-box-set! pend-pred-b #f)
                                              (atomic-box-set! pend-row-b #f)
                                              (when (string? pr)
                                                (if hit?
                                                  (markov-clear-row-drift! markov-tbl pr)
                                                  (markov-mark-row-drift! markov-tbl pr)))
                                              (set! fb hit?)))))
                                      (let ((hit   (hash-get champs reg))
                                            (cur-a (cur-pa)))
                                        (let-values (((pred-reg pred-conf _tot active-ord)
                                                      (if (> max-pa 0)
                                                        (markov-predict-backoff markov-tbl cur-prev reg eff-pobs eff-pconf)
                                                        (values #f 0 0 0))))
                                          (when (and pred-reg (= active-ord 2))
                                            (atomic-fxbox-fetch-add! o2hits-b 1 (memory-order relaxed)))
                                          (let ((next-hit (and pred-reg (hash-get champs pred-reg)))
                                                (act-row  (and pred-reg
                                                               (if (= active-ord 2)
                                                                 (markov-tx2-key cur-prev reg)
                                                                 reg))))
                                            (values hit cur-a pred-reg pred-conf next-hit act-row fb))))))))
                      (unless (eq? fb-hit 'none)
                        (set! cur-a (feedback-pa! fb-hit)))
                      (when (vector? hit)
                        (let* ((ch   (vector-ref hit 0))
                               (cu   (aged-u hit nowg))
                               (clw  (strategy-lane-weights ch))
                               (ccd  (:- (.@ ch cooldown-epochs) :fixnum))
                               (cres (:- (.@ ch host-reserve-bytes) :integer))
                               (culp (:- (.@ ch ulp0-clean?) :boolean))
                               (same? (string=? (canonical-lane-weights-key clw)
                                                (canonical-lane-weights-key ilw))))
                          (cond
                           ;; 1. Reactive O(1) exact recall when incumbent differs from current regime champion
                           ((and culp (>= cres min-res) (>= ccd min-cd)
                                 (lane-weights-valid? clw) (not same?))
                            (atomic-fxbox-fetch-add! recalls-b 1 (memory-order relaxed))
                            (add! (:- (.@ ch name) :symbol)
                                  clw ccd cres
                                  (calibrate-predicted-tok-s tok (if (> cu 105) cu 115))
                                  ha))
                           ;; 2. Proactive Markov convex-blend pre-staging with confidence-modulated adaptive alpha!
                           ((and same? (> cur-a 0) (vector? next-hit))
                            (let* ((nch   (vector-ref next-hit 0))
                                   (nu    (aged-u next-hit nowg))
                                   (nlw   (strategy-lane-weights nch))
                                   (ncd   (max ccd (:- (.@ nch cooldown-epochs) :fixnum)))
                                   (nres  (max cres (:- (.@ nch host-reserve-bytes) :integer)))
                                   (nulp  (:- (.@ nch ulp0-clean?) :boolean))
                                   (eff-a (scale-alpha-by-confidence-x100 cur-a pred-conf))
                                   (blw   (blend-lane-weights-convex clw nlw eff-a)))
                              (cond
                               ((and culp nulp (>= nres min-res) (>= ncd min-cd)
                                     (lane-weights-valid? blw)
                                     (not (string=? (canonical-lane-weights-key blw)
                                                    (canonical-lane-weights-key ilw))))
                                (with-completion-fifo-gate mu
                                  (atomic-box-set! pend-pred-b pred-reg)
                                  (atomic-box-set! pend-row-b act-row))
                                (atomic-fxbox-fetch-add! prestage-b 1 (memory-order relaxed))
                                (add! 'predictive-regime-prestage
                                      blw ncd nres
                                      (calibrate-predicted-tok-s tok (if (> nu 108) nu 112))
                                      ha))
                               ;; Sub-quantum zero-delta blend: still arm shadow probe under mu
                               ((and culp nulp (>= nres min-res) (>= ncd min-cd)
                                     (string? pred-reg))
                                (let ((armed?
                                       (with-completion-fifo-gate mu
                                         (if (not (equal? (atomic-box-ref pend-pred-b) pred-reg))
                                           (begin
                                             (atomic-box-set! pend-pred-b pred-reg)
                                             (atomic-box-set! pend-row-b act-row)
                                             #t)
                                           #f))))
                                  (when armed?
                                    (atomic-fxbox-fetch-add! shprobe-b 1 (memory-order relaxed))))))))
                           ;; 3. Zero-overhead shadow prediction probe when `cur-a == 0`
                           ((and same? (= cur-a 0) (> max-pa 0) (vector? next-hit) (string? pred-reg))
                            (let ((armed?
                                   (with-completion-fifo-gate mu
                                     (if (not (equal? (atomic-box-ref pend-pred-b) pred-reg))
                                       (begin
                                         (atomic-box-set! pend-pred-b pred-reg)
                                         (atomic-box-set! pend-row-b act-row)
                                         #t)
                                       #f))))
                              (when armed?
                                (atomic-fxbox-fetch-add! shprobe-b 1 (memory-order relaxed)))))))))))
              ;; Deterministic sorted export of `(regime-sig strat aged-utility-x100 evidence-count)`
              ;; for evidence-weighted Anti-Entropy sync (`Aging/AntiFlap Thms 1 & 3`).
              .list-champions:
                (lambda ()
                  (let ((nowg (cur-gen)))
                    (with-completion-fifo-gate mu
                      (let ((sorted (%sort-strings (hash-keys champs))))
                        (map (lambda (r)
                               (let ((ent (hash-get champs r)))
                                 (list r (vector-ref ent 0) (aged-u ent nowg) (vector-ref ent 2))))
                             sorted)))))
              ;; Byzantine-resilient quorum negative-evidence suppression (Consensus Thms 19-20) +
              ;; installs anti-flapping suppression cooldown blocking lagging Anti-Entropy re-seeds!
              .suppress-federated-champion!:
                (lambda ((regime-sig : :string) strat (shrunk-u-x100 : :integer)
                         (corroborating-peers : :integer) (min-quorum : :integer := 2))
                  (let ((eff-q (if (>= min-quorum 2) min-quorum 2)))
                    (if (not (and (> (string-length regime-sig) 0)
                                  (< shrunk-u-x100 100)
                                  (>= corroborating-peers eff-q)))
                      #f
                      (let* ((nowg (cur-gen))
                             (evicted?
                              (with-completion-fifo-gate mu
                                (when (> eff-cd 0)
                                  (let ((sk (%suppression-key regime-sig strat)))
                                    (bound-supp! sk nowg)
                                    (hash-put! supp-until sk (+ nowg eff-cd))))
                                (let ((hit (hash-get champs regime-sig)))
                                  (if (and (vector? hit) (%strategy-same-identity? (vector-ref hit 0) strat))
                                    (begin (hash-remove! champs regime-sig) #t)
                                    #f)))))
                        (when evicted?
                          (atomic-fxbox-fetch-add! fedsupp-b 1 (memory-order relaxed)))
                        evicted?))))
              .snapshot:
                (lambda ()
                  (let ((nowg (cur-gen)))
                    (let-values (((cnt regs syb confb thaws drows dtexp t1r t1ev t2r t2ev act-cd last-reg)
                                  (with-completion-fifo-gate mu
                                    (let ((act 0))
                                      (for-each
                                        (lambda (sk)
                                          (let ((exp (hash-get supp-until sk)))
                                            (when (and (integer? exp) (< nowg exp))
                                              (set! act (fx+ act 1)))))
                                        (hash-keys supp-until))
                                      (values (hash-length champs)
                                              (hash-keys champs)
                                              (markov-sybil-blocks markov-tbl)
                                              (markov-conflict-blocks markov-tbl)
                                              (markov-shield-thaws markov-tbl)
                                              (markov-drifting-row-count markov-tbl)
                                              (markov-drift-ttl-expirations markov-tbl)
                                              (markov-tx1-row-count markov-tbl)
                                              (markov-tx1-evictions markov-tbl)
                                              (markov-tx2-row-count markov-tbl)
                                              (markov-tx2-evictions markov-tbl)
                                              act
                                              (atomic-box-ref last-reg-b))))))
                      (hash ("champions_count"              cnt)
                            ("logical_gen"                  nowg)
                            ("active_suppression_cooldowns" act-cd)
                            ("effective_prestage_alpha_x100" (cur-pa))
                            ("recalls_total"                (atomic-fxbox-ref recalls-b (memory-order acquire)))
                            ("proactive_prestages_total"    (atomic-fxbox-ref prestage-b (memory-order acquire)))
                            ("prestage_hits_total"          (atomic-fxbox-ref phits-b (memory-order acquire)))
                            ("prestage_misses_total"        (atomic-fxbox-ref pmiss-b (memory-order acquire)))
                            ("shadow_probes_total"          (atomic-fxbox-ref shprobe-b (memory-order acquire)))
                            ("federated_tx_seeds_total"     (atomic-fxbox-ref fedtx-b (memory-order acquire)))
                            ("markov_order2_hits_total"     (atomic-fxbox-ref o2hits-b (memory-order acquire)))
                            ("fed_tx_sybil_blocks_total"    syb)
                            ("fed_conflict_blocks_total"    confb)
                            ("fed_shield_thaws_total"       thaws)
                            ("drifting_rows_count"          drows)
                            ("drift_ttl_expirations_total"  dtexp)
                            ("tx1_rows_count"               t1r)
                            ("tx1_evictions_total"          t1ev)
                            ("tx2_rows_count"               t2r)
                            ("tx2_evictions_total"          t2ev)
                            ("champion_evictions_total"     (atomic-fxbox-ref chev-b (memory-order acquire)))
                            ("invalidations_total"          (atomic-fxbox-ref inval-b (memory-order acquire)))
                            ("federated_seeds_total"        (atomic-fxbox-ref fedseed-b (memory-order acquire)))
                            ("federated_suppressions_total" (atomic-fxbox-ref fedsupp-b (memory-order acquire)))
                            ("antiflap_blocks_total"        (atomic-fxbox-ref antiflap-b (memory-order acquire)))
                            ("restored_total"               (atomic-fxbox-ref restored-b (memory-order acquire)))
                            ("load_faults_total"            (atomic-fxbox-ref load-faults-b (memory-order acquire)))
                            ("last_regime"                  last-reg)
                            ("regimes"                      regs))))))
          EvolutionMutatorProto.)))
