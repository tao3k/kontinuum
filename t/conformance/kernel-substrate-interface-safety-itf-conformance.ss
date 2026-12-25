;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/substrate/interface.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/substrate/interface)

(include "conformance-funflow-runner.ss")

(.def (KernelSubstrateInterfaceSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-substrate-interface-safety"
  source-path:          "kernel/substrate/interface.ss"
  boundary-probe-id:    "kernel-substrate-interface-safety:bounds"
  concurrency-probe-id: "kernel-substrate-interface-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed domain declaration, identity, and exact 39-export / 6-tag counts
    (cf-assert-true! "iface-sealed"  (.call Substrate interface-sealed?))
    (cf-assert-eq!   "iface-id"      (.@ Substrate identity) 'substrate)
    (cf-assert-eq!   "export-count"  (.@ Substrate export-count) 39)

    ;; 2. O(1) tag membership LUT
    (cf-assert-true!  "tag-1"        (.call Substrate tag-known? 'kontinuum))
    (cf-assert-true!  "tag-2"        (.call Substrate tag-known? 'kontinuum.layer.kernel))
    (cf-assert-true!  "tag-3"        (.call Substrate tag-known? 'kontinuum.cap.c11-substrate))
    (cf-assert-true!  "tag-4"        (.call Substrate tag-known? 'kontinuum.cap.accelerate-blas))
    (cf-assert-true!  "tag-5"        (.call Substrate tag-known? 'kontinuum.cap.zero-copy-ring))
    (cf-assert-true!  "tag-6"        (.call Substrate tag-known? 'kontinuum.assurance.batch-invariant))
    (cf-assert-false! "tag-unk"      (.call Substrate tag-known? 'kontinuum.bogus))
    (cf-assert-false! "tag-notsym"   (.call Substrate tag-known? "kontinuum"))

    ;; 3. O(1) export LUT & fail-closed resolution matching materialized POO `Substrate.core.exports`
    (let ((core-exports (.@ (.@ Substrate core) exports)))
      (cf-assert-true!  "exp-known-1" (.call Substrate export-known? 'backend-symbol))
      (cf-assert-true!  "exp-known-2" (.call Substrate export-known? 'verify-batch-invariance?))
      (cf-assert-true!  "exp-known-3" (.call Substrate export-known? 'benchmark-c11-cow))
      (cf-assert-false! "exp-unk"     (.call Substrate export-known? 'non-existent-substrate-op))
      (cf-assert-false! "exp-notsym"  (.call Substrate export-known? "backend-symbol"))
      (cf-assert-eq!    "exp-get-eq"  (.call Substrate export-get 'backend-symbol)
                                      (.@ core-exports backend-symbol))
      (cf-assert-eq!    "exp-ref-eq"  (.call Substrate export-ref 'ring-create)
                                      (.@ core-exports ring-create))
      (cf-assert-false! "exp-get-unk" (.call Substrate export-get 'non-existent-substrate-op))
      (cf-assert-true!  "exp-ref-rej" (cf-rejects-error? (lambda () (.call Substrate export-ref 'non-existent-substrate-op))))
      (cf-assert-true!  "exp-ref-str" (cf-rejects-error? (lambda () (.call Substrate export-ref "bad")))))

    ;; 4. Live procedure contracts on resolved exports (capability-hermetic)
    (cf-assert-true! "proc-backend"   (procedure? (.call Substrate export-ref 'backend-symbol)))
    (cf-assert-true! "proc-arena"     (procedure? (.call Substrate export-ref 'arena-create)))
    (cf-assert-true! "proc-ring"      (procedure? (.call Substrate export-ref 'ring-create)))
    (cf-assert-true! "proc-invar"     (procedure? (.call Substrate export-ref 'verify-batch-invariance?))))

  state-check!:
  (lambda (st _idx)
    (let* ((ec (cf-jint  (cf-jref st "exportCount")))
           (tc (cf-jint  (cf-jref st "tagCount")))
           (uq (cf-jbool (cf-jref st "unknownQuery")))
           (se (cf-jbool (cf-jref st "interfaceSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-unk"    uq)
      (cf-assert-true!  "st-sealed"    (and se (.call Substrate interface-sealed?)))
      (cf-assert-eq!    "st-ec"        ec (.@ Substrate export-count))
      (cf-assert-eq!    "st-tc"        tc 6)))

  concurrency-step!:
  (lambda (wid it)
    (let ((nm (if (fx= (fxmodulo (fx+ wid it) 2) 0) 'backend-symbol 'hardware-topology)))
      (cf-assert-true! "w-sealed" (.call Substrate interface-sealed?))
      (cf-assert-true! "w-known"  (.call Substrate export-known? nm))
      (cf-assert-true! "w-ref"    (procedure? (.call Substrate export-ref nm)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((uq (cf-jbool (cf-jref final-st "unknownQuery"))))
      (cf-assert-true!  "atk-unk-flag" uq)
      (cf-assert-false! "atk-tag-rej"  (.call Substrate tag-known? 'evil.tag))
      (cf-assert-false! "atk-exp-rej"  (.call Substrate export-known? 'evil-export))
      (cf-assert-true!  "atk-ref-rej"  (cf-rejects-error? (lambda () (.call Substrate export-ref 'evil-export)))))))

(def (main . args)
  (conformance-funflow-main! KernelSubstrateInterfaceSafetySpec. args))
