;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/idwr-scheme-contracts-mesh.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/idwr-scheme-contracts-mesh)

(include "conformance-funflow-runner.ss")

(def %valid-8d-runtime-vec
  ;; 19 elements satisfying c-kont-idwr-unified-8d-runtime-admitted
  (u32vector 0 0 1200 2 16 2 256 256 8192 0 2 60 90 16 2 12 2 95 0))

(def %valid-wave3-decode-vec
  ;; 17 elements satisfying c-kont-idwr-plas-wave3-decode-admitted
  (u32vector 1 1 700 1 2 60 1500 25 3 100 50 1 1 0 256 256 0))

(def %valid-abi-core-vec
  ;; 17 elements satisfying c-kont-idwr-scheme-abi-core-admitted
  (u32vector 1 1 0 30 1 2 6 1 1 1 2 1 1 1 256 8192 0))

(def %valid-xmodel-transfer-vec
  ;; 25 elements satisfying c-kont-idwr-cross-model-emmu-transfer-admitted
  ;; idx10 = u24-ood-offset-bps (3000 > 2500 and <= 10000)
  (u32vector 1 1 5 0 0 1 2000 1000 8500 8500 3000 256 0 0 1 0 1 1 2 0 0 256 256 8192 0))

(def %short-vec (u32vector 1 1 1))

(.def (RuntimeEmmuIdwrSchemeContractsMeshSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-idwr-scheme-contracts-mesh-safety"
  source-path:          "runtime/emmu-kv/idwr-scheme-contracts-mesh.ss"
  boundary-probe-id:    "runtime-emmu-idwr-scheme-contracts-mesh-safety:bounds"
  concurrency-probe-id: "runtime-emmu-idwr-scheme-contracts-mesh-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & exact 37-contract registry count
    (cf-assert-true! "sealed"  (idwr-scheme-contracts-mesh-sealed?))
    (cf-assert-true! "facade"  (object? IdwrSchemeContractsMesh.))
    (cf-assert-eq!   "cnt-37"  +idwr-mesh-contract-count+ 37)
    (cf-assert-eq!   "poo-cnt" (.@ IdwrSchemeContractsMesh. contract-count) 37)
    (cf-assert-true! "zero-ff" (.@ IdwrSchemeContractsMesh. zero-ffi?))

    ;; 2. Valid vector admission via both direct predicate and O(1) LUT dispatch
    (cf-assert-eq! "rt-direct"  (c-kont-idwr-unified-8d-runtime-admitted %valid-8d-runtime-vec) 1)
    (cf-assert-eq! "rt-lut"     (idwr-mesh-contract-admitted 'unified-8d-runtime %valid-8d-runtime-vec) 1)
    (cf-assert-eq! "w3-direct"  (c-kont-idwr-plas-wave3-decode-admitted %valid-wave3-decode-vec) 1)
    (cf-assert-eq! "w3-lut"     (idwr-mesh-contract-admitted 'plas-wave3-decode %valid-wave3-decode-vec) 1)
    (cf-assert-eq! "abi-direct" (c-kont-idwr-scheme-abi-core-admitted %valid-abi-core-vec) 1)
    (cf-assert-eq! "abi-lut"    (idwr-mesh-contract-admitted 'scheme-abi-core %valid-abi-core-vec) 1)
    (cf-assert-eq! "xm-direct"  (c-kont-idwr-cross-model-emmu-transfer-admitted %valid-xmodel-transfer-vec) 1)
    (cf-assert-eq! "xm-lut"     (idwr-mesh-contract-admitted 'cross-model-emmu-transfer %valid-xmodel-transfer-vec) 1)
    (let ((bad-xm (u32vector-copy %valid-xmodel-transfer-vec)))
      (u32vector-set! bad-xm 10 2500) ;; u24-ood-offset-bps <= 2500 rejected
      (cf-assert-eq! "xm-ood-rej" (c-kont-idwr-cross-model-emmu-transfer-admitted bad-xm) 0))

    ;; 3. Fail-closed rejection on short vector, non-u32vector, unknown contract, and threshold breach
    (cf-assert-eq! "rt-short"   (c-kont-idwr-unified-8d-runtime-admitted %short-vec) 0)
    (cf-assert-eq! "w3-short"   (c-kont-idwr-plas-wave3-decode-admitted %short-vec) 0)
    (cf-assert-eq! "rt-nonvec"  (c-kont-idwr-unified-8d-runtime-admitted 'bad) 0)
    (cf-assert-eq! "w3-nonvec"  (c-kont-idwr-plas-wave3-decode-admitted #f) 0)
    (cf-assert-eq! "lut-nonvec" (idwr-mesh-contract-admitted 'unified-8d-runtime "not-u32v") 0)
    (cf-assert-eq! "lut-unk"    (idwr-mesh-contract-admitted 'nonexistent-contract %valid-8d-runtime-vec) 0)

    ;; Single-field violation flips admission 1 -> 0 across key boundaries
    (let ((bad-rt (u32vector-copy %valid-8d-runtime-vec)))
      (u32vector-set! bad-rt 18 1) ;; total-nan-inf = 1
      (cf-assert-eq! "rt-nan-rej" (c-kont-idwr-unified-8d-runtime-admitted bad-rt) 0))
    (let ((bad-rt2 (u32vector-copy %valid-8d-runtime-vec)))
      (u32vector-set! bad-rt2 6 513) ;; dual-phys-mb > 512
      (cf-assert-eq! "rt-phys-rej" (c-kont-idwr-unified-8d-runtime-admitted bad-rt2) 0))
    (let ((bad-w3 (u32vector-copy %valid-wave3-decode-vec)))
      (u32vector-set! bad-w3 2 599) ;; c-lines-deleted-wave3-gross < 600
      (cf-assert-eq! "w3-del-rej" (c-kont-idwr-plas-wave3-decode-admitted bad-w3) 0))
    (let ((bad-w3-2 (u32vector-copy %valid-wave3-decode-vec)))
      (u32vector-set! bad-w3-2 10 101) ;; max-logit-drift-ppm > 100
      (cf-assert-eq! "w3-drift-rej" (c-kont-idwr-plas-wave3-decode-admitted bad-w3-2) 0)))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (idwr-scheme-contracts-mesh-sealed?))
    (if (fx= (fxand (fx+ wid iter) 1) 0)
      (cf-assert-eq! "p8-rt" (idwr-mesh-contract-admitted 'unified-8d-runtime %valid-8d-runtime-vec) 1)
      (cf-assert-eq! "p8-w3" (idwr-mesh-contract-admitted 'plas-wave3-decode %valid-wave3-decode-vec) 1))
    (cf-assert-eq! "p8-rej" (idwr-mesh-contract-admitted 'plas-wave3-decode %short-vec) 0))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "contractCount"))
          (adm   (cf-state-int  st "admittedCount"))
          (rej   (cf-state-int  st "rejectedCount"))
          (bad?  (cf-state-bool st "invalidInputAcceptedObserved"))
          (seal? (cf-state-bool st "meshSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt") cnt 37)
      (cf-assert-true!  (string-append tag ":nonneg") (and (fx>= adm 0) (fx>= rej 0)))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (idwr-scheme-contracts-mesh-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuIdwrSchemeContractsMeshSafetySpec. args))
