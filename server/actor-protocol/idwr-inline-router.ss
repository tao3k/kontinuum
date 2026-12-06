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
        :tao3k/kontinuum/profiles/inference/openjev-4b
        :tao3k/kontinuum/server/actor-protocol/cluster-request-cascade)

(export +idwr-profile-stage0-symbolic+
        +idwr-profile-spec-3b+
        +idwr-profile-openjev-4b+
        +idwr-profile-base-35b+
        +idwr-flag-audit-0ulp+
        +idwr-flag-escaped-abductive+
        +idwr-flag-clause-locked+
        +idwr-flag-replay-witness+
        idwr-policy-admitted?
        idwr-set-interact-decide!
        idwr-route-wave!
        idwr-witness-pack
        idwr-witness-unpack
        idwr-cascade-decide!)

(def +idwr-profile-stage0-symbolic+ 0)
(def +idwr-profile-spec-3b+         1)
(def +idwr-profile-openjev-4b+      2)
(def +idwr-profile-base-35b+        3)

(def +idwr-flag-audit-0ulp+         1)
(def +idwr-flag-escaped-abductive+  2)
(def +idwr-flag-clause-locked+      4)
(def +idwr-flag-replay-witness+     8)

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
