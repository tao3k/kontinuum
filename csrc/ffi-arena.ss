;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Off-Heap COW Slab Arena, Two-Tier Host-DRAM Pool & Phase Q COW-Dedup,
;;; Lock-Free SPSC Ring, Vocab Bitset, Byte-DFA, RadixTree, PLAS, and Host
;;; Topology FFI bindings (ADR-0002, ADR-0010..0013 Stage 1B).
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(export
  ;; Host Topology & Process Memory Telemetry
  c-kont-backend-kind c-kont-os-thread-bucket
  c-kont-hw-pcore-count c-kont-hw-ecore-count c-kont-hw-total-cores
  c-kont-hw-ram-mb c-kont-hw-cacheline-bytes c-kont-hw-l2-cache-kb
  c-kont-process-rss-kb c-kont-process-peak-rss-kb
  ;; Off-Heap COW Arena, Sequences & Two-Tier DRAM Pool / COW-Dedup
  c-kont-arena-create c-kont-arena-destroy c-kont-slab-alloc c-kont-slab-retain
  c-kont-slab-release c-kont-slab-refcount c-kont-slab-set-tier c-kont-slab-get-tier
  c-kont-slab-set-state-kind c-kont-slab-get-state-kind
  c-kont-arena-live-blocks c-kont-arena-peak-live-blocks
  c-kont-arena-attach-ssm-pool c-kont-arena-ssm-live-slots c-kont-arena-ssm-capacity
  c-kont-arena-cow-copy-blocks c-kont-arena-cow-copy-bytes
  c-kont-arena-reset-stats c-kont-arena-bench-cow-ops
  c-kont-seq-create c-kont-seq-fork c-kont-seq-fork-prefix c-kont-seq-clone-eager
  c-kont-seq-append-new-block c-kont-seq-ensure-writable-block
  c-kont-seq-block-count c-kont-seq-block-at
  c-kont-seq-shared-prefix-blocks c-kont-seq-prefix-seg-refcount c-kont-arena-prefix-seg-live
  c-kont-seq-release-all
  c-kont-seq-adopt
  c-kont-seq-offload-to-dram c-kont-seq-reserve-for-restore
  c-kont-seq-copy-dram-into-reserved c-kont-seq-restore-from-dram
  c-kont-offload-seq-destroy c-kont-offload-seq-block-count
  c-kont-arena-dram-live-blocks c-kont-arena-offloaded-blocks c-kont-arena-restored-blocks
  c-kont-arena-set-dram-pool-config c-kont-arena-trim-dram-pool
  c-kont-arena-dram-pool-alloc-blocks c-kont-arena-dram-pool-free-blocks
  c-kont-arena-dram-pool-hits c-kont-arena-dram-pool-misses
  c-kont-verify-dram-pool-reuse-0ulp c-kont-bench-dram-pool-cycles
  c-kont-arena-set-dram-cow-dedup c-kont-arena-dram-dedup-offload-hits
  c-kont-arena-dram-reconverge-restore-hits c-kont-offload-seq-restore-new-hbm-blocks
  c-kont-verify-cow-dram-dedup-0ulp c-kont-bench-cow-dram-dedup
  c-kont-seq-offload-begin c-kont-seq-offload-copy-slice c-kont-seq-offload-commit
  c-kont-seq-copy-dram-slice c-kont-verify-sliced-kv-tiering-0ulp
  ;; Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix Store (ADR-0017)
  c-kont-disk-store-create c-kont-disk-store-destroy
  c-kont-disk-store-put-seq-prefix c-kont-disk-store-load-prefix
  c-kont-sha256-hash-u8
  c-kont-disk-store-derive-chain-keys
  c-kont-disk-store-put-block-keyed
  c-kont-disk-store-load-block-keyed
  c-kont-seq-assemble-from-blocks
  c-kont-disk-store-used-bytes c-kont-disk-store-max-bytes
  c-kont-disk-store-entry-count c-kont-disk-store-put-blocks
  c-kont-disk-store-hit-blocks c-kont-disk-store-miss-lookups
  c-kont-disk-store-dedup-skips c-kont-disk-store-evictions
  c-kont-disk-store-corrupt-rejects c-kont-verify-tier3-disk-kv-0ulp
  c-kont-epoch-ledger-read c-kont-epoch-ledger-persist
  ;; Lock-Free SPSC Ring, Bitset & Byte-Level DFA
  c-kont-dfa-create c-kont-dfa-destroy c-kont-dfa-num-states c-kont-dfa-start-state
  c-kont-dfa-cached-masks c-kont-dfa-vocab-size c-kont-dfa-cas-race-losses
  c-kont-dfa-set-accept c-kont-dfa-set-trans
  c-kont-dfa-set-trans-range c-kont-dfa-is-accept c-kont-dfa-match-utf8
  c-kont-dfa-step-token c-kont-dfa-get-state-mask
  c-kont-ring-create c-kont-ring-destroy c-kont-ring-enqueue c-kont-ring-dequeue-checksum
  c-kont-ring-fence-epoch c-kont-ring-current-epoch c-kont-ring-bench-c
  c-kont-verify-batch-invariance-f32 c-kont-verify-batch-gemm-invariance-f32
  c-kont-bitset-create c-kont-bitset-destroy c-kont-bitset-clear-all c-kont-bitset-set-all
  c-kont-bitset-allow c-kont-bitset-ban c-kont-bitset-intersect
  c-kont-bitset-popcount c-kont-bitset-allows c-kont-bitset-apply-and-argmax-f32
  c-kont-bitset-bench-152k
  ;; RadixTree & PLAS Scheduler
  c-kont-radix-create c-kont-radix-destroy c-kont-radix-insert c-kont-radix-lookup
  c-kont-radix-pin-ttl c-kont-radix-release c-kont-radix-evict-lru c-kont-radix-live-entries
  c-kont-plas-create c-kont-plas-destroy c-kont-plas-submit c-kont-plas-step
  c-kont-plas-last-picked-count c-kont-plas-last-picked-at c-kont-plas-bench-vs-fifo-x100)

