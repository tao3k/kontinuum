;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Neutral POO-lowered AOT Profile Record Definitions, Genesis Portable Rules & KDT Digest
;;; (`profiles/inference/profile-records.ss`):
;;;   Contains ZERO platform-specific rules (macOS Apple Silicon & NVIDIA CUDA rules
;;;   live exclusively under `profiles/platforms/`). Re-exported transparently by
;;;   `profiles/inference/runtime-core.ss`.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ +fnv64-prime+ +u64-mask+ +u32-mask+)
        "concurrency-core.ss")

(export (import: "concurrency-core.ss")
        (struct-out profile-slot-meta)
        (struct-out model-profile-desc)
        (struct-out hardware-profile-desc)
        (struct-out kernel-dispatch-rule)
        (struct-out serving-profile-desc)
        (struct-out compiled-runtime-profile)
        +prof-fnv64-offset+
        +prof-fnv64-prime+
        +prof-u64-mask+
        +prof-u32-mask+
        +kdt-magic+
        +kdt-version+
        +genesis-0ulp-kernel-rule+
        +portable-cpu-rules+
        +ref-hw-portable-cpu-32gb+
        prof-fnv64-mix-u32
        prof-fnv64-mix-sym
        prof-fnv64-mix-u64
        kernel-op->code
        kernel-dtype->code
        kernel-regime->code
        kernel-dispatch-rule-valid?
        pack-kernel-dispatch-rules-u32
        kernel-dispatch-table-digest-fnv64)

