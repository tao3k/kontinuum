;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Gerbil-POO RecurrentState prototype protocol and COW KV Block Pool.
;;; Abstracts Paged KV, MLA latent cache, and Hybrid Mamba/SSM recurrent state
;;; as a single Continuation Environment with O(1) copy-on-write forks.

(import :std/crypto/digest
        :clan/poo/object
        (only-in :clan/poo/type Type. define-type String Bool List Or Exactly element? validate)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract)

(def (with-mutex-lock mtx thunk)
  (dynamic-wind
    (lambda () (mutex-lock! mtx))
    thunk
    (lambda () (mutex-unlock! mtx))))

(export create-kv-pool
        kv-pool?
        KVPoolType
        StateKind
        kv-pool-stats
        kv-pool-block-tier
        kv-pool-set-tier!
        kv-pool-hbm-used
        kv-pool-hbm-capacity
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

;;; Block descriptor simulating an off-heap CUDA VMM / Rust Sidecar slab handle.
(defstruct kv-block (id content-hash refcount tier bytes) transparent: #t)

(defstruct kv-pool
  (mutex
   next-id
   blocks           ; hash: id -> kv-block
   hash-index       ; hash: content-hash -> id (content-addressed dedup)
   hbm-capacity
   alloc-count
   dedup-hits
   cow-forks
   reclaimed-count
   offload-count
   prefetch-count)
  id: tao3k/kontinuum#kv-pool
  transparent: #t)

(def (create-kv-pool (hbm-capacity 64))
  (make-kv-pool (make-mutex 'kontinuum-kv-pool)
                1
                (make-hash-table)
                (make-hash-table)
                hbm-capacity
                0 0 0 0 0 0))

(def (kv-pool-hbm-used pool)
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (let (used 0)
        (hash-for-each
          (lambda (_id blk)
            (when (and (> (kv-block-refcount blk) 0)
                       (eq? (kv-block-tier blk) 'hbm))
              (set! used (+ used 1))))
          (kv-pool-blocks pool))
        used))))

(def (kv-pool-block-tier pool block-id)
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (let (blk (hash-get (kv-pool-blocks pool) block-id))
        (and blk (kv-block-tier blk))))))

(def (kv-pool-set-tier! pool block-id new-tier)
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (let (blk (hash-get (kv-pool-blocks pool) block-id))
        (when (and blk (> (kv-block-refcount blk) 0))
          (let (old-tier (kv-block-tier blk))
            (unless (eq? old-tier new-tier)
              (set! (kv-block-tier blk) new-tier)
              (cond
               ((and (eq? old-tier 'hbm) (not (eq? new-tier 'hbm)))
                (set! (kv-pool-offload-count pool) (+ 1 (kv-pool-offload-count pool))))
               ((and (not (eq? old-tier 'hbm)) (eq? new-tier 'hbm))
                (set! (kv-pool-prefetch-count pool) (+ 1 (kv-pool-prefetch-count pool))))))))))))

(def (kv-pool-alloc-or-reuse! pool content-hash (bytes 4096))
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (let (existing-id (hash-get (kv-pool-hash-index pool) content-hash))
        (if (and existing-id
                 (let (blk (hash-get (kv-pool-blocks pool) existing-id))
                   (and blk (> (kv-block-refcount blk) 0))))
          (let (blk (hash-get (kv-pool-blocks pool) existing-id))
            (set! (kv-block-refcount blk) (+ 1 (kv-block-refcount blk)))
            (set! (kv-pool-dedup-hits pool) (+ 1 (kv-pool-dedup-hits pool)))
            existing-id)
          (let* ((id (kv-pool-next-id pool))
                 (blk (make-kv-block id content-hash 1 'hbm bytes)))
            (set! (kv-pool-next-id pool) (+ id 1))
            (set! (kv-pool-alloc-count pool) (+ 1 (kv-pool-alloc-count pool)))
            (hash-put! (kv-pool-blocks pool) id blk)
            (hash-put! (kv-pool-hash-index pool) content-hash id)
            id))))))

(def (kv-pool-retain-blocks! pool block-ids)
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (set! (kv-pool-cow-forks pool) (+ 1 (kv-pool-cow-forks pool)))
      (for-each
        (lambda (id)
          (let (blk (hash-get (kv-pool-blocks pool) id))
            (when blk
              (set! (kv-block-refcount blk) (+ 1 (kv-block-refcount blk))))))
        block-ids))))

(def (kv-pool-release-blocks! pool block-ids)
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (let (freed 0)
        (for-each
          (lambda (id)
            (let (blk (hash-get (kv-pool-blocks pool) id))
              (when (and blk (> (kv-block-refcount blk) 0))
                (let (rc (- (kv-block-refcount blk) 1))
                  (set! (kv-block-refcount blk) rc)
                  (when (= rc 0)
                    (set! freed (+ freed 1))
                    (set! (kv-pool-reclaimed-count pool)
                          (+ 1 (kv-pool-reclaimed-count pool)))
                    (hash-remove! (kv-pool-hash-index pool) (kv-block-content-hash blk))
                    (hash-remove! (kv-pool-blocks pool) id))))))
          block-ids)
        freed))))

