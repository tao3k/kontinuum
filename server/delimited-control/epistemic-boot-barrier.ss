;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-C11-FFI Epistemic Slab Cold-Start Boot Barrier (`Server.delimited-control`).
;;;
;;; Enforces `REQ-EZPR-5` (`not(runtimeOnline) => not(slabReady)`) over the
;;; post-ADR-0191 pure-Scheme `ShortCircuitEmmu.` and `EpistemicSlabPackStore.`:
;;;   - Refuses online server transition before verified zero-copy slab hydration
;;;     (or clean `gen = 0` fallback) completes.
;;;   - Zero C11 FFI, zero sidecar mesh imports, zero partial-slab visibility.

(import (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(export
  epistemic-boot-barrier-ready?
  epistemic-boot-barrier-hydrate-and-open!
  epistemic-boot-barrier-commit-slab!)

(def (epistemic-boot-barrier-ready? emmu) => :boolean
  (if (and (.call emmu slab-ready?)
           (.call emmu runtime-online?))
    #t
    #f))

(def (epistemic-boot-barrier-hydrate-and-open! emmu (store-dir : :string)
                                               live-seal (resolve-morphism #f))
  ;; Refuse online status before hydration completes; atomically hydrate then flip online.
  (let* ((pre-online?  (.call emmu runtime-online?))
         (pre-boot-ok? (if pre-online? #t (.call emmu boot-online!)))
         (hyd          (.call emmu hydrate-slab! store-dir live-seal resolve-morphism))
         (online?      (.call emmu boot-online!)))
    (.o (pre-hydration-blocked? := (and (not pre-online?) (not pre-boot-ok?)))
        (slab-ready?            := (.call emmu slab-ready?))
        (runtime-online?        := online?)
        (generation             := (.@ hyd generation))
        (hydrated-from-disk?    := (.@ hyd hydrated-from-disk?))
        (fallback-used?         := (.@ hyd fallback-used?))
        (rejected-stale         := (.@ hyd rejected-stale))
        (rejected-corrupt       := (.@ hyd rejected-corrupt))
        (restored-cells         := (.@ hyd restored-cells))
        (rebound-closures       := (.@ hyd rebound-closures))
        (sentinel-slots         := (.@ hyd sentinel-slots)))))

(def (epistemic-boot-barrier-commit-slab! emmu (store-dir : :string)
                                          live-seal (simulate-crash-stage 'none))
  (.call emmu commit-slab! store-dir live-seal simulate-crash-stage))