(def +prof-fnv64-offset+ +fnv64-offset+)
(def +prof-fnv64-prime+  +fnv64-prime+)
(def +prof-u64-mask+     +u64-mask+)
(def +prof-u32-mask+     +u32-mask+)
(def +kdt-magic+         #x4B4B4454) ;; "KKDT" matching `csrc/include/kont_profile_dispatch.h`
(def +kdt-version+       1)

(defstruct profile-slot-meta
  ((name           : :symbol)
   (axis           : :symbol)
   (value-type     : :symbol)
   (domain         : :list)
   (unit           : :string)
   (combiner       : :symbol)
   (hot-swappable? : :boolean)
   (doc            : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#profile-slot-meta)

(defstruct model-profile-desc
  ((id                    : :symbol)
   (family                : :symbol)
   (state-kind            : :fixnum)
   (decoupled-ssm?        : :boolean)
   (ssm-slot-bytes        : :fixnum)
   (kv-block-bytes        : :fixnum)
   (n-layers              : :fixnum)
   (weight-dtype          : :symbol)
   (prefix-publish-policy : :symbol)
   (tier3-cartridge-mode  : :symbol)
   (default-spec-window   : :fixnum)
   (default-prefill-chunk : :fixnum)
   (weight-roles          : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#model-profile-desc)

(defstruct hardware-profile-desc
  ((id               : :symbol)
   (backend          : :symbol)
   (silicon-target   : :symbol)
   (max-sram-bytes   : :fixnum)
   (ram-mib          : :fixnum)
   (ssm-pool-mib     : :fixnum)
   (ssm-ring-max-mib : :fixnum)
   (tier3-disk-mib   : :fixnum)
   (host-workers      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#hardware-profile-desc)

(defstruct kernel-dispatch-rule
  ((op             : :symbol)
   (dtype          : :symbol)
   (regime         : :symbol)
   (min-b          : :fixnum)
   (max-b          : :fixnum)
   (min-n          : :fixnum)
   (max-n          : :fixnum)
   (sram-bytes     : :fixnum)
   (audit-0ulp-ok? : :boolean)
   (kernel-slot-id : :fixnum)
   (kernel-name    : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#kernel-dispatch-rule)

(defstruct serving-profile-desc
  ((id                        : :symbol)
   (weight-mem-mode           : :symbol)
   (kv-dtype                  : :symbol)
   (ssm-state-dtype           : :symbol)
   (spec-window               : :fixnum)
   (prefill-chunk-tokens      : :fixnum)
   (tier3-enabled?            : :boolean)
   (ssm-ring-max-mib          : :fixnum)
   (reserved-active-ssm-slots : :fixnum)
   (require-poo-contract?     : :boolean)
   (require-audit-0ulp?       : :boolean)
   (require-formal-proof?     : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#serving-profile-desc)

(defstruct compiled-runtime-profile
  ((model-id                  : :symbol)
   (hardware-id               : :symbol)
   (serving-id                : :symbol)
   (backend                   : :symbol)
   (silicon-target            : :symbol)
   (max-sram-bytes            : :fixnum)
   (state-kind                : :fixnum)
   (decoupled-ssm?            : :boolean)
   (ssm-slot-bytes            : :fixnum)
   (kv-block-bytes            : :fixnum)
   (n-layers                  : :fixnum)
   (weight-dtype              : :symbol)
   (weight-mem-mode           : :symbol)
   (kv-dtype                  : :symbol)
   (ssm-state-dtype           : :symbol)
   (prefix-publish-policy     : :symbol)
   (tier3-cartridge-mode      : :symbol)
   (tier3-enabled?            : :boolean)
   (tier3-disk-mib            : :fixnum)
   (spec-window               : :fixnum)
   (prefill-chunk-tokens      : :fixnum)
   (host-workers               : :fixnum)
   (ssm-pool-slots            : :fixnum)
   (ssm-ring-max-mib          : :fixnum)
   (ssm-ring-max-rows         : :fixnum)
   (reserved-active-ssm-slots : :fixnum)
   (spine-ssm-slot-cap        : :fixnum)
   (require-poo-contract?     : :boolean)
   (require-audit-0ulp?       : :boolean)
   (require-formal-proof?     : :boolean)
   (dispatch-rules            : :list)
   (weight-roles              : :list)
   (provenance                : :list)
   (bundle-digest             : :integer)
   (generation                : :fixnum)
   (concurrency-policy        : concurrency-profile-desc)
   (memory-envelope           : memory-envelope-desc))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#compiled-runtime-profile)

(def (prof-fnv64-mix-u32 (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v +prof-u32-mask+)) +prof-fnv64-prime+)
               +prof-u64-mask+))

(def (prof-fnv64-mix-sym (h : :integer) (s : :symbol)) => :integer
  (let* ((str (symbol->string s))
         (n   (string-length str)))
    (let lp ((i 0) (acc (prof-fnv64-mix-u32 h n)))
      (if (fx>= i n)
        acc
        (lp (fx+ i 1) (prof-fnv64-mix-u32 acc (char->integer (string-ref str i))))))))

(def (prof-fnv64-mix-u64 (h : :integer) (v : :integer)) => :integer
  (let* ((lo (bitwise-and v +prof-u32-mask+))
         (hi (bitwise-and (arithmetic-shift v -32) +prof-u32-mask+)))
    (prof-fnv64-mix-u32 (prof-fnv64-mix-u32 h lo) hi)))

(def +genesis-0ulp-kernel-rule+
  (make-kernel-dispatch-rule
    'any 'any 'any 1 65536 1 1048576 2048 #t 0 "genesis_certified_0ulp"))

(def +portable-cpu-rules+
  (list
    (make-kernel-dispatch-rule 'linear 'any 'any 1 65536 1 1048576 1024 #t 301 "cpu_simd_4bx4n_0ulp")
    +genesis-0ulp-kernel-rule+))

(def +ref-hw-portable-cpu-32gb+
  (make-hardware-profile-desc 'portable-cpu-32gb 'portable-cpu 'cpu-simd 32768 32768 4096 512 8192 8))

(def (kernel-op->code (op : :symbol)) => :fixnum
  (case op
    ((linear)       1)
    ((fused-swiglu) 2)
    ((deltanet-ssm) 3)
    ((conv1d-ssm)   4)
    ((ssm-ab-proj)  5)
    ((flash-gqa)    6)
    ((lineage-gqa)  7)
    ((fused-multi)  8)
    (else           0)))

(def (kernel-dtype->code (dt : :symbol)) => :fixnum
  (case dt
    ((q2t)      1)
    ((ptq1_0)   2)
    ((q4_0)     3)
    ((fp8_e4m3) 4)
    ((mxfp4)    5)
    (else       0)))

(def (kernel-regime->code (reg : :symbol)) => :fixnum
  (case reg
    ((fast)  1)
    ((audit) 2)
    (else    0)))

(def (%u32-fixnum? v) => :boolean
  (if (and (fixnum? v) (fx>= v 0) (<= v +prof-u32-mask+)) #t #f))

(def (kernel-dispatch-rule-valid? kr) => :boolean
  (if (not (kernel-dispatch-rule? kr))
    #f
    (using (r kr :- kernel-dispatch-rule)
      (if (and (symbol? r.op) (symbol? r.dtype) (symbol? r.regime)
               (%u32-fixnum? r.min-b) (%u32-fixnum? r.max-b)
               (%u32-fixnum? r.min-n) (%u32-fixnum? r.max-n)
               (%u32-fixnum? r.sram-bytes) (%u32-fixnum? r.kernel-slot-id)
               (fx>= r.min-b 1) (fx<= r.min-b r.max-b)
               (fx>= r.min-n 1) (fx<= r.min-n r.max-n)
               (boolean? r.audit-0ulp-ok?)
               (string? r.kernel-name) (fx> (string-length r.kernel-name) 0))
        #t #f))))

;;; Pack a list of `kernel-dispatch-rule` into a flat `u32vector` (8 words/rule)
;;; matching `kont_kernel_dispatch_install_u32` in `csrc/core/profile_dispatch.c`.
(def (pack-kernel-dispatch-rules-u32 (rules : :list))
  (let* ((n   (length rules))
         (vec (make-u32vector (fx* n 8) 0)))
    (let lp ((rs rules) (i 0))
      (unless (null? rs)
        (unless (kernel-dispatch-rule-valid? (car rs))
          (error "pack-kernel-dispatch-rules-u32: invalid kernel-dispatch-rule" (car rs)))
        (using (kr (car rs) :- kernel-dispatch-rule)
          (let* ((off (fx* i 8))
                 (w0  (bitwise-ior (bitwise-and (kernel-op->code kr.op) #xFFFF)
                                   (arithmetic-shift (bitwise-and (kernel-dtype->code kr.dtype) #xFFFF) 16)))
                 (w1  (bitwise-ior (bitwise-and (kernel-regime->code kr.regime) #xFF)
                                   (arithmetic-shift (if kr.audit-0ulp-ok? 1 0) 8))))
            (u32vector-set! vec (fx+ off 0) w0)
            (u32vector-set! vec (fx+ off 1) w1)
            (u32vector-set! vec (fx+ off 2) kr.min-b)
            (u32vector-set! vec (fx+ off 3) kr.max-b)
            (u32vector-set! vec (fx+ off 4) kr.min-n)
            (u32vector-set! vec (fx+ off 5) kr.max-n)
            (u32vector-set! vec (fx+ off 6) kr.sram-bytes)
            (u32vector-set! vec (fx+ off 7) kr.kernel-slot-id)
            (lp (cdr rs) (fx+ i 1))))))
    vec))

;;; Exact FNV-64 digest matching `kont_kernel_dispatch_digest_fnv64` in C11 bit-for-bit.
(def (kernel-dispatch-table-digest-fnv64 (rules : :list)
                                         (max-sram-bytes : :fixnum)
                                         (require-0ulp? : :boolean))
  => :integer
  (unless (%u32-fixnum? max-sram-bytes)
    (error "kernel-dispatch-table-digest-fnv64: max-sram-bytes must be a uint32 fixnum" max-sram-bytes))
  (let* ((n  (length rules))
         (h0 +prof-fnv64-offset+)
         (h1 (prof-fnv64-mix-u32 h0 +kdt-magic+))
         (h2 (prof-fnv64-mix-u32 h1 +kdt-version+))
         (h3 (prof-fnv64-mix-u32 h2 n))
         (h4 (prof-fnv64-mix-u32 h3 max-sram-bytes))
         (h5 (prof-fnv64-mix-u32 h4 (if require-0ulp? 1 0))))
    (let lp ((rs rules) (h h5))
      (if (null? rs)
        (if (= h 0) 1 h)
        (begin
          (unless (kernel-dispatch-rule-valid? (car rs))
            (error "kernel-dispatch-table-digest-fnv64: invalid kernel-dispatch-rule" (car rs)))
          (using (kr (car rs) :- kernel-dispatch-rule)
            (let* ((w0 (bitwise-ior (bitwise-and (kernel-op->code kr.op) #xFFFF)
                                    (arithmetic-shift (bitwise-and (kernel-dtype->code kr.dtype) #xFFFF) 16)))
                   (w1 (bitwise-ior (bitwise-and (kernel-regime->code kr.regime) #xFF)
                                    (arithmetic-shift (if kr.audit-0ulp-ok? 1 0) 8)))
                   (a0 (prof-fnv64-mix-u32 h  w0))
                   (a1 (prof-fnv64-mix-u32 a0 w1))
                   (a2 (prof-fnv64-mix-u32 a1 kr.min-b))
                   (a3 (prof-fnv64-mix-u32 a2 kr.max-b))
                   (a4 (prof-fnv64-mix-u32 a3 kr.min-n))
                   (a5 (prof-fnv64-mix-u32 a4 kr.max-n))
                   (a6 (prof-fnv64-mix-u32 a5 kr.sram-bytes))
                   (a7 (prof-fnv64-mix-u32 a6 kr.kernel-slot-id)))
              (lp (cdr rs) a7))))))))
