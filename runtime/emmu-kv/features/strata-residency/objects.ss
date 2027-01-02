;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +strata-residency)`.
;;; Exposes the single authoritative EMMU-KV three-tier sparse MoE expert
;;; strata residency, caller-owned pin receipts, monotonic epochs, Tri-Domain
;;; QSBR coupled to `lazy-overclock-ctx`, route coalescing, and exact-once
;;; lifecycle close surface so serving layers invoke EMMU-KV as leaf callers.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock)

(export EmmuKvStrataResidencyExports
        EnableEmmuKvStrataResidency)

(def EmmuKvStrataResidencyExports
  (.o (feature := 'emmu-kv-single-authority-strata-residency)
      (implementation := 'emmu-kv-three-tier-moe-strata-and-overclock-residency)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/strata-residency/interface)
      (strata-engine := EmmuKvStrataResidencyEngine.)
      (create-table := create-moe-strata-table)
      (make-coalesce-scratch := make-moe-strata-coalesce-scratch-for)
      (bind-overclock-ctx! := moe-strata-bind-overclock-ctx!)
      (overclock-gpu-fence-epoch := lazy-overclock-gpu-fence-epoch)
      (set-quiescent-epochs! := moe-strata-set-quiescent-epochs!)
      (pin-lookahead-receipt! := moe-strata-pin-lookahead-receipt!)
      (pin-lookahead! := moe-strata-pin-lookahead!)
      (unpin-receipt! := moe-strata-unpin-receipt!)
      (unpin-lookahead! := moe-strata-unpin-lookahead!)
      (record-wave! := moe-strata-record-wave!)
      (reclaim-unpinned! := moe-strata-reclaim-unpinned!)
      (coalesce-routes-into! := moe-strata-coalesce-routes-into!)
      (coalesce-routes := moe-strata-coalesce-routes)
      (spec-window-admissible? := moe-spec-window-admissible?)
      (dual-epoch-reclaim-ok? := moe-strata-dual-epoch-reclaim-ok?)
      (tri-domain-reclaim-ok? := moe-strata-tri-domain-reclaim-ok?)
      (closed? := moe-strata-closed?)
      (close! := moe-strata-close!)
      (stats := moe-strata-stats)))

(def (EnableEmmuKvStrataResidency (inherited :~ object?))
  (.o (:: self inherited)
      (strata-residency := EmmuKvStrataResidencyExports)))
