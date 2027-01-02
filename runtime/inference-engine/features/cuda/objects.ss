;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(inference-engine +cuda)`.
;;; Pure POO exports only (strictly matching `execution-residency/objects.ss`
;;; and `oopp/features/prefill/objects.ss`).

(import (only-in :clan/poo/object .o object? force-object)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        "./types.ss"
        (prefix-in "./compound-serve.ss" impl.))

(export CudaFeatureExports
        EnableCudaFeature)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-feature-obj-adapter () final: #t)

(defmethod {probe-silicon cuda-feature-obj-adapter}
  (lambda (_s dev) (impl.cuda-probe-silicon dev)))

(defmethod {plan-overvram-residency cuda-feature-obj-adapter}
  (lambda (_s vb fb nl lb pr hd)
    (impl.cuda-plan-overvram-residency vb fb nl lb pin-req: pr headroom-permille: hd)))

(defmethod {plan-host-pinned cuda-feature-obj-adapter}
  (lambda (_s hb sl lb req hd)
    (impl.cuda-plan-host-pinned hb sl lb host-pin-req: req headroom-permille: hd)))

(defmethod {select-adaptive-prefill-path cuda-feature-obj-adapter}
  (lambda (_s caps h m) (impl.cuda-select-adaptive-prefill-path caps h m)))

(defmethod {make-spec-tree-plan cuda-feature-obj-adapter}
  (lambda (_s tids pars) (impl.cuda-make-spec-tree-plan tids pars)))

(defmethod {select-tree-winner cuda-feature-obj-adapter}
  (lambda (_s plan preds) (impl.cuda-select-tree-winner plan preds)))

(defmethod {propose-spec-tree cuda-feature-obj-adapter}
  (lambda (_s dr tok rem mn)
    (impl.cuda-propose-spec-tree dr tok remaining: rem max-nodes: mn)))

(defmethod {propose-overvram-draft cuda-feature-obj-adapter}
  (lambda (_s dr tok rem) (impl.cuda-propose-overvram-draft dr tok remaining: rem)))

(defmethod {recertify-policy! cuda-feature-obj-adapter}
  (lambda (_s obl mtn mom cfc rc)
    (impl.cuda-recertify-policy! obl mtn mom cfc rc)))

(defmethod {compound-multiturn-tree-serve! cuda-feature-obj-adapter}
  (lambda (_s bank tctx dr prompt ep max-new sp fp mn)
    (impl.cuda-compound-multiturn-tree-serve!
      bank tctx dr prompt ep max-new
      save-prefix-len: sp force-path: fp max-nodes: mn)))

(defmethod {overvram-autonomous-generate! cuda-feature-obj-adapter}
  (lambda (_s eng dr ft p0 mn async? vce?)
    (impl.cuda-overvram-autonomous-generate!
      eng dr ft p0 mn async-stream?: async? use-vce?: vce?)))

(defmethod {multisess-graph-slot-for-b cuda-feature-obj-adapter}
  (lambda (_s b) (impl.cuda-multisess-graph-slot-for-b b)))

(defmethod {openai-format-sse-chunk cuda-feature-obj-adapter}
  (lambda (_s rid mdl content fin)
    (impl.cuda-openai-format-sse-chunk rid mdl content finish-reason: fin)))

(defmethod {openai-serve-batch! cuda-feature-obj-adapter}
  (lambda (_s mctx pfx reqs tok->piece ug?)
    (impl.cuda-openai-serve-batch! mctx pfx reqs tok->piece use-graph?: ug?)))

(def CudaFeatureExports
  (.o (feature := 'inference-engine-cuda)
      (implementation := 'zero-hardcoding-cuda-shannon-acceleration-feature)
      (library := 'tao3k/kontinuum/runtime/inference-engine/features/cuda/interface)
      (cuda-iface := (CudaFeatureIface (make-cuda-feature-obj-adapter)))
      (CudaFeatureProto. := impl.CudaFeatureProto.)
      (certify-kernel-cst := stl-cuda.certify-cuda-kernel-cst)
      (certify-kernel-ast := stl-cuda.certify-cuda-kernel-ast)
      (assert-cst-for-nvrtc! := stl-cuda.assert-cuda-cst-admitted-for-nvrtc!)
      (resolve-knowledge-ledger := stl-cuda.resolve-cuda-knowledge-ledger)
      (derive-physics-from-hw-caps := stl-cuda.derive-cuda-physics-from-hw-caps)
      (select-multisess-q80-tile := stl-cuda.cuda-select-multisess-q80-tile)
      (select-moe-down-grouping := stl-cuda.cuda-select-moe-down-grouping)
      (multisess-spec-shannon-admit? := stl-cuda.cuda-multisess-spec-shannon-admit?)
      (telemetry := impl.cuda-feature-metrics)
      (reset-telemetry! := impl.reset-cuda-feature-metrics!)
      (probe-silicon := impl.cuda-probe-silicon)
      (plan-overvram-residency := impl.cuda-plan-overvram-residency)
      (plan-host-pinned := impl.cuda-plan-host-pinned)
      (select-adaptive-prefill-path := impl.cuda-select-adaptive-prefill-path)
      (make-spec-tree-plan := impl.cuda-make-spec-tree-plan)
      (select-tree-winner := impl.cuda-select-tree-winner)
      (propose-spec-tree := impl.cuda-propose-spec-tree)
      (propose-overvram-draft := impl.cuda-propose-overvram-draft)
      (recertify-policy! := impl.cuda-recertify-policy!)
      (compound-multiturn-tree-serve! := impl.cuda-compound-multiturn-tree-serve!)
      (overvram-autonomous-generate! := impl.cuda-overvram-autonomous-generate!)
      (load-resident-engine! := impl.cuda-load-resident-engine!)
      (attach-spec-ctx! := impl.cuda-attach-spec-ctx!)
      (attach-tree-ctx! := impl.cuda-attach-tree-ctx!)
      (create-prefix-bank! := impl.cuda-create-prefix-bank!)
      (create-drafter := impl.cuda-create-drafter)
      (drafter-reset! := impl.cuda-drafter-reset!)
      (drafter-ingest-list! := impl.cuda-drafter-ingest-list!)
      (drafter-ingest-token! := impl.cuda-drafter-ingest-token!)
      (multiturn-adaptive-prefill! := impl.cuda-multiturn-adaptive-prefill!)
      (invalidate-dred! := impl.cuda-invalidate-dred!)
      (whole-model-step! := impl.cuda-whole-model-step!)
      (whole-model-reset-states! := impl.cuda-whole-model-reset-states!)
      (single-chain-generate! := impl.cuda-single-chain-generate!)
      (close-prefix-bank! := impl.cuda-close-prefix-bank!)
      (detach-tree-ctx! := impl.cuda-detach-tree-ctx!)
      (detach-spec-ctx! := impl.cuda-detach-spec-ctx!)
      (close-resident-engine! := impl.cuda-close-resident-engine!)
      (load-overvram-engine! := impl.cuda-load-overvram-engine!)
      (create-overvram-drafter := impl.cuda-create-overvram-drafter)
      (overvram-drafter-reset! := impl.cuda-overvram-drafter-reset!)
      (overvram-drafter-ingest-list! := impl.cuda-overvram-drafter-ingest-list!)
      (overvram-drafter-ingest-token! := impl.cuda-overvram-drafter-ingest-token!)
      (reset-overvram-kv! := impl.cuda-reset-overvram-kv!)
      (overvram-forward-wave! := impl.cuda-overvram-forward-wave!)
      (overvram-spec-verify-and-commit! := impl.cuda-overvram-spec-verify-and-commit!)
      (close-overvram-engine! := impl.cuda-close-overvram-engine!)
      (paged-pool-create! := impl.cuda-paged-pool-create!)
      (paged-seq-cow-fork! := impl.cuda-paged-seq-cow-fork!)
      (paged-seq-sync-emmu-layout! := impl.cuda-paged-seq-sync-emmu-layout!)
      (paged-pool-invalidate-dred! := impl.cuda-paged-pool-invalidate-dred!)
      (multisess-graph-slot-for-b := impl.cuda-multisess-graph-slot-for-b)
      (attach-multisess-ctx! := impl.cuda-attach-multisess-ctx!)
      (multisess-seal-prefix! := impl.cuda-multisess-seal-prefix!)
      (multisess-fork-session! := impl.cuda-multisess-fork-session!)
      (multisess-step-wave! := impl.cuda-multisess-step-wave!)
      (multisess-decode-loop! := impl.cuda-multisess-decode-loop!)
      (openai-make-req := impl.cuda-openai-make-req)
      (openai-format-sse-chunk := impl.cuda-openai-format-sse-chunk)
      (openai-format-completion-json := impl.cuda-openai-format-completion-json)
      (openai-serve-batch! := impl.cuda-openai-serve-batch!)
      (detach-multisess-ctx! := impl.cuda-detach-multisess-ctx!)
      (probe-live-stile-physics := impl.cuda-probe-live-stile-physics)
      (certify-and-render-nvrtc-bundle! := impl.cuda-certify-and-render-nvrtc-bundle!)
      (http-make-gateway-cfg := impl.cuda-http-make-gateway-cfg)
      (http-make-router := impl.cuda-http-make-router)
      (http-start-server! := impl.cuda-http-start-server!)
      (http-stop-server! := impl.cuda-http-stop-server!)))

(force-object CudaFeatureExports)

(def (EnableCudaFeature (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (cuda := CudaFeatureExports))))
    (force-object obj)
    obj))
