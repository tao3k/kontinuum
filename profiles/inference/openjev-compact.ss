;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-File Declarative POO Profile for Single-Backbone IDWR (`OpenJev-4B`)
;;; (`profiles/inference/openjev-compact.ss`, REQ-IDWR-1..5, ADR-0013):
;;;   - Shares 100% of Qwen4 BPE tokens and `hybrid_ssm.c` hybrid GDN + GQA
;;;     operators with `Qwen4-35B-A3B` (`0` re-tokenization,
;;;     `0` extra foreign encoder stacks).
;;;   - Unified `DecisionRouterTransportPolicy.` abstracts Phase 1 single-host
;;;     workstation co-residency (default) and Phase 2 multi-node Ensemble RPC
;;;     (`opcode 16`, deferred) behind one POO prototype.

(import (only-in :clan/poo/object .o .@)
        (only-in :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
                 make-plan-op
                 emit-plan-bytecode
                 +scratch-x+
                 +scratch-xb+
                 +scratch-none+
                 +plan-layer-per-iter+
                 +plan-op-set-interact-decide+
                 +plan-flag-audit-0ulp-ok+))

(export DecisionRouterTransportPolicy.
        EnsembleDecisionRouterPolicy.
        OpenJev4bDecisionProfile.
        OpenJev4bQ4DecisionProfile.
        OpenJev4bQ2tDecisionProfile.
        openjev-4b-decision-plan-program)

;; Unified POO deployment topology & calibration policy (Phase 1 default: single-host).
;; Phase 10 live Apple M2 Pro REQ-IDWR-5 showdown (`openjev-4b`):
;;   - `mxfp4` (4.25 bpw, 2.251 GB): 5/5 acc, 0.00 mB Brier delta (ADMITTED, 1.08x faster than q4_0)
;;   - `q4_0`  (4.50 bpw, 2.383 GB): 5/5 acc, 0.00 mB Brier baseline (ADMITTED)
;;   - `ptq1_0`(1.75 bpw, 1.157 GB): 1/5 acc, +185.58 mB Brier delta > 15 mB (REJECTED fail-closed)
(def DecisionRouterTransportPolicy.
  (.o mode:                  'single-host-unified
      openjev-quant:         'mxfp4
      shared-tokenizer?:     #t
      extra-encoder-stacks:  0
      tau-escape-milli:      550
      tau-up-milli:          750
      tau-down-milli:        550
      max-brier-delta-milli:   15
      early-exit-layer:        20
      early-exit-tau-milli:    880
      early-exit-margin-milli: 250
      prefetch-risk-tau-milli: 600
      max-prefetch-mb:         512
      lambda-fault:            1.0
      lambda-burn:             0.25))

;; Phase 2 deferred multi-node Ensemble override (swaps ONLY transport mode).
(def EnsembleDecisionRouterPolicy.
  (.o (:: @ DecisionRouterTransportPolicy.)
      mode:       'ensemble-rpc-op16
      rpc-opcode: 16))

;; Canonical single-backbone `OpenJev-4B` (hybrid GDN + GQA) POO ModelProfile.
(def OpenJev4bDecisionProfile.
  (.o profile-id:            'openjev-4b-decision
      family:                'qwen4-hybrid-decision
      state-kind:            'ssm-snapshot
      decoupled-ssm?:        #t
      ssm-slot-bytes:        4194304
      kv-block-bytes:        65536
      n-layers:              32
      hidden-dim:            2560
      set-dim:               512
      set-layers:            2
      set-heads:             8
      ffn-dim:               2048
      weight-dtype:          'mxfp4
      head-weight-dtype:     'f16
      prefix-publish-policy: 'exact-boundary
      tier3-cartridge-mode:  'none
      default-spec-window:   0
      default-prefill-chunk: 512
      tokenizer-shared:      'qwen4-bpe-shared
      max-options:           20
      option-persist-kv?:    #f
      writeback-bytes:       96
      early-exit-layer:      20
      emmu-adaptive-custody?: #t))

;; Certified `Q4_0` baseline profile (2.383 GB, 0.00 mB Brier baseline).
(def OpenJev4bQ4DecisionProfile.
  (.o (:: @ OpenJev4bDecisionProfile.)
      profile-id:   'openjev-4b-decision-q4
      weight-dtype: 'q4_0))

;; Optional low-bit `Q2T` profile — admitted ONLY when Brier delta <= 0.015 (REQ-IDWR-5).
;; Note: uncalibrated PTQ `1.75 bpw` (`PTQ1_0`) failed REQ-IDWR-5 (+185.58 mB > 15 mB).
(def OpenJev4bQ2tDecisionProfile.
  (.o (:: @ OpenJev4bDecisionProfile.)
      profile-id:   'openjev-4b-decision-q2t
      weight-dtype: 'q2t))

;; Emit a certified 0-ULP `Plan Bytecode` tail instruction for `OP_SET_INTERACT_DECIDE`.
(def (openjev-4b-decision-plan-program (num-options : :fixnum := 12)
                                       (dim : :fixnum := 256))
  (when (or (fx< num-options 2) (fx> num-options 20))
    (error "OpenJev-4B num-options out of [2, 20] bounds" num-options))
  (let ((ops (list (make-plan-op
                     +plan-op-set-interact-decide+
                     +scratch-x+
                     +scratch-none+
                     +scratch-xb+
                     +plan-flag-audit-0ulp-ok+
                     +plan-layer-per-iter+
                     num-options
                     dim))))
    (emit-plan-bytecode ops 1 'decode 1 #t 0 'qwen4-hybrid-decision 'metal)))
