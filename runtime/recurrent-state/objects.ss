;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Gerbil-POO RecurrentState prototype protocol and COW KV Block Pool
;;; (Dual-Layer ADR-0005: Gerbil v0.19 typed final structs for kv-block/kv-pool
;;; hot paths + POO prototype inheritance for PagedKV / MLA / HybridSSM states).

(import (only-in :std/sync/atomic make-atomic-fxbox atomic-fxbox? atomic-fxbox-ref atomic-fxbox-compare-and-swap! memory-order)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (except-in :tao3k/kontinuum/runtime/recurrent-state/features/tier-block-pool/interface Feature)
        :clan/poo/object
        (only-in :clan/poo/type Type. Record define-type String Bool List Or Exactly element? validate)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 make-compiler-recurrent-kv-capability
                 register-compiler-recurrent-kv-capability!)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export (struct-out kv-pool)
        create-kv-pool
        KVPoolType
        StateKind
        kv-pool-stats
        kv-pool-block-tier
        kv-pool-set-tier!
        kv-pool-hbm-used
        RecurrentStateContract
        RecurrentState.
        PagedKVState.
        MLAState.
        HybridSSMState.
        make-initial-state
        state-fork
        state-append-token
        state-reclaim!
        state-offload-hbm!
        state-prefetch-hbm!
        state-block-ids
        state-tokens
        state-prefix-hash
        state-kind)

