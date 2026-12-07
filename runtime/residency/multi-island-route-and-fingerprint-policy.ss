;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Multi-Island Route Convergence, Audit F20 PackStore Tenant
;;; Guard, Zero-Bignum Fingerprint Accounting & Permanent Zero-Digit Modularity
;;; Policy (`ADR-0135`, `REQ-CONV-1..5`).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`), ZERO
;;; C/Metal/CUDA edits, pure exact-integer arithmetic mirroring:
;;;   - `dev/proofs/lean/MultiIslandRouteAndFingerprintConvergenceSafety.lean`
;;;   - `dev/proofs/quint/multi-island-route-and-fingerprint-convergence/multi_island_route_and_fingerprint_convergence.qnt`
;;;   - `dev/sysml/compiler/structural-context/multi-island-route-and-fingerprint-convergence.sysml`

(import :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/runtime/residency/split-limb-seal-and-route-policy)

(export +conv-island-one-manifest-count+
        +conv-island-two-manifest-count+
        +conv-island-three-manifest-count+
        +conv-total-manifest-count+
        +conv-island-two-tenant-post-count+
        +conv-island-two-reaper-post-count+
        +conv-island-two-exact-post-count+
        +conv-island-two-exact-get-count+
        +conv-island-two-sse-stream-count+
        +conv-island-three-emmu-post-count+
        +conv-island-three-packstore-tenant-post-count+
        +conv-island-three-operator-post-count+
        +conv-island-three-admin-post-count+
        +conv-island-three-openai-post-count+
        +conv-island-three-prefix-post-count+
        +conv-island-three-total-post-count+
        +conv-island-three-prefix-get-count+
        +conv-island-three-probe-get-count+
        +conv-island-three-standard-post-count+
        +conv-island-three-standard-get-count+
        +conv-island-three-standard-delete-count+
        +conv-island-three-optional-u32-post-count+
        +conv-island-three-total-get-count+
        +conv-island-three-total-delete-count+
        +conv-island-three-total-live-routes+
        +conv-mesh-required-cli-flags+
        +conv-server-hard-loc-ceiling+
        +conv-sole-exe-slot-count+
        island-three-probe-get-routes
        island-three-packstore-tenant-post-routes
        island-three-operator-post-routes
        island-three-admin-post-routes
        island-three-admin-get-routes
        island-two-durable-checkpoint-routes
        island-two-graceful-drain-routes
        island-two-observability-quota-routes
        island-three-post-requires-tenant-seal?
        island-three-post-optional-tenant-seal?
        island-three-probe-get-allowed?
        island-three-route-class
        verify-converged-manifest-invariants
        mesh-usage-flags-complete?
        structural-zero-digit-hygiene-ok?
        summarize-fingerprint-propagation-savings)

;; Exact 3-island manifest cardinalities derived from L1 `json-proto`
;; POO prototypes (`runtime/residency/manifests/*.json`, `ADR-0137`).
(def +conv-island-one-manifest-count+                (proto-island-manifest-count "microkernel"))
(def +conv-island-two-manifest-count+                (proto-island-manifest-count "emmu"))
(def +conv-island-three-manifest-count+              (proto-island-manifest-count "idwr"))
(def +conv-total-manifest-count+                     (proto-total-manifest-count))

;; Island-2 exact method+path surface derived from `IslandEmmuProfile.`.
(def +conv-island-two-tenant-post-count+             (length (proto-island-two-tenant-post-routes)))
(def +conv-island-two-reaper-post-count+             (length (proto-island-two-reaper-post-routes)))
(def +conv-island-two-exact-post-count+              (length (proto-island-two-post-routes)))
(def +conv-island-two-exact-get-count+               (length (proto-island-two-get-routes)))
(def +conv-island-two-sse-stream-count+              (length (proto-island-two-sse-stream-routes)))

;; Island-3 exact method+path surface derived from `IslandMeshProfile.`.
(def +conv-island-three-emmu-post-count+             (length (proto-idwr-emmu-exact-routes)))
(def +conv-island-three-packstore-tenant-post-count+ (length (proto-island-three-packstore-tenant-post-routes)))
(def +conv-island-three-operator-post-count+         (length (proto-island-three-operator-post-routes)))
(def +conv-island-three-admin-post-count+            (length (proto-island-three-admin-legacy-post-routes)))
(def +conv-island-three-openai-post-count+           1)
(def +conv-island-three-prefix-post-count+           (length (proto-island-three-prefix-post-routes)))
(def +conv-island-three-standard-post-count+         (length (proto-island-three-standard-post-routes)))
(def +conv-island-three-total-post-count+            (proto-island-three-total-post-count))
(def +conv-island-three-prefix-get-count+            (length (proto-island-three-prefix-get-routes)))
(def +conv-island-three-probe-get-count+             (length (proto-island-three-probe-get-routes)))
(def +conv-island-three-standard-get-count+          (length (proto-island-three-standard-get-routes)))
(def +conv-island-three-total-get-count+             (proto-island-three-total-get-count))
(def +conv-island-three-standard-delete-count+       (length (proto-island-three-standard-delete-routes)))
(def +conv-island-three-total-delete-count+          (proto-island-three-total-delete-count))
(def +conv-island-three-optional-u32-post-count+     (length (proto-island-three-optional-u32-post-routes)))
(def +conv-island-three-total-live-routes+           (proto-island-three-total-live-count))

(def +conv-server-hard-loc-ceiling+                  (proto-governance-ref 'server-max-module-loc))
(def +conv-sole-exe-slot-count+                      (proto-governance-ref 'sole-exe-slot-count))

;; Canonical `kontinuum mesh` flags derived from `manifests/cli-mesh-flags.json`.
(def +conv-mesh-required-cli-flags+
  (proto-cli-mesh-canonical-flags))

(def (%exact-int? v)
  (and (integer? v) (exact? v)))

(def (%str-prefix? (pfx : :string) (s : :string))
  (let ((pn (string-length pfx)))
    (and (fx>= (string-length s) pn)
         (string=? (substring s 0 pn) pfx))))

(def (%str-contains? (hay : :string) (needle : :string))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((fx= nn 0) #t)
     ((fx> nn hn) #f)
     (else
      (let lp ((i 0))
        (cond
         ((fx> (fx+ i nn) hn) #f)
         ((string=? (substring hay i (fx+ i nn)) needle) #t)
         (else (lp (fx+ i 1)))))))))

(def (island-three-probe-get-routes)
  (proto-island-three-probe-get-routes))

;; `REQ-IDWR-88` PackStore POST route requiring strict F12 `u32` `tenant_domain`
;; sealing (`Audit F20`: blocks implicit default `1001` fallback).
(def (island-three-packstore-tenant-post-routes)
  (proto-island-three-packstore-tenant-post-routes))

(def (island-three-operator-post-routes)
  (proto-island-three-operator-post-routes))

(def (island-three-admin-post-routes)
  (proto-island-three-admin-legacy-post-routes))

(def (island-three-admin-get-routes)
  (proto-island-three-admin-legacy-get-routes))

(def (island-two-durable-checkpoint-routes)
  (proto-island-two-routes-by-adr "ADR-0132"))

(def (island-two-graceful-drain-routes)
  (proto-island-two-routes-by-adr "ADR-0133"))

(def (island-two-observability-quota-routes)
  (proto-island-two-routes-by-adr "ADR-0134"))

;; Query-aware F12 `u32` tenant seal selector for Island-3 POST paths.
;; Closes `Audit F20` including `?query` suffix smuggling attempts.
(def (island-three-post-requires-tenant-seal? method path)
  (and (string? method)
       (string? path)
       (string=? method "POST")
       (or (eq? (proto-island-three-route-lookup method path) 'required-u32)
           (%str-prefix? "/v1/8d/emmu/" path)
           (%str-prefix? "/v1/mesh/emmu/" path))))

;; Query-aware `optional-u32` tenant seal selector (`Audit F22`, `ADR-0137`):
;; `POST /v1/responses` and `POST /v1/routing/cache-affinity`.
(def (island-three-post-optional-tenant-seal? method path)
  (and (string? method)
       (string? path)
       (string=? method "POST")
       (eq? (proto-island-three-route-lookup method path) 'optional-u32)))

;; Exact GET-only probe/metrics/model gate (neutralizes substring matching F21).
(def (island-three-probe-get-allowed? method path)
  (and (string? method)
       (string? path)
       (string=? method "GET")
       (and (member path (island-three-probe-get-routes)) #t)))

;; Canonical single-call role classifier for Island-3 method+path pairs.
(def (island-three-route-class method path)
  (proto-island-three-route-role method path))

(def (%count-island manifest island-name)
  (let lp ((xs manifest) (acc 0))
    (if (null? xs)
      acc
      (lp (cdr xs)
          (if (equal? (hash-get (car xs) "island") island-name)
            (fx+ acc 1)
            acc)))))

;; Machine-checked cross-policy parity across all 5 Plane-2 policy modules.
(def (verify-converged-manifest-invariants)
  (let* ((m    (serving-route-manifest))
         (v    (verify-route-islands-disjoint m))
         (c1   (%count-island m "microkernel"))
         (c2   (%count-island m "emmu"))
         (c3   (%count-island m "idwr"))
         (tot  (length m))
         (i2tp (length (strict-island-two-tenant-guarded-post-routes)))
         (i2rp (length (strict-island-two-operator-post-routes)))
         (i2p  (length (strict-island-two-post-routes)))
         (i2g  (length (strict-island-two-get-routes)))
         (i2s  (length (island-two-sse-stream-routes)))
         (i3em (length (strict-idwr-emmu-exact-routes)))
         (i3p  (length (strict-island-three-post-routes)))
         (i3g  (length (strict-island-three-get-routes)))
         (i3sp (length (proto-island-three-standard-post-routes)))
         (i3sg (length (proto-island-three-standard-get-routes)))
         (i3sd (length (proto-island-three-standard-delete-routes)))
         (i3op (length (proto-island-three-optional-u32-post-routes)))
         (ok?  (and (hash-get v "disjoint")
                    (= (hash-get v "collision_count") 0)
                    (= (hash-get v "duplicate_count") 0)
                    (hash-get v "async_before_micro")
                    (hash-get v "healthz_before_health")
                    (hash-get v "responses_item_before_root")
                    (hash-get v "protocols_item_before_root")
                    (hash-get v "all_order_constraints_ok")
                    (= c1 +conv-island-one-manifest-count+)
                    (= c2 +conv-island-two-manifest-count+)
                    (= c3 +conv-island-three-manifest-count+)
                    (= tot +conv-total-manifest-count+)
                    (= tot +total-manifest-count+)
                    (= tot +frame-total-manifest-count+)
                    (= tot +seal-total-manifest-count+)
                    (= i2tp +conv-island-two-tenant-post-count+)
                    (= i2rp +conv-island-two-reaper-post-count+)
                    (= i2p +conv-island-two-exact-post-count+)
                    (= i2g +conv-island-two-exact-get-count+)
                    (= i2s +conv-island-two-sse-stream-count+)
                    (= (+ i2p i2g) (+ c2 1))
                    (= i3em +conv-island-three-emmu-post-count+)
                    (= i3p +conv-island-three-prefix-post-count+)
                    (= i3p +island-three-exact-post-count+)
                    (= i3g +conv-island-three-prefix-get-count+)
                    (= i3g +island-three-exact-get-count+)
                    (= (+ i3p +conv-island-three-openai-post-count+ i3sp)
                       +conv-island-three-total-post-count+)
                    (= (+ i3g +conv-island-three-probe-get-count+ i3sg)
                       +conv-island-three-total-get-count+)
                    (= i3sd +conv-island-three-total-delete-count+)
                    (= i3op +conv-island-three-optional-u32-post-count+)
                    (= (+ +conv-island-three-total-post-count+
                          +conv-island-three-total-get-count+
                          +conv-island-three-total-delete-count+)
                       +conv-island-three-total-live-routes+))))
    (hash ("ok" ok?)
          ("disjoint" (hash-get v "disjoint"))
          ("duplicate_count" (hash-get v "duplicate_count"))
          ("async_before_micro" (hash-get v "async_before_micro"))
          ("healthz_before_health" (hash-get v "healthz_before_health"))
          ("responses_item_before_root" (hash-get v "responses_item_before_root"))
          ("protocols_item_before_root" (hash-get v "protocols_item_before_root"))
          ("all_order_constraints_ok" (hash-get v "all_order_constraints_ok"))
          ("island_one" c1)
          ("island_two" c2)
          ("island_three" c3)
          ("total_manifest" tot)
          ("island_two_tenant_post" i2tp)
          ("island_two_reaper_post" i2rp)
          ("island_two_get" i2g)
          ("island_two_sse" i2s)
          ("island_three_emmu_post" i3em)
          ("island_three_prefix_post" i3p)
          ("island_three_prefix_get" i3g)
          ("island_three_standard_post" i3sp)
          ("island_three_standard_get" i3sg)
          ("island_three_standard_delete" i3sd)
          ("island_three_optional_u32_post" i3op)
          ("island_three_live_total" +conv-island-three-total-live-routes+))))

(def (mesh-usage-flags-complete? usage-str)
  (and (string? usage-str)
       (let lp ((xs +conv-mesh-required-cli-flags+))
         (cond
          ((null? xs) #t)
          ((%str-contains? usage-str (car xs)) (lp (cdr xs)))
          (else #f)))))

;; Permanent standing structural modularity & zero-digit contract predicate.
(def (structural-zero-digit-hygiene-ok?
       exec-ss-digits top-server-ss top-bin-exists
       exe-slots runtime-imports-server max-server-loc c-files-touched)
  (and (%exact-int? exec-ss-digits)         (= exec-ss-digits 0)
       (%exact-int? top-server-ss)          (= top-server-ss 0)
       (%exact-int? top-bin-exists)         (= top-bin-exists 0)
       (%exact-int? exe-slots)              (= exe-slots +conv-sole-exe-slot-count+)
       (%exact-int? runtime-imports-server) (= runtime-imports-server 0)
       (%exact-int? max-server-loc)         (> max-server-loc 0)
                                            (< max-server-loc +conv-server-hard-loc-ceiling+)
       (%exact-int? c-files-touched)        (= c-files-touched 0)))

;; Allocation & transcendental savings across `caller-count` `flonum->f32-bits`
;; callers (`7`) and `float-count` floats per `fnv64-f32vec-mix` digest.
(def (summarize-fingerprint-propagation-savings float-count (caller-count 7))
  (let* ((n (if (and (%exact-int? float-count) (> float-count 0)) float-count 0))
         (c (if (and (%exact-int? caller-count) (> caller-count 0)) caller-count 0))
         (legacy-bignums (* 12 n))
         (legacy-trans (* 2 n)))
    (hash ("float_count" n)
          ("byte_count" (* 4 n))
          ("shared_callers" c)
          ("legacy_loop_bignums" legacy-bignums)
          ("split_limb_loop_bignums" 0)
          ("saved_loop_bignums" legacy-bignums)
          ("legacy_transcendentals_per_vec" legacy-trans)
          ("split_limb_transcendentals" 0)
          ("exit_join_bignums_max" (if (> n 0) 1 0)))))
