;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   ConfigEvolutionDriver
;;;
;;; Closed-loop case-adaptive self-evolution driver over `Runtime.config`:
;;;   - Shadow-isolated Pareto candidate evaluation with base-generation CAS promotion
;;;   - Enforces verified quality and host jitter <= 15% guard without mutating live traffic
;;;   - Converged onto `completion-fifo-gate` (`with-completion-fifo-gate`) and
;;;     `:std/sync/atomic` (`atomic-fxbox`) — ZERO raw mutex locking, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution
        "config-guard.ss"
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
;; Four orthogonal `Runtime.Config` evolution obligations (`contract`, `jitter`, `pareto`, `cas`):
(def +cfg-evo-obl-deps+ (u64vector #b0001 #b0010 #b0100 #b1000))
(def +cfg-evo-full-cert-mask+ #b1111)

(defstruct config-evo-driver
  (rt
   evo
   winners-ht
   trials-af
   promotions-af
   auto-rollbacks-af
   contract-rejected-af
   stutter-blocked-af
   goodhart-blocked-af
   pareto-non-improving-af
   stale-base-gen-af
   unverified-leaks-af
   proof-recerts-af
   winners-mutex)
  transparent: #t)

(def (make-config-evolution-driver rt)
  (make-config-evo-driver
    rt
    (evolution-governor-create 1 10000 32768 64)
    (make-hash-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-completion-fifo-gate 'config-evolution-driver)))

(def (config-evo-runtime drv)
  (config-evo-driver-rt drv))

(def (%case-key domain-id case-id) (cons domain-id case-id))

(def (config-evo-case-winner-json drv domain-id case-id)
  (let ((rec (with-completion-fifo-gate (config-evo-driver-winners-mutex drv)
               (hash-get (config-evo-driver-winners-ht drv) (%case-key domain-id case-id)))))
    (and rec (vector-ref rec 2))))

(def (config-evo-case-best-score drv domain-id case-id)
  (let ((rec (with-completion-fifo-gate (config-evo-driver-winners-mutex drv)
               (hash-get (config-evo-driver-winners-ht drv) (%case-key domain-id case-id)))))
    (if rec (vector-ref rec 0) -1)))

;; Persist winning Evolution partial JSON delta atomically inside the confined
;; `(evolution "...")` path declared in `<config-dir>/interface.ss` (or a safe
;; confined `<dir>/evolution/<dom>-<case>.json` fallback).
(def (%persist-evolution-leaf! rt domain-id case-id json-str)
  (let* ((declared (dynamic-config-declared-evolution-path rt domain-id))
         (dir      (dynamic-config-dir rt))
         (path
           (cond
            ((and (string? declared) (fx> (string-length declared) 0))
             (if (and (string? dir) (fx> (string-length dir) 0))
               (config-confine-path! dir declared "evolution-leaf")
               declared))
            ((and (string? dir) (fx> (string-length dir) 0)
                  (config-safe-identifier-symbol? domain-id)
                  (config-safe-identifier-symbol? case-id))
             (config-confine-path!
               dir
               (string-append "evolution/"
                              (symbol->string domain-id) "-"
                              (symbol->string case-id) ".json")
               "evolution-leaf"))
            (else #f))))
    (when path
      (config-atomic-write-string! path json-str))))

(def (%non-empty-diagnostic info fallback)
  (cond
   ((and (string? info) (fx> (string-length info) 0)) info)
   ((symbol? info) (symbol->string info))
   ((and info (not (boolean? info))) (with-output-to-string "" (lambda () (write info))))
   (else fallback)))

;; Shadow-isolated Pareto candidate evaluation with base-generation CAS promotion.
(def (config-evo-trial-candidate!
       drv domain-id case-id json-patch-or-f scheme-overlay-or-f trial-fn)
  (let ((rt  (config-evo-driver-rt drv))
        (evo (config-evo-driver-evo drv))
        (ht  (config-evo-driver-winners-ht drv)))
    (unless (dynamic-config-runtime? rt)
      (error "config-evo-trial-candidate!: invalid dynamic-config-runtime handle" rt))
    (atomic-fxbox-fetch-add! (config-evo-driver-trials-af drv) 1 (memory-order relaxed))
    (let-values (((sh-ok? base-gen sh-or-err)
                  (dynamic-config-eval-shadow-candidate
                    rt domain-id json-patch-or-f scheme-overlay-or-f)))
      (if (not sh-ok?)
        (begin
          (atomic-fxbox-fetch-add! (config-evo-driver-contract-rejected-af drv) 1 (memory-order relaxed))
          (values 'contract-rejected base-gen
                  (%non-empty-diagnostic sh-or-err "shadow evolution candidate rejected by contract")))
        (let* ((sh-gen   (vector-ref sh-or-err 0))
               (sh-proto (vector-ref sh-or-err 1))
               (sh-desc  (vector-ref sh-or-err 2))
               (mu       (config-evo-driver-winners-mutex drv))
               (trial-res
                 (with-catch
                   (lambda (e)
                     (cons 'err (call-with-output-string (lambda (p) (display-exception e p)))))
                   (lambda ()
                     (let-values (((verified? jitter-pct score-milli energy-uj ram-kib)
                                   (trial-fn sh-gen sh-proto sh-desc)))
                       (cons 'ok (vector verified? jitter-pct score-milli energy-uj ram-kib)))))))
          (if (eq? (car trial-res) 'err)
            (begin
              (atomic-fxbox-fetch-add! (config-evo-driver-auto-rollbacks-af drv) 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! (config-evo-driver-goodhart-blocked-af drv) 1 (memory-order relaxed))
              (values 'goodhart-rolled-back (dynamic-config-active-gen rt domain-id)
                      (%non-empty-diagnostic (cdr trial-res) "trial callback raised exception")))
            (let* ((tv          (cdr trial-res))
                   (verified?   (vector-ref tv 0))
                   (jitter-pct  (vector-ref tv 1))
                   (score-milli (vector-ref tv 2))
                   (energy-uj   (vector-ref tv 3))
                   (ram-kib     (vector-ref tv 4)))
              (let-values (((metrics-ok? reject-kind reject-msg)
                            (config-verify-trial-metrics
                              verified? jitter-pct score-milli energy-uj ram-kib
                              +CFG-EVO-MAX-HOST-JITTER-PCT+)))
                (if (not metrics-ok?)
                  (begin
                    (atomic-fxbox-fetch-add! (config-evo-driver-auto-rollbacks-af drv) 1 (memory-order relaxed))
                    (cond
                     ((eq? reject-kind 'stutter-rolled-back)
                      (atomic-fxbox-fetch-add! (config-evo-driver-stutter-blocked-af drv) 1 (memory-order relaxed)))
                     ((eq? reject-kind 'pareto-rolled-back)
                      (atomic-fxbox-fetch-add! (config-evo-driver-pareto-non-improving-af drv) 1 (memory-order relaxed)))
                     (else
                      (atomic-fxbox-fetch-add! (config-evo-driver-goodhart-blocked-af drv) 1 (memory-order relaxed))))
                    (values reject-kind (dynamic-config-active-gen rt domain-id) reject-msg))
                  (let-values (((pareto-ok? gov-ok?)
                                (with-completion-fifo-gate mu
                                  (let* ((rec       (hash-get ht (%case-key domain-id case-id)))
                                         (prev-best (if rec (vector-ref rec 0) -1))
                                         (p-ok?     (fx> score-milli prev-best)))
                                    (evolution-governor-advance-epoch! evo)
                                    (let ((g-ok? (evolution-governor-evaluate!
                                                   evo 1 #t (evolution-governor-epoch evo) #t
                                                   (if p-ok?
                                                     (fx+ (evolution-governor-milestones evo) 1)
                                                     (evolution-governor-milestones evo))
                                                   0 energy-uj ram-kib)))
                                      (values p-ok? g-ok?))))))
                    (if (not (and pareto-ok? gov-ok?))
                      (begin
                        (atomic-fxbox-fetch-add! (config-evo-driver-auto-rollbacks-af drv) 1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! (config-evo-driver-pareto-non-improving-af drv) 1 (memory-order relaxed))
                        (values 'pareto-rolled-back (dynamic-config-active-gen rt domain-id)
                                "non-improving pareto shadow candidate rejected without mutating live head"))
                      ;; Sub-20-ns `FormalProofKernelCap.` `closePending` selective re-certification gate
                      (let* ((pk-active? (if (active-formal-proof-kernel-capability) #t #f))
                             (touched-m  (fxior (if json-patch-or-f #b0111 0)
                                                (if scheme-overlay-or-f #b1111 #b0111)))
                             (pend-m     (if pk-active?
                                           (formal-proof-kernel-pending-mask +cfg-evo-obl-deps+ touched-m)
                                           touched-m))
                             (cert-m     (if pk-active?
                                           (formal-proof-kernel-close-pending-mask
                                             +cfg-evo-full-cert-mask+ +cfg-evo-full-cert-mask+
                                             pend-m +cfg-evo-full-cert-mask+)
                                           +cfg-evo-full-cert-mask+)))
                        (if (not (fx= cert-m +cfg-evo-full-cert-mask+))
                          (begin
                            (atomic-fxbox-fetch-add! (config-evo-driver-contract-rejected-af drv) 1 (memory-order relaxed))
                            (values 'contract-rejected (dynamic-config-active-gen rt domain-id)
                                    "FormalProofKernelCap closePending failed closed on shadow candidate"))
                          (begin
                            (when pk-active?
                              (atomic-fxbox-fetch-add! (config-evo-driver-proof-recerts-af drv) 1 (memory-order relaxed)))
                            (let-values (((prom-ok? win-gen prom-info)
                                          (dynamic-config-promote-if-gen! rt domain-id base-gen sh-or-err)))
                              (if (not prom-ok?)
                                (begin
                                  (atomic-fxbox-fetch-add! (config-evo-driver-stale-base-gen-af drv) 1 (memory-order relaxed))
                                  (values 'stale-base-gen-conflict win-gen
                                          (%non-empty-diagnostic prom-info "concurrent operator reload invalidated shadow base-gen")))
                                (let* ((win-delta (or json-patch-or-f (dynamic-config-export-json-string rt domain-id)))
                                       (win-json  (dynamic-config-export-json-string rt domain-id))
                                       (recorded-best?
                                         (with-completion-fifo-gate mu
                                           (let* ((k   (%case-key domain-id case-id))
                                                  (cur (hash-get ht k)))
                                             ;; Strictly monotonic winner commit: never regress best score.
                                             (if (or (not cur) (fx> score-milli (vector-ref cur 0)))
                                               (begin
                                                 (hash-put! ht k (vector score-milli win-gen win-json))
                                                 #t)
                                               #f)))))
                                  (when recorded-best?
                                    (%persist-evolution-leaf! rt domain-id case-id win-delta))
                                  (atomic-fxbox-fetch-add! (config-evo-driver-promotions-af drv) 1 (memory-order relaxed))
                                  (values 'promoted win-gen win-json))))))))))))))))))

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
  (let* ((evo (config-evo-driver-evo drv))
         (gh  (with-completion-fifo-gate (config-evo-driver-winners-mutex drv)
                (evolution-governor-goodhart-accepted evo))))
    (list (cons 'trials-total (atomic-fxbox-ref (config-evo-driver-trials-af drv) (memory-order acquire)))
          (cons 'promotions (atomic-fxbox-ref (config-evo-driver-promotions-af drv) (memory-order acquire)))
          (cons 'auto-rollbacks (atomic-fxbox-ref (config-evo-driver-auto-rollbacks-af drv) (memory-order acquire)))
          (cons 'contract-rejected (atomic-fxbox-ref (config-evo-driver-contract-rejected-af drv) (memory-order acquire)))
          (cons 'stutter-blocked (atomic-fxbox-ref (config-evo-driver-stutter-blocked-af drv) (memory-order acquire)))
          (cons 'goodhart-blocked (atomic-fxbox-ref (config-evo-driver-goodhart-blocked-af drv) (memory-order acquire)))
          (cons 'pareto-non-improving (atomic-fxbox-ref (config-evo-driver-pareto-non-improving-af drv) (memory-order acquire)))
          (cons 'stale-base-gen-conflicts (atomic-fxbox-ref (config-evo-driver-stale-base-gen-af drv) (memory-order acquire)))
          (cons 'unverified-trial-traffic-leaks (atomic-fxbox-ref (config-evo-driver-unverified-leaks-af drv) (memory-order acquire)))
          (cons 'proof-recertifications (atomic-fxbox-ref (config-evo-driver-proof-recerts-af drv) (memory-order acquire)))
          (cons 'm7-goodhart-accepted gh))))
