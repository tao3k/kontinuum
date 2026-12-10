;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.epistemic-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("dag-compiler"
        "dfa-tools"
        "fact-store"
        "frontier-governance-core"
        "frontier-governance-depth-exit"
        "frontier-governance"
        "epistemic-execution-backbone"
        "serving-regime-mop"
        "tree-spec-drafter"
        "structural-cone-oracle"
        "mcone-hole-mop"
        "mcone-stratum-scheduler"
        "mcone-stratum-driver"
        "bitplane-fastweight-mop"
        "symbolic-fastweight-store"
        "multi-choice"
        "plan-repair"
        "vsync-wave-guard"
        "stratum-depth-exit-bridge"
        "post-bandwidth-decode-bridge"
        "probationary-distiller"
        "program-verifiers"
        "sampler-config"
        "short-circuit-serving")))
