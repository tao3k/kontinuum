;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-lowered AOT Unified Concurrency & Memory-Envelope Profile Core
;;; (`profiles/inference/concurrency-core.ss`, ADR-0059 Stage X-1):
;;;
;;;   Pure typed Gerbil records, slot schemas, domain/watermark validators,
;;;   hot-swap patch appliers, and canonical FNV-64 digest mixers governing:
;;;     1. `concurrency-profile-desc` — unified Scheme True-SMP pool sizing,
;;;        per-workload parallel fanout cutoffs, HBM<->DRAM slice budget,
;;;        async IO/F_RDADVISE lane count, and Continuation VM wave quanta.
;;;     2. `memory-envelope-desc` — 4G--5G (`4096--5120 MiB`) unified RAM
;;;        budget, monotonic `soft < hard < crit` watermarks, probe cadence,
;;;        SRFI-226 hard-watermark fiber preemption toggle, and rolling cold-
;;;        layer window size.
;;;
;;;   Strictly concrete v0.19 types (ZERO `Any`/`:t`) so this
;;;   module compiles directly into AOT True-SMP `kontinuum-serve` AND is
;;;   wrapped by `ConcurrencyProfileContract` / `MemoryEnvelopeContract` in
;;;   `profiles/inference/{types,configs}.ss`.

