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

(declare (block) (standard-bindings) (extended-bindings))

(import :clan/poo/object
        (only-in :clan/poo/type Record Exactly element?))

(export ParallelCoalescerPolicy.
        ZeroSpillPairedTilePolicy.
        ContextCeilingGovernorPolicy.
        plan-parallel-coalesce-zerospill
        parallel-coalesce-zerospill-admissible?
        ParallelCoalesceZerospillContract
        ParallelCoalesceZerospillContract.
        parallel-coalesce-zerospill-sealed?)

(def (%pow2-aligned? (v : :fixnum) (align : :fixnum)) => :boolean
  (if (fx<= align 0)
    #f
    (if (fx= (fxand align (fx- align 1)) 0)
      (fx= (fxand v (fx- align 1)) 0)
      (fx= (fxmodulo v align) 0))))

(def (%ceil-div-pos (num : :fixnum) (den : :fixnum)) => :fixnum
  (cond
   ((or (fx<= num 0) (fx<= den 0)) 0)
   ((fx= den 256) (fxarithmetic-shift-right (fx+ num 255) 8))
   (else (fxquotient (fx+ num (fx- den 1)) den))))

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
      (let ((p0 (.@ pol phase-topk-hist))
            (p1 (.@ pol phase-exfold-emit))
            (p2 (.@ pol phase-scatter))
            (p3 (.@ pol phase-sparse-gu))
            (t  (.@ pol tg-threads))
            (hs (.@ pol local-hist-sram-bytes))
            (hc (.@ pol half-core-sram-cap)))
        (and (fixnum? p0) (fixnum? p1) (fixnum? p2) (fixnum? p3)
             (fixnum? t) (fx> t 0)
             (fixnum? hs) (fixnum? hc) (fx>= hs 0)
             (fx< p0 p1)
             (fx< p1 p2)
             (fx< p2 p3)
             (fx<= hs hc))))
  .topk-grid-tgs:
    (lambda (pol batch-tokens)
      (let ((t (.@ pol tg-threads)))
        (if (or (not (fixnum? batch-tokens)) (not (fixnum? t)) (fx<= batch-tokens 0) (fx<= t 0))
          0
          (%ceil-div-pos batch-tokens t))))
  .scatter-grid-tgs:
    (lambda (pol batch-tokens top-k)
      (let ((t (.@ pol tg-threads)))
        (if (or (not (fixnum? batch-tokens)) (not (fixnum? top-k)) (not (fixnum? t))
                (fx<= batch-tokens 0) (fx<= top-k 0) (fx<= t 0))
          0
          (%ceil-div-pos (fx* batch-tokens top-k) t))))
  .bypass-admitted?:
    (lambda (is-spine-protected? bypass-tau-bps surprisal-bps)
      (and (not is-spine-protected?)
           (fixnum? bypass-tau-bps) (fixnum? surprisal-bps)
           (fx> bypass-tau-bps 0)
           (fx<= bypass-tau-bps 10000)
           (fx>= surprisal-bps 0)
           (fx< surprisal-bps bypass-tau-bps))))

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
        (and (fixnum? ka) (fx> ka 0)
             (fixnum? batch-tokens) (fx> batch-tokens 0)
             (fixnum? hidden-dim) (fx>= hidden-dim ka) (%pow2-aligned? hidden-dim ka)
             (fixnum? ffn-dim) (fx>= ffn-dim ka) (%pow2-aligned? ffn-dim ka)
             (fx<= (.@ pol tile-sram-bytes) (.@ pol half-core-sram-cap))
             (fx<= (.@ pol accum-tiles-per-unit) (.@ pol max-accum-per-unit))
             (fixnum? max-threads-per-tg) (fx>= max-threads-per-tg (.@ pol min-full-occupancy))))))

