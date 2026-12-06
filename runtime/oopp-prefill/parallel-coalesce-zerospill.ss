;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Semantic POO Policy for All-Core Multi-TG Parallel
;;; Epistemic Coalescing, Zero-Spill Full-Occupancy Paired-Block Compute Tile
;;; Governance & Heterogeneous Zero-Penalty Context Ceiling Control
;;; (`REQ-EMMU-74..75`, `runtime/oopp-prefill/parallel-coalesce-zerospill.ss`).
;;;
;;; Strictly platform-agnostic & zero closed-cardinality naming:
;;;   - Completely decoupled from low-level native bridges and serving layers.
;;;   - Parameterized POO prototype slots (zero hardcoded tuning suffixes).

(import :clan/poo/object)

(export ParallelCoalescerPolicy.
        ZeroSpillPairedTilePolicy.
        ContextCeilingGovernorPolicy.
        plan-parallel-coalesce-zerospill)

(.def ParallelCoalescerPolicy.
  tg-threads: 256
  local-hist-sram-bytes: 4096
  half-core-sram-cap: 16384
  phase-topk-hist: 0
  phase-exfold-emit: 1
  phase-scatter: 2
  phase-sparse-gu: 3
  .dag-sound?:
    (lambda (pol)
      (and (< (.@ pol phase-topk-hist) (.@ pol phase-exfold-emit))
           (< (.@ pol phase-exfold-emit) (.@ pol phase-scatter))
           (< (.@ pol phase-scatter) (.@ pol phase-sparse-gu))
           (<= (.@ pol local-hist-sram-bytes) (.@ pol half-core-sram-cap))))
  .topk-grid-tgs:
    (lambda (pol batch-tokens)
      (let ((t (.@ pol tg-threads)))
        (if (<= batch-tokens 0) 0 (quotient (+ batch-tokens (- t 1)) t))))
  .scatter-grid-tgs:
    (lambda (pol batch-tokens top-k)
      (let ((t (.@ pol tg-threads))
            (pairs (* batch-tokens top-k)))
        (if (<= pairs 0) 0 (quotient (+ pairs (- t 1)) t))))
  .bypass-admitted?:
    (lambda (is-spine-protected? bypass-tau-bps surprisal-bps)
      (and (not is-spine-protected?)
           (> bypass-tau-bps 0)
           (<= bypass-tau-bps 10000)
           (< surprisal-bps bypass-tau-bps))))

(.def ZeroSpillPairedTilePolicy.
  paired-k-align: 64
  tile-cap-standard: 64
  tile-sram-bytes: 16384
  half-core-sram-cap: 16384
  accum-tiles-per-unit: 8
  max-accum-per-unit: 8
  min-full-occupancy: 1024
  .admit-zerospill?:
    (lambda (pol hidden-dim ffn-dim batch-tokens max-threads-per-tg)
      (let ((ka (.@ pol paired-k-align)))
        (and (> batch-tokens 0)
             (>= hidden-dim ka) (= (modulo hidden-dim ka) 0)
             (>= ffn-dim ka) (= (modulo ffn-dim ka) 0)
             (<= (.@ pol tile-sram-bytes) (.@ pol half-core-sram-cap))
             (<= (.@ pol accum-tiles-per-unit) (.@ pol max-accum-per-unit))
             (>= max-threads-per-tg (.@ pol min-full-occupancy))))))

(.def ContextCeilingGovernorPolicy.
  oopp-hard-floor-bps: 2500
  bps-scale: 10000
  .select-tier:
    (lambda (pol l-ctx-tokens oopp-keep-bps attn-active-bps
                 gdn-const-us attn-us-per-k-eff gpu-wall-us
                 live-avail-mib min-headroom-mib os-pressure)
      (unless (and (> l-ctx-tokens 0) (<= l-ctx-tokens 1048576)
                   (>= oopp-keep-bps (.@ pol oopp-hard-floor-bps))
                   (<= oopp-keep-bps (.@ pol bps-scale))
                   (> attn-active-bps 0) (<= attn-active-bps (.@ pol bps-scale))
                   (> gpu-wall-us 0)
                   (>= live-avail-mib min-headroom-mib))
        (error "ContextCeilingGovernorPolicy: invalid parameters or headroom breach"))
      (let* ((after-oopp (quotient (* l-ctx-tokens oopp-keep-bps) (.@ pol bps-scale)))
             (eff-kv     (quotient (* after-oopp attn-active-bps) (.@ pol bps-scale)))
             (attn-us    (quotient (* eff-kv attn-us-per-k-eff) 1024))
             (stage0-us  (+ gdn-const-us attn-us))
             (tier       (cond
                           ((or (>= os-pressure 2) (> stage0-us gpu-wall-us)) 'gpu-attn-offload)
                           ((<= (* stage0-us 4) (* gpu-wall-us 3)) 'low-power-cpu)
                           (else 'perf-cpu))))
        (.o execution-tier: tier
            eff-kv-tokens: eff-kv
            stage0-est-us: stage0-us
            zero-penalty?: (not (eq? tier 'gpu-attn-offload))))))

(def (plan-parallel-coalesce-zerospill (batch-tokens : :fixnum)
                                       (top-k : :fixnum)
                                       (hidden-dim : :fixnum)
                                       (ffn-dim : :fixnum)
                                       (max-threads-per-tg : :fixnum)
                                       (l-ctx-tokens : :fixnum)
                                       (oopp-keep-bps : :fixnum)
                                       (attn-active-bps : :fixnum)
                                       (gdn-const-us : :fixnum)
                                       (attn-us-per-k-eff : :fixnum)
                                       (gpu-wall-us : :fixnum)
                                       (live-avail-mib : :fixnum)
                                       (min-headroom-mib : :fixnum)
                                       (os-pressure : :fixnum)
                                       (coal-pol ParallelCoalescerPolicy.)
                                       (tile-pol ZeroSpillPairedTilePolicy.)
                                       (ceil-pol ContextCeilingGovernorPolicy.))
  (unless (.call ParallelCoalescerPolicy. .dag-sound? coal-pol)
    (error "plan-parallel-coalesce-zerospill: invalid 3-phase coalescer DAG"))
  (let ((zs-ok? (.call ZeroSpillPairedTilePolicy. .admit-zerospill?
                       tile-pol hidden-dim ffn-dim batch-tokens max-threads-per-tg))
        (ceil   (.call ContextCeilingGovernorPolicy. .select-tier
                       ceil-pol l-ctx-tokens oopp-keep-bps attn-active-bps
                       gdn-const-us attn-us-per-k-eff gpu-wall-us
                       live-avail-mib min-headroom-mib os-pressure)))
    (.o parallel-coalesce-topk-tgs: (.call ParallelCoalescerPolicy. .topk-grid-tgs coal-pol batch-tokens)
        parallel-coalesce-scatter-tgs: (.call ParallelCoalescerPolicy. .scatter-grid-tgs coal-pol batch-tokens top-k)
        zerospill-paired-admitted?: zs-ok?
        effective-tile-cap: (if zs-ok? (.@ tile-pol tile-cap-standard) 128)
        tile-sram-bytes: (.@ tile-pol tile-sram-bytes)
        execution-tier: (.@ ceil execution-tier)
        eff-kv-tokens: (.@ ceil eff-kv-tokens)
        stage0-est-us: (.@ ceil stage0-est-us)
        zero-penalty?: (.@ ceil zero-penalty?))))
