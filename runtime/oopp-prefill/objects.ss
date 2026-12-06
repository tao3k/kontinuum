;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone OOPP Prefill Runtime Module (`ADR-0097`: Out-of-Order
;;; Pyramidal & Phase-Disaggregated Prefill, `runtime/oopp-prefill/objects.ss`,
;;; `REQ-EMMU-48`):
;;;   - Strictly separated from `runtime/epistemic-attention/` (sequence-mixing).
;;;   - Owns OOPP out-of-order streaming chunk waves, pyramidal token retention
;;;     schedules (`pyramidal-retention-bps in [2500..10000]`), zero-rollback
;;;     read-only speculative prefix commit (`read-only-eval? => commit-len = 0`),
;;;     and open-world disjoint hybrid single-CB layer-mask planning (`0` host syncs).
;;;   - Consumes `runtime/epistemic-attention/` cleanly by `SequenceMixingLayerContract`.

(import :clan/poo/object
        (only-in :clan/poo/type Type. define-type String Bool List Symbol Object element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        (only-in "../epistemic-attention/objects.ss"
                 SequenceMixingLayerContract
                 Super32SparseAttention.
                 ChunkedWyGdnRecurrence.))

(export +oopp-prefill-contract-version+
        +oopp-prefill-max-layers+
        +oopp-prefill-default-chunk-tokens+
        (struct-out oopp-chunk-plan)
        (struct-out oopp-hybrid-schedule)
        OoppChunkPlanType
        OoppHybridScheduleType
        OoppPrefillSchedulerContract
        OoppPrefillBoundaryContract.
        OoppPrefillScheduler.
        make-oopp-prefill-scheduler
        oopp-register-layer-kind
        oopp-layer-kind-count
        plan-oopp-chunk
        slice-prompt-into-oopp-chunks
        plan-oopp-hybrid-schedule
        verify-oopp-prefill-plan!)

(def +oopp-prefill-contract-version+     1)
(def +oopp-prefill-max-layers+           64)
(def +oopp-prefill-default-chunk-tokens+ 32)

;;; Gerbil v0.19 typed final structs for OOPP out-of-order pyramidal prefill waves.
(defstruct oopp-chunk-plan
  ((wave-id                 : :fixnum)
   (phase                   : :symbol)   ;; 'oopp-prefill | 'decode | 'speculative-verify
   (arrival-priority        : :fixnum)   ;; out-of-order stream rank (higher = earlier)
   (prompt-offset           : :fixnum)
   (batch-tokens            : :fixnum)
   (chunk-tokens            : :fixnum)
   (commit-len              : :fixnum)
   (pyramidal-retention-bps : :fixnum)   ;; 2500..10000 bps (10000 = full rectangular)
   (read-only-eval?         : :boolean)
   (host-syncs              : :fixnum))
  id: tao3k/kontinuum#oopp-chunk-plan
  transparent: #t
  final: #t)

(defstruct oopp-hybrid-schedule
  ((layer-count        : :fixnum)
   (attn-mask          : :integer)
   (gdn-mask           : :integer)
   (layer-kinds        : :list)
   (fp16-xnorm-direct? : :boolean)
   (host-syncs         : :fixnum))
  id: tao3k/kontinuum#oopp-hybrid-schedule
  transparent: #t
  final: #t)

(define-type (OoppChunkPlanType @ Type.)
  .element?: oopp-chunk-plan?)

(define-type (OoppHybridScheduleType @ Type.)
  .element?: oopp-hybrid-schedule?)

(def OoppPrefillSchedulerContract
  (.cc ObjectContract.
       identity: 'kontinuum.oopp-prefill.scheduler
       responsibilities:
       (.o scheduler-id: String
           chunk-size: Integer
           pyramidal-retention-bps: Integer
           layer-kinds: (List Object)
           fp16-xnorm-direct?: Bool
           zero-host-sync?: Bool)))

;;; =========================================================================
;;; 1. OOPP Prefill Boundary Contract (Zero-Rollback Commit & Disjoint Masks)
;;; =========================================================================

(.def OoppPrefillBoundaryContract.
  contract-version: +oopp-prefill-contract-version+
  .valid-hybrid-masks?:
    (lambda (layer-count attn-mask gdn-mask)
      (and (> layer-count 0) (<= layer-count +oopp-prefill-max-layers+)
           (= (bitwise-and attn-mask gdn-mask) 0)
           (let ((valid-mask (- (arithmetic-shift 1 layer-count) 1)))
             (= (bitwise-and (bitwise-ior attn-mask gdn-mask)
                             (bitwise-not valid-mask))
                0))))
  .validate-chunk-plan!:
    (lambda (plan)
      (unless (oopp-chunk-plan? plan)
        (error "OoppPrefillBoundaryContract.: expected oopp-chunk-plan"))
      (using (p plan :- oopp-chunk-plan)
        (unless (and (>= p.prompt-offset 0)
                     (> p.batch-tokens 0)
                     (> p.chunk-tokens 0)
                     (>= p.commit-len 0)
                     (<= p.commit-len p.chunk-tokens)
                     (>= p.pyramidal-retention-bps 2500)
                     (<= p.pyramidal-retention-bps 10000)
                     (or (not p.read-only-eval?) (= p.commit-len 0))
                     (= p.host-syncs 0))
          (error "OoppPrefillBoundaryContract.: invalid oopp-chunk-plan invariants" p)))
      #t)
  .validate-hybrid-schedule!:
    (lambda (sched)
      (unless (oopp-hybrid-schedule? sched)
        (error "OoppPrefillBoundaryContract.: expected oopp-hybrid-schedule"))
      (using (s sched :- oopp-hybrid-schedule)
        (unless (and (.call OoppPrefillBoundaryContract. .valid-hybrid-masks?
                            s.layer-count s.attn-mask s.gdn-mask)
                     (= s.host-syncs 0))
          (error "OoppPrefillBoundaryContract.: invalid oopp-hybrid-schedule" s)))
      #t))

;;; =========================================================================
;;; 2. Open-World Composable OOPP Prefill Scheduler
;;; =========================================================================

(.def OoppPrefillScheduler.
  scheduler-id: "kontinuum-oopp-prefill-v1"
  chunk-size: +oopp-prefill-default-chunk-tokens+
  pyramidal-retention-bps: 10000
  layer-kinds: (list Super32SparseAttention. ChunkedWyGdnRecurrence.)
  fp16-xnorm-direct?: #t
  zero-host-sync?: #t)

(def (make-oopp-prefill-scheduler (scheduler-id : :string := "kontinuum-oopp-prefill-v1")
                                  (chunk-size : :fixnum := +oopp-prefill-default-chunk-tokens+)
                                  (pyramidal-retention-bps : :fixnum := 10000)
                                  (kinds : :list := (list Super32SparseAttention. ChunkedWyGdnRecurrence.))
                                  (fp16-xnorm-direct? : :boolean := #t))
  (unless (and (> chunk-size 0) (<= chunk-size 512)
               (>= pyramidal-retention-bps 2500) (<= pyramidal-retention-bps 10000))
    (error "Invalid OoppPrefillScheduler bounds" chunk-size pyramidal-retention-bps))
  (for-each
    (lambda (k)
      (unless (element? SequenceMixingLayerContract k)
        (error "Invalid SequenceMixingLayer prototype in OoppPrefillScheduler" k)))
    kinds)
  (let ((s (.cc OoppPrefillScheduler.
                scheduler-id: scheduler-id
                chunk-size: chunk-size
                pyramidal-retention-bps: pyramidal-retention-bps
                layer-kinds: kinds
                fp16-xnorm-direct?: fp16-xnorm-direct?
                zero-host-sync?: #t)))
    (unless (element? OoppPrefillSchedulerContract s)
      (error "Invalid OoppPrefillScheduler" s))
    s))

(def (oopp-register-layer-kind sched layer-proto)
  (unless (element? SequenceMixingLayerContract layer-proto)
    (error "Cannot register non-conforming SequenceMixingLayer" layer-proto))
  (.cc sched layer-kinds: (append (.@ sched layer-kinds) (list layer-proto))))

(def (oopp-layer-kind-count sched)
  => :fixnum
  (length (.@ sched layer-kinds)))

(def (plan-oopp-chunk (wave-id : :fixnum)
                      (phase : :symbol)
                      (arrival-priority : :fixnum)
                      (prompt-offset : :fixnum)
                      (batch-tokens : :fixnum)
                      (chunk-tokens : :fixnum)
                      (commit-len : :fixnum)
                      (pyramidal-retention-bps : :fixnum)
                      (read-only-eval? : :boolean))
  => oopp-chunk-plan
  (let ((plan (make-oopp-chunk-plan wave-id phase arrival-priority prompt-offset
                                    batch-tokens chunk-tokens commit-len
                                    pyramidal-retention-bps read-only-eval? 0)))
    (.call OoppPrefillBoundaryContract. .validate-chunk-plan! plan)
    plan))

;;; Deterministic OOPP out-of-order chunk splitter for streaming tool outputs (`8K..64K+`).
(def (slice-prompt-into-oopp-chunks sched (wave-id-base : :fixnum) (total-tokens : :fixnum)
                                    (arrival-priority : :fixnum := 0))
  => :list
  (let ((cs (.@ sched chunk-size))
        (ret (.@ sched pyramidal-retention-bps)))
    (let lp ((off 0) (wid wave-id-base) (acc '()))
      (if (>= off total-tokens)
        (reverse acc)
        (let* ((rem (- total-tokens off))
               (take (if (> rem cs) cs rem))
               (plan (plan-oopp-chunk wid 'oopp-prefill arrival-priority off
                                      take take take ret #f)))
          (lp (+ off take) (+ wid 1) (cons plan acc)))))))

(def (plan-oopp-hybrid-schedule sched
                                (layer-count : :fixnum)
                                (attn-mask : :integer)
                                (gdn-mask : :integer))
  => oopp-hybrid-schedule
  (let ((s (make-oopp-hybrid-schedule layer-count attn-mask gdn-mask
                                      (map (lambda (k) (.@ k kind)) (.@ sched layer-kinds))
                                      (.@ sched fp16-xnorm-direct?)
                                      0)))
    (.call OoppPrefillBoundaryContract. .validate-hybrid-schedule! s)
    s))

(def (verify-oopp-prefill-plan! plan-or-sched)
  (cond
   ((oopp-chunk-plan? plan-or-sched)
    (.call OoppPrefillBoundaryContract. .validate-chunk-plan! plan-or-sched))
   ((oopp-hybrid-schedule? plan-or-sched)
    (.call OoppPrefillBoundaryContract. .validate-hybrid-schedule! plan-or-sched))
   (else (error "Unknown oopp-prefill plan artifact" plan-or-sched))))