;;; Lock-free CAS COW KV Block Pool wrapper (`REQ-DELC-69`, ZERO mutexes, O(1) stats).
(defstruct kv-pool
  ((state-box    : :t)
   (hbm-capacity : :fixnum))
  id: tao3k/kontinuum#kv-pool
  transparent: #t
  final: #t)

(def (create-kv-pool (hbm-capacity : :fixnum := 64))
  => kv-pool
  (let ((cap (fxmax 0 hbm-capacity)))
    (make-kv-pool (create-tier-pool-box cap) cap)))

(def (kv-pool-hbm-used (pool : kv-pool))
  => :fixnum
  (using (p pool :- kv-pool)
    (tier-pool-hbm-used p.state-box)))

(def (kv-pool-block-tier (pool : kv-pool) (block-id : :fixnum))
  => (Maybe :symbol)
  (using (p pool :- kv-pool)
    (tier-pool-block-tier p.state-box block-id)))

(def (kv-pool-set-tier! (pool : kv-pool) (block-id : :fixnum) (new-tier : :symbol))
  => :void
  (using (p pool :- kv-pool)
    (tier-pool-set-tier! p.state-box block-id new-tier)))

(def (kv-pool-alloc-or-reuse! (pool : kv-pool)
                              (content-hash : :string)
                              (bytes : :fixnum := 4096))
  => :fixnum
  (using (p pool :- kv-pool)
    (tier-pool-alloc-or-reuse! p.state-box content-hash bytes)))

(def (kv-pool-retain-blocks! (pool : kv-pool) (block-ids :~ (list-of? fixnum?) :- :list))
  => :void
  (using (p pool :- kv-pool)
    (tier-pool-retain-blocks! p.state-box block-ids)))

(def (kv-pool-release-blocks! (pool : kv-pool) (block-ids :~ (list-of? fixnum?) :- :list))
  => :fixnum
  (using (p pool :- kv-pool)
    (tier-pool-release-blocks! p.state-box block-ids)))

(def (kv-pool-stats (pool : kv-pool))
  => :list
  (using (p pool :- kv-pool)
    (tier-pool-stats p.state-box)))

;;; POO Type & Structural Contract for RecurrentState prototypes (zero Any).
(define-type StateKind
  (Or (Exactly 'paged-kv)
      (Exactly 'mla-latent)
      (Exactly 'hybrid-ssm)))

(define-type (KVPoolType @ Type.)
  .element?: kv-pool?)

(define-type (ReclaimLatchType @ Type.)
  .element?: (lambda (v) (or (not v) (atomic-fxbox? v))))

(define-type RecurrentStateContract
  (.cc (Record kind: [StateKind]
               model-id: [String]
               pool: [KVPoolType]
               tokens: [(List String)]
               block-ids: [(List Integer)]
               prefix-hash: [String]
               bytes-per-block: [Integer]
               reclaimed?: [Bool]
               reclaim-latch: [ReclaimLatchType optional: #t])
       identity: 'kontinuum.recurrent-state))

(def (bytes->hex-string (u8v : :u8vector)) => :string
  (hex-encode u8v))

(def (merkle-extend (parent-hash : :string) (kind : :symbol) (token : :string))
  => :string
  (let* ((payload (string-append parent-hash "|" (symbol->string kind) "|" token))
         (bytes (host-crypto-sha256 (string->bytes payload))))
    (:- (substring (bytes->hex-string bytes) 0 16) :string)))

;;; Base POO Prototype for Continuation Recurrent State.
(.def RecurrentState.
  kind: 'paged-kv
  model-id: "kontinuum-mvp"
  pool: #f
  tokens: '()
  block-ids: '()
  prefix-hash: "0000000000000000"
  bytes-per-block: 4096
  reclaimed?: #f
  reclaim-latch: #f)

;;; Specialized prototypes via POO prototype inheritance.
(.def (PagedKVState. @ RecurrentState.)
  kind: 'paged-kv
  bytes-per-block: 4096)

(.def (MLAState. @ RecurrentState.)
  kind: 'mla-latent
  bytes-per-block: 1024)

(.def (HybridSSMState. @ RecurrentState.)
  kind: 'hybrid-ssm
  bytes-per-block: 2048)

(def (%materialize-recurrent-state st)
  (.@ st kind)
  (.@ st model-id)
  (.@ st pool)
  (.@ st tokens)
  (.@ st block-ids)
  (.@ st prefix-hash)
  (.@ st bytes-per-block)
  (.@ st reclaimed?)
  (.@ st reclaim-latch)
  st)

(def (%state-reclaimed-now? st) => :boolean
  (or (and (.@ st reclaimed?) #t)
      (let ((latch (.@ st reclaim-latch)))
        (and (atomic-fxbox? latch)
             (fx> (atomic-fxbox-ref latch (memory-order acquire)) 0)))))

(def (make-initial-state (kv-pool-arg : kv-pool)
                         (prototype PagedKVState.)
                         (model-name : :string := "qwen3-8b-mvp"))
  (let ((st (.cc prototype
                 model-id: model-name
                 pool: kv-pool-arg
                 tokens: '()
                 block-ids: '()
                 prefix-hash: (merkle-extend "genesis" (.@ prototype kind) model-name)
                 reclaimed?: #f
                 reclaim-latch: (make-atomic-fxbox 0))))
    (unless (element? RecurrentStateContract st)
      (error "Invalid RecurrentState" 'kontinuum.recurrent-state))
    (%materialize-recurrent-state st)))

(def (state-kind st) => :symbol (:- (.@ st kind) :symbol))
(def (state-tokens st) => :list (:- (reverse (.@ st tokens)) :list))
(def (state-block-ids st) => :list (:- (reverse (.@ st block-ids)) :list))
(def (state-prefix-hash st) => :string (:- (.@ st prefix-hash) :string))

;;; O(1) Copy-on-Write Fork: shares 100% of ancestor physical blocks under a fresh reclaim latch.
(def (state-fork st)
  (when (%state-reclaimed-now? st)
    (error "Cannot fork an already-reclaimed RecurrentState" 'reclaimed-state-cannot-fork))
  (let ((pool (.@ st pool))
        (blocks (.@ st block-ids)))
    (kv-pool-retain-blocks! pool blocks)
    (%materialize-recurrent-state
      (.cc st reclaimed?: #f reclaim-latch: (make-atomic-fxbox 0)))))

;;; Advance state by one token (appends paged/MLA block or COW-snapshots SSM state).
(def (state-append-token st (token : :string))
  (when (%state-reclaimed-now? st)
    (error "Cannot append token to an already-reclaimed RecurrentState" 'reclaimed-state-cannot-append))
  (let* ((pool (.@ st pool))
         (kind (.@ st kind))
         (next-hash (merkle-extend (.@ st prefix-hash) kind token))
         (blk-id (kv-pool-alloc-or-reuse! pool next-hash (.@ st bytes-per-block))))
    (%materialize-recurrent-state
      (.cc st
           tokens: (cons token (.@ st tokens))
           block-ids: (cons blk-id (.@ st block-ids))
           prefix-hash: next-hash))))

(def (state-reclaim! st)
  => :fixnum
  (if (.@ st reclaimed?)
    0
    (let ((latch (.@ st reclaim-latch)))
      (if (and (atomic-fxbox? latch)
               (not (fx= (atomic-fxbox-compare-and-swap! latch 0 1 (memory-order acquire-release)) 0)))
        0
        (kv-pool-release-blocks! (.@ st pool) (.@ st block-ids))))))

(def (state-offload-hbm! st (target-tier : :symbol := 'dram))
  => :void
  (let ((pool (.@ st pool)))
    (for-each
      (lambda ((id :- :fixnum)) (kv-pool-set-tier! pool id target-tier))
      (.@ st block-ids))
    (void)))

(def (state-prefetch-hbm! st)
  => :void
  (let ((pool (.@ st pool)))
    (for-each
      (lambda ((id :- :fixnum)) (kv-pool-set-tier! pool id 'hbm))
      (.@ st block-ids))
    (void)))

;; Register compiler recurrent-KV slice into Tier-1 registry (Theorem 63).
(register-compiler-recurrent-kv-capability!
  (make-compiler-recurrent-kv-capability
    'runtime-recurrent-state-objects
    kv-pool?
    (lambda (pool) (make-initial-state pool PagedKVState.))
    state-fork
    state-append-token
    state-reclaim!
    state-tokens
    kv-pool-stats))
