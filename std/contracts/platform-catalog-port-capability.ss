;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Platform Catalog Capability Port, Backend/Format
;;; Naming, DAG Digest & KV/MLA Slot Geometry
;;; (`std/contracts/platform-catalog-port-capability.ss`).
;;;
;;; Single Source of Truth for platform catalog queries, slot geometry,
;;; DAG descriptor FNV-64 digest, kernel registry catalog, and
;;; `PlatformCatalogPortCap.` (`substrate.platform-catalog-port`).
;;; All filesystem and OS metadata queries flow strictly through Tier-1
;;; `HostStorageCap.` and `HostOsPortCap.`; zero `std/ops` imports, zero FFI.
;;;
;;; Proven in `TotalRuntimeSubstrateControllerDecouplingSafety.lean` (12 theorems)
;;; and `total_runtime_substrate_controller_decoupling_negative_mutants.qnt` (5/5 NEG).

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss"
        "host-io-clock-port-capability.ss"
        "host-os-port-capability.ss")

(export
  ;; Tier-1 Platform Catalog Port Capability Slice
  PlatformCatalogPortContract
  PlatformCatalogPortCap.
  make-platform-catalog-port-capability
  make-hermetic-platform-catalog-port
  platform-catalog-port-capability?
  register-platform-catalog-port-capability!
  unregister-platform-catalog-port-capability!
  active-platform-catalog-port-capability
  with-platform-catalog-port-capability
  substrate-probe-model-format-kind
  substrate-resolve-linear-det-flag
  ;; Pure-Scheme Platform Catalog, Slot Geometry & Kernel Registry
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
  default-probe-model-format-kind
  default-resolve-linear-det-flag
  kernel-registry-count
  kernel-registry-lookup-name
  dag-desc-compute-digest-fields
  kv-slot-bytes
  mla-slot-bytes
  host-os-page-bytes
        platform-catalog-port-fault-count
        reset-platform-catalog-port-fault-count!)

(def *platform-catalog-port-fault-count* (make-atomic-fxbox 0))
(def (platform-catalog-port-fault-count) => :fixnum (atomic-fxbox-ref *platform-catalog-port-fault-count* (memory-order acquire)))
(def (reset-platform-catalog-port-fault-count!) (atomic-fxbox-set! *platform-catalog-port-fault-count* 0 (memory-order release)) (void))
(def (%platform-catalog-port-record-fault! _e) (atomic-fxbox-fetch-add! *platform-catalog-port-fault-count* 1 (memory-order relaxed)) (void))

(declare (block) (standard-bindings) (extended-bindings))

