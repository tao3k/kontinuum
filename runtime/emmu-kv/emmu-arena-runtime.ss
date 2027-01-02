;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme Runtime Facade for COW Slab Arena, Tier-2 DRAM Bank, Tier-3 Disk KV,
;;; Vocab Bitset, Byte-DFA & Short-Circuit EMMU
;;; (`runtime/emmu-kv/emmu-arena-runtime.ss`, ADR-0191).
;;;
;;; Replaces `:tao3k/kontinuum/csrc/ffi-arena` completely: wires POSIX `mmap` &
;;; host hardware telemetry (`csrc/ffi-shm`) and stateless Scheme BPE tokenizer
;;; queries (`runtime/inference-engine/bpe-tokenizer`) into `runtime/emmu-kv/`.

(import :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        (rename-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                   (emmu-arena-create %emmu-arena-create-raw))
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/std/algorithms/byte-dfa
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 make-substrate-arena-capability
                 register-substrate-arena-capability!)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 make-compiler-bitset-capability
                 register-compiler-bitset-capability!))

(export (import: :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab)
        (import: :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)
        (import: :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank)
        (import: :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store)
        (import: :tao3k/kontinuum/std/algorithms/vocab-bitset)
        (import: :tao3k/kontinuum/std/algorithms/byte-dfa)
        ;; Arena & Seq re-exports with POSIX mmap default backing for Metal zero-copy
        +emmu-arena-max-block-bytes+
        emmu-arena-dimensions-valid?
        emmu-dfa-query-valid?
        emmu-dfa-step-valid?
        emmu-arena-runtime-ops-sealed?
        (struct-out emmu-slab-arena)
        (struct-out emmu-pt-seg)
        (struct-out emmu-seq)
        emmu-arena-create
        emmu-arena-destroy!
        emmu-arena-live-blocks
        emmu-arena-peak-live-blocks
        emmu-arena-cow-copy-blocks
        emmu-arena-cow-copy-bytes
        emmu-arena-reset-stats!
        emmu-arena-prefix-seg-live
        emmu-arena-high-water-live-index
        emmu-arena-attach-ssm-pool!
        emmu-arena-ssm-live-slots
        emmu-arena-ssm-capacity
        emmu-arena-ssm-inplace-borrows
        emmu-arena-bench-cow-ops
        emmu-slab-alloc!
        emmu-slab-alloc-and-write-batch!
        emmu-slab-alloc-and-fill-batch!
        emmu-arena-direct-fill-capable?
        emmu-arena-direct-read-capable?
        emmu-slab-read-batch!
        emmu-slab-retain!
        emmu-slab-retain-if-live-gen!
        emmu-slab-release!
        emmu-slab-release-batch!
        emmu-slab-refcount
        emmu-slab-gen
        emmu-slab-set-tier!
        emmu-slab-get-tier
        emmu-slab-set-state-kind!
        emmu-slab-get-state-kind
        emmu-slab-read-bytes!
        emmu-slab-write-bytes!
        emmu-slab-copy-block!
        emmu-seq-create
        emmu-seq-fork
        emmu-seq-fork-prefix
        emmu-seq-clone-eager
        emmu-seq-append-new-block!
        emmu-seq-ensure-writable-block!
        emmu-seq-ensure-writable-ssm-slot!
        emmu-seq-detach-prefix!
        emmu-seq-block-count
        emmu-seq-block-at
        emmu-seq-shared-prefix-blocks
        emmu-seq-prefix-seg-refcount
        emmu-seq-release-all!
        emmu-seq-released?
        emmu-seq-adopt!
        emmu-seq-assemble-from-blocks
        emmu-seq-read-blocks-batch!
        emmu-seq-borrow-read-blocks!
        emmu-seq-ssm-is-sole-owner
        emmu-seq-take-sole-ssm-slot!
        emmu-seq-restore-ssm-slot!
        ;; Tokenizer-bound Byte-DFA & Bitset convenience helpers
        emmu-dfa-create
        emmu-dfa-destroy!
        emmu-dfa-get-state-mask
        emmu-dfa-step-token
        emmu-dfa-state-allowed-tokens-s32!
        emmu-dfa-jump-forward-s32!
        emmu-bitset-create
        emmu-bitset-destroy!
        emmu-bitset-clear-all!
        emmu-bitset-set-all!
        emmu-bitset-allow!
        emmu-bitset-ban!
        emmu-bitset-intersect!
        emmu-bitset-intersect-nonempty!
        emmu-bitset-has-any?
        emmu-bitset-popcount
        emmu-bitset-allows?
        emmu-bitset-apply-and-argmax-f32
        ;; Host hardware / process OS telemetry (backed by single c-kont-host-telemetry-u64)
        host-backend-kind
        host-hw-pcore-count
        host-hw-ecore-count
        host-hw-total-cores
        host-hw-ram-mb
        host-hw-available-ram-bytes
        host-hw-vm-pressure-level
        host-hw-cacheline-bytes
        host-hw-l2-cache-kb
        host-process-rss-kb
        host-process-peak-rss-kb
        host-process-majflt)

(declare (block) (standard-bindings) (extended-bindings))

