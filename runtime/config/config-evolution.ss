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
          (make-s64vector 7 0)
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

(def (config-evo-trial-candidate!
       drv domain-id case-id json-patch-or-f scheme-overlay-or-f trial-fn)
  (let* ((rt   (vector-ref drv 0))
         (evo  (vector-ref drv 1))
         (ht   (vector-ref drv 2))
         (ctrs (vector-ref drv 3))
         (mu   (vector-ref drv 4))
         (applied 0))
    (unless (vector? rt)
      (error "config-evo-trial-candidate!: invalid dynamic-config-runtime handle (did you unpack `(let-values (((rt _) (bootstrap-serve-dynamic-config! ...))) ...)`?)" rt))
    (s64vector-set! ctrs 0 (fx+ (s64vector-ref ctrs 0) 1))
    (let-values (((j-ok? j-gen j-info)
                  (if (string? json-patch-or-f)
                    (dynamic-config-reload-evolution-json! rt domain-id json-patch-or-f)
                    (values #t (dynamic-config-active-gen rt domain-id) 0.0))))
      (if (not j-ok?)
        (begin
          (s64vector-set! ctrs 3 (fx+ (s64vector-ref ctrs 3) 1))
          ;; M17: zero opaque rejections — always emit a non-empty diagnostic reason!
          (values 'contract-rejected j-gen
                  (%non-empty-diagnostic j-info "json-proto evolution candidate rejected by contract")))
        (begin
          (when (string? json-patch-or-f) (set! applied (fx+ applied 1)))
          (let-values (((s-ok? s-gen s-info)
                        (if (string? scheme-overlay-or-f)
                          (dynamic-config-reload-scheme! rt domain-id scheme-overlay-or-f)
                          (values #t j-gen 0.0))))
            (if (not s-ok?)
              (begin
                (when (fx> applied 0) (dynamic-config-rollback! rt domain-id))
                (s64vector-set! ctrs 3 (fx+ (s64vector-ref ctrs 3) 1))
                (values 'contract-rejected (dynamic-config-active-gen rt domain-id)
                        (%non-empty-diagnostic s-info "scheme overlay evolution candidate rejected by contract")))
              (begin
                (when (string? scheme-overlay-or-f) (set! applied (fx+ applied 1)))
                (let-values (((verified? jitter-pct score-milli energy-uj ram-kib)
                              (dynamic-config-with-pinned
                                rt domain-id
                                (lambda (gen proto desc) (trial-fn gen proto desc)))))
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
                      (do ((i 0 (fx+ i 1))) ((fx>= i applied))
                        (dynamic-config-rollback! rt domain-id))
                      (s64vector-set! ctrs 2 (fx+ (s64vector-ref ctrs 2) 1))
                      (s64vector-set! ctrs 5 (fx+ (s64vector-ref ctrs 5) 1))
                      (values 'goodhart-rolled-back (dynamic-config-active-gen rt domain-id)
                              "unverified/goodhart candidate auto-rolled-back"))
                     ((not jitter-ok?)
                      (do ((i 0 (fx+ i 1))) ((fx>= i applied))
                        (dynamic-config-rollback! rt domain-id))
                      (s64vector-set! ctrs 2 (fx+ (s64vector-ref ctrs 2) 1))
                      (s64vector-set! ctrs 4 (fx+ (s64vector-ref ctrs 4) 1))
                      (values 'stutter-rolled-back (dynamic-config-active-gen rt domain-id)
                              "host-jitter > 15% auto-rolled-back"))
                     ((not (and pareto-ok? m7-ok?))
                      (do ((i 0 (fx+ i 1))) ((fx>= i applied))
                        (dynamic-config-rollback! rt domain-id))
                      (s64vector-set! ctrs 2 (fx+ (s64vector-ref ctrs 2) 1))
                      (s64vector-set! ctrs 6 (fx+ (s64vector-ref ctrs 6) 1))
                      (values 'pareto-rolled-back (dynamic-config-active-gen rt domain-id)
                              "non-improving pareto candidate auto-rolled-back"))
                     (else
                      (let ((win-delta (or json-patch-or-f (dynamic-config-export-json-string rt domain-id)))
                            (win-json  (dynamic-config-export-json-string rt domain-id))
                            (win-gen   (dynamic-config-active-gen rt domain-id)))
                        ;; Persist ONLY the partial json-proto delta into `evolution/<case>.json`
                        ;; so absent keys never shadow user/base/Scheme slots!
                        (%persist-evolution-leaf! rt domain-id case-id win-delta)
                        (mutex-lock! mu)
                        (hash-put! ht (%case-key domain-id case-id)
                                   (vector score-milli win-gen win-json))
                        (mutex-unlock! mu)
                        (s64vector-set! ctrs 1 (fx+ (s64vector-ref ctrs 1) 1))
                        (values 'promoted win-gen win-json))))))))))))))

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
          (cons 'm7-goodhart-accepted (evolution-governor-goodhart-accepted evo)))))
