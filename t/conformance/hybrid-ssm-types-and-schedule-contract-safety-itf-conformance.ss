;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `models/hybrid-ssm/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/hybrid-ssm/types)

(include "conformance-funflow-runner.ss")

(def (%mk-sched n)
  (let ((s (make-string n #\S)))
    (when (fx> n 1)
      (string-set! s (fx- n 1) #\G))
    s))

(.def (HybridSsmTypesContractSpec. @ ConformanceFunflowSpec.)
  target-name:          "hybrid-ssm-types-and-schedule-contract-safety"
  source-path:          "models/hybrid-ssm/types.ss"
  boundary-probe-id:    "hybrid-ssm-types-and-schedule-contract-safety:layer-kind-schedule-conv-kernel-and-config-bounds"
  concurrency-probe-id: "hybrid-ssm-types-and-schedule-contract-safety:concurrent-8thread-hybrid-ssm-type-validation-storm"
  attack-probe-id:      "hybrid-ssm-types-and-schedule-contract-safety:attack:empty-schedule-invalid-char-or-conv1-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((nh (cf-jint (cf-jref st "ssmHeads")))
           (kd (cf-jint (cf-jref st "headKDim")))
           (vd (cf-jint (cf-jref st "headVDim")))
           (ck (cf-jint (cf-jref st "convKernel")))
           (sl (cf-jint (cf-jref st "schedLen")))
           (lk (if (fx= (cf-jint (cf-jref st "layerKindCode")) 1) 'gqa 'deltanet))
           (sc (%mk-sched sl))
           (cfg (make-deltanet-ssm-config nh kd vd ck sc)))
      (cf-assert-true! "replay-layer-kind" (and (layer-kind-sym? lk) (element? LayerKindSymbol lk)))
      (cf-assert-true! "replay-sched-ok" (hybrid-layer-schedule-valid? sc))
      (cf-assert-true! "replay-cfg-valid" (and (deltanet-ssm-config-valid? cfg) (element? DeltanetSsmConfigType cfg)))))

  boundary-check!:
  (lambda ()
    ;; 1. Closed LayerKindSymbol
    (cf-assert-true! "lk-gqa" (and (layer-kind-sym? 'gqa) (element? LayerKindSymbol 'gqa)))
    (cf-assert-true! "lk-deltanet" (and (layer-kind-sym? 'deltanet) (element? LayerKindSymbol 'deltanet)))
    (cf-assert-false! "lk-bad" (or (layer-kind-sym? 'mla) (element? LayerKindSymbol 'mla)))

    ;; 2. Hybrid layer schedule validity
    (cf-assert-true! "sched-ssg" (hybrid-layer-schedule-valid? "SSGSSSGG"))
    (cf-assert-true! "sched-ssaa" (hybrid-layer-schedule-valid? "SsAaGg"))
    (cf-assert-false! "sched-empty" (hybrid-layer-schedule-valid? ""))
    (cf-assert-false! "sched-bad-char" (hybrid-layer-schedule-valid? "SSX"))
    (cf-assert-false! "sched-non-str" (hybrid-layer-schedule-valid? 'SSG))

    ;; 3. DeltanetSsmConfigType geometry & fail-closed rejections
    (cf-assert-true! "cfg-ok" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 64 64 4 "SSGSSSGG")))
    (cf-assert-true! "cfg-conv2-ok" (deltanet-ssm-config-valid? (make-deltanet-ssm-config 1 16 16 2 "S")))
    (cf-assert-false! "cfg-heads0-rej" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 0 64 64 4 "SSG")))
    (cf-assert-false! "cfg-kdim0-rej" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 0 64 4 "SSG")))
    (cf-assert-false! "cfg-vdim-neg-rej" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 64 -8 4 "SSG")))
    (cf-assert-false! "cfg-conv1-rej" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 64 64 1 "SSG")))
    (cf-assert-false! "cfg-empty-sched-rej" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 64 64 4 "")))
    (cf-assert-false! "cfg-bad-sched-rej" (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 64 64 4 "S?A")))
    (cf-assert-false! "cfg-non-struct-rej" (element? DeltanetSsmConfigType 'not-a-config)))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx _w i)
    (let ((ok-cfg (make-deltanet-ssm-config (fx+ 4 i) 64 64 4 "SSAG"))
          (bad-cfg (make-deltanet-ssm-config 4 64 64 1 "SSAG")))
      (cf-assert-true! "conc-ok" (element? DeltanetSsmConfigType ok-cfg))
      (cf-assert-false! "conc-bad" (element? DeltanetSsmConfigType bad-cfg))
      (cf-assert-true! "conc-lk" (element? LayerKindSymbol 'deltanet))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nh (cf-jint (cf-jref final-st "ssmHeads")))
          (kd (cf-jint (cf-jref final-st "headKDim")))
          (vd (cf-jint (cf-jref final-st "headVDim")))
          (ck (cf-jint (cf-jref final-st "convKernel")))
          (sl (cf-jint (cf-jref final-st "schedLen")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx<= nh 0) (fx<= kd 0) (fx<= vd 0) (fx< ck 2) (fx<= sl 0))
        (let ((sc (if (fx<= sl 0) "" (%mk-sched sl))))
          (cf-assert-false! "attack-bad-ssm-cfg"
            (element? DeltanetSsmConfigType (make-deltanet-ssm-config nh kd vd ck sc)))
          (cf-assert-false! "attack-conv1"
            (element? DeltanetSsmConfigType (make-deltanet-ssm-config 4 64 64 1 "SSG")))
          (cf-assert-false! "attack-empty-sched"
            (hybrid-layer-schedule-valid? "")))))))

(def (main . args)
  (conformance-funflow-main! HybridSsmTypesContractSpec. args))
