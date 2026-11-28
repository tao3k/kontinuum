;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export BatchCoalescer)

(.def BatchCoalescer
  identity: 'batch-coalescer
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.continuous-batching
          kontinuum.cap.plas-scheduler
          kontinuum.cap.radix-ttl
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: BatchCoalescerScopeType
      exports:
      (.o run-coalesced-gemm-decode-scenario: impl.run-coalesced-gemm-decode-scenario
          run-radix-ttl-and-plas-scenario: impl.run-radix-ttl-and-plas-scenario
          run-152k-vocab-bitset-benchmark: impl.run-152k-vocab-bitset-benchmark
          coalesced-batch-report-batch-size: impl.coalesced-batch-report-batch-size
          coalesced-batch-report-tokens-generated: impl.coalesced-batch-report-tokens-generated
          coalesced-batch-report-mask-compliant?: impl.coalesced-batch-report-mask-compliant?
          coalesced-batch-report-deterministic-gemm-ok?: impl.coalesced-batch-report-deterministic-gemm-ok?
          coalesced-batch-report-safetensors-roundtrip-ok?: impl.coalesced-batch-report-safetensors-roundtrip-ok?
          coalesced-batch-report-live-blocks-after: impl.coalesced-batch-report-live-blocks-after
          radix-plas-report-prefix-hit?: impl.radix-plas-report-prefix-hit?
          radix-plas-report-ttl-protected?: impl.radix-plas-report-ttl-protected?
          radix-plas-report-evicted-after-expiry: impl.radix-plas-report-evicted-after-expiry
          radix-plas-report-plas-speedup-x100: impl.radix-plas-report-plas-speedup-x100
          radix-plas-report-live-blocks-after: impl.radix-plas-report-live-blocks-after
          bitset-152k-report-vocab-size: impl.bitset-152k-report-vocab-size
          bitset-152k-report-iters: impl.bitset-152k-report-iters
          bitset-152k-report-checksum-positive?: impl.bitset-152k-report-checksum-positive?))
  features: (.o))
