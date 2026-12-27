;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Randomized Property-Based & Adversarial Verification Suite for:
;;;   - `Std.Contracts` `ShannonSourceChannelContractMixin.` POO C4 & CLOS-MOP Composition
;;;   - `SIL-0a / SIL-F0`: Shannon Source-Channel Subsumption & Degenerate `G_Shannon = 1` Roofline Refutation
;;;   - `SIL-1 / SIL-2`: Post-Shannon-Pruning Wakeup-Knee Compute Routing & Interval-Colored Ping-Pong SRAM
;;;   - `TMBP-2a / 2b`: Cumulative Six-Tier Shannon Ablation Strict Pareto Chain & Risk Conservation
;;;   - `POO-2 / POO-3`: Fail-Closed Dynamic Envelope Hot-Reload & `1/4` `LeanPoo.FFI` Selective Recertification
;;; (`t/yanxu/Runtime/edvm/edvm-shannon-channel-and-ablation-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/silicon-channel
        :tao3k/kontinuum/runtime/edvm/shannon-channel-ablation
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-shannon-channel-and-ablation-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

;; Custom user-defined silicon prototype extending `ShannonSourceChannelContractMixin.`
;; directly via `:clan/poo` C4 inheritance — zero edits to any engine code!
(.def (CustomResearchSiliconChannel. self [ShannonSourceChannelContractMixin.])
  substrate-id:           'custom-research-silicon
  interconnect-driver:    'custom-optical-staging-ring
  sram-budget-bytes:      262144
  tile-row-granularity:   16
  matrix-wakeup-overhead: 160
  vector-cost-per-row:    8
  matrix-cost-per-tile:   24
  spill-penalty-mult:     10
  channel-cost-per-byte:  6
  eps-hw-milli:           4)

(def edvm-shannon-channel-and-ablation-pbt-test
  (test-suite "Beyond-Transformer EDVM Std.Contracts Shannon Source-Channel & Cumulative Ablation PBT"

    (test-case "EdvmScopeType & Std.Contracts ShannonSourceChannelContractMixin CLOS-MOP invariants"
      (def edvm-exports (.@ (.@ Edvm core) exports))
      (def bt-exports (.@ (.@ BeyondTransformer core) exports))
      (check (element? EdvmScopeType edvm-exports) => #t)
      (check (element? BeyondTransformerScopeType bt-exports) => #t)
      (for-each
        (lambda (proto)
          (check (shannon-source-channel-contract-valid? proto) => #t)
          (check (engine-contract-admissible? proto 'pbt-audit) => #t)
          (check (and (memq 'shannon-rate-distortion-source-channel-first-law
                            (engine-capabilities proto))
                      #t) => #t))
        (list ShannonSourceChannelContractMixin.
              AppleSiliconUnifiedShannonChannelMixin.
              DiscreteGpuHbmShannonChannelMixin.
              AsymmetricCubeVectorShannonChannelMixin.
              SiliconChannelMixin.
              AppleUmaChannelProto.
              NvidiaHopperChannelProto.
              AscendDavinciChannelProto.
              EdvmShannonChannelRuntimeProto.
              CustomResearchSiliconChannel.)))

    (test-case "SIL-0a / SIL-F0 / SIL-1 / SIL-2: randomized 64-trial Shannon subsumption over degenerate Roofline across all silicon prototypes"
      (reset-shannon-channel-metrics!)
      (for-each
        (lambda (proto)
          ;; Degenerate `G_Shannon = 1` limit (`entropy-compressed == logical`, `framing == 0`) equals Roofline
          (check (.call proto shannon-subsumes-degenerate-roofline? 65536 65536 0) => #t)
          (check (.call proto shannon-source-channel-cost 65536 0) =>
                 (.call proto degenerate-roofline-channel-cost 65536))
          (let lp ((trial 0) (s 13579))
            (when (fx< trial 64)
              (let* ((s1      (%lcg-next s))
                     (s2      (%lcg-next s1))
                     (comp-b  (fx+ 4096 (fxmodulo s1 32768)))
                     (frame-b (fx+ 64 (fxmodulo s2 512)))
                     (log-b   (fx+ comp-b frame-b 4096 (fx* 2 (fxmodulo s2 65536))))
                     (rcpt    (shannon-evaluate-prototype-channel-law
                                proto log-b comp-b frame-b 1 32 4 32768 65536 16384)))
                (check (shannon-source-channel-receipt-contract-admissible? rcpt) => #t)
                (check (shannon-source-channel-receipt-breaks-roofline-ceiling? rcpt) => #t)
                (check (< (shannon-source-channel-receipt-shannon-channel-cost rcpt)
                          (shannon-source-channel-receipt-degenerate-roofline-cost rcpt)) => #t)
                (check (> (shannon-source-channel-receipt-shannon-coding-gain rcpt) 1.0) => #t)
                (check (shannon-source-channel-receipt-narrow-wave-path rcpt) => 'asymmetric-vector-or-amx)
                (check (shannon-source-channel-receipt-wide-wave-path rcpt) => 'ping-pong-matrix-or-cube)
                (check (shannon-source-channel-receipt-pingpong-zero-hbm? rcpt) => #t)
                (lp (fx+ trial 1) s2)))))
        (list AppleSiliconUnifiedShannonChannelMixin.
              DiscreteGpuHbmShannonChannelMixin.
              AsymmetricCubeVectorShannonChannelMixin.
              CustomResearchSiliconChannel.)))

    (test-case "TMBP-2a / 2b: randomized 48-trial cumulative Shannon ablation strict Pareto dominance & conformal risk conservation"
      (let lp ((trial 0) (s 24680))
        (when (fx< trial 48)
          (let* ((s1     (%lcg-next s))
                 (s2     (%lcg-next s1))
                 (agents (fx+ 2 (fxmodulo s1 6)))
                 (span   (fx+ 2 (fxmodulo s2 4)))
                 (sgpt-p (fx+ 4 (fxmodulo s1 8)))
                 (dred-p (fx+ sgpt-p 4 (fxmodulo s2 12)))
                 (tot-p  (fx+ dred-p 8 (fxmodulo s1 16)))
                 (fam    (fx+ 4 (fxmodulo s2 5)))
                 (wload  (make-shannon-ablation-workload
                           agents span tot-p sgpt-p dred-p
                           4096 2048 65536 8192
                           1500 255 720 400
                           fam 16384 72 105))
                 (rows   (shannon-evaluate-ablation-ladder wload CustomResearchSiliconChannel.)))
            (check (length rows) => 6)
            (check (shannon-ablation-strict-pareto-chain? rows 105) => #t)
            (lp (fx+ trial 1) s2))))
      ;; Conformal risk conservation (`admitted + remaining == tau_cert`) even under over-budget proposals
      (let-values (((adm rem) (shannon-conformal-risk-ledger 105 '(35 35 35 35))))
        (check adm => 105)
        (check rem => 0)
        (check (+ adm rem) => 105)))

    (test-case "POO-2 / POO-3: fail-closed dynamic envelope hot-reload & 1/4 LeanPoo.FFI selective recertification"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (shannon-verify-dynamic-envelope-isolation! 12288 96000) => #t)))))))