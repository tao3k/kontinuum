;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface (`runtime/emmu-kv/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export EmmuKv)

(.def EmmuKv
  identity: 'emmu-kv
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.emmu-kv-tree
          kontinuum.cap.actuator-boundary
          kontinuum.assurance.zero-c-shader-boundary)
  core:
  (.o admissions: (.o)
      scope-contract: EmmuKvScopeType
      exports:
      (export-impl-slots impl.
        audit-c-scheme-boundary
        assert-c-scheme-boundary!
        make-emmu-kv-tree))
  features: '(kv-planner
              strata-residency
              fabric-session
              mesh-serving-sync-governor
              dram-residency
              short-circuit-serving
              lockfree-arena-directory
              gguf-tensor-index
              bitplane-pager
              predictive-pager
              spectral-basis
              tensor-abi
              pingpong-lfu
              mesh-emmu-cache
              mesh-emmu-feedback
              packstore-integrity-guard
              emmu-scope-runtime
              epistemic-mmu
              subspace-head-bank
              branch-lease-lane
              slab-buffer-pool
              epoch-ledger))