(.def ContextCeilingGovernorPolicy.
  oopp-hard-floor-bps: 2500
  bps-scale: 10000
  .select-tier:
    (lambda (pol l-ctx-tokens oopp-keep-bps attn-active-bps
                 gdn-const-us attn-us-per-k-eff gpu-wall-us
                 live-avail-mib min-headroom-mib os-pressure)
      (let ((floor-bps (.@ pol oopp-hard-floor-bps))
            (scale     (.@ pol bps-scale)))
        (unless (and (fixnum? l-ctx-tokens) (fx> l-ctx-tokens 0) (fx<= l-ctx-tokens 1048576)
                     (fixnum? scale) (fx> scale 0)
                     (fixnum? oopp-keep-bps) (fx>= oopp-keep-bps floor-bps) (fx<= oopp-keep-bps scale)
                     (fixnum? attn-active-bps) (fx> attn-active-bps 0) (fx<= attn-active-bps scale)
                     (fixnum? gdn-const-us) (fx>= gdn-const-us 0)
                     (fixnum? attn-us-per-k-eff) (fx>= attn-us-per-k-eff 0)
                     (fixnum? gpu-wall-us) (fx> gpu-wall-us 0)
                     (fixnum? live-avail-mib) (fixnum? min-headroom-mib)
                     (fx>= live-avail-mib min-headroom-mib)
                     (fixnum? os-pressure) (fx>= os-pressure 0))
          (error "ContextCeilingGovernorPolicy: invalid parameters or headroom breach"))
        (let* ((after-oopp (fxquotient (fx* l-ctx-tokens oopp-keep-bps) scale))
               (eff-kv     (fxquotient (fx* after-oopp attn-active-bps) scale))
               (attn-us    (fxarithmetic-shift-right (fx* eff-kv attn-us-per-k-eff) 10))
               (stage0-us  (fx+ gdn-const-us attn-us))
               (tier       (cond
                             ((or (fx>= os-pressure 2) (fx> stage0-us gpu-wall-us)) 'gpu-attn-offload)
                             ((fx<= (fxarithmetic-shift-left stage0-us 2) (fx* gpu-wall-us 3)) 'low-power-cpu)
                             (else 'perf-cpu))))
          (.o execution-tier: tier
              eff-kv-tokens: eff-kv
              stage0-est-us: stage0-us
              zero-penalty?: (not (eq? tier 'gpu-attn-offload)))))))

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

(def (parallel-coalesce-zerospill-admissible? batch-tokens top-k hidden-dim ffn-dim
                                              max-threads-per-tg l-ctx-tokens
                                              oopp-keep-bps attn-active-bps
                                              gdn-const-us attn-us-per-k-eff
                                              gpu-wall-us live-avail-mib
                                              min-headroom-mib os-pressure) => :boolean
  (if (and (fixnum? batch-tokens) (fx> batch-tokens 0)
           (fixnum? top-k) (fx> top-k 0)
           (.call ParallelCoalescerPolicy. .dag-sound? ParallelCoalescerPolicy.)
           (.call ZeroSpillPairedTilePolicy. .admit-zerospill?
                  ZeroSpillPairedTilePolicy. hidden-dim ffn-dim batch-tokens max-threads-per-tg)
           (fixnum? l-ctx-tokens) (fx> l-ctx-tokens 0) (fx<= l-ctx-tokens 1048576)
           (fixnum? oopp-keep-bps) (fx>= oopp-keep-bps 2500) (fx<= oopp-keep-bps 10000)
           (fixnum? attn-active-bps) (fx> attn-active-bps 0) (fx<= attn-active-bps 10000)
           (fixnum? gdn-const-us) (fx>= gdn-const-us 0)
           (fixnum? attn-us-per-k-eff) (fx>= attn-us-per-k-eff 0)
           (fixnum? gpu-wall-us) (fx> gpu-wall-us 0)
           (fixnum? live-avail-mib) (fixnum? min-headroom-mib)
           (fx>= live-avail-mib min-headroom-mib)
           (fixnum? os-pressure) (fx>= os-pressure 0))
    #t #f))

;; ============================================================================
;; Sealed POO Governance Contract
;; ============================================================================

(def ParallelCoalesceZerospillContract
  (.cc (Record authority-module: [(Exactly 'runtime/oopp-prefill/parallel-coalesce-zerospill)]
               tg-threads: [(Exactly 256)]
               paired-k-align: [(Exactly 64)]
               half-core-sram-cap: [(Exactly 16384)]
               oopp-hard-floor-bps: [(Exactly 2500)]
               bitwise-pow2-align?: [(Exactly #t)])
       identity: 'runtime/oopp-prefill/parallel-coalesce-zerospill-contract
       sealed: #t))

(.def ParallelCoalesceZerospillContract.
  authority-module: 'runtime/oopp-prefill/parallel-coalesce-zerospill
  tg-threads: 256
  paired-k-align: 64
  half-core-sram-cap: 16384
  oopp-hard-floor-bps: 2500
  bitwise-pow2-align?: #t)

(def *parallel-coalesce-zerospill-sealed*
  (begin
    (force-object ParallelCoalescerPolicy.)
    (force-object ZeroSpillPairedTilePolicy.)
    (force-object ContextCeilingGovernorPolicy.)
    (force-object ParallelCoalesceZerospillContract)
    (force-object ParallelCoalesceZerospillContract.)
    (if (and (object? ParallelCoalesceZerospillContract.)
             (element? ParallelCoalesceZerospillContract ParallelCoalesceZerospillContract.))
      #t #f)))

(def (parallel-coalesce-zerospill-sealed?) => :boolean
  *parallel-coalesce-zerospill-sealed*)
