;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export batch-coalescer-test)

(def batch-coalescer-test
  (test-suite "Runtime.batch-coalescer"
    (test-case "Coalesced Batched GEMM COW decode, 0-ULP GEMM invariance, safetensors mmap, and zero leak"
      (let* ((mod (.get Runtime batch-coalescer))
             (rep ((.get mod run-coalesced-gemm-decode-scenario) 16 4)))
        (check ((.get mod coalesced-batch-report-batch-size) rep) => 16)
        (check ((.get mod coalesced-batch-report-tokens-generated) rep) => 64)
        (check ((.get mod coalesced-batch-report-mask-compliant?) rep) => #t)
        (check ((.get mod coalesced-batch-report-deterministic-gemm-ok?) rep) => #t)
        (check ((.get mod coalesced-batch-report-safetensors-roundtrip-ok?) rep) => #t)
        (check ((.get mod coalesced-batch-report-live-blocks-after) rep) => 0)))

    (test-case "Fast-Path C11 RadixTree + Continuum TTL pinning + Autellix PLAS eliminates agent HoL blocking"
      (let* ((mod (.get Runtime batch-coalescer))
             (rep ((.get mod run-radix-ttl-and-plas-scenario))))
        (check ((.get mod radix-plas-report-prefix-hit?) rep) => #t)
        (check ((.get mod radix-plas-report-ttl-protected?) rep) => #t)
        (check ((.get mod radix-plas-report-evicted-after-expiry) rep) => 1)
        ;; Autellix PLAS must beat FIFO by > 2.00x (200) on short-agent p95 completion latency
        (check (> ((.get mod radix-plas-report-plas-speedup-x100) rep) 200) => #t)
        (check ((.get mod radix-plas-report-live-blocks-after) rep) => 0)))

    (test-case "151,936-token (Qwen2.5 vocab) XGrammar-aligned bitset masking passes with positive checksum"
      (let* ((mod (.get Runtime batch-coalescer))
             (rep ((.get mod run-152k-vocab-bitset-benchmark) 100)))
        (check ((.get mod bitset-152k-report-vocab-size) rep) => 151936)
        (check ((.get mod bitset-152k-report-iters) rep) => 100)
        (check ((.get mod bitset-152k-report-checksum-positive?) rep) => #t)))))
