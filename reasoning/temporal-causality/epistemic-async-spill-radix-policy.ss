;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
;;;
;;; Constitutional Law 27 — Async Non-Blocking GPU-Zero `KONTSLB1` Spill Pipelining,
;;; Intermediate Radix-Parent Host-RAM Promotion, Linear `O(V)` `KONTGAR1` Publishing,
;;; and Real `>= 10M` (`198.8 GiB / 309.0 GiB` Hardware-Certified Flat-KV Collapse) Dual-Model Lossless Synthesis
;;; Pure Policy (`AsyncSpillRadixPolicy.`).
;;;
;;; Formally verified in:
;;;   - `AsyncKontslbSpillPipelineAndTenMillionCollapseSafety.lean`
;;;     (`AS-1a..1e`, `[RED-NEG-AS-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsAsyncKontslbSpillPipelineTenMillionSpec.lean`
;;;     (`39/39`, `92/92` Lean, `94` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`): ZERO Runtime,
;;; ZERO Metal/GPU, ZERO I/O, ZERO raw `box`, pure POO/CLOS-MOP `.defgeneric`/`.defmethod`
;;; + `trace-slot-dependencies`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-radix-batch-tenant-policy.ss")

(export
  +async-spill-default-max-inflight-host-bytes+
  (struct-out async-spill-fence-spec)
  (struct-out async-spill-admission-decision)
  (struct-out async-spill-commit-verdict)
  AsyncSpillRadixPolicy.
  async-spill-identify-non-leaf-parents
  async-spill-admit-enqueue
  async-spill-evaluate-commit-fence
  async-spill-policy-slot-dependencies)

(def +async-spill-default-max-inflight-host-bytes+ 1610612736) ;; 1.5 GiB bounded Host-RAM cap

;; ============================================================================
;; 1. Declarative Value Records (`AS-1a..1e`)
;; ============================================================================

(defstruct async-spill-fence-spec
  ((tenant-id       : :string)
   (graph-epoch     : :fixnum)
   (cone-id         : :string)
   (constituent-ids : :list)
   (tokens-sha256   : :string))
  transparent: #t
  final: #t)

(defstruct async-spill-admission-decision
  ((admitted?            : :boolean)
   (needs-drain-first?   : :boolean)
   (reason               : :symbol)
   (next-inflight-bytes  : :integer))
  transparent: #t
  final: #t)

(defstruct async-spill-commit-verdict
  ((commit-allowed? : :boolean)
   (reason          : :symbol)   ;; 'commit-allowed | 'cancel-dred-defeated | 'cancel-stale-epoch | 'reject-cross-tenant-hijack | 'reject-gpu-handle-held
   (defeated-hit-id : :t))       ;; `#f` or the first defeated constituent entity-id
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure POO Prototype (`AsyncSpillRadixPolicy. @ RadixBatchTenantPolicy.`)
;; ============================================================================

(.def (AsyncSpillRadixPolicy. @ RadixBatchTenantPolicy.)
  policy-id:                       'constitutional-law-async-kontslb-spill-radix-pipeline
  async-spill-enabled?:            #t
  forbid-gpu-handles-in-worker?:   #t
  promote-non-leaf-parents-ram?:   #t
  promote-leaf-on-ram-headroom?:   #t
  enforce-atomic-dred-fence?:      #t
  enforce-atomic-epoch-fence?:     #t
  require-drain-before-teardown?:  #t
  max-inflight-host-bytes:         +async-spill-default-max-inflight-host-bytes+
  double-check-fence-post-write?:  #t)

;; ============================================================================
;; 3. Pure Helpers & CLOS-MOP Generics (`AS-1a..1d`, `[RED-NEG-AS-1..7]`)
;; ============================================================================

(def (%first-defeated-constituent (constituent-ids : :list) (defeated-ids : :list))
  (let lp ((r constituent-ids))
    (cond
      ((null? r) #f)
      ((member (car r) defeated-ids) (car r))
      (else (lp (cdr r))))))

(def (%pair-key-member? (tid : :string) (cid : :string) (xs : :list)) => :boolean
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((and (string=? (caar r) tid) (string=? (cdar r) cid)) #t)
      (else (lp (cdr r))))))

(.defgeneric async-spill-identify-non-leaf-parents (policy schedule))
(.defgeneric async-spill-admit-enqueue
  (policy gpu-handles-held speculative-gpu-bytes
          inflight-host-bytes job-host-bytes max-inflight-host-bytes))
(.defgeneric async-spill-evaluate-commit-fence
  (policy fence cur-tenant cur-epoch defeated-ids gpu-handles-held))

(without-observation
  (lambda ()
    ;; `AS-1c`: Identify every `(tenant-id . cone-id)` in a `Radix-C4` schedule that acts
    ;; as a parent prefix for at least one later step (both Steiner roots AND intermediate
    ;; non-leaf cones like `(S1, S2)` / `(S1, S3)`!) so Host-RAM promotion guarantees
    ;; `fg_disk_b = 0` for every descendant query.
    (.defmethod (async-spill-identify-non-leaf-parents
                  (policy (prototype AsyncSpillRadixPolicy.))
                  schedule)
      (if (not (.@ policy promote-non-leaf-parents-ram?))
        '()
        (let lp ((rem (radix-batch-schedule-steps (:- schedule radix-batch-schedule))) (acc '()))
          (if (null? rem)
            (reverse acc)
            (let* ((st   (:- (car rem) radix-scheduled-step))
                   (tid  (radix-scheduled-step-tenant-id st))
                   (pcid (radix-scheduled-step-parent-prefix-cone-id st))
                   (kind (radix-scheduled-step-step-kind st))
                   (cid  (radix-scheduled-step-cone-id st))
                   (acc1 (if (and (eq? kind 'steiner-root-materialize)
                                  (not (%pair-key-member? tid cid acc)))
                           (cons (cons tid cid) acc)
                           acc))
                   (acc2 (if (and (string? pcid)
                                  (not (%pair-key-member? tid (:- pcid :string) acc1)))
                           (cons (cons tid (:- pcid :string)) acc1)
                           acc1)))
              (lp (cdr rem) acc2))))))

    ;; `AS-1a` & `[RED-NEG-AS-2/3]`: Strictly admit an async spill ONLY when the job carries
    ;; `0` live GPU handles, `speculative-gpu-bytes = 0`, and bounded Host-RAM queue capacity
    ;; is respected (`needs-drain-first? = #t` signals bounded backpressure drain).
    (.defmethod (async-spill-admit-enqueue
                  (policy (prototype AsyncSpillRadixPolicy.))
                  gpu-handles-held speculative-gpu-bytes
                  inflight-host-bytes job-host-bytes max-inflight-host-bytes)
      (let ((gh  (:- gpu-handles-held :fixnum))
            (sgb (:- speculative-gpu-bytes :integer))
            (ifb (:- inflight-host-bytes :integer))
            (jhb (:- job-host-bytes :integer))
            (eff-cap (let ((m (:- max-inflight-host-bytes :integer)))
                       (if (> m 0) m (.@ policy max-inflight-host-bytes)))))
        (cond
          ((and (.@ policy forbid-gpu-handles-in-worker?) (not (fx= gh 0)))
           (make-async-spill-admission-decision #f #f 'reject-gpu-handle-held ifb))
          ((not (= sgb 0))
           (make-async-spill-admission-decision #f #f 'reject-speculative-gpu-nonzero ifb))
          ((<= jhb 0)
           (make-async-spill-admission-decision #f #f 'reject-empty-payload ifb))
          ((> jhb eff-cap)
           (make-async-spill-admission-decision #f #f 'reject-exceeds-host-queue-cap ifb))
          ((> (+ ifb jhb) eff-cap)
           (make-async-spill-admission-decision #f #t 'backpressure-drain-required ifb))
          (else
           (make-async-spill-admission-decision
             #t #f 'admit-gpu-zero-async-spill (+ ifb jhb))))))

    ;; `AS-1b` & `[RED-NEG-AS-1/2]`: Atomic worker-side commit fence checking GPU-zero,
    ;; tenant identity, live `graph_epoch`, and zero `DRed`-defeated constituents.
    (.defmethod (async-spill-evaluate-commit-fence
                  (policy (prototype AsyncSpillRadixPolicy.))
                  fence cur-tenant cur-epoch defeated-ids gpu-handles-held)
      (let* ((fn  (:- fence async-spill-fence-spec))
             (ct  (:- cur-tenant :string))
             (ce  (:- cur-epoch :fixnum))
             (dl  (:- defeated-ids :list))
             (gh  (:- gpu-handles-held :fixnum))
             (def-hit (%first-defeated-constituent
                        (async-spill-fence-spec-constituent-ids fn) dl)))
        (cond
          ((and (.@ policy forbid-gpu-handles-in-worker?) (not (fx= gh 0)))
           (make-async-spill-commit-verdict #f 'reject-gpu-handle-held #f))
          ((not (string=? (async-spill-fence-spec-tenant-id fn) ct))
           (make-async-spill-commit-verdict #f 'reject-cross-tenant-hijack #f))
          ((and (.@ policy enforce-atomic-epoch-fence?)
                (not (fx= (async-spill-fence-spec-graph-epoch fn) ce)))
           (make-async-spill-commit-verdict #f 'cancel-stale-epoch #f))
          ((and (.@ policy enforce-atomic-dred-fence?) (string? def-hit))
           (make-async-spill-commit-verdict #f 'cancel-dred-defeated def-hit))
          (else
           (make-async-spill-commit-verdict #t 'commit-allowed #f)))))))

;; Declarative POO slot-dependency inspection (`trace-slot-dependencies`).
(def (async-spill-policy-slot-dependencies (policy : :t := AsyncSpillRadixPolicy.)) => :list
  (let-values (((_v deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy async-spill-enabled?)
                          (.@ policy forbid-gpu-handles-in-worker?)
                          (.@ policy promote-non-leaf-parents-ram?)
                          (.@ policy enforce-atomic-dred-fence?)
                          (.@ policy enforce-atomic-epoch-fence?)
                          (.@ policy require-drain-before-teardown?)
                          (.@ policy max-inflight-host-bytes)
                          (.@ policy double-check-fence-post-write?))))))
    deps))
