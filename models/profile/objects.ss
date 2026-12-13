;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Base Gerbil-POO Model Profile Config (`ModelProfile.`) + Contract-Checked
;;; Derivation & POO-Lowered Snapshot Compilation (`models/profile/objects.ss`).
;;;
;;; Concrete model configs (such as `models/qwen35/`) simply inherit
;;; `ModelProfile.` (and any existing `ModelSpec.` mixin), override only their
;;; differing config slots, satisfy `ModelProfileContract`, and lower straight
;;; to C11 `kont_weight_binding_table_t`.

(import (only-in :clan/poo/object .def .@ .mix object<-alist)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/types/object-contract diagnose)
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/weight-binding-core
        "decision-head-profile.ss"
        "types.ss")

(export ModelProfile.
        derive-model-profile
        lower-model-profile
        lower-model-plan
        (import: "decision-head-profile.ss"))

;; Base declarative POO config prototype: mixes cleanly with any `ModelSpec.`
;; (`LlamaSpec.`, `Qwen2Spec.`, `Qwen3Spec.`, `HybridDeltaNetGQASpec.`, `SparseMLAMoESpec.`),
;; and satisfies both `ModelProfileContract` and `ModelRuntimeConfigContract`.
(.def (ModelProfile. @ TransformerSpec.)
  profile-id: 'default
  ffn-kind: 'dense-swiglu
  weight-dtype: 'q4_0
  decoupled-ssm?: #f
  ssm-slot-bytes: 0
  kv-block-bytes: 294912
  prefix-publish-policy: 'block-aligned
  tier3-cartridge-mode: 'kslab-only
  default-spec-window: 4
  default-prefill-chunk: 512
  default-rope-neox?: #f
  ssm-q-scale-inv-sqrt?: #f
  force-q-gate?: #f
  explicit-rope-policy?: #f
  explicit-ssm-q-scale?: #f
  decision-head-profile: #f
  weight-bindings: +universal-default-weight-bindings+)

(def (model-profile-meta-flags cfg) => :fixnum
  (fxior
    (if (.@ cfg default-rope-neox?) +wbt-meta-rope-neox+ 0)
    (if (.@ cfg ssm-q-scale-inv-sqrt?) +wbt-meta-ssm-q-inv-sqrt+ 0)
    (if (.@ cfg force-q-gate?) +wbt-meta-force-q-gate+ 0)
    (if (.@ cfg explicit-rope-policy?) +wbt-meta-explicit-rope+ 0)
    (if (.@ cfg explicit-ssm-q-scale?) +wbt-meta-explicit-ssm-qs+ 0)))

;; Dynamic immutable config extension (for operators or self-tuning agents):
;; mixes `patch-alist` onto `base-cfg` and enforces `ModelProfileContract`.
(def (derive-model-profile base-cfg (patch-alist : :list))
  (unless (element? ModelProfileContract base-cfg)
    (error "Invalid base ModelProfile config" (diagnose ModelProfileContract base-cfg)))
  (let ((derived (.mix (object<-alist patch-alist) base-cfg)))
    (unless (element? ModelProfileContract derived)
      (error "Derived ModelProfile config violated contract" (diagnose ModelProfileContract derived)))
    derived))

;; Lower any `ModelProfileContract`-conforming POO config to POO-lowered C11 wire table.
(def (lower-model-profile cfg (generation : :fixnum)) => compiled-weight-binding-table
  (unless (element? ModelProfileContract cfg)
    (error "Invalid ModelProfile config" (diagnose ModelProfileContract cfg)))
  (compile-weight-binding-table
    (.@ cfg profile-id)
    (.@ cfg attention-kind)
    (.@ cfg ffn-kind)
    (.@ cfg state-kind)
    (.@ cfg weight-bindings)
    (model-profile-meta-flags cfg)
    generation))

;; Lower any `ModelProfileContract`-conforming POO config straight into a
;; validated POO-lowered AOT Execution Plan Bytecode (`compiled-plan`) for P3 VM.
(def (lower-model-plan cfg
                       (n-layers : :fixnum)
                       (backend : :symbol)
                       (audit-0ulp? : :boolean)
                       (regime : :symbol)
                       (generation : :fixnum))
  => compiled-plan
  (unless (element? ModelProfileContract cfg)
    (error "Invalid ModelProfile config" (diagnose ModelProfileContract cfg)))
  (let* ((eff-layers (if (fx> n-layers 0) n-layers 1))
         (akind      (.@ cfg attention-kind))
         (fkind      (.@ cfg ffn-kind))
         (skind      (.@ cfg state-kind))
         (is-hyb?    (or (eq? akind 'hybrid-deltanet) (eq? skind 'ssm-snapshot)))
         (sched
           (let lp ((l 0) (acc '()))
             (if (fx>= l eff-layers)
               (reverse acc)
               (let ((lk (cond
                           (is-hyb? (if (fx= (fxmodulo l 4) 3) 'gqa 'ssm))
                           ((eq? akind 'sparse-mla) 'mla-dsa)
                           ((or (eq? akind 'mla) (eq? skind 'mla-latent)) 'mla)
                           (else 'gqa))))
                 (lp (fx+ l 1) (cons lk acc))))))
         (unroll?    (and is-hyb? (fx<= (fx* eff-layers 10) +plan-max-ops+)))
         (spec       `(model-plan
                        (arch ,(.@ cfg profile-id))
                        (n-layers ,eff-layers)
                        (unroll? ,unroll?)
                        (layer-schedule ,sched)
                        (qk-norm? ,(.@ cfg has-qk-norm?))
                        (ffn ,fkind)
                        (hadamard? #f)
                        (looped? #f))))
    (compile-sexpr-model-plan spec backend audit-0ulp? regime generation)))
