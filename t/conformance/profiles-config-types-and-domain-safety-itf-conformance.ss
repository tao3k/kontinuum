;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/config/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/config/types)

(include "conformance-funflow-runner.ss")

(def (%mk-active-domain dom-id ver cold aliases retired)
  (.o (:: @ ConfigDomainBase.)
      domain-id: dom-id
      schema-version: ver
      cold-slots: cold
      slot-aliases: aliases
      retired-slots: retired))

(.def (ProfilesConfigTypesAndDomainSpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-config-types-and-domain-safety"
  source-path:          "profiles/config/types.ss"
  boundary-probe-id:    "profiles-config-types-and-domain-safety:bounds"
  concurrency-probe-id: "profiles-config-types-and-domain-safety:p8-storm"
  attack-probe-id:      "profiles-config-types-and-domain-safety:attack:self-alias-or-retired-hit"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((kc  (cf-jint (cf-jref st "kindCode")))
           (ver (cf-jint (cf-jref st "schemaVersion"))))
      (cond
       ((fx= kc 0)
        (let ((d (%mk-active-domain 'serving ver '(policy-bits)
                                    (list (cons 'old-slot (cons 'new-slot #f)))
                                    (list (cons 'dead-slot (cons "retired" 'new-slot))))))
          (cf-assert-eq! "replay-kind-act" (config-domain-kind d) 'domain-active)
          (cf-assert-true! "replay-act-coh" (config-domain-active-coherent? d))
          (cf-assert-true! "replay-act-type" (element? ConfigDomainActiveType d))))
       ((fx= kc 1)
        (let ((a (make-config-domain-alias 'serving "redirected")))
          (cf-assert-eq! "replay-kind-ali" (config-domain-kind a) 'domain-alias)
          (cf-assert-true! "replay-ali-val" (config-domain-alias-valid? a))
          (cf-assert-true! "replay-ali-type" (element? ConfigDomainAliasType a))))
       (else
        (let ((r (make-config-domain-retired "retired" 'serving)))
          (cf-assert-eq! "replay-kind-ret" (config-domain-kind r) 'domain-retired)
          (cf-assert-true! "replay-ret-val" (config-domain-retired-valid? r))
          (cf-assert-true! "replay-ret-type" (element? ConfigDomainRetiredType r)))))))

  boundary-check!:
  (lambda ()
    (let ((empty-sym (string->symbol "")))
      ;; 1. Base prototypes & O(1) kind classifier
      (cf-assert-eq! "kind-base" (config-domain-kind ConfigDomainBase.) 'domain-active)
      (cf-assert-eq! "kind-alias-base" (config-domain-kind ConfigDomainAlias.) 'domain-alias)
      (cf-assert-eq! "kind-ret-base" (config-domain-kind ConfigDomainRetired.) 'domain-retired)
      (cf-assert-false! "kind-nonobj" (config-domain-kind 42))
      (cf-assert-false! "kind-noslot" (config-domain-kind (.o foo: 1)))
      (cf-assert-false! "kind-unknown" (config-domain-kind (.o kind: 'bogus)))
      (cf-assert-false! "kind-nonsym" (config-domain-kind (.o kind: "domain-active")))

      ;; 2. Active domain coherence & slot-alias / retired-slot cross-checks
      (cf-assert-true! "base-active" (config-domain-active? ConfigDomainBase.))
      (cf-assert-false! "base-not-concrete" (config-domain-active-coherent? ConfigDomainBase.))
      (cf-assert-true! "concrete-active-xf"
        (config-domain-active-coherent?
          (%mk-active-domain 'serving 2 '(policy-bits)
            (list (cons 'slice-ms (cons 'slice-us (lambda (v) v))))
            (list (cons 'dead-slot (cons "removed" 'slice-us))
                  (cons 'dead-no-repl (cons "removed" #f))))))
      ;; Reject forged active domains
      (cf-assert-false! "act-empty-id" (config-domain-active? (%mk-active-domain empty-sym 1 '() '() '())))
      (cf-assert-false! "act-zero-ver" (config-domain-active? (%mk-active-domain 'serving 0 '() '() '())))
      (cf-assert-false! "act-neg-ver" (config-domain-active? (%mk-active-domain 'serving -1 '() '() '())))
      (cf-assert-false! "act-nonfx-ver" (config-domain-active? (%mk-active-domain 'serving "1" '() '() '())))
      (cf-assert-false! "act-bad-cold-nonlist" (config-domain-active? (%mk-active-domain 'serving 1 42 '() '())))
      (cf-assert-false! "act-bad-cold-elem" (config-domain-active? (%mk-active-domain 'serving 1 '("x") '() '())))
      (cf-assert-false! "act-bad-cold-empty" (config-domain-active? (%mk-active-domain 'serving 1 (list empty-sym) '() '())))
      (cf-assert-false! "act-self-alias"
        (config-domain-active? (%mk-active-domain 'serving 1 '() (list (cons 'a (cons 'a #f))) '())))
      (cf-assert-false! "act-alias-to-retired"
        (config-domain-active?
          (%mk-active-domain 'serving 1 '()
            (list (cons 'old-a (cons 'dead-b #f)))
            (list (cons 'dead-b (cons "gone" #f))))))
      (cf-assert-false! "act-alias-bad-xf"
        (config-domain-active? (%mk-active-domain 'serving 1 '() (list (cons 'a (cons 'b 42))) '())))
      (cf-assert-false! "act-alias-improper"
        (config-domain-active? (%mk-active-domain 'serving 1 '() 42 '())))
      (cf-assert-false! "act-alias-nonpair"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '(42) '())))
      (cf-assert-false! "act-alias-empty-old"
        (config-domain-active? (%mk-active-domain 'serving 1 '() (list (cons empty-sym (cons 'b #f))) '())))
      (cf-assert-false! "act-alias-bad-spec"
        (config-domain-active? (%mk-active-domain 'serving 1 '() (list (cons 'a 'b)) '())))
      (cf-assert-false! "act-alias-empty-new"
        (config-domain-active? (%mk-active-domain 'serving 1 '() (list (cons 'a (cons empty-sym #f))) '())))
      (cf-assert-false! "act-ret-improper"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() 42)))
      (cf-assert-false! "act-ret-nonpair"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() '(42))))
      (cf-assert-false! "act-ret-empty-key"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() (list (cons empty-sym (cons "why" #f))))))
      (cf-assert-false! "act-ret-bad-spec"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() (list (cons 'old "why")))))
      (cf-assert-false! "act-ret-empty-why"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() (list (cons 'old (cons "" #f))))))
      (cf-assert-false! "act-ret-self-repl"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() (list (cons 'old (cons "why" 'old))))))
      (cf-assert-false! "act-ret-bad-repl"
        (config-domain-active? (%mk-active-domain 'serving 1 '() '() (list (cons 'old (cons "why" 123))))))
      (cf-assert-false! "act-missing-slot"
        (config-domain-active? (.o kind: 'domain-active domain-id: 'x)))

      ;; 3. Alias & Retired constructors + validators
      (let ((a (make-config-domain-alias 'serving))
            (r1 (make-config-domain-retired "retired"))
            (r2 (make-config-domain-retired "retired" 'serving)))
        (cf-assert-true! "alias-valid" (config-domain-alias-valid? a))
        (cf-assert-false! "alias-base-not-valid" (config-domain-alias-valid? ConfigDomainAlias.))
        (cf-assert-true! "alias-base-kind" (config-domain-alias? ConfigDomainAlias.))
        (cf-assert-false! "alias-missing-slot" (config-domain-alias? (.o kind: 'domain-alias target: 'x)))
        (cf-assert-true! "ret-valid-false" (config-domain-retired-valid? r1))
        (cf-assert-true! "ret-valid-sym" (config-domain-retired-valid? r2))
        (cf-assert-false! "ret-base-not-valid" (config-domain-retired-valid? ConfigDomainRetired.))
        (cf-assert-true! "ret-base-kind" (config-domain-retired? ConfigDomainRetired.))
        (cf-assert-false! "ret-missing-slot" (config-domain-retired? (.o kind: 'domain-retired reason: "x"))))
      ;; Reject invalid alias/retired constructor args
      (cf-assert-true! "alias-rej-unnamed" (cf-rejects-error? (lambda () (make-config-domain-alias 'unnamed "r"))))
      (cf-assert-true! "alias-rej-empty-sym" (cf-rejects-error? (lambda () (make-config-domain-alias empty-sym "r"))))
      (cf-assert-true! "alias-rej-nonsym" (cf-rejects-error? (lambda () (make-config-domain-alias "serving" "r"))))
      (cf-assert-true! "alias-rej-empty-why" (cf-rejects-error? (lambda () (make-config-domain-alias 'serving ""))))
      (cf-assert-true! "ret-rej-empty-why" (cf-rejects-error? (lambda () (make-config-domain-retired ""))))
      (cf-assert-true! "ret-rej-unnamed-repl" (cf-rejects-error? (lambda () (make-config-domain-retired "why" 'unnamed))))
      (cf-assert-true! "ret-rej-bad-repl" (cf-rejects-error? (lambda () (make-config-domain-retired "why" 99))))
      (cf-assert-false! "ret-forged-unnamed"
        (config-domain-retired-valid? (.o (:: @ ConfigDomainRetired.) reason: "why" replacement: 'unnamed)))
      (cf-assert-false! "alias-forged-unnamed"
        (config-domain-alias-valid? (.o (:: @ ConfigDomainAlias.) target: 'unnamed reason: "why")))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((d (%mk-active-domain 'serving (fx+ 1 (fxmodulo iter 3)) '(policy-bits)
                                 (list (cons 'old-k (cons 'new-k #f)))
                                 (list (cons 'gone-k (cons "retired" 'new-k)))))
           (a (make-config-domain-alias 'serving "redirect"))
           (r (make-config-domain-retired "deprecated" (if (fx= (fxmodulo tid 2) 0) 'serving #f))))
      (cf-assert-true! "w-act" (config-domain-active-coherent? d))
      (cf-assert-true! "w-ali" (config-domain-alias-valid? a))
      (cf-assert-true! "w-ret" (config-domain-retired-valid? r))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((ver (cf-jint (cf-jref final-st "schemaVersion")))
           (bad-dom (%mk-active-domain 'unnamed ver '()
                      (list (cons 'k (cons 'k #f)))
                      (list (cons 'k (cons "retired" 'k))))))
      (cf-assert-false! "attack-bad-domain" (config-domain-active? bad-dom))
      (cf-assert-false! "attack-not-concrete" (config-domain-active-coherent? bad-dom))
      (cf-assert-true! "attack-alias-rej" (cf-rejects-error? (lambda () (make-config-domain-alias 'unnamed "")))))))

(def (main . args)
  (conformance-funflow-main! ProfilesConfigTypesAndDomainSpec. args))
