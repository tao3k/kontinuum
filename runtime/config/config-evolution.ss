;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop Case-Adaptive Self-Evolution Driver over `Runtime.config`
;;; (`runtime/config/config-evolution.ss`, Ceilings XXI & XXVII):
;;;
;;; Lets the Agent / LLM self-tune and self-optimize its `json-proto` + native
;;; Scheme POO configuration for each `(machine, case-id)` directly inside
;;; `--config-dir/domains/<domain>/evolution/<case-id>.json`, while:
;;;   - NEVER weakening `Profiles.Config` GovernanceFloor or touching cold slots
;;;   - NEVER overriding explicit human user locks in `cases/<case-id>.json`
;;;   - Enforcing Defect M7 verified quality + Host-Jitter `<= 15%` auto-rollback
;;;   - Guaranteeing `weight_reloads == 0` and `torn_reads == 0`.
;;;
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI.

(import :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        "dynamic-config.ss")

(export
  +CFG-EVO-MAX-HOST-JITTER-PCT+
  make-config-evolution-driver
  config-evo-runtime
  config-evo-trial-candidate!
  config-evo-adapt-case!
  config-evo-case-winner-json
  config-evo-case-best-score
  config-evo-summary)

(def +CFG-EVO-MAX-HOST-JITTER-PCT+ 15)

