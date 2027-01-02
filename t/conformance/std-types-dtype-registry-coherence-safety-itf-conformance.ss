;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/types/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/types/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ExtendedTestDTypeRegistry. @ DTypeRegistry.)
  specs: => (lambda (xs) (cons (make-dtype-spec 'nf4_test 199 64 36 4.5 #t) xs)))

(.def (StdTypesObjectsSpec. @ ConformanceFunflowSpec.)
  target-name:          "std-types-dtype-registry-coherence-safety"
  source-path:          "std/types/objects.ss"
  boundary-probe-id:    "std-types-dtype-registry-coherence-safety:bounds"
  concurrency-probe-id: "std-types-dtype-registry-coherence-safety:p8-storm"
  attack-probe-id:      "std-types-dtype-registry-coherence-safety:attack:wire-clash-or-zero-be"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((wid (cf-jint (cf-jref st "wireId")))
           (be  (cf-jint (cf-jref st "blockElems")))
           (bb  (cf-jint (cf-jref st "blockBytes")))
           (ne  (cf-jint (cf-jref st "nElems")))
           (tb  (cf-jint (cf-jref st "totalBytes")))
           (sp  (dtype-wire-id->spec wid))
           (pr  (dtype-wire-id->proto wid)))
      (cf-assert-true! "replay-coherent" (dtype-registry-coherent?))
      (cf-assert-true! "replay-spec" (dtype-spec-valid? sp))
      (cf-assert-true! "replay-proto" (dtype-proto-valid? pr))
      (cf-assert-eq! "replay-be" (dtype-spec-block-elems sp) be)
      (cf-assert-eq! "replay-bb" (dtype-spec-block-bytes sp) bb)
      (cf-assert-eq! "replay-bytes" (dtype-bytes-for-elems (dtype-spec-name sp) ne) tb)
      (cf-assert-eq! "replay-proto-bytes" (dtype-proto-bytes-for-elems pr ne) tb)))

  boundary-check!:
  (lambda ()
    ;; 1. Atomic 3-table registry coherence across all 16 built-in prototypes
    (cf-assert-true! "reg-coherent" (dtype-registry-coherent?))
    (cf-assert-true! "reg-count-ge-16" (fx>= (length (dtype-all-specs)) 16))
    (cf-assert-eq! "reg-all-protos-eq-specs" (length (dtype-proto-all)) (length (dtype-all-specs)))
    (for-each
      (lambda (sp)
        (let* ((sym (dtype-spec-name sp))
               (wid (dtype-spec-ggml-wire-id sp))
               (pr  (dtype-symbol->proto sym)))
          (cf-assert-true! "sp-valid" (dtype-spec-valid? sp))
          (cf-assert-true! "pr-valid" (dtype-proto-valid? pr))
          (cf-assert-true! "sym-known" (dtype-known? sym))
          (cf-assert-eq! "wid->sp" (dtype-wire-id->spec wid) sp)
          (cf-assert-eq! "wid->pr" (dtype-wire-id->proto wid) pr)
          (cf-assert-eq! "reg-lookup" (.call DTypeRegistry. lookup sym) sp)
          (cf-assert-eq! "be-match" (dtype-block-elems sym) (dtype-spec-block-elems sp))
          (cf-assert-eq! "bb-match" (dtype-block-bytes sym) (dtype-spec-block-bytes sp))
          (cf-assert-eq! "bpw-match" (dtype-bits-per-weight sym) (dtype-spec-bits-per-weight sp))
          (cf-assert-eq! "zero-elems" (dtype-bytes-for-elems sym 0) 0)
          (cf-assert-eq! "neg-elems" (dtype-bytes-for-elems sym -5) 0)
          (cf-assert-eq! "one-elem" (dtype-bytes-for-elems sym 1) (dtype-spec-block-bytes sp))
          (cf-assert-eq! "reg-bytes-zero" (.call DTypeRegistry. bytes-for-elems sym 0) 0)
          (cf-assert-eq! "reg-bytes-one" (.call DTypeRegistry. bytes-for-elems sym 1) (dtype-spec-block-bytes sp))))
      (dtype-all-specs))

    ;; 2. CLOS-MOP multi-dispatch 0-ULP compatibility & footprint generics
    (cf-assert-true! "0ulp-f16-f32" (dtype-proto-zero-ulp-compatible? F16DType. F32DType.))
    (cf-assert-true! "0ulp-ptq1-f32" (dtype-proto-zero-ulp-compatible? Ptq1DType. F32DType.))
    (cf-assert-false! "0ulp-q4-f16" (dtype-proto-zero-ulp-compatible? Q4_0DType. F16DType.))
    (cf-assert-true! "0ulp-u32-u32" (dtype-proto-zero-ulp-compatible? U32DType. U32DType.))
    (cf-assert-false! "0ulp-u32-i32" (dtype-proto-zero-ulp-compatible? U32DType. I32DType.))
    (cf-assert-eq! "footprint-ptq1-257" (dtype-byte-footprint DTypeRegistry. 'ptq1_0 257) 84)
    (cf-assert-eq! "footprint-f32-10" (dtype-byte-footprint DTypeRegistry. 'f32 10) 40)

    ;; 3. Open-recursive child DTypeRegistry. O(1) spec-index + live DTypeRegistry. coherence
    (cf-assert-true! "ext-known-nf4" (.call ExtendedTestDTypeRegistry. known? 'nf4_test))
    (cf-assert-false! "base-unknown-nf4" (.call DTypeRegistry. known? 'nf4_test))
    (cf-assert-eq! "ext-footprint-nf4" (dtype-byte-footprint ExtendedTestDTypeRegistry. 'nf4_test 128) 72)
    (cf-assert-eq! "ext-fallback-ptq1" (.call ExtendedTestDTypeRegistry. block-bytes 'ptq1_0) 28)

    ;; Registering a brand-new dtype proto updates live `DTypeRegistry.` immediately & re-registering cleans old wire-id
    (let ((p-v1 (.mix (.o dtype-name: 'test_dyn_q3 ggml-wire-id: 241 block-elems: 32 block-bytes: 14 bits-per-weight: 3.5)
                      QuantDTypeProto.))
          (p-v2 (.mix (.o dtype-name: 'test_dyn_q3 ggml-wire-id: 242 block-elems: 32 block-bytes: 15 bits-per-weight: 3.75)
                      QuantDTypeProto.)))
      (register-dtype-proto! p-v1)
      (cf-assert-true! "dyn-v1-live-lookup" (and (.call DTypeRegistry. lookup 'test_dyn_q3) #t))
      (cf-assert-eq! "dyn-v1-wire" (dtype-spec-name (dtype-wire-id->spec 241)) 'test_dyn_q3)
      (cf-assert-true! "dyn-v1-in-all-specs"
        (and (memq 'test_dyn_q3 (map dtype-spec-name (.call DTypeRegistry. all-specs))) #t))
      (cf-assert-true! "dyn-v1-coherent" (dtype-registry-coherent?))
      ;; Re-register same symbol on new wire-id 242: old wire-id 241 MUST be evicted!
      (register-dtype-proto! p-v2)
      (cf-assert-false! "dyn-v2-old-wire-evicted" (dtype-wire-id->spec 241))
      (cf-assert-eq! "dyn-v2-new-wire" (dtype-spec-block-bytes (dtype-wire-id->spec 242)) 15)
      (cf-assert-eq! "dyn-v2-live-bb" (.call DTypeRegistry. block-bytes 'test_dyn_q3) 15)
      (cf-assert-true! "dyn-v2-coherent" (dtype-registry-coherent?)))

    ;; 4. Fail-closed validators & wire-ID collision rejection
    (cf-assert-false! "bad-spec-non" (dtype-spec-valid? 'bad))
    (cf-assert-false! "bad-spec-neg-wid" (dtype-spec-valid? (make-dtype-spec 'x -1 1 4 32.0 #f)))
    (cf-assert-false! "bad-spec-zero-be" (dtype-spec-valid? (make-dtype-spec 'x 1 0 4 32.0 #f)))
    (cf-assert-false! "bad-spec-zero-bb" (dtype-spec-valid? (make-dtype-spec 'x 1 1 0 32.0 #f)))
    (cf-assert-false! "bad-spec-zero-bpw" (dtype-spec-valid? (make-dtype-spec 'x 1 1 4 0.0 #f)))
    (cf-assert-false! "bad-spec-nan-bpw" (dtype-spec-valid? (make-dtype-spec 'x 1 1 4 +nan.0 #f)))
    (cf-assert-false! "bad-proto-non" (dtype-proto-valid? 99))
    (cf-assert-rejects! "reg-non-obj" (lambda () (register-dtype-proto! 99)))
    (cf-assert-rejects! "reg-zero-be"
      (lambda () (register-dtype-proto!
                   (.mix (.o dtype-name: 'bad_zero_be ggml-wire-id: 245 block-elems: 0 block-bytes: 4 bits-per-weight: 4.0)
                         QuantDTypeProto.))))
    (cf-assert-rejects! "reg-zero-bb"
      (lambda () (register-dtype-proto!
                   (.mix (.o dtype-name: 'bad_zero_bb ggml-wire-id: 246 block-elems: 32 block-bytes: 0 bits-per-weight: 4.0)
                         QuantDTypeProto.))))
    (cf-assert-rejects! "reg-neg-wid"
      (lambda () (register-dtype-proto!
                   (.mix (.o dtype-name: 'bad_neg_wid ggml-wire-id: -1 block-elems: 32 block-bytes: 18 bits-per-weight: 4.5)
                         QuantDTypeProto.))))
    (cf-assert-rejects! "reg-wire-collision"
      (lambda () (register-dtype-proto!
                   (.mix (.o dtype-name: 'evil_wire_steal ggml-wire-id: 40 block-elems: 32 block-bytes: 18 bits-per-weight: 4.5)
                         QuantDTypeProto.))))
    (cf-assert-rejects! "proto-bytes-zero-be"
      (lambda () (dtype-proto-bytes-for-elems
                   (.mix (.o block-elems: 0 block-bytes: 4) DTypeProto.) 16)))
    (cf-assert-rejects! "unknown-dtype-be" (lambda () (dtype-block-elems 'bogus_dt)))
    (cf-assert-rejects! "unknown-dtype-bb" (lambda () (dtype-block-bytes 'bogus_dt)))
    (cf-assert-rejects! "unknown-dtype-bpw" (lambda () (dtype-bits-per-weight 'bogus_dt)))
    (cf-assert-rejects! "unknown-dtype-bytes" (lambda () (dtype-bytes-for-elems 'bogus_dt 16)))
    (cf-assert-false! "unknown-wire-spec" (dtype-wire-id->spec 999))
    (cf-assert-false! "unknown-wire-proto" (dtype-wire-id->proto 999)))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((wid (cond ((fx= (fxmodulo (fx+ tid iter) 4) 0) 0)
                      ((fx= (fxmodulo (fx+ tid iter) 4) 1) 2)
                      ((fx= (fxmodulo (fx+ tid iter) 4) 2) 39)
                      (else 40)))
           (sp  (dtype-wire-id->spec wid))
           (pr  (dtype-wire-id->proto wid)))
      (cf-assert-true! "w-coherent" (dtype-registry-coherent?))
      (cf-assert-true! "w-sp" (dtype-spec-valid? sp))
      (cf-assert-true! "w-0ulp" (dtype-proto-zero-ulp-compatible? pr F32DType.))
      (cf-assert-true! "w-bytes" (fx> (dtype-bytes-for-elems (dtype-spec-name sp) 256) 0))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((wid (cf-jint (cf-jref final-st "wireId")))
          (be  (cf-jint (cf-jref final-st "blockElems")))
          (bb  (cf-jint (cf-jref final-st "blockBytes"))))
      (cf-assert-false! "attack-bad-spec" (dtype-spec-valid? (make-dtype-spec 'evil wid be bb 4.0 #t)))
      (cf-assert-rejects! "attack-reg-rejects"
        (lambda () (register-dtype-proto!
                     (.mix (.o dtype-name: 'evil_dt ggml-wire-id: wid block-elems: be block-bytes: bb bits-per-weight: 4.0)
                           QuantDTypeProto.))))
      (cf-assert-rejects! "attack-wire-clash"
        (lambda () (register-dtype-proto!
                     (.mix (.o dtype-name: 'evil_clash ggml-wire-id: 0 block-elems: 1 block-bytes: 4 bits-per-weight: 32.0)
                           FloatDTypeProto.)))))))

(def (main . args)
  (conformance-funflow-main! StdTypesObjectsSpec. args))
