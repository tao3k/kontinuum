;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +speculative-draft)`.
;;; Exposes the single authoritative DecodeEngine speculative draft coordinator,
;;; borrow-fenced native resource lease slot, generation-fenced provider registry,
;;; finite-guarded adaptive policies, unwind-safe closed-set L2 ranker, and
;;; lock-free lineage scratch pool so serving layers act strictly as leaf callers.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-draft-engine)

(export DecodeSpeculativeDraftExports
        EnableDecodeSpeculativeDraft)

(def DecodeSpeculativeDraftExports
  (.o (feature := 'decode-single-authority-speculative-draft)
      (implementation := 'decode-borrow-fenced-speculative-draft-coordinator)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/speculative-draft/interface)
      (draft-coordinator := SpeculativeDraftCoordinator.)
      (create-coordinator := create-speculative-draft-coordinator)
      (close-coordinator! := spec-draft-coordinator-close!)
      (coordinator-closed? := spec-draft-coordinator-closed?)
      (create-lease-slot := create-spec-lease-slot)
      (lease-slot-with-borrow := spec-lease-slot-with-borrow)
      (lease-slot-ensure-borrow! := spec-lease-slot-ensure-borrow!)
      (lease-slot-swap! := spec-lease-slot-swap!)
      (lease-slot-clear! := spec-lease-slot-clear!)
      (lease-slot-close! := spec-lease-slot-close!)
      (register-endogenous-provider! := spec-draft-register-endogenous-provider!)
      (unregister-endogenous-provider! := spec-draft-unregister-endogenous-provider!)
      (active-endogenous-provider := spec-draft-active-endogenous-provider)
      (provider-gen := spec-draft-provider-gen)
      (register-lookahead-hook! := spec-draft-register-lookahead-hook!)
      (unregister-lookahead-hook! := spec-draft-unregister-lookahead-hook!)
      (fire-lookahead! := spec-draft-fire-lookahead!)
      (observe-verified-token! := spec-draft-observe-verified-token!)
      (rank-closed-set-in-place! := spec-draft-rank-closed-set-in-place!)
      (with-scratch-slot := spec-draft-with-scratch-slot)
      (compatible? := spec-draft-compatible?)
      (adaptive-topk-branch-k := spec-draft-adaptive-topk-branch-k)
      (adaptive-window-step := spec-draft-adaptive-window-step)
      (compute-cost-bp := spec-draft-compute-cost-bp)
      (update-ewma-ms := spec-draft-update-ewma-ms)
      (vsync-width-cap := spec-draft-vsync-width-cap)
      (cold-novelty-bypass? := spec-draft-cold-novelty-bypass?)
      (salvage-rejected-suffix-zero-ulp := spec-draft-salvage-rejected-suffix-zero-ulp)
      (telemetry := spec-draft-telemetry)
      (reset-metrics! := spec-draft-reset-metrics!)))

(def (EnableDecodeSpeculativeDraft (inherited :~ object?))
  (.o (:: self inherited)
      (speculative-draft := DecodeSpeculativeDraftExports)))
