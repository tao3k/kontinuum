;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
;;;
;;; L1 Declarative Dynamic Config (`json-proto`) & Composable POO Prototype
;;; Hierarchy partitioned into three domain-scoped POO contracts:
;;;   1. `ResidencySlabPolicyContract` (`specs/residency-slab-policy-default.json`):
;;;      UMA headroom, premount envelopes, over-RAM/near-RAM caps, reconcile & handoff.
;;;   2. `ThinkOoppPolicyContract` (`specs/think-oopp-policy-default.json`):
;;;      Epistemic Think collapse, BKL/Exact cert caps, short-FPV, query-OOPP floors.
;;;   3. `DFlashDraftPolicyContract` (`specs/dflash-draft-policy-default.json`):
;;;      DFlash block diffusion budget, FR-Spec vocab K_fr, AMX head, suffix override.
;;;
;;; Composed cleanly via `record-extend` and `proto-compose` into
;;; `EpistemicCollapseThinkOoppContract` & `EpistemicCollapseThinkOoppSpec.`
;;; without modifying pure Tier-1 `Std.Lease` algebraic laws.
;;; Strictly `PROFILES_IMPORTS_HIGHER = 0`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure)

(export
  ResidencySlabPolicyContract
  ResidencySlabPolicySpec.
  validate-residency-slab-policy-spec!
  ThinkOoppPolicyContract
  ThinkOoppPolicySpec.
  validate-think-oopp-policy-spec!
  DFlashDraftPolicyContract
  DFlashDraftPolicySpec.
  validate-dflash-draft-policy-spec!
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

;; ── Domain 1: Residency, Slab Premount, Over-RAM & Reconcile Envelope ──
(def ResidencySlabPolicyContract
  (ProtoRecord
    (list
      (list 'premount-headroom-floor-mib             ProtoInteger 4096)
      (list 'premount-slack-divisor                  ProtoInteger 4)
      (list 'premount-tight-round-mib                ProtoInteger 128)
      (list 'premount-tight-max-cap                  ProtoInteger 4)
      (list 'prefill-union-min-cap-pct               ProtoInteger 35)
      (list 'prefill-union-min-live-pct              ProtoInteger 30)
      (list 'fpv-tight-max-cap-pct                   ProtoInteger 75)
      (list 'fpv-cold-union-cap                      ProtoInteger 16)
      (list 'fpv-prefix-floor-q16                    ProtoInteger 49152)
      (list 'b1-top1-protect-below-cap-pct           ProtoInteger 75)
      (list 'b1-low-res-bkl-floor-q16                ProtoInteger 42598)
      (list 'b1-single-cb-min-live-hot-pct           ProtoInteger 35)
      (list 'quiescent-free-fill-max-per-layer       ProtoInteger 28)
      (list 'large-model-mmap-reserve-mib            ProtoInteger 1536)
      (list 'quiescent-free-fill-headroom-floor-mib  ProtoInteger 1536)
      (list 'mode-b-widen-roi-tier1                  ProtoInteger 2)
      (list 'mode-b-widen-roi-tier2                  ProtoInteger 5)
      (list 'mode-b-max-span-layers                  ProtoInteger 10)
      (list 'over-ram-cold-evict-min-pct             ProtoInteger 55)
      (list 'over-ram-mmap-reserve-mib               ProtoInteger 3584)
      (list 'premount-full-envelope-fill-cap         ProtoInteger 56)
      (list 'sediment-persist-topk-per-layer         ProtoInteger 64)
      (list 'over-ram-max-cap-pct                    ProtoInteger 40)
      (list 'near-ram-max-cap-pct                    ProtoInteger 72)
      (list 'over-ram-premount-max-cap               ProtoInteger 16)
      (list 'active-wave-free-fill-per-layer         ProtoInteger 4)
      (list 'rebalance-cooldown-turns                ProtoInteger 4)
      (list 'refine-cooldown-turns                   ProtoInteger 4)
      (list 'premount-reclaim-pressure-floor         ProtoInteger 4)
      (list 'inram-premount-headroom-floor-mib       ProtoInteger 2560)
      (list 'inram-premount-slack-divisor            ProtoInteger 2)
      (list 'reconcile-sync-bind-max-per-layer       ProtoInteger 4)
      (list 'over-ram-reconcile-sync-bind-max-per-layer ProtoInteger 2)
      (list 'reconcile-advise-max-per-layer          ProtoInteger 2)
      (list 'over-ram-reconcile-advise-max-per-layer ProtoInteger 0)
      (list 'over-ram-scheduled-advise-max-per-layer ProtoInteger 0)
      (list 'moe-cold-probe-batch-cap                ProtoInteger 4)
      (list 'prefill-active-free-fill-max-per-layer  ProtoInteger 12)
      (list 'prefill-handoff-free-fill-max-per-layer ProtoInteger 48)
      (list 'over-ram-prefill-handoff-max-per-layer  ProtoInteger 2)
      (list 'prefill-handoff-reserve-slots           ProtoInteger 4)
      (list 'in-ram-shared-chunk-max-pct             ProtoInteger 62)
      (list 'split-ind-max-layer-misses              ProtoInteger 4))))

;; ── Domain 2: Epistemic Think Collapse, Short-FPV & Query-OOPP Policy ──
(def ThinkOoppPolicyContract
  (ProtoRecord
    (list
      (list 'policy-id                     ProtoSymbol  'epistemic-collapse-think-oopp)
      (list 'allow-think-bkl               ProtoBool    #t)
      (list 'think-bkl-min-cap-pct         ProtoInteger 36)
      (list 'think-exact-min-cap-pct       ProtoInteger 75)
      (list 'short-fpv-min-batch           ProtoInteger 2)
      (list 'short-fpv-max-batch           ProtoInteger 16)
      (list 'short-fpv-min-cap-pct         ProtoInteger 60)
      (list 'short-fpv-min-live-hot-pct    ProtoInteger 55)
      (list 'short-fpv-bkl-floor-q16       ProtoInteger 39322)
      (list 'query-oopp-min-gqa-tokens     ProtoInteger 64)
      (list 'query-oopp-min-rec-tokens     ProtoInteger 128)
      (list 'think-min-floor-tokens        ProtoInteger 16)
      (list 'think-min-post-ground-tokens  ProtoInteger 6)
      (list 'think-max-budget-tokens       ProtoInteger 64)
      (list 'bkl-shannon-k-min             ProtoInteger 2))))

;; ── Domain 3: DFlash Block-Diffusion Drafting & FR-Spec Policy ──
(def DFlashDraftPolicyContract
  (ProtoRecord
    (list
      (list 'dflash-auto-discover          ProtoBool    #t)
      (list 'dflash-max-ram-mib            ProtoInteger 512)
      (list 'dflash-block-size             ProtoInteger 16)
      (list 'dflash-verify-cap             ProtoInteger 16)
      (list 'dflash-frspec-k               ProtoInteger 88064)
      (list 'dflash-draft-frspec-k         ProtoInteger 65536)
      (list 'dflash-max-obs-frac-pct       ProtoInteger 60)
      (list 'dflash-use-full-vocab-amx     ProtoBool    #f)
      (list 'dflash-suffix-override-min-len ProtoInteger 6)
      (list 'dflash-allow-moe-branch       ProtoBool    #t))))

(def EpistemicCollapseThinkOoppContract
  (record-extend
    (record-extend ResidencySlabPolicyContract ThinkOoppPolicyContract)
    DFlashDraftPolicyContract))

(def (validate-residency-slab-policy-spec! spec)
  (let ((pm-flr   (:- (.@ spec premount-headroom-floor-mib) :fixnum))
        (pm-div   (:- (.@ spec premount-slack-divisor) :fixnum))
        (or-cap   (:- (.@ spec over-ram-max-cap-pct) :fixnum))
        (nr-cap   (:- (.@ spec near-ram-max-cap-pct) :fixnum))
        (aw-fill  (:- (.@ spec active-wave-free-fill-per-layer) :fixnum))
        (rb-cd    (:- (.@ spec rebalance-cooldown-turns) :fixnum))
        (rf-cd    (:- (.@ spec refine-cooldown-turns) :fixnum))
        (pr-flr   (:- (.@ spec premount-reclaim-pressure-floor) :fixnum))
        (ir-flr   (:- (.@ spec inram-premount-headroom-floor-mib) :fixnum))
        (ir-div   (:- (.@ spec inram-premount-slack-divisor) :fixnum))
        (rs-in    (:- (.@ spec reconcile-sync-bind-max-per-layer) :fixnum))
        (rs-or    (:- (.@ spec over-ram-reconcile-sync-bind-max-per-layer) :fixnum))
        (ra-in    (:- (.@ spec reconcile-advise-max-per-layer) :fixnum))
        (ra-or    (:- (.@ spec over-ram-reconcile-advise-max-per-layer) :fixnum))
        (sa-or    (:- (.@ spec over-ram-scheduled-advise-max-per-layer) :fixnum))
        (mc-pb    (:- (.@ spec moe-cold-probe-batch-cap) :fixnum))
        (pf-af    (:- (.@ spec prefill-active-free-fill-max-per-layer) :fixnum))
        (pf-hf    (:- (.@ spec prefill-handoff-free-fill-max-per-layer) :fixnum))
        (or-hf    (:- (.@ spec over-ram-prefill-handoff-max-per-layer) :fixnum))
        (pf-rs    (:- (.@ spec prefill-handoff-reserve-slots) :fixnum))
        (ir-sc    (:- (.@ spec in-ram-shared-chunk-max-pct) :fixnum))
        (si-mm    (:- (.@ spec split-ind-max-layer-misses) :fixnum)))
    (unless (and (fx>= aw-fill 1) (fx<= aw-fill 8)
                 (fx>= rb-cd 2) (fx<= rb-cd 32)
                 (fx>= rf-cd 2) (fx<= rf-cd 32)
                 (fx>= pr-flr 1) (fx<= pr-flr 16)
                 (fx>= ir-flr 512) (fx<= ir-flr pm-flr)
                 (fx>= ir-div 1) (fx<= ir-div pm-div)
                 (fx>= rs-or 1) (fx<= rs-or rs-in) (fx<= rs-in 32)
                 (fx>= ra-or 0) (fx<= ra-or ra-in) (fx<= ra-in rs-in)
                 (fx>= sa-or 0) (fx<= sa-or 8)
                 (fx>= mc-pb 2) (fx<= mc-pb 8)
                 (fx>= pf-af 2) (fx<= pf-af 32)
                 (fx>= pf-hf 4) (fx<= pf-hf 96)
                 (fx>= or-hf 0) (fx<= or-hf pf-hf)
                 (fx>= pf-rs 0) (fx<= pf-rs 16)
                 (fx>= ir-sc 0) (fx<= ir-sc 65)
                 (fx>= si-mm 1) (fx<= si-mm 6)
                 (fx>= nr-cap or-cap) (fx<= nr-cap 85))
      (error "ResidencySlabPolicyContract violation"
             pm-flr pm-div or-cap nr-cap aw-fill rb-cd rf-cd pr-flr ir-flr ir-div
             rs-in rs-or ra-in ra-or sa-or mc-pb pf-af pf-hf or-hf pf-rs ir-sc si-mm))
    spec))

(def (validate-think-oopp-policy-spec! spec)
  (let ((bkl-min  (:- (.@ spec think-bkl-min-cap-pct) :fixnum))
        (ex-min   (:- (.@ spec think-exact-min-cap-pct) :fixnum))
        (oopp-gqa (:- (.@ spec query-oopp-min-gqa-tokens) :fixnum))
        (oopp-rec (:- (.@ spec query-oopp-min-rec-tokens) :fixnum))
        (th-flr   (:- (.@ spec think-min-floor-tokens) :fixnum))
        (th-pg    (:- (.@ spec think-min-post-ground-tokens) :fixnum))
        (th-max   (:- (.@ spec think-max-budget-tokens) :fixnum))
        (sh-km    (:- (.@ spec bkl-shannon-k-min) :fixnum)))
    (unless (and (fx>= bkl-min 25) (fx<= bkl-min ex-min) (fx<= ex-min 100)
                 (fx>= oopp-gqa 32) (fx<= oopp-gqa oopp-rec)
                 (fx>= th-flr 4) (fx<= th-flr th-max) (fx>= th-pg 1)
                 (fx>= sh-km 1) (fx<= sh-km 4))
      (error "ThinkOoppPolicyContract violation"
             bkl-min ex-min oopp-gqa oopp-rec th-flr th-pg th-max sh-km))
    spec))

(def (validate-dflash-draft-policy-spec! spec)
  (let ((df-ram  (:- (.@ spec dflash-max-ram-mib) :fixnum))
        (df-blk  (:- (.@ spec dflash-block-size) :fixnum))
        (df-vcap (:- (.@ spec dflash-verify-cap) :fixnum))
        (df-kfr  (:- (.@ spec dflash-frspec-k) :fixnum))
        (df-kdrf (:- (.@ spec dflash-draft-frspec-k) :fixnum))
        (df-ofp  (:- (.@ spec dflash-max-obs-frac-pct) :fixnum))
        (df-smin (:- (.@ spec dflash-suffix-override-min-len) :fixnum)))
    (unless (and (fx>= df-ram 64) (fx<= df-ram 768)
                 (or (fx= df-blk 4) (fx= df-blk 8) (fx= df-blk 16))
                 (fx>= df-vcap 4) (fx<= df-vcap 16)
                 (fx>= df-kfr 256) (fx<= df-kfr 131072) (fx= (fxmodulo df-kfr 64) 0)
                 (fx>= df-kdrf 16384) (fx<= df-kdrf 65536) (fx= (fxmodulo df-kdrf 64) 0)
                 (fx>= df-ofp 5) (fx<= df-ofp 80)
                 (fx>= df-smin 2) (fx<= df-smin 16))
      (error "DFlashDraftPolicyContract violation"
             df-ram df-blk df-vcap df-kfr df-kdrf df-ofp df-smin))
    spec))

(def (validate-epistemic-collapse-think-oopp-spec! spec)
  (validate-residency-slab-policy-spec! spec)
  (validate-think-oopp-policy-spec! spec)
  (validate-dflash-draft-policy-spec! spec)
  (let ((bkl-min   (:- (.@ spec think-bkl-min-cap-pct) :fixnum))
        (ex-min    (:- (.@ spec think-exact-min-cap-pct) :fixnum))
        (fpv-min-b (:- (.@ spec short-fpv-min-batch) :fixnum))
        (fpv-max-b (:- (.@ spec short-fpv-max-batch) :fixnum))
        (fpv-cap   (:- (.@ spec short-fpv-min-cap-pct) :fixnum))
        (fpv-live  (:- (.@ spec short-fpv-min-live-hot-pct) :fixnum))
        (fpv-flr   (:- (.@ spec short-fpv-bkl-floor-q16) :fixnum))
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
        (lm-res    (:- (.@ spec large-model-mmap-reserve-mib) :fixnum))
        (qf-flr    (:- (.@ spec quiescent-free-fill-headroom-floor-mib) :fixnum))
        (mb-t1     (:- (.@ spec mode-b-widen-roi-tier1) :fixnum))
        (mb-t2     (:- (.@ spec mode-b-widen-roi-tier2) :fixnum))
        (mb-max    (:- (.@ spec mode-b-max-span-layers) :fixnum))
        (or-evict  (:- (.@ spec over-ram-cold-evict-min-pct) :fixnum))
        (or-res    (:- (.@ spec over-ram-mmap-reserve-mib) :fixnum))
        (pm-full   (:- (.@ spec premount-full-envelope-fill-cap) :fixnum))
        (sed-tk    (:- (.@ spec sediment-persist-topk-per-layer) :fixnum))
        (or-cap    (:- (.@ spec over-ram-max-cap-pct) :fixnum))
        (or-pm     (:- (.@ spec over-ram-premount-max-cap) :fixnum)))
    (unless (slab-residency-single-cb-bounds-valid?
              bkl-min fpv-min-b fpv-max-b fpv-cap fpv-live fpv-flr
              pm-flr pm-div pm-tcap pu-cap pu-live ft-cap fc-cap fp-flr
              t1-pct lr-flr scb-live qf-max lm-res qf-flr mb-t1 mb-t2 mb-max or-evict or-res
              pm-full sed-tk or-cap or-pm)
      (error "EpistemicCollapseThinkOoppContract cross-domain violation"
             bkl-min ex-min fpv-min-b fpv-max-b fpv-cap fpv-live fpv-flr
             pu-cap pu-live ft-cap fc-cap fp-flr t1-pct lr-flr scb-live qf-max lm-res
             qf-flr mb-t1 mb-t2 mb-max or-evict or-res pm-full sed-tk or-cap or-pm))
    spec))

(def ResidencySlabPolicySpec.
  (let ((spec (json-proto ResidencySlabPolicyContract
                          "./specs/residency-slab-policy-default.json")))
    (force-object spec)
    (validate-residency-slab-policy-spec! spec)))

(def ThinkOoppPolicySpec.
  (let ((spec (json-proto ThinkOoppPolicyContract
                          "./specs/think-oopp-policy-default.json")))
    (force-object spec)
    (validate-think-oopp-policy-spec! spec)))

(def DFlashDraftPolicySpec.
  (let ((spec (json-proto DFlashDraftPolicyContract
                          "./specs/dflash-draft-policy-default.json")))
    (force-object spec)
    (validate-dflash-draft-policy-spec! spec)))

(def EpistemicCollapseThinkOoppSpec.
  (let ((spec (proto-compose
                DFlashDraftPolicySpec.
                (proto-compose ThinkOoppPolicySpec. ResidencySlabPolicySpec.))))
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
  fpv-cold-union-cap:                     12
  fpv-prefix-floor-q16:                   45875
  b1-single-cb-min-live-hot-pct:          40
  quiescent-free-fill-max-per-layer:      48
  quiescent-free-fill-headroom-floor-mib: 1280
  mode-b-widen-roi-tier1:                 1
  mode-b-widen-roi-tier2:                 3
  mode-b-max-span-layers:                 12)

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
