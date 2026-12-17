;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/looped-depth/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/looped-depth/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ModelsLoopedDepthTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "models-looped-depth-config-and-hadamard-types-safety"
  source-path:          "models/looped-depth/types.ss"
  boundary-probe-id:    "models-looped-depth-config-and-hadamard-types-safety:bounds"
  concurrency-probe-id: "models-looped-depth-config-and-hadamard-types-safety:p8-storm"
  attack-probe-id:      "models-looped-depth-config-and-hadamard-types-safety:attack:bad-pass-or-fwht"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((cs  (cf-jint (cf-jref st "coreStart")))
           (ce  (cf-jint (cf-jref st "coreEnd")))
           (mp  (cf-jint (cf-jref st "maxPasses")))
           (ap  (cf-jint (cf-jref st "activePasses")))
           (hb  (cf-jint (cf-jref st "hadamardBlock")))
           (lr  (cf-jint (cf-jref st "loraRank")))
           (la  (if (fx> lr 0) 32.0 0.0))
           (cfg (make-looped-depth-config cs ce mp ap 128 128 lr la 12 0.15 #t #t hb)))
      (cf-assert-true! "replay-cfg-valid" (looped-depth-config-valid? cfg))
      (cf-assert-true! "replay-poo-type-ok" (element? LoopedDepthConfigType cfg))
      (cf-assert-eq! "replay-validate-id" (validate-looped-depth-config! cfg) cfg)))

  boundary-check!:
  (lambda ()
    ;; 1. Closed segment alphabet & Hadamard power-of-two domain
    (for-each (lambda (s)
                (cf-assert-true! "seg-sym-ok" (loop-segment-sym? s))
                (cf-assert-true! "seg-type-ok" (element? LoopSegmentSymbol s)))
              '(prelude core coda))
    (cf-assert-false! "seg-sym-bad" (loop-segment-sym? 'epilogue))
    (cf-assert-false! "seg-type-bad" (element? LoopSegmentSymbol 'epilogue))

    (for-each (lambda (n) (cf-assert-true! "hb-ok" (hadamard-block-valid? n))) '(2 4 64 128 256 1024))
    (for-each (lambda (n) (cf-assert-false! "hb-bad" (hadamard-block-valid? n))) '(-4 0 1 3 96 127))
    (cf-assert-true! "vec-type-ok" (element? SchemeVectorType '#(1 2 3)))
    (cf-assert-false! "vec-type-bad" (element? SchemeVectorType '(1 2 3)))
    (cf-assert-true! "list-type-ok" (element? SchemeListType '(1 2 3)))
    (cf-assert-false! "list-type-bad" (element? SchemeListType '#(1 2 3)))

    ;; 2. Exhaustive single-field invalidation across all 13 fields of looped-depth-config
    (let ((valid-cfg (make-looped-depth-config 24 40 4 3 128 128 16 32.0 12 0.15 #t #t 128))
          (zero-lora (make-looped-depth-config 0 16 1 1 0 0 0 0.0 0 0.0 #f #f 2)))
      (cf-assert-true! "valid-cfg-ok" (looped-depth-config-valid? valid-cfg))
      (cf-assert-true! "zero-lora-ok" (looped-depth-config-valid? zero-lora))
      (cf-assert-eq! "validate-returns-cfg" (validate-looped-depth-config! valid-cfg) valid-cfg))

    (let ((invalids
            (list
              'not-a-struct
              (make-looped-depth-config -1 40 4 3 128 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 40 40 4 3 128 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 40 24 4 3 128 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 0 1 128 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 0 128 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 5 128 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 -1 128 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 -1 16 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 -1 32.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 0.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 -1.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 +nan.0 12 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 32.0 -1 0.15 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 32.0 12 -0.1 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 32.0 12 +inf.0 #t #t 128)
              (make-looped-depth-config 24 40 4 3 128 128 16 32.0 12 0.15 #t #t 1)
              (make-looped-depth-config 24 40 4 3 128 128 16 32.0 12 0.15 #t #t 96))))
      (for-each (lambda (bad)
                  (cf-assert-false! "invalid-cfg-pred" (looped-depth-config-valid? bad))
                  (cf-assert-false! "invalid-poo-type" (element? LoopedDepthConfigType bad))
                  (cf-assert-rejects! "validate-rejects" (lambda () (validate-looped-depth-config! bad))))
                invalids)))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k   (fxmodulo (fx+ tid iter) 3))
           (hb  (cond ((fx= k 0) 64) ((fx= k 1) 128) (else 1024)))
           (cfg (make-looped-depth-config 8 24 4 (fx+ 1 k) 64 64 16 32.0 8 0.15 #t #t hb)))
      (cf-assert-true! "w-hb-ok" (hadamard-block-valid? hb))
      (cf-assert-true! "w-cfg-ok" (looped-depth-config-valid? cfg))
      (cf-assert-eq! "w-validate-ok" (validate-looped-depth-config! cfg) cfg)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((cs  (cf-jint (cf-jref final-st "coreStart")))
           (ce  (cf-jint (cf-jref final-st "coreEnd")))
           (mp  (cf-jint (cf-jref final-st "maxPasses")))
           (ap  (cf-jint (cf-jref final-st "activePasses")))
           (hb  (cf-jint (cf-jref final-st "hadamardBlock")))
           (lr  (cf-jint (cf-jref final-st "loraRank")))
           (bad (make-looped-depth-config cs ce mp ap 128 128 lr 32.0 12 0.15 #t #t hb)))
      (cf-assert-false! "attack-hb-bad" (hadamard-block-valid? hb))
      (cf-assert-false! "attack-cfg-invalid" (looped-depth-config-valid? bad))
      (cf-assert-rejects! "attack-validate-rejects" (lambda () (validate-looped-depth-config! bad))))))

(def (main . args)
  (conformance-funflow-main! ModelsLoopedDepthTypesSpec. args))