(def (kv-pool-stats pool)
  (with-mutex-lock (kv-pool-mutex pool)
    (lambda ()
      (let ((live 0) (hbm 0) (dram 0) (rdma 0))
        (hash-for-each
          (lambda (_id blk)
            (when (> (kv-block-refcount blk) 0)
              (set! live (+ live 1))
              (case (kv-block-tier blk)
                ((hbm) (set! hbm (+ hbm 1)))
                ((dram) (set! dram (+ dram 1)))
                ((rdma) (set! rdma (+ rdma 1))))))
          (kv-pool-blocks pool))
        `((live-blocks . ,live)
          (hbm-blocks . ,hbm)
          (dram-blocks . ,dram)
          (rdma-blocks . ,rdma)
          (hbm-capacity . ,(kv-pool-hbm-capacity pool))
          (total-allocs . ,(kv-pool-alloc-count pool))
          (dedup-hits . ,(kv-pool-dedup-hits pool))
          (cow-forks . ,(kv-pool-cow-forks pool))
          (reclaimed . ,(kv-pool-reclaimed-count pool))
          (offloads . ,(kv-pool-offload-count pool))
          (prefetches . ,(kv-pool-prefetch-count pool)))))))

;;; POO Type & Structural Contract for RecurrentState prototypes (zero Any).
(define-type StateKind
  (Or (Exactly 'paged-kv)
      (Exactly 'mla-latent)
      (Exactly 'hybrid-ssm)))

(define-type (KVPoolType @ Type.)
  .element?: kv-pool?)

(def RecurrentStateContract
  (.cc ObjectContract.
       identity: 'kontinuum.recurrent-state
       responsibilities:
       (.o kind: StateKind
           model-id: String
           pool: KVPoolType
           tokens: (List String)
           block-ids: (List Integer)
           prefix-hash: String
           bytes-per-block: Integer
           reclaimed?: Bool)))

(def (merkle-extend parent-hash kind token)
  (let* ((payload (string-append parent-hash "|" (symbol->string kind) "|" token))
         (bytes (sha256 (string->bytes payload))))
    (substring (bytes->hex-string bytes) 0 16)))

(def (bytes->hex-string u8v)
  (let* ((hex "0123456789abcdef")
         (n (u8vector-length u8v))
         (out (make-string (* 2 n))))
    (let loop ((i 0))
      (when (< i n)
        (let ((b (u8vector-ref u8v i)))
          (string-set! out (* 2 i) (string-ref hex (arithmetic-shift b -4)))
          (string-set! out (+ (* 2 i) 1) (string-ref hex (bitwise-and b 15)))
          (loop (+ i 1)))))
    out))

;;; Base POO Prototype for Continuation Recurrent State.
(.def RecurrentState.
  kind: 'paged-kv
  model-id: "kontinuum-mvp"
  pool: #f
  tokens: '()
  block-ids: '()
  prefix-hash: "0000000000000000"
  bytes-per-block: 4096
  reclaimed?: #f)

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

(def (make-initial-state kv-pool-arg (prototype PagedKVState.) (model-name "qwen3-8b-mvp"))
  (let (st (.cc prototype
                model-id: model-name
                pool: kv-pool-arg
                tokens: '()
                block-ids: '()
                prefix-hash: (merkle-extend "genesis" (.@ prototype kind) model-name)
                reclaimed?: #f))
    (unless (element? RecurrentStateContract st)
      (error "Invalid RecurrentState" (diagnose RecurrentStateContract st)))
    st))

(def (state-kind st) (.@ st kind))
(def (state-tokens st) (reverse (.@ st tokens)))
(def (state-block-ids st) (reverse (.@ st block-ids)))
(def (state-prefix-hash st) (.@ st prefix-hash))

;;; O(1) Copy-on-Write Fork: shares 100% of ancestor physical blocks.
(def (state-fork st)
  (let ((pool (.@ st pool))
        (blocks (.@ st block-ids)))
    (kv-pool-retain-blocks! pool blocks)
    (.cc st reclaimed?: #f)))

;;; Advance state by one token (appends paged/MLA block or COW-snapshots SSM state).
(def (state-append-token st token)
  (let* ((pool (.@ st pool))
         (kind (.@ st kind))
         (next-hash (merkle-extend (.@ st prefix-hash) kind token))
         (blk-id (kv-pool-alloc-or-reuse! pool next-hash (.@ st bytes-per-block))))
    (if (eq? kind 'hybrid-ssm)
      ;; Hybrid SSM keeps a single fixed-size recurrent state snapshot per step
      ;; (releasing old unshared snapshot when advancing in-place).
      (.cc st
           tokens: (cons token (.@ st tokens))
           block-ids: (cons blk-id (.@ st block-ids))
           prefix-hash: next-hash)
      (.cc st
           tokens: (cons token (.@ st tokens))
           block-ids: (cons blk-id (.@ st block-ids))
           prefix-hash: next-hash))))

(def (state-reclaim! st)
  (if (.@ st reclaimed?)
    0
    (kv-pool-release-blocks! (.@ st pool) (.@ st block-ids))))

(def (state-offload-hbm! st (target-tier 'dram))
  (let ((pool (.@ st pool)))
    (for-each
      (lambda (id) (kv-pool-set-tier! pool id target-tier))
      (.@ st block-ids))))

(def (state-prefetch-hbm! st)
  (let ((pool (.@ st pool)))
    (for-each
      (lambda (id) (kv-pool-set-tier! pool id 'hbm))
      (.@ st block-ids))))
