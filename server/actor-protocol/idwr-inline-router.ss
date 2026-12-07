;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Backbone IDWR (Inline Decision-Wave Router) Scheme Runtime & Cascade
;;; Bridge (`server/actor-protocol/idwr-inline-router.ss`, REQ-IDWR-1..5).
;;;
;;; Unifies Stage 0 (Ascent/H17/Byte-DFA/H19) -> Stage 1 (OpenJev-4B
;;; `OP_SET_INTERACT_DECIDE` + thermodynamic silicon utility + `opt_0` escape +
;;; dual-threshold hysteresis + SRFI-226 clause lock + 8 B `Audit0ULP` witness)
;;; -> Stage 2 (`3B <-> 35B` trap/graft) with zero foreign second tokenizer.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/csrc/ffi-shm
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/profiles/inference/openjev-compact
        :tao3k/kontinuum/server/actor-protocol/cluster-request-cascade
        :tao3k/kontinuum/server/actor-protocol/triple-overlap-scheduler)

(export +idwr-profile-stage0-symbolic+
        +idwr-profile-spec-3b+
        +idwr-profile-openjev-4b+
        +idwr-profile-base-35b+
        +idwr-flag-audit-0ulp+
        +idwr-flag-escaped-abductive+
        +idwr-flag-clause-locked+
        +idwr-flag-replay-witness+
        +idwr-ee-status-exit-done+
        +idwr-ee-status-continue-slice+
        +idwr-ee-status-escape-full+
        idwr-policy-admitted?
        idwr-set-interact-decide!
        idwr-route-wave!
        idwr-witness-pack
        idwr-witness-unpack
        idwr-eval-early-exit
        idwr-plan-prefetch
        idwr-build-option-tree
        idwr-eval-parasitic-halt
        idwr-eval-brier-delta-milli
        idwr-eval-top1-agree-milli
        idwr-openjev-head-open
        idwr-openjev-head-close!
        idwr-openjev-head-eval!
        idwr-metal-openjev-head-open
        idwr-metal-openjev-head-close!
        idwr-metal-openjev-head-eval!
        idwr-govern-5lane!
        idwr-fold-wv-head
        idwr-fused-gather-decide!
        idwr-cascade-decide!
        idwr-decide-triple-overlap!
        ;; Phase 11-13 EMMU Scope-Native OpenJev-4B Multi-Fork & Adaptive Compaction
        idwr-emmu-rt-open
        idwr-emmu-rt-close!
        idwr-emmu-scope-open
        idwr-emmu-scope-fork
        idwr-emmu-scope-publish!
        idwr-emmu-scope-decide!
        idwr-emmu-scope-decide-multi!
        idwr-emmu-scope-adapt-payload-plan
        idwr-emmu-scope-len
        idwr-emmu-scope-h-spine
        idwr-emmu-scope-decide-hier!
        idwr-emmu-search-step-fork!
        idwr-emmu-scope-park-cartridge!
        idwr-emmu-scope-repark-symbolic!
        idwr-emmu-scope-recall-cartridge!
        idwr-emmu-memtree-recall!
        idwr-hier-level-admitted?
        idwr-memtree-leaf-admitted?
        idwr-backtrack-budget-admitted?
        idwr-symbolic-prune-admitted?
        idwr-smp-amb-admitted?
        idwr-actor-coalesce-admitted?
        idwr-multi-oracle-consolidate-admitted?
        idwr-triplane-tx-admitted?
        idwr-residency-nested-coevo-admitted?
        idwr-sparse-pager-budget-admitted?
        idwr-process-phys-footprint-kb
        idwr-sparse-pager-open
        idwr-sparse-pager-close!
        idwr-sparse-pager-stats
        idwr-sparse-pager-prefetch!
        idwr-sparse-pager-touch-expert!
        idwr-sparse-pager-evict-cold!
        idwr-packstore-open
        idwr-packstore-close!
        idwr-emmu-scope-park-pack!
        idwr-emmu-scope-recall-pack!
        idwr-emmu-scope-pack-retract-compact!
        idwr-emmu-scope-generate-tokens!
        idwr-emmu-scope-close!)

(def +idwr-profile-stage0-symbolic+  0)
(def +idwr-profile-spec-3b+          1)
(def +idwr-profile-openjev-4b+       2)
(def +idwr-profile-base-35b+         3)

(def +idwr-flag-audit-0ulp+          1)
(def +idwr-flag-escaped-abductive+   2)
(def +idwr-flag-clause-locked+       4)
(def +idwr-flag-replay-witness+      8)

(def +idwr-ee-status-exit-done+      1)
(def +idwr-ee-status-continue-slice+ 2)
(def +idwr-ee-status-escape-full+    3)

;; REQ-IDWR-5 fail-closed admission check on a POO transport policy + observed Brier delta.
(def (idwr-policy-admitted? (policy : :t := DecisionRouterTransportPolicy.)
                            (brier-delta-milli : :fixnum := 0)) => :boolean
  (fx= (c-kont-idwr-profile-admitted
         (if (.@ policy shared-tokenizer?) 1 0)
         (:- (.@ policy extra-encoder-stacks) :fixnum)
         brier-delta-milli
         (:- (.@ policy max-brier-delta-milli) :fixnum))
       1))

