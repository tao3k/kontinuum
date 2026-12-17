;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +core-schedulers)`
;;; (`runtime/wavefront/features/core-schedulers/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CoreSchedulersIface)
  DecodeCoreSchedulersFeatureContract)

(interface CoreSchedulersIface
  (hds-decide-hier root score-fn policy)
  (make-radix-cache capacity)
  (radix-insert! rc prefix-hash block-id now-ms)
  (radix-lookup! rc prefix-hash now-ms)
  (radix-pin-ttl! rc prefix-hash now-ms ttl-ms)
  (radix-release! rc prefix-hash)
  (radix-evict-lru! rc now-ms max-evict)
  (radix-live-entries rc)
  (plas-step-arrays! n-progs active prog-id attained remaining arrival
                     token-budget use-plas? out-picked)
  (plas-bench-vs-fifo-x100 n-monoliths n-short budget))

(def DecodeCoreSchedulersFeatureContract
  (make-feature-scope-contract
    'decode/core-schedulers-feature
    'core-schedulers
    'decode-core-schedulers
    'decode-fiber-hds-beam-o1-radix-ttl-and-plas-schedulers
    required-export-slot: 'core-schedulers-iface))
