;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme Runtime Facade for COW Slab Arena, Tier-2 DRAM Bank, Tier-3 Disk KV,
;;; Vocab Bitset, Byte-DFA & Short-Circuit EMMU
;;; (`runtime/substrate-bridge/emmu-arena-runtime.ss`, ADR-0191).
;;;
;;; Replaces `:tao3k/kontinuum/csrc/ffi-arena` completely: wires POSIX `mmap` &
;;; host hardware telemetry (`csrc/ffi-shm`) and stateless tokenizer queries
;;; (`csrc/ffi-engine`) into zero-FFI `runtime/emmu-kv/` modules.

(import :tao3k/kontinuum/csrc/ffi-shm
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/runtime/emmu-kv/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        (rename-in :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena
                   (emmu-arena-create %emmu-arena-create-raw))
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store
        :tao3k/kontinuum/runtime/emmu-kv/vocab-bitset
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa)

(export (import: :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab)
        (import: :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)
        (import: :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank)
        (import: :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store)
        (import: :tao3k/kontinuum/runtime/emmu-kv/vocab-bitset)
        (import: :tao3k/kontinuum/runtime/emmu-kv/byte-dfa)
        ;; Arena & Seq re-exports with POSIX mmap default backing for Metal zero-copy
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
        emmu-slab-retain!
        emmu-slab-retain-if-live-gen!
        emmu-slab-release!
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
        emmu-seq-adopt!
        emmu-seq-assemble-from-blocks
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
        host-process-peak-rss-kb)

(def %posix-arena-mmap-ops
  (make-shm-mmap-ops
   (lambda (path sz mode out-u64)
     (let ((rc (c-kont-mmap-open path sz mode out-u64)))
       (if (fx= rc 1) 0 -1)))
   (lambda (addr sz)
     (c-kont-mmap-close addr sz "" 0))
   (lambda (addr off op exp des)
     (c-kont-mmap-atomic-u64 addr off op exp des))
   (lambda (addr u8v u8off len dir)
     (let ((rc (c-kont-mmap-copy-u8 addr 0 u8v u8off len dir)))
       (if (fx= rc 1) 0 -1)))
   (lambda (dst src len)
     (c-kont-mmap-memcpy-addr dst src len)
     0)))

(def (emmu-arena-create (max-blocks : :fixnum) (bytes-per-block : :fixnum))
  (%emmu-arena-create-raw max-blocks bytes-per-block %posix-arena-mmap-ops))

;; Tokenizer adapter for `byte-dfa.ss`
(def %dfa-tok-ops
  (make-dfa-tok-ops
   c-kont-tok-vocab-size
   c-kont-tok-eos-id
   c-kont-tok-decode-piece-into-u8
   c-kont-tok-special-ids-s32))

(def emmu-dfa-create byte-dfa-create)
(def emmu-dfa-destroy! byte-dfa-destroy!)

(def (emmu-dfa-get-state-mask dfa tok (vocab-size : :fixnum) (state : :fixnum))
  (byte-dfa-get-state-mask %dfa-tok-ops dfa tok vocab-size state))

(def (emmu-dfa-step-token dfa tok (state : :fixnum) (token-id : :fixnum))
  (byte-dfa-step-token %dfa-tok-ops dfa tok state token-id))

(def (emmu-dfa-state-allowed-tokens-s32! dfa tok (vocab-size : :fixnum) (state : :fixnum)
                                         (max-k : :fixnum) out-s32)
  (byte-dfa-state-allowed-tokens-s32! %dfa-tok-ops dfa tok vocab-size state max-k out-s32))

(def (emmu-dfa-jump-forward-s32! dfa tok (vocab-size : :fixnum) (state : :fixnum)
                                 (max-len : :fixnum) out-s32 meta-s32)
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

;; Host OS telemetry accessors
(def (%host-tel idx)
  (let ((buf (make-u64vector 12 0)))
    (c-kont-host-telemetry-u64 buf)
    (u64vector-ref buf idx)))

(def (host-backend-kind)            (%host-tel 0))
(def (host-hw-pcore-count)          (%host-tel 1))
(def (host-hw-ecore-count)          (%host-tel 2))
(def (host-hw-total-cores)          (%host-tel 3))
(def (host-hw-ram-mb)               (%host-tel 4))
(def (host-hw-available-ram-bytes)  (%host-tel 5))
(def (host-hw-vm-pressure-level)    (%host-tel 6))
(def (host-hw-cacheline-bytes)      (%host-tel 7))
(def (host-hw-l2-cache-kb)          (%host-tel 8))
(def (host-process-rss-kb)          (%host-tel 9))
(def (host-process-peak-rss-kb)     (%host-tel 10))

;; Register Scheme <-> Hardware POD View Synchronization Hooks on Load
(def (%sync-arena->pod! arena)
  (if (not (emmu-slab-arena? arena))
    arena
    (let* ((sp (emmu-slab-arena-ssm-pool arena))
           (sp-pod (and (emmu-slab-arena? sp) (%sync-arena->pod! sp)))
           (hw (emmu-arena-high-water-live-index arena))
           (cur (emmu-slab-arena-c-view arena)))
      (if cur
        (begin
          (%pod-arena-update cur (emmu-slab-arena-slab-addr arena)
                             (emmu-slab-arena-slab-alloc-bytes arena) hw sp-pod)
          cur)
        (let ((pod (%pod-arena-new (emmu-slab-arena-slab-addr arena)
                                   (emmu-slab-arena-slab-alloc-bytes arena)
                                   (emmu-slab-arena-max-blocks arena)
                                   (emmu-slab-arena-bytes-per-block arena)
                                   hw sp-pod)))
          (set! (emmu-slab-arena-c-view arena) pod)
          (set! (emmu-slab-arena-c-view-free-fn arena) %pod-arena-free)
          pod)))))

(def (%sync-seq->pod! seq pos tpb)
  (if (not (emmu-seq? seq))
    seq
    (begin
      (emmu-seq-ensure-writable-block! seq (fxquotient pos (fxmax 1 tpb)))
      (when (emmu-slab-arena? (emmu-slab-arena-ssm-pool (emmu-seq-arena seq)))
        (emmu-seq-ensure-writable-ssm-slot! seq))
      (emmu-seq-detach-prefix! seq)
      (let* ((a (emmu-seq-arena seq))
             (apod (%sync-arena->pod! a))
             (cur (emmu-seq-c-handle seq))
             (pod (if cur cur
                      (let ((p (%pod-seq-new apod (emmu-seq-max-blocks seq))))
                        (set! (emmu-seq-c-handle seq) p)
                        (set! (emmu-seq-c-free-fn seq) %pod-seq-free)
                        p))))
        (%pod-seq-sync pod apod (emmu-seq-num-blocks seq)
                       (emmu-seq-block-ids seq) (emmu-seq-ssm-slot-id seq))
        pod))))

(def (%bitset->words mask)
  (if (vocab-bitset? mask)
    (values (vocab-bitset-words mask) (vocab-bitset-vocab-size mask))
    (values #f 0)))

(register-emmu-pod-hooks! %sync-arena->pod! %sync-seq->pod! %bitset->words)
