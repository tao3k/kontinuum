;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Server Leaf Adapter (`server/actor-protocol/features/epistemic-control/dag-compiler.ss`).
;;; Single authoritative owner: `(decode +compute-dag-installer)`
;;; (`runtime/wavefront/features/compute-dag-installer/installer.ss`).

(import :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/types
        :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/installer
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/hw-calibration)

(export (import: :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/types)
        (import: :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/installer)
        install-server-dag!
        hotswap-server-dag!
        sync-server-dag-regime!)

(def (install-server-dag! (st : server-state) (regime : :symbol := 'mixed))
  => lowered-dag
  (using (s st :- server-state)
    (install-engine-dag! s.engine s.model (fx= s.deterministic-gemm 1) (hw-b-ridge) regime)))

(def (hotswap-server-dag! (st : server-state)
                          (new-regime : :symbol := 'mixed)
                          (new-b-ridge : :fixnum := 0)
                          (overrides : :list := '()))
  => lowered-dag
  (using (s st :- server-state)
    (let ((b-ridge (if (fx> new-b-ridge 0) new-b-ridge (hw-b-ridge))))
      (hotswap-engine-dag! s.engine s.model (fx= s.deterministic-gemm 1)
                           b-ridge new-regime overrides))))

(def (sync-server-dag-regime! (st : server-state)
                              (observed-regime : :symbol)
                              (hold-waves : :fixnum := 2))
  => :boolean
  (using (s st :- server-state)
    (sync-engine-dag-regime! s.engine s.model (fx= s.deterministic-gemm 1)
                             observed-regime (hw-b-ridge) hold-waves)))
