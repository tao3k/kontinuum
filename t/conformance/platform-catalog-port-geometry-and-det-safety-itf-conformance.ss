;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/platform-catalog-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/platform-catalog-port-capability)

(include "conformance-funflow-runner.ss")

(.def (PlatformCatalogPortSpec. @ ConformanceFunflowSpec.)
  target-name:          "platform-catalog-port-geometry-and-det-safety"
  source-path:          "std/contracts/platform-catalog-port-capability.ss"
  boundary-probe-id:    "platform-catalog-port-geometry-and-det-safety:backend-format-slot-geometry-digest-and-cap-bounds"
  concurrency-probe-id: "platform-catalog-port-geometry-and-det-safety:concurrent-8thread-geometry-digest-and-hermetic-storm"
  attack-probe-id:      "platform-catalog-port-geometry-and-det-safety:attack:invalid-dtype-oob-det-flag-or-negative-digest-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let ((kd (cf-jint (cf-jref st "kvDim")))
          (dt (cf-jint (cf-jref st "kvDtype")))
          (fm (cf-jint (cf-jref st "formatKind")))
          (df (cf-jint (cf-jref st "detFlag")))
          (sb (cf-jint (cf-jref st "slotBytes"))))
      (cf-assert-true! "trace-dim-aligned" (and (fx>= kd 32) (fx= (fxmodulo kd 32) 0)))
      (cf-assert-true! "trace-dtype-range" (and (fx>= dt 0) (fx<= dt 15)))
      (cf-assert-true! "trace-fmt-range" (and (fx>= fm 0) (fx<= fm 2)))
      (cf-assert-true! "trace-det-range" (and (fx>= df -1) (fx<= df 1)))
      (cf-assert-eq! "trace-slot-bytes-exact" (kv-slot-bytes kd dt) sb)
      (cf-assert-true! "trace-mla-bytes-pos" (fx> (mla-slot-bytes kd dt) 0))
      (with-platform-catalog-port-capability
        (make-hermetic-platform-catalog-port 'trace-hermetic fm df)
        (lambda ()
          (cf-assert-eq! "trace-probe-fmt" (probe-model-format-kind "/virtual/m") fm)
          (cf-assert-eq! "trace-det-flag" (resolve-linear-det-flag "cpu" "audit" dt) df)))))

  boundary-check!:
  (lambda ()
    ;; 1. Host OS/arch/ISA/page queries
    (cf-assert-true! "os-name-str" (and (string? (host-os-name)) (fx> (string-length (host-os-name)) 0)))
    (cf-assert-true! "arch-name-str" (and (string? (host-arch-name)) (fx> (string-length (host-arch-name)) 0)))
    (cf-assert-true! "isa-name-str" (and (string? (cpu-simd-isa-name)) (fx> (string-length (cpu-simd-isa-name)) 0)))
    (cf-assert-true! "page-bytes-pos" (fx>= (host-os-page-bytes) 4096))

    ;; 2. Backend & format parsing and metadata tables
    (cf-assert-eq! "backend-count-6" (backend-count) 6)
    (cf-assert-eq! "parse-auto" (backend-parse "auto") -1)
    (cf-assert-eq! "parse-empty" (backend-parse "") -1)
    (cf-assert-eq! "parse-non-str" (backend-parse #f) -1)
    (cf-assert-eq! "parse-cpu" (backend-parse "AMX") 0)
    (cf-assert-eq! "parse-metal" (backend-parse "Metal") 1)
    (cf-assert-eq! "parse-cuda" (backend-parse "GPU") 2)
    (cf-assert-eq! "parse-rocm" (backend-parse "HIP") 3)
    (cf-assert-eq! "parse-vulkan" (backend-parse "vulkan") 4)
    (cf-assert-eq! "parse-ascend" (backend-parse "Huawei") 5)
    (cf-assert-eq! "parse-unknown" (backend-parse "bogus-xyz") -2)
    (cf-assert-eq! "bname-0" (backend-name-of 0) "cpu")
    (cf-assert-eq! "bname-1" (backend-name-of 1) "metal")
    (cf-assert-eq! "bname-m1" (backend-name-of -1) "auto")
    (cf-assert-eq! "bname-99" (backend-name-of 99) "unknown")
    (cf-assert-eq! "vendor-metal" (backend-vendor "metal") "Apple")
    (cf-assert-eq! "vendor-unknown" (backend-vendor "bogus") "unknown")
    (cf-assert-eq! "api-cuda" (backend-runtime-api "cuda") "CUDA/cuBLAS/VMM")
    (cf-assert-eq! "devcls-ascend" (backend-device-class "ascend") 3)
    (cf-assert-eq! "devcls-unknown" (backend-device-class "bogus") -1)
    (cf-assert-eq! "osmask-cpu" (backend-os-mask "cpu") 3)
    (cf-assert-eq! "osmask-metal" (backend-os-mask "metal") 2)
    (cf-assert-eq! "osmask-unknown" (backend-os-mask "bogus") 0)

    (cf-assert-eq! "fmt-auto" (format-parse "") 0)
    (cf-assert-eq! "fmt-sf" (format-parse "HF") 1)
    (cf-assert-eq! "fmt-gguf" (format-parse "GGUF") 2)
    (cf-assert-eq! "fmt-unknown" (format-parse "onnx") -1)
    (cf-assert-eq! "fname-2" (format-name 2) "gguf")
    (cf-assert-eq! "fname-9" (format-name 9) "unknown")

    ;; 3. KV / MLA slot geometry & invalid dtype fail-closed hardening
    (cf-assert-eq! "kv-f32" (kv-slot-bytes 128 0) 1024)
    (cf-assert-eq! "kv-f16" (kv-slot-bytes 128 1) 512)
    (cf-assert-eq! "kv-q8"  (kv-slot-bytes 128 6) 272)
    (cf-assert-eq! "kv-q8-unaligned" (kv-slot-bytes 30 6) 0)
    (cf-assert-eq! "kv-nonpos-dim" (kv-slot-bytes 0 0) 0)
    (cf-assert-eq! "kv-neg-dtype" (kv-slot-bytes 128 -1) 0)
    (cf-assert-eq! "kv-oob-dtype" (kv-slot-bytes 128 16) 0)
    (cf-assert-eq! "mla-f32" (mla-slot-bytes 512 0) 2048)
    (cf-assert-eq! "mla-f16" (mla-slot-bytes 512 1) 1024)
    (cf-assert-eq! "mla-q8"  (mla-slot-bytes 512 6) 544)
    (cf-assert-eq! "mla-q8-unaligned" (mla-slot-bytes 500 6) 0)
    (cf-assert-eq! "mla-oob-dtype" (mla-slot-bytes 512 99) 0)

    ;; 4. DAG FNV-64 digest determinism, sensitivity & negative field rejection
    (let ((d1 (dag-desc-compute-digest-fields 1 64 64 64 8 128 4 8 8 32))
          (d2 (dag-desc-compute-digest-fields 1 64 64 64 8 128 4 8 8 32))
          (d3 (dag-desc-compute-digest-fields 2 64 64 64 8 128 4 8 8 32)))
      (cf-assert-eq! "digest-det" d1 d2)
      (cf-assert-true! "digest-nonzero" (> d1 0))
      (cf-assert-true! "digest-sensitive" (not (= d1 d3))))
    (cf-assert-true! "digest-rejects-neg"
      (cf-rejects-error? (lambda () (dag-desc-compute-digest-fields -1 64 64 64 8 128 4 8 8 32))))
    (cf-assert-true! "digest-rejects-nonint"
      (cf-rejects-error? (lambda () (dag-desc-compute-digest-fields 1 64.5 64 64 8 128 4 8 8 32))))

    ;; 5. Kernel registry & default det/format probing
    (cf-assert-eq! "kreg-all" (kernel-registry-count -1) 16)
    (cf-assert-eq! "kreg-cpu" (kernel-registry-count 0) 4)
    (cf-assert-eq! "kreg-metal" (kernel-registry-count 1) 12)
    (cf-assert-eq! "kreg-lookup-hit" (kernel-registry-lookup-name 0 3 0 0 0 1 32) "cpu_pairwise_gemm_f32_0ulp")
    (cf-assert-eq! "kreg-lookup-miss" (kernel-registry-lookup-name 1 3 10 0 0 1 1) "")
    (cf-assert-eq! "det-audit" (default-resolve-linear-det-flag "metal" "audit" 2) 1)
    (cf-assert-eq! "det-fast" (default-resolve-linear-det-flag "cpu" "fast" 0) 0)
    (cf-assert-eq! "det-bad-mode" (default-resolve-linear-det-flag "cpu" "bogus" 0) -1)
    (cf-assert-eq! "det-bad-dtype" (default-resolve-linear-det-flag "cpu" "audit" 16) -1)
    (cf-assert-eq! "det-bad-backend" (default-resolve-linear-det-flag "bogus" "audit" 0) -1)
    (cf-assert-eq! "probe-empty" (default-probe-model-format-kind "") 0)
    (cf-assert-eq! "probe-missing" (default-probe-model-format-kind "/nonexistent/kont-model-xyz.gguf") 0)

    ;; 6. Tier-1 capability port bounds, hermetic scoping & rogue cap fail-closed
    (cf-assert-true! "hermetic-rejects-bad-fmt"
      (cf-rejects-error? (lambda () (make-hermetic-platform-catalog-port 'bad-fmt 9 0))))
    (cf-assert-true! "hermetic-rejects-bad-det"
      (cf-rejects-error? (lambda () (make-hermetic-platform-catalog-port 'bad-det 1 7))))
    (cf-assert-true! "reg-rejects-noncap"
      (cf-rejects-error? (lambda () (register-platform-catalog-port-capability! 'not-a-cap))))
    (cf-assert-true! "with-rejects-noncap"
      (cf-rejects-error? (lambda () (with-platform-catalog-port-capability 'not-a-cap (lambda () 1)))))
    (let ((rogue (make-platform-catalog-port-capability
                   'rogue-cap
                   (lambda (_p) 99)
                   (lambda (_b _m _d) 'not-a-fixnum))))
      (cf-assert-eq! "rogue-is-cap" (platform-catalog-port-capability? rogue) #t)
      (with-platform-catalog-port-capability rogue
        (lambda ()
          (cf-assert-eq! "rogue-fmt-fail-closed" (probe-model-format-kind "/x") 0)
          (cf-assert-eq! "rogue-det-fail-closed" (resolve-linear-det-flag "metal" "audit" 0) -1))))
    ;; Unwound back to default
    (cf-assert-eq! "unwound-det-ok" (resolve-linear-det-flag "metal" "audit" 2) 1))

  properties:
  (list
    (cf-property 'kv-slot-q8-alignment-law
      (gen-fixnum-range 1 256)
      (lambda (_spec dim)
        (let ((b (kv-slot-bytes dim 6)))
          (if (fx= (fxmodulo dim 32) 0)
            (fx= b (fx+ (fx* 2 dim) (fx* 4 (fxquotient dim 32))))
            (fx= b 0))))
      trials: 32 seed: 31501)
    (cf-property 'invalid-dtype-always-zero-bytes
      (gen-fixnum-range 0 4)
      (lambda (_spec idx)
        (let ((dt (vector-ref '#(-5 -1 16 32 999) idx)))
          (and (fx= (kv-slot-bytes 128 dt) 0)
               (fx= (mla-slot-bytes 512 dt) 0))))
      trials: 20 seed: 31502))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((dim (fx* 32 (fx+ 1 (fxmodulo (fx+ tid iter) 8))))
           (fm  (fxmodulo (fx+ tid iter) 3))
           (df  (fx- (fxmodulo (fx+ tid iter) 3) 1))
           (d   (dag-desc-compute-digest-fields tid dim 64 64 8 128 4 8 8 32)))
      (cf-assert-true! "conc-digest-pos" (> d 0))
      (cf-assert-eq! "conc-kv-q8" (kv-slot-bytes dim 6) (fx+ (fx* 2 dim) (fx* 4 (fxquotient dim 32))))
      (with-platform-catalog-port-capability
        (make-hermetic-platform-catalog-port 'conc-hermetic fm df)
        (lambda ()
          (cf-assert-eq! "conc-fmt" (probe-model-format-kind "/v") fm)
          (cf-assert-eq! "conc-det" (resolve-linear-det-flag "cpu" "fast" 0) df)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((kd (cf-jint (cf-jref final-st "kvDim")))
          (dt (cf-jint (cf-jref final-st "kvDtype")))
          (fm (cf-jint (cf-jref final-st "formatKind")))
          (df (cf-jint (cf-jref final-st "detFlag"))))
      (and (or (fx> dt 15) (fx> fm 2) (fx> df 1))
           (fx= (kv-slot-bytes kd dt) 0)
           (fx= (mla-slot-bytes kd dt) 0)
           (cf-rejects-error? (lambda () (make-hermetic-platform-catalog-port 'bad-atk fm df)))
           (cf-rejects-error? (lambda () (dag-desc-compute-digest-fields -1 64 64 64 8 128 4 8 8 32)))))))

(def (main . args)
  (conformance-funflow-main! PlatformCatalogPortSpec. args))
