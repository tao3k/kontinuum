;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Standard Library Lease Module (`std/lease/interface.ss`).
;;;
;;; Mounted as `Std.Lease` under `StdSource` with a `sealed: #t` `Record` +
;;; `Function.` Zero-`Any` scope contract (`StdLeaseScopeType`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Lease
        (import: "types.ss")
        (import: "objects.ss"))

(.def Lease
  identity: 'lease
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.conserved-resource-lease
          kontinuum.cap.clos-mop-admission
          kontinuum.cap.still-slab-telemetry)
  core:
  (.o admissions: (.o)
      scope-contract: StdLeaseScopeType
      exports:
      (.o prototypes:
          (.o lease-policy-base: impl.LeasePolicyBase.
              headroom-protected-policy: impl.HeadroomProtectedLeasePolicy.
              epoch-fenced-policy: impl.EpochFencedLeasePolicy.
              single-primary-mutex-policy: impl.SinglePrimaryMutexLeasePolicy.
              bounded-lease-ledger-base: impl.BoundedLeaseLedgerBase.
              lease-telemetry-collector: impl.LeaseTelemetryCollector.)
          types:
          (.o lease-state-symbol: LeaseStateSymbol
              pressure-level-symbol: PressureLevelSymbol
              resource-vector: ResourceVectorType
              lease-handle: LeaseHandleType
              lease-decision: LeaseDecisionType
              lease-ledger: LeaseLedgerType
              lease-policy-record: LeasePolicyRecord
              lease-domain-record: LeaseDomainRecord)
          generics:
          (.o lease-admissible?: impl.lease-admissible?
              lease-diagnostics: impl.lease-diagnostics
              lease-reclaim-vector: impl.lease-reclaim-vector
              lease-on-release!: impl.lease-on-release!)
          ledger:
          (.o make: impl.make-lease-ledger
              acquire!: impl.lease-ledger-acquire!
              release!: impl.lease-ledger-release!
              hibernate!: impl.lease-ledger-hibernate!
              rehydrate!: impl.lease-ledger-rehydrate!
              conserved?: impl.lease-ledger-conserved?
              bump-epoch!: impl.lease-ledger-bump-epoch!
              close!: impl.lease-ledger-close!
              stats: impl.lease-ledger-stats
              make-collector: impl.make-lease-telemetry-collector)))
  features: (.o))