(extern
  c-kont-backend-kind
  c-kont-os-thread-bucket
  c-kont-hw-pcore-count
  c-kont-hw-ecore-count
  c-kont-hw-total-cores
  c-kont-hw-ram-mb
  c-kont-hw-cacheline-bytes
  c-kont-hw-l2-cache-kb
  c-kont-process-rss-kb
  c-kont-process-peak-rss-kb
  c-kont-arena-create
  c-kont-arena-destroy
  c-kont-slab-alloc
  c-kont-slab-retain
  c-kont-slab-release
  c-kont-slab-refcount
  c-kont-slab-set-tier
  c-kont-slab-get-tier
  c-kont-slab-set-state-kind
  c-kont-slab-get-state-kind
  c-kont-arena-live-blocks
  c-kont-arena-peak-live-blocks
  c-kont-arena-attach-ssm-pool
  c-kont-arena-ssm-live-slots
  c-kont-arena-ssm-capacity
  c-kont-arena-cow-copy-blocks
  c-kont-arena-cow-copy-bytes
  c-kont-arena-reset-stats
  c-kont-arena-bench-cow-ops
  c-kont-seq-create
  c-kont-seq-fork
  c-kont-seq-fork-prefix
  c-kont-seq-clone-eager
  c-kont-seq-append-new-block
  c-kont-seq-ensure-writable-block
  c-kont-seq-block-count
  c-kont-seq-block-at
  c-kont-seq-shared-prefix-blocks
  c-kont-seq-prefix-seg-refcount
  c-kont-arena-prefix-seg-live
  c-kont-seq-release-all
  c-kont-seq-adopt
  c-kont-seq-offload-to-dram
  c-kont-seq-reserve-for-restore
  c-kont-seq-copy-dram-into-reserved
  c-kont-seq-restore-from-dram
  c-kont-offload-seq-destroy
  c-kont-offload-seq-block-count
  c-kont-arena-dram-live-blocks
  c-kont-arena-offloaded-blocks
  c-kont-arena-restored-blocks
  c-kont-arena-set-dram-pool-config
  c-kont-arena-trim-dram-pool
  c-kont-arena-dram-pool-alloc-blocks
  c-kont-arena-dram-pool-free-blocks
  c-kont-arena-dram-pool-hits
  c-kont-arena-dram-pool-misses
  c-kont-verify-dram-pool-reuse-0ulp
  c-kont-bench-dram-pool-cycles
  c-kont-arena-set-dram-cow-dedup
  c-kont-arena-dram-dedup-offload-hits
  c-kont-arena-dram-reconverge-restore-hits
  c-kont-offload-seq-restore-new-hbm-blocks
  c-kont-verify-cow-dram-dedup-0ulp
  c-kont-bench-cow-dram-dedup
  c-kont-seq-offload-begin
  c-kont-seq-offload-copy-slice
  c-kont-seq-offload-commit
  c-kont-seq-copy-dram-slice
  c-kont-verify-sliced-kv-tiering-0ulp
  c-kont-disk-store-create
  c-kont-disk-store-destroy
  c-kont-disk-store-put-seq-prefix
  c-kont-disk-store-load-prefix
  c-kont-sha256-hash-u8
  c-kont-disk-store-derive-chain-keys
  c-kont-disk-store-put-block-keyed
  c-kont-disk-store-load-block-keyed
  c-kont-seq-assemble-from-blocks
  c-kont-disk-store-used-bytes
  c-kont-disk-store-max-bytes
  c-kont-disk-store-entry-count
  c-kont-disk-store-put-blocks
  c-kont-disk-store-hit-blocks
  c-kont-disk-store-miss-lookups
  c-kont-disk-store-dedup-skips
  c-kont-disk-store-evictions
  c-kont-disk-store-corrupt-rejects
  c-kont-verify-tier3-disk-kv-0ulp
  c-kont-epoch-ledger-read
  c-kont-epoch-ledger-persist
  c-kont-dfa-create
  c-kont-dfa-destroy
  c-kont-dfa-num-states
  c-kont-dfa-start-state
  c-kont-dfa-cached-masks
  c-kont-dfa-vocab-size
  c-kont-dfa-cas-race-losses
  c-kont-dfa-set-accept
  c-kont-dfa-set-trans
  c-kont-dfa-set-trans-range
  c-kont-dfa-is-accept
  c-kont-dfa-match-utf8
  c-kont-dfa-step-token
  c-kont-dfa-get-state-mask
  c-kont-ring-create
  c-kont-ring-destroy
  c-kont-ring-enqueue
  c-kont-ring-dequeue-checksum
  c-kont-ring-fence-epoch
  c-kont-ring-current-epoch
  c-kont-ring-bench-c
  c-kont-verify-batch-invariance-f32
  c-kont-verify-batch-gemm-invariance-f32
  c-kont-bitset-create
  c-kont-bitset-destroy
  c-kont-bitset-clear-all
  c-kont-bitset-set-all
  c-kont-bitset-allow
  c-kont-bitset-ban
  c-kont-bitset-intersect
  c-kont-bitset-popcount
  c-kont-bitset-allows
  c-kont-bitset-apply-and-argmax-f32
  c-kont-bitset-bench-152k
  c-kont-radix-create
  c-kont-radix-destroy
  c-kont-radix-insert
  c-kont-radix-lookup
  c-kont-radix-pin-ttl
  c-kont-radix-release
  c-kont-radix-evict-lru
  c-kont-radix-live-entries
  c-kont-plas-create
  c-kont-plas-destroy
  c-kont-plas-submit
  c-kont-plas-step
  c-kont-plas-last-picked-count
  c-kont-plas-last-picked-at
  c-kont-plas-bench-vs-fifo-x100)

