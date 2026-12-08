;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0175: Native Scheme Platform Catalog, Format/Backend Naming, DAG Digest
;;; & KV/MLA Slot Geometry (`runtime/emmu-kv/platform-catalog.ss`).
;;;
;;; Replaces 16 pure-static / pure-arithmetic C FFI bindings across
;;; `csrc/ffi-platform.ss` (8), `csrc/ffi-engine.ss` (7), and `csrc/ffi-emmu.ss` (1)
;;; using Gambit built-in `cond-expand` and `(system-type)`. Zero FFI imports.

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

(def +fnv64-offset+ 14695981039346656037)
(def +fnv64-prime+  1099511628211)
(def +u64-mask+     #xFFFFFFFFFFFFFFFF)

(def (host-os-name) => :string
  (cond-expand
    (linux  "linux")
    (darwin "darwin")
    (else   "unsupported")))

(def (host-arch-name) => :string
  (let ((a (symbol->string (car (system-type)))))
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
      (cond-expand
        (darwin +backend-metal+)
        (else   +backend-cpu+))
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
  (bitwise-and (* (bitwise-xor h (bitwise-and v #xFFFFFFFF)) +fnv64-prime+) +u64-mask+))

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
  (cond-expand
    (darwin
     (if (string=? (host-arch-name) "arm64") 16384 4096))
    (else 4096)))
