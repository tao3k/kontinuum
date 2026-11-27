;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Direct zero-overhead Gambit-C <-> C11 FFI bindings for Kontinuum's audited
;;; native substrate (ADR-0002). Compiled via `gxc -O` into :tao3k/kontinuum/csrc/kontinuum-ffi.

(export c-kont-backend-kind
        c-kont-arena-create
        c-kont-arena-destroy
        c-kont-slab-alloc
        c-kont-slab-retain
        c-kont-slab-release
        c-kont-slab-set-tier
        c-kont-slab-get-tier
        c-kont-arena-live-blocks
        c-kont-arena-bench-cow-ops
        c-kont-ring-create
        c-kont-ring-destroy
        c-kont-ring-enqueue
        c-kont-ring-dequeue-checksum
        c-kont-ring-fence-epoch
        c-kont-ring-current-epoch
        c-kont-ring-bench-c
        c-kont-verify-batch-invariance-f32)

(extern
  c-kont-backend-kind
  c-kont-arena-create
  c-kont-arena-destroy
  c-kont-slab-alloc
  c-kont-slab-retain
  c-kont-slab-release
  c-kont-slab-set-tier
  c-kont-slab-get-tier
  c-kont-arena-live-blocks
  c-kont-arena-bench-cow-ops
  c-kont-ring-create
  c-kont-ring-destroy
  c-kont-ring-enqueue
  c-kont-ring-dequeue-checksum
  c-kont-ring-fence-epoch
  c-kont-ring-current-epoch
  c-kont-ring-bench-c
  c-kont-verify-batch-invariance-f32)

(begin-foreign
  (c-declare "#include \"kontinuum_substrate.h\"")

  (c-define-type kont_arena_t "kont_arena_t")
  (c-define-type kont_arena_t* (pointer kont_arena_t))
  (c-define-type kont_ring_t "kont_ring_t")
  (c-define-type kont_ring_t* (pointer kont_ring_t))

  (namespace ("kontinuum-native/kontinuum-ffi#"
              c-kont-backend-kind
              c-kont-arena-create
              c-kont-arena-destroy
              c-kont-slab-alloc
              c-kont-slab-retain
              c-kont-slab-release
              c-kont-slab-set-tier
              c-kont-slab-get-tier
              c-kont-arena-live-blocks
              c-kont-arena-bench-cow-ops
              c-kont-ring-create
              c-kont-ring-destroy
              c-kont-ring-enqueue
              c-kont-ring-dequeue-checksum
              c-kont-ring-fence-epoch
              c-kont-ring-current-epoch
              c-kont-ring-bench-c
              c-kont-verify-batch-invariance-f32))

  (define c-kont-backend-kind
    (c-lambda () int "kont_backend_kind"))

  (define c-kont-arena-create
    (c-lambda (unsigned-int32 unsigned-int32) kont_arena_t* "kont_arena_create"))
  (define c-kont-arena-destroy
    (c-lambda (kont_arena_t*) void "kont_arena_destroy"))
  (define c-kont-slab-alloc
    (c-lambda (kont_arena_t*) int32 "kont_slab_alloc"))
  (define c-kont-slab-retain
    (c-lambda (kont_arena_t* int32) int32 "kont_slab_retain"))
  (define c-kont-slab-release
    (c-lambda (kont_arena_t* int32) int32 "kont_slab_release"))
  (define c-kont-slab-set-tier
    (c-lambda (kont_arena_t* int32 int32) int32 "kont_slab_set_tier"))
  (define c-kont-slab-get-tier
    (c-lambda (kont_arena_t* int32) int32 "kont_slab_get_tier"))
  (define c-kont-arena-live-blocks
    (c-lambda (kont_arena_t*) unsigned-int32 "kont_arena_live_blocks"))
  (define c-kont-arena-bench-cow-ops
    (c-lambda (unsigned-int32) unsigned-int64 "kont_arena_bench_cow_ops"))

  (define c-kont-ring-create
    (c-lambda (unsigned-int32) kont_ring_t* "kont_ring_create"))
  (define c-kont-ring-destroy
    (c-lambda (kont_ring_t*) void "kont_ring_destroy"))
  (define c-kont-ring-enqueue
    (c-lambda (kont_ring_t* unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_ring_enqueue"))
  (define c-kont-ring-dequeue-checksum
    (c-lambda (kont_ring_t*) int64 "kont_ring_dequeue_checksum"))
  (define c-kont-ring-fence-epoch
    (c-lambda (kont_ring_t*) unsigned-int64 "kont_ring_fence_epoch"))
  (define c-kont-ring-current-epoch
    (c-lambda (kont_ring_t*) unsigned-int64 "kont_ring_current_epoch"))
  (define c-kont-ring-bench-c
    (c-lambda (unsigned-int32) unsigned-int64 "kont_ring_bench_c"))

  (define c-kont-verify-batch-invariance-f32
    (c-lambda (unsigned-int32 unsigned-int32) int32 "kont_verify_batch_invariance_f32")))
