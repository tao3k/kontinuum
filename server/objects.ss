;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure metadata publication for the True-SMP Kontinuum Server Yuanxu module.
;;; Intentionally free of True-SMP runtime imports so cold discovery and
;;; `(.get Server __std-make-spec)` stay fast across both host and SMP Gerbil.
(export server-name
        server-runtime-plane
        server-entrypoint
        server-library-roots
        server-forbidden-imports)

(def server-name 'kontinuum-serve)
(def server-runtime-plane 'true-smp)
(def server-entrypoint "bin/kontinuum-serve")

;; Minimal root set inside `server/` whose transitive Gerbil `(import ...)` closure
;; covers all 61 server modules plus every runtime/compiler/kernel/profile/FFI library
;; required by `bin/kontinuum-serve.ss`, while automatically excluding build-time-only
;; Metal/CUDA shader codegen bundles.
(def server-library-roots
  '("scheduler-plane/scheduler-core"
    "actor-protocol/serve-ensemble"
    "actor-protocol/cluster-router"
    "scheduler-plane/causal-dispatch"
    "smp-plane/smp-quant"))

(def server-forbidden-imports
  '(":tao3k/kontinuum/csrc/ffi"
    ":tao3k/kontinuum/kernel/tile-pipeline/shader-bundles"))
