;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ExtensionRegistry)

(.def ExtensionRegistry
  identity: 'extension-registry
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.extension-contract
          kontinuum.cap.ascent-admissibility
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: ExtensionRegistryScopeType
      exports:
      (.o default-kernel-manifests: impl.default-kernel-manifests
          select-admissible-kernel: impl.select-admissible-kernel
          run-compiler-to-c11-closed-loop: impl.run-compiler-to-c11-closed-loop
          closed-loop-report-regimes-verified: impl.closed-loop-report-regimes-verified
          closed-loop-report-illegal-optimizations-rejected: impl.closed-loop-report-illegal-optimizations-rejected
          closed-loop-report-incremental-nodes-preserved: impl.closed-loop-report-incremental-nodes-preserved
          closed-loop-report-total-tokens-executed: impl.closed-loop-report-total-tokens-executed
          closed-loop-report-single-regime-kernel: impl.closed-loop-report-single-regime-kernel
          closed-loop-report-coalesced-regime-kernel: impl.closed-loop-report-coalesced-regime-kernel
          closed-loop-report-deterministic-regime-kernel: impl.closed-loop-report-deterministic-regime-kernel
          closed-loop-report-zero-leak?: impl.closed-loop-report-zero-leak?))
  features: (.o))
