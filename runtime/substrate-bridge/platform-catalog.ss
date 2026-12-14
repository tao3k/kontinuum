;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0175: Native Scheme Platform Catalog, Format/Backend Naming, DAG Digest
;;; & KV/MLA Slot Geometry (`runtime/substrate-bridge/platform-catalog.ss`).
;;;
;;; Replaces 16 pure-static / pure-arithmetic C FFI bindings across
;;; `csrc/ffi-platform.ss` (8), `csrc/ffi-engine.ss` (7), and `csrc/ffi-emmu.ss` (1)
;;; using Tier-1 `HostOsTelemetryCap.` (`host.telemetry`). Zero FFI imports.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +u64-mask+ +fnv64-offset+ +fnv64-prime+ fnv64-mix-u32)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-arch-name host-os-port-kind host-os-port-page-size)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists? host-storage-file-type host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/substrate-platform-port-capability
                 make-platform-catalog-port-capability
                 register-platform-catalog-port-capability!))

(export
  host-os-name
  host-arch-name
  cpu-simd-isa-name
  backend-count
  backend-parse
  backend-name-of
  backend-vendor
  backend-runtime-api
  backend-device-class
  backend-os-mask
  format-parse
  format-name
  probe-model-format-kind
  resolve-linear-det-flag
  kernel-registry-count
  kernel-registry-lookup-name
  dag-desc-compute-digest-fields
  kv-slot-bytes
  mla-slot-bytes
  host-os-page-bytes)

;; Backend IDs (matching `kont_backend.h`)
(def +backend-auto+   -1)
(def +backend-cpu+     0)
(def +backend-metal+   1)
(def +backend-cuda+    2)
(def +backend-rocm+    3)
(def +backend-vulkan+  4)
(def +backend-ascend+  5)
(def +backend-count+   6)

;; Device classes (`kont_backend.h`)
(def +dev-cpu+          0)
(def +dev-discrete-gpu+ 1)
(def +dev-unified-gpu+  2)
(def +dev-npu+          3)

;; OS bitmasks
(def +os-linux+  1)
(def +os-darwin+ 2)
(def +os-posix+  3)

;; Format kinds
(def +fmt-auto+        0)
(def +fmt-safetensors+ 1)
(def +fmt-gguf+        2)

;; Dtype constants for KV/MLA slot geometry (`kont_tensor.h`)
(def +dtype-f32+  0)
(def +dtype-q8-0+ 6)

(def (host-os-name) => :string
  (case (host-os-port-kind)
    ((linux) "linux")
    ((macos) "darwin")
    (else    "unsupported")))

(def (host-arch-name) => :string
  (let ((a (symbol->string (host-os-port-arch-name))))
    (cond
     ((or (string=? a "arm64") (string=? a "aarch64")) "arm64")
     ((or (string=? a "x86_64") (string=? a "amd64"))  "x86_64")
     ((string=? a "riscv64")                           "riscv64")
     (else "unknown"))))

(def (cpu-simd-isa-name) => :string
  (let ((arch (host-arch-name)))
    (cond
     ((string=? arch "arm64")   "arm64-neon")
     ((string=? arch "x86_64")  "x86_64-avx2-fma")
     (else "c11-scalar"))))

(def (backend-count) => :fixnum
  +backend-count+)

(def (backend-parse name) => :fixnum
  (if (or (not (string? name)) (fx= (string-length name) 0))
    +backend-auto+
    (let ((s (string-downcase name)))
      (cond
       ((string=? s "auto") +backend-auto+)
       ((or (string=? s "cpu") (string=? s "amx") (string=? s "accelerate")) +backend-cpu+)
       ((or (string=? s "metal") (string=? s "mps")) +backend-metal+)
       ((or (string=? s "cuda") (string=? s "gpu"))  +backend-cuda+)
       ((or (string=? s "rocm") (string=? s "hip"))  +backend-rocm+)
       ((string=? s "vulkan") +backend-vulkan+)
       ((or (string=? s "ascend") (string=? s "cann")
            (string=? s "npu") (string=? s "huawei")) +backend-ascend+)
       (else -2)))))

(def (backend-name-of (id : :fixnum)) => :string
  (case id
    ((0) "cpu")
    ((1) "metal")
    ((2) "cuda")
    ((3) "rocm")
    ((4) "vulkan")
    ((5) "ascend")
    ((-1) "auto")
    (else "unknown")))

