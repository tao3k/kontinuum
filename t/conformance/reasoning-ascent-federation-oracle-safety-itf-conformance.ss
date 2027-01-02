;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/ascent-evolution-federation-oracle.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle)

(include "conformance-funflow-runner.ss")

(.def (ReasoningAscentFederationOracleSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-ascent-federation-oracle-safety"
  source-path:          "reasoning/evolution/ascent-evolution-federation-oracle.ss"
  boundary-probe-id:    "reasoning-ascent-federation-oracle-safety:bounds"
  concurrency-probe-id: "reasoning-ascent-federation-oracle-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Exhaustive 32-state truth-table verification of O(1) Datalog-backed UCAN quota LUT
    (let lp ((bits 0))
      (when (fx< bits 32)
        (let* ((reg?   (not (fx= (fxand bits 16) 0)))
               (rev?   (not (fx= (fxand bits 8) 0)))
               (subj?  (not (fx= (fxand bits 4) 0)))
               (scope? (not (fx= (fxand bits 2) 0)))
               (quota? (not (fx= (fxand bits 1) 0)))
               (idx    (ascent-quota-state-index reg? rev? subj? scope? quota?)))
          (cf-assert-eq! "idx-bijection" idx bits)
          (let-values (((ok? reason bp?)
                        (ascent-verify-tenant-quota-admission reg? rev? subj? scope? quota?)))
            (cond
             ((not reg?)
              (cf-assert-false! "q-unreg-ok" ok?)
              (cf-assert-true!  "q-unreg-r"  (string=? reason "tenant-not-registered"))
              (cf-assert-false! "q-unreg-bp" bp?))
             (rev?
              (cf-assert-false! "q-rev-ok"   ok?)
              (cf-assert-true!  "q-rev-r"    (string=? reason "tenant-ucan-revoked"))
              (cf-assert-false! "q-rev-bp"   bp?))
             (subj?
              (cf-assert-false! "q-subj-ok"  ok?)
              (cf-assert-true!  "q-subj-r"   (string=? reason "tenant-ucan-subject-mismatch"))
              (cf-assert-false! "q-subj-bp"  bp?))
             (scope?
              (cf-assert-false! "q-scope-ok" ok?)
              (cf-assert-true!  "q-scope-r"  (string=? reason "tenant-subcluster-scope-blocked"))
              (cf-assert-false! "q-scope-bp" bp?))
             (quota?
              (cf-assert-false! "q-bp-ok"    ok?)
              (cf-assert-true!  "q-bp-r"     (string=? reason "tenant-quota-backpressure"))
              (cf-assert-true!  "q-bp-bp"    bp?))
             (else
              (cf-assert-true!  "q-adm-ok"   ok?)
              (cf-assert-true!  "q-adm-r"    (string=? reason "admitted"))
              (cf-assert-false! "q-adm-bp"   bp?)))))
        (lp (fx+ bits 1))))

    ;; 2. Fail-closed peer fact record validator
    (cf-assert-true!  "pf-empty-ok"  (ascent-peer-fact-valid? '()))
    (cf-assert-true!  "pf-alist-ok"  (ascent-peer-fact-valid? '((role-ok? . #t) (bridged? . #f))))
    (cf-assert-false! "pf-non-list"  (ascent-peer-fact-valid? #f))
    (cf-assert-false! "pf-improper"  (ascent-peer-fact-valid? (cons '(role-ok? . #t) 'tail)))
    (cf-assert-false! "pf-bad-cell"  (ascent-peer-fact-valid? '(not-a-pair)))
    (cf-assert-false! "pf-bad-key"   (ascent-peer-fact-valid? '(("str-key" . #t))))

    ;; 3. Full 11-peer federation eligibility (all 9 flags + duplicate-key first-wins + malformed fail-closed)
    (let* ((facts
            (list
              '((role-ok? . #t) (role-ok? . #f) (same-subcluster? . #t)) ;; 0: eligible (first-wins!)
              '((role-ok? . #t) (same-subcluster? . #f) (bridged? . #t)) ;; 1: foreign bridged
              '((role-ok? . #t) (same-subcluster? . #f) (bridged? . #f)) ;; 2: unbridged foreign
              '((role-ok? . #t) (quarantined? . #t))                     ;; 3: quarantined
              '((role-ok? . #t) (revoked? . #t))                         ;; 4: revoked
              '((role-ok? . #t) (fenced? . #t))                          ;; 5: fenced
              '((role-ok? . #t) (over-limit? . #t))                      ;; 6: over-limit
              '((role-ok? . #t) (tenant-ok? . #f))                       ;; 7: cross-tenant
              '((role-ok? . #t) (excluded? . #t))                        ;; 8: excluded
              '((role-ok? . #f))                                         ;; 9: role mismatch
              'corrupted-non-alist-record))                              ;; 10: malformed -> fail-closed blocked!
           (fed   (ascent-verify-federation-peer-eligibility facts defederated-sovereign?: #f))
           (defed (ascent-verify-federation-peer-eligibility facts defederated-sovereign?: #t))
           (bad-l (ascent-verify-federation-peer-eligibility 'not-a-list)))
      (cf-assert-eq!    "fed-eng"     (cdr (assq 'engine fed)) 'gerbil-ascent)
      (cf-assert-true!  "fed-eligs"   (equal? (cdr (assq 'eligible-indices fed)) '(0 1)))
      (cf-assert-false! "fed-defed"   (cdr (assq 'defederated-blocked? fed)))
      (cf-assert-true!  "fed-xt"      (cdr (assq 'cross-tenant-blocked? fed)))
      (cf-assert-eq!    "fed-qr"      (cdr (assq 'quarantined-or-revoked fed)) 2)
      (cf-assert-true!  "defed-eligs" (equal? (cdr (assq 'eligible-indices defed)) '(0)))
      (cf-assert-true!  "defed-blk"   (cdr (assq 'defederated-blocked? defed)))
      (cf-assert-true!  "badl-empty"  (null? (cdr (assq 'eligible-indices bad-l))))
      ;; Index membership helper boundaries
      (cf-assert-true!  "mem-0"       (ascent-federation-index-member? 0 '(0 1)))
      (cf-assert-true!  "mem-1"       (ascent-federation-index-member? 1 '(0 1)))
      (cf-assert-false! "mem-miss"    (ascent-federation-index-member? 2 '(0 1)))
      (cf-assert-false! "mem-early"   (ascent-federation-index-member? 1 '(2 4)))
      (cf-assert-false! "mem-neg"     (ascent-federation-index-member? -1 '(0 1)))
      (cf-assert-false! "mem-nonfix"  (ascent-federation-index-member? "0" '(0 1)))))

  state-check!:
  (lambda (st _idx)
    (let* ((bits  (cf-jint  (cf-jref st "quotaStateBits")))
           (adm   (cf-jbool (cf-jref st "admitted")))
           (bp    (cf-jbool (cf-jref st "backpressure")))
           (uo    (cf-jbool (cf-jref st "unsafeObserved")))
           (reg?   (not (fx= (fxand bits 16) 0)))
           (rev?   (not (fx= (fxand bits 8) 0)))
           (subj?  (not (fx= (fxand bits 4) 0)))
           (scope? (not (fx= (fxand bits 2) 0)))
           (quota? (not (fx= (fxand bits 1) 0))))
      (cf-assert-false! "st-no-unsafe" uo)
      (let-values (((ok? _r bp-out?)
                    (ascent-verify-tenant-quota-admission reg? rev? subj? scope? quota?)))
        (cf-assert-eq! "st-adm" ok? adm)
        (cf-assert-eq! "st-bp"  bp-out? bp))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((bits   (fxmodulo (fx+ wid it) 32))
           (reg?   (not (fx= (fxand bits 16) 0)))
           (rev?   (not (fx= (fxand bits 8) 0)))
           (subj?  (not (fx= (fxand bits 4) 0)))
           (scope? (not (fx= (fxand bits 2) 0)))
           (quota? (not (fx= (fxand bits 1) 0))))
      (let-values (((ok? _r bp?)
                    (ascent-verify-tenant-quota-admission reg? rev? subj? scope? quota?)))
        (cf-assert-eq! "w-adm" ok? (fx= bits 16))
        (cf-assert-eq! "w-bp"  bp? (fx= bits 17)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((bits   (cf-jint (cf-jref final-st "quotaStateBits")))
           (reg?   (not (fx= (fxand bits 16) 0)))
           (rev?   (not (fx= (fxand bits 8) 0)))
           (subj?  (not (fx= (fxand bits 4) 0)))
           (scope? (not (fx= (fxand bits 2) 0)))
           (quota? (not (fx= (fxand bits 1) 0))))
      (let-values (((ok? _r _bp?)
                    (ascent-verify-tenant-quota-admission reg? rev? subj? scope? quota?)))
        (cf-assert-false! "attack-revoked-denied" ok?))
      (let ((res (ascent-verify-federation-peer-eligibility (list 'malformed-entry))))
        (cf-assert-true! "attack-malformed-excluded"
          (null? (cdr (assq 'eligible-indices res))))))))

(def (main . args)
  (conformance-funflow-main! ReasoningAscentFederationOracleSafetySpec. args))
