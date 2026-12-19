;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI Epistemic Slab Cold-Start Boot Barrier
;;; (`runtime/emmu-kv/features/short-circuit-serving/boot-barrier.ss`).
;;;
;;; Enforces `not(runtimeOnline) => not(slabReady)` over pure-Scheme
;;; `ShortCircuitEmmu.` and `EpistemicSlabPackStore.`:
;;;   - Refuses online server transition before verified zero-copy slab hydration
;;;     (or clean `gen = 0` fallback) completes.
;;;   - Zero native FFI, zero sidecar mesh imports, zero partial-slab visibility.

(import (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        "./types.ss")

(export
  (import: "types.ss")
  epistemic-boot-barrier-ready?
  epistemic-boot-barrier-hydrate-and-open!
  epistemic-boot-barrier-commit-slab!
  make-epistemic-boot-barrier-iface)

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

;; Concrete `:std/interface` implementation for `EpistemicBootBarrierIface`.
(defstruct epistemic-boot-barrier-adapter () final: #t)

(defmethod {ready? epistemic-boot-barrier-adapter}
  (lambda (_self emmu)
    (epistemic-boot-barrier-ready? emmu)))

(defmethod {hydrate-and-open! epistemic-boot-barrier-adapter}
  (lambda (_self emmu (store-dir : :string) live-seal resolve-morphism)
    (epistemic-boot-barrier-hydrate-and-open! emmu store-dir live-seal resolve-morphism)))

(defmethod {commit-slab! epistemic-boot-barrier-adapter}
  (lambda (_self emmu (store-dir : :string) live-seal simulate-crash-stage)
    (epistemic-boot-barrier-commit-slab! emmu store-dir live-seal simulate-crash-stage)))

(def (make-epistemic-boot-barrier-iface)
  (EpistemicBootBarrierIface (make-epistemic-boot-barrier-adapter)))
