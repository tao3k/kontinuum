;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Evolution Domain Module: Open Contextual Regime Champion Memory
;;; (`runtime/evolution/regime-champion-memory.ss`, ADR-0074 Phases 41–44).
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
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop)

(export classify-workload-regime
        age-utility-toward-neutral-x100
        make-regime-champion-memory)

(def %regime-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%sort-strings (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      acc
      (let ((s (car rem)))
        (let ins ((ys acc) (pre '()))
          (if (or (null? ys) (string<=? s (car ys)))
            (lp (cdr rem) (append (reverse pre) (cons s ys)))
            (ins (cdr ys) (cons (car ys) pre))))))))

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
(def (make-regime-champion-memory (rule-list : :list)
                                  (mut-name : :symbol := 'regime-champion-recall)
                                  (aging-half-life : :integer := 64)
                                  (suppress-cooldown : :integer := 8))
  (let* ((mu           (make-mutex 'kont-regime-champ))
         (champs       (make-hash-table))
         (supp-until   (make-hash-table))
         (gen-b        (make-atomic-fxbox 0))
         (recalls-b    (make-atomic-fxbox 0))
         (inval-b      (make-atomic-fxbox 0))
         (fedseed-b    (make-atomic-fxbox 0))
         (fedsupp-b    (make-atomic-fxbox 0))
         (antiflap-b   (make-atomic-fxbox 0))
         (restored-b   (make-atomic-fxbox 0))
         (last-reg-b   (box "steady"))
         (eff-hl       (if (> aging-half-life 0) aging-half-life 64))
         (eff-cd       (if (> suppress-cooldown 0) suppress-cooldown 0))
         (cur-gen      (lambda () (atomic-fxbox-ref gen-b (memory-order acquire))))
         (aged-u       (lambda (ent now-g)
                         (age-utility-toward-neutral-x100
                           (:- (vector-ref ent 1) :integer)
                           (max 0 (- now-g (:- (vector-ref ent 3) :integer)))
                           eff-hl)))
         (export-impl  (lambda ()
                         (let ((cmap (make-hash-table))
                               (smap (make-hash-table))
                               (nowg (cur-gen)))
                           (mutex-lock! mu)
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
                           (mutex-unlock! mu)
                           (hash ("version"          2)
                                 ("logical_gen"      nowg)
                                 ("champions"        cmap)
                                 ("suppressed_until" smap)))))
         (restore-impl (lambda (h min-res min-cd)
                         (let ((cmap (and (hash-table? h) (hash-get h "champions")))
                               (smap (and (hash-table? h) (hash-get h "suppressed_until")))
                               (lgen (and (hash-table? h) (hash-get h "logical_gen")))
                               (cnt  0))
                           (when (and (fixnum? lgen) (> lgen (cur-gen)))
                             (atomic-fxbox-set! gen-b lgen (memory-order release)))
                           (let ((nowg (cur-gen)))
                             (when (hash-table? smap)
                               (mutex-lock! mu)
                               (for-each
                                 (lambda (sk)
                                   (let ((exp (hash-get smap sk)))
                                     (when (and (string? sk) (integer? exp) (> exp nowg))
                                       (let ((prev (hash-get supp-until sk)))
                                         (when (or (not (integer? prev)) (> exp prev))
                                           (hash-put! supp-until sk exp))))))
                                 (hash-keys smap))
                               (mutex-unlock! mu))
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
                                               (eg   (if (and (integer? lg) (>= lg 0)) lg nowg)))
                                           (when (and ulp? (>= res min-res) (fx>= cd min-cd))
                                             (mutex-lock! mu)
                                             (let* ((old   (hash-get champs reg))
                                                    (old-u (if (vector? old) (aged-u old nowg) 0)))
                                               (when (or (not old) (>= u old-u))
                                                 (hash-put! champs reg (vector st u en eg))
                                                 (set! cnt (fx+ cnt 1))))
                                             (mutex-unlock! mu)))))))
                                 (hash-keys cmap))))
                           (when (fx> cnt 0)
                             (atomic-fxbox-fetch-add! restored-b cnt (memory-order relaxed)))
                           cnt))))
    (.mix (.o name: mut-name
              rules: rule-list
              .classify:
                (lambda (extra-metrics)
                  (classify-workload-regime rule-list extra-metrics))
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
                    (set-box! last-reg-b reg)
                    (if (not (and ulp? (>= res min-res) (lane-weights-valid? lw)))
                      #f
                      (begin
                        (mutex-lock! mu)
                        (hash-remove! supp-until (%suppression-key reg strat))
                        (let* ((old   (hash-get champs reg))
                               (same? (and (vector? old) (%strategy-same-identity? (vector-ref old 0) strat)))
                               (old-u (if (vector? old) (aged-u old nowg) 0))
                               (keep? (or (not old) same? (>= u old-u))))
                          (when keep?
                            (let ((new-en (if same?
                                            (min 64 (+ (:- (vector-ref old 2) :integer) incn))
                                            incn))
                                  (new-u  (if same? (max u old-u) u)))
                              (hash-put! champs reg (vector strat new-u new-en nowg))))
                          (mutex-unlock! mu)
                          keep?)))))
              ;; Self-invalidation on regression rollback (Lean 4 Consensus Thm 15) +
              ;; installs anti-flapping cooldown to block lagging peer re-seeds (Aging/AntiFlap Thm 2)!
              .invalidate-on-rollback!:
                (lambda (failed-strat (extra-metrics #f))
                  (let ((evicted 0)
                        (nowg    (fx+ 1 (atomic-fxbox-fetch-add! gen-b 1 (memory-order acquire-release)))))
                    (mutex-lock! mu)
                    (if (hash-table? extra-metrics)
                      (let* ((reg (classify-workload-regime rule-list extra-metrics))
                             (hit (hash-get champs reg)))
                        (when (> eff-cd 0)
                          (hash-put! supp-until (%suppression-key reg failed-strat) (+ nowg eff-cd)))
                        (when (and (vector? hit) (%strategy-same-identity? (vector-ref hit 0) failed-strat))
                          (hash-remove! champs reg)
                          (set! evicted (fx+ evicted 1))))
                      (for-each
                        (lambda (reg)
                          (let ((hit (hash-get champs reg)))
                            (when (and (vector? hit) (%strategy-same-identity? (vector-ref hit 0) failed-strat))
                              (when (> eff-cd 0)
                                (hash-put! supp-until (%suppression-key reg failed-strat) (+ nowg eff-cd)))
                              (hash-remove! champs reg)
                              (set! evicted (fx+ evicted 1)))))
                        (hash-keys champs)))
                    (mutex-unlock! mu)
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
                      (let ((skey (%suppression-key regime-sig strat))
                            (blocked? #f)
                            (keep? #f))
                        (mutex-lock! mu)
                        (let ((exp (hash-get supp-until skey)))
                          (cond
                           ((and (integer? exp) (< nowg exp))
                            (set! blocked? #t))
                           (else
                            (when (integer? exp) (hash-remove! supp-until skey))
                            (let* ((old   (hash-get champs regime-sig))
                                   (old-u (if (vector? old) (aged-u old nowg) 0)))
                              (when (or (not old) (> u old-u))
                                (hash-put! champs regime-sig (vector strat u en nowg))
                                (set! keep? #t))))))
                        (mutex-unlock! mu)
                        (when blocked?
                          (atomic-fxbox-fetch-add! antiflap-b 1 (memory-order relaxed)))
                        (when keep?
                          (atomic-fxbox-fetch-add! fedseed-b 1 (memory-order relaxed)))
                        keep?))))
              .export-hash:
                (lambda () (export-impl))
              .restore-hash!:
                (lambda (h (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (restore-impl h min-res min-cd))
              .save-json!:
                (lambda ((path : :string))
                  (let ((tmp  (string-append path ".tmp"))
                        (data (export-impl)))
                    (call-with-output-file tmp (lambda (p) (write-json p data)))
                    (rename-file tmp path)
                    #t))
              .load-json!:
                (lambda ((path : :string) (min-res : :integer := 0) (min-cd : :fixnum := 1))
                  (if (not (file-exists? path))
                    0
                    (let ((h (with-catch (lambda (_) #f)
                               (lambda ()
                                 (call-with-input-file path
                                   (lambda (p) (read-json p %regime-json-read-opts)))))))
                      (if (hash-table? h) (restore-impl h min-res min-cd) 0))))
              .propose:
                (lambda (inc win min-res min-cd extra add!)
                  (let ((reg  (classify-workload-regime rule-list extra))
                        (nowg (cur-gen)))
                    (set-box! last-reg-b reg)
                    (mutex-lock! mu)
                    (let ((hit (hash-get champs reg)))
                      (mutex-unlock! mu)
                      (when (vector? hit)
                        (let* ((ch   (vector-ref hit 0))
                               (cu   (aged-u hit nowg))
                               (clw  (strategy-lane-weights ch))
                               (ilw  (strategy-lane-weights inc))
                               (ccd  (:- (.@ ch cooldown-epochs) :fixnum))
                               (cres (:- (.@ ch host-reserve-bytes) :integer))
                               (culp (:- (.@ ch ulp0-clean?) :boolean))
                               (tok  (max 1 (overclock-telemetry-window-tok-s win)))
                               (ha   (overclock-telemetry-window-host-avail-bytes win)))
                          (when (and culp
                                     (>= cres min-res)
                                     (>= ccd min-cd)
                                     (lane-weights-valid? clw)
                                     (not (string=? (canonical-lane-weights-key clw)
                                                    (canonical-lane-weights-key ilw))))
                            (atomic-fxbox-fetch-add! recalls-b 1 (memory-order relaxed))
                            (add! (:- (.@ ch name) :symbol)
                                  clw ccd cres
                                  (calibrate-predicted-tok-s tok (if (> cu 105) cu 115))
                                  ha)))))))
              ;; Deterministic sorted export of `(regime-sig strat aged-utility-x100 evidence-count)`
              ;; for evidence-weighted Anti-Entropy sync (`Aging/AntiFlap Thms 1 & 3`).
              .list-champions:
                (lambda ()
                  (let ((nowg (cur-gen)))
                    (mutex-lock! mu)
                    (let* ((sorted (%sort-strings (hash-keys champs)))
                           (out (map (lambda (r)
                                       (let ((ent (hash-get champs r)))
                                         (list r (vector-ref ent 0) (aged-u ent nowg) (vector-ref ent 2))))
                                     sorted)))
                      (mutex-unlock! mu)
                      out)))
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
                      (let ((evicted? #f)
                            (nowg     (cur-gen)))
                        (mutex-lock! mu)
                        (when (> eff-cd 0)
                          (hash-put! supp-until (%suppression-key regime-sig strat) (+ nowg eff-cd)))
                        (let ((hit (hash-get champs regime-sig)))
                          (when (and (vector? hit) (%strategy-same-identity? (vector-ref hit 0) strat))
                            (hash-remove! champs regime-sig)
                            (set! evicted? #t)))
                        (mutex-unlock! mu)
                        (when evicted?
                          (atomic-fxbox-fetch-add! fedsupp-b 1 (memory-order relaxed)))
                        evicted?))))
              .snapshot:
                (lambda ()
                  (let ((nowg (cur-gen))
                        (act-cd 0))
                    (mutex-lock! mu)
                    (let ((cnt  (hash-length champs))
                          (regs (hash-keys champs)))
                      (for-each
                        (lambda (sk)
                          (let ((exp (hash-get supp-until sk)))
                            (when (and (integer? exp) (< nowg exp))
                              (set! act-cd (fx+ act-cd 1)))))
                        (hash-keys supp-until))
                      (mutex-unlock! mu)
                      (hash ("champions_count"              cnt)
                            ("logical_gen"                  nowg)
                            ("active_suppression_cooldowns" act-cd)
                            ("recalls_total"                (atomic-fxbox-ref recalls-b (memory-order acquire)))
                            ("invalidations_total"          (atomic-fxbox-ref inval-b (memory-order acquire)))
                            ("federated_seeds_total"        (atomic-fxbox-ref fedseed-b (memory-order acquire)))
                            ("federated_suppressions_total" (atomic-fxbox-ref fedsupp-b (memory-order acquire)))
                            ("antiflap_blocks_total"        (atomic-fxbox-ref antiflap-b (memory-order acquire)))
                            ("restored_total"               (atomic-fxbox-ref restored-b (memory-order acquire)))
                            ("last_regime"                  (unbox last-reg-b))
                            ("regimes"                      regs))))))
          EvolutionMutatorProto.)))
