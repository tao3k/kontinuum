;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/test :tao3k/kontinuum/csrc/ffi)
(export metal-ticket-reuse-test)

(def metal-ticket-reuse-test
  (test-suite "Metal submission identity through Gerbil FFI"
    (test-case "a stale await cannot consume the next occupant of its slot"
      (check (c-kont-metal-available) => 1)
      (let* ((model (c-kont-model-create 1 64 4 2 128 64 4 42))
             (arena (emmu-arena-create 8 (c-kont-model-kv-block-bytes model)))
             (ctx (c-kont-metal-ctx-create model arena 1 8))
             (batch (c-kont-batch-ctx-create model 1 8))
             (mask (emmu-bitset-create 64)))
        (def (submit token)
          (let ((seq (emmu-seq-create arena 2)))
            (try
              (c-kont-batch-reset batch)
              (emmu-bitset-clear-all! mask)
              (emmu-bitset-allow! mask token)
              (check (c-kont-batch-push batch seq 0 1 mask) => 0)
              (let ((ticket (c-kont-metal-batch-submit-async ctx batch 1 1)))
                (unless ticket (error "Metal submit failed"))
                (values ticket (emmu-seq-block-at seq 0)))
              ;; Leave the GPU ticket as the only owner of this KV block.
              (finally (emmu-seq-release-all! seq)))))
        (try
          (let-values (((old old-block) (submit 11)))
            (check (c-kont-metal-batch-await ctx old batch) => 1)
            (check (emmu-slab-refcount arena old-block) => 0)
            (check (c-kont-batch-result-token batch 0) => 11)
            (let-values (((fresh block) (submit 29)))
              (check (c-kont-metal-ticket-queue fresh) => (c-kont-metal-ticket-queue old))
              (check (c-kont-metal-ticket-slot fresh) => (c-kont-metal-ticket-slot old))
              (check (c-kont-metal-ticket-epoch fresh) => (+ 1 (c-kont-metal-ticket-epoch old)))
              ;; Status observes a command without advancing FIFO retirement.
              (check (c-kont-metal-ticket-status ctx old) => 0)
              (check (and (memv (c-kont-metal-ticket-status ctx fresh) '(1 2)) #t) => #t)
              (check (emmu-slab-refcount arena block) => 1)
              (check (c-kont-batch-result-token batch 0) => -1)
              (check (c-kont-metal-batch-await ctx old batch) => 0)
              (check (c-kont-metal-ctx-inflight-slots ctx) => 1)
              (check (emmu-slab-refcount arena block) => 1)
              (check (c-kont-batch-result-token batch 0) => -1)
              (check (c-kont-metal-batch-await ctx fresh batch) => 1)
              (check (c-kont-metal-ticket-status ctx fresh) => 0)
              (check (c-kont-batch-result-token batch 0) => 29)
              (check (c-kont-metal-ctx-inflight-slots ctx) => 0)
              (check (emmu-arena-live-blocks arena) => 0)
              (check (c-kont-metal-batch-await ctx fresh batch) => 0)
              (check (c-kont-batch-result-token batch 0) => 29)))
          (finally
            (c-kont-metal-ctx-destroy ctx)
            (c-kont-batch-ctx-destroy batch)
            (emmu-bitset-destroy! mask)
            (emmu-arena-destroy! arena)
            (c-kont-model-destroy model)))))))
