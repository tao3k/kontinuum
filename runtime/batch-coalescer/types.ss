;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly)
        (only-in :clan/poo/number Integer))
(export (struct-out coalesced-batch-report)
        (struct-out radix-plas-report)
        (struct-out bitset-152k-report)
        CoalescedBatchReportType
        RadixPlasReportType
        Bitset152kReportType
        BatchCoalescerScopeType)

(defstruct coalesced-batch-report
  ((batch-size                : :fixnum)
   (tokens-generated          : :fixnum)
   (mask-compliant?           : :boolean)
   (deterministic-gemm-ok?    : :boolean)
   (safetensors-roundtrip-ok? : :boolean)
   (live-blocks-after         : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#coalesced-batch-report)

(defstruct radix-plas-report
  ((prefix-hit?         : :boolean)
   (ttl-protected?      : :boolean)
   (evicted-after-expiry : :integer)
   (plas-speedup-x100   : :integer)
   (live-blocks-after   : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#radix-plas-report)

(defstruct bitset-152k-report
  ((vocab-size         : :fixnum)
   (iters              : :fixnum)
   (us-per-step        : :flonum)
   (checksum-positive? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#bitset-152k-report)

(define-type (CoalescedBatchReportType @ Type.)
  .element?: coalesced-batch-report?)

(define-type (RadixPlasReportType @ Type.)
  .element?: radix-plas-report?)

(define-type (Bitset152kReportType @ Type.)
  .element?: bitset-152k-report?)

(define-type BatchCoalescerScopeType
  (.cc (Record run-coalesced-gemm-decode-scenario: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [CoalescedBatchReportType])]
               run-radix-ttl-and-plas-scenario: [(.cc Function. inputs: [] outputs: [RadixPlasReportType])]
               run-152k-vocab-bitset-benchmark: [(.cc Function. inputs: [] optional: [Integer] outputs: [Bitset152kReportType])]
               coalesced-batch-report-batch-size: [(.cc Function. inputs: [CoalescedBatchReportType] outputs: [Integer])]
               coalesced-batch-report-tokens-generated: [(.cc Function. inputs: [CoalescedBatchReportType] outputs: [Integer])]
               coalesced-batch-report-mask-compliant?: [(.cc Function. inputs: [CoalescedBatchReportType] outputs: [Bool])]
               coalesced-batch-report-deterministic-gemm-ok?: [(.cc Function. inputs: [CoalescedBatchReportType] outputs: [Bool])]
               coalesced-batch-report-safetensors-roundtrip-ok?: [(.cc Function. inputs: [CoalescedBatchReportType] outputs: [Bool])]
               coalesced-batch-report-live-blocks-after: [(.cc Function. inputs: [CoalescedBatchReportType] outputs: [Integer])]
               radix-plas-report-prefix-hit?: [(.cc Function. inputs: [RadixPlasReportType] outputs: [Bool])]
               radix-plas-report-ttl-protected?: [(.cc Function. inputs: [RadixPlasReportType] outputs: [Bool])]
               radix-plas-report-evicted-after-expiry: [(.cc Function. inputs: [RadixPlasReportType] outputs: [Integer])]
               radix-plas-report-plas-speedup-x100: [(.cc Function. inputs: [RadixPlasReportType] outputs: [Integer])]
               radix-plas-report-live-blocks-after: [(.cc Function. inputs: [RadixPlasReportType] outputs: [Integer])]
               bitset-152k-report-vocab-size: [(.cc Function. inputs: [Bitset152kReportType] outputs: [Integer])]
               bitset-152k-report-iters: [(.cc Function. inputs: [Bitset152kReportType] outputs: [Integer])]
               bitset-152k-report-checksum-positive?: [(.cc Function. inputs: [Bitset152kReportType] outputs: [Bool])])
       identity: 'batch-coalescer/scope
       sealed: #t))