(def (%resolve-backend-id name) => :fixnum
  (let ((id (backend-parse name)))
    (if (fx= id +backend-auto+)
      (if (eq? (host-os-port-kind) 'macos)
        +backend-metal+
        +backend-cpu+)
      id)))

(def (backend-vendor name) => :string
  (case (%resolve-backend-id name)
    ((0) "Portable")
    ((1) "Apple")
    ((2) "NVIDIA")
    ((3) "AMD")
    ((4) "Khronos")
    ((5) "Huawei")
    (else "unknown")))

(def (backend-runtime-api name) => :string
  (case (%resolve-backend-id name)
    ((0) "C11/SIMD/POSIX")
    ((1) "Metal/MSL")
    ((2) "CUDA/cuBLAS/VMM")
    ((3) "ROCm/HIP/rocBLAS")
    ((4) "Vulkan Compute")
    ((5) "CANN/AscendCL")
    (else "unknown")))

(def (backend-device-class name) => :fixnum
  (case (%resolve-backend-id name)
    ((0) +dev-cpu+)
    ((1) +dev-unified-gpu+)
    ((2) +dev-discrete-gpu+)
    ((3) +dev-discrete-gpu+)
    ((4) +dev-unified-gpu+)
    ((5) +dev-npu+)
    (else -1)))

(def (backend-os-mask name) => :fixnum
  (case (%resolve-backend-id name)
    ((0) +os-posix+)
    ((1) +os-darwin+)
    ((2) +os-linux+)
    ((3) +os-linux+)
    ((4) +os-linux+)
    ((5) +os-linux+)
    (else 0)))

(def (format-parse name) => :fixnum
  (if (or (not (string? name)) (fx= (string-length name) 0))
    +fmt-auto+
    (let ((s (string-downcase name)))
      (cond
       ((string=? s "auto") +fmt-auto+)
       ((or (string=? s "safetensors") (string=? s "hf")) +fmt-safetensors+)
       ((string=? s "gguf") +fmt-gguf+)
       (else -1)))))

(def (format-name (kind : :fixnum)) => :string
  (case kind
    ((0) "auto")
    ((1) "safetensors")
    ((2) "gguf")
    (else "unknown")))

(def (%fnv64-mix-u32 h v)
  (fnv64-mix-u32 h v))

(def (dag-desc-compute-digest-fields
       flags cpu-gqa-min-ops cpu-mla-min-ops cpu-ssm-min-ops
       metal-moe-4sg-min-batch metal-moe-4sg-min-dim metal-moe-rms-min-batch
       metal-fused-swiglu-max-b metal-multi-proj-max-b cuda-graph-max-batch)
  (let* ((h +fnv64-offset+)
         (h (%fnv64-mix-u32 h flags))
         (h (%fnv64-mix-u32 h cpu-gqa-min-ops))
         (h (%fnv64-mix-u32 h cpu-mla-min-ops))
         (h (%fnv64-mix-u32 h cpu-ssm-min-ops))
         (h (%fnv64-mix-u32 h (bitwise-and metal-moe-4sg-min-batch #xFFFF)))
         (h (%fnv64-mix-u32 h (bitwise-and metal-moe-4sg-min-dim #xFFFF)))
         (h (%fnv64-mix-u32 h (bitwise-and metal-moe-rms-min-batch #xFFFF)))
         (h (%fnv64-mix-u32 h (bitwise-and metal-fused-swiglu-max-b #xFFFF)))
         (h (%fnv64-mix-u32 h (bitwise-and metal-multi-proj-max-b #xFFFF)))
         (h (%fnv64-mix-u32 h (bitwise-and cuda-graph-max-batch #xFFFF))))
    (if (= h 0) 1 h)))

(def (kv-slot-bytes (kv-dim : :fixnum) (kv-dtype : :fixnum)) => :fixnum
  (cond
   ((fx<= kv-dim 0) 0)
   ((fx= kv-dtype +dtype-q8-0+)
    (if (not (fx= (fxmodulo kv-dim 32) 0))
      0
      (fx+ (fx* 2 kv-dim) (fx* 4 (fxquotient kv-dim 32)))))
   ((fx= kv-dtype +dtype-f32+)
    (fx* 8 kv-dim))
   (else
    (fx* 4 kv-dim))))

(def (mla-slot-bytes (latent-dim : :fixnum) (kv-dtype : :fixnum)) => :fixnum
  (cond
   ((fx<= latent-dim 0) 0)
   ((fx= kv-dtype +dtype-q8-0+)
    (if (not (fx= (fxmodulo latent-dim 32) 0))
      0
      (fx+ latent-dim (fx* 2 (fxquotient latent-dim 32)))))
   ((fx= kv-dtype +dtype-f32+)
    (fx* 4 latent-dim))
   (else
    (fx* 2 latent-dim))))

(def (host-os-page-bytes) => :fixnum
  (host-os-port-page-size))

;; Pure-Scheme weight container format probe (replaces `c-kont-format-probe`, ADR-0194).
;; Returns 2 (GGUF), 1 (SafeTensors), or 0 (auto/unknown).
(def (probe-model-format-kind (path : :string)) => :fixnum
  (cond
    ((or (fx= (string-length path) 0) (not (host-storage-file-exists? path))) +fmt-auto+)
    ((eq? (host-storage-file-type path) 'directory)
     (if (or (host-storage-file-exists? (host-storage-path-expand "config.json" path))
             (host-storage-file-exists? (host-storage-path-expand "model.safetensors" path))
             (host-storage-file-exists? (host-storage-path-expand "model.safetensors.index.json" path)))
       +fmt-safetensors+
       +fmt-auto+))
    (else
     (:- (with-catch
       (lambda (_e) +fmt-auto+)
       (lambda ()
         (let ((hdr (make-u8vector 4 0)))
           (host-storage-call-with-input-file (list path: path)
             (lambda (ip)
               (let ((n (read-subu8vector hdr 0 4 ip)))
                 (if (and (fx= n 4)
                          (fx= (u8vector-ref hdr 0) 71)  ; 'G'
                          (fx= (u8vector-ref hdr 1) 71)  ; 'G'
                          (fx= (u8vector-ref hdr 2) 85)  ; 'U'
                          (fx= (u8vector-ref hdr 3) 70)) ; 'F'
                   +fmt-gguf+
                   (if (let ((plen (string-length path)))
                         (and (fx>= plen 12)
                              (string-suffix? ".safetensors" path)))
                     +fmt-safetensors+
                     +fmt-auto+)))))))) :fixnum))))

;; Pure-Scheme linear execution mode -> deterministic flag resolver
;; (replaces `c-kont-linear-resolve-det-flag`, ADR-0194).
;; Returns 1 (Audit0ULP), 0 (FastCommodity), or -1 (fail-closed reject).
(def (resolve-linear-det-flag (backend-name : :string) (mode-str : :string) (weight-dtype : :fixnum)) => :fixnum
  (let ((b (backend-parse backend-name))
        (m (string-downcase mode-str)))
    (cond
      ((or (fx< b 0) (fx< weight-dtype 0) (fx> weight-dtype 15)) -1)
      ((or (string=? m "audit") (string=? m "audit-0ulp") (string=? m "audit_0ulp")
           (string=? m "0ulp") (string=? m "deterministic") (string=? m "det"))
       1)
      ((or (string=? m "fast") (string=? m "fast-commodity") (string=? m "fast_commodity")
           (string=? m "commodity"))
       0)
      (else -1))))

;; Pure-Scheme 6-tuple deterministic kernel registry catalog
;; (replaces `c-kont-registry-kernel-count` & `c-kont-registry-lookup-name`, ADR-0194).
(def +kernel-registry-entries+
  ;; (backend-id op-kind w-dtype act-dtype kv-dtype det-flag name)
  '((0 3 0 0 0 0 "cpu_accelerate_sgemm_f32")
    (0 3 0 0 0 1 "cpu_pairwise_gemm_f32_0ulp")
    (0 3 1 0 0 1 "cpu_pairwise_gemm_f16_0ulp")
    (0 3 2 0 0 1 "cpu_pairwise_gemm_q4_0_0ulp")
    (1 3 0 0 1 1 "kont_msl_gemm_f32_0ulp")
    (1 3 1 0 1 0 "mps_gemm_f16")
    (1 3 1 0 1 1 "kont_msl_gemm_f16_0ulp_64x64_dirA")
    (1 3 2 0 1 1 "kont_msl_gemm_q4_0_0ulp")
    (1 3 3 0 1 1 "kont_msl_gemm_bf16_tiled")
    (1 3 4 0 1 1 "kont_msl_gemm_fp8_e4m3_tiled")
    (1 3 6 0 1 1 "kont_msl_gemm_q8_0_tiled")
    (1 3 7 0 1 1 "kont_msl_gemm_q4_k_tiled")
    (1 3 8 0 1 1 "kont_msl_gemm_q6_k_tiled")
    (1 6 1 0 1 1 "kont_msl_fused_gate_up_swiglu_f16_0ulp")
    (1 6 2 0 1 1 "kont_msl_fused_gate_up_swiglu_q4_0ulp")
    (1 7 2 0 1 1 "kont_msl_lm_head_q4_vec4_0ulp")))

(def (kernel-registry-count (backend-id : :fixnum)) => :fixnum
  (let lp ((xs +kernel-registry-entries+) (n 0))
    (if (null? xs)
      n
      (lp (cdr xs)
          (if (or (fx< backend-id 0) (fx= (caar xs) backend-id)) (fx+ n 1) n)))))

(def (kernel-registry-lookup-name (backend-id : :fixnum) (op-kind : :fixnum)
                                  (w-dtype : :fixnum) (act-dtype : :fixnum)
                                  (kv-dtype : :fixnum) (det-flag : :fixnum)
                                  (_batch : :fixnum)) => :string
  (let lp ((xs +kernel-registry-entries+))
    (if (null? xs)
      ""
      (let ((e (car xs)))
        (if (and (fx= (list-ref e 0) backend-id)
                 (fx= (list-ref e 1) op-kind)
                 (fx= (list-ref e 2) w-dtype)
                 (fx= (list-ref e 3) act-dtype)
                 (fx= (list-ref e 4) kv-dtype)
                 (fx= (list-ref e 5) det-flag))
          (:- (list-ref e 6) :string)
          (lp (cdr xs)))))))

(register-platform-catalog-port-capability!
  (make-platform-catalog-port-capability
    'native-platform-catalog-port
    probe-model-format-kind
    resolve-linear-det-flag))