(import (only-in :clan/poo/object .call .def .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export (struct-out concurrency-profile-desc)
        (struct-out memory-envelope-desc)
        ConcurrencyPresetContract
        MemoryEnvelopePresetContract
        ConcurrencyDefaultProfile.
        MemoryEnvelopeUnboundedProfile.
        MemoryEnvelopeTightLowProfile.
        MemoryEnvelopeTightHighProfile.
        concurrency-preset-proto->desc
        memory-envelope-preset-proto->desc
        +ref-concurrency-default+
        +ref-mem-envelope-unbounded+
        +ref-mem-envelope-27b-4g+
        +ref-mem-envelope-27b-5g+
        concurrency-slot-schema-specs
        memory-envelope-slot-schema-specs
        validate-concurrency-profile-desc
        validate-memory-envelope-desc
        apply-concurrency-patch-alist
        apply-memory-envelope-patch-alist
        concurrency-policy-cutoff
        concurrency-policy-should-parallelize?
        mix-concurrency-profile-fnv64
        mix-memory-envelope-fnv64
        concurrency-profile-desc->sexpr
        memory-envelope-desc->sexpr)

(def +cc-fnv64-prime+ 1099511628211)
(def +cc-u64-mask+    #xffffffffffffffff)
(def +cc-u32-mask+    #xffffffff)

(def (cc-fnv64-mix-u32 (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v +cc-u32-mask+)) +cc-fnv64-prime+)
               +cc-u64-mask+))

;;; =========================================================================
;;; 1. Typed POO-lowered AOT Concurrency & Memory-Envelope Descriptors
;;; =========================================================================

(defstruct concurrency-profile-desc
  ((id                     : :symbol)
   (pool-workers           : :fixnum)
   (pool-scratch-cap       : :fixnum)
   (min-batch-tokenize     : :fixnum)
   (min-batch-c4-compile   : :fixnum)
   (min-batch-cold-dfa     : :fixnum)
   (min-batch-warm-dfa     : :fixnum)
   (min-batch-sample       : :fixnum)
   (min-batch-spec-verify  : :fixnum)
   (kv-slice-slabs         : :fixnum)
   (io-prefetch-lanes      : :fixnum)
   (cont-vm-quanta-per-tick : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#concurrency-profile-desc)

(defstruct memory-envelope-desc
  ((id                  : :symbol)
   (max-unified-mb      : :fixnum)
   (soft-pct            : :fixnum)
   (hard-pct            : :fixnum)
   (crit-pct            : :fixnum)
   (probe-interval-ms   : :fixnum)
   (preempt-on-hard?    : :boolean)
   (rolling-cold-layers : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#memory-envelope-desc)

;;; L1 `json-proto` contracts (`ADR-0144`, `REQ-JPROTO-24`) backed by unified
;;; `:clan/poo/type` codec — baseline presets lowered after `validate-*` below.
(def ConcurrencyPresetContract
  (ProtoRecord
    (list
      (list 'id                      ProtoSymbol  'default-smp-4)
      (list 'pool-workers            ProtoInteger 4)
      (list 'pool-scratch-cap        ProtoInteger 64)
      (list 'min-batch-tokenize      ProtoInteger 4)
      (list 'min-batch-c4-compile    ProtoInteger 4)
      (list 'min-batch-cold-dfa      ProtoInteger 4)
      (list 'min-batch-warm-dfa      ProtoInteger 64)
      (list 'min-batch-sample        ProtoInteger 2)
      (list 'min-batch-spec-verify   ProtoInteger 2)
      (list 'kv-slice-slabs          ProtoInteger 192)
      (list 'io-prefetch-lanes       ProtoInteger 1)
      (list 'cont-vm-quanta-per-tick ProtoInteger 1))))

(def MemoryEnvelopePresetContract
  (ProtoRecord
    (list
      (list 'id                  ProtoSymbol  'mem-unbounded)
      (list 'max-unified-mb      ProtoInteger 0)
      (list 'soft-pct            ProtoInteger 80)
      (list 'hard-pct            ProtoInteger 92)
      (list 'crit-pct            ProtoInteger 98)
      (list 'probe-interval-ms   ProtoInteger 250)
      (list 'preempt-on-hard?    ProtoBool    #t)
      (list 'rolling-cold-layers ProtoInteger 0))))

;;; =========================================================================
;;; 2. Slot Schema Specs (Consumed by `runtime-core.ss` into `profile-slot-meta`)
;;; =========================================================================

;;; Each tuple: `(name axis value-type domain unit combiner hot-swappable? doc)`.
(def (concurrency-slot-schema-specs) => :list
  '((pool-workers concurrency range (1 32) "threads" exclusive #f
     "Persistent zero-alloc Gambit-SMP worker pool lane count")
    (pool-scratch-cap concurrency range (16 4096) "elems" exclusive #f
     "Pre-allocated per-lane s32vector scratch capacity")
    (min-batch-tokenize concurrency range (1 256) "reqs" exclusive #t
     "Minimum request batch size for parallel BPE tokenization & prefix hashing")
    (min-batch-c4-compile concurrency range (1 256) "reqs" exclusive #t
     "Minimum request batch size for parallel C4 Graph-KV compilation")
    (min-batch-cold-dfa concurrency range (1 256) "reqs" exclusive #t
     "Minimum batch size for parallel cold Byte-DFA mask compilation")
    (min-batch-warm-dfa concurrency range (1 512) "reqs" exclusive #t
     "Minimum batch size for parallel warm cached Byte-DFA intersection")
    (min-batch-sample concurrency range (1 256) "reqs" exclusive #t
     "Minimum host-sampled rows for parallel 152k/248k vocab sampling")
    (min-batch-spec-verify concurrency range (1 256) "reqs" exclusive #t
     "Minimum requests for parallel 3-pass coalesced speculative verification")
    (kv-slice-slabs concurrency range (0 2048) "slabs" exclusive #t
     "Bounded HBM<->DRAM copy slice budget per wave (0 disables slicing)")
    (io-prefetch-lanes concurrency range (0 4) "threads" exclusive #f
     "Unified Lane B async IO & F_RDADVISE cold-layer prefetch worker lanes")
    (cont-vm-quanta-per-tick concurrency range (1 16) "quanta" exclusive #t
     "Continuation VM cooperative wave quantum budget per scheduler tick")))

(def (memory-envelope-slot-schema-specs) => :list
  '((max-unified-mb memory-envelope range (0 1048576) "MiB" exclusive #t
     "Total unified RAM envelope ceiling (0 = unbounded; 4096/5120 for 27B 4G-5G)")
    (soft-pct memory-envelope range (50 95) "pct" exclusive #t
     "Tier-1 soft reclamation watermark percentage")
    (hard-pct memory-envelope range (51 98) "pct" exclusive #t
     "Tier-2 hard reclamation & delimited-continuation preemption watermark")
    (crit-pct memory-envelope range (52 100) "pct" exclusive #t
     "Tier-3 critical fail-closed HTTP 503 backpressure watermark")
    (probe-interval-ms memory-envelope range (10 5000) "ms" exclusive #t
     "Normal-regime unified memory probe throttle interval")
    (preempt-on-hard? memory-envelope boolean (#f #t) "bool" exclusive #t
     "Suspend low-priority SRFI-226 fibers cleanly when pressure reaches hard watermark")
    (rolling-cold-layers memory-envelope range (0 128) "layers" exclusive #t
     "Tail layer count streamed via overlapped F_RDADVISE + MADV_DONTNEED (0 = full hot)")))

;;; =========================================================================
;;; 3. Fail-Closed Validation, Patching, Dispatch Lookup & FNV-64 Mixing
;;; =========================================================================

;; Single-source range lookup derived directly from `*-slot-schema-specs` (`ADR-0146`).
(def (%slot-out-of-range? (specs : :list) (slot : :symbol) (val : :fixnum)) => :boolean
  (let ((sp (assq slot specs)))
    (if (not sp)
      #t
      (let ((dom (cadddr sp)))
        (or (fx< val (:- (car dom) :fixnum))
            (fx> val (:- (cadr dom) :fixnum)))))))

(def (validate-concurrency-profile-desc (c : concurrency-profile-desc))
  (let ((ss (concurrency-slot-schema-specs)))
    (using (p c :- concurrency-profile-desc)
      (cond
        ((%slot-out-of-range? ss 'pool-workers p.pool-workers)
         (list 'invalid 'invalid-pool-workers "pool-workers must be in [1, 32]"))
        ((%slot-out-of-range? ss 'pool-scratch-cap p.pool-scratch-cap)
         (list 'invalid 'invalid-pool-scratch-cap "pool-scratch-cap must be in [16, 4096]"))
        ((or (%slot-out-of-range? ss 'min-batch-tokenize p.min-batch-tokenize)
             (%slot-out-of-range? ss 'min-batch-c4-compile p.min-batch-c4-compile)
             (%slot-out-of-range? ss 'min-batch-cold-dfa p.min-batch-cold-dfa)
             (%slot-out-of-range? ss 'min-batch-warm-dfa p.min-batch-warm-dfa)
             (%slot-out-of-range? ss 'min-batch-sample p.min-batch-sample)
             (%slot-out-of-range? ss 'min-batch-spec-verify p.min-batch-spec-verify))
         (list 'invalid 'invalid-batch-cutoff "min-batch-* cutoffs out of range"))
        ((%slot-out-of-range? ss 'kv-slice-slabs p.kv-slice-slabs)
         (list 'invalid 'invalid-kv-slice-slabs "kv-slice-slabs must be in [0, 2048]"))
        ((%slot-out-of-range? ss 'io-prefetch-lanes p.io-prefetch-lanes)
         (list 'invalid 'invalid-io-prefetch-lanes "io-prefetch-lanes must be in [0, 4]"))
        ((%slot-out-of-range? ss 'cont-vm-quanta-per-tick p.cont-vm-quanta-per-tick)
         (list 'invalid 'invalid-cont-vm-quanta "cont-vm-quanta-per-tick must be in [1, 16]"))
        (else 'ok)))))

(def (validate-memory-envelope-desc (m : memory-envelope-desc))
  (let ((ss (memory-envelope-slot-schema-specs)))
    (using (e m :- memory-envelope-desc)
      (cond
        ((%slot-out-of-range? ss 'max-unified-mb e.max-unified-mb)
         (list 'invalid 'invalid-max-unified-mb "max-unified-mb must be in [0, 1048576]"))
        ((or (%slot-out-of-range? ss 'soft-pct e.soft-pct)
             (%slot-out-of-range? ss 'hard-pct e.hard-pct)
             (%slot-out-of-range? ss 'crit-pct e.crit-pct))
         (list 'invalid 'invalid-watermark-range "memory watermarks out of valid bounds"))
        ((not (and (fx< e.soft-pct e.hard-pct) (fx< e.hard-pct e.crit-pct)))
         (list 'invalid 'non-monotonic-watermarks "watermarks must satisfy soft < hard < crit"))
        ((%slot-out-of-range? ss 'probe-interval-ms e.probe-interval-ms)
         (list 'invalid 'invalid-probe-interval "probe-interval-ms must be in [10, 5000]"))
        ((%slot-out-of-range? ss 'rolling-cold-layers e.rolling-cold-layers)
         (list 'invalid 'invalid-rolling-cold-layers "rolling-cold-layers must be in [0, 128]"))
        (else 'ok)))))

;;; Fail-closed lowering from L1 `json-proto` POO prototypes (`ADR-0144`).
(def (concurrency-preset-proto->desc p) => concurrency-profile-desc
  (let* ((d (make-concurrency-profile-desc
              (:- (.ref p 'id)                      :symbol)
              (:- (.ref p 'pool-workers)            :fixnum)
              (:- (.ref p 'pool-scratch-cap)        :fixnum)
              (:- (.ref p 'min-batch-tokenize)      :fixnum)
              (:- (.ref p 'min-batch-c4-compile)    :fixnum)
              (:- (.ref p 'min-batch-cold-dfa)      :fixnum)
              (:- (.ref p 'min-batch-warm-dfa)      :fixnum)
              (:- (.ref p 'min-batch-sample)        :fixnum)
              (:- (.ref p 'min-batch-spec-verify)   :fixnum)
              (:- (.ref p 'kv-slice-slabs)          :fixnum)
              (:- (.ref p 'io-prefetch-lanes)       :fixnum)
              (:- (.ref p 'cont-vm-quanta-per-tick) :fixnum)))
         (v (validate-concurrency-profile-desc d)))
    (unless (eq? v 'ok)
      (error "ConcurrencyPreset json-proto contract violation" v))
    d))

(def (memory-envelope-preset-proto->desc p) => memory-envelope-desc
  (let* ((d (make-memory-envelope-desc
              (:- (.ref p 'id)                  :symbol)
              (:- (.ref p 'max-unified-mb)      :fixnum)
              (:- (.ref p 'soft-pct)            :fixnum)
              (:- (.ref p 'hard-pct)            :fixnum)
              (:- (.ref p 'crit-pct)            :fixnum)
              (:- (.ref p 'probe-interval-ms)   :fixnum)
              (:- (.ref p 'preempt-on-hard?)    :boolean)
              (:- (.ref p 'rolling-cold-layers) :fixnum)))
         (v (validate-memory-envelope-desc d)))
    (unless (eq? v 'ok)
      (error "MemoryEnvelopePreset json-proto contract violation" v))
    d))

;;; Canonical hardware-agnostic baseline concurrency & memory-envelope defaults
;;; embedded at compile time from zero-digit L1 JSON prototypes (`ADR-0144`).
;;; Tight envelopes are pure 4-field POO delta overlays inheriting shared
;;; watermarks (`soft-pct`/`hard-pct`/`crit-pct`, `preempt-on-hard?`,
;;; `rolling-cold-layers`) AND behavior methods (`.to-desc`, `.to-json`,
;;; `.extend`) from `MemoryEnvelopeUnboundedProfile.`.
(def ConcurrencyDefaultJson
  (json-proto ConcurrencyPresetContract "./specs/concurrency-default.json"))

(.def (ConcurrencyDefaultProfile. self [ConcurrencyDefaultJson])
  .to-desc: (lambda () (concurrency-preset-proto->desc self))
  .to-json: (lambda () (proto->json-hash ConcurrencyPresetContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(def MemoryEnvelopeUnboundedJson
  (json-proto MemoryEnvelopePresetContract "./specs/memory-envelope-unbounded.json"))

(def MemoryEnvelopeTightLowJson
  (json-proto MemoryEnvelopePresetContract "./specs/memory-envelope-tight-low.json"))

(def MemoryEnvelopeTightHighJson
  (json-proto MemoryEnvelopePresetContract "./specs/memory-envelope-tight-high.json"))

(.def (MemoryEnvelopeUnboundedProfile. self [MemoryEnvelopeUnboundedJson])
  .to-desc: (lambda () (memory-envelope-preset-proto->desc self))
  .to-json: (lambda () (proto->json-hash MemoryEnvelopePresetContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(.def (MemoryEnvelopeTightLowProfile.  @ [MemoryEnvelopeTightLowJson  MemoryEnvelopeUnboundedProfile.]))
(.def (MemoryEnvelopeTightHighProfile. @ [MemoryEnvelopeTightHighJson MemoryEnvelopeUnboundedProfile.]))

(def +ref-concurrency-default+
  (:- (.call ConcurrencyDefaultProfile. .to-desc) concurrency-profile-desc))

(def +ref-mem-envelope-unbounded+
  (:- (.call MemoryEnvelopeUnboundedProfile. .to-desc) memory-envelope-desc))

(def +ref-mem-envelope-27b-4g+
  (:- (.call MemoryEnvelopeTightLowProfile. .to-desc) memory-envelope-desc))

(def +ref-mem-envelope-27b-5g+
  (:- (.call MemoryEnvelopeTightHighProfile. .to-desc) memory-envelope-desc))

(def (apply-concurrency-patch-alist (base : concurrency-profile-desc) (patch : :list))
  => concurrency-profile-desc
  (using (p base :- concurrency-profile-desc)
    (let ((get (lambda (k defv)
                 (let ((c (assq k patch)))
                   (if c (cdr c) defv)))))
      (make-concurrency-profile-desc
        p.id
        (get 'pool-workers p.pool-workers)
        (get 'pool-scratch-cap p.pool-scratch-cap)
        (get 'min-batch-tokenize p.min-batch-tokenize)
        (get 'min-batch-c4-compile p.min-batch-c4-compile)
        (get 'min-batch-cold-dfa p.min-batch-cold-dfa)
        (get 'min-batch-warm-dfa p.min-batch-warm-dfa)
        (get 'min-batch-sample p.min-batch-sample)
        (get 'min-batch-spec-verify p.min-batch-spec-verify)
        (get 'kv-slice-slabs p.kv-slice-slabs)
        (get 'io-prefetch-lanes p.io-prefetch-lanes)
        (get 'cont-vm-quanta-per-tick p.cont-vm-quanta-per-tick)))))

(def (apply-memory-envelope-patch-alist (base : memory-envelope-desc) (patch : :list))
  => memory-envelope-desc
  (using (e base :- memory-envelope-desc)
    (let ((get (lambda (k defv)
                 (let ((c (assq k patch)))
                   (if c (cdr c) defv)))))
      (make-memory-envelope-desc
        e.id
        (get 'max-unified-mb e.max-unified-mb)
        (get 'soft-pct e.soft-pct)
        (get 'hard-pct e.hard-pct)
        (get 'crit-pct e.crit-pct)
        (get 'probe-interval-ms e.probe-interval-ms)
        (get 'preempt-on-hard? e.preempt-on-hard?)
        (get 'rolling-cold-layers e.rolling-cold-layers)))))

(def (concurrency-policy-cutoff (pol : concurrency-profile-desc) (kind : :symbol)) => :fixnum
  (using (p pol :- concurrency-profile-desc)
    (case kind
      ((tokenize)    p.min-batch-tokenize)
      ((c4-compile)  p.min-batch-c4-compile)
      ((cold-dfa)    p.min-batch-cold-dfa)
      ((warm-dfa)    p.min-batch-warm-dfa)
      ((sample)      p.min-batch-sample)
      ((spec-verify) p.min-batch-spec-verify)
      ((disk-io quant verifier) 2)
      (else          p.min-batch-sample))))

(def (concurrency-policy-should-parallelize? (pol : concurrency-profile-desc)
                                             (kind : :symbol)
                                             (count : :fixnum))
  => :boolean
  (using (p pol :- concurrency-profile-desc)
    (and (fx> p.pool-workers 1)
         (fx>= count (concurrency-policy-cutoff p kind)))))

(def (mix-concurrency-profile-fnv64 (h : :integer) (c : concurrency-profile-desc)) => :integer
  (using (p c :- concurrency-profile-desc)
    (let* ((h1 (cc-fnv64-mix-u32 h  p.pool-workers))
           (h2 (cc-fnv64-mix-u32 h1 p.pool-scratch-cap))
           (h3 (cc-fnv64-mix-u32 h2 p.min-batch-tokenize))
           (h4 (cc-fnv64-mix-u32 h3 p.min-batch-c4-compile))
           (h5 (cc-fnv64-mix-u32 h4 p.min-batch-cold-dfa))
           (h6 (cc-fnv64-mix-u32 h5 p.min-batch-warm-dfa))
           (h7 (cc-fnv64-mix-u32 h6 p.min-batch-sample))
           (h8 (cc-fnv64-mix-u32 h7 p.min-batch-spec-verify))
           (h9 (cc-fnv64-mix-u32 h8 p.kv-slice-slabs))
           (h10 (cc-fnv64-mix-u32 h9 p.io-prefetch-lanes)))
      (cc-fnv64-mix-u32 h10 p.cont-vm-quanta-per-tick))))

(def (mix-memory-envelope-fnv64 (h : :integer) (m : memory-envelope-desc)) => :integer
  (using (e m :- memory-envelope-desc)
    (let* ((h1 (cc-fnv64-mix-u32 h  e.max-unified-mb))
           (h2 (cc-fnv64-mix-u32 h1 e.soft-pct))
           (h3 (cc-fnv64-mix-u32 h2 e.hard-pct))
           (h4 (cc-fnv64-mix-u32 h3 e.crit-pct))
           (h5 (cc-fnv64-mix-u32 h4 e.probe-interval-ms))
           (h6 (cc-fnv64-mix-u32 h5 (if e.preempt-on-hard? 1 0))))
      (cc-fnv64-mix-u32 h6 e.rolling-cold-layers))))

(def (concurrency-profile-desc->sexpr (c : concurrency-profile-desc)) => :list
  (using (p c :- concurrency-profile-desc)
    `(concurrency-profile
       (id ,p.id)
       (pool-workers ,p.pool-workers)
       (pool-scratch-cap ,p.pool-scratch-cap)
       (min-batch-tokenize ,p.min-batch-tokenize)
       (min-batch-c4-compile ,p.min-batch-c4-compile)
       (min-batch-cold-dfa ,p.min-batch-cold-dfa)
       (min-batch-warm-dfa ,p.min-batch-warm-dfa)
       (min-batch-sample ,p.min-batch-sample)
       (min-batch-spec-verify ,p.min-batch-spec-verify)
       (kv-slice-slabs ,p.kv-slice-slabs)
       (io-prefetch-lanes ,p.io-prefetch-lanes)
       (cont-vm-quanta-per-tick ,p.cont-vm-quanta-per-tick))))

(def (memory-envelope-desc->sexpr (m : memory-envelope-desc)) => :list
  (using (e m :- memory-envelope-desc)
    `(memory-envelope
       (id ,e.id)
       (max-unified-mb ,e.max-unified-mb)
       (soft-pct ,e.soft-pct)
       (hard-pct ,e.hard-pct)
       (crit-pct ,e.crit-pct)
       (probe-interval-ms ,e.probe-interval-ms)
       (preempt-on-hard? ,e.preempt-on-hard?)
       (rolling-cold-layers ,e.rolling-cold-layers))))
