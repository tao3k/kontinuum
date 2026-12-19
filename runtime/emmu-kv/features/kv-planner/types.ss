;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature scope contract for `(emmu-kv +kv-planner)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export EmmuKvPlannerFeatureContract)

(def EmmuKvPlannerFeatureContract
  (make-feature-scope-contract
    'emmu-kv/kv-planner-feature
    'kv-planner
    'emmu-kv-single-authority-planner
    'emmu-kv-sink-tail-defuse-and-dram-slice-planner
    required-export-slot: 'dram-bank-engine))