;; REQ-IDWR-1: Execute permutation-equivariant `OP_SET_INTERACT_DECIDE` (0 B persistent KV,
;; 96 B <= 128 B result). Returns `(values out-probs21 out-meta3)`.
(def (idwr-set-interact-decide! opt-h-f32 wq-f32 wk-f32 wv-f32 head-w-f32
                                (head-b : :real) (num-options : :fixnum) (dim : :fixnum)
                                out-probs21: (op-opt :? :t := #f)
                                out-meta3:   (om-opt :? :t := #f))
  (let ((op (or op-opt (make-f32vector 21 0.0)))
        (om (or om-opt (make-u32vector 3 0))))
    (unless (fx= (c-kont-idwr-interact-f32 opt-h-f32 wq-f32 wk-f32 wv-f32 head-w-f32
                                           (exact->inexact head-b) num-options dim op om)
                 1)
      (error "kont_idwr_set_interact_decide_f32 failed" num-options dim))
    (values op om)))

;; REQ-IDWR-2..4: Thermodynamic utility + opt_0 escape + hysteresis + clause lock + 8 B witness.
(def (idwr-route-wave! probs21-f32 meta3-u32 fault-costs-f32 burn-costs-f32 action-profiles-u8
                       policy:           (pol : :t := DecisionRouterTransportPolicy.)
                       clause-open?:     (clause-open? : :boolean := #f)
                       cur-profile:      (cur-profile : :fixnum := +idwr-profile-spec-3b+)
                       range-offset:     (range-offset : :fixnum := 0)
                       audit-0ulp?:      (audit-0ulp? : :boolean := #t)
                       replay-mode?:     (replay-mode? : :boolean := #f)
                       recorded-witness: (rec-w 0)
                       out3:             (out3-opt :? :t := #f))
  (let ((out3 (or out3-opt (make-u64vector 3 0))))
    (unless (fx= (c-kont-idwr-route-wave
                   probs21-f32 meta3-u32 fault-costs-f32 burn-costs-f32 action-profiles-u8
                   (exact->inexact (.@ pol lambda-fault))
                   (exact->inexact (.@ pol lambda-burn))
                   (:- (.@ pol tau-escape-milli) :fixnum)
                   (:- (.@ pol tau-up-milli) :fixnum)
                   (:- (.@ pol tau-down-milli) :fixnum)
                   (if clause-open? 1 0)
                   cur-profile
                   range-offset
                   (if audit-0ulp? 1 0)
                   (if replay-mode? 1 0)
                   rec-w
                   out3)
                 1)
      (error "kont_idwr_route_wave failed" cur-profile range-offset))
    (values (:- (u64vector-ref out3 0) :fixnum)
            (:- (u64vector-ref out3 1) :fixnum)
            (u64vector-ref out3 2))))

(def (idwr-witness-pack (range-offset : :fixnum) (profile-slot : :fixnum)
                        (confidence-u8 : :fixnum) (trigger-tag : :fixnum) (flags : :fixnum))
  (c-kont-idwr-witness-pack range-offset profile-slot confidence-u8 trigger-tag flags))

(def (idwr-witness-unpack witness-u64) => :list
  (let ((out5 (make-u32vector 5 0)))
    (unless (fx= (c-kont-idwr-witness-unpack witness-u64 out5) 1)
      (error "kont_idwr_witness_unpack failed"))
    `((range-offset  . ,(:- (u32vector-ref out5 0) :fixnum))
      (profile-slot  . ,(:- (u32vector-ref out5 1) :fixnum))
      (confidence-u8 . ,(:- (u32vector-ref out5 2) :fixnum))
      (trigger-tag   . ,(:- (u32vector-ref out5 3) :fixnum))
      (flags         . ,(:- (u32vector-ref out5 4) :fixnum)))))

;; Unified 3-stage IDWR cascade entry:
;;   Stage 0: H17 SingleFlight / H19 MemoGraft (0 neural FLOPs)
;;   Stage 1: Single-backbone OpenJev-4B inline decision wave + 8 B Audit0ULP witness
;;   Stage 2: Escalated 35B abductive or specialist execution profile.
(def (idwr-cascade-decide! sf-eligible?: (sfe? : :boolean := #f)
                           sf-hit?: (sfh? : :boolean := #f)
                           memo-avail: (ma : :fixnum := 0)
                           probs21: (probs21 #f)
                           meta3: (meta3 #f)
                           fault-costs: (fc #f)
                           burn-costs: (bc #f)
                           action-profiles: (ap #f)
                           policy: (pol : :t := DecisionRouterTransportPolicy.)
                           clause-open?: (co? : :boolean := #f)
                           cur-profile: (cp : :fixnum := +idwr-profile-spec-3b+)
                           range-offset: (ro : :fixnum := 0)
                           audit-0ulp?: (a0? : :boolean := #t)
                           replay-mode?: (rm? : :boolean := #f)
                           recorded-witness: (rw 0))
  (let ((stage0 (select-cluster-cascade-stage sf-eligible?: sfe? sf-hit?: sfh? memo-avail: ma)))
    (cond
      ((or (eq? stage0 'single-flight) (eq? stage0 'memo-graft))
       (values stage0 +idwr-profile-stage0-symbolic+ 0))
      ((and probs21 meta3 fc bc ap)
       (let-values (((act prof wit)
                     (idwr-route-wave! probs21 meta3 fc bc ap
                                       policy: pol clause-open?: co?
                                       cur-profile: cp range-offset: ro
                                       audit-0ulp?: a0? replay-mode?: rm?
                                       recorded-witness: rw)))
         (values (if (fx= prof +idwr-profile-base-35b+) 'idwr-stage2-escalate 'idwr-stage1-inline)
                 prof wit)))
      (else
       (values 'local-exec cp 0)))))

;; REQ-IDWR-6: Evaluate zero-recompute split-depth early-exit probe (`kont_slice_plan_t`).
(def (idwr-eval-early-exit probs21-f32 meta3-u32
                           probe-layer:       (pl : :fixnum := 12)
                           total-layers:      (tl : :fixnum := 36)
                           policy:            (pol : :t := DecisionRouterTransportPolicy.)
                           brier-delta-milli: (bd : :fixnum := 8)) => :list
  (let ((out6 (make-u32vector 6 0)))
    (unless (fx= (c-kont-idwr-eval-early-exit
                   probs21-f32 meta3-u32 pl tl
                   (:- (.@ pol early-exit-tau-milli) :fixnum)
                   (:- (.@ pol early-exit-margin-milli) :fixnum)
                   bd out6)
                 1)
      (error "kont_idwr_eval_early_exit failed" pl tl))
    `((status         . ,(:- (u32vector-ref out6 0) :fixnum))
      (probe-layer    . ,(:- (u32vector-ref out6 1) :fixnum))
      (next-ls        . ,(:- (u32vector-ref out6 2) :fixnum))
      (next-le        . ,(:- (u32vector-ref out6 3) :fixnum))
      (layers-skipped . ,(:- (u32vector-ref out6 4) :fixnum))
      (margin-milli   . ,(:- (u32vector-ref out6 5) :fixnum)))))

;; REQ-IDWR-6: Plan bounded asynchronous E-core `F_RDADVISE` cold-expert slab prefetch.
(def (idwr-plan-prefetch probs21-f32 meta3-u32
                         stage0-short-circuit?: (s0? : :boolean := #f)
                         slab-already-warm?:    (sw? : :boolean := #f)
                         risk-score-milli:      (rk : :fixnum := 0)
                         target-profile:        (tp : :fixnum := +idwr-profile-base-35b+)
                         requested-mb:          (rmb : :fixnum := 256)
                         policy:                (pol : :t := DecisionRouterTransportPolicy.)) => :list
  (let ((out4 (make-u32vector 4 0)))
    (unless (fx= (c-kont-idwr-plan-prefetch
                   probs21-f32 meta3-u32
                   (if s0? 1 0) (if sw? 1 0)
                   rk
                   (:- (.@ pol prefetch-risk-tau-milli) :fixnum)
                   (:- (.@ pol tau-escape-milli) :fixnum)
                   tp rmb out4)
                 1)
      (error "kont_idwr_plan_prefetch failed" rk rmb))
    `((issue-prefetch? . ,(fx= (u32vector-ref out4 0) 1))
      (target-profile  . ,(:- (u32vector-ref out4 1) :fixnum))
      (prefetch-mb     . ,(:- (u32vector-ref out4 2) :fixnum))
      (reason-tag      . ,(:- (u32vector-ref out4 3) :fixnum)))))

;; Closed-loop IDWR x M8/M11 Apple Silicon Triple-Overlap wave execution:
;;   - Lane 0 (GPU/AMX): `OpenJev-4B` early-exit probe + fused `OP_SET_INTERACT_DECIDE`
;;   - Lane 1 (P-Core SPSC 16 KiB ring): next-wave candidate staging / Seqlock telemetry
;;   - Lane 2 (E-Core BG): bounded asynchronous `F_RDADVISE` cold-expert prefetch planner
(def (idwr-decide-triple-overlap! (coord : triple-overlap-coordinator)
                                  gpu-decision-thunk
                                  pcore-stage-next-fn
                                  ecore-prefetch-thunk)
  (triple-overlap-run-wave! coord gpu-decision-thunk pcore-stage-next-fn ecore-prefetch-thunk))

;; REQ-IDWR-7: Build zero-clone shared-prefix `B = K` Option-Tree (`SpecTree`, <= 64 nodes).
(def (idwr-build-option-tree opt-lens-u32 (num-options : :fixnum)) => :list
  (let ((meta5 (make-u32vector 5 0))
        (terms (make-u32vector num-options 0))
        (masks (make-u64vector 64 0)))
    (unless (fx= (c-kont-idwr-build-option-tree opt-lens-u32 num-options meta5 terms masks) 1)
      (error "kont_idwr_build_option_tree failed" num-options))
    `((num-options           . ,(:- (u32vector-ref meta5 0) :fixnum))
      (total-nodes           . ,(:- (u32vector-ref meta5 1) :fixnum))
      (max-depth             . ,(:- (u32vector-ref meta5 2) :fixnum))
      (weight-reads-per-wave . ,(:- (u32vector-ref meta5 3) :fixnum))
      (extra-prefix-kv-bytes . ,(:- (u32vector-ref meta5 4) :fixnum))
      (terminal-nodes        . ,terms)
      (ancestor-masks        . ,masks))))

;; REQ-IDWR-8: Zero-extra-backbone parasitic mid-generation `Q_halt` `<think>` cutoff probe.
(def (idwr-eval-parasitic-halt live-hidden-f32 probe-w-f32 (probe-b : :real) (dim : :fixnum)
                               tap-layer:         (tap : :fixnum := 12)
                               total-layers:      (tl : :fixnum := 36)
                               tau-halt-milli:    (th : :fixnum := 850)
                               brier-delta-milli: (bd : :fixnum := 7)) => :list
  (let ((out2 (make-u32vector 2 0)))
    (unless (fx= (c-kont-idwr-eval-parasitic-halt
                   live-hidden-f32 probe-w-f32 (exact->inexact probe-b) dim tap tl th bd out2)
                 1)
      (error "kont_idwr_eval_parasitic_halt_f32 failed" dim tap))
    `((halt-fire?      . ,(fx= (u32vector-ref out2 0) 1))
      (halt-prob-milli . ,(:- (u32vector-ref out2 1) :fixnum)))))

;; REQ-IDWR-5/8: Empirical Brier calibration delta (milli-Brier) for quantized decision heads.
(def (idwr-eval-brier-delta-milli ref-probs-f32 quant-probs-f32 labels-u32
                                  (n-samples : :fixnum) (num-options : :fixnum)) => :fixnum
  (:- (c-kont-idwr-eval-brier-delta ref-probs-f32 quant-probs-f32 labels-u32 n-samples num-options)
      :fixnum))

;; REQ-IDWR-5: Empirical top-1 argmax agreement rate (milli, [0..1000]).
(def (idwr-eval-top1-agree-milli ref-probs-f32 quant-probs-f32
                                 (n-samples : :fixnum) (num-options : :fixnum)) => :fixnum
  (:- (c-kont-idwr-eval-top1-agree ref-probs-f32 quant-probs-f32 n-samples num-options)
      :fixnum))

;; Real `decision_head.safetensors` zero-copy mmap loader + folded bilinear AMX evaluator.
(def (idwr-openjev-head-open (path : :string))
  (let ((h (c-kont-openjev-head-open path)))
    (unless h (error "kont_openjev_head_open failed" path))
    h))

(def (idwr-openjev-head-close! head)
  (when head (c-kont-openjev-head-close head))
  (void))

(def (idwr-openjev-head-eval! head question-h-f32 option-h-f32 (num-options : :fixnum)
                              temperature: (temp : :real := 1.0)
                              quant-bits:  (qbits : :fixnum := 32))
  (let ((op (make-f32vector 21 0.0))
        (om (make-u32vector 3 0)))
    (unless (fx= (c-kont-openjev-head-eval head question-h-f32 option-h-f32
                                           num-options (exact->inexact temp) qbits op om)
                 1)
      (error "kont_openjev_head_eval failed" num-options qbits))
    (values op om)))

;; Apple Silicon Metal GPU FP16 (`18.9 MB`, M_TILE=4) single-CB evaluator for real `decision_head.safetensors`.
(def (idwr-metal-openjev-head-open (path : :string))
  (let ((mh (c-kont-metal-openjev-head-open path)))
    (unless mh (error "kont_metal_openjev_head_open failed" path))
    mh))

(def (idwr-metal-openjev-head-close! mhead)
  (when mhead (c-kont-metal-openjev-head-close mhead))
  (void))

(def (idwr-metal-openjev-head-eval! mhead question-h-f32 option-h-f32 (num-options : :fixnum)
                                    temperature: (temp : :real := 1.0)
                                    bench-waves: (nwaves : :fixnum := 1))
  (let ((op (make-f32vector 21 0.0))
        (om (make-u32vector 3 0))
        (hw (make-f64vector 1 0.0)))
    (unless (fx= (c-kont-metal-openjev-head-eval mhead question-h-f32 option-h-f32
                                                 num-options (exact->inexact temp) nwaves op om hw)
                 1)
      (error "kont_metal_openjev_head_eval failed" num-options nwaves))
    (values op om (f64vector-ref hw 0))))

;; REQ-IDWR-9: Closed-loop IDWR x Phase 38/39 5-Lane Actuator Tri-Axis Governor.
;; Couples IDWR telemetry (Q_risk, C_mmap_fault, host_pressure, B=K option-tree nodes)
;; directly with `'spec-tree`, `'lookahead-ring`, and 5th-lane `'amx-pretrans` prefill chunk.
(def (idwr-govern-5lane! host-pressure:         (hp : :fixnum := 0)
                         risk-score-milli:      (rk : :fixnum := 0)
                         mmap-fault-milli:      (mf : :fixnum := 0)
                         option-tree-nodes:     (otn : :fixnum := 48)
                         stage0-short-circuit?: (s0? : :boolean := #f)
                         slab-already-warm?:    (sw? : :boolean := #f)
                         amx-lane-cap:          (ac : :fixnum := 256)
                         lookahead-mb-cap:      (lmb : :fixnum := 256)) => :list
  (let ((out5 (make-u32vector 5 0)))
    (unless (fx= (c-kont-idwr-govern-5lane
                   hp rk mf otn (if s0? 1 0) (if sw? 1 0) ac lmb out5)
                 1)
      (error "kont_idwr_govern_5lane failed" hp rk))
    `((amx-prefill-chunk . ,(:- (u32vector-ref out5 0) :fixnum))
      (spec-tree-cap     . ,(:- (u32vector-ref out5 1) :fixnum))
      (prefetch-mb       . ,(:- (u32vector-ref out5 2) :fixnum))
      (collapsed?        . ,(fx= (u32vector-ref out5 3) 1))
      (target-profile    . ,(:- (u32vector-ref out5 4) :fixnum)))))

;; REQ-IDWR-10: Exact load-time algebraic weight fold `w_v_eff = W_v^T * head_w`
;; (eliminates 100% of W_v matrix multiplies & v_buf DRAM traffic at wave time).
(def (idwr-fold-wv-head wv-f32 head-w-f32 (dim : :fixnum))
  (let ((out (make-f32vector dim 0.0)))
    (unless (fx= (c-kont-idwr-fold-wv-head wv-f32 head-w-f32 dim out) 1)
      (error "kont_idwr_fold_wv_head_f32 failed" dim))
    out))

;; REQ-IDWR-10: Zero-intermediate fused `buf_X[terminal_nodes]` gather + `w_v_eff` decision.
(def (idwr-fused-gather-decide! buf-x-f32 (batch-rows : :fixnum) terminal-nodes-u32
                                wqt-f32 wkt-f32 head-w-f32 wv-eff-f32
                                (head-b : :real) (num-options : :fixnum)
                                (dim : :fixnum) (proj-dim : :fixnum))
  (let ((op (make-f32vector 21 0.0))
        (om (make-u32vector 3 0)))
    (unless (fx= (c-kont-idwr-fused-gather-decide
                   buf-x-f32 batch-rows terminal-nodes-u32 wqt-f32 wkt-f32
                   head-w-f32 wv-eff-f32 (exact->inexact head-b)
                   num-options dim proj-dim op om)
                 1)
      (error "kont_idwr_fused_gather_decide_f32 failed" num-options dim proj-dim))
    (values op om)))

;; ============================================================================
;; Phase 11-13: EMMU Scope-Native OpenJev-4B Multi-Fork & Adaptive Compaction
;; ============================================================================

(def (%unpack-emmu-wave-stats (st9 : :f64vector)) => :list
  `((path-kind        . ,(inexact->exact (f64vector-ref st9 0)))
    (layers-ran       . ,(inexact->exact (f64vector-ref st9 1)))
    (early-exited     . ,(inexact->exact (f64vector-ref st9 2)))
    (escalated-clean  . ,(inexact->exact (f64vector-ref st9 3)))
    (ssm-clones-saved . ,(inexact->exact (f64vector-ref st9 4)))
    (ssm-bytes-saved  . ,(inexact->exact (f64vector-ref st9 5)))
    (backbone-us      . ,(f64vector-ref st9 6))
    (head-gpu-us      . ,(f64vector-ref st9 7))
    (total-us         . ,(f64vector-ref st9 8))))

(def (idwr-emmu-rt-open (gguf-path : :string) (head-path : :string)
                        backend:       (backend : :string := "metal")
                        max-ssm-slots: (max-ssm : :fixnum := 2)
                        max-batch:     (max-batch : :fixnum := 512)
                        max-seq-len:   (max-seq : :fixnum := 2048)
                        emmu-capacity: (emmu-cap : :fixnum := 16))
  (let ((rt (c-kont-idwr-emmu-rt-open gguf-path head-path backend max-ssm max-batch max-seq emmu-cap)))
    (unless rt
      (error "kont_idwr_emmu_rt_open failed" gguf-path head-path backend))
    rt))

(def (idwr-emmu-rt-close! rt)
  (c-kont-idwr-emmu-rt-close rt))

(def (idwr-emmu-scope-open rt
                           emmu-slot:     (slot : :fixnum := 0)
                           weaver-domain: (dom : :fixnum := 1)
                           max-blocks:    (max-blk : :fixnum := 128)
                           deterministic: (det? : :boolean := #f))
  (let ((sc (c-kont-idwr-emmu-scope-open rt slot dom max-blk (if det? 1 0))))
    (unless sc
      (error "kont_idwr_emmu_scope_open failed" slot dom))
    sc))

(def (idwr-emmu-scope-fork parent-scope (child-emmu-slot : :fixnum))
  (let ((sc (c-kont-idwr-emmu-scope-fork parent-scope child-emmu-slot)))
    (unless sc
      (error "kont_idwr_emmu_scope_fork failed" child-emmu-slot))
    sc))

(def (idwr-emmu-scope-publish! scope (spine-sig : :u8vector) (tokens : :s32vector) (ghost-sig : :u8vector)
                               segment-role: (role : :fixnum := 1)) => :boolean
  (fx= (c-kont-idwr-emmu-scope-publish
         scope spine-sig (u8vector-length spine-sig)
         tokens (s32vector-length tokens) ghost-sig role)
       1))

(def (idwr-emmu-scope-decide! scope (req-domain : :fixnum)
                              (q-tokens : :s32vector) (opt-tokens-flat : :s32vector)
                              (opt-lens : :u32vector) (num-options : :fixnum)
                              early-exit-layer: (eel : :fixnum := 0)
                              tau-ee-milli:     (tee : :fixnum := 850)
                              tau-margin-milli: (tmg : :fixnum := 250)
                              temperature:      (temp : :real := 1.0))
  (let ((op (make-f32vector 21 0.0))
        (om (make-u32vector 3 0))
        (st (make-f64vector 9 0.0)))
    (if (fx= (c-kont-idwr-emmu-scope-decide
               scope req-domain q-tokens (s32vector-length q-tokens)
               opt-tokens-flat opt-lens num-options eel tee tmg
               (exact->inexact temp) op om st)
             1)
      (values #t op om (%unpack-emmu-wave-stats st))
      (values #f op om '()))))

(def (idwr-emmu-scope-decide-multi! scope (req-domain : :fixnum) (n-trees : :fixnum)
                                    (q-tokens-flat : :s32vector) (q-lens : :u32vector)
                                    (opt-tokens-flat : :s32vector) (opt-lens-flat : :u32vector)
                                    (opt-counts : :u32vector)
                                    early-exit-layer: (eel : :fixnum := 0)
                                    tau-ee-milli:     (tee : :fixnum := 850)
                                    tau-margin-milli: (tmg : :fixnum := 250)
                                    temperature:      (temp : :real := 1.0))
  (let ((op (make-f32vector (fx* n-trees 21) 0.0))
        (om (make-u32vector (fx* n-trees 3) 0))
        (st (make-f64vector 9 0.0)))
    (if (fx= (c-kont-idwr-emmu-scope-decide-multi
               scope req-domain n-trees q-tokens-flat q-lens
               opt-tokens-flat opt-lens-flat opt-counts
               eel tee tmg (exact->inexact temp) op om st)
             1)
      (values #t op om (%unpack-emmu-wave-stats st))
      (values #f op om '()))))

(def (idwr-emmu-scope-adapt-payload-plan scope
                                         wave-tokens:         (wt : :fixnum := 48)
                                         host-pressure:       (hp : :fixnum := 0)
                                         verified-milestone:  (vm : :fixnum := 0)
                                         idwr-halt-confirmed: (hc : :fixnum := 0)) => :list
  (let ((o10 (make-u64vector 10 0)))
    (unless (fx= (c-kont-idwr-emmu-adapt-payload-plan scope wt hp vm hc o10) 1)
      (error "kont_idwr_emmu_adapt_payload_plan failed" wt hp))
    `((n-gdn-layers     . ,(u64vector-ref o10 0))
      (n-attn-layers    . ,(u64vector-ref o10 1))
      (gdn-active-bytes . ,(u64vector-ref o10 2))
      (attn-kv-bytes    . ,(u64vector-ref o10 3))
      (gdn-share-milli  . ,(u64vector-ref o10 4))
      (attn-share-milli . ,(u64vector-ref o10 5))
      (target-phase     . ,(u64vector-ref o10 6))
      (recommended-path . ,(u64vector-ref o10 7))
      (strat-park-now   . ,(fx= (u64vector-ref o10 8) 1))
      (symbolic-escape  . ,(fx= (u64vector-ref o10 9) 1)))))

(def (idwr-emmu-scope-len scope) => :fixnum
  (:- (c-kont-idwr-emmu-scope-len scope) :fixnum))

(def (idwr-emmu-scope-h-spine scope)
  (let ((out (make-u8vector 32 0)))
    (unless (fx= (c-kont-idwr-emmu-scope-h-spine scope out) 1)
      (error "kont_idwr_emmu_scope_h_spine failed"))
    out))

(def (idwr-emmu-scope-close! scope)
  (c-kont-idwr-emmu-scope-close scope))

;; Phase 14 (`EMMU-HDS`): Unbounded `O(log K)` Hierarchical Decision Tree Router
;; (`K = 50..4,096+` with Adaptive Beam-2 Multi-Fork + `opt_0` Escape + `REQ-IDWR-6` Early-Exit)
;; and Zero-Decode $S_K$-Equivariant Multi-Step Search Step with Tier-3 Backtracking.
(def (idwr-emmu-scope-decide-hier! scope (req-domain : :fixnum)
                                   (q-tokens : :s32vector) (opt0-tokens : :s32vector)
                                   (node-meta-u32 : :u32vector) (label-tokens-flat : :s32vector)
                                   (num-nodes : :fixnum)
                                   root-idx:             (root : :fixnum := 0)
                                   tau-escape-internal:  (tesc : :fixnum := 850)
                                   tau-beam-milli:       (tbm : :fixnum := 700)
                                   early-exit-layer:     (eel : :fixnum := 0)
                                   tau-ee-milli:         (tee : :fixnum := 750)
                                   tau-margin-milli:     (tmg : :fixnum := 250)
                                   temperature:          (temp : :real := 1.0)) => :list
  (let ((ou (make-u32vector 6 0))
        (of (make-f64vector 4 0.0)))
    (unless (fx= (c-kont-idwr-emmu-scope-decide-hier
                   scope req-domain q-tokens (s32vector-length q-tokens)
                   opt0-tokens (s32vector-length opt0-tokens)
                   node-meta-u32 label-tokens-flat num-nodes root
                   tesc tbm eel tee tmg (exact->inexact temp) ou of)
                 1)
      (error "kont_idwr_emmu_scope_decide_hier failed" num-nodes root))
    `((chosen-leaf-id  . ,(u32vector-ref ou 0))
      (escaped?        . ,(fx= (u32vector-ref ou 1) 1))
      (depth-traversed . ,(u32vector-ref ou 2))
      (nodes-expanded  . ,(u32vector-ref ou 3))
      (beam2-triggers  . ,(u32vector-ref ou 4))
      (early-exits     . ,(u32vector-ref ou 5))
      (joint-prob      . ,(f64vector-ref of 0))
      (backbone-us     . ,(f64vector-ref of 1))
      (head-gpu-us     . ,(f64vector-ref of 2))
      (total-us        . ,(f64vector-ref of 3)))))

(def (idwr-emmu-search-step-fork! parent-scope (req-domain : :fixnum) (child-emmu-slot : :fixnum)
                                  (q-tokens : :s32vector) (cand-tokens-flat : :s32vector)
                                  (cand-lens : :u32vector) (num-cands : :fixnum)
                                  (child-ghost : :u8vector)
                                  park-parent-cartridge: (cart-path : :string := "")
                                  temperature:           (temp : :real := 1.0))
  (let* ((op (make-f32vector 21 0.0))
         (om (make-u32vector 3 0))
         (st (make-f64vector 9 0.0))
         (win (c-kont-idwr-emmu-search-step-fork
                parent-scope req-domain child-emmu-slot
                q-tokens (s32vector-length q-tokens)
                cand-tokens-flat cand-lens num-cands
                child-ghost cart-path (exact->inexact temp) op om st)))
    (unless win
      (error "kont_idwr_emmu_search_step_fork failed" child-emmu-slot num-cands))
    (values win op om (%unpack-emmu-wave-stats st))))

(def (idwr-emmu-scope-park-cartridge! scope (cart-path : :string)
                                      verify-and-escape?: (ve? : :boolean := #t)) => :boolean
  (fx= (c-kont-idwr-emmu-scope-park scope cart-path (if ve? 1 0)) 1))

(def (idwr-emmu-scope-repark-symbolic! scope nvme-block-id: (bid : :fixnum := 1)) => :boolean
  (fx= (c-kont-idwr-emmu-scope-repark-sym scope bid) 1))

(def (idwr-emmu-scope-recall-cartridge! scope (req-domain : :fixnum) (cart-path : :string)) => :boolean
  (fx= (c-kont-idwr-emmu-scope-recall scope req-domain cart-path) 1))

;; Phase 15: Tenant-Isolated & DRed-Safe `EMMU-MemTree` (`O(log M)` Contextual Memory Recall)
;; and pure C11 `REQ-IDWR-11..12` formal contract predicates.
(def (idwr-emmu-memtree-recall! query-scope (req-domain : :fixnum)
                                (q-tokens : :s32vector) (opt0-absent-tokens : :s32vector)
                                (node-meta-u32 : :u32vector) (guard-u32 : :u32vector)
                                (label-tokens-flat : :s32vector) (num-nodes : :fixnum)
                                root-idx:            (root : :fixnum := 0)
                                tau-escape-internal: (tesc : :fixnum := 850)
                                tau-beam-milli:      (tbm : :fixnum := 700)
                                temperature:         (temp : :real := 1.0)) => :list
  (let ((ou (make-u32vector 7 0))
        (of (make-f64vector 4 0.0)))
    (unless (fx= (c-kont-idwr-emmu-memtree-recall
                   query-scope req-domain q-tokens (s32vector-length q-tokens)
                   opt0-absent-tokens (s32vector-length opt0-absent-tokens)
                   node-meta-u32 guard-u32 label-tokens-flat num-nodes root
                   tesc tbm (exact->inexact temp) ou of)
                 1)
      (error "kont_idwr_emmu_memtree_recall failed" req-domain num-nodes))
    `((chosen-leaf-id  . ,(u32vector-ref ou 0))
      (escaped?        . ,(fx= (u32vector-ref ou 1) 1))
      (depth-traversed . ,(u32vector-ref ou 2))
      (nodes-expanded  . ,(u32vector-ref ou 3))
      (beam2-triggers  . ,(u32vector-ref ou 4))
      (early-exits     . ,(u32vector-ref ou 5))
      (pruned-leaves   . ,(u32vector-ref ou 6))
      (joint-prob      . ,(f64vector-ref of 0))
      (backbone-us     . ,(f64vector-ref of 1))
      (head-gpu-us     . ,(f64vector-ref of 2))
      (total-us        . ,(f64vector-ref of 3)))))

(def (idwr-hier-level-admitted? (num-children : :fixnum) (depth : :fixnum)
                                (tau-esc : :fixnum) (tau-beam : :fixnum)
                                (beam-w : :fixnum) (prior-sum : :fixnum)) => :boolean
  (fx= (c-kont-idwr-hier-level-admitted num-children depth tau-esc tau-beam beam-w prior-sum) 1))

(def (idwr-memtree-leaf-admitted? (req-dom : :fixnum) (leaf-dom : :fixnum)
                                  (dred-alive : :fixnum) (spine-ok : :fixnum)) => :boolean
  (fx= (c-kont-idwr-memtree-leaf-admitted req-dom leaf-dom dred-alive spine-ok) 1))

(def (idwr-backtrack-budget-admitted? (peak-ssm : :fixnum) (max-ssm : :fixnum)
                                      (used-bt : :fixnum) (max-bt : :fixnum)
                                      (spine-ok : :fixnum)) => :boolean
  (fx= (c-kont-idwr-backtrack-budget-admitted peak-ssm max-ssm used-bt max-bt spine-ok) 1))

(def (idwr-symbolic-prune-admitted? (k-raw : :fixnum) (k-surv : :fixnum)
                                    (n-elim : :fixnum) (n-tainted : :fixnum)
                                    (forced-ok : :fixnum) (gpu-skip : :fixnum)) => :boolean
  (fx= (c-kont-idwr-symbolic-prune-admitted k-raw k-surv n-elim n-tainted forced-ok gpu-skip) 1))

(def (idwr-smp-amb-admitted? (n-workers : :fixnum) (ordered-merge : :fixnum)
                             (amb-depth : :fixnum) (live-ssm : :fixnum)
                             (max-ssm : :fixnum) (spine-ok : :fixnum)) => :boolean
  (fx= (c-kont-idwr-smp-amb-admitted n-workers ordered-merge amb-depth live-ssm max-ssm spine-ok) 1))

(def (idwr-actor-coalesce-admitted? (batch-m : :fixnum) (same-scope : :fixnum)
                                    (same-dom : :fixnum) (max-m : :fixnum)
                                    (replies : :fixnum)) => :boolean
  (fx= (c-kont-idwr-actor-coalesce-admitted batch-m same-scope same-dom max-m replies) 1))

(def (idwr-multi-oracle-consolidate-admitted? (n-oracles : :fixnum) (all-pass : :fixnum)
                                              (req-dom : :fixnum) (tgt-dom : :fixnum)
                                              (sealed : :fixnum) (atomic : :fixnum)) => :boolean
  (fx= (c-kont-idwr-consolidate-admitted n-oracles all-pass req-dom tgt-dom sealed atomic) 1))

(def (idwr-triplane-tx-admitted? (tx-committed : :fixnum) (all-oracles : :fixnum)
                                 (pack-syscalls : :fixnum) (pack-dom-ok : :fixnum)
                                 (pack-retracted : :fixnum) (files-mutated : :fixnum)
                                 (files-exact : :fixnum) (cdcl-before : :fixnum)
                                 (cdcl-after : :fixnum)) => :boolean
  (fx= (c-kont-idwr-triplane-tx-admitted tx-committed all-oracles pack-syscalls
                                         pack-dom-ok pack-retracted files-mutated
                                         files-exact cdcl-before cdcl-after)
       1))

(def (idwr-residency-nested-coevo-admitted? (metal-ws-mb : :fixnum) (os-floor-mb : :fixnum)
                                            (active-mb : :fixnum) (nested-depth : :fixnum)
                                            (sp-after : :fixnum) (files-exact : :fixnum)
                                            (files-mutated : :fixnum) (remote-iso : :fixnum)) => :boolean
  (fx= (c-kont-idwr-residency-coevo-admitted metal-ws-mb os-floor-mb active-mb
                                             nested-depth sp-after files-exact
                                             files-mutated remote-iso)
       1))

(def (idwr-sparse-pager-budget-admitted? (active-big : :fixnum)
                                         (vm-mb : :fixnum) (spine-mb : :fixnum)
                                         (hot-mb : :fixnum) (ple-mb : :fixnum)
                                         (rss-mb : :fixnum) (cap-mb : :fixnum)
                                         (reclaim-en : :fixnum)) => :boolean
  (fx= (c-kont-idwr-sparse-pager-admitted active-big vm-mb spine-mb hot-mb ple-mb rss-mb cap-mb reclaim-en) 1))

(def (idwr-process-phys-footprint-kb)
  (c-kont-idwr-phys-footprint-kb))

(def (idwr-sparse-pager-open (gguf-path : :string)
                             hot-expert-cap-mb: (hot-mb 2048)
                             ple-cap-mb: (ple-mb 256))
  (let ((p (c-kont-idwr-pager-open gguf-path hot-mb ple-mb)))
    (unless p (error "kont_idwr_sparse_pager_open failed" gguf-path))
    p))

(def (idwr-sparse-pager-close! pager)
  (when pager (c-kont-idwr-pager-close pager)))

(def (idwr-sparse-pager-stats pager)
  (let ((o (make-u64vector 10 0)))
    (unless (fx= (c-kont-idwr-pager-stats pager o) 1)
      (error "kont_idwr_sparse_pager_get_stats failed"))
    `((file-bytes            . ,(u64vector-ref o 0))
      (spine-bytes           . ,(u64vector-ref o 1))
      (expert-bytes          . ,(u64vector-ref o 2))
      (ple-bytes             . ,(u64vector-ref o 3))
      (n-tensors             . ,(u64vector-ref o 4))
      (n-expert-tensors      . ,(u64vector-ref o 5))
      (max-experts-per-layer . ,(u64vector-ref o 6))
      (prefetch-bytes-total  . ,(u64vector-ref o 7))
      (evict-bytes-total     . ,(u64vector-ref o 8))
      (phys-footprint-kb     . ,(u64vector-ref o 9)))))

(def (idwr-sparse-pager-prefetch! pager (layer-idx : :fixnum) (expert-ids : :u32vector)) => :boolean
  (fx= (c-kont-idwr-pager-prefetch pager layer-idx expert-ids (u32vector-length expert-ids)) 1))

(def (idwr-sparse-pager-touch-expert! pager (layer-idx : :fixnum) (expert-id : :fixnum))
  (let ((ou (make-u64vector 2 0)) (of (make-f64vector 1 0.0)))
    (unless (fx= (c-kont-idwr-pager-touch pager layer-idx expert-id ou of) 1)
      (error "kont_idwr_sparse_pager_touch_expert failed" layer-idx expert-id))
    `((checksum . ,(u64vector-ref ou 0))
      (bytes    . ,(u64vector-ref ou 1))
      (us       . ,(f64vector-ref of 0)))))

(def (idwr-sparse-pager-evict-cold! pager) => :boolean
  (fx= (c-kont-idwr-pager-evict-cold pager) 1))

(def (%unpack-pack-stats (o : :u64vector))
  `((generation        . ,(u64vector-ref o 0))
    (live-entries      . ,(u64vector-ref o 1))
    (retracted-entries . ,(u64vector-ref o 2))
    (dedup-hits        . ,(u64vector-ref o 3))
    (unique-blobs      . ,(u64vector-ref o 4))
    (restore-syscalls  . ,(u64vector-ref o 5))
    (dedup-saved-bytes . ,(u64vector-ref o 6))
    (unique-bytes      . ,(u64vector-ref o 7))
    (arena-used-bytes  . ,(u64vector-ref o 8))
    (total-file-bytes  . ,(u64vector-ref o 9))))

(def (idwr-packstore-open (path : :string)
                          dir-cap: (dir-cap 64)
                          blob-cap: (blob-cap 4096)
                          arena-cap-bytes: (arena-cap-bytes (* 128 1024 1024)))
  (let ((p (c-kont-idwr-pack-open path dir-cap blob-cap arena-cap-bytes)))
    (unless p (error "kont_emmu_pack_open failed" path))
    p))

(def (idwr-packstore-close! pack)
  (when pack (c-kont-idwr-pack-close pack)))

(def (idwr-emmu-scope-park-pack! scope pack verify-and-escape?: (v-esc #t))
  (let ((out10 (make-u64vector 10 0)))
    (if (fx= (c-kont-idwr-scope-park-pack scope pack (if v-esc 1 0) out10) 1)
      (%unpack-pack-stats out10)
      #f)))

(def (idwr-emmu-scope-recall-pack! scope pack (req-domain : :fixnum))
  (let ((out10 (make-u64vector 10 0)))
    (if (fx= (c-kont-idwr-scope-recall-pack scope pack req-domain out10) 1)
      (%unpack-pack-stats out10)
      #f)))

(def (idwr-emmu-scope-pack-retract-compact! scope pack (req-domain : :fixnum))
  (let ((out10 (make-u64vector 10 0)))
    (if (fx= (c-kont-idwr-scope-pack-retract-compact scope pack req-domain out10) 1)
      (%unpack-pack-stats out10)
      #f)))

(def (idwr-emmu-scope-generate-tokens! scope (req-domain : :fixnum)
                                       (prompt-tokens : :s32vector)
                                       max-new-tokens: (max-new 8)
                                       eos-token-id: (eos-id -1))
  (let* ((out (make-s32vector max-new 0))
         (n (c-kont-idwr-scope-generate-tokens
              scope req-domain prompt-tokens (s32vector-length prompt-tokens)
              max-new eos-id out)))
    (if (fx< n 0)
      #f
      (let ((res (make-s32vector n 0)))
        (let loop ((i 0))
          (when (fx< i n)
            (s32vector-set! res i (s32vector-ref out i))
            (loop (fx+ i 1))))
        res))))
