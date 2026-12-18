;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/protocols/syntax.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax)

(include "conformance-funflow-runner.ss")

(defprotocol-snapshot test-proto-snap
  ((epoch  "epoch"  exact-integer?)
   (status "status" symbol?)
   (secret #f       string?))
  invariant: (lambda (s) (>= (test-proto-snap-epoch s) 0)))

(defpipeline-chain (test-proto-pipeline ctx)
  (if (< ctx 0) (protocol-pipeline-reject 'negative-ctx) (+ ctx 10))
  (if (>= ctx 100) (protocol-pipeline-short-circuit 999) (* ctx 2)))

(.def (StdProtocolsSyntaxSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-protocols-syntax-safety"
  source-path:          "std/protocols/syntax.ss"
  boundary-probe-id:    "std-protocols-syntax-safety:bounds"
  concurrency-probe-id: "std-protocols-syntax-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & contract slots
    (cf-assert-true!  "sealed"      (protocol-syntax-sealed?))
    (cf-assert-true!  "facade"      (object? StdProtocolsSyntaxContract.))
    (cf-assert-true!  "zero-ffi"    (.@ StdProtocolsSyntaxContract. zero-ffi?))
    (cf-assert-true!  "zero-clos"   (.@ StdProtocolsSyntaxContract. zero-closure-pipeline?))
    (cf-assert-true!  "fc-snap"     (.@ StdProtocolsSyntaxContract. fail-closed-snapshot-validation?))

    ;; 2. `defprotocol-snapshot`: checked constructor, JSON serialization skipping `#f` keys, fail-closed field & invariant checks
    (let* ((snap (make-test-proto-snap/checked 7 'ready "hidden"))
           (js   (json->string snap))
           (ht   (string->json js (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))))
      (cf-assert-true!  "snap-pred"   (test-proto-snap? snap))
      (cf-assert-eq!    "snap-ep"     (test-proto-snap-epoch snap) 7)
      (cf-assert-eq!    "snap-st"     (test-proto-snap-status snap) 'ready)
      (cf-assert-eq!    "json-ep"     (hash-get ht "epoch") 7)
      (cf-assert-true!  "json-st"     (string=? (hash-get ht "status") "ready"))
      (cf-assert-false! "json-nosec"  (hash-key? ht "secret")))
    (cf-assert-true! "snap-bad-type"
      (with-catch (lambda (_e) #t) (lambda () (make-test-proto-snap/checked "bad" 'ready "x") #f)))
    (cf-assert-true! "snap-bad-inv"
      (with-catch (lambda (_e) #t) (lambda () (make-test-proto-snap/checked -1 'ready "x") #f)))

    ;; 3. `defpipeline-chain`: continue, short-circuit, and fail-closed reject
    (cf-assert-eq!   "pipe-cont"  (test-proto-pipeline 5) 30)
    (cf-assert-eq!   "pipe-sc"    (test-proto-pipeline 95) 999)
    (let ((rej (test-proto-pipeline -3)))
      (cf-assert-eq! "pipe-rej-tag" (protocol-pipeline-result-tag rej) 'reject)
      (cf-assert-eq! "pipe-rej-rsn" (cdr rej) 'negative-ctx))

    ;; 4. Pipeline & JSON-key runtime contract helpers
    (cf-assert-eq!    "tag-sc"    (protocol-pipeline-result-tag (protocol-pipeline-short-circuit 42)) 'short-circuit)
    (cf-assert-eq!    "tag-rej"   (protocol-pipeline-result-tag (protocol-pipeline-reject 'denied)) 'reject)
    (cf-assert-eq!    "tag-rejb"  (cdr (protocol-pipeline-reject "")) 'invalid-reject-reason)
    (cf-assert-eq!    "tag-cont"  (protocol-pipeline-result-tag 42) 'continue)
    (cf-assert-true!  "jk-false"  (protocol-snapshot-json-key-valid? #f))
    (cf-assert-true!  "jk-str"    (protocol-snapshot-json-key-valid? "epoch"))
    (cf-assert-false! "jk-empty"  (protocol-snapshot-json-key-valid? ""))
    (cf-assert-false! "jk-int"    (protocol-snapshot-json-key-valid? 123)))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (protocol-syntax-sealed?))
    (cf-assert-eq!   "p8-pipe"   (test-proto-pipeline (fxmodulo (fx+ wid iter) 20))
                                 (fx* (fx+ (fxmodulo (fx+ wid iter) 20) 10) 2))
    (cf-assert-eq!   "p8-sc"     (test-proto-pipeline 100) 999))

  check-state!:
  (lambda (st tag)
    (let ((forms (cf-state-int  st "macroForms"))
          (steps (cf-state-int  st "pipelineSteps"))
          (jk?   (cf-state-bool st "invalidJkeyObserved"))
          (rb?   (cf-state-bool st "rejectBypassObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":forms") forms 3)
      (cf-assert-true!  (string-append tag ":steps") (fx>= steps 0))
      (cf-assert-false! (string-append tag ":no-jk") jk?)
      (cf-assert-false! (string-append tag ":no-rb") rb?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (protocol-syntax-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdProtocolsSyntaxSafetySpec. args))
