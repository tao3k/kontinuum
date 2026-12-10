;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
;;; Feature:   `(evolution +probationary-distiller)` Contracts, Platform-Agnostic
;;;            `:std/interface` Vtable, and Typed `probationary-distiller` Record.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO vendor
;;; names, ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  +distiller-default-max-entries+
  +distiller-default-k+
  +distiller-default-auto-seal-every+
  (interface-out ProbationaryDistillerIface)
  (struct-out probationary-distiller)
  ProbationaryDistillerFeatureContract)

(def +distiller-default-max-entries+ 256)
(def +distiller-default-k+ 3)
(def +distiller-default-auto-seal-every+ 8)

;; Platform-agnostic upward distillation & single coherent invalidation fence contract.
(interface ProbationaryDistillerIface
  (closed?) => :boolean
  (k-threshold) => :fixnum
  (purge-epoch) => :fixnum
  (candidate-count) => :fixnum
  (observe! prompt-hash contract-hash cone-mask answer-text expected-purge-epoch) => :vector
  (purge-cone! dirty-cone-mask) => :fixnum
  (telemetry) => :list)

;; Candidate record: #(cone-mask answer-text count seq promoted?)
(defstruct probationary-distiller
  ((mu                    : :mutex)
   (closed-b              : :t) ;; atomic-fxbox: 0=open, 1=closed
   (max-entries           : :fixnum)
   (k-box                 : :t) ;; atomic-fxbox in [1, 16]
   (auto-seal-every-box   : :t) ;; atomic-fxbox in [0, 1024] (0 = disabled)
   (promotions-since-seal : :t) ;; atomic-fxbox
   (auto-seals            : :t) ;; atomic-fxbox
   (table                 : :t) ;; bounded hash: composite-key -> #(cone answer count seq promoted?)
   (seq-box               : :t) ;; monotonic sequence for bounded oldest-eviction
   (purge-epoch-box       : :t) ;; monotonic invalidation epoch fenced across purge vs observe!
   (observations          : :t)
   (promotions            : :t)
   (drift-resets          : :t)
   (cone-purges           : :t)
   (evictions             : :t)
   (stale-rejects         : :t))
  final: #t)

(def ProbationaryDistillerFeatureContract
  (make-feature-scope-contract
    'evolution/probationary-distiller-feature
    'probationary-distiller
    'probationary-upward-distiller
    'bounded-consensus-upward-distiller-and-invalidation-fence
    required-export-slot: 'distiller))
