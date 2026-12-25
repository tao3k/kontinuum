;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Types: `server/http-plane/features/causal-operator/types.ss`
;;;
;;; Content-addressed Star-Root prefix pool (`schema-digest` keyed) and
;;; strictly isolated Per-Tenant Lineage Registry (`REQ-DELC-60`).
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export
  (struct-out star-root-slot-entry)
  (struct-out star-root-prefix-pool)
  (struct-out tenant-lineage-slot)
  (struct-out tenant-lineage-registry)
  CausalOperatorScopeType)

(declare (block) (standard-bindings) (extended-bindings))

;; Content-addressed root prefix slot keyed by `schema-digest`.
;; Prevents cross-domain prefix thrashing when multiple declarative schemas
;; share one serving runtime.
(defstruct star-root-slot-entry
  ((schema-digest : :string)
   (slot-id       : :fixnum)
   (root-toks     : :list)
   (hits-box      : :t)
   (saved-box     : :t))
  final: #t)

;; Bounded Star-Root prefix pool using atomic COW list for wait-free lookup.
(defstruct star-root-prefix-pool
  ((max-schemas : :fixnum)
   (entries-box : :t)
   (evicts-box  : :t))
  final: #t)

;; Strictly isolated per-tenant / per-world lineage slot.
;; Tenant A's `step/seal/reset` never mutates or blocks Tenant B.
(defstruct tenant-lineage-slot
  ((tenant-key     : :t)
   (session        : :t)
   (op-mu          : :t)
   (generation-box : :t))
  final: #t)

;; Bounded multi-tenant lineage registry with lock-free COW direct path lookup.
(defstruct tenant-lineage-registry
  ((max-tenants : :fixnum)
   (mu          : :t)
   (table-box   : :t)
   (fifo-order  : :list)
   (evicts-box  : :t))
  final: #t)

(def CausalOperatorScopeType
  (make-feature-scope-contract
    'http-plane/causal-operator-feature
    'causal-operator
    'causal-operator
    'schema-keyed-tenant-isolated-causal-operator
    required-export-slot: 'engine))