;; Inline pure-Scheme FNV-1a 64-bit u32 mixer (zero dependency on `std/ops`).
(def +pc-u64-mask+     #xFFFFFFFFFFFFFFFF)
(def +pc-fnv64-offset+ #xCBF29CE484222325)
(def +pc-fnv64-prime+  #x100000001B3)

(def (%pc-fnv64-mix-u8 h b)
  (bitwise-and (* (bitwise-xor h (bitwise-and b #xFF)) +pc-fnv64-prime+) +pc-u64-mask+))

(def (%pc-fnv64-mix-u32 h v)
  (let* ((h0 (%pc-fnv64-mix-u8 h  (bitwise-and v #xFF)))
         (h1 (%pc-fnv64-mix-u8 h0 (bitwise-and (arithmetic-shift v -8) #xFF)))
         (h2 (%pc-fnv64-mix-u8 h1 (bitwise-and (arithmetic-shift v -16) #xFF))))
    (%pc-fnv64-mix-u8 h2 (bitwise-and (arithmetic-shift v -24) #xFF))))

;; Backend IDs
(def +backend-auto+   -1)
(def +backend-cpu+     0)
(def +backend-metal+   1)
(def +backend-cuda+    2)
(def +backend-rocm+    3)
(def +backend-vulkan+  4)
(def +backend-ascend+  5)
(def +backend-count+   6)

;; Device classes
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

;; Dtype constants for KV/MLA slot geometry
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

(def (%check-digest-u32-field name v) => :void
  (unless (and (exact-integer? v) (>= v 0))
    (error "dag-desc-compute-digest-fields: expected non-negative exact integer" name v))
  (void))

(def (dag-desc-compute-digest-fields
       flags cpu-gqa-min-ops cpu-mla-min-ops cpu-ssm-min-ops
       metal-moe-4sg-min-batch metal-moe-4sg-min-dim metal-moe-rms-min-batch
       metal-fused-swiglu-max-b metal-multi-proj-max-b cuda-graph-max-batch)
  (%check-digest-u32-field 'flags flags)
  (%check-digest-u32-field 'cpu-gqa-min-ops cpu-gqa-min-ops)
  (%check-digest-u32-field 'cpu-mla-min-ops cpu-mla-min-ops)
  (%check-digest-u32-field 'cpu-ssm-min-ops cpu-ssm-min-ops)
  (%check-digest-u32-field 'metal-moe-4sg-min-batch metal-moe-4sg-min-batch)
  (%check-digest-u32-field 'metal-moe-4sg-min-dim metal-moe-4sg-min-dim)
  (%check-digest-u32-field 'metal-moe-rms-min-batch metal-moe-rms-min-batch)
  (%check-digest-u32-field 'metal-fused-swiglu-max-b metal-fused-swiglu-max-b)
  (%check-digest-u32-field 'metal-multi-proj-max-b metal-multi-proj-max-b)
  (%check-digest-u32-field 'cuda-graph-max-batch cuda-graph-max-batch)
  (let* ((h +pc-fnv64-offset+)
         (h (%pc-fnv64-mix-u32 h flags))
         (h (%pc-fnv64-mix-u32 h cpu-gqa-min-ops))
         (h (%pc-fnv64-mix-u32 h cpu-mla-min-ops))
         (h (%pc-fnv64-mix-u32 h cpu-ssm-min-ops))
         (h (%pc-fnv64-mix-u32 h (bitwise-and metal-moe-4sg-min-batch #xFFFF)))
         (h (%pc-fnv64-mix-u32 h (bitwise-and metal-moe-4sg-min-dim #xFFFF)))
         (h (%pc-fnv64-mix-u32 h (bitwise-and metal-moe-rms-min-batch #xFFFF)))
         (h (%pc-fnv64-mix-u32 h (bitwise-and metal-fused-swiglu-max-b #xFFFF)))
         (h (%pc-fnv64-mix-u32 h (bitwise-and metal-multi-proj-max-b #xFFFF)))
         (h (%pc-fnv64-mix-u32 h (bitwise-and cuda-graph-max-batch #xFFFF))))
    (if (= h 0) 1 h)))

(def (kv-slot-bytes (kv-dim : :fixnum) (kv-dtype : :fixnum)) => :fixnum
  (cond
   ((or (fx<= kv-dim 0) (fx< kv-dtype 0) (fx> kv-dtype 15)) 0)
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
   ((or (fx<= latent-dim 0) (fx< kv-dtype 0) (fx> kv-dtype 15)) 0)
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

(def (default-probe-model-format-kind (path : :string)) => :fixnum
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
       (lambda (_e) (%platform-catalog-port-record-fault! _e) +fmt-auto+)
       (lambda ()
         (let ((hdr (make-u8vector 4 0)))
           (host-storage-call-with-input-file (list path: path)
             (lambda (ip)
               (let ((n (read-subu8vector hdr 0 4 ip)))
                 (if (and (fx= n 4)
                          (fx= (u8vector-ref hdr 0) 71)
                          (fx= (u8vector-ref hdr 1) 71)
                          (fx= (u8vector-ref hdr 2) 85)
                          (fx= (u8vector-ref hdr 3) 70))
                   +fmt-gguf+
                   (if (let ((plen (string-length path)))
                         (and (fx>= plen 12)
                              (string-suffix? ".safetensors" path)))
                     +fmt-safetensors+
                     +fmt-auto+)))))))) :fixnum))))

(def (default-resolve-linear-det-flag (backend-name : :string) (mode-str : :string) (weight-dtype : :fixnum)) => :fixnum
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

(def +kernel-registry-entries+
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

;; ============================================================================
;; Tier-1 Platform Catalog Capability Port (`substrate.platform-catalog-port`)
;; ============================================================================

(define-type PlatformCatalogPortContract
  (.mix (Record probe-model-format-kind: [ProcedureType]
                resolve-linear-det-flag: [ProcedureType])
        CapabilitySliceContract))

(.def (PlatformCatalogPortCap. self [CapabilitySliceBase.])
  feature-name: 'substrate-platform-catalog-port-capability
  slice-name:   'substrate.platform-catalog-port
  .contract:    PlatformCatalogPortContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype PlatformCatalogPortCap.)))
      (qualifier policy-append)
      '(clos-mop-substrate-platform-catalog-port hermetic-substrate-decoupling))))

(def (make-platform-catalog-port-capability (id : :symbol) %probe-fmt %resolve-det)
  (let ((cap (.mix (.o provider-id:             id
                       registered?:             #t
                       probe-model-format-kind: %probe-fmt
                       resolve-linear-det-flag: %resolve-det)
                   PlatformCatalogPortCap.)))
    (.call cap .validate!)
    cap))

(def (make-hermetic-platform-catalog-port
       (id : :symbol := 'hermetic-platform-catalog-port)
       (format-kind : :fixnum := 0)
       (det-flag : :fixnum := 0))
  (unless (and (fx>= format-kind +fmt-auto+) (fx<= format-kind +fmt-gguf+))
    (error "make-hermetic-platform-catalog-port: format-kind out of range [0..2]" format-kind))
  (unless (and (fx>= det-flag -1) (fx<= det-flag 1))
    (error "make-hermetic-platform-catalog-port: det-flag out of range [-1..1]" det-flag))
  (make-platform-catalog-port-capability
    id
    (lambda (_path) format-kind)
    (lambda (_backend _mode _dtype) det-flag)))

(def %default-hermetic-platform-catalog-port
  (make-platform-catalog-port-capability
    'default-hermetic-platform-catalog-port
    default-probe-model-format-kind
    default-resolve-linear-det-flag))

(def (platform-catalog-port-capability? x) => :boolean
  (capability-slice-instance? x PlatformCatalogPortCap.))

(def (register-platform-catalog-port-capability! cap)
  (unless (platform-catalog-port-capability? cap)
    (error "register-platform-catalog-port-capability!: expected PlatformCatalogPortCap." cap))
  (register-capability-slice! 'substrate.platform-catalog-port cap))

(def (unregister-platform-catalog-port-capability!)
  (unregister-capability-slice! 'substrate.platform-catalog-port))

(def (active-platform-catalog-port-capability)
  (or (active-capability-slice 'substrate.platform-catalog-port)
      %default-hermetic-platform-catalog-port))

(def (with-platform-catalog-port-capability cap thunk)
  (unless (platform-catalog-port-capability? cap)
    (error "with-platform-catalog-port-capability: expected PlatformCatalogPortCap." cap))
  (with-capability-slice 'substrate.platform-catalog-port cap thunk))

(def (substrate-probe-model-format-kind (path : :string)) => :fixnum
  (let ((r ((.@ (active-platform-catalog-port-capability) probe-model-format-kind) path)))
    (if (and (fixnum? r) (fx>= (:- r :fixnum) +fmt-auto+) (fx<= (:- r :fixnum) +fmt-gguf+))
      (:- r :fixnum)
      +fmt-auto+)))

(def (substrate-resolve-linear-det-flag (backend-name : :string) (mode-str : :string) (weight-dtype : :fixnum)) => :fixnum
  (let ((r ((.@ (active-platform-catalog-port-capability) resolve-linear-det-flag) backend-name mode-str weight-dtype)))
    (if (and (fixnum? r) (fx>= (:- r :fixnum) -1) (fx<= (:- r :fixnum) 1))
      (:- r :fixnum)
      -1)))

(def (probe-model-format-kind (path : :string)) => :fixnum
  (substrate-probe-model-format-kind path))

(def (resolve-linear-det-flag (backend-name : :string) (mode-str : :string) (weight-dtype : :fixnum)) => :fixnum
  (substrate-resolve-linear-det-flag backend-name mode-str weight-dtype))

(for-each materialize-capability-slice! (list PlatformCatalogPortCap. %default-hermetic-platform-catalog-port))
