;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/config/dynamic-config-coupled.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config-state
        :tao3k/kontinuum/runtime/config/dynamic-config-coupled)

(include "conformance-funflow-runner.ss")

(.def (RuntimeConfigDynamicConfigCoupledSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-config-dynamic-config-coupled-safety"
  source-path:          "runtime/config/dynamic-config-coupled.ss"
  boundary-probe-id:    "runtime-config-dynamic-config-coupled-safety:bounds"
  concurrency-probe-id: "runtime-config-dynamic-config-coupled-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"      (dynamic-config-coupled-sealed?))
    (cf-assert-true! "contract"    (object? DynamicConfigCoupledContract.))
    (cf-assert-eq!   "vsync-ceil"  (.@ DynamicConfigCoupledContract. vsync-dense-budget-ceiling) 12000)
    (cf-assert-eq!   "kv-per-mod"  (.@ DynamicConfigCoupledContract. multi-model-kv-slabs-per-model) 32)
    (cf-assert-eq!   "min-sram"    (.@ DynamicConfigCoupledContract. min-cps-sram-bytes) 8192)
    (cf-assert-true! "single-pass" (.@ DynamicConfigCoupledContract. single-pass-snapshot-digest?))

    ;; 2. Canonical JSON key-order invariance for BOTH small (<=32) and large (>32 merge-sort) tables
    (let ((h1 (make-hash-table))
          (h2 (make-hash-table)))
      (hash-put! h1 "z" 1)
      (hash-put! h1 "a" (list 'sym #t 42))
      (hash-put! h1 "m" "hi")
      (hash-put! h2 "m" "hi")
      (hash-put! h2 "z" 1)
      (hash-put! h2 "a" (list 'sym #t 42))
      (let ((s1 (dc-canonical-json-string h1))
            (s2 (dc-canonical-json-string h2)))
        (cf-assert-true! "canon-sm-eq" (string=? s1 s2))
        (cf-assert-true! "canon-sm-ord" (string=? s1 "{\"a\":[\"sym\",true,42],\"m\":\"hi\",\"z\":1}"))))

    (let ((big1 (make-hash-table))
          (big2 (make-hash-table)))
      (let lp ((i 0))
        (when (fx< i 40)
          (let ((k (string-append "k" (if (fx< i 10) "0" "") (number->string i))))
            (hash-put! big1 k i)
            (lp (fx+ i 1)))))
      (let lp ((i 39))
        (when (fx>= i 0)
          (let ((k (string-append "k" (if (fx< i 10) "0" "") (number->string i))))
            (hash-put! big2 k i)
            (lp (fx- i 1)))))
      (cf-assert-true! "canon-big-eq"
        (string=? (dc-canonical-json-string big1) (dc-canonical-json-string big2))))

    ;; 3. Pure coupled-obligations admissibility boundaries (Obligations A..F)
    (cf-assert-true!  "adm-ok-dense"  (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 2048 1024 2 64 2 16384 32768))
    (cf-assert-true!  "adm-ok-sparse" (dc-coupled-obligations-admissible? 0 28 #f 4000 8 #f 0 1024 1 16 1 8192 8192))
    (cf-assert-false! "adm-neg-cold"  (dc-coupled-obligations-admissible? -1 32 #t 3000 4 #t 2048 1024 2 64 2 16384 32768))
    (cf-assert-false! "adm-cold-ge"   (dc-coupled-obligations-admissible? 32 32 #t 3000 4 #t 2048 1024 2 64 2 16384 32768))
    (cf-assert-false! "adm-vsync-hi"  (dc-coupled-obligations-admissible? 4 32 #t 3001 4 #t 2048 1024 2 64 2 16384 32768))
    (cf-assert-false! "adm-think-lo"  (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 512 1024 2 64 2 16384 32768))
    (cf-assert-false! "adm-pw0"       (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 2048 1024 0 64 2 16384 32768))
    (cf-assert-false! "adm-kv-short"  (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 2048 1024 2 63 2 16384 32768))
    (cf-assert-false! "adm-sram-lo"   (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 2048 1024 2 64 2 8191 32768))
    (cf-assert-false! "adm-sram-hi"   (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 2048 1024 2 64 2 32769 32768))

    ;; 4. Live DynamicConfig runtime: bundle digest == single-pass export digest, doctor, presets
    (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
           (d0   (dynamic-config-bundle-digest rt))
           (doc  (dynamic-config-doctor-hash rt))
           (exp  (dynamic-config-bundle-export-hash rt))
           (cat  (dynamic-config-presets-catalog-hash)))
      (cf-assert-true! "dig-64"   (and (string? d0) (fx= (string-length d0) 64)))
      (cf-assert-true! "doc-ok"   (eq? (hash-get doc "ok") #t))
      (cf-assert-eq!   "doc-f0"   (hash-get doc "failed_count") 0)
      (cf-assert-true! "doc-cnt"  (fx>= (hash-get doc "checked_count") 5))
      (cf-assert-true! "doc-dig"  (string=? (hash-get doc "bundle_digest") d0))
      (cf-assert-true! "exp-ok"   (eq? (hash-get exp "ok") #t))
      (cf-assert-true! "exp-dok"  (eq? (hash-get exp "doctor_ok") #t))
      (cf-assert-eq!   "exp-df0"  (hash-get exp "doctor_failed_count") 0)
      (cf-assert-true! "exp-dig"  (string=? (hash-get exp "bundle_digest") d0))
      (cf-assert-true! "cat-ok"   (eq? (hash-get cat "ok") #t))
      (cf-assert-true! "cat-cnt"  (fx>= (hash-get cat "preset_count") 4))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (dynamic-config-coupled-sealed?))
    (let ((h (make-hash-table)))
      (hash-put! h "b" wid)
      (hash-put! h "a" (fx+ wid 1))
      (cf-assert-true! "p8-json"
        (string=? (dc-canonical-json-string h)
                  (string-append "{\"a\":" (number->string (fx+ wid 1))
                                 ",\"b\":" (number->string wid) "}")))
      (cf-assert-true! "p8-adm"
        (dc-coupled-obligations-admissible? 4 32 #t 3000 4 #t 2048 1024 2 64 2 16384 32768))))

  check-state!:
  (lambda (st tag)
    (let ((chk    (cf-st-get st "checkedObligations" -1))
          (rc     (cf-st-get st "rollingCold" 99))
          (ml     (cf-st-get st "minLayers" 0))
          (cs     (cf-st-get st "cpsSram" 0))
          (ts     (cf-st-get st "tileSram" 0))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true! (string-append tag ":chk")    (and (fx>= chk 0) (fx<= chk 5)))
      (cf-assert-true! (string-append tag ":sealed") (and sealed (dynamic-config-coupled-sealed?)))
      (cf-assert-true! (string-append tag ":adm")
        (dc-coupled-obligations-admissible? rc ml #t 3000 4 #t 2048 1024 2 64 2 cs ts))
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeConfigDynamicConfigCoupledSafetySpec. args))
