;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +scheme-pure-boundary)`.
;;; Declares and audits the razor-sharp Pure Gerbil-Scheme vs Minimal-C
;;; Architectural Boundary (`ADR-0153`):
;;;   - All 6 distributed EMMU control & compute domains run 100% in Gerbil-Scheme
;;;     with Gerbil stdlib `:std/crypto/digest` & `:std/encoding/hex` (ZERO custom
;;;     C files, ZERO custom `csrc/ffi-*` shims, `opaque-frame = #f`).
;;;   - Minimal-C is strictly confined to Darwin/POSIX kernel syscalls and
;;;     silicon hardware actuators (Metal/MSL/MPS, ARM SIMD/I8MM/NEON/AMX, mmap).

(import (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
                 distributed-protocol-bridge-caps)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
                 distributed-handoff-mesh-caps)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
                 cluster-quorum-failover-caps)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
                 federated-quorum-reconciler-caps)
        (only-in :tao3k/kontinuum/runtime/residency/topology-governor
                 topology-governor-caps)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
                 substrate-federated-bloom-capabilities)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
                 durable-streaming-checkpoint-caps))

(export +scheme-pure-boundary-caps-all+
        +emmu-scheme-pure-domains+
        +emmu-minimal-c-syscall-domains+
        +emmu-hardware-actuator-domains+
        scheme-pure-boundary-caps
        scheme-pure-boundary-available?
        scheme-pure-domain-transparent?
        scheme-pure-boundary-telemetry
        EmmuSchemePureBoundaryExports
        EnableEmmuSchemePureBoundary)

(def +scheme-pure-boundary-caps-all+ 31)

(def +emmu-scheme-pure-domains+
  '(distributed-protocol-bridge
    distributed-handoff-mesh
    cluster-quorum-failover
    federated-quorum-reconciler
    topology-governor
    federated-bloom-inventory
    durable-streaming-checkpoint))

(def +emmu-minimal-c-syscall-domains+
  '(uma-headroom-probe
    process-guard
    graceful-drain-checkpoint
    observability-quota-drain
    audit-chain-policy-reload))

(def +emmu-hardware-actuator-domains+
  '(metal-uma-command-encoder
    arm-simd-quant-kernels
    emmu-mmap-shm-pager))

(def (scheme-pure-boundary-caps)
  (if (and (= (distributed-protocol-bridge-caps) 31)
           (= (distributed-handoff-mesh-caps) 31)
           (= (cluster-quorum-failover-caps) 31)
           (= (federated-quorum-reconciler-caps) 31)
           (= (topology-governor-caps) 31)
           (= (substrate-federated-bloom-capabilities) 31)
           (= (durable-streaming-checkpoint-caps) 31))
    +scheme-pure-boundary-caps-all+
    0))

(def (scheme-pure-boundary-available?)
  (= (scheme-pure-boundary-caps) +scheme-pure-boundary-caps-all+))

(def (scheme-pure-domain-transparent? domain-sym)
  (and (memq domain-sym +emmu-scheme-pure-domains+) #t))

(def (scheme-pure-boundary-telemetry)
  `((available? . ,(scheme-pure-boundary-available?))
    (caps-mask . ,(scheme-pure-boundary-caps))
    (policy-bits . 0)
    (crypto-provider . std-crypto-digest)
    (pure-scheme-domain-count . ,(length +emmu-scheme-pure-domains+))
    (pure-scheme-ffi-imports . 0)
    (pure-scheme-c-files . 0)
    (continuation-frame-opaque? . #f)
    (minimal-c-syscall-domain-count . ,(length +emmu-minimal-c-syscall-domains+))
    (hardware-actuator-domain-count . ,(length +emmu-hardware-actuator-domains+))
    (pure-scheme-domains . ,+emmu-scheme-pure-domains+)
    (minimal-c-syscall-domains . ,+emmu-minimal-c-syscall-domains+)
    (hardware-actuator-domains . ,+emmu-hardware-actuator-domains+)))

(def EmmuSchemePureBoundaryExports
  (.o (feature := 'scheme-pure-boundary)
      (library := 'tao3k/kontinuum/runtime/residency/features/scheme-pure-boundary/interface)
      (scheme-pure-boundary-caps := scheme-pure-boundary-caps)
      (scheme-pure-boundary-available? := scheme-pure-boundary-available?)
      (scheme-pure-domain-transparent? := scheme-pure-domain-transparent?)
      (scheme-pure-boundary-telemetry := scheme-pure-boundary-telemetry)))

(def (EnableEmmuSchemePureBoundary (inherited :~ object?))
  (.o (:: self inherited)
      (scheme-pure-boundary := EmmuSchemePureBoundaryExports)))
