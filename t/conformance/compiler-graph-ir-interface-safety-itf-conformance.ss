;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/graph-ir/interface.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/graph-ir/interface)

(include "conformance-funflow-runner.ss")

(.def (CompilerGraphIrInterfaceSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-graph-ir-interface-safety"
  source-path:          "compiler/graph-ir/interface.ss"
  boundary-probe-id:    "compiler-graph-ir-interface-safety:bounds"
  concurrency-probe-id: "compiler-graph-ir-interface-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed domain declaration, identity, and exact 33-export / 5-tag counts
    (cf-assert-true! "iface-sealed"  (.call GraphIr interface-sealed?))
    (cf-assert-eq!   "iface-id"      (.@ GraphIr identity) 'graph-ir)
    (cf-assert-eq!   "export-count"  (.@ GraphIr export-count) 33)

    ;; 2. O(1) tag membership LUT
    (cf-assert-true!  "tag-1"        (.call GraphIr tag-known? 'kontinuum))
    (cf-assert-true!  "tag-2"        (.call GraphIr tag-known? 'kontinuum.layer.compiler))
    (cf-assert-true!  "tag-3"        (.call GraphIr tag-known? 'kontinuum.cap.typed-ir))
    (cf-assert-true!  "tag-4"        (.call GraphIr tag-known? 'kontinuum.cap.incremental-graph))
    (cf-assert-true!  "tag-5"        (.call GraphIr tag-known? 'kontinuum.cap.declarative-frontier-fusion))
    (cf-assert-false! "tag-unk"      (.call GraphIr tag-known? 'kontinuum.bogus))
    (cf-assert-false! "tag-notsym"   (.call GraphIr tag-known? "kontinuum"))

    ;; 3. O(1) export LUT & fail-closed resolution matching materialized POO `GraphIr.core.exports`
    (let ((core-exports (.@ (.@ GraphIr core) exports)))
      (cf-assert-true!  "exp-known-1" (.call GraphIr export-known? 'make-transformer-decode-graph))
      (cf-assert-true!  "exp-known-2" (.call GraphIr export-known? 'graph-fuse-frontier-ops))
      (cf-assert-true!  "exp-known-3" (.call GraphIr export-known? 'benchmark-incremental-vs-cold-repair))
      (cf-assert-false! "exp-unk"     (.call GraphIr export-known? 'non-existent-graph-ir-op))
      (cf-assert-false! "exp-notsym"  (.call GraphIr export-known? "graph-node-count"))
      (cf-assert-eq!    "exp-get-eq"  (.call GraphIr export-get 'graph-node-count)
                                      (.@ core-exports graph-node-count))
      (cf-assert-eq!    "exp-ref-eq"  (.call GraphIr export-ref 'compile-scheme-dag)
                                      (.@ core-exports compile-scheme-dag))
      (cf-assert-false! "exp-get-unk" (.call GraphIr export-get 'non-existent-graph-ir-op))
      (cf-assert-true!  "exp-ref-rej" (cf-rejects-error? (lambda () (.call GraphIr export-ref 'non-existent-graph-ir-op))))
      (cf-assert-true!  "exp-ref-str" (cf-rejects-error? (lambda () (.call GraphIr export-ref "bad")))))

    ;; 4. Live execution through resolved exports
    (let* ((mk-g  (.call GraphIr export-ref 'make-transformer-decode-graph))
           (cnt-g (.call GraphIr export-ref 'graph-node-count))
           (g     (mk-g 2)))
      (cf-assert-true! "live-g-nodes" (fx> (cnt-g g) 0))))

  state-check!:
  (lambda (st _idx)
    (let* ((ec (cf-jint  (cf-jref st "exportCount")))
           (tc (cf-jint  (cf-jref st "tagCount")))
           (uq (cf-jbool (cf-jref st "unknownQuery")))
           (se (cf-jbool (cf-jref st "interfaceSealed")))
           (uo (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-unk"    uq)
      (cf-assert-true!  "st-sealed"    (and se (.call GraphIr interface-sealed?)))
      (cf-assert-eq!    "st-ec"        ec (.@ GraphIr export-count))
      (cf-assert-eq!    "st-tc"        tc 5)))

  concurrency-step!:
  (lambda (wid it)
    (let ((nm (if (fx= (fxmodulo (fx+ wid it) 2) 0) 'graph-node-count 'graph-fuse-frontier-ops)))
      (cf-assert-true! "w-sealed" (.call GraphIr interface-sealed?))
      (cf-assert-true! "w-known"  (.call GraphIr export-known? nm))
      (cf-assert-true! "w-ref"    (procedure? (.call GraphIr export-ref nm)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((uq (cf-jbool (cf-jref final-st "unknownQuery"))))
      (cf-assert-true!  "atk-unk-flag" uq)
      (cf-assert-false! "atk-tag-rej"  (.call GraphIr tag-known? 'evil.tag))
      (cf-assert-false! "atk-exp-rej"  (.call GraphIr export-known? 'evil-export))
      (cf-assert-true!  "atk-ref-rej"  (cf-rejects-error? (lambda () (.call GraphIr export-ref 'evil-export)))))))

(def (main . args)
  (conformance-funflow-main! CompilerGraphIrInterfaceSafetySpec. args))