(def +emmu-arena-max-block-bytes+ 67108864)
(def +emmu-arena-runtime-cap-id+ 'runtime-emmu-kv-emmu-arena-runtime)
(def +emmu-bitset-cap-id+ 'runtime-emmu-kv-bitset)

;; Zero-alloc unboxed arena dimension validator (fail-closed against non-positive
;; block counts, zero/negative block sizes, or oversized per-block slab spans).
(def (emmu-arena-dimensions-valid? max-blocks bytes-per-block) => :boolean
  (and (fixnum? max-blocks)
       (fixnum? bytes-per-block)
       (fx> max-blocks 0)
       (fx> bytes-per-block 0)
       (fx<= bytes-per-block +emmu-arena-max-block-bytes+)))

(def (emmu-dfa-query-valid? vocab-size state) => :boolean
  (and (fixnum? vocab-size)
       (fixnum? state)
       (fx> vocab-size 0)
       (fx>= state 0)))

(def (emmu-dfa-step-valid? state token-id) => :boolean
  (and (fixnum? state)
       (fixnum? token-id)
       (fx>= state 0)
       (fx>= token-id 0)))

(def (emmu-arena-create (max-blocks : :fixnum) (bytes-per-block : :fixnum))
  (unless (emmu-arena-dimensions-valid? max-blocks bytes-per-block)
    (error "emmu-arena-create: invalid arena dimensions" max-blocks bytes-per-block))
  (%emmu-arena-create-raw max-blocks bytes-per-block %still-arena-mmap-ops
                          still-arena-scatter-write-u8! still-arena-gather-read-u8!
                          still-arena-borrow-fill-u8! still-arena-borrow-read-u8!))

;; Tokenizer adapter for `byte-dfa.ss` (100% pure Scheme BPE tokenizer, ADR-0204)
(def %dfa-tok-ops
  (make-dfa-tok-ops
   tok-vocab-size
   tok-eos-id
   tok-decode-piece-into-u8!
   tok-special-ids-s32!))

(def (emmu-arena-runtime-ops-sealed?) => :boolean
  (and (if %dfa-tok-ops #t #f)
       (if %still-arena-mmap-ops #t #f)
       (procedure? emmu-arena-create)
       (procedure? emmu-bitset-create)))

(def emmu-dfa-create byte-dfa-create)
(def emmu-dfa-destroy! byte-dfa-destroy!)

(def (emmu-dfa-get-state-mask dfa tok (vocab-size : :fixnum) (state : :fixnum))
  (unless (emmu-dfa-query-valid? vocab-size state)
    (error "emmu-dfa-get-state-mask: invalid vocab-size or state" vocab-size state))
  (byte-dfa-get-state-mask %dfa-tok-ops dfa tok vocab-size state))

(def (emmu-dfa-step-token dfa tok (state : :fixnum) (token-id : :fixnum))
  (unless (emmu-dfa-step-valid? state token-id)
    (error "emmu-dfa-step-token: invalid state or token-id" state token-id))
  (byte-dfa-step-token %dfa-tok-ops dfa tok state token-id))

(def (emmu-dfa-state-allowed-tokens-s32! dfa tok (vocab-size : :fixnum) (state : :fixnum)
                                         (max-k : :fixnum) out-s32)
  (unless (and (emmu-dfa-query-valid? vocab-size state) (fx>= max-k 0))
    (error "emmu-dfa-state-allowed-tokens-s32!: invalid query bounds" vocab-size state max-k))
  (byte-dfa-state-allowed-tokens-s32! %dfa-tok-ops dfa tok vocab-size state max-k out-s32))

(def (emmu-dfa-jump-forward-s32! dfa tok (vocab-size : :fixnum) (state : :fixnum)
                                 (max-len : :fixnum) out-s32 meta-s32)
  (unless (and (emmu-dfa-query-valid? vocab-size state) (fx>= max-len 0))
    (error "emmu-dfa-jump-forward-s32!: invalid jump bounds" vocab-size state max-len))
  (byte-dfa-jump-forward-s32! %dfa-tok-ops dfa tok vocab-size state max-len out-s32 meta-s32))

;; Bitset aliases
(def emmu-bitset-create vocab-bitset-create)
(def emmu-bitset-destroy! vocab-bitset-destroy!)
(def emmu-bitset-clear-all! vocab-bitset-clear-all!)
(def emmu-bitset-set-all! vocab-bitset-set-all!)
(def emmu-bitset-allow! vocab-bitset-allow!)
(def emmu-bitset-ban! vocab-bitset-ban!)
(def emmu-bitset-intersect! vocab-bitset-intersect!)
(def emmu-bitset-intersect-nonempty! vocab-bitset-intersect-nonempty!)
(def emmu-bitset-has-any? vocab-bitset-has-any?)
(def emmu-bitset-popcount vocab-bitset-popcount)
(def emmu-bitset-allows? vocab-bitset-allows?)
(def emmu-bitset-apply-and-argmax-f32 vocab-bitset-apply-and-argmax-f32)

;; Register arena/slab/seq slice into Tier-1 blind substrate registry (Theorem 61).
(register-substrate-arena-capability!
  (make-substrate-arena-capability
    +emmu-arena-runtime-cap-id+
    emmu-slab-arena?
    emmu-seq?
    emmu-arena-create
    emmu-arena-destroy!
    emmu-slab-alloc!
    emmu-slab-retain!
    emmu-slab-release!
    emmu-slab-set-tier!
    emmu-slab-get-tier
    emmu-slab-set-state-kind!
    emmu-slab-get-state-kind
    emmu-arena-live-blocks
    emmu-arena-peak-live-blocks
    emmu-arena-cow-copy-blocks
    emmu-arena-cow-copy-bytes
    emmu-seq-create
    emmu-seq-fork
    emmu-seq-block-count
    emmu-seq-release-all!
    emmu-seq-append-new-block!
    emmu-seq-ensure-writable-block!
    emmu-arena-bench-cow-ops))

;; Register compiler bitset slice into Tier-1 registry (Theorem 63).
(register-compiler-bitset-capability!
  (make-compiler-bitset-capability
    +emmu-bitset-cap-id+
    emmu-bitset-create
    emmu-bitset-allow!
    emmu-bitset-destroy!))