(def (make-config-evolution-driver rt)
  (vector rt
          (evolution-governor-create 1 10000 32768 64)
          (make-hash-table)
          (make-s64vector 9 0)
          (make-mutex 'config-evolution-driver)))

(def (config-evo-runtime drv) (vector-ref drv 0))

(def (%case-key domain-id case-id) (cons domain-id case-id))

(def (config-evo-case-winner-json drv domain-id case-id)
  (let ((mu (vector-ref drv 4))
        (ht (vector-ref drv 2)))
    (mutex-lock! mu)
    (let ((rec (hash-get ht (%case-key domain-id case-id))))
      (mutex-unlock! mu)
      (and rec (vector-ref rec 2)))))

(def (config-evo-case-best-score drv domain-id case-id)
  (let ((mu (vector-ref drv 4))
        (ht (vector-ref drv 2)))
    (mutex-lock! mu)
    (let ((rec (hash-get ht (%case-key domain-id case-id))))
      (mutex-unlock! mu)
      (if rec (vector-ref rec 0) -1))))

;; Persist winning Evolution partial JSON delta into the `(evolution "...")`
;; path declared in `<config-dir>/interface.ss` (or default `<dir>/evolution/<dom>-<case>.json`).
;; Zero rigid folder constraints; NEVER overwrites user files!
(def (%persist-evolution-leaf! rt domain-id case-id json-str)
  (let* ((declared (dynamic-config-declared-evolution-path rt domain-id))
         (dir      (dynamic-config-dir rt))
         (path     (or declared
                       (and (string? dir) (fx> (string-length dir) 0)
                            (path-expand (string-append "evolution/"
                                                        (symbol->string domain-id) "-"
                                                        (symbol->string case-id) ".json")
                                         dir)))))
    (when path
      (let ((pdir (path-directory path)))
        (unless (file-exists? pdir) (create-directory* pdir)))
      (call-with-output-file path (lambda (p) (display json-str p)))
      path)))

(def (%non-empty-diagnostic info fallback)
  (cond
   ((and (string? info) (fx> (string-length info) 0)) info)
   ((symbol? info) (symbol->string info))
   ((and info (not (boolean? info))) (with-output-to-string "" (lambda () (write info))))
   (else fallback)))

;; Ceiling XXX (M22b): Shadow-isolated Pareto candidate evaluation with
;; base-generation CAS promotion (`unverified_trial_traffic_leaks == 0`,
;; `rollback_corruptions == 0`, `weight_reloads == 0`).
(def (config-evo-trial-candidate!
       drv domain-id case-id json-patch-or-f scheme-overlay-or-f trial-fn)
  (let* ((rt   (vector-ref drv 0))
         (evo  (vector-ref drv 1))
         (ht   (vector-ref drv 2))
         (ctrs (vector-ref drv 3))
         (mu   (vector-ref drv 4)))
    (unless (vector? rt)
      (error "config-evo-trial-candidate!: invalid dynamic-config-runtime handle (did you unpack `(let-values (((rt _) (bootstrap-serve-dynamic-config! ...))) ...)`?)" rt))
    (s64vector-set! ctrs 0 (fx+ (s64vector-ref ctrs 0) 1))
    (let-values (((sh-ok? base-gen sh-or-err)
                  (dynamic-config-eval-shadow-candidate
                    rt domain-id json-patch-or-f scheme-overlay-or-f)))
      (if (not sh-ok?)
        (begin
          (s64vector-set! ctrs 3 (fx+ (s64vector-ref ctrs 3) 1))
          (values 'contract-rejected base-gen
                  (%non-empty-diagnostic sh-or-err "shadow evolution candidate rejected by contract")))
        (let* ((sh-gen   (vector-ref sh-or-err 0))
               (sh-proto (vector-ref sh-or-err 1))
               (sh-desc  (vector-ref sh-or-err 2)))
          (let-values (((verified? jitter-pct score-milli energy-uj ram-kib)
                        (trial-fn sh-gen sh-proto sh-desc)))
            (let* ((prev-best  (config-evo-case-best-score drv domain-id case-id))
                   (pareto-ok? (fx> score-milli prev-best))
                   (jitter-ok? (fx<= jitter-pct +CFG-EVO-MAX-HOST-JITTER-PCT+))
                   (_sync      (evolution-governor-advance-epoch! evo))
                   (m7-ok?     (evolution-governor-evaluate!
                                 evo 1 #t (evolution-governor-epoch evo) verified?
                                 (if pareto-ok? (fx+ (evolution-governor-milestones evo) 1)
                                     (evolution-governor-milestones evo))
                                 (if verified? 0 1)
                                 energy-uj ram-kib)))
              (cond
               ((not verified?)
                (s64vector-set! ctrs 2 (fx+ (s64vector-ref ctrs 2) 1))
                (s64vector-set! ctrs 5 (fx+ (s64vector-ref ctrs 5) 1))
                (values 'goodhart-rolled-back (dynamic-config-active-gen rt domain-id)
                        "unverified/goodhart shadow candidate rejected without mutating live head"))
               ((not jitter-ok?)
                (s64vector-set! ctrs 2 (fx+ (s64vector-ref ctrs 2) 1))
                (s64vector-set! ctrs 4 (fx+ (s64vector-ref ctrs 4) 1))
                (values 'stutter-rolled-back (dynamic-config-active-gen rt domain-id)
                        "host-jitter > 15% shadow candidate rejected without mutating live head"))
               ((not (and pareto-ok? m7-ok?))
                (s64vector-set! ctrs 2 (fx+ (s64vector-ref ctrs 2) 1))
                (s64vector-set! ctrs 6 (fx+ (s64vector-ref ctrs 6) 1))
                (values 'pareto-rolled-back (dynamic-config-active-gen rt domain-id)
                        "non-improving pareto shadow candidate rejected without mutating live head"))
               (else
                (let-values (((prom-ok? win-gen prom-info)
                              (dynamic-config-promote-if-gen! rt domain-id base-gen sh-or-err)))
                  (if (not prom-ok?)
                    (begin
                      (s64vector-set! ctrs 7 (fx+ (s64vector-ref ctrs 7) 1))
                      (values 'stale-base-gen-conflict win-gen
                              (%non-empty-diagnostic prom-info "concurrent operator reload invalidated shadow base-gen")))
                    (let ((win-delta (or json-patch-or-f (dynamic-config-export-json-string rt domain-id)))
                          (win-json  (dynamic-config-export-json-string rt domain-id)))
                      (%persist-evolution-leaf! rt domain-id case-id win-delta)
                      (mutex-lock! mu)
                      (hash-put! ht (%case-key domain-id case-id)
                                 (vector score-milli win-gen win-json))
                      (mutex-unlock! mu)
                      (s64vector-set! ctrs 1 (fx+ (s64vector-ref ctrs 1) 1))
                      (values 'promoted win-gen win-json)))))))))))))

(def (config-evo-adapt-case! drv domain-id case-id candidates trial-fn)
  (let lp ((cs candidates) (trace '()))
    (if (null? cs)
      (reverse trace)
      (let* ((c      (car cs))
             (label  (vector-ref c 0))
             (jpatch (vector-ref c 1))
             (spatch (vector-ref c 2)))
        (let-values (((st gen detail)
                      (config-evo-trial-candidate!
                        drv domain-id case-id jpatch spatch trial-fn)))
          (lp (cdr cs) (cons (list label st gen detail) trace)))))))

(def (config-evo-summary drv)
  (let ((evo  (vector-ref drv 1))
        (ctrs (vector-ref drv 3)))
    (list (cons 'trials-total (s64vector-ref ctrs 0))
          (cons 'promotions (s64vector-ref ctrs 1))
          (cons 'auto-rollbacks (s64vector-ref ctrs 2))
          (cons 'contract-rejected (s64vector-ref ctrs 3))
          (cons 'stutter-blocked (s64vector-ref ctrs 4))
          (cons 'goodhart-blocked (s64vector-ref ctrs 5))
          (cons 'pareto-non-improving (s64vector-ref ctrs 6))
          (cons 'stale-base-gen-conflicts (s64vector-ref ctrs 7))
          (cons 'unverified-trial-traffic-leaks (s64vector-ref ctrs 8))
          (cons 'm7-goodhart-accepted (evolution-governor-goodhart-accepted evo)))))