(begin-foreign
  (c-declare "#include \"kont_abi.h\"")
  (c-declare "#include \"kont_dfa.h\"")

  (c-define-type kont_arena_t "kont_arena_t")
  (c-define-type kont_arena_t* (pointer kont_arena_t))
  (c-define-type kont_seq_t "kont_seq_t")
  (c-define-type kont_seq_t* (pointer kont_seq_t))
  (c-define-type kont_offload_seq_t "kont_offload_seq_t")
  (c-define-type kont_offload_seq_t* (pointer kont_offload_seq_t))
  (c-define-type kont_disk_store_t "kont_disk_store_t")
  (c-define-type kont_disk_store_t* (pointer kont_disk_store_t))
  (c-declare "static int32_t kont_disk_put_u32_shim(kont_disk_store_t *ds, kont_seq_t *seq, ___SCMOBJ tok_u32, uint32_t n_tokens, const char *dom) { const uint32_t *tp = ___CAST(const uint32_t*, ___BODY_AS(tok_u32, ___tU32VECTOR)); return kont_disk_store_put_seq_prefix(ds, seq, tp, n_tokens, dom); }")
  (c-declare "static kont_seq_t* kont_disk_load_u32_shim(kont_disk_store_t *ds, kont_arena_t *a, uint32_t max_blks, ___SCMOBJ tok_u32, uint32_t n_tokens, const char *dom, ___SCMOBJ out_u32) { const uint32_t *tp = ___CAST(const uint32_t*, ___BODY_AS(tok_u32, ___tU32VECTOR)); uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out_u32, ___tU32VECTOR)); uint32_t loaded = 0u; kont_seq_t *s = kont_disk_store_load_prefix(ds, a, max_blks, tp, n_tokens, dom, &loaded); op[0] = loaded; return s; }")
  (c-declare "static int32_t kont_sha256_hash_u8_shim(___SCMOBJ in_u8, uint32_t len, ___SCMOBJ out_u8) { if ((size_t)len > (size_t)___U8VECTORSIZE(in_u8) || (size_t)___U8VECTORSIZE(out_u8) < 32u) return 0; const uint8_t *ip = ___CAST(const uint8_t*, ___BODY_AS(in_u8, ___tU8VECTOR)); uint8_t *op = ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR)); kont_sha256_hash_bytes(ip, (size_t)len, op); return 1; }")
  (c-declare "static int32_t kont_disk_derive_keys_u8_shim(kont_disk_store_t *ds, ___SCMOBJ tok_u32, uint32_t n_tokens, const char *dom, ___SCMOBJ out_keys_u8, uint32_t max_blks) { if ((size_t)n_tokens > (size_t)___U32VECTORSIZE(tok_u32) || (size_t)max_blks * 32u > (size_t)___U8VECTORSIZE(out_keys_u8)) return 0; const uint32_t *tp = ___CAST(const uint32_t*, ___BODY_AS(tok_u32, ___tU32VECTOR)); uint8_t *kp = ___CAST(uint8_t*, ___BODY_AS(out_keys_u8, ___tU8VECTOR)); return kont_disk_store_derive_chain_keys(ds, tp, n_tokens, dom, kp, max_blks); }")
  (c-declare "static int32_t kont_disk_put_block_keyed_u8_shim(kont_disk_store_t *ds, kont_seq_t *seq, uint32_t blk_idx, ___SCMOBJ keys_u8, uint32_t key_off) { size_t sz = (size_t)___U8VECTORSIZE(keys_u8); if ((size_t)key_off > sz || sz - (size_t)key_off < 32u) return -1; const uint8_t *kp = ___CAST(const uint8_t*, ___BODY_AS(keys_u8, ___tU8VECTOR)) + key_off; return kont_disk_store_put_block_keyed(ds, seq, blk_idx, kp); }")
  (c-declare "static int32_t kont_disk_load_block_keyed_u8_shim(kont_disk_store_t *ds, kont_arena_t *a, ___SCMOBJ keys_u8, uint32_t key_off) { size_t sz = (size_t)___U8VECTORSIZE(keys_u8); if ((size_t)key_off > sz || sz - (size_t)key_off < 32u) return -1; const uint8_t *kp = ___CAST(const uint8_t*, ___BODY_AS(keys_u8, ___tU8VECTOR)) + key_off; return kont_disk_store_load_block_keyed(ds, a, kp); }")
  (c-declare "static kont_seq_t* kont_seq_assemble_s32_shim(kont_arena_t *a, uint32_t max_blks, ___SCMOBJ bids_s32, uint32_t n_blocks) { if ((size_t)n_blocks > (size_t)___S32VECTORSIZE(bids_s32)) return NULL; const int32_t *bp = ___CAST(const int32_t*, ___BODY_AS(bids_s32, ___tS32VECTOR)); return kont_seq_assemble_from_blocks(a, max_blks, bp, n_blocks); }")
  (c-declare "static int32_t kont_bitset_argmax_f32_shim(kont_bitset_t *bs, ___SCMOBJ lg_f32, uint32_t vocab_size) { float *lp = ___CAST(float*, ___BODY_AS(lg_f32, ___tF32VECTOR)); return kont_bitset_apply_and_argmax_f32(bs, lp, vocab_size); }")
  (c-define-type kont_dfa_t "kont_dfa_t")
  (c-define-type kont_dfa_t* (pointer kont_dfa_t))
  (c-define-type kont_ring_t "kont_ring_t")
  (c-define-type kont_ring_t* (pointer kont_ring_t))
  (c-define-type kont_bitset_t "kont_bitset_t")
  (c-define-type kont_bitset_t* (pointer kont_bitset_t))
  (c-define-type kont_radix_t "kont_radix_t")
  (c-define-type kont_radix_t* (pointer kont_radix_t))
  (c-define-type kont_plas_t "kont_plas_t")
  (c-define-type kont_plas_t* (pointer kont_plas_t))
  (c-define-type kont_tokenizer_t "kont_tokenizer_t")
  (c-define-type kont_tokenizer_t* (pointer kont_tokenizer_t))

  (namespace ("tao3k/kontinuum/csrc/ffi-arena#"
              c-kont-backend-kind
              c-kont-os-thread-bucket
              c-kont-hw-pcore-count
              c-kont-hw-ecore-count
              c-kont-hw-total-cores
              c-kont-hw-ram-mb
              c-kont-hw-cacheline-bytes
              c-kont-hw-l2-cache-kb
              c-kont-process-rss-kb
              c-kont-process-peak-rss-kb
              c-kont-arena-create
              c-kont-arena-destroy
              c-kont-slab-alloc
              c-kont-slab-retain
              c-kont-slab-release
              c-kont-slab-refcount
              c-kont-slab-set-tier
              c-kont-slab-get-tier
              c-kont-slab-set-state-kind
              c-kont-slab-get-state-kind
              c-kont-arena-live-blocks
              c-kont-arena-peak-live-blocks
              c-kont-arena-attach-ssm-pool
              c-kont-arena-ssm-live-slots
              c-kont-arena-ssm-capacity
              c-kont-arena-cow-copy-blocks
              c-kont-arena-cow-copy-bytes
              c-kont-arena-reset-stats
              c-kont-arena-bench-cow-ops
              c-kont-seq-create
              c-kont-seq-fork
              c-kont-seq-fork-prefix
              c-kont-seq-clone-eager
              c-kont-seq-append-new-block
              c-kont-seq-ensure-writable-block
              c-kont-seq-block-count
              c-kont-seq-block-at
              c-kont-seq-shared-prefix-blocks
              c-kont-seq-prefix-seg-refcount
              c-kont-arena-prefix-seg-live
              c-kont-seq-release-all
  c-kont-seq-adopt
              c-kont-seq-offload-to-dram
              c-kont-seq-reserve-for-restore
              c-kont-seq-copy-dram-into-reserved
              c-kont-seq-restore-from-dram
              c-kont-offload-seq-destroy
              c-kont-offload-seq-block-count
              c-kont-arena-dram-live-blocks
              c-kont-arena-offloaded-blocks
              c-kont-arena-restored-blocks
              c-kont-arena-set-dram-pool-config
              c-kont-arena-trim-dram-pool
              c-kont-arena-dram-pool-alloc-blocks
              c-kont-arena-dram-pool-free-blocks
              c-kont-arena-dram-pool-hits
              c-kont-arena-dram-pool-misses
              c-kont-verify-dram-pool-reuse-0ulp
              c-kont-bench-dram-pool-cycles
              c-kont-arena-set-dram-cow-dedup
              c-kont-arena-dram-dedup-offload-hits
              c-kont-arena-dram-reconverge-restore-hits
              c-kont-offload-seq-restore-new-hbm-blocks
              c-kont-verify-cow-dram-dedup-0ulp
              c-kont-bench-cow-dram-dedup
              c-kont-seq-offload-begin
              c-kont-seq-offload-copy-slice
              c-kont-seq-offload-commit
              c-kont-seq-copy-dram-slice
              c-kont-verify-sliced-kv-tiering-0ulp
              c-kont-disk-store-create
              c-kont-disk-store-destroy
              c-kont-disk-store-put-seq-prefix
              c-kont-disk-store-load-prefix
              c-kont-sha256-hash-u8
              c-kont-disk-store-derive-chain-keys
              c-kont-disk-store-put-block-keyed
              c-kont-disk-store-load-block-keyed
              c-kont-seq-assemble-from-blocks
              c-kont-disk-store-used-bytes
              c-kont-disk-store-max-bytes
              c-kont-disk-store-entry-count
              c-kont-disk-store-put-blocks
              c-kont-disk-store-hit-blocks
              c-kont-disk-store-miss-lookups
              c-kont-disk-store-dedup-skips
              c-kont-disk-store-evictions
              c-kont-disk-store-corrupt-rejects
              c-kont-verify-tier3-disk-kv-0ulp
              c-kont-epoch-ledger-read
              c-kont-epoch-ledger-persist
              c-kont-dfa-create
              c-kont-dfa-destroy
              c-kont-dfa-num-states
              c-kont-dfa-start-state
              c-kont-dfa-cached-masks
              c-kont-dfa-vocab-size
              c-kont-dfa-cas-race-losses
              c-kont-dfa-set-accept
              c-kont-dfa-set-trans
              c-kont-dfa-set-trans-range
              c-kont-dfa-is-accept
              c-kont-dfa-match-utf8
              c-kont-dfa-step-token
              c-kont-dfa-get-state-mask
              c-kont-ring-create
              c-kont-ring-destroy
              c-kont-ring-enqueue
              c-kont-ring-dequeue-checksum
              c-kont-ring-fence-epoch
              c-kont-ring-current-epoch
              c-kont-ring-bench-c
              c-kont-verify-batch-invariance-f32
              c-kont-verify-batch-gemm-invariance-f32
              c-kont-bitset-create
              c-kont-bitset-destroy
              c-kont-bitset-clear-all
              c-kont-bitset-set-all
              c-kont-bitset-allow
              c-kont-bitset-ban
              c-kont-bitset-intersect
              c-kont-bitset-popcount
              c-kont-bitset-allows
              c-kont-bitset-apply-and-argmax-f32
              c-kont-bitset-bench-152k
              c-kont-radix-create
              c-kont-radix-destroy
              c-kont-radix-insert
              c-kont-radix-lookup
              c-kont-radix-pin-ttl
              c-kont-radix-release
              c-kont-radix-evict-lru
              c-kont-radix-live-entries
              c-kont-plas-create
              c-kont-plas-destroy
              c-kont-plas-submit
              c-kont-plas-step
              c-kont-plas-last-picked-count
              c-kont-plas-last-picked-at
              c-kont-plas-bench-vs-fifo-x100))

  (define c-kont-backend-kind (c-lambda () int "kont_backend_kind"))
  (define c-kont-os-thread-bucket (c-lambda () unsigned-int32 "kont_os_thread_bucket"))
  (define c-kont-hw-pcore-count (c-lambda () unsigned-int32 "kont_hw_pcore_count"))
  (define c-kont-hw-ecore-count (c-lambda () unsigned-int32 "kont_hw_ecore_count"))
  (define c-kont-hw-total-cores (c-lambda () unsigned-int32 "kont_hw_total_cores"))
  (define c-kont-hw-ram-mb (c-lambda () unsigned-int32 "kont_hw_ram_mb"))
  (define c-kont-hw-cacheline-bytes (c-lambda () unsigned-int32 "kont_hw_cacheline_bytes"))
  (define c-kont-hw-l2-cache-kb (c-lambda () unsigned-int32 "kont_hw_l2_cache_kb"))
  (define c-kont-process-rss-kb (c-lambda () unsigned-int64 "kont_process_rss_kb"))
  (define c-kont-process-peak-rss-kb (c-lambda () unsigned-int64 "kont_process_peak_rss_kb"))

  (define c-kont-arena-create (c-lambda (unsigned-int32 unsigned-int32) kont_arena_t* "kont_arena_create"))
  (define c-kont-arena-destroy (c-lambda (kont_arena_t*) void "kont_arena_destroy"))
  (define c-kont-slab-alloc (c-lambda (kont_arena_t*) int32 "kont_slab_alloc"))
  (define c-kont-slab-retain (c-lambda (kont_arena_t* int32) int32 "kont_slab_retain"))
  (define c-kont-slab-release (c-lambda (kont_arena_t* int32) int32 "kont_slab_release"))
  (define c-kont-slab-refcount (c-lambda (kont_arena_t* int32) unsigned-int32 "kont_slab_refcount"))
  (define c-kont-slab-set-tier (c-lambda (kont_arena_t* int32 int32) int32 "kont_slab_set_tier"))
  (define c-kont-slab-get-tier (c-lambda (kont_arena_t* int32) int32 "kont_slab_get_tier"))
  (define c-kont-slab-set-state-kind (c-lambda (kont_arena_t* int32 int32) int32 "kont_slab_set_state_kind"))
  (define c-kont-slab-get-state-kind (c-lambda (kont_arena_t* int32) int32 "kont_slab_get_state_kind"))
  (define c-kont-arena-live-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_live_blocks"))
  (define c-kont-arena-peak-live-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_peak_live_blocks"))
  (define c-kont-arena-attach-ssm-pool (c-lambda (kont_arena_t* unsigned-int32 unsigned-int32) int32 "kont_arena_attach_ssm_pool"))
  (define c-kont-arena-ssm-live-slots (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_ssm_live_slots"))
  (define c-kont-arena-ssm-capacity (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_ssm_capacity"))
  (define c-kont-arena-cow-copy-blocks (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_cow_copy_blocks"))
  (define c-kont-arena-cow-copy-bytes (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_cow_copy_bytes"))
  (define c-kont-arena-reset-stats (c-lambda (kont_arena_t*) void "kont_arena_reset_stats"))
  (define c-kont-arena-bench-cow-ops (c-lambda (unsigned-int32) unsigned-int64 "kont_arena_bench_cow_ops"))

  (define c-kont-seq-create (c-lambda (kont_arena_t* unsigned-int32) kont_seq_t* "kont_seq_create"))
  (define c-kont-seq-fork (c-lambda (kont_seq_t*) kont_seq_t* "kont_seq_fork"))
  (define c-kont-seq-fork-prefix (c-lambda (kont_seq_t* unsigned-int32) kont_seq_t* "kont_seq_fork_prefix"))
  (define c-kont-seq-clone-eager (c-lambda (kont_seq_t*) kont_seq_t* "kont_seq_clone_eager"))
  (define c-kont-seq-append-new-block (c-lambda (kont_seq_t*) int32 "kont_seq_append_new_block"))
  (define c-kont-seq-ensure-writable-block (c-lambda (kont_seq_t* unsigned-int32) int32 "kont_seq_ensure_writable_block"))
  (define c-kont-seq-block-count (c-lambda (kont_seq_t*) unsigned-int32 "kont_seq_block_count"))
  (define c-kont-seq-block-at (c-lambda (kont_seq_t* unsigned-int32) int32 "kont_seq_block_at"))
  (define c-kont-seq-shared-prefix-blocks (c-lambda (kont_seq_t*) unsigned-int32 "kont_seq_shared_prefix_blocks"))
  (define c-kont-seq-prefix-seg-refcount (c-lambda (kont_seq_t*) unsigned-int32 "kont_seq_prefix_seg_refcount"))
  (define c-kont-arena-prefix-seg-live (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_prefix_seg_live"))
  (define c-kont-seq-release-all (c-lambda (kont_seq_t*) int32 "kont_seq_release_all"))
  (define c-kont-seq-adopt (c-lambda (kont_seq_t* kont_seq_t*) int32 "kont_seq_adopt"))
  (define c-kont-seq-offload-to-dram (c-lambda (kont_seq_t*) kont_offload_seq_t* "kont_seq_offload_to_dram"))
  (define c-kont-seq-reserve-for-restore (c-lambda (kont_arena_t* kont_offload_seq_t* unsigned-int32) kont_seq_t* "kont_seq_reserve_for_restore"))
  (define c-kont-seq-copy-dram-into-reserved (c-lambda (kont_seq_t* kont_offload_seq_t*) int32 "kont_seq_copy_dram_into_reserved"))
  (define c-kont-seq-restore-from-dram (c-lambda (kont_arena_t* kont_offload_seq_t* unsigned-int32) kont_seq_t* "kont_seq_restore_from_dram"))
  (define c-kont-offload-seq-destroy (c-lambda (kont_offload_seq_t*) void "kont_offload_seq_destroy"))
  (define c-kont-offload-seq-block-count (c-lambda (kont_offload_seq_t*) unsigned-int32 "kont_offload_seq_block_count"))
  (define c-kont-arena-dram-live-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_dram_live_blocks"))
  (define c-kont-arena-offloaded-blocks (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_offloaded_blocks"))
  (define c-kont-arena-restored-blocks (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_restored_blocks"))
  (define c-kont-arena-set-dram-pool-config (c-lambda (kont_arena_t* int32 unsigned-int32) void "kont_arena_set_dram_pool_config"))
  (define c-kont-arena-trim-dram-pool (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_trim_dram_pool"))
  (define c-kont-arena-dram-pool-alloc-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_dram_pool_alloc_blocks"))
  (define c-kont-arena-dram-pool-free-blocks (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_dram_pool_free_blocks"))
  (define c-kont-arena-dram-pool-hits (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_pool_hits"))
  (define c-kont-arena-dram-pool-misses (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_pool_misses"))
  (define c-kont-verify-dram-pool-reuse-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_dram_pool_reuse_0ulp"))
  (define c-kont-bench-dram-pool-cycles (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 int32) unsigned-int64 "kont_bench_dram_pool_cycles"))
  (define c-kont-arena-set-dram-cow-dedup (c-lambda (kont_arena_t* int32) void "kont_arena_set_dram_cow_dedup"))
  (define c-kont-arena-dram-dedup-offload-hits (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_dedup_offload_hits"))
  (define c-kont-arena-dram-reconverge-restore-hits (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_reconverge_restore_hits"))
  (define c-kont-offload-seq-restore-new-hbm-blocks (c-lambda (kont_arena_t* kont_offload_seq_t*) unsigned-int32 "kont_offload_seq_restore_new_hbm_blocks"))
  (define c-kont-verify-cow-dram-dedup-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_cow_dram_dedup_0ulp"))
  (define c-kont-bench-cow-dram-dedup (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32) unsigned-int64 "kont_bench_cow_dram_dedup"))
  (define c-kont-seq-offload-begin (c-lambda (kont_seq_t*) kont_offload_seq_t* "kont_seq_offload_begin"))
  (define c-kont-seq-offload-copy-slice (c-lambda (kont_offload_seq_t* kont_seq_t* unsigned-int32 unsigned-int32) int32 "kont_seq_offload_copy_slice"))
  (define c-kont-seq-offload-commit (c-lambda (kont_offload_seq_t* kont_seq_t*) int32 "kont_seq_offload_commit"))
  (define c-kont-seq-copy-dram-slice (c-lambda (kont_seq_t* kont_offload_seq_t* unsigned-int32 unsigned-int32) int32 "kont_seq_copy_dram_slice"))
  (define c-kont-verify-sliced-kv-tiering-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_sliced_kv_tiering_0ulp"))
  (define c-kont-disk-store-create (c-lambda (nonnull-char-string unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32) kont_disk_store_t* "kont_disk_store_create"))
  (define c-kont-disk-store-destroy (c-lambda (kont_disk_store_t*) void "kont_disk_store_destroy"))
  (define c-kont-disk-store-put-seq-prefix (c-lambda (kont_disk_store_t* kont_seq_t* scheme-object unsigned-int32 nonnull-char-string) int32 "kont_disk_put_u32_shim"))
  (define c-kont-disk-store-load-prefix (c-lambda (kont_disk_store_t* kont_arena_t* unsigned-int32 scheme-object unsigned-int32 nonnull-char-string scheme-object) kont_seq_t* "kont_disk_load_u32_shim"))
  (define c-kont-sha256-hash-u8 (c-lambda (scheme-object unsigned-int32 scheme-object) int32 "kont_sha256_hash_u8_shim"))
  (define c-kont-disk-store-derive-chain-keys (c-lambda (kont_disk_store_t* scheme-object unsigned-int32 nonnull-char-string scheme-object unsigned-int32) int32 "kont_disk_derive_keys_u8_shim"))
  (define c-kont-disk-store-put-block-keyed (c-lambda (kont_disk_store_t* kont_seq_t* unsigned-int32 scheme-object unsigned-int32) int32 "kont_disk_put_block_keyed_u8_shim"))
  (define c-kont-disk-store-load-block-keyed (c-lambda (kont_disk_store_t* kont_arena_t* scheme-object unsigned-int32) int32 "kont_disk_load_block_keyed_u8_shim"))
  (define c-kont-seq-assemble-from-blocks (c-lambda (kont_arena_t* unsigned-int32 scheme-object unsigned-int32) kont_seq_t* "kont_seq_assemble_s32_shim"))
  (define c-kont-disk-store-used-bytes (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_used_bytes"))
  (define c-kont-disk-store-max-bytes (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_max_bytes"))
  (define c-kont-disk-store-entry-count (c-lambda (kont_disk_store_t*) unsigned-int32 "kont_disk_store_entry_count"))
  (define c-kont-disk-store-put-blocks (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_put_blocks"))
  (define c-kont-disk-store-hit-blocks (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_hit_blocks"))
  (define c-kont-disk-store-miss-lookups (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_miss_lookups"))
  (define c-kont-disk-store-dedup-skips (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_dedup_skips"))
  (define c-kont-disk-store-evictions (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_evictions"))
  (define c-kont-disk-store-corrupt-rejects (c-lambda (kont_disk_store_t*) unsigned-int64 "kont_disk_store_corrupt_rejects"))
  (define c-kont-verify-tier3-disk-kv-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_tier3_disk_kv_0ulp"))
  (define c-kont-epoch-ledger-read (c-lambda (nonnull-char-string) int64 "kont_epoch_ledger_read"))
  (define c-kont-epoch-ledger-persist (c-lambda (nonnull-char-string unsigned-int64) int64 "kont_epoch_ledger_persist"))

  (define c-kont-dfa-create (c-lambda (unsigned-int32 int32) kont_dfa_t* "kont_dfa_create"))
  (define c-kont-dfa-destroy (c-lambda (kont_dfa_t*) void "kont_dfa_destroy"))
  (define c-kont-dfa-num-states (c-lambda (kont_dfa_t*) unsigned-int32 "kont_dfa_num_states"))
  (define c-kont-dfa-start-state (c-lambda (kont_dfa_t*) int32 "kont_dfa_start_state"))
  (define c-kont-dfa-cached-masks (c-lambda (kont_dfa_t*) unsigned-int32 "kont_dfa_cached_masks"))
  (define c-kont-dfa-vocab-size (c-lambda (kont_dfa_t*) unsigned-int32 "kont_dfa_vocab_size"))
  (define c-kont-dfa-cas-race-losses (c-lambda (kont_dfa_t*) unsigned-int32 "kont_dfa_cas_race_losses"))
  (define c-kont-dfa-set-accept (c-lambda (kont_dfa_t* int32 int32) void "kont_dfa_set_accept"))
  (define c-kont-dfa-set-trans (c-lambda (kont_dfa_t* int32 unsigned-int32 int32) void "kont_dfa_set_trans"))
  (define c-kont-dfa-set-trans-range (c-lambda (kont_dfa_t* int32 unsigned-int32 unsigned-int32 int32) void "kont_dfa_set_trans_range"))
  (define c-kont-dfa-is-accept (c-lambda (kont_dfa_t* int32) int32 "kont_dfa_is_accept"))
  (define c-kont-dfa-match-utf8 (c-lambda (kont_dfa_t* UTF-8-string) int32 "kont_dfa_match_utf8"))
  (define c-kont-dfa-step-token (c-lambda (kont_dfa_t* kont_tokenizer_t* int32 int32) int32 "kont_dfa_step_token"))
  (define c-kont-dfa-get-state-mask (c-lambda (kont_dfa_t* kont_tokenizer_t* unsigned-int32 int32) kont_bitset_t* "kont_dfa_get_state_mask"))

  (define c-kont-ring-create (c-lambda (unsigned-int32) kont_ring_t* "kont_ring_create"))
  (define c-kont-ring-destroy (c-lambda (kont_ring_t*) void "kont_ring_destroy"))
  (define c-kont-ring-enqueue (c-lambda (kont_ring_t* unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_ring_enqueue"))
  (define c-kont-ring-dequeue-checksum (c-lambda (kont_ring_t*) int64 "kont_ring_dequeue_checksum"))
  (define c-kont-ring-fence-epoch (c-lambda (kont_ring_t*) unsigned-int64 "kont_ring_fence_epoch"))
  (define c-kont-ring-current-epoch (c-lambda (kont_ring_t*) unsigned-int64 "kont_ring_current_epoch"))
  (define c-kont-ring-bench-c (c-lambda (unsigned-int32) unsigned-int64 "kont_ring_bench_c"))

  (define c-kont-verify-batch-invariance-f32 (c-lambda (unsigned-int32 unsigned-int32) int32 "kont_verify_batch_invariance_f32"))
  (define c-kont-verify-batch-gemm-invariance-f32 (c-lambda (unsigned-int32 unsigned-int32) int32 "kont_verify_batch_gemm_invariance_f32"))

  (define c-kont-bitset-create (c-lambda (unsigned-int32) kont_bitset_t* "kont_bitset_create"))
  (define c-kont-bitset-destroy (c-lambda (kont_bitset_t*) void "kont_bitset_destroy"))
  (define c-kont-bitset-clear-all (c-lambda (kont_bitset_t*) void "kont_bitset_clear_all"))
  (define c-kont-bitset-set-all (c-lambda (kont_bitset_t*) void "kont_bitset_set_all"))
  (define c-kont-bitset-allow (c-lambda (kont_bitset_t* unsigned-int32) void "kont_bitset_allow"))
  (define c-kont-bitset-ban (c-lambda (kont_bitset_t* unsigned-int32) void "kont_bitset_ban"))
  (define c-kont-bitset-intersect (c-lambda (kont_bitset_t* kont_bitset_t* kont_bitset_t*) void "kont_bitset_intersect"))
  (define c-kont-bitset-popcount (c-lambda (kont_bitset_t*) unsigned-int32 "kont_bitset_popcount"))
  (define c-kont-bitset-allows (c-lambda (kont_bitset_t* int32) int32 "kont_bitset_allows"))
  (define c-kont-bitset-apply-and-argmax-f32 (c-lambda (kont_bitset_t* scheme-object unsigned-int32) int32 "kont_bitset_argmax_f32_shim"))
  (define c-kont-bitset-bench-152k (c-lambda (unsigned-int32) unsigned-int64 "kont_bitset_bench_152k"))

  (define c-kont-radix-create (c-lambda (kont_arena_t* unsigned-int32) kont_radix_t* "kont_radix_create"))
  (define c-kont-radix-destroy (c-lambda (kont_radix_t*) void "kont_radix_destroy"))
  (define c-kont-radix-insert (c-lambda (kont_radix_t* unsigned-int64 int32 unsigned-int64) int32 "kont_radix_insert"))
  (define c-kont-radix-lookup (c-lambda (kont_radix_t* unsigned-int64 unsigned-int64) int32 "kont_radix_lookup"))
  (define c-kont-radix-pin-ttl (c-lambda (kont_radix_t* unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_radix_pin_ttl"))
  (define c-kont-radix-release (c-lambda (kont_radix_t* unsigned-int64) int32 "kont_radix_release"))
  (define c-kont-radix-evict-lru (c-lambda (kont_radix_t* unsigned-int64 unsigned-int32) unsigned-int32 "kont_radix_evict_lru"))
  (define c-kont-radix-live-entries (c-lambda (kont_radix_t*) unsigned-int32 "kont_radix_live_entries"))

  (define c-kont-plas-create (c-lambda (unsigned-int32) kont_plas_t* "kont_plas_create"))
  (define c-kont-plas-destroy (c-lambda (kont_plas_t*) void "kont_plas_destroy"))
  (define c-kont-plas-submit (c-lambda (kont_plas_t* unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_plas_submit"))
  (define c-kont-plas-step (c-lambda (kont_plas_t* unsigned-int32 int32) int32 "kont_plas_step"))
  (define c-kont-plas-last-picked-count (c-lambda (kont_plas_t*) unsigned-int32 "kont_plas_last_picked_count"))
  (define c-kont-plas-last-picked-at (c-lambda (kont_plas_t* unsigned-int32) unsigned-int32 "kont_plas_last_picked_at"))
  (define c-kont-plas-bench-vs-fifo-x100 (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_plas_bench_vs_fifo_x100")))
