;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
;;;
;;; L1 Declarative Dynamic Config (`json-proto`) & Composable POO Prototype
;;; Hierarchy for Epistemic Collapse Phase Governance, Non-Slab Query OOPP,
;;; Think->Answer Convergence Collapse, and Headroom-Safe Pre-Mount Caps.
;;;
;;; Callers specialize any knob via POO `.+` / `.mix` mixins or dynamic
;;; `current-epistemic-collapse-think-oopp-spec` parameterization without
;;; modifying pure Tier-1 `Std.Lease` algebraic laws.
;;; Strictly `PROFILES_IMPORTS_HIGHER = 0`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/lease/epistemic-collapse-think-oopp-closure)

(export
  EpistemicCollapseThinkOoppContract
  EpistemicCollapseThinkOoppSpec.
  StrictExactThinkOoppMixin.
  AggressiveThinkCollapseMixin.
  ConservativeUmaPremountMixin.
  ExtremeSpeedMoeMixin.
  validate-epistemic-collapse-think-oopp-spec!
  current-epistemic-collapse-think-oopp-spec
  with-epistemic-collapse-think-oopp-spec)

(declare (block) (standard-bindings) (extended-bindings))

(def EpistemicCollapseThinkOoppContract
  (ProtoRecord
    (list
      (list 'policy-id                     ProtoSymbol  'epistemic-collapse-think-oopp)
      (list 'allow-think-bkl               ProtoBool    #t)
      (list 'think-bkl-min-cap-pct         ProtoInteger 40)
      (list 'think-exact-min-cap-pct       ProtoInteger 75)
      (list 'short-fpv-min-batch           ProtoInteger 2)
      (list 'short-fpv-max-batch           ProtoInteger 16)
      (list 'short-fpv-min-cap-pct         ProtoInteger 75)
      (list 'short-fpv-min-live-hot-pct    ProtoInteger 75)
      (list 'short-fpv-bkl-floor-q16       ProtoInteger 39322)
      (list 'query-oopp-min-gqa-tokens     ProtoInteger 64)
      (list 'query-oopp-min-rec-tokens     ProtoInteger 128)
      (list 'think-min-floor-tokens        ProtoInteger 16)
      (list 'think-min-post-ground-tokens  ProtoInteger 6)
      (list 'think-max-budget-tokens       ProtoInteger 64)
      (list 'premount-headroom-floor-mib       ProtoInteger 4096)
      (list 'premount-slack-divisor            ProtoInteger 4)
      (list 'premount-tight-round-mib          ProtoInteger 128)
      (list 'premount-tight-max-cap            ProtoInteger 4)
      (list 'prefill-union-min-cap-pct         ProtoInteger 40)
      (list 'prefill-union-min-live-pct        ProtoInteger 35)
      (list 'fpv-tight-max-cap-pct             ProtoInteger 75)
      (list 'fpv-cold-union-cap                ProtoInteger 16)
      (list 'fpv-prefix-floor-q16              ProtoInteger 49152)
      (list 'b1-top1-protect-below-cap-pct     ProtoInteger 75)
      (list 'b1-low-res-bkl-floor-q16          ProtoInteger 42598)
      (list 'b1-single-cb-min-live-hot-pct     ProtoInteger 42)
      (list 'quiescent-free-fill-max-per-layer ProtoInteger 16)
      (list 'large-model-mmap-reserve-mib      ProtoInteger 1536))))

(def (validate-epistemic-collapse-think-oopp-spec! spec)
  (let ((bkl-min   (:- (.@ spec think-bkl-min-cap-pct) :fixnum))
        (ex-min    (:- (.@ spec think-exact-min-cap-pct) :fixnum))
        (fpv-min-b (:- (.@ spec short-fpv-min-batch) :fixnum))
        (fpv-max-b (:- (.@ spec short-fpv-max-batch) :fixnum))
        (fpv-cap   (:- (.@ spec short-fpv-min-cap-pct) :fixnum))
        (fpv-live  (:- (.@ spec short-fpv-min-live-hot-pct) :fixnum))
        (fpv-flr   (:- (.@ spec short-fpv-bkl-floor-q16) :fixnum))
        (oopp-gqa  (:- (.@ spec query-oopp-min-gqa-tokens) :fixnum))
        (oopp-rec  (:- (.@ spec query-oopp-min-rec-tokens) :fixnum))
        (th-flr    (:- (.@ spec think-min-floor-tokens) :fixnum))
        (th-pg     (:- (.@ spec think-min-post-ground-tokens) :fixnum))
        (th-max    (:- (.@ spec think-max-budget-tokens) :fixnum))
        (pm-flr    (:- (.@ spec premount-headroom-floor-mib) :fixnum))
        (pm-div    (:- (.@ spec premount-slack-divisor) :fixnum))
        (pm-tcap   (:- (.@ spec premount-tight-max-cap) :fixnum))
        (pu-cap    (:- (.@ spec prefill-union-min-cap-pct) :fixnum))
        (pu-live   (:- (.@ spec prefill-union-min-live-pct) :fixnum))
        (ft-cap    (:- (.@ spec fpv-tight-max-cap-pct) :fixnum))
        (fc-cap    (:- (.@ spec fpv-cold-union-cap) :fixnum))
        (fp-flr    (:- (.@ spec fpv-prefix-floor-q16) :fixnum))
        (t1-pct    (:- (.@ spec b1-top1-protect-below-cap-pct) :fixnum))
        (lr-flr    (:- (.@ spec b1-low-res-bkl-floor-q16) :fixnum))
        (scb-live  (:- (.@ spec b1-single-cb-min-live-hot-pct) :fixnum))
        (qf-max    (:- (.@ spec quiescent-free-fill-max-per-layer) :fixnum))
        (lm-res    (:- (.@ spec large-model-mmap-reserve-mib) :fixnum)))
    (unless (and (ect-spec-bounds-valid?
                   bkl-min ex-min fpv-min-b fpv-max-b fpv-cap fpv-live fpv-flr
                   oopp-gqa oopp-rec th-flr th-pg th-max pm-flr pm-div pm-tcap)
                 (ect-moe-fastpath-spec-bounds-valid?
                   bkl-min pu-cap pu-live ft-cap fc-cap fp-flr t1-pct lr-flr scb-live qf-max lm-res))
      (error "EpistemicCollapseThinkOoppContract violation"
             bkl-min ex-min fpv-min-b fpv-max-b fpv-cap fpv-live fpv-flr
             pu-cap pu-live ft-cap fc-cap fp-flr t1-pct lr-flr scb-live qf-max lm-res))
    spec))

(def EpistemicCollapseThinkOoppSpec.
  (let ((spec (json-proto EpistemicCollapseThinkOoppContract
                          "./specs/epistemic-collapse-think-oopp-default.json")))
    (force-object spec)
    (validate-epistemic-collapse-think-oopp-spec! spec)))

;; Composable POO Mixins for dynamic runtime specialization (`.+` / `.mix`).
(.def StrictExactThinkOoppMixin.
  allow-think-bkl: #f)

(.def AggressiveThinkCollapseMixin.
  think-min-floor-tokens:       12
  think-min-post-ground-tokens: 4
  think-max-budget-tokens:      48)

(.def ConservativeUmaPremountMixin.
  premount-headroom-floor-mib: 6144
  premount-slack-divisor:      6
  premount-tight-max-cap:      2)

(.def ExtremeSpeedMoeMixin.
  fpv-cold-union-cap:                12
  fpv-prefix-floor-q16:              45875
  b1-single-cb-min-live-hot-pct:     40
  quiescent-free-fill-max-per-layer: 48)

(def current-epistemic-collapse-think-oopp-spec
  (make-parameter EpistemicCollapseThinkOoppSpec.))

(def (with-epistemic-collapse-think-oopp-spec spec-or-mixin thunk)
  (let* ((base (current-epistemic-collapse-think-oopp-spec))
         (eff  (if (eq? spec-or-mixin base)
                 base
                 (let ((m (proto-compose spec-or-mixin base)))
                   (force-object m)
                   (validate-epistemic-collapse-think-oopp-spec! m)))))
    (parameterize ((current-epistemic-collapse-think-oopp-spec eff))
      (thunk))))
