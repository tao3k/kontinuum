;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/config/interface.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call)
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
    (cf-assert-true! "iface-sealed"  (.call Config interface-sealed?))
    (cf-assert-eq!   "iface-id"      (.@ Config identity) 'config)
    (cf-assert-eq!   "export-count"  (.@ Config export-count) 29)

    ;; 2. O(1) tag membership LUT
    (cf-assert-true!  "tag-1"        (.call Config tag-known? 'kontinuum))
    (cf-assert-true!  "tag-2"        (.call Config tag-known? 'kontinuum.layer.profile))
    (cf-assert-true!  "tag-3"        (.call Config tag-known? 'kontinuum.config.interface))
    (cf-assert-true!  "tag-4"        (.call Config tag-known? 'kontinuum.config.declarative-migration))
    (cf-assert-false! "tag-unk"      (.call Config tag-known? 'kontinuum.bogus))
    (cf-assert-false! "tag-notsym"   (.call Config tag-known? "kontinuum"))

    ;; 3. O(1) export LUT & fail-closed resolution matching materialized POO `Config.core.exports`
    (let ((core-exports (.@ (.@ Config core) exports)))
      (cf-assert-true!  "exp-known-1" (.call Config export-known? 'DefaultConfigInterface.))
      (cf-assert-true!  "exp-known-2" (.call Config export-known? 'ModelCatalogConfigDomain.))
      (cf-assert-true!  "exp-known-3" (.call Config export-known? 'workload-preset->bundle-json))
      (cf-assert-false! "exp-unk"     (.call Config export-known? 'NonExistentExport.))
      (cf-assert-false! "exp-notsym"  (.call Config export-known? "DefaultConfigInterface."))
      (cf-assert-eq!    "exp-get-eq"  (.call Config export-get 'DefaultConfigInterface.)
                                      (.@ core-exports DefaultConfigInterface.))
      (cf-assert-eq!    "exp-ref-eq"  (.call Config export-ref 'ServingConfigDomain.)
                                      (.@ core-exports ServingConfigDomain.))
      (cf-assert-false! "exp-get-unk" (.call Config export-get 'NonExistentExport.))
      (cf-assert-true!  "exp-ref-rej" (cf-rejects-error? (lambda () (.call Config export-ref 'NonExistentExport.))))
      (cf-assert-true!  "exp-ref-str" (cf-rejects-error? (lambda () (.call Config export-ref "bad")))))

    ;; 4. Pre-indexed config domain ID set
    (let ((dom-ids ((.call Config export-ref 'config-interface-domain-ids))))
      (cf-assert-true!  "dom-nonempty" (pair? dom-ids))
      (cf-assert-true!  "dom-first"    (.call Config domain-id-known? (car dom-ids)))
      (cf-assert-false! "dom-unk"      (.call Config domain-id-known? 'bogus-config-domain))
      (cf-assert-false! "dom-notsym"   (.call Config domain-id-known? 42))))

  state-check!:
  (lambda (st _idx)
    (let* ((ec (cf-jint  (cf-jref st "exportCount")))
           (tc (cf-jint  (cf-jref st "tagCount")))
           (uq (cf-jbool (cf-jref st "unknownQuery")))
           (se (cf-jbool (cf-jref st "interfaceSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-unk"    uq)
      (cf-assert-true!  "st-sealed"    (and se (.call Config interface-sealed?)))
      (cf-assert-eq!    "st-ec"        ec (.@ Config export-count))
      (cf-assert-eq!    "st-tc"        tc 4)))

  concurrency-step!:
  (lambda (wid it)
    (let ((nm (if (fx= (fxmodulo (fx+ wid it) 2) 0) 'DefaultConfigInterface. 'ModelCatalogConfigDomain.)))
      (cf-assert-true! "w-sealed" (.call Config interface-sealed?))
      (cf-assert-true! "w-known"  (.call Config export-known? nm))
      (cf-assert-true! "w-ref"    (and (.call Config export-ref nm) #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((uq (cf-jbool (cf-jref final-st "unknownQuery"))))
      (cf-assert-true!  "atk-unk-flag" uq)
      (cf-assert-false! "atk-tag-rej"  (.call Config tag-known? 'evil.tag))
      (cf-assert-false! "atk-exp-rej"  (.call Config export-known? 'EvilExport.))
      (cf-assert-true!  "atk-ref-rej"  (cf-rejects-error? (lambda () (.call Config export-ref 'EvilExport.)))))))

(def (main . args)
  (conformance-funflow-main! ProfilesConfigInterfaceSafetySpec. args))
