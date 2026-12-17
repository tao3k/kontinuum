;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/config/interface.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/config/interface)

(include "conformance-funflow-runner.ss")

(.def (ProfilesConfigInterfaceSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-config-interface-safety"
  source-path:          "profiles/config/interface.ss"
  boundary-probe-id:    "profiles-config-interface-safety:bounds"
  concurrency-probe-id: "profiles-config-interface-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed domain declaration, identity, and exact 29-export / 4-tag counts
    (cf-assert-true! "iface-sealed"  (profiles-config-interface-sealed?))
    (cf-assert-eq!   "iface-id"      (.@ Config identity) 'config)
    (cf-assert-eq!   "export-count"  +profiles-config-export-count+ 29)

    ;; 2. O(1) tag membership LUT
    (cf-assert-true!  "tag-1"        (profiles-config-tag-known? 'kontinuum))
    (cf-assert-true!  "tag-2"        (profiles-config-tag-known? 'kontinuum.layer.profile))
    (cf-assert-true!  "tag-3"        (profiles-config-tag-known? 'kontinuum.config.interface))
    (cf-assert-true!  "tag-4"        (profiles-config-tag-known? 'kontinuum.config.declarative-migration))
    (cf-assert-false! "tag-unk"      (profiles-config-tag-known? 'kontinuum.bogus))
    (cf-assert-false! "tag-notsym"   (profiles-config-tag-known? "kontinuum"))

    ;; 3. O(1) export LUT & fail-closed resolution matching materialized POO `Config.core.exports`
    (let ((core-exports (.@ (.@ Config core) exports)))
      (cf-assert-true!  "exp-known-1" (profiles-config-export-known? 'DefaultConfigInterface.))
      (cf-assert-true!  "exp-known-2" (profiles-config-export-known? 'ModelCatalogConfigDomain.))
      (cf-assert-true!  "exp-known-3" (profiles-config-export-known? 'workload-preset->bundle-json))
      (cf-assert-false! "exp-unk"     (profiles-config-export-known? 'NonExistentExport.))
      (cf-assert-false! "exp-notsym"  (profiles-config-export-known? "DefaultConfigInterface."))
      (cf-assert-eq!    "exp-get-eq"  (profiles-config-export-get 'DefaultConfigInterface.)
                                      (.@ core-exports DefaultConfigInterface.))
      (cf-assert-eq!    "exp-ref-eq"  (profiles-config-export-ref 'ServingConfigDomain.)
                                      (.@ core-exports ServingConfigDomain.))
      (cf-assert-false! "exp-get-unk" (profiles-config-export-get 'NonExistentExport.))
      (cf-assert-true!  "exp-ref-rej" (cf-rejects-error? (lambda () (profiles-config-export-ref 'NonExistentExport.))))
      (cf-assert-true!  "exp-ref-str" (cf-rejects-error? (lambda () (profiles-config-export-ref "bad")))))

    ;; 4. Pre-indexed config domain ID set
    (let ((dom-ids ((profiles-config-export-ref 'config-interface-domain-ids))))
      (cf-assert-true!  "dom-nonempty" (pair? dom-ids))
      (cf-assert-true!  "dom-first"    (profiles-config-domain-id-known? (car dom-ids)))
      (cf-assert-false! "dom-unk"      (profiles-config-domain-id-known? 'bogus-config-domain))
      (cf-assert-false! "dom-notsym"   (profiles-config-domain-id-known? 42))))

  state-check!:
  (lambda (st _idx)
    (let* ((ec (cf-jint  (cf-jref st "exportCount")))
           (tc (cf-jint  (cf-jref st "tagCount")))
           (uq (cf-jbool (cf-jref st "unknownQuery")))
           (se (cf-jbool (cf-jref st "interfaceSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-unk"    uq)
      (cf-assert-true!  "st-sealed"    (and se (profiles-config-interface-sealed?)))
      (cf-assert-eq!    "st-ec"        ec +profiles-config-export-count+)
      (cf-assert-eq!    "st-tc"        tc 4)))

  concurrency-step!:
  (lambda (wid it)
    (let ((nm (if (fx= (fxmodulo (fx+ wid it) 2) 0) 'DefaultConfigInterface. 'ModelCatalogConfigDomain.)))
      (cf-assert-true! "w-sealed" (profiles-config-interface-sealed?))
      (cf-assert-true! "w-known"  (profiles-config-export-known? nm))
      (cf-assert-true! "w-ref"    (and (profiles-config-export-ref nm) #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((uq (cf-jbool (cf-jref final-st "unknownQuery"))))
      (cf-assert-true!  "atk-unk-flag" uq)
      (cf-assert-false! "atk-tag-rej"  (profiles-config-tag-known? 'evil.tag))
      (cf-assert-false! "atk-exp-rej"  (profiles-config-export-known? 'EvilExport.))
      (cf-assert-true!  "atk-ref-rej"  (cf-rejects-error? (lambda () (profiles-config-export-ref 'EvilExport.)))))))

(def (main . args)
  (conformance-funflow-main! ProfilesConfigInterfaceSafetySpec. args))
